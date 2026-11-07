import Foundation
import Testing
@testable import Parentodo

@Suite("AnalyticsCoverage")
struct AnalyticsCoverageTests {

    private static let untrackedPresentationAllowlist: [String: String] = [
        "Views/Onboarding/ChildProfileView.swift":
            "the date picker is a control inside the form, not a screen",
        "Views/Onboarding/TodoSetSelectionView.swift":
            "the preview uses an inline conditional, so no presentation is tracked",
        "Views/Setting/SettingPresentationModifiers.swift":
            "the share sheet is a system activity sheet, not a screen"
    ]

    @Test("every file that presents a destination declares a screen")
    func presentedDestinationsAreTracked() throws {
        let sources = try Self.sourcesRoot()
        let views = sources.appendingPathComponent("Views")
        let offenders = try Self.files(under: views)
            .filter { url in
                let text = try String(contentsOf: url, encoding: .utf8)
                let presents = text.contains(".sheet(")
                    || text.contains(".fullScreenCover(")
                    || text.contains("NavigationLink {")
                guard presents else { return false }
                if Self.untrackedPresentationAllowlist[Self.relative(url, to: sources)] != nil { return false }
                return !text.contains(".analyticsScreen(")
            }
            .map { Self.relative($0, to: sources) }

        #expect(
            offenders.isEmpty,
            """
            A view presents a destination without declaring its screen. Add \
            .analyticsScreen(_:) to the presented content, or record why it is not a screen in \
            untrackedPresentationAllowlist. Offenders: \(offenders.sorted())
            """
        )
    }

    @Test("every screen case is emitted by some code path")
    func noDeadScreenCases() throws {
        let sources = try Self.sourcesRoot()
        let declaration = sources.appendingPathComponent("Models/AnalyticsScreen.swift")
        let bodies = try Self.files(under: sources)
            .filter { $0.standardizedFileURL != declaration.standardizedFileURL }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")

        let dead = AnalyticsScreen.allCases
            .map { String(describing: $0) }
            .filter { !bodies.contains(".\($0)") }

        #expect(dead.isEmpty, "Screens declared but never emitted, so they can never appear in reports: \(dead)")
    }

    @Test("screen identity is never built from a raw string")
    func noRawValueConstruction() throws {
        let sources = try Self.sourcesRoot()
        let offenders = try Self.files(under: sources)
            .filter { try String(contentsOf: $0, encoding: .utf8).contains("AnalyticsScreen(rawValue:") }
            .map { Self.relative($0, to: sources) }

        #expect(offenders.isEmpty, "AnalyticsScreen(rawValue:) bypasses the typed vocabulary: \(offenders)")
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

    private static func relative(_ url: URL, to root: URL) -> String {
        url.path.replacingOccurrences(of: root.path + "/", with: "")
    }

    private enum CoverageError: Error {
        case sourcesRootNotFound
    }
}
