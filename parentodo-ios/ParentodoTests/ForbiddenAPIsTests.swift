import Foundation
import Testing

/// Structural invariant tests asserting that forbidden APIs never re-enter the source tree.
///
/// Why a grep-based test: App Store "Required Reasons API" review auto-rejects apps whose
/// `PrivacyInfo.xcprivacy` omits categories for APIs the binary actually links (e.g.
/// `NSPrivacyAccessedAPICategoryPasteboard`). The safest long-term contract is *not* to
/// declare the category but to guarantee the binary never references the API. A structural
/// test catches accidental reintroduction immediately.
@Suite("Forbidden APIs")
struct ForbiddenAPIsTests {

    @Test("UIPasteboard must not appear anywhere in Sources/ (Issue #50)")
    func noPasteboardReferencesInSources() throws {
        let sourcesRoot = try Self.sourcesRoot()
        let matches = try Self.grepSwift(pattern: "UIPasteboard", under: sourcesRoot)

        let formatted = matches
            .map { "\($0.path.relative(to: sourcesRoot)):\($0.line): \($0.text)" }
            .joined(separator: "\n")

        #expect(
            matches.isEmpty,
            """
            Forbidden API 'UIPasteboard' referenced in Sources/. Pasteboard access triggers \
            App Store Required-Reasons-API rejection unless declared in PrivacyInfo.xcprivacy. \
            Project policy: do not use UIPasteboard — rely on Universal Links / custom scheme \
            for invite tokens instead. Offending references:
            \(formatted)
            """
        )
    }

    @Test("UI tests must query app elements by accessibility identifier")
    func uiTestsUseAccessibilityIdentifiersForAppElements() throws {
        let uiTestsRoot = try Self.uiTestsRoot()
        let matches = try Self.literalAppElementQueries(under: uiTestsRoot)
            .filter { !Self.looksLikeAccessibilityIdentifier($0.literal) }

        let formatted = matches
            .map { "\($0.path.relative(to: uiTestsRoot)):\($0.line): \(Self.selectorPrefixDisplay($0.selectorPrefix))\"\($0.literal)\"]" }
            .joined(separator: "\n")

        #expect(
            matches.isEmpty,
            """
            UI tests must not locate app elements by visible copy. Visible labels are localized \
            and may change; app code must expose stable accessibility identifiers instead. Replace \
            these queries with stable kebab-case accessibility identifiers, or fix the app view \
            to expose one:
            \(formatted)
            """
        )
    }

    // MARK: - Helpers

    /// Walks up from this test file to locate `parentodo-ios/Parentodo/Sources/`.
    private static func sourcesRoot(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        // parentodo-ios/ParentodoTests/ → parentodo-ios/ → Parentodo/Sources
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("Parentodo").appendingPathComponent("Sources")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        throw StructuralTestError.sourcesRootNotFound(fromTestFile: testFile)
    }

    /// Walks up from this test file to locate `parentodo-ios/ParentodoUITests/`.
    private static func uiTestsRoot(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("ParentodoUITests")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        throw StructuralTestError.uiTestsRootNotFound(fromTestFile: testFile)
    }

    private struct Match {
        let path: URL
        let line: Int
        let text: String
    }

    private struct AppElementQueryMatch {
        let path: URL
        let line: Int
        let selectorPrefix: String
        let literal: String
    }

    private static func grepSwift(pattern: String, under root: URL) throws -> [Match] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [Match] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let contents = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if line.contains(pattern) {
                    results.append(Match(path: url, line: index + 1, text: String(line).trimmingCharacters(in: .whitespaces)))
                }
            }
        }
        return results
    }

    private static func literalAppElementQueries(under root: URL) throws -> [AppElementQueryMatch] {
        let selectorPrefixes = [
            "app.buttons[\"",
            "app.cells[\"",
            "app.collectionViews[\"",
            "app.images[\"",
            "app.otherElements[\"",
            "app.pickers[\"",
            "app.scrollViews[\"",
            "app.secureTextFields[\"",
            "app.segmentedControls[\"",
            "app.staticTexts[\"",
            "app.switches[\"",
            "app.tables[\"",
            "app.tabBars.buttons[\"",
            "app.textFields[\"",
            "app.textViews[\""
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [AppElementQueryMatch] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let contents = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let text = String(line)
                for prefix in selectorPrefixes {
                    results.append(contentsOf: appElementQueryMatches(in: text, prefix: prefix, path: url, line: index + 1))
                }
            }
        }
        return results
    }

    private static func appElementQueryMatches(
        in text: String,
        prefix: String,
        path: URL,
        line: Int
    ) -> [AppElementQueryMatch] {
        var matches: [AppElementQueryMatch] = []
        var searchStart = text.startIndex
        while let prefixRange = text.range(of: prefix, range: searchStart..<text.endIndex) {
            let literalStart = prefixRange.upperBound
            guard let literalEnd = text[literalStart...].firstIndex(of: "\"") else {
                break
            }
            let literal = String(text[literalStart..<literalEnd])
            matches.append(AppElementQueryMatch(path: path, line: line, selectorPrefix: prefix, literal: literal))
            searchStart = text.index(after: literalEnd)
        }
        return matches
    }

    private static func looksLikeAccessibilityIdentifier(_ literal: String) -> Bool {
        guard let first = literal.first, first.isLowercase else { return false }
        return literal.allSatisfy { char in
            char.isLowercase || char.isNumber || char == "-" || char == "_" || char == "."
        }
    }

    private static func selectorPrefixDisplay(_ prefix: String) -> String {
        String(prefix.dropLast())
    }

    private enum StructuralTestError: Error, CustomStringConvertible {
        case sourcesRootNotFound(fromTestFile: String)
        case uiTestsRootNotFound(fromTestFile: String)

        var description: String {
            switch self {
            case .sourcesRootNotFound(let testFile):
                return "Could not locate Parentodo/Sources/ starting from \(testFile)"
            case .uiTestsRootNotFound(let testFile):
                return "Could not locate ParentodoUITests/ starting from \(testFile)"
            }
        }
    }
}

private extension URL {
    func relative(to base: URL) -> String {
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return self.path.hasPrefix(basePath) ? String(self.path.dropFirst(basePath.count)) : self.path
    }
}
