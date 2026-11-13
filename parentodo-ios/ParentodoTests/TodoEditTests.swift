import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo edit payload")
struct TodoEditPayloadTests {
    @Test("writes only the rules-allowed field set")
    func allowedFieldSet() {
        let fields = TodoRepository.todoDetailsFields(
            title: "Edited",
            memo: "Note",
            actorMemberId: "parent-1"
        )
        #expect(Set(fields.keys) == Set(["title", "memo", "updated_at", "updated_by"]))
        #expect(fields["title"] as? String == "Edited")
        #expect(fields["memo"] as? String == "Note")
        #expect(fields["updated_by"] as? String == "parent-1")
        #expect(fields["updated_at"] is FieldValue)
    }

    @Test("clears the memo with null")
    func clearedMemoIsNull() {
        let fields = TodoRepository.todoDetailsFields(
            title: "Edited",
            memo: nil,
            actorMemberId: "parent-1"
        )
        #expect(fields["memo"] is NSNull)
    }
}
