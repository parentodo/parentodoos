import Foundation
import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

struct ChildInput {
    let name: String
    let gender: String
    let birthDate: Date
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

@MainActor
protocol FamilyRepositoryProtocol: Sendable {
    func createFamily(userId: String, memberName: String, gender: String, birthDate: Date?, children: [ChildInput]) async throws -> String
    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]]
    func createInvite(familyId: String, userId: String) async throws -> String
    func lookupInvite(token: String) async throws -> Invite?
    func lookupInviteByShortCode(_ code: String) async throws -> Invite?
    func joinFamily(familyId: String, userId: String, inviteToken: String, children: [ChildInput]) async throws
}

// MARK: - Implementation

@MainActor
final class FamilyRepository: FamilyRepositoryProtocol {
    private lazy var db = Firestore.firestore(database: UserRepository.databaseName)

    func createFamily(userId: String, memberName: String, gender: String, birthDate: Date?, children: [ChildInput]) async throws -> String {
        let familyRef = db.collection("family").document()
        let parentMemberRef = familyRef.collection("members").document()
        let userRef = db.collection("users").document(userId)

        let batch = db.batch()

        // birth_date: explicit null (NSNull) when not provided, so the field
        // exists in Firestore and `where birth_date == null` queries work.
        let birthDateValue: Any = birthDate.map { Timestamp(date: $0) } ?? NSNull()

        batch.setData(["created_by": userId, "user_ids": [userId]], forDocument: familyRef)
        batch.setData([
            "name": memberName,
            "gender": gender,
            "birth_date": birthDateValue,
            "role": "parent",
            "user_id": userId
        ], forDocument: parentMemberRef)

        for child in children {
            let childRef = familyRef.collection("members").document()
            batch.setData([
                "name": child.name,
                "gender": child.gender,
                "birth_date": Timestamp(date: child.birthDate),
                "role": "child",
                "user_id": NSNull()
            ], forDocument: childRef)
        }

        batch.updateData([
            "family_id": familyRef.documentID,
            "member_id": parentMemberRef.documentID
        ], forDocument: userRef)

        try await batch.commit()
        return familyRef.documentID
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .whereField("birth_date", isEqualTo: NSNull())
            .getDocuments()
        return snapshot.documents.map { $0.data() }
    }

    // MARK: - Invite

    func createInvite(familyId: String, userId: String) async throws -> String {
        let inviteRef = db.collection("family").document(familyId)
            .collection("invites").document()
        let token = inviteRef.documentID
        let shortCode = String(token.suffix(6))
        let expiresAt = Calendar.current.date(byAdding: .day, value: 7, to: Date())!

        try await inviteRef.setData([
            "token": token,
            "family_id": familyId,
            "created_by": userId,
            "short_code": shortCode,
            "expires_at": Timestamp(date: expiresAt),
            "used": false,
            "used_by": NSNull()
        ])
        return token
    }

    func lookupInvite(token: String) async throws -> Invite? {
        // Query by "token" field (new invites have this).
        // collectionGroup + FieldPath.documentID() requires a full document path,
        // but we only have the bare token string — so we use a regular field.
        let snapshot = try await db.collectionGroup("invites")
            .whereField("token", isEqualTo: token)
            .whereField("used", isEqualTo: false)
            .limit(to: 1)
            .getDocuments()

        if let doc = snapshot.documents.first {
            return inviteFromDocument(doc)
        }

        // Fallback: invites created before the "token" field was added
        // can be found by short_code (last 6 chars of the token).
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

    func joinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let inviteRef = familyRef.collection("invites").document(inviteToken)
        let userRef = db.collection("users").document(userId)

        // Pre-validate: read invite and user before batch write
        let inviteSnap = try await inviteRef.getDocument()
        guard let inviteData = inviteSnap.data() else {
            throw InviteError.inviteNotFound
        }
        guard inviteData["used"] as? Bool == false else {
            throw InviteError.inviteAlreadyUsed
        }
        if let expiresAt = (inviteData["expires_at"] as? Timestamp)?.dateValue(),
           expiresAt < Date() {
            throw InviteError.inviteExpired
        }

        let userSnap = try await userRef.getDocument()
        if let existingFamilyId = userSnap.data()?["family_id"],
           !(existingFamilyId is NSNull) {
            throw InviteError.alreadyInFamily
        }

        // Batch write: all mutations atomically
        let parentMemberRef = familyRef.collection("members").document()
        let batch = db.batch()

        batch.updateData(
            ["user_ids": FieldValue.arrayUnion([userId])],
            forDocument: familyRef
        )
        batch.setData([
            "name": "",
            "gender": "",
            "birth_date": NSNull(),
            "role": "parent",
            "user_id": userId
        ], forDocument: parentMemberRef)

        for child in children {
            let childRef = familyRef.collection("members").document()
            batch.setData([
                "name": child.name,
                "gender": child.gender,
                "birth_date": Timestamp(date: child.birthDate),
                "role": "child",
                "user_id": NSNull()
            ], forDocument: childRef)
        }

        batch.updateData([
            "family_id": familyId,
            "member_id": parentMemberRef.documentID
        ], forDocument: userRef)

        batch.updateData([
            "used": true,
            "used_by": userId
        ], forDocument: inviteRef)

        try await batch.commit()
    }

    // MARK: - Helpers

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
}
