import Testing
@testable import Parentodo

// MARK: - TimeCategory Tests

@Suite("TimeCategory")
struct TimeCategoryTests {

    @Test("All cases have non-empty displayName")
    func displayNameNotEmpty() {
        for category in TimeCategory.allCases {
            #expect(!category.displayName.isEmpty)
        }
    }

    @Test("dateLabel returns value only for today and tomorrow")
    func dateLabelOnlyTodayTomorrow() {
        #expect(TimeCategory.today.dateLabel != nil)
        #expect(TimeCategory.tomorrow.dateLabel != nil)
        #expect(TimeCategory.thisWeek.dateLabel == nil)
        #expect(TimeCategory.future.dateLabel == nil)
    }

    @Test("id matches rawValue")
    func idIsRawValue() {
        for category in TimeCategory.allCases {
            #expect(category.id == category.rawValue)
        }
    }

    @Test("allCases count", arguments: [TimeCategory.allCases])
    func caseCount(cases: [TimeCategory]) {
        #expect(cases.count == 9)
    }
}

// MARK: - HardcodedData Tests

@Suite("HardcodedData")
struct HardcodedDataTests {

    @Test("completionPercentage is calculated correctly")
    func completionPercentage() {
        let expected = HardcodedData.completedTodos * 100 / HardcodedData.totalTodos
        #expect(HardcodedData.completionPercentage == expected)
    }

    @Test("adultFamilyMembers excludes children")
    func adultMembersFilter() {
        for member in HardcodedData.adultFamilyMembers {
            #expect(member.role != .child)
        }
    }

    @Test("familyMembers contains both adults and children")
    func familyMembersComposition() {
        let roles = Set(HardcodedData.familyMembers.map(\.role))
        #expect(roles.contains(.mama))
        #expect(roles.contains(.papa))
        #expect(roles.contains(.child))
    }

    @Test("avatarStyleForAssignee returns correct styles")
    func avatarMapping() {
        // Use pattern matching since FamilyAvatarStyle isn't Equatable
        if case .mama = HardcodedData.avatarStyleForAssignee("ママ") {} else {
            Issue.record("Expected .mama for ママ")
        }
        if case .papa = HardcodedData.avatarStyleForAssignee("パパ") {} else {
            Issue.record("Expected .papa for パパ")
        }
        if case .toddlerBoy = HardcodedData.avatarStyleForAssignee("ゆう") {} else {
            Issue.record("Expected .toddlerBoy for ゆう")
        }
        if case .baby = HardcodedData.avatarStyleForAssignee("あき") {} else {
            Issue.record("Expected .baby for あき")
        }
    }

    @Test("avatarStyleForAssignee defaults to baby for nil")
    func avatarNilDefault() {
        if case .baby = HardcodedData.avatarStyleForAssignee(nil) {} else {
            Issue.record("Expected .baby for nil")
        }
    }

    @Test("avatarStyleForAssignee defaults to baby for unknown name")
    func avatarUnknownDefault() {
        if case .baby = HardcodedData.avatarStyleForAssignee("Unknown") {} else {
            Issue.record("Expected .baby for unknown")
        }
    }

    @Test("sampleTodos all have non-empty titles")
    func todoTitlesNotEmpty() {
        for todo in HardcodedData.sampleTodos {
            #expect(!todo.title.isEmpty)
        }
    }

    @Test("todoSets all have at least one item")
    func todoSetsHaveItems() {
        for set in HardcodedData.todoSets {
            #expect(!set.items.isEmpty)
        }
    }
}

// MARK: - AuthResult Tests

@Suite("AuthResult")
struct AuthResultTests {

    @Test("initializes with all fields")
    func fullInit() {
        let result = AuthResult(
            uid: "uid-123",
            email: "test@example.com",
            displayName: "Test User",
            photoURL: URL(string: "https://example.com/photo.jpg"),
            providerID: "google.com"
        )
        #expect(result.uid == "uid-123")
        #expect(result.email == "test@example.com")
        #expect(result.displayName == "Test User")
        #expect(result.photoURL?.absoluteString == "https://example.com/photo.jpg")
        #expect(result.providerID == "google.com")
    }

    @Test("optional fields can be nil")
    func nilOptionals() {
        let result = AuthResult(
            uid: "uid-456",
            email: nil,
            displayName: nil,
            photoURL: nil,
            providerID: "apple.com"
        )
        #expect(result.email == nil)
        #expect(result.displayName == nil)
        #expect(result.photoURL == nil)
    }
}

// MARK: - MainTab Tests

@Suite("MainTab")
struct MainTabTests {

    @Test("all tabs have non-empty title and icon")
    func tabProperties() {
        for tab in MainTab.allCases {
            #expect(!tab.title.isEmpty)
            #expect(!tab.icon.isEmpty)
        }
    }

    @Test("tab count is 4")
    func tabCount() {
        #expect(MainTab.allCases.count == 4)
    }

    @Test("rawValues are sequential from 0")
    func rawValues() {
        #expect(MainTab.home.rawValue == 0)
        #expect(MainTab.contents.rawValue == 1)
        #expect(MainTab.status.rawValue == 2)
        #expect(MainTab.setting.rawValue == 3)
    }
}

// MARK: - MemberStat Tests

@Suite("MemberStat")
struct MemberStatTests {

    @Test("memberStats completed never exceeds total")
    func completedNeverExceedsTotal() {
        for stat in HardcodedData.memberStats {
            #expect(stat.completed <= stat.total)
        }
    }
}
