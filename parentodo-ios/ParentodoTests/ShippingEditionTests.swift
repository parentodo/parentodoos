import Testing
@testable import Parentodo

/// The v1 shipping edition offers no Guide entry point: the session builds its store parked.
@Suite("Shipping edition")
@MainActor
struct ShippingEditionTests {
    @Test("a parked store offers no Guide entry point")
    func parkedStoreHasNoGuideEntry() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository(), guideAvailability: .parked)
        #expect(store.guides == nil)
    }

    @Test("an offered store exposes the Guide entry point")
    func offeredStoreHasGuideEntry() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository(), guideAvailability: .offered)
        #expect(store.guides != nil)
    }
}
