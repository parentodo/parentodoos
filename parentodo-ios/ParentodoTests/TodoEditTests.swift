import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo edit validation")
struct TodoEditValidationTests {
    @Test("trims the title and memo")
    @MainActor func trimsInput() throws {
        let fields = try TodoEditViewModel.validatedFields(
            title: "  Brush teeth \n",
            memo: "  Morning and night  "
        )
        #expect(fields.title == "Brush teeth")
        #expect(fields.memo == "Morning and night")
    }

    @Test("rejects a whitespace-only title")
    @MainActor func rejectsBlankTitle() {
        #expect(throws: TodoEditValidationError.emptyTitle) {
            _ = try TodoEditViewModel.validatedFields(title: " \n\t ", memo: "")
        }
    }

    @Test("accepts 200 characters and rejects 201")
    @MainActor func enforcesCreatePathLimit() throws {
        let fields = try TodoEditViewModel.validatedFields(
            title: String(repeating: "a", count: 200),
            memo: ""
        )
        #expect(fields.title.count == 200)
        #expect(throws: TodoEditValidationError.titleTooLong) {
            _ = try TodoEditViewModel.validatedFields(
                title: String(repeating: "a", count: 201),
                memo: ""
            )
        }
    }

    @Test("stores an empty memo as null")
    @MainActor func emptyMemoBecomesNil() throws {
        let fields = try TodoEditViewModel.validatedFields(title: "Title", memo: "   ")
        #expect(fields.memo == nil)
    }
}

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
