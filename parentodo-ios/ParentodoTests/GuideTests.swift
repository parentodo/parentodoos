import Testing
@testable import Parentodo

@Suite("Guide")
struct GuideTests {

    @Test("guide identity is UUID-based")
    func identity() {
        let set1 = HardcodedData.guides[0]
        let set2 = HardcodedData.guides[1]
        #expect(set1 != set2)
        #expect(set1 == set1)
    }

    @Test("activeGuides has 3 items")
    func activeSets() {
        #expect(HardcodedData.activeGuides.count == 3)
    }

    @Test("guides count is 12")
    func allSetsCount() {
        #expect(HardcodedData.guides.count == 12)
    }
}

// MARK: - FamilyMember Tests
