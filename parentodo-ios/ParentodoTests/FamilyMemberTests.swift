import Testing
@testable import Parentodo

@Suite("FamilyMember")
struct FamilyMemberTests {

    @Test("familyAvatarStyle is equatable")
    func avatarEquatable() {
        #expect(FamilyMember.FamilyAvatarStyle.mama == .mama)
        #expect(FamilyMember.FamilyAvatarStyle.mama != .papa)
    }

    @Test("familyMembers count is 5")
    func memberCount() {
        #expect(HardcodedData.familyMembers.count == 5)
    }

    @Test("adultFamilyMembers count is 2")
    func adultCount() {
        #expect(HardcodedData.adultFamilyMembers.count == 2)
    }
}

// MARK: - HardcodedData Coverage Additions
