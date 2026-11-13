import XCTest
@testable import architecture_check

final class AccessibilityIdentifierRuleTests: XCTestCase {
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

    func testInteractiveControlWithoutIdentifierIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") { model.archive() }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTERACTIVE_NEEDS_A11Y_ID" }.count, 1)
    }

    func testInteractiveControlWithIdentifierIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") { model.archive() }
                        .accessibilityIdentifier("setting-member-archive")
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTERACTIVE_NEEDS_A11Y_ID" }.count, 0)
    }

    func testAlertActionButtonIsExempt() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    content.alert("Error", isPresented: $showsError) {
                        Button("Confirm", role: .cancel) { dismiss() }
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTERACTIVE_NEEDS_A11Y_ID" }.count, 0)
    }

    func testIdentifierOnTheCommandNotInsideTheClosureIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button {
                        model.archive()
                        model.archive()
                    } label: {
                        Text("Archive")
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTERACTIVE_NEEDS_A11Y_ID" }.count, 1)
    }
}
