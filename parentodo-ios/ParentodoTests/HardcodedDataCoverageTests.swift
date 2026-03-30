import Testing
@testable import Parentodo

@Suite("HardcodedData Coverage")
struct HardcodedDataCoverageTests {

    // MARK: - Sample Todos Coverage

    @Test("sampleTodos has items in all time categories")
    func allCategoriesRepresented() {
        let categories = Set(HardcodedData.sampleTodos.map(\.timeCategory))
        for category in TimeCategory.allCases {
            #expect(categories.contains(category), "Missing: \(category.rawValue)")
        }
    }

    @Test("sampleTodos reschedule items count")
    func rescheduleCount() {
        let count = HardcodedData.sampleTodos.filter { $0.timeCategory == .reschedule }.count
        #expect(count == 9)
    }

    @Test("sampleTodos today items count")
    func todayCount() {
        let count = HardcodedData.sampleTodos.filter { $0.timeCategory == .today }.count
        #expect(count == 3)
    }

    @Test("sampleTodos with timeString")
    func todosWithTimeString() {
        let withTime = HardcodedData.sampleTodos.filter { $0.timeString != nil }
        #expect(withTime.count > 0)
    }

    @Test("sampleTodos with dateString")
    func todosWithDateString() {
        let withDate = HardcodedData.sampleTodos.filter { $0.dateString != nil }
        #expect(withDate.count > 0)
    }

    @Test("sampleTodos with assignee")
    func todosWithAssignee() {
        let withAssignee = HardcodedData.sampleTodos.filter { $0.assignee != nil }
        #expect(withAssignee.count > 0)
    }

    @Test("sampleTodos with calendarSync")
    func todosWithCalendarSync() {
        let withSync = HardcodedData.sampleTodos.filter(\.hasCalendarSync)
        #expect(withSync.count > 0)
    }

    @Test("sampleTodos with label")
    func todosWithLabel() {
        let withLabel = HardcodedData.sampleTodos.filter { $0.label != nil }
        #expect(withLabel.count > 0)
    }

    // MARK: - TodoSets Coverage

    @Test("todoSets count is 12")
    func todoSetsCount() {
        #expect(HardcodedData.todoSets.count == 12)
    }

    @Test("activeTodoSets is subset of todoSets")
    func activeIsSubset() {
        let allTitles = Set(HardcodedData.todoSets.map(\.title))
        for active in HardcodedData.activeTodoSets {
            #expect(allTitles.contains(active.title))
        }
    }

    @Test("activeTodoSets titles match expected")
    func activeTitles() {
        let titles = Set(HardcodedData.activeTodoSets.map(\.title))
        #expect(titles.contains("Birth Preparation"))
        #expect(titles.contains("Postpartum Depression Care"))
        #expect(titles.contains("Vaccinations"))
    }

    @Test("todoSets have items with valid periods")
    func validPeriods() {
        for todoSet in HardcodedData.todoSets {
            for item in todoSet.items {
                #expect(!item.period.isEmpty, "Item \(item.title) has empty period")
            }
        }
    }

    // MARK: - Statistics Coverage

    @Test("totalTodos is 159")
    func totalTodos() {
        #expect(HardcodedData.totalTodos == 159)
    }

    @Test("completedTodos is 34")
    func completedTodos() {
        #expect(HardcodedData.completedTodos == 34)
    }

    @Test("deletedTodos is 8")
    func deletedTodos() {
        #expect(HardcodedData.deletedTodos == 8)
    }

    @Test("completionPercentage is calculated correctly")
    func completionPercentage() {
        let expected = 34 * 100 / 159
        #expect(HardcodedData.completionPercentage == expected)
    }

    // MARK: - Family Members Coverage

    @Test("familyMembers has children first then parents")
    func memberOrder() {
        let members = HardcodedData.familyMembers
        // First 3 are children
        #expect(members[0].role == .child)
        #expect(members[1].role == .child)
        #expect(members[2].role == .child)
        // Last 2 are parents
        #expect(members[3].role == .mama)
        #expect(members[4].role == .papa)
    }

    @Test("familyMembers has correct avatar styles")
    func memberAvatarStyles() {
        let members = HardcodedData.familyMembers
        #expect(members[0].avatarStyle == .toddlerBoy)  // Yu
        #expect(members[1].avatarStyle == .baby)         // Aki
        #expect(members[2].avatarStyle == .toddlerGirl)  // Kotaro
        #expect(members[3].avatarStyle == .mama)         // Mom
        #expect(members[4].avatarStyle == .papa)         // Dad
    }

    // MARK: - Avatar helper exhaustive coverage

    @Test("avatarStyleForAssignee all known names")
    func avatarAllNames() {
        #expect(HardcodedData.avatarStyleForAssignee("Mom") == .mama)
        #expect(HardcodedData.avatarStyleForAssignee("Dad") == .papa)
        #expect(HardcodedData.avatarStyleForAssignee("Yu") == .toddlerBoy)
        #expect(HardcodedData.avatarStyleForAssignee("Aki") == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Kotaro") == .toddlerGirl)
    }

    @Test("avatarStyleForAssignee defaults")
    func avatarDefaults() {
        #expect(HardcodedData.avatarStyleForAssignee(nil) == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Unknown") == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("") == .baby)
    }

    // MARK: - Children Coverage

    @Test("children have correct birthdays format")
    func childrenBirthdayFormat() {
        for child in HardcodedData.children {
            #expect(child.birthday.contains("/"), "Birthday should be in YYYY/MM/DD format")
        }
    }

    @Test("children have correct avatar styles")
    func childrenAvatarStyles() {
        #expect(HardcodedData.children[0].avatarStyle == .toddlerBoy)
        #expect(HardcodedData.children[1].avatarStyle == .baby)
    }

    // MARK: - Member Stats Coverage

    @Test("memberStats names match familyMembers names")
    func statsMatchMembers() {
        let memberNames = Set(HardcodedData.familyMembers.map(\.name))
        let statNames = Set(HardcodedData.memberStats.map(\.name))
        #expect(memberNames == statNames)
    }
}
