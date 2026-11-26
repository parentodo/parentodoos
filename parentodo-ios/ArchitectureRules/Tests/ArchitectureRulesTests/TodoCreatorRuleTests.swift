import XCTest
@testable import architecture_check

final class TodoCreatorRuleTests: XCTestCase {
    func testTodoDocumentWithoutCreatorIsRejected() throws {
        let found = try violations(at: "Repositories/NewTodoWriter.swift", """
        func data() -> [String: Any] {
            ["title": "t", "window_start": "2026-01-01", "created_at": 1, "updated_by": "m"]
        }
        """)
        XCTAssertEqual(count("TODO_CREATE_RECORDS_CREATOR", in: found), 1)
    }

    func testTodoDocumentWithCreatorIsAccepted() throws {
        let found = try violations(at: "Repositories/NewTodoWriter.swift", """
        func data() -> [String: Any] {
            ["title": "t", "window_start": "2026-01-01", "created_at": 1, "created_by_member_id": "m"]
        }
        """)
        XCTAssertEqual(count("TODO_CREATE_RECORDS_CREATOR", in: found), 0)
    }

    func testOtherDocumentsAreNotChecked() throws {
        let found = try violations(at: "Repositories/OperationWriter.swift", """
        func data() -> [String: Any] { ["window_start": "2026-01-01", "updated_at": 1] }
        func other() -> [String: Any] { ["created_at": 1, "state": "queued"] }
        """)
        XCTAssertEqual(count("TODO_CREATE_RECORDS_CREATOR", in: found), 0)
    }
}
