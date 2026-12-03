import Testing
@testable import Parentodo

@Suite("MainTab")
struct MainTabTests {

    @Test("all tabs have non-empty title and icon")
    func tabProperties() {
        for tab in MainTab.allCases {
            #expect(!tab.title.isEmpty)
            #expect(!tab.icon.isEmpty)
        }
    }

    @Test("tab count is 3")
    func tabCount() {
        #expect(MainTab.allCases.count == 3)
    }

    @Test("rawValues keep their historical numbering after Activity removal")
    func rawValues() {
        #expect(MainTab.home.rawValue == 0)
        #expect(MainTab.status.rawValue == 3)
        #expect(MainTab.setting.rawValue == 4)
    }
}

// MARK: - MemberStat Tests
