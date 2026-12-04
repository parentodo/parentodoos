import Foundation
import Testing
@testable import Parentodo

/// The text rules on presented screens, the allowlist, the collection switch and raw screen names live in
/// scripts/verify/check-ios-source-scans.js (commit hook). This test stays here because it reads AnalyticsScreen.allCases.
@Suite("AnalyticsCoverage")
struct AnalyticsCoverageTests {

    @Test("every screen case is emitted by some code path")
    func noDeadScreenCases() throws {
        let sources = try Self.sourcesRoot()
        let declaration = sources.appendingPathComponent("Models/AnalyticsScreen.swift").standardizedFileURL
        let code = try Self.files(under: sources)
            .filter { $0.standardizedFileURL != declaration }
            .map { Self.strippingCommentsAndStrings(try String(contentsOf: $0, encoding: .utf8)) }
            .joined(separator: "\n")

        // Event names of screens S5 removed from the UI. They stay in the enum so old reports still resolve.
        let historical: Set<String> = ["tabContents", "onboardingGuideSelection", "sheetGuideDetail"]
        let dead = AnalyticsScreen.allCases
            .map { String(describing: $0) }
            .filter { !historical.contains($0) && !code.contains(".\($0)") }

        #expect(dead.isEmpty, "Screens declared but never emitted, so they can never appear in reports: \(dead)")
    }

    private static func strippingCommentsAndStrings(_ text: String) -> String {
        text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let trimmed = line.drop(while: \.isWhitespace)
                return trimmed.hasPrefix("//") ? "" : String(line)
            }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\"(?:[^\"\\\\]|\\\\.)*\"", with: "\"\"", options: .regularExpression)
    }

    private static func sourcesRoot(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("Parentodo").appendingPathComponent("Sources")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        throw CoverageError.sourcesRootNotFound
    }

    private static func files(under root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var urls: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            urls.append(url)
        }
        return urls
    }

    private enum CoverageError: Error {
        case sourcesRootNotFound
    }
}
