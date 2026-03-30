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
}

// MARK: - Implementation

@MainActor
final class UserRepository: UserRepositoryProtocol {

    /// Set to `true` before creating repositories to route all Firestore
    /// traffic through the local emulator's default database.
    static var useEmulators = false

    static var databaseName: String {
        if useEmulators { return "(default)" }
        return Bundle.main.bundleIdentifier == "com.2pac.parentodo.dev"
            ? "parentodo-dev" : "parentodo-prod"
    }

    private lazy var db = Firestore.firestore(database: Self.databaseName)
    private let collectionName = "users"

    // swiftlint:disable:next cyclomatic_complexity
    func createOrUpdateUser(from authResult: AuthResult, loginCity: String?, loginCountry: String?) async throws {
        let uid = authResult.uid
        let docRef = db.collection(collectionName).document(uid)
        do {
            let snapshot = try await docRef.getDocument()

            if snapshot.exists {
                // UPDATE: only mutable fields — preserve signUpDate (AC5)
                // NOTE: attConsentStatus intentionally excluded — dedicated writer only (updateATTStatus)
                var updates: [String: Any] = [
                    "lastLoginDate": FieldValue.serverTimestamp(),
                    "locale": Locale.current.identifier
                ]
                if let city = loginCity { updates["lastLoginCity"] = city }
                if let country = loginCountry { updates["lastLoginCountry"] = country }
                updates["updated_at"] = FieldValue.serverTimestamp()
                try await docRef.updateData(updates)
            } else {
                // CREATE: core fields + family/member placeholders
                // attConsentStatus intentionally excluded — sole writer is updateATTStatus()
                var fields: [String: Any] = [
                    "uid": uid,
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
            CrashLogger.log("User: createOrUpdateUser succeeded for \(uid.prefix(8))...")
        } catch {
            CrashLogger.recordError(error, context: ["action": "createOrUpdateUser", "uid": String(uid.prefix(8))])
            throw error
        }
    }

    func updateATTStatus(uid: String, status: String) async throws {
        do {
            try await db.collection(collectionName).document(uid).updateData([
                "attConsentStatus": status,
                "updated_at": FieldValue.serverTimestamp()
            ])
            CrashLogger.log("User: ATT status updated to \(status)")
        } catch {
            CrashLogger.recordError(error, context: ["action": "updateATTStatus", "uid": String(uid.prefix(8))])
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
