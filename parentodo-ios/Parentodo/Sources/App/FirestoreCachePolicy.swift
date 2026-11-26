import FirebaseFirestore

enum FirestoreCachePolicy {
    static func productionCacheSettings() -> PersistentCacheSettings {
        PersistentCacheSettings()
    }

    static func emulatorCacheSettings() -> MemoryCacheSettings {
        MemoryCacheSettings()
    }
}
