import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyRepository birth date anchors")
struct FamilyRepositoryBirthDateTests {
    @Test("replacing a birth date keeps every other anchor in place")
    @MainActor func replacesTheTargetBirthAnchorInPlace() {
        let due = Date(timeIntervalSince1970: 1_600_000_000)
        let oldBirth = Date(timeIntervalSince1970: 1_500_000_000)
        let siblingBirth = Date(timeIntervalSince1970: 1_400_000_000)
        let corrected = Date(timeIntervalSince1970: 1_700_000_000)
        let anchors = [
            MemberAnchor(memberId: "child-1", kind: .dueDate, date: due),
            MemberAnchor(memberId: "child-1", kind: .birthDate, date: oldBirth),
            MemberAnchor(memberId: "child-2", kind: .birthDate, date: siblingBirth)
        ]

        let result = FamilyRepository.anchorsReplacingBirthDate(
            anchors,
            memberId: "child-1",
            birthDate: corrected
        )

        #expect(result == [
            MemberAnchor(memberId: "child-1", kind: .dueDate, date: due),
            MemberAnchor(memberId: "child-1", kind: .birthDate, date: corrected),
            MemberAnchor(memberId: "child-2", kind: .birthDate, date: siblingBirth)
        ])
    }

    @Test("adds a birth anchor when the member has none")
    @MainActor func appendsWhenNoBirthAnchorExists() {
        let due = Date(timeIntervalSince1970: 1_600_000_000)
        let corrected = Date(timeIntervalSince1970: 1_700_000_000)

        let result = FamilyRepository.anchorsReplacingBirthDate(
            [MemberAnchor(memberId: "child-1", kind: .dueDate, date: due)],
            memberId: "child-1",
            birthDate: corrected
        )

        #expect(result == [
            MemberAnchor(memberId: "child-1", kind: .dueDate, date: due),
            MemberAnchor(memberId: "child-1", kind: .birthDate, date: corrected)
        ])
    }
}
