import Testing
import Foundation
@testable import Parentodo

// MARK: - TodoItem Tests

@Suite("TodoItem")
struct TodoItemTests {

    @Test("initializes with required fields")
    func basicInit() {
        let item = TodoItem(title: "Test", timeCategory: .today)
        #expect(item.title == "Test")
        #expect(item.timeCategory == .today)
        #expect(item.label == nil)
        #expect(item.assignee == nil)
        #expect(item.isCompleted == false)
        #expect(item.repeatOption == nil)
        #expect(item.reminder == nil)
        #expect(item.dateString == nil)
        #expect(item.timeString == nil)
        #expect(item.hasCalendarSync == false)
    }

    @Test("initializes with all optional fields")
    func fullInit() {
        let item = TodoItem(
            title: "Full",
            timeCategory: .thisWeek,
            label: "Label",
            assignee: "Mom",
            isCompleted: true,
            repeatOption: "weekly",
            reminder: "10:00",
            dateString: "10/16 Wed",
            timeString: "8:30",
            hasCalendarSync: true
        )
        #expect(item.title == "Full")
        #expect(item.label == "Label")
        #expect(item.assignee == "Mom")
        #expect(item.isCompleted == true)
        #expect(item.repeatOption == "weekly")
        #expect(item.reminder == "10:00")
        #expect(item.dateString == "10/16 Wed")
        #expect(item.timeString == "8:30")
        #expect(item.hasCalendarSync == true)
    }

    @Test("each item has unique id")
    func uniqueIds() {
        let item1 = TodoItem(title: "A", timeCategory: .today)
        let item2 = TodoItem(title: "A", timeCategory: .today)
        #expect(item1.id != item2.id)
    }

    @Test("isCompleted can be toggled")
    func toggleCompletion() {
        var item = TodoItem(title: "Toggle", timeCategory: .today)
        #expect(item.isCompleted == false)
        item.isCompleted = true
        #expect(item.isCompleted == true)
        item.isCompleted = false
        #expect(item.isCompleted == false)
    }
}

// MARK: - TodoSetItem Tests

@Suite("TodoSetItem")
struct TodoSetItemTests {

    @Test("initializes with title and period")
    func basicInit() {
        let item = TodoSetItem(title: "Test Item", period: "Week 8")
        #expect(item.title == "Test Item")
        #expect(item.period == "Week 8")
    }

    @Test("each item has unique id")
    func uniqueIds() {
        let item1 = TodoSetItem(title: "A", period: "P")
        let item2 = TodoSetItem(title: "A", period: "P")
        #expect(item1.id != item2.id)
    }
}

// MARK: - TodoSet Tests Additional

@Suite("TodoSet Additional")
struct TodoSetAdditionalTests {

    @Test("TodoSet equality is identity-based")
    func equalityIsIdentity() {
        let set1 = TodoSet(title: "A", subtitle: "S", description: "D", items: [], icon: "heart", imageAssetName: nil)
        let set2 = TodoSet(title: "A", subtitle: "S", description: "D", items: [], icon: "heart", imageAssetName: nil)
        // Different instances should not be equal (UUID-based)
        #expect(set1 != set2)
        // Same instance should be equal
        #expect(set1 == set1)
    }

    @Test("TodoSet is hashable")
    func hashable() {
        let set1 = TodoSet(title: "A", subtitle: "S", description: "D", items: [], icon: "heart", imageAssetName: nil)
        var dict: [TodoSet: Int] = [:]
        dict[set1] = 42
        #expect(dict[set1] == 42)
    }

    @Test("all todoSets have non-empty titles and descriptions")
    func titleAndDescription() {
        for todoSet in HardcodedData.todoSets {
            #expect(!todoSet.title.isEmpty, "TodoSet title should not be empty")
            #expect(!todoSet.description.isEmpty, "TodoSet description should not be empty")
            #expect(!todoSet.subtitle.isEmpty, "TodoSet subtitle should not be empty")
            #expect(!todoSet.icon.isEmpty, "TodoSet icon should not be empty")
        }
    }

    @Test("todoSets with imageAssetName are valid ImageAsset rawValues")
    func imageAssetValidity() {
        for todoSet in HardcodedData.todoSets {
            if let assetName = todoSet.imageAssetName {
                #expect(ImageAsset(rawValue: assetName) != nil, "Invalid imageAssetName: \(assetName)")
            }
        }
    }
}

// MARK: - FamilyMember Tests Additional

@Suite("FamilyMember Additional")
struct FamilyMemberAdditionalTests {

    @Test("FamilyRole rawValues are correct")
    func roleRawValues() {
        #expect(FamilyMember.FamilyRole.mama.rawValue == "Mom")
        #expect(FamilyMember.FamilyRole.papa.rawValue == "Dad")
        #expect(FamilyMember.FamilyRole.child.rawValue == "Child")
    }

    @Test("FamilyMember has unique id")
    func uniqueId() {
        let m1 = FamilyMember(name: "A", role: .mama, avatarStyle: .mama)
        let m2 = FamilyMember(name: "A", role: .mama, avatarStyle: .mama)
        #expect(m1.id != m2.id)
    }

    @Test("all familyMembers have non-empty names")
    func nonEmptyNames() {
        for member in HardcodedData.familyMembers {
            #expect(!member.name.isEmpty)
        }
    }
}

// MARK: - MemberStat Tests Additional

@Suite("MemberStat Additional")
struct MemberStatAdditionalTests {

    @Test("all memberStats have non-empty names")
    func nonEmptyNames() {
        for stat in HardcodedData.memberStats {
            #expect(!stat.name.isEmpty)
        }
    }

    @Test("all memberStats have non-negative values")
    func nonNegative() {
        for stat in HardcodedData.memberStats {
            #expect(stat.completed >= 0)
            #expect(stat.total >= 0)
        }
    }
}

// MARK: - Child Additional Tests

@Suite("Child Additional")
struct ChildAdditionalTests {

    @Test("Child.Gender rawValues are correct")
    func genderRawValues() {
        #expect(Child.Gender.male.rawValue == "Boy")
        #expect(Child.Gender.female.rawValue == "Girl")
        #expect(Child.Gender.unknown.rawValue == "Unknown")
    }

    @Test("Child.Gender has 3 cases")
    func genderCount() {
        #expect(Child.Gender.allCases.count == 3)
    }

    @Test("Child.AvatarStyle rawValues are correct")
    func avatarRawValues() {
        #expect(Child.AvatarStyle.baby.rawValue == "baby")
        #expect(Child.AvatarStyle.toddlerBoy.rawValue == "toddlerBoy")
        #expect(Child.AvatarStyle.toddlerGirl.rawValue == "toddlerGirl")
    }

    @Test("children data is consistent")
    func hardcodedChildren() {
        let children = HardcodedData.children
        #expect(children.count == 2)
        #expect(children[0].name == "Yu")
        #expect(children[0].gender == .male)
        #expect(children[1].name == "Aki")
        #expect(children[1].gender == .female)
    }
}
