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

    @Test("tab count is 5")
    func tabCount() {
        #expect(MainTab.allCases.count == 5)
    }

    @Test("rawValues are sequential from 0")
    func rawValues() {
        #expect(MainTab.home.rawValue == 0)
        #expect(MainTab.contents.rawValue == 1)
        #expect(MainTab.activity.rawValue == 2)
        #expect(MainTab.status.rawValue == 3)
        #expect(MainTab.setting.rawValue == 4)
    }
}

// MARK: - MemberStat Tests
