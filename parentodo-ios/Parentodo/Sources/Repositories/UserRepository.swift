import Foundation
import FirebaseFirestore

// MARK: - Protocol (Foundation-only types)

@MainActor
protocol UserRepositoryProtocol: Sendable {
    func createOrUpdateUser(from authResult: AuthResult, attStatus: String) async throws
    func updateATTStatus(uid: String, status: String) async throws
    func checkOnboarded(uid: String) async -> Bool
    func setOnboarded(uid: String) async throws
}

// MARK: - Implementation

@MainActor
final class UserRepository: UserRepositoryProtocol {
    private lazy var db = Firestore.firestore()

    /// Collection name determined at runtime by bundle ID.
    /// Consistent with existing plist-copy mechanism (project.yml Firebase script).
    private var collectionName: String {
        Bundle.main.bundleIdentifier == "com.2pac.parentodo.dev"
            ? "parentodo_users_dev"
            : "parentodo_users_prod"
    }

    func createOrUpdateUser(from authResult: AuthResult, attStatus: String) async throws {
        let uid = authResult.uid
        let docRef = db.collection(collectionName).document(uid)
        do {
            let snapshot = try await docRef.getDocument()

            if snapshot.exists {
                // UPDATE: only mutable fields — preserve signUpDate (AC5)
                // NOTE: attConsentStatus intentionally excluded — dedicated writer only (updateATTStatus)
                try await docRef.updateData([
                    "lastLoginDate": FieldValue.serverTimestamp(),
                    "locale": Locale.current.identifier
                ])
            } else {
                // CREATE: all 9 fields (AC4)
                try await docRef.setData([
                    "uid": uid,
                    "email": authResult.email ?? "",
                    "displayName": authResult.displayName ?? "",
                    "photoURL": authResult.photoURL?.absoluteString ?? "",
                    "authProvider": authResult.providerID,
                    "signUpDate": FieldValue.serverTimestamp(),
                    "lastLoginDate": FieldValue.serverTimestamp(),
                    "attConsentStatus": attStatus,
                    "locale": Locale.current.identifier
                ])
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
                "attConsentStatus": status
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
            "onboarded": true
        ])
    }
}
