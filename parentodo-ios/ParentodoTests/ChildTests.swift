import Testing
@testable import Parentodo

@Suite("Child")
struct ChildTests {

    @Test("child creation with all genders")
    func childGenders() {
        for gender in Child.Gender.allCases {
            let child = Child(name: "Test", birthday: "2024/01/01", gender: gender, avatarStyle: .baby)
            #expect(!child.name.isEmpty)
            #expect(child.gender == gender)
        }
    }

    @Test("child avatar styles")
    func childAvatarStyles() {
        #expect(Child.AvatarStyle.baby == .baby)
        #expect(Child.AvatarStyle.toddlerBoy == .toddlerBoy)
        #expect(Child.AvatarStyle.toddlerGirl == .toddlerGirl)
    }

    @Test("child has unique id")
    func childUniqueId() {
        let c1 = Child(name: "A", birthday: "2024/01/01", gender: .male, avatarStyle: .baby)
        let c2 = Child(name: "B", birthday: "2024/01/01", gender: .male, avatarStyle: .baby)
        #expect(c1.id != c2.id)
    }
}

// MARK: - Guide Tests
