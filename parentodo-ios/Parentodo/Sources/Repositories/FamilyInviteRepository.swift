import Foundation
@preconcurrency import FirebaseFirestore

extension FamilyRepository {
    func createInvite(familyId: String, userId: String) async throws -> InviteResult {
        try await callCreateFamilyInvite(familyId: familyId, userId: userId)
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
