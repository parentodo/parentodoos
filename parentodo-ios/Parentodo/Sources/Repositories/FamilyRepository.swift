import Foundation
import FirebaseAuth
import FirebaseCore
@preconcurrency import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

struct ChildInput {
    let name: String
    let gender: String
    let birthDate: Date
    let isBorn: Bool
}

struct FamilyCreationResult: Sendable {
    let familyId: String
    let childMemberIds: [String]  // ordered same as input children
}

struct JoinFamilyResult: Sendable {
    let familyId: String
    let parentMemberId: String
    let childMemberIds: [String]
}

struct InviteResult: Sendable {
    let token: String
    let shortCode: String
}

struct Invite: Sendable {
    let token: String
    let familyId: String
    let shortCode: String
    let createdBy: String
    let expiresAt: Date
    let used: Bool
}

enum InviteError: Error {
    case inviteExpired
    case inviteAlreadyUsed
    case inviteNotFound
    case alreadyInFamily
    case familyNotFound
}

struct DepartParentTransactionContext {
    let familyRef: DocumentReference
    let memberRef: DocumentReference
    let userRef: DocumentReference
    let memberId: String
    let userId: String
    let now: Date
}

@MainActor
protocol FamilyRepositoryProtocol: Sendable {
    func createFamily(
        userId: String, memberName: String, gender: String,
        birthDate: Date?, children: [ChildInput]
    ) async throws -> FamilyCreationResult
    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]]
    func createInvite(familyId: String, userId: String) async throws -> InviteResult
    func lookupInvite(token: String) async throws -> Invite?
    func lookupInviteByShortCode(_ code: String) async throws -> Invite?
    func createExtendedMember(familyId: String, label: String) async throws -> FamilyMemberInfo
    func joinFamily(
        familyId: String, userId: String,
        inviteToken: String, children: [ChildInput]
    ) async throws -> JoinFamilyResult
    func archiveMember(familyId: String, memberId: String, userId: String, reason: String) async throws
    func restoreMember(familyId: String, memberId: String) async throws
    func departParent(familyId: String, memberId: String, userId: String) async throws
}

// MARK: - Implementation

@MainActor
final class FamilyRepository: FamilyRepositoryProtocol {
    lazy var db = UserRepository.firestoreDB

    func createFamily(
        userId: String, memberName: String, gender: String,
        birthDate: Date?, children: [ChildInput]
    ) async throws -> FamilyCreationResult {
        let familyRef = db.collection("family").document()
        let parentMemberRef = familyRef.collection("members").document()
        let userRef = db.collection("users").document(userId)

        let batch = db.batch()
        let birthDateValue: Any = birthDate.map { Timestamp(date: $0) } ?? NSNull()

        batch.setData([
            "created_by": userId,
            "user_ids": [userId],
            "active_parent_user_ids": [userId],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: familyRef)
        batch.setData([
            "name": memberName, "gender": gender,
            "birth_date": birthDateValue,
            "role": "parent", "user_id": userId,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: parentMemberRef)

        let childMemberIds = addChildMembers(to: batch, familyRef: familyRef, children: children)

        batch.updateData([
            "family_id": familyRef.documentID,
            "member_id": parentMemberRef.documentID,
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: userRef)

        try await batch.commit()
        return FamilyCreationResult(
            familyId: familyRef.documentID,
            childMemberIds: childMemberIds
        )
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .whereField("birth_date", isEqualTo: NSNull())
            .getDocuments()
        return snapshot.documents.map { $0.data() }
    }

    func createExtendedMember(familyId: String, label: String) async throws -> FamilyMemberInfo {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "FamilyRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Enter a label before adding an extended member."]
            )
        }

        let ref = db.collection("family").document(familyId)
            .collection("members").document()
        try await ref.setData([
            "name": trimmed,
            "role": MemberRole.extended.rawValue,
            "gender": "unknown",
            "is_born": true,
            "birth_date": NSNull(),
            "anchors": [],
            "user_id": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "scheduled_hard_delete_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])

        return FamilyMemberInfo(
            id: ref.documentID,
            name: trimmed,
            role: MemberRole.extended.rawValue,
            gender: "unknown",
            isBorn: true,
            birthDate: nil
        )
    }

    // MARK: - Join Family

    func joinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            return try await callAcceptJoinFamily(
                familyId: familyId,
                userId: userId,
                inviteToken: inviteToken,
                children: children
            )
        }
        return try await joinFamilyDirectlyForTesting(
            familyId: familyId,
            userId: userId,
            inviteToken: inviteToken,
            children: children
        )
    }

    private func joinFamilyDirectlyForTesting(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        let familyRef = db.collection("family").document(familyId)
        let inviteRef = familyRef.collection("invites").document(inviteToken)
        let userRef = db.collection("users").document(userId)

        try await validateJoinPreconditions(inviteRef: inviteRef, userRef: userRef)

        let parentMemberRef = familyRef.collection("members").document()
        let batch = db.batch()

        batch.updateData([
            "user_ids": FieldValue.arrayUnion([userId]),
            "active_parent_user_ids": FieldValue.arrayUnion([userId]),
            "archived_parent_user_ids": FieldValue.arrayRemove([userId]),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: familyRef)
        batch.setData([
            "name": "", "gender": "", "birth_date": NSNull(),
            "role": "parent", "user_id": userId,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: parentMemberRef)

        let childMemberIds = addChildMembers(to: batch, familyRef: familyRef, children: children)

        batch.updateData([
            "family_id": familyId,
            "member_id": parentMemberRef.documentID,
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: userRef)
        batch.updateData([
            "used": true, "used_by": userId,
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: inviteRef)

        try await batch.commit()
        return JoinFamilyResult(
            familyId: familyId,
            parentMemberId: parentMemberRef.documentID,
            childMemberIds: childMemberIds
        )
    }

    func archiveMember(familyId: String, memberId: String, userId: String, reason: String) async throws {
        try await db.collection("family").document(familyId)
            .collection("members").document(memberId)
            .updateData([
                "archived_at": FieldValue.serverTimestamp(),
                "archived_by": userId,
                "deletion_reason": reason,
                "updated_at": FieldValue.serverTimestamp()
            ])
    }

    func restoreMember(familyId: String, memberId: String) async throws {
        try await db.collection("family").document(familyId)
            .collection("members").document(memberId)
            .updateData([
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deletion_reason": NSNull(),
                "updated_at": FieldValue.serverTimestamp()
            ])
    }

    func departParent(
        familyId: String,
        memberId: String,
        userId: String
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let context = DepartParentTransactionContext(
            familyRef: familyRef,
            memberRef: familyRef.collection("members").document(memberId),
            userRef: db.collection("users").document(userId),
            memberId: memberId,
            userId: userId,
            now: Date()
        )
        nonisolated(unsafe) let transactionBlock = Self.makeDepartParentTransactionBlock(context)
        _ = try await db.runTransaction(transactionBlock)
    }

    // MARK: - Private Helpers

    /// Pre-validate: read invite and user concurrently before batch write
    private func validateJoinPreconditions(
        inviteRef: DocumentReference, userRef: DocumentReference
    ) async throws {
        async let inviteSnap = inviteRef.getDocument()
        async let userSnap = userRef.getDocument()
        let (invite, user) = try await (inviteSnap, userSnap)

        guard let inviteData = invite.data() else {
            throw InviteError.inviteNotFound
        }
        guard inviteData["used"] as? Bool == false else {
            throw InviteError.inviteAlreadyUsed
        }
        if let expiresAt = (inviteData["expires_at"] as? Timestamp)?.dateValue(),
           expiresAt < Date() {
            throw InviteError.inviteExpired
        }
        if let existingFamilyId = user.data()?["family_id"],
           !(existingFamilyId is NSNull) {
            throw InviteError.alreadyInFamily
        }
    }

    /// Add child member documents to a batch write, returns child member IDs in order.
    @discardableResult
    private func addChildMembers(
        to batch: WriteBatch,
        familyRef: DocumentReference,
        children: [ChildInput]
    ) -> [String] {
        var childIds: [String] = []
        for child in children {
            let childRef = familyRef.collection("members").document()
            childIds.append(childRef.documentID)
            batch.setData([
                "name": child.name, "gender": child.gender,
                "birth_date": Timestamp(date: child.birthDate),
                "is_born": child.isBorn,
                "role": "child", "user_id": NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: childRef)
        }
        return childIds
    }

    // MARK: - Invite

    func createInvite(familyId: String, userId: String) async throws -> InviteResult {
        let inviteRef = db.collection("family").document(familyId)
            .collection("invites").document()
        let token = inviteRef.documentID
        let shortCode = try await generateUniqueNumericCode()
        guard let expiresAt = Calendar.current.date(byAdding: .day, value: 7, to: Date()) else {
            return InviteResult(token: inviteRef.documentID, shortCode: shortCode)
        }

        try await inviteRef.setData([
            "token": token,
            "family_id": familyId,
            "created_by": userId,
            "short_code": shortCode,
            "expires_at": Timestamp(date: expiresAt),
            "used": false,
            "used_by": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return InviteResult(token: token, shortCode: shortCode)
    }

    func lookupInvite(token: String) async throws -> Invite? {
        let snapshot = try await db.collectionGroup("invites")
            .whereField("token", isEqualTo: token)
            .whereField("used", isEqualTo: false)
            .limit(to: 1)
            .getDocuments()

        if let doc = snapshot.documents.first {
            return inviteFromDocument(doc)
        }

        // Fallback: invites created before the "token" field was added
        let shortCode = String(token.suffix(6))
        return try await lookupInviteByShortCode(shortCode)
    }

    func lookupInviteByShortCode(_ code: String) async throws -> Invite? {
        let snapshot = try await db.collectionGroup("invites")
            .whereField("short_code", isEqualTo: code)
            .whereField("used", isEqualTo: false)
            .limit(to: 1)
            .getDocuments()

        guard let doc = snapshot.documents.first else { return nil }
        return inviteFromDocument(doc)
    }

    // MARK: - Invite Helpers

    private func inviteFromDocument(_ doc: QueryDocumentSnapshot) -> Invite? {
        let data = doc.data()
        guard let familyId = data["family_id"] as? String,
              let shortCode = data["short_code"] as? String,
              let createdBy = data["created_by"] as? String,
              let expiresAt = (data["expires_at"] as? Timestamp)?.dateValue(),
              let used = data["used"] as? Bool else { return nil }

        if used { return nil }
        if expiresAt < Date() { return nil }

        return Invite(
            token: doc.documentID,
            familyId: familyId,
            shortCode: shortCode,
            createdBy: createdBy,
            expiresAt: expiresAt,
            used: used
        )
    }

    private static func randomSixDigitCode() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    /// Generate a 6-digit numeric code, retrying on collision with active invites.
    private func generateUniqueNumericCode() async throws -> String {
        for _ in 0..<5 {
            let code = Self.randomSixDigitCode()
            let existing = try await db.collectionGroup("invites")
                .whereField("short_code", isEqualTo: code)
                .whereField("used", isEqualTo: false)
                .limit(to: 1)
                .getDocuments()
            if existing.documents.isEmpty {
                return code
            }
        }
        CrashLogger.debugLog("[Invite] generateUniqueNumericCode: fallback after 5 retries")
        return Self.randomSixDigitCode()
    }
}
