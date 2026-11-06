import Testing
@testable import Parentodo

@Suite("MemberStat")
struct MemberStatTests {

    @Test("memberStats completed never exceeds total")
    func completedNeverExceedsTotal() {
        for stat in HardcodedData.memberStats {
            #expect(stat.completed <= stat.total)
        }
    }
}

// MARK: - ParentodoUser Tests
