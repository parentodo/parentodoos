import Foundation
import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

@MainActor
protocol UserRepositoryProtocol: Sendable {
    func createOrUpdateUser(from authResult: AuthResult, loginCity: String?, loginCountry: String?) async throws
    func updateATTStatus(uid: String, status: String) async throws
    func checkOnboarded(uid: String) async -> Bool
    func setOnboarded(uid: String) async throws
    func fetchFamilyId(uid: String) async throws -> String?
    /// True when this database holds the account deletion fence `accountDeletions/{uid}`.
    func isAccountDeletionRequested(uid: String) async throws -> Bool
    /// Calls the deleteAccount callable for the signed-in user.
    func requestAccountDeletion(appleRevocation: AppleRevocation) async throws -> AccountDeletionResponse
}

// MARK: - Implementation

@MainActor
final class UserRepository: UserRepositoryProtocol {

    /// Set to `true` before creating repositories to route all Firestore
    /// traffic through the local emulator's default database.
    /// Set once at launch, read-only afterwards; URL building reads it from a nonisolated context.
    nonisolated(unsafe) static var useEmulators = false

    static var databaseName: String {
        if useEmulators { return "(default)" }
        return Bundle.main.bundleIdentifier == "com.2pac.parentodo.dev"
            ? "parentodo-dev" : "parentodo-prod"
    }

    static var firestoreDB: Firestore { FirestoreFactory.configured(database: databaseName) }

    private lazy var db = Self.firestoreDB
    private let collectionName = "users"

    func isAccountDeletionRequested(uid: String) async throws -> Bool {
        try await db.collection("accountDeletions").document(uid).getDocument().exists
    }

    func createOrUpdateUser(from authResult: AuthResult, loginCity: String?, loginCountry: String?) async throws {
        let uid = authResult.uid
        let docRef = db.collection(collectionName).document(uid)
        do {
            let snapshot = try await docRef.getDocument()
            if snapshot.exists {
                try await updateExistingUser(docRef: docRef, loginCity: loginCity, loginCountry: loginCountry)
            } else {
                try await createNewUser(
                    docRef: docRef, authResult: authResult,
                    loginCity: loginCity, loginCountry: loginCountry
                )
            }
            CrashLogger.log("User: createOrUpdateUser succeeded for \(uid.prefix(8))...")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "action": "createOrUpdateUser", "uid": String(uid.prefix(8))
            ]))
            throw error
        }
    }

    /// UPDATE: only mutable fields — preserve signUpDate (AC5)
    /// NOTE: attConsentStatus intentionally excluded — dedicated writer only (updateATTStatus)
    private func updateExistingUser(
        docRef: DocumentReference, loginCity: String?, loginCountry: String?
    ) async throws {
        var updates: [String: Any] = [
            "lastLoginDate": FieldValue.serverTimestamp(),
            "locale": Locale.current.identifier,
            "updated_at": FieldValue.serverTimestamp()
        ]
        if let city = loginCity { updates["lastLoginCity"] = city }
        if let country = loginCountry { updates["lastLoginCountry"] = country }
        try await docRef.updateData(updates)
    }

    /// CREATE: core fields + family/member placeholders
    /// attConsentStatus intentionally excluded — sole writer is updateATTStatus()
    private func createNewUser(
        docRef: DocumentReference, authResult: AuthResult,
        loginCity: String?, loginCountry: String?
    ) async throws {
        var fields: [String: Any] = [
            "uid": authResult.uid,
            "email": authResult.email ?? "",
            "signUpDate": FieldValue.serverTimestamp(),
            "lastLoginDate": FieldValue.serverTimestamp(),
            "locale": Locale.current.identifier,
            "onboarded": false,
            "family_id": NSNull(),
            "member_id": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ]
        if let city = loginCity { fields["lastLoginCity"] = city }
        if let country = loginCountry { fields["lastLoginCountry"] = country }
        try await docRef.setData(fields)
    }

    func updateATTStatus(uid: String, status: String) async throws {
        do {
            try await db.collection(collectionName).document(uid).updateData([
                "attConsentStatus": status,
                "updated_at": FieldValue.serverTimestamp()
            ])
            CrashLogger.log("User: ATT status updated to \(status)")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "action": "updateATTStatus", "uid": String(uid.prefix(8))
            ]))
            throw error
        }
    }

    func checkOnboarded(uid: String) async -> Bool {
        do {
            let snapshot = try await db.collection(collectionName).document(uid).getDocument()
            return snapshot.data()?["onboarded"] as? Bool ?? false
        } catch {
            return false
        }
    }

    func setOnboarded(uid: String) async throws {
        try await db.collection(collectionName).document(uid).updateData([
            "onboarded": true,
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    func fetchFamilyId(uid: String) async throws -> String? {
        let snapshot = try await db.collection(collectionName).document(uid).getDocument()
        let value = snapshot.data()?["family_id"]
        if value is NSNull { return nil }
        return value as? String
    }
}
