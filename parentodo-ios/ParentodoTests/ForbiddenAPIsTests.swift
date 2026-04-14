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

    private struct Match {
        let path: URL
        let line: Int
        let text: String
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

    private enum StructuralTestError: Error, CustomStringConvertible {
        case sourcesRootNotFound(fromTestFile: String)

        var description: String {
            switch self {
            case .sourcesRootNotFound(let testFile):
                return "Could not locate Parentodo/Sources/ starting from \(testFile)"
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
