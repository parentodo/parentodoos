import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests


@Suite("FamilyRepository Protocol")
struct FamilyRepositoryProtocolTests {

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
