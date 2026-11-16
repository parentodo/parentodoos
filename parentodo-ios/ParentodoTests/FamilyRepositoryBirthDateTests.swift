import Testing
import Foundation
import FirebaseFirestore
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

    @Test("builds the Firestore update with the corrected date and anchor row")
    @MainActor func buildsFirestoreUpdate() throws {
        let corrected = Date(timeIntervalSince1970: 1_700_000_000)
        let data = FamilyRepository.memberBirthDateUpdate(
            birthDate: corrected,
            anchors: [MemberAnchor(memberId: "child-1", kind: .birthDate, date: Date(timeIntervalSince1970: 1_500_000_000))],
            memberId: "child-1"
        )

        #expect((data["birth_date"] as? Timestamp)?.dateValue() == CivilDatePolicy.parse(corrected.isoDateString))
        #expect(data["birth_civil_date"] as? String == corrected.isoDateString)
        let anchors = try #require(data["anchors"] as? [[String: Any]])
        #expect(anchors.count == 1)
        #expect(anchors[0]["member_id"] as? String == "child-1")
        #expect(anchors[0]["kind"] as? String == "birth_date")
        #expect((anchors[0]["date"] as? Timestamp)?.dateValue() == corrected)
        #expect(data["updated_at"] is FieldValue)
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
