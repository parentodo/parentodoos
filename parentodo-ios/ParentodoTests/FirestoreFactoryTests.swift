import Foundation
import Testing
@testable import Parentodo

@Suite("FirestoreFactory")
struct FirestoreFactoryTests {
    @Test("The emulator uses the unnamed instance, the emulator host and a memory cache")
    func emulatorPlan() {
        let plan = FirestoreSettingsPlan.make(database: "(default)", useEmulators: true)
        #expect(plan == FirestoreSettingsPlan(
            namedDatabase: nil, emulatorHost: EmulatorEndpoints.firestoreHost, cache: .memory
        ))
    }

    @Test("A release database uses its named instance, the real host and the persistent cache")
    func productionPlan() {
        let plan = FirestoreSettingsPlan.make(database: "parentodo-prod", useEmulators: false)
        #expect(plan == FirestoreSettingsPlan(namedDatabase: "parentodo-prod", emulatorHost: nil, cache: .persistent))
    }
}
