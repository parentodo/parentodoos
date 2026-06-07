import Testing
import Foundation
import FirebaseFirestore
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

    // MARK: - Helpers

    /// Seed a minimal user doc so batch writes referencing users/<uid> succeed.
    @MainActor
    private func seedUser(uid: String) async throws {
        let db = UserRepository.firestoreDB
        try await db.collection("users").document(uid).setData([
            "uid": uid,
            "email": "\(uid)@test.com",
            "onboarded": false,
            "family_id": NSNull(),
            "member_id": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    // MARK: - createFamily

    @Test("createFamily creates family, parent member, and updates user")
    @MainActor func createFamilyBasic() async throws {
        let repo = FamilyRepository()
        let userId = "integ-fam-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
        let repo = FamilyRepository()
        let userId = "integ-famchild-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
        let repo = FamilyRepository()
        let userId = "integ-extended-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)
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
        let repo = FamilyRepository()
        let userId = "integ-famnilbd-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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

    @Test("createInvite creates invite document with correct fields")
    @MainActor func createInvite() async throws {
        let repo = FamilyRepository()
        let userId = "integ-inv-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
    }

    // MARK: - lookupInvite

    @Test("lookupInvite finds invite by token")
    @MainActor func lookupInviteByToken() async throws {
        let repo = FamilyRepository()
        let userId = "integ-lookup-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
        let repo = FamilyRepository()
        let userId = "integ-short-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
        let creatorId = "integ-creator-\(UUID().uuidString.prefix(8))"
        let joinerId = "integ-joiner-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: creatorId)
        try await seedUser(uid: joinerId)

        let familyId = try await repo.createFamily(
            userId: creatorId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creatorId)

        try await repo.joinFamily(
            familyId: familyId,
            userId: joinerId,
            inviteToken: inviteResult.token,
            children: []
        )

        let db = UserRepository.firestoreDB

        // Family should now have both user IDs
        let familySnap = try await db.collection("family").document(familyId).getDocument()
        let userIds = familySnap.data()?["user_ids"] as? [String] ?? []
        #expect(userIds.contains(creatorId))
        #expect(userIds.contains(joinerId))

        // Joiner should have family_id set
        let joinerSnap = try await db.collection("users").document(joinerId).getDocument()
        #expect(joinerSnap.data()?["family_id"] as? String == familyId)

        // Invite should be marked as used
        let inviteSnap = try await db.collection("family").document(familyId)
            .collection("invites").document(inviteResult.token).getDocument()
        #expect(inviteSnap.data()?["used"] as? Bool == true)
        #expect(inviteSnap.data()?["used_by"] as? String == joinerId)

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
        let creatorId = "integ-jc-creator-\(UUID().uuidString.prefix(8))"
        let joinerId = "integ-jc-joiner-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: creatorId)
        try await seedUser(uid: joinerId)

        let familyId = try await repo.createFamily(
            userId: creatorId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creatorId)

        let children = [
            ChildInput(name: "Sora", gender: "Boy", birthDate: Date(), isBorn: true)
        ]

        try await repo.joinFamily(
            familyId: familyId,
            userId: joinerId,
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
        let creatorId = "integ-aif-creator-\(UUID().uuidString.prefix(8))"
        let joinerId = "integ-aif-joiner-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: creatorId)
        try await seedUser(uid: joinerId)

        let familyId = try await repo.createFamily(
            userId: creatorId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        // Give joiner an existing family_id
        let db = UserRepository.firestoreDB
        try await db.collection("users").document(joinerId).updateData(["family_id": "other-fam"])

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creatorId)

        do {
            try await repo.joinFamily(
                familyId: familyId,
                userId: joinerId,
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
        let creatorId = "integ-used-creator-\(UUID().uuidString.prefix(8))"
        let joiner1 = "integ-used-j1-\(UUID().uuidString.prefix(8))"
        let joiner2 = "integ-used-j2-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: creatorId)
        try await seedUser(uid: joiner1)
        try await seedUser(uid: joiner2)

        let familyId = try await repo.createFamily(
            userId: creatorId, memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        ).familyId

        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creatorId)

        // First join succeeds
        try await repo.joinFamily(
            familyId: familyId, userId: joiner1,
            inviteToken: inviteResult.token, children: []
        )

        // Second join with same invite should fail
        do {
            try await repo.joinFamily(
                familyId: familyId, userId: joiner2,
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
        let creatorId = "integ-depart-creator-\(UUID().uuidString.prefix(8))"
        let joinerId = "integ-depart-joiner-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: creatorId)
        try await seedUser(uid: joinerId)

        let familyId = try await repo.createFamily(
            userId: creatorId,
            memberName: "Creator",
            gender: "female",
            birthDate: nil,
            children: []
        ).familyId
        let inviteResult = try await repo.createInvite(familyId: familyId, userId: creatorId)
        let joinResult = try await repo.joinFamily(
            familyId: familyId,
            userId: joinerId,
            inviteToken: inviteResult.token,
            children: []
        )

        try await repo.departParent(familyId: familyId, memberId: joinResult.parentMemberId, userId: joinerId)

        let db = UserRepository.firestoreDB
        let familySnap = try await db.collection("family").document(familyId).getDocument()
        let family = familySnap.data()
        #expect((family?["user_ids"] as? [String]) == [creatorId])
        #expect((family?["active_parent_user_ids"] as? [String]) == [creatorId])
        #expect((family?["archived_parent_user_ids"] as? [String])?.contains(joinerId) == true)
        #expect(family?["deleted_at"] == nil)
        #expect(family?["scheduled_hard_delete_at"] == nil)

        let memberSnap = try await db.collection("family").document(familyId)
            .collection("members").document(joinResult.parentMemberId).getDocument()
        #expect((memberSnap.data()?["archived_at"] as? Timestamp) != nil)
        #expect(memberSnap.data()?["archived_by"] as? String == joinerId)
        #expect(memberSnap.data()?["deletion_reason"] as? String == "selfLeft")

        let userSnap = try await db.collection("users").document(joinerId).getDocument()
        #expect(userSnap.data()?["family_id"] is NSNull)
        #expect(userSnap.data()?["member_id"] is NSNull)
    }

    @Test("departParent marks family pending deletion when last parent leaves")
    @MainActor func departParentLastParentSchedulesFamilyDeletion() async throws {
        let repo = FamilyRepository()
        let userId = "integ-depart-last-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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
        let repo = FamilyRepository()
        let userId = "integ-nullbd-\(UUID().uuidString.prefix(8))"
        try await seedUser(uid: userId)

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

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
