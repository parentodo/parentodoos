import Foundation
@testable import architecture_check

/// Runs the checker on one file placed at `path` (relative to Sources/) in a temporary tree.
func violations(at path: String, _ source: String) throws -> [Violation] {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let file = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try source.write(to: file, atomically: true, encoding: .utf8)
    return ArchitectureChecker(sourcesDir: root.path).run()
}

func count(_ ruleID: String, in violations: [Violation]) -> Int {
    violations.filter { $0.ruleID == ruleID }.count
}
