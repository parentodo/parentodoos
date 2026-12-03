import Foundation
import Testing
@testable import Parentodo

@MainActor
@Suite("Status store Guide stats (reattach seam)")
struct StatusGuidesTests {
    private func store(guides: [Guide], records: [GuideRecord]) -> FamilyDataStore {
        let store = FamilyDataStore()
        store.availableGuides = guides
        store.activeGuides = records
        return store
    }

    @Test("lists only the Guides the family subscribes to, in bundle order")
    func subscribedGuidesOnly() throws {
        let guides = Array(GuideLoader.loadAllUnfiltered().prefix(3))
        try #require(guides.count == 3, "three bundled Guides")
        let store = store(guides: guides, records: [
            GuideRecord(id: "r2", sourceGuideId: guides[2].id, anchorType: .birthDate),
            GuideRecord(id: "r0", sourceGuideId: guides[0].id, anchorType: .birthDate)
        ])

        #expect(store.statusGuides.map(\.id) == [guides[0].id, guides[2].id])
    }

    @Test("an unsubscribed Guide has no row")
    func unsubscribedGuideDropsOut() throws {
        let guides = Array(GuideLoader.loadAll(region: "JP").prefix(2))
        try #require(guides.count == 2, "two bundled JP Guides")
        let store = store(guides: guides, records: [
            GuideRecord(id: "r0", sourceGuideId: guides[0].id, anchorType: .birthDate),
            GuideRecord(id: "r1", sourceGuideId: guides[1].id, anchorType: .birthDate, unsubscribedAt: Date())
        ])

        #expect(store.statusGuides.map(\.id) == [guides[0].id])
    }

    @Test("a family with no Guides has no Guide rows")
    func noSubscriptionsNoRows() {
        let store = store(guides: GuideLoader.loadAll(region: "JP"), records: [])

        #expect(store.statusGuides.isEmpty)
    }
}
