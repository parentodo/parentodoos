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

    // Review of 8c003c13: payload shapes the literal rule cannot see. Outside the named writer files every one of them
    // still needs a setData call, which FIRESTORE_SET_DATA_ONLY_IN_WRITERS refuses.
    func testSubscriptBuiltPayloadOutsideWritersIsRejected() throws {
        let found = try violations(at: "Repositories/NewTodoWriter.swift", """
        func write(_ ref: DocumentReference) { var d: [String: Any] = ["window_start": "x"]; d["created_at"] = 1; ref.setData(d) }
        """)
        XCTAssertEqual(count("FIRESTORE_SET_DATA_ONLY_IN_WRITERS", in: found), 1)
    }

    func testConstantKeyPayloadOutsideWritersIsRejected() throws {
        let found = try violations(at: "Store/NewTodoWriter.swift", """
        enum K { static let ws = "window_start"; static let ca = "created_at" }
        func write(_ t: Transaction, _ ref: DocumentReference) { t.setData([K.ws: "x", K.ca: 1], forDocument: ref) }
        """)
        XCTAssertEqual(count("FIRESTORE_SET_DATA_ONLY_IN_WRITERS", in: found), 1)
    }

    func testMergedPayloadOutsideWritersIsRejected() throws {
        let found = try violations(at: "Repositories/NewTodoWriter.swift", """
        func write(_ b: WriteBatch, _ ref: DocumentReference, base: [String: Any]) { b.setData(base.merging(["created_at": 1]) { a, _ in a }, forDocument: ref) }
        """)
        XCTAssertEqual(count("FIRESTORE_SET_DATA_ONLY_IN_WRITERS", in: found), 1)
    }

    func testCodablePayloadOutsideWritersIsRejected() throws {
        let found = try violations(at: "Repositories/NewTodoWriter.swift", """
        struct NewTodoDoc: Encodable { let window_start: String; let created_at: Int }
        func write(_ ref: DocumentReference) throws { try ref.setData(from: NewTodoDoc(window_start: "x", created_at: 1)) }
        """)
        XCTAssertEqual(count("FIRESTORE_SET_DATA_ONLY_IN_WRITERS", in: found), 1)
    }

    func testNamedWriterFileMaySetData() throws {
        let found = try violations(at: "Repositories/UserRepository.swift", """
        func write(_ ref: DocumentReference) { ref.setData(["uid": "u"]) }
        """)
        XCTAssertEqual(count("FIRESTORE_SET_DATA_ONLY_IN_WRITERS", in: found), 0)
    }

    func testOtherDocumentsAreNotChecked() throws {
        let found = try violations(at: "Repositories/OperationWriter.swift", """
        func data() -> [String: Any] { ["window_start": "2026-01-01", "updated_at": 1] }
        func other() -> [String: Any] { ["created_at": 1, "state": "queued"] }
        """)
        XCTAssertEqual(count("TODO_CREATE_RECORDS_CREATOR", in: found), 0)
    }
}
