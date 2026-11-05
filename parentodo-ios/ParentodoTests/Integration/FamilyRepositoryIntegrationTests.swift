import Testing
import Foundation
import FirebaseFirestore
import FirebaseAuth
@testable import Parentodo

// MARK: - FamilyRepository Integration Tests (Firebase Emulator)

@Suite("FamilyRepository Integration", .serialized, .tags(.integration))
struct FamilyRepositoryIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
        // No clearFirestore — tests use unique UUID IDs, clearing causes SDK cache staleness
    }
    private struct TestUser {
        let uid: String
        let email: String
        let password: String
    }

    @MainActor
    private func makeAuthenticatedUser(prefix: String) async throws -> TestUser {
        let email = "\(prefix)-\(UUID().uuidString.prefix(8))@test.com".lowercased()
        let password = "TestPass123!"
        let result = try await AuthRepository().createAccountWithEmail(email: email, password: password)
        return TestUser(uid: result.uid, email: email, password: password)
    }

    @MainActor
    private func signIn(_ user: TestUser) async throws {
        guard Auth.auth().currentUser?.uid != user.uid else { return }
        if Auth.auth().currentUser != nil { try Auth.auth().signOut() }
        _ = try await AuthRepository().signInWithEmail(email: user.email, password: user.password)
        #expect(Auth.auth().currentUser?.uid == user.uid)
    }

    // MARK: - Helpers

    /// Create the canonical User document for the currently authenticated identity.
    @MainActor
    private func seedUser(uid: String) async throws {
        guard let current = Auth.auth().currentUser, current.uid == uid else {
            throw FamilyRepositoryIntegrationFixtureError.authIdentityMismatch
        }
        try await UserRepository().createOrUpdateUser(
            from: AuthResult(
                uid: uid,
                email: current.email,
                displayName: current.displayName,
                photoURL: current.photoURL,
                providerID: current.providerData.first?.providerID ?? "password"
            ),
            loginCity: nil,
            loginCountry: nil
        )
    }

    // MARK: - createFamily

    @Test("createFamily creates family, parent member, and updates user")
    @MainActor func createFamilyBasic() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-fam", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId,
            memberName: "Mom",
            gender: "female",
            birthDate: Date(timeIntervalSince1970: 631_152_000), // 1990-01-01
            children: []
        ).familyId

        #expect(!familyId.isEmpty)

        let db = UserRepository.firestoreDB

        // Family document exists
        let familySnap = try await db.collection("family").document(familyId).getDocument()
        #expect(familySnap.exists)
        let familyData = familySnap.data()
        #expect(familyData?["created_by"] as? String == userId)
        #expect((familyData?["user_ids"] as? [String])?.contains(userId) == true)

        // Parent member exists in subcollection
        let membersSnap = try await db.collection("family").document(familyId)
            .collection("members").getDocuments()
        #expect(membersSnap.documents.count == 1)
        let parentData = membersSnap.documents.first?.data()
        #expect(parentData?["name"] as? String == "Mom")
        #expect(parentData?["role"] as? String == "parent")
        #expect(parentData?["gender"] as? String == "female")

        // User document was updated with family_id
        let userSnap = try await db.collection("users").document(userId).getDocument()
        #expect(userSnap.data()?["family_id"] as? String == familyId)
        #expect(userSnap.data()?["member_id"] is String)
    }

    @Test("createFamily with children creates child member documents")
    @MainActor func createFamilyWithChildren() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-famchild", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let children = [
            ChildInput(name: "Yu", gender: "Boy", birthDate: Date(timeIntervalSince1970: 1_640_000_000), isBorn: true),
            ChildInput(name: "Aki", gender: "Girl", birthDate: Date(timeIntervalSince1970: 1_650_000_000), isBorn: true)
        ]

        let familyId = try await repo.createFamily(
            userId: userId,
            memberName: "Dad",
            gender: "male",
            birthDate: nil,
            children: children
        ).familyId

        let db = UserRepository.firestoreDB
        let membersSnap = try await db.collection("family").document(familyId)
            .collection("members").getDocuments()

        // 1 parent + 2 children = 3 members
        #expect(membersSnap.documents.count == 3)

        let roles = membersSnap.documents.compactMap { $0.data()["role"] as? String }
        #expect(roles.filter { $0 == "parent" }.count == 1)
        #expect(roles.filter { $0 == "child" }.count == 2)

        let childNames = membersSnap.documents
            .filter { ($0.data()["role"] as? String) == "child" }
            .compactMap { $0.data()["name"] as? String }
            .sorted()
        #expect(childNames == ["Aki", "Yu"])
    }

    @Test("createExtendedMember persists an extended member label")
    @MainActor func createExtendedMemberPersistsLabel() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-extended", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid
        let familyId = try await repo.createFamily(
            userId: userId,
            memberName: "Mom",
            gender: "female",
            birthDate: nil,
            children: []
        ).familyId

        let member = try await repo.createExtendedMember(familyId: familyId, label: " Grandma ")

        #expect(member.name == "Grandma")
        #expect(member.memberRole == .extended)

        let doc = try await UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("members").document(member.id).getDocument()
        let data = try #require(doc.data())
        #expect(data["name"] as? String == "Grandma")
        #expect(data["role"] as? String == MemberRole.extended.rawValue)
        #expect(data["user_id"] is NSNull)
    }

    @Test("createFamily with nil birthDate stores NSNull")
    @MainActor func createFamilyNilBirthDate() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-famnilbd", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId,
            memberName: "Parent",
            gender: "female",
            birthDate: nil,
            children: []
        ).familyId

        let db = UserRepository.firestoreDB
        let membersSnap = try await db.collection("family").document(familyId)
            .collection("members").getDocuments()
        let parentData = membersSnap.documents.first?.data()
        // birth_date should be null in Firestore
        #expect(parentData?["birth_date"] is NSNull)
    }

    // MARK: - createInvite

    @Test("REQ-014 createFamilyInvite callable creates the server-authoritative Invite")
    @MainActor func req014CreateFamilyInviteCallable() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-inv", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        #expect(
            Auth.auth().currentUser?.uid == userId,
            "The fixture returned uid \(userId) but the SDK session is \(Auth.auth().currentUser?.uid ?? "nil")"
        )

        let familyId = try await repo.createFamily(
            userId: userId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: userId)

        #expect(!inviteResult.token.isEmpty)
        #expect(inviteResult.shortCode.count == 6)

        // Verify invite doc in Firestore
        let db = UserRepository.firestoreDB
        let inviteSnap = try await db.collection("family").document(familyId)
            .collection("invites").document(inviteResult.token).getDocument()
        #expect(inviteSnap.exists)
        let invData = inviteSnap.data()
        #expect(invData?["family_id"] as? String == familyId)
        #expect(invData?["created_by"] as? String == userId)
        #expect(invData?["used"] as? Bool == false)
        #expect(invData?["short_code"] as? String == inviteResult.shortCode)
        #expect(invData?["expires_at"] is Timestamp)
        #expect(invData?["used_by"] is NSNull)
    }

    // MARK: - lookupInvite

    @Test("lookupInvite finds invite by token")
    @MainActor func lookupInviteByToken() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-lookup", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: userId)
        let found = try await repo.lookupInvite(token: inviteResult.token)

        #expect(found != nil)
        #expect(found?.familyId == familyId)
        #expect(found?.shortCode == inviteResult.shortCode)
        #expect(found?.used == false)
    }

    @Test("lookupInvite returns nil for nonexistent token")
    @MainActor func lookupInviteNotFound() async throws {
        let repo = FamilyRepository()
        let found = try await repo.lookupInvite(token: "nonexistent-token-xyz")
        #expect(found == nil)
    }

    // MARK: - lookupInviteByShortCode

    @Test("lookupInviteByShortCode finds invite by 6-digit code")
    @MainActor func lookupByShortCode() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-short", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: userId)
        let found = try await repo.lookupInviteByShortCode(inviteResult.shortCode)

        #expect(found != nil)
        #expect(found?.familyId == familyId)
        #expect(found?.shortCode == inviteResult.shortCode)
    }

    @Test("lookupInviteByShortCode returns nil for unknown code")
    @MainActor func lookupByShortCodeNotFound() async throws {
        let repo = FamilyRepository()
        let found = try await repo.lookupInviteByShortCode("000000")
        #expect(found == nil)
    }

    // MARK: - joinFamily

    @Test("joinFamily adds user to family and marks invite used")
    @MainActor func joinFamilyBasic() async throws {
        let repo = FamilyRepository()
        let creator = try await makeAuthenticatedUser(prefix: "integ-creator")
        let joiner = try await makeAuthenticatedUser(prefix: "integ-joiner")
        try await signIn(creator)
        try await seedUser(uid: creator.uid)
        try await signIn(joiner)
        try await seedUser(uid: joiner.uid)
        try await signIn(creator)

        let familyId = try await repo.createFamily(
            userId: creator.uid, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creator.uid)
        try await signIn(joiner)

        try await repo.joinFamily(
            familyId: familyId,
            userId: joiner.uid,
            inviteToken: inviteResult.token,
            children: []
        )

        let db = UserRepository.firestoreDB

        // Family should now have both user IDs
        let familySnap = try await db.collection("family").document(familyId).getDocument()
        let userIds = familySnap.data()?["user_ids"] as? [String] ?? []
        #expect(userIds.contains(creator.uid))
        #expect(userIds.contains(joiner.uid))

        // Joiner should have family_id set
        let joinerSnap = try await db.collection("users").document(joiner.uid).getDocument()
        #expect(joinerSnap.data()?["family_id"] as? String == familyId)

        // Invite should be marked as used
        let inviteSnap = try await db.collection("family").document(familyId)
            .collection("invites").document(inviteResult.token).getDocument()
        #expect(inviteSnap.data()?["used"] as? Bool == true)
        #expect(inviteSnap.data()?["used_by"] as? String == joiner.uid)

        // Should have 2 parent members now
        let membersSnap = try await db.collection("family").document(familyId)
            .collection("members").getDocuments()
        let parentCount = membersSnap.documents
            .filter { ($0.data()["role"] as? String) == "parent" }
            .count
        #expect(parentCount == 2)
    }

    @Test("joinFamily with children adds child members")
    @MainActor func joinFamilyWithChildren() async throws {
        let repo = FamilyRepository()
        let creator = try await makeAuthenticatedUser(prefix: "integ-jc-creator")
        let joiner = try await makeAuthenticatedUser(prefix: "integ-jc-joiner")
        try await signIn(creator)
        try await seedUser(uid: creator.uid)
        try await signIn(joiner)
        try await seedUser(uid: joiner.uid)
        try await signIn(creator)

        let familyId = try await repo.createFamily(
            userId: creator.uid, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creator.uid)
        try await signIn(joiner)

        let children = [
            ChildInput(name: "Sora", gender: "Boy", birthDate: Date(), isBorn: true)
        ]

        try await repo.joinFamily(
            familyId: familyId,
            userId: joiner.uid,
            inviteToken: inviteResult.token,
            children: children
        )

        let db = UserRepository.firestoreDB
        let membersSnap = try await db.collection("family").document(familyId)
            .collection("members").getDocuments()

        // 1 creator parent + 1 joiner parent + 1 child = 3
        #expect(membersSnap.documents.count == 3)
        let childDocs = membersSnap.documents.filter { ($0.data()["role"] as? String) == "child" }
        #expect(childDocs.count == 1)
        #expect(childDocs.first?.data()["name"] as? String == "Sora")
    }

    @Test("joinFamily throws alreadyInFamily when user has family_id")
    @MainActor func joinFamilyAlreadyInFamily() async throws {
        let repo = FamilyRepository()
        let creator = try await makeAuthenticatedUser(prefix: "integ-aif-creator")
        let joiner = try await makeAuthenticatedUser(prefix: "integ-aif-joiner")
        try await signIn(creator)
        try await seedUser(uid: creator.uid)
        try await signIn(joiner)
        try await seedUser(uid: joiner.uid)
        try await signIn(creator)
        let familyId = try await repo.createFamily(
            userId: creator.uid, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        // Give joiner an existing family_id through the canonical authenticated bootstrap.
        try await signIn(joiner)
        try await repo.createFamily(
            userId: joiner.uid,
            memberName: "Other",
            gender: "unspecified",
            birthDate: nil,
            children: []
        )
        try await signIn(creator)
        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creator.uid)
        try await signIn(joiner)
        do {
            try await repo.joinFamily(
                familyId: familyId,
                userId: joiner.uid,
                inviteToken: inviteResult.token,
                children: []
            )
            Issue.record("Expected InviteError.alreadyInFamily")
        } catch {
            #expect(error is InviteError)
        }
    }

    @Test("joinFamily throws inviteAlreadyUsed for used invite")
    @MainActor func joinFamilyUsedInvite() async throws {
        let repo = FamilyRepository()
        let creator = try await makeAuthenticatedUser(prefix: "integ-used-creator")
        let joiner1 = try await makeAuthenticatedUser(prefix: "integ-used-j1")
        let joiner2 = try await makeAuthenticatedUser(prefix: "integ-used-j2")
        try await signIn(creator)
        try await seedUser(uid: creator.uid)
        try await signIn(joiner1)
        try await seedUser(uid: joiner1.uid)
        try await signIn(joiner2)
        try await seedUser(uid: joiner2.uid)
        try await signIn(creator)

        let familyId = try await repo.createFamily(
            userId: creator.uid, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creator.uid)
        try await signIn(joiner1)

        // First join succeeds
        try await repo.joinFamily(
            familyId: familyId, userId: joiner1.uid,
            inviteToken: inviteResult.token, children: []
        )

        // Second join with same invite should fail
        do {
            try await signIn(joiner2)
            try await repo.joinFamily(
                familyId: familyId, userId: joiner2.uid,
                inviteToken: inviteResult.token, children: []
            )
            Issue.record("Expected InviteError.inviteAlreadyUsed")
        } catch {
            #expect(error is InviteError)
        }
    }

    // MARK: - departParent

    @Test("departParent archives self parent and keeps family active when another parent remains")
    @MainActor func departParentWithRemainingParent() async throws {
        let repo = FamilyRepository()
        let creator = try await makeAuthenticatedUser(prefix: "integ-depart-creator")
        let joiner = try await makeAuthenticatedUser(prefix: "integ-depart-joiner")
        try await signIn(creator)
        try await seedUser(uid: creator.uid)
        try await signIn(joiner)
        try await seedUser(uid: joiner.uid)
        try await signIn(creator)

        let familyId = try await repo.createFamily(
            userId: creator.uid,
            memberName: "Creator",
            gender: "female",
            birthDate: nil,
            children: []
        ).familyId
        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creator.uid)
        try await signIn(joiner)
        let joinResult = try await repo.joinFamily(
            familyId: familyId,
            userId: joiner.uid,
            inviteToken: inviteResult.token,
            children: []
        )

        try await repo.departParent(familyId: familyId, memberId: joinResult.parentMemberId, userId: joiner.uid)

        let db = UserRepository.firestoreDB
        let familySnap = try await db.collection("family").document(familyId).getDocument()
        let family = familySnap.data()
        #expect((family?["user_ids"] as? [String]) == [creator.uid])
        #expect((family?["active_parent_user_ids"] as? [String]) == [creator.uid])
        #expect((family?["archived_parent_user_ids"] as? [String])?.contains(joiner.uid) == true)
        #expect(family?["deleted_at"] == nil)
        #expect(family?["scheduled_hard_delete_at"] == nil)

        let memberSnap = try await db.collection("family").document(familyId)
            .collection("members").document(joinResult.parentMemberId).getDocument()
        #expect((memberSnap.data()?["archived_at"] as? Timestamp) != nil)
        #expect(memberSnap.data()?["archived_by"] as? String == joiner.uid)
        #expect(memberSnap.data()?["deletion_reason"] as? String == "selfLeft")

        let userSnap = try await db.collection("users").document(joiner.uid).getDocument()
        #expect(userSnap.data()?["family_id"] is NSNull)
        #expect(userSnap.data()?["member_id"] is NSNull)
    }

    @Test("departParent marks family pending deletion when last parent leaves")
    @MainActor func departParentLastParentSchedulesFamilyDeletion() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-depart-last", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId,
            memberName: "Solo",
            gender: "female",
            birthDate: nil,
            children: []
        ).familyId
        let db = UserRepository.firestoreDB
        let userSnap = try await db.collection("users").document(userId).getDocument()
        let memberId = try #require(userSnap.data()?["member_id"] as? String)

        try await repo.departParent(familyId: familyId, memberId: memberId, userId: userId)

        let familySnap = try await db.collection("family").document(familyId).getDocument()
        let family = familySnap.data()
        #expect((family?["user_ids"] as? [String])?.isEmpty == true)
        #expect((family?["active_parent_user_ids"] as? [String])?.isEmpty == true)
        #expect((family?["archived_parent_user_ids"] as? [String])?.contains(userId) == true)
        #expect((family?["deleted_at"] as? Timestamp) != nil)
        #expect((family?["scheduled_hard_delete_at"] as? Timestamp) != nil)
        #expect(family?["deletion_requested_by"] as? String == userId)
        #expect(family?["deletion_confirmation_name"] == nil)

        let departedUserSnap = try await db.collection("users").document(userId).getDocument()
        #expect(departedUserSnap.data()?["family_id"] is NSNull)
        #expect(departedUserSnap.data()?["member_id"] is NSNull)
    }

    // MARK: - fetchMembersWithNullBirthDate

    @Test("fetchMembersWithNullBirthDate returns members with null birth_date")
    @MainActor func fetchNullBirthDateMembers() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-nullbd", createFamily: false)
        defer { fixture.signOut() }
        let repo = FamilyRepository()
        let userId = fixture.uid

        let familyId = try await repo.createFamily(
            userId: userId, memberName: "Parent",
            gender: "female", birthDate: nil, children: []
        ).familyId

        let members = try await repo.fetchMembersWithNullBirthDate(familyId: familyId)
        // The parent was created with nil birthDate → should be returned
        #expect(members.count == 1)
        #expect(members.first?["name"] as? String == "Parent")
    }
}

private enum FamilyRepositoryIntegrationFixtureError: Error {
    case authIdentityMismatch
}
// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
