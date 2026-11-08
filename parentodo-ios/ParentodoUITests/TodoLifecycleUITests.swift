import Foundation
import XCTest

@MainActor
final class TodoLifecycleUITests: LoginUITestBase {

    func testCompleteTodoWritesDoneAndUndoRestoresPending() throws {
        try completeOnboardingToHome()
        assertGuideTodosVisibleOnHome()

        let row = try firstSettledRow()
        let rowIdentifier = row.identifier
        let todoId = rowIdentifier.replacingOccurrences(of: "todo-row-", with: "")
        let familyId = try EmulatorDocuments.familyId()
        let initial = try EmulatorDocuments.todo(familyId: familyId, todoId: todoId)
        XCTAssertEqual(initial.status, "pending", "The Guide Todo must start pending on the server")

        expand(row)
        let complete = actionButton(identifier: "todo-complete-button", label: "Complete")
        XCTAssertTrue(complete.waitForExistence(timeout: 10), "Expanding the row must reveal Complete")
        capture("lifecycle-row-expanded-pending")
        complete.tap()

        let save = actionButton(identifier: "todo-completion-date-save", label: "Save")
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Complete must open the completion date sheet")
        capture("lifecycle-completion-date-sheet")
        save.tap()

        let undo = actionButton(identifier: "todo-completion-undo-button", label: "Undo completion")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Completing must offer the undo toast")
        capture("lifecycle-undo-toast")
        let restoredRow = rowElement(rowIdentifier)
        XCTAssertTrue(
            restoredRow.waitForNonExistence(timeout: 10),
            "A completed Todo must leave the pending list"
        )

        let done = try waitForStatus("done", familyId: familyId, todoId: todoId)
        attach(done, as: "todo-document-done")
        XCTAssertTrue(done.hasCompletedAt && !done.completedAtIsNull, "A done Todo must carry completed_at")
        XCTAssertEqual(
            try EmulatorDocuments.queuedOperations(familyId: familyId), [],
            "Every operation must be acknowledged"
        )
        capture("lifecycle-home-after-complete")

        undo.tap()
        XCTAssertTrue(restoredRow.waitForExistence(timeout: 10), "Undo must restore the Todo row")
        let pending = try waitForStatus("pending", familyId: familyId, todoId: todoId)
        attach(pending, as: "todo-document-pending-after-undo")
        XCTAssertFalse(pending.hasCompletedAt && !pending.completedAtIsNull, "Undo must clear completed_at")
        XCTAssertEqual(
            try EmulatorDocuments.queuedOperations(familyId: familyId), [],
            "Every operation must be acknowledged"
        )
        capture("lifecycle-home-after-undo")
    }

    private func firstSettledRow() throws -> XCUIElement {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        )
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), "Home must list at least one todo row")
        for index in 0..<rows.count {
            let candidate = rows.element(boundBy: index)
            guard candidate.exists else { continue }
            let settled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isEnabled == true"),
                object: candidate
            )
            if XCTWaiter().wait(for: [settled], timeout: 10) == .completed {
                return candidate
            }
        }
        attachCurrentUIState(named: "no-settled-row")
        XCTFail("No settled todo row on Home")
        return rows.firstMatch
    }

    private func expand(_ row: XCUIElement) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.05)).tap()
    }

    private func rowElement(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func actionButton(identifier: String, label: String) -> XCUIElement {
        app.buttons
            .matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label))
            .firstMatch
    }

    private func waitForStatus(
        _ expected: String,
        familyId: String,
        todoId: String,
        timeout: TimeInterval = 30
    ) throws -> EmulatorDocuments.TodoDocument {
        let probe = TodoStatusProbe(familyId: familyId, todoId: todoId)
        probe.start()
        let reached = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "status == %@", expected),
            object: probe
        )
        let result = XCTWaiter().wait(for: [reached], timeout: timeout)
        probe.stop()
        XCTAssertEqual(
            result, .completed,
            "Todo \(todoId) never reached status \(expected); last=\(probe.status) error=\(probe.error ?? "none")"
        )
        return probe.document
    }

    private func attach(_ document: EmulatorDocuments.TodoDocument, as name: String) {
        let attachment = XCTAttachment(string: document.json)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private final class TodoStatusProbe: NSObject, @unchecked Sendable {
    @objc dynamic private(set) var status = "unknown"
    private(set) var document = EmulatorDocuments.TodoDocument.empty
    private(set) var error: String?
    private let familyId: String
    private let todoId: String
    private var timer: Timer?

    init(familyId: String, todoId: String) {
        self.familyId = familyId
        self.todoId = todoId
    }

    func start() {
        refresh()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        do {
            document = try EmulatorDocuments.todo(familyId: familyId, todoId: todoId)
            status = document.status ?? "unknown"
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }
}

private enum EmulatorDocuments {
    struct TodoDocument {
        let status: String?
        let hasCompletedAt: Bool
        let completedAtIsNull: Bool
        let json: String

        static let empty = TodoDocument(status: nil, hasCompletedAt: false, completedAtIsNull: false, json: "{}")
    }

    private static let projectId = "parentodo-4e4c6"

    private static var base: String {
        "http://127.0.0.1:\(8080 + UITestEmulator.portOffset)"
            + "/v1/projects/\(projectId)/databases/(default)/documents"
    }

    static func familyId() throws -> String {
        let payload = try get("\(base)/family")
        guard let first = (payload["documents"] as? [[String: Any]])?.first,
              let name = first["name"] as? String,
              let id = name.split(separator: "/").last else {
            throw DocumentError.missing("family")
        }
        return String(id)
    }

    static func todo(familyId: String, todoId: String) throws -> TodoDocument {
        let fields = try get("\(base)/family/\(familyId)/todos/\(todoId)")["fields"] as? [String: Any] ?? [:]
        let completedAt = fields["completed_at"]
        return TodoDocument(
            status: stringValue(fields["status"]),
            hasCompletedAt: completedAt != nil,
            completedAtIsNull: completedAt == nil || isNull(completedAt),
            json: json(fields)
        )
    }

    static func queuedOperations(familyId: String) throws -> [String] {
        let payload = try get("\(base)/family/\(familyId)/operations")
        let documents = payload["documents"] as? [[String: Any]] ?? []
        return documents.compactMap { document in
            guard let fields = document["fields"] as? [String: Any],
                  stringValue(fields["state"]) == "queued" else { return nil }
            return (document["name"] as? String)?.split(separator: "/").last.map(String.init)
        }
    }

    private static func stringValue(_ value: Any?) -> String? {
        (value as? [String: Any])?["stringValue"] as? String
    }

    private static func isNull(_ value: Any?) -> Bool {
        ((value as? [String: Any])?["nullValue"]) != nil
    }

    private static func json(_ fields: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .prettyPrinted]),
              let text = String(data: data, encoding: .utf8) else { return "\(fields)" }
        return text
    }

    private static func get(_ urlString: String) throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw DocumentError.invalidURL(urlString) }
        var request = URLRequest(url: url)
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")

        final class Box: @unchecked Sendable {
            var data: Data?
            var statusCode: Int?
            var error: Error?
        }
        let box = Box()
        let semaphore = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            box.data = data
            box.statusCode = (response as? HTTPURLResponse)?.statusCode
            box.error = error
            semaphore.signal()
        }.resume()
        guard semaphore.wait(timeout: .now() + 10) == .success else {
            throw DocumentError.timeout(urlString)
        }
        if let error = box.error { throw error }
        guard let statusCode = box.statusCode, (200..<300).contains(statusCode) else {
            throw DocumentError.httpFailure(urlString, box.statusCode ?? -1)
        }
        guard let data = box.data,
              let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DocumentError.malformed(urlString)
        }
        return payload
    }

    enum DocumentError: LocalizedError {
        case invalidURL(String)
        case timeout(String)
        case httpFailure(String, Int)
        case malformed(String)
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url): "Invalid emulator URL: \(url)"
            case .timeout(let url): "Timed out reading \(url)"
            case .httpFailure(let url, let code): "HTTP \(code) from \(url)"
            case .malformed(let url): "Unreadable payload from \(url)"
            case .missing(let path): "No document under \(path)"
            }
        }
    }
}
