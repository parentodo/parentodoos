import XCTest
@testable import architecture_check

/// Fixtures for VIEW_CONFIRM_REQUEST_IS_ISOLATED: what a closure may do while it asks for a confirmation.
final class ConfirmationClosureRuleTests: XCTestCase {
    private func check(_ layer: String, _ source: String) throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent(layer, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = directory.appendingPathComponent("Probe.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        return ArchitectureChecker(sourcesDir: root.path).run()
    }

    func testConfirmationClosureWithSideEffectIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") {
                        onCollapse()
                        model.requestArchiveConfirmation(for: todo)
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 1)
    }
    func testConfirmationClosureAloneIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") {
                        model.requestArchiveConfirmation(for: todo)
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 0)
    }
    func testConfirmationClosureWithWrappedAssignmentIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") {
                        withAnimation { expandedTodoId = nil }
                        model.requestArchiveConfirmation(for: todo)
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 1)
    }
    func testCancelConfirmationWithDismissIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct Alert: View {
                var body: some View {
                    Button("Cancel") {
                        model.cancelSoftDeleteConfirmation()
                        dismiss()
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 0)
    }
}
