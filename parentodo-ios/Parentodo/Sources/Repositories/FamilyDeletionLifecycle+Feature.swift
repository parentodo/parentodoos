import Foundation
@preconcurrency import FirebaseFirestore

struct DepartParentValidationContext {
    let family: [String: Any]
    let member: [String: Any]
    let user: [String: Any]
    let familyId: String
    let memberId: String
    let userId: String
}

extension FamilyRepository {
    nonisolated static func makeDepartParentTransactionBlock(
        _ context: DepartParentTransactionContext
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [context] transaction, errorPointer -> sending Any? in
            do {
                try applyDepartParentTransaction(transaction: transaction, context: context)
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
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
        let validation = DepartParentValidationContext(
            family: family,
            member: member,
            user: user,
            familyId: context.familyRef.documentID,
            memberId: context.memberId,
            userId: context.userId
        )
        try validateDepartParentPreconditions(validation)
        let now = Timestamp(date: context.now)
        transaction.updateData(
            departParentFamilyUpdate(
                family: family,
                userId: context.userId,
                nowDate: context.now,
                now: now
            ),
            forDocument: context.familyRef
        )
        transaction.updateData(
            departParentMemberUpdate(userId: context.userId, now: now),
            forDocument: context.memberRef
        )
        transaction.updateData(departParentUserUpdate(now: now), forDocument: context.userRef)
    }

    nonisolated static func validateDepartParentPreconditions(
        _ context: DepartParentValidationContext
    ) throws {
        guard context.family["deleted_at"] == nil || context.family["deleted_at"] is NSNull else {
            throw departParentError("Family is already pending deletion.")
        }
        guard context.member["role"] as? String == MemberRole.parent.rawValue,
              context.member["user_id"] as? String == context.userId else {
            throw departParentError("Only the linked parent member can leave this family.")
        }
        guard context.user["family_id"] as? String == context.familyId,
              context.user["member_id"] as? String == context.memberId else {
            throw departParentError("User is not linked to this parent member.")
        }
        let userIds = (context.family["user_ids"] as? [String]) ?? []
        let activeParentUserIds = (context.family["active_parent_user_ids"] as? [String]) ?? []
        guard userIds.contains(context.userId),
              activeParentUserIds.contains(context.userId) else {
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

    nonisolated static func departParentMemberUpdate(
        userId: String,
        now: Timestamp
    ) -> [String: Any] {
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
