import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Firestore Cache Policy")
struct FirestoreCachePolicyTests {
    @Test("production uses persistent local cache for offline queue support")
    func productionUsesPersistentCache() {
        let settings: Any = FirestoreCachePolicy.productionCacheSettings()
        #expect(settings is PersistentCacheSettings)
    }

    @Test("emulator tests keep memory cache isolation")
    func emulatorUsesMemoryCache() {
        let settings: Any = FirestoreCachePolicy.emulatorCacheSettings()
        #expect(settings is MemoryCacheSettings)
    }
}


@Suite("Firestore Sync Recovery Policy")
struct FirestoreSyncRecoveryPolicyTests {
    @Test("recovery nudge starts inside 2-5 second scenario window")
    func recoveryWindow() {
        #expect(FirestoreSyncRecoveryPolicy.startsWithinScenarioWindow())
        #expect(FirestoreSyncRecoveryPolicy.recoveryDelay == 2)
        #expect(FirestoreSyncRecoveryPolicy.maximumExpectedStartDelay == 5)
    }
}
