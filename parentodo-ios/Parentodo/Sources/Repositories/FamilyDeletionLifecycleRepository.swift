import Foundation
import FirebaseAuth
import FirebaseCore
@preconcurrency import FirebaseFirestore

extension FamilyRepository {
    func callAcceptJoinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        let endpoint = try Self.acceptJoinFamilyEndpoint()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await Self.currentIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId,
                "userId": userId,
                "inviteToken": inviteToken,
                "children": children.map(Self.jsonChild)
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InviteError.familyNotFound
        }
        return try Self.parseAcceptJoinFamilyResult(data: data, statusCode: http.statusCode)
    }

    func callCreateFamilyInvite(familyId: String, userId: String) async throws -> InviteResult {
        guard Auth.auth().currentUser?.uid == userId else {
            throw InviteError.familyNotFound
        }
        let endpoint = try Self.createFamilyInviteEndpoint()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await Self.currentIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId
            ]
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InviteError.familyNotFound
        }
        return try Self.parseCreateFamilyInviteResult(data: data, statusCode: http.statusCode)
    }

    static func parseCreateFamilyInviteResult(data: Data, statusCode: Int) throws -> InviteResult {
        guard (200..<300).contains(statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let result = json["result"] as? [String: Any],
              let token = result["token"] as? String,
              let shortCode = result["shortCode"] as? String,
              result["expiresAt"] != nil else {
            throw InviteError.familyNotFound
        }
        return InviteResult(token: token, shortCode: shortCode)
    }

    static func parseAcceptJoinFamilyResult(data: Data, statusCode: Int) throws -> JoinFamilyResult {
        guard (200..<300).contains(statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error"] == nil,
              let result = json["result"] as? [String: Any],
              let resultFamilyId = result["familyId"] as? String,
              let parentMemberId = result["parentMemberId"] as? String,
              let childMemberIds = result["childMemberIds"] as? [String] else {
            throw Self.acceptJoinFamilyCallableError(from: data, statusCode: statusCode)
        }
        return JoinFamilyResult(
            familyId: resultFamilyId,
            parentMemberId: parentMemberId,
            childMemberIds: childMemberIds
        )
    }

    nonisolated static func makeDepartParentTransactionBlock(
        _ context: DepartParentTransactionContext
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                try applyDepartParentTransaction(transaction: transaction, context: context)
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    private static func currentIDToken() async throws -> String? {
        guard let user = Auth.auth().currentUser else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            user.getIDToken { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token)
                }
            }
        }
    }

    static func acceptJoinFamilyEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString: String
        if UserRepository.useEmulators {
            urlString = "http://127.0.0.1:5001/\(projectID)/us-central1/acceptJoinFamily"
        } else {
            urlString = "https://us-central1-\(projectID).cloudfunctions.net/acceptJoinFamily"
        }
        guard let url = URL(string: urlString) else {
            throw InviteError.familyNotFound
        }
        return url
    }

    static func createFamilyInviteEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString: String
        if UserRepository.useEmulators {
            urlString = "http://127.0.0.1:5001/\(projectID)/us-central1/createFamilyInvite"
        } else {
            urlString = "https://us-central1-\(projectID).cloudfunctions.net/createFamilyInvite"
        }
        guard let url = URL(string: urlString) else {
            throw InviteError.familyNotFound
        }
        return url
    }

    static func acceptJoinFamilyCallableError(from data: Data, statusCode: Int) -> Error {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        switch error?["message"] as? String {
        case "invite_expired":
            return InviteError.inviteExpired
        case "invite_already_used":
            return InviteError.inviteAlreadyUsed
        case "invite_not_found":
            return InviteError.inviteNotFound
        case "already_in_family":
            return InviteError.alreadyInFamily
        case "family_not_found", "family_deleted":
            return InviteError.familyNotFound
        default:
            if statusCode == 401 || error?["status"] as? String == "UNAUTHENTICATED" {
                return InviteError.inviteNotFound
            }
            return InviteError.familyNotFound
        }
    }

    static func jsonChild(_ child: ChildInput) -> [String: Any] {
        [
            "name": child.name,
            "gender": child.gender,
            "birthDate": ISO8601DateFormatter().string(from: child.birthDate),
            "isBorn": child.isBorn
        ]
    }

    nonisolated private static func applyDepartParentTransaction(
        transaction: Transaction,
        context: DepartParentTransactionContext
    ) throws {
        let familySnap = try transaction.getDocument(context.familyRef)
        let memberSnap = try transaction.getDocument(context.memberRef)
        let userSnap = try transaction.getDocument(context.userRef)
        guard familySnap.exists,
              let family = familySnap.data(),
              memberSnap.exists,
              let member = memberSnap.data(),
              userSnap.exists,
              let user = userSnap.data() else {
            throw departParentError("Missing family, member, or user document.")
        }
        try validateDepartParentPreconditions(
            family: family,
            member: member,
            user: user,
            familyId: context.familyRef.documentID,
            memberId: context.memberId,
            userId: context.userId
        )
        let now = Timestamp(date: context.now)
        transaction.updateData(
            departParentFamilyUpdate(family: family, userId: context.userId, nowDate: context.now, now: now),
            forDocument: context.familyRef
        )
        transaction.updateData(departParentMemberUpdate(userId: context.userId, now: now), forDocument: context.memberRef)
        transaction.updateData(departParentUserUpdate(now: now), forDocument: context.userRef)
    }

    nonisolated static func validateDepartParentPreconditions(
        family: [String: Any],
        member: [String: Any],
        user: [String: Any],
        familyId: String,
        memberId: String,
        userId: String
    ) throws {
        guard family["deleted_at"] == nil || family["deleted_at"] is NSNull else {
            throw departParentError("Family is already pending deletion.")
        }
        guard member["role"] as? String == MemberRole.parent.rawValue,
              member["user_id"] as? String == userId else {
            throw departParentError("Only the linked parent member can leave this family.")
        }
        guard user["family_id"] as? String == familyId,
              user["member_id"] as? String == memberId else {
            throw departParentError("User is not linked to this parent member.")
        }
        let userIds = (family["user_ids"] as? [String]) ?? []
        let activeParentUserIds = (family["active_parent_user_ids"] as? [String]) ?? []
        guard userIds.contains(userId),
              activeParentUserIds.contains(userId) else {
            throw departParentError("Parent is not active in this family.")
        }
    }

    nonisolated static func departParentFamilyUpdate(
        family: [String: Any],
        userId: String,
        nowDate: Date,
        now: Timestamp
    ) -> [String: Any] {
        let userIds = (family["user_ids"] as? [String]) ?? []
        let activeParentUserIds = (family["active_parent_user_ids"] as? [String]) ?? []
        var update: [String: Any] = [
            "user_ids": userIds.filter { $0 != userId },
            "active_parent_user_ids": activeParentUserIds.filter { $0 != userId },
            "archived_parent_user_ids": uniqueStrings(
                ((family["archived_parent_user_ids"] as? [String]) ?? []) + [userId]
            ),
            "updated_at": now
        ]
        if (update["active_parent_user_ids"] as? [String])?.isEmpty == true {
            let scheduled = Calendar(identifier: .gregorian)
                .date(byAdding: .day, value: 30, to: nowDate) ?? nowDate
            update["deleted_at"] = now
            update["scheduled_hard_delete_at"] = Timestamp(date: scheduled)
            update["deletion_requested_by"] = userId
        }
        return update
    }

    nonisolated static func departParentMemberUpdate(userId: String, now: Timestamp) -> [String: Any] {
        [
            "archived_at": now,
            "archived_by": userId,
            "deletion_reason": "selfLeft",
            "deleted_at": NSNull(),
            "scheduled_hard_delete_at": NSNull(),
            "updated_at": now
        ]
    }

    nonisolated static func departParentUserUpdate(now: Timestamp) -> [String: Any] {
        [
            "family_id": NSNull(),
            "member_id": NSNull(),
            "updated_at": now
        ]
    }

    nonisolated static func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    nonisolated private static func departParentError(_ message: String) -> NSError {
        NSError(
            domain: "FamilyRepositoryDepartParent",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
