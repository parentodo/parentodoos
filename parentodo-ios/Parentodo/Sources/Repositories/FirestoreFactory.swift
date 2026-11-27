import FirebaseFirestore

/// How the app reaches one Firestore database: which SDK instance, which host, which cache.
struct FirestoreSettingsPlan: Equatable {
    enum Cache: Equatable {
        case memory
        case persistent
    }

    /// nil is the SDK's unnamed instance, the one the emulator serves as "(default)".
    let namedDatabase: String?
    let emulatorHost: String?
    let cache: Cache

    static func make(database: String, useEmulators: Bool) -> Self {
        useEmulators
            ? Self(namedDatabase: nil, emulatorHost: EmulatorEndpoints.firestoreHost, cache: .memory)
            : Self(namedDatabase: database, emulatorHost: nil, cache: .persistent)
    }
}

/// The single door to the Firestore SDK. Settings can only be applied before an instance's first
/// use, so every instance is made and configured here, once per database.
@MainActor
enum FirestoreFactory {
    private static var instances: [String: Firestore] = [:]

    static func configured(database: String) -> Firestore {
        if let existing = instances[database] { return existing }
        let plan = FirestoreSettingsPlan.make(database: database, useEmulators: UserRepository.useEmulators)
        let firestore = plan.namedDatabase.map { Firestore.firestore(database: $0) } ?? Firestore.firestore()
        let settings = firestore.settings
        if let host = plan.emulatorHost {
            settings.host = host
            settings.isSSLEnabled = false
        }
        switch plan.cache {
        case .memory: settings.cacheSettings = FirestoreCachePolicy.emulatorCacheSettings()
        case .persistent: settings.cacheSettings = FirestoreCachePolicy.productionCacheSettings()
        }
        firestore.settings = settings
        instances[database] = firestore
        return firestore
    }

    /// Ends every instance handed out and deletes its local cache. A terminated instance cannot be
    /// used again, so whoever holds one must be replaced; the next configured(database:) makes a new one.
    /// An instance is forgotten only after it has ended: a caller that arrives meanwhile gets the ending
    /// instance and its "terminated" error, not a new instance whose cache is about to be cleared.
    static func terminateAndClearAll() async {
        for (database, firestore) in instances {
            do {
                try await firestore.terminate()
                try await firestore.clearPersistence()
            } catch {
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "terminateFirestore"]))
            }
            instances[database] = nil
        }
    }
}
