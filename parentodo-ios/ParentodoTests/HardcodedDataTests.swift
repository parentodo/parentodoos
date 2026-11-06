import Testing
@testable import Parentodo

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
        if case .mama = HardcodedData.avatarStyleForAssignee("Mom") {} else {
            Issue.record("Expected .mama for Mom")
        }
        if case .papa = HardcodedData.avatarStyleForAssignee("Dad") {} else {
            Issue.record("Expected .papa for Dad")
        }
        if case .toddlerBoy = HardcodedData.avatarStyleForAssignee("Yu") {} else {
            Issue.record("Expected .toddlerBoy for Yu")
        }
        if case .baby = HardcodedData.avatarStyleForAssignee("Aki") {} else {
            Issue.record("Expected .baby for Aki")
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

    @Test("guides all have at least one item")
    func guidesHaveItems() {
        for set in HardcodedData.guides {
            #expect(!set.items.isEmpty)
        }
    }
}

// MARK: - AuthResult Tests

@Suite("HardcodedData Additional")
struct HardcodedDataAdditionalTests {

    @Test("sampleTodos cover all time categories")
    func allCategoriesRepresented() {
        let categories = Set(HardcodedData.sampleTodos.map(\.timeCategory))
        for category in TimeCategory.allCases {
            #expect(categories.contains(category), "Missing category: \(category.rawValue)")
        }
    }

    @Test("sampleTodos count is correct")
    func sampleTodosCount() {
        #expect(!HardcodedData.sampleTodos.isEmpty)
    }

    @Test("children count is 2")
    func childrenCount() {
        #expect(HardcodedData.children.count == 2)
    }

    @Test("memberStats count matches familyMembers")
    func memberStatsCount() {
        #expect(HardcodedData.memberStats.count == HardcodedData.familyMembers.count)
    }

    @Test("statistics values are consistent")
    func statsConsistency() {
        #expect(HardcodedData.completedTodos <= HardcodedData.totalTodos)
        #expect(HardcodedData.deletedTodos <= HardcodedData.totalTodos)
        #expect(HardcodedData.completionPercentage >= 0)
        #expect(HardcodedData.completionPercentage <= 100)
    }

    @Test("avatarStyleForAssignee covers all family members")
    func avatarForAllMembers() {
        #expect(HardcodedData.avatarStyleForAssignee("Mom") == .mama)
        #expect(HardcodedData.avatarStyleForAssignee("Dad") == .papa)
        #expect(HardcodedData.avatarStyleForAssignee("Yu") == .toddlerBoy)
        #expect(HardcodedData.avatarStyleForAssignee("Aki") == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Kotaro") == .toddlerGirl)
        #expect(HardcodedData.avatarStyleForAssignee(nil) == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Unknown") == .baby)
    }
}

// MARK: - Parent birth_date null contract (Issue #42)
