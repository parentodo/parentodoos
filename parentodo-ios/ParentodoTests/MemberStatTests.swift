import Testing
@testable import Parentodo

@Suite("MemberStat")
struct MemberStatTests {

    @Test("stat identity is not a display name")
    func identityIsNotName() {
        let first = MemberStat(id: .member(MemberID(raw: "member-1")), name: "Hayun", completed: 1, total: 2)
        let second = MemberStat(id: .member(MemberID(raw: "member-2")), name: "Hayun", completed: 0, total: 1)
        #expect(first.id != second.id)
        #expect(Set([first.id, second.id]).count == 2)
        #expect(MemberStat(id: .family, name: "Family", completed: 0, total: 0).id != first.id)
    }

    @Test("memberStats completed never exceeds total")
    func completedNeverExceedsTotal() {
        for stat in HardcodedData.memberStats {
            #expect(stat.completed <= stat.total)
        }
    }
}

// MARK: - ParentodoUser Tests
