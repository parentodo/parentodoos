import XCTest
@testable import architecture_check

extension XCTestCase {
    /// `source` at `path` reports `ruleID`; the same source in Store/ does not, so the rule is about the path and not the text.
    func expectRedHere(
        _ ruleID: String, at path: String, _ source: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let here = try violations(at: path, source)
        XCTAssertGreaterThan(count(ruleID, in: here), 0, "\(path) should report \(ruleID)", file: file, line: line)

        let twin = "Store/" + (path as NSString).lastPathComponent
        let inStore = try violations(at: twin, source)
        XCTAssertEqual(count(ruleID, in: inStore), 0, "\(twin) should not report \(ruleID)", file: file, line: line)
    }

    func expectGreen(
        _ ruleID: String, at path: String, _ source: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let found = try violations(at: path, source)
        XCTAssertEqual(count(ruleID, in: found), 0, "\(path) should not report \(ruleID)", file: file, line: line)
    }

    func expectCount(
        _ expected: Int, _ ruleID: String, at path: String, _ source: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let found = try violations(at: path, source)
        XCTAssertEqual(count(ruleID, in: found), expected, "\(path) \(ruleID)", file: file, line: line)
    }
}
