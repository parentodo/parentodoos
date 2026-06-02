import FirebaseFirestore

enum FirestoreCachePolicy {
    static func productionCacheSettings() -> PersistentCacheSettings {
        PersistentCacheSettings()
    }

    static func emulatorCacheSettings() -> MemoryCacheSettings {
        MemoryCacheSettings()
    }

    static func applyProductionCache(to db: Firestore) {
        let settings = db.settings
        settings.cacheSettings = productionCacheSettings()
        db.settings = settings
    }
}
