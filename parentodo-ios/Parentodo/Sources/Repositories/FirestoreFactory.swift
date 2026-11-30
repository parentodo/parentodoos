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

/// The Firestore instances handed out, and the ones whose cache clear failed (review acct-del-ios r5 F1). A cache
/// that could not be cleared keeps its instance here, so the next clear tries it again.
@MainActor
final class FirestoreInstanceLedger<Store: AnyObject> {
    private(set) var live: [String: Store] = [:]
    private(set) var uncleared: [String: Store] = [:]
    private let end: @MainActor (Store) async throws -> Void
    private let clear: @MainActor (Store) async throws -> Void

    init(
        end: @escaping @MainActor (Store) async throws -> Void,
        clear: @escaping @MainActor (Store) async throws -> Void
    ) {
        self.end = end
        self.clear = clear
    }

    func instance(for key: String, make: () -> Store) -> Store {
        if let existing = live[key] { return existing }
        let made = make()
        live[key] = made
        return made
    }

    /// Ends every live instance and deletes its local cache. Returns true when no cache is left on the device.
    func endAndClearAll() async -> Bool {
        for (key, store) in uncleared where await clearSucceeds(store) {
            uncleared[key] = nil
        }
        for (key, store) in live {
            do {
                try await end(store)
            } catch {
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "terminateFirestore"]))
            }
            if !(await clearSucceeds(store)) { uncleared[key] = store }
            live[key] = nil
        }
        return uncleared.isEmpty
    }

    private func clearSucceeds(_ store: Store) async -> Bool {
        do {
            try await clear(store)
            return true
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "clearFirestoreCache"]))
            return false
        }
    }
}

/// The single door to the Firestore SDK. Settings can only be applied before an instance's first
/// use, so every instance is made and configured here, once per database.
@MainActor
enum FirestoreFactory {
    private static let ledger = FirestoreInstanceLedger<Firestore>(
        end: { try await $0.terminate() },
        clear: { try await $0.clearPersistence() }
    )

    static func configured(database: String) -> Firestore {
        ledger.instance(for: database) {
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
            return firestore
        }
    }

    /// Ends every instance handed out and deletes its local cache. A terminated instance cannot be
    /// used again, so whoever holds one must be replaced; the next configured(database:) makes a new one.
    /// An instance is forgotten only after it has ended: a caller that arrives meanwhile gets the ending
    /// instance and its "terminated" error, not a new instance whose cache is about to be cleared.
    /// Returns false when a cache could not be cleared; that instance is kept and the next call tries again.
    @discardableResult
    static func terminateAndClearAll() async -> Bool {
        await ledger.endAndClearAll()
    }
}
