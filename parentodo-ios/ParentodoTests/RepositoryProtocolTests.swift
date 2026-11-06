import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests

@Suite("AuthRepository Protocol")
struct AuthRepositoryProtocolTests {

    @Test("MockAuthRepository conforms to AuthRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockAuthRepository()
        let _: any AuthRepositoryProtocol = mock
        #expect(mock.stubbedCurrentAuthResult == nil)
    }

    @Test("currentAuthResult returns nil by default")
    @MainActor func defaultNilSession() {
        let mock = MockAuthRepository()
        #expect(mock.currentAuthResult() == nil)
    }

    @Test("currentAuthResult returns stubbed result")
    @MainActor func stubbedSession() {
        let mock = MockAuthRepository()
        let result = AuthResult(uid: "uid", email: "e@e.com", displayName: "T", photoURL: nil, providerID: "test")
        mock.stubbedCurrentAuthResult = result
        let returned = mock.currentAuthResult()
        #expect(returned?.uid == "uid")
        #expect(returned?.email == "e@e.com")
    }

    @Test("signInWithGoogle throws stubbed error")
    @MainActor func googleThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.missingGoogleToken
        do {
            _ = try await mock.signInWithGoogle(presenting: NSObject())
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithGoogle returns stubbed result")
    @MainActor func googleReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "g-uid", email: nil, displayName: nil, photoURL: nil, providerID: "google.com")
        let result = try await mock.signInWithGoogle(presenting: NSObject())
        #expect(result.uid == "g-uid")
        #expect(result.providerID == "google.com")
    }

    @Test("signInWithApple throws stubbed error")
    @MainActor func appleThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.missingAppleToken
        do {
            _ = try await mock.signInWithApple(idToken: Data(), nonce: "nonce")
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithEmail returns stubbed result")
    @MainActor func emailReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "e-uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "password")
        let result = try await mock.signInWithEmail(email: "a@b.com", password: "pass")
        #expect(result.uid == "e-uid")
    }

    @Test("createAccountWithEmail returns stubbed result")
    @MainActor func createAccountReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "new-uid", email: "new@b.com", displayName: nil, photoURL: nil, providerID: "password")
        let result = try await mock.createAccountWithEmail(email: "new@b.com", password: "pass")
        #expect(result.uid == "new-uid")
    }

    @Test("sendSignInLink records email")
    @MainActor func sendLink() async throws {
        let mock = MockAuthRepository()
        try await mock.sendSignInLink(toEmail: "user@example.com")
        #expect(mock.sendSignInLinkEmail == "user@example.com")
    }

    @Test("sendSignInLink throws stubbed error")
    @MainActor func sendLinkThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.noRootViewController
        do {
            try await mock.sendSignInLink(toEmail: "user@example.com")
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithEmailLink returns stubbed result")
    @MainActor func emailLinkReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "link-uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "emailLink")
        let result = try await mock.signInWithEmailLink(email: "a@b.com", link: "https://example.com")
        #expect(result.uid == "link-uid")
    }

    @Test("isSignInWithEmailLink returns stubbed value")
    @MainActor func isSignInLink() {
        let mock = MockAuthRepository()
        #expect(mock.isSignInWithEmailLink("any") == false)
        mock.stubbedIsSignInLink = true
        #expect(mock.isSignInWithEmailLink("any") == true)
    }

    @Test("generateNonce returns hashed nonce string")
    @MainActor func generateNonce() {
        let mock = MockAuthRepository()
        let hashed = mock.generateNonce()
        #expect(hashed == "hashed-test-nonce")
    }

    @Test("currentRawNonce returns nonce after generate")
    @MainActor func rawNonce() {
        let mock = MockAuthRepository()
        _ = mock.generateNonce()
        #expect(mock.currentRawNonce() == "test-nonce")
    }

    @Test("clearNonce sets nonce to nil")
    @MainActor func clearNonce() {
        let mock = MockAuthRepository()
        _ = mock.generateNonce()
        mock.clearNonce()
        #expect(mock.currentRawNonce() == nil)
    }

    @Test("signOut tracks call")
    @MainActor func signOutTracking() throws {
        let mock = MockAuthRepository()
        try mock.signOut()
        #expect(mock.signOutCalled == true)
    }

    @Test("signOut throws stubbed error")
    @MainActor func signOutThrows() {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.noRootViewController
        do {
            try mock.signOut()
            Issue.record("Expected error")
        } catch {
            #expect(mock.signOutCalled == true)
        }
    }
}

// MARK: - MockUserRepository Protocol Conformance Tests

@Suite("UserRepository Protocol")
struct UserRepositoryProtocolTests {

    @Test("MockUserRepository conforms to UserRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockUserRepository()
        let _: any UserRepositoryProtocol = mock
        #expect(mock.stubbedOnboarded == false)
    }

    @Test("createOrUpdateUser tracks call")
    @MainActor func createOrUpdate() async throws {
        let mock = MockUserRepository()
        let result = AuthResult(uid: "uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "test")
        try await mock.createOrUpdateUser(from: result, loginCity: "Tokyo", loginCountry: "Japan")
        #expect(mock.createOrUpdateUserCalled == true)
    }

    @Test("createOrUpdateUser throws stubbed error")
    @MainActor func createOrUpdateThrows() async {
        let mock = MockUserRepository()
        mock.stubbedError = NSError(domain: "test", code: 1)
        let result = AuthResult(uid: "uid", email: nil, displayName: nil, photoURL: nil, providerID: "test")
        do {
            try await mock.createOrUpdateUser(from: result, loginCity: nil, loginCountry: nil)
            Issue.record("Expected error")
        } catch {
            #expect(mock.createOrUpdateUserCalled == true)
        }
    }

    @Test("updateATTStatus tracks status")
    @MainActor func updateATT() async throws {
        let mock = MockUserRepository()
        try await mock.updateATTStatus(uid: "uid", status: "authorized")
        #expect(mock.lastATTStatus == "authorized")
    }

    @Test("checkOnboarded returns stubbed value")
    @MainActor func checkOnboarded() async {
        let mock = MockUserRepository()
        mock.stubbedOnboarded = true
        let result = await mock.checkOnboarded(uid: "uid")
        #expect(result == true)
    }

    @Test("setOnboarded tracks call")
    @MainActor func setOnboarded() async throws {
        let mock = MockUserRepository()
        try await mock.setOnboarded(uid: "uid")
        #expect(mock.setOnboardedCalled == true)
    }

    @Test("fetchFamilyId returns stubbed value")
    @MainActor func fetchFamilyId() async throws {
        let mock = MockUserRepository()
        mock.stubbedFamilyId = "fam-123"
        let familyId = try await mock.fetchFamilyId(uid: "uid")
        #expect(familyId == "fam-123")
    }

    @Test("fetchFamilyId returns nil when stubbed nil")
    @MainActor func fetchFamilyIdNil() async throws {
        let mock = MockUserRepository()
        mock.stubbedFamilyId = nil
        let familyId = try await mock.fetchFamilyId(uid: "uid")
        #expect(familyId == nil)
    }
}

// MARK: - MockFamilyRepository Protocol Conformance Tests

@Suite("FamilyRepository Protocol")
struct FamilyRepositoryProtocolTests {

    @Test("MockFamilyRepository conforms to FamilyRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockFamilyRepository()
        let _: any FamilyRepositoryProtocol = mock
        #expect(mock.createFamilyCalled == false)
    }

    @Test("createFamily tracks call and returns stubbed ID")
    @MainActor func createFamily() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedFamilyId = "new-family"
        let result = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        )
        #expect(mock.createFamilyCalled == true)
        #expect(result.familyId == "new-family")
    }

    @Test("createFamily captures birthDate")
    @MainActor func createFamilyBirthDate() async throws {
        let mock = MockFamilyRepository()
        let date = Date()
        _ = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: date, children: []
        )
        if case .some(let inner) = mock.capturedBirthDate {
            #expect(inner == date)
        } else {
            Issue.record("capturedBirthDate should be set")
        }
    }

    @Test("createFamily with children")
    @MainActor func createFamilyWithChildren() async throws {
        let mock = MockFamilyRepository()
        let children = [
            ChildInput(name: "Yu", gender: "Boy", birthDate: Date(), isBorn: true),
            ChildInput(name: "Aki", gender: "Girl", birthDate: Date(), isBorn: true)
        ]
        _ = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: nil, children: children
        )
        #expect(mock.createFamilyCalled == true)
    }

    @Test("createInvite tracks call and returns result")
    @MainActor func createInvite() async throws {
        let mock = MockFamilyRepository()
        let result = try await mock.createInvite(familyId: "fam", userId: "uid")
        #expect(mock.createInviteCalled == true)
        #expect(result.token == "mock-invite-token")
        #expect(result.shortCode == "123456")
    }

    @Test("lookupInvite returns stubbed invite")
    @MainActor func lookupInvite() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedInvite = Invite(
            token: "tok", familyId: "fam", shortCode: "123456",
            createdBy: "uid", expiresAt: Date(timeIntervalSinceNow: 86400), used: false
        )
        let invite = try await mock.lookupInvite(token: "tok")
        #expect(invite?.familyId == "fam")
    }

    @Test("lookupInvite returns nil when no stubbed invite")
    @MainActor func lookupInviteNil() async throws {
        let mock = MockFamilyRepository()
        let invite = try await mock.lookupInvite(token: "nonexistent")
        #expect(invite == nil)
    }

    @Test("lookupInviteByShortCode returns stubbed invite")
    @MainActor func lookupByCode() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedInvite = Invite(
            token: "tok", familyId: "fam", shortCode: "654321",
            createdBy: "uid", expiresAt: Date(timeIntervalSinceNow: 86400), used: false
        )
        let invite = try await mock.lookupInviteByShortCode("654321")
        #expect(invite?.shortCode == "654321")
    }

    @Test("joinFamily tracks call")
    @MainActor func joinFamily() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedJoinFamilyResult = JoinFamilyResult(
            familyId: "fam",
            parentMemberId: "parent",
            childMemberIds: ["child"]
        )
        let result = try await mock.joinFamily(familyId: "fam", userId: "uid", inviteToken: "tok", children: [])
        #expect(mock.joinFamilyCalled == true)
        #expect(result.childMemberIds == ["child"])
    }

    @Test("acceptJoinFamily callable error maps invite states")
    @MainActor func acceptJoinFamilyCallableErrorMapping() {
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("invite_expired"),
                statusCode: 400
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("invite_already_used"),
                statusCode: 400
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("invite_not_found"),
                statusCode: 400
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("already_in_family"),
                statusCode: 400
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("unknown"),
                statusCode: 401
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("unknown"),
                statusCode: 500
            ) is InviteError
        )
        #expect(
            FamilyRepository.acceptJoinFamilyCallableError(
                from: callableErrorData("family_deleted"),
                statusCode: 400
            ) is InviteError
        )
    }

    @Test("jsonChild serializes dates for callable payload")
    @MainActor func jsonChildSerializesDate() throws {
        let child = ChildInput(
            name: "Sora",
            gender: "Girl",
            birthDate: Date(timeIntervalSince1970: 1_700_000_000),
            isBorn: true
        )
        let payload = FamilyRepository.jsonChild(child)
        #expect(payload["name"] as? String == "Sora")
        #expect(payload["gender"] as? String == "Girl")
        #expect(payload["isBorn"] as? Bool == true)
        #expect(payload["birthDate"] as? String == "2023-11-14T22:13:20Z")
    }

    @Test("acceptJoinFamily endpoint follows emulator flag")
    @MainActor func acceptJoinFamilyEndpointFollowsEmulatorFlag() throws {
        let previous = UserRepository.useEmulators
        defer { UserRepository.useEmulators = previous }

        UserRepository.useEmulators = true
        #expect(
            try FamilyRepository.acceptJoinFamilyEndpoint().absoluteString
                .contains("127.0.0.1:\(EmulatorEndpoints.functionsPort)")
        )

        UserRepository.useEmulators = false
        let productionEndpoint = try FamilyRepository.acceptJoinFamilyEndpoint().absoluteString
        #expect(productionEndpoint.contains("cloudfunctions.net/acceptJoinFamily"))
        #expect(productionEndpoint.contains("parentodo-4e4c6"))
    }

    @Test("acceptJoinFamily parser returns join result")
    @MainActor func acceptJoinFamilyParserReturnsResult() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "result": [
                "familyId": "family-1",
                "parentMemberId": "parent-1",
                "childMemberIds": ["child-1", "child-2"]
            ]
        ])
        let result = try FamilyRepository.parseAcceptJoinFamilyResult(data: data, statusCode: 200)
        #expect(result.familyId == "family-1")
        #expect(result.parentMemberId == "parent-1")
        #expect(result.childMemberIds == ["child-1", "child-2"])
    }

    @Test("REQ-014 createFamilyInvite endpoint follows emulator flag")
    @MainActor func req014CreateFamilyInviteEndpointFollowsEmulatorFlag() throws {
        let previous = UserRepository.useEmulators
        defer { UserRepository.useEmulators = previous }

        UserRepository.useEmulators = true
        #expect(
            try FamilyRepository.createFamilyInviteEndpoint().absoluteString
                .contains("127.0.0.1:\(EmulatorEndpoints.functionsPort)")
        )

        UserRepository.useEmulators = false
        let productionEndpoint = try FamilyRepository.createFamilyInviteEndpoint().absoluteString
        #expect(productionEndpoint.contains("cloudfunctions.net/createFamilyInvite"))
        #expect(productionEndpoint.contains("parentodo-4e4c6"))
    }

    @Test("REQ-014 createFamilyInvite parser requires the complete server result")
    @MainActor func req014CreateFamilyInviteParser() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "result": [
                "token": "token-1",
                "shortCode": "123456",
                "expiresAt": "2026-07-20T00:00:00.000Z"
            ]
        ])
        let result = try FamilyRepository.parseCreateFamilyInviteResult(data: data, statusCode: 200)
        #expect(result.token == "token-1")
        #expect(result.shortCode == "123456")
    }

    @Test("departParent helpers produce last-parent deletion update")
    @MainActor func departParentHelperLastParentUpdate() throws {
        let nowDate = Date(timeIntervalSince1970: 1_700_000_000)
        let now = Timestamp(date: nowDate)
        let update = FamilyRepository.departParentFamilyUpdate(
            family: [
                "user_ids": ["user-1"],
                "active_parent_user_ids": ["user-1"],
                "archived_parent_user_ids": []
            ],
            userId: "user-1",
            nowDate: nowDate,
            now: now
        )
        #expect(update["user_ids"] as? [String] == [])
        #expect(update["active_parent_user_ids"] as? [String] == [])
        #expect(update["archived_parent_user_ids"] as? [String] == ["user-1"])
        #expect((update["deleted_at"] as? Timestamp)?.dateValue() == now.dateValue())
        #expect(update["scheduled_hard_delete_at"] is Timestamp)
        #expect(update["deletion_requested_by"] as? String == "user-1")
    }

    @Test("departParent helpers reject invalid preconditions")
    @MainActor func departParentHelperRejectsInvalidPreconditions() {
        expectDepartParentPreconditionFailure(
            family: ["deleted_at": Timestamp(date: Date())],
            member: ["role": "parent", "user_id": "user-1"],
            user: ["family_id": "family-1", "member_id": "member-1"],
            familyId: "family-1",
            memberId: "member-1",
            userId: "user-1"
        )
        expectDepartParentPreconditionFailure(
            family: ["user_ids": ["user-1"], "active_parent_user_ids": ["user-1"]],
            member: ["role": "child", "user_id": "user-1"],
            user: ["family_id": "family-1", "member_id": "member-1"],
            familyId: "family-1",
            memberId: "member-1",
            userId: "user-1"
        )
        expectDepartParentPreconditionFailure(
            family: ["user_ids": ["user-1"], "active_parent_user_ids": ["user-1"]],
            member: ["role": "parent", "user_id": "user-1"],
            user: ["family_id": "family-1", "member_id": "other-member"],
            familyId: "family-1",
            memberId: "member-1",
            userId: "user-1"
        )
        expectDepartParentPreconditionFailure(
            family: ["user_ids": ["user-1"], "active_parent_user_ids": []],
            member: ["role": "parent", "user_id": "user-1"],
            user: ["family_id": "family-1", "member_id": "member-1"],
            familyId: "family-1",
            memberId: "member-1",
            userId: "user-1"
        )
    }

    @Test("departParent helpers produce member and user updates")
    @MainActor func departParentHelperMemberAndUserUpdates() {
        let now = Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        let memberUpdate = FamilyRepository.departParentMemberUpdate(userId: "user-1", now: now)
        #expect(memberUpdate["archived_by"] as? String == "user-1")
        #expect(memberUpdate["deletion_reason"] as? String == "selfLeft")
        #expect(memberUpdate["deleted_at"] is NSNull)
        #expect(memberUpdate["scheduled_hard_delete_at"] is NSNull)

        let userUpdate = FamilyRepository.departParentUserUpdate(now: now)
        #expect(userUpdate["family_id"] is NSNull)
        #expect(userUpdate["member_id"] is NSNull)
        #expect((userUpdate["updated_at"] as? Timestamp)?.dateValue() == now.dateValue())

        #expect(FamilyRepository.uniqueStrings(["a", "b", "a", "c"]) == ["a", "b", "c"])
    }

    private func callableErrorData(_ message: String) -> Data {
        let payload = [
            "error": [
                "message": message,
                "status": "FAILED_PRECONDITION"
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    private func expectDepartParentPreconditionFailure(
        family: [String: Any],
        member: [String: Any],
        user: [String: Any],
        familyId: String,
        memberId: String,
        userId: String
    ) {
        do {
            try FamilyRepository.validateDepartParentPreconditions(
                DepartParentValidationContext(
                    family: family,
                    member: member,
                    user: user,
                    familyId: familyId,
                    memberId: memberId,
                    userId: userId
                )
            )
            Issue.record("Expected depart parent precondition failure")
        } catch {
            #expect((error as NSError).domain == "FamilyRepositoryDepartParent")
        }
    }
}

// MARK: - MockGeoRepository Protocol Conformance Tests

@Suite("GeoRepository Protocol")
struct GeoRepositoryProtocolTests {

    @Test("MockGeoRepository conforms to GeoRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockGeoRepository()
        let _: any GeoRepositoryProtocol = mock
        #expect(mock.stubbedResult == nil)
    }

    @Test("fetchLoginCity returns nil by default")
    @MainActor func defaultNil() async {
        let mock = MockGeoRepository()
        let result = await mock.fetchLoginCity()
        #expect(result == nil)
    }

    @Test("fetchLoginCity returns stubbed result")
    @MainActor func stubbedResult() async {
        let mock = MockGeoRepository()
        mock.stubbedResult = (city: "Tokyo", country: "Japan")
        let result = await mock.fetchLoginCity()
        #expect(result?.city == "Tokyo")
        #expect(result?.country == "Japan")
    }
}
@Suite("TodoRepository Activity writer")
struct TodoRepositoryActivityWriterTests {
    @Test("Guide activity writer emits transition identity fields and retains legacy action wire value")
    func guideActivityWriterCompatibility() {
        let data = TodoRepository.guideActivityData(
            todoIDs: [],
            actorMemberId: "member-1",
            actorName: "Authenticated Member"
        )

        #expect(data["action"] as? String == ".subscriptionSubscribed")
        #expect(data["created_by"] as? String == "member-1")
        #expect(data["actor_member_id"] as? String == "member-1")
        #expect(data["actor_name"] as? String == "Authenticated Member")
        #expect((data["target_todo_ids"] as? [String])?.isEmpty == true)
        #expect((data["before_snapshot"] as? [Any])?.isEmpty == true)
        #expect((data["after_snapshot"] as? [Any])?.isEmpty == true)
    }

    @Test("Activity action reader accepts Round 5 member-anchor aliases")
    func memberAnchorActionCompatibility() {
        #expect(TodoActivityAction(rawValue: ".memberAnchorRecalculated") == .memberAnchorRecalculated)
        #expect(TodoActivityAction(rawValue: "memberAnchorRecalculated") == .memberAnchorRecalculated)
        #expect(TodoActivityAction.memberAnchorRecalculated.rawValue == ".memberAnchorRecalculated")
    }
}
