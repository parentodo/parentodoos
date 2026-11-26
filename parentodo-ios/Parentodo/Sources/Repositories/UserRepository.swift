import Foundation
import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

@MainActor
protocol UserRepositoryProtocol: Sendable {
    func createOrUpdateUser(from authResult: AuthResult) async throws
    func checkOnboarded(uid: String) async -> Bool
    func setOnboarded(uid: String) async throws
    func fetchFamilyId(uid: String) async throws -> String?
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

    /// Use Firestore.firestore() (no database arg) for emulators — the named
    /// variant Firestore.firestore(database: "(default)") is a separate singleton.
    static var firestoreDB: Firestore {
        if useEmulators { return Firestore.firestore() }
        return Firestore.firestore(database: databaseName)
    }

    private lazy var db = Self.firestoreDB
    private let collectionName = "users"

    func createOrUpdateUser(from authResult: AuthResult) async throws {
        let uid = authResult.uid
        let docRef = db.collection(collectionName).document(uid)
        do {
            let snapshot = try await docRef.getDocument()
            if snapshot.exists {
                try await updateExistingUser(docRef: docRef)
            } else {
                try await createNewUser(docRef: docRef, authResult: authResult)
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
    private func updateExistingUser(docRef: DocumentReference) async throws {
        let updates: [String: Any] = [
            "lastLoginDate": FieldValue.serverTimestamp(),
            "locale": Locale.current.identifier,
            "updated_at": FieldValue.serverTimestamp()
        ]
        try await docRef.updateData(updates)
    }

    /// CREATE: core fields + family/member placeholders
    private func createNewUser(docRef: DocumentReference, authResult: AuthResult) async throws {
        let fields: [String: Any] = [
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
        try await docRef.setData(fields)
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
