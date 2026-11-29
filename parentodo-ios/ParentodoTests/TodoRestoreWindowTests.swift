// replay-pin: b7c73c781537
import Foundation
import Testing
@testable import Parentodo

/// Q-07 (SR-095): the client restore writes the window functions/src/restore-window.js writes for the same
/// documents. Both sides read functions/test/fixtures/restore-window.json.
@Suite("Restore recomputes the Guide window from the current anchor")
struct TodoRestoreWindowTests {
    struct Row: CustomTestStringConvertible, @unchecked Sendable {
        let name: String
        let todo: [String: Any]
        let member: [String: Any]?
        let subscription: [String: Any]?
        let expected: [String: String]?

        var testDescription: String { name }
    }

    static let rows: [Row] = (try? loadRows()) ?? []

    // replay-path: functions/test/fixtures/restore-window.json
    private static func fixtureURL(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("functions/test/fixtures/restore-window.json")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private static func loadRows() throws -> [Row] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL()))
        let cases = (object as? [String: Any])?["cases"] as? [[String: Any]] ?? []
        return cases.map { row in
            Row(
                name: row["name"] as? String ?? "",
                todo: row["todo"] as? [String: Any] ?? [:],
                member: row["member"] as? [String: Any],
                subscription: row["subscription"] as? [String: Any],
                expected: row["expected"] as? [String: String]
            )
        }
    }

    @Test("the shared fixture is readable from the repository")
    func fixtureLoads() {
        #expect(Self.rows.count >= 14)
    }

    @Test("the restore payload carries the server's recomputed window", arguments: rows)
    func restorePayloadMatchesServer(row: Row) throws {
        let fields = try TodoRepository.clientLifecycleFields(
            request: TodoClientLifecycleRequest(
                todoId: "todo-1",
                actorMemberId: "parent-1",
                target: .restore,
                occurredOn: nil
            ),
            todoData: row.todo,
            now: Date(timeIntervalSince1970: 1_700_000_000),
            restoreAnchors: TodoRestoreAnchorDocuments(member: row.member, subscription: row.subscription)
        )
        #expect(fields["status"] as? String == row.todo["previous_status"] as? String)
        if let expected = row.expected {
            #expect(fields["window_start"] as? String == expected["window_start"])
            #expect(fields["window_end"] as? String == expected["window_end"])
        } else {
            #expect(fields["window_start"] == nil)
            #expect(fields["window_end"] == nil)
        }
    }

    @Test("the transaction reads the anchor documents only for a pending, unpinned Guide Todo")
    func anchorDocumentsAreReadOnlyWhenNeeded() throws {
        let byName = Dictionary(uniqueKeysWithValues: Self.rows.map { ($0.name, $0.todo) })
        let plain = try #require(byName["a pending Guide Todo is recomputed from the changed birth date"])
        #expect(TodoRestoreWindow.anchorDocumentIds(todoId: "todo-1", todoData: plain)
            == TodoRestoreWindow.AnchorDocumentIds(memberId: "child-1", subscriptionId: "sub-1"))
        for name in ["a pinned Todo keeps its window", "a done restore keeps its window", "a custom Todo keeps its window"] {
            let todo = try #require(byName[name])
            #expect(TodoRestoreWindow.anchorDocumentIds(todoId: "todo-1", todoData: todo) == nil)
        }
    }
}
