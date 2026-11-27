import Foundation
import Testing
@testable import Parentodo

@Suite("AnalyticsCoverage")
struct AnalyticsCoverageTests {

    // Alerts are notifications, not destinations, so they are deliberately excluded.
    private static let presentationMarkers = [
        ".sheet(", ".fullScreenCover(", ".popover(",
        "navigationDestination(", "NavigationLink {", "NavigationLink(destination:"
    ]

    private static let untrackedPresentationAllowlist: [String: String] = [
        "Views/Onboarding/ChildProfileView.swift":
            "the date picker is a control inside the form, not a screen",
        "Views/Onboarding/TodoSetSelectionView.swift":
            "the preview uses an inline conditional, so no presentation is tracked",
        "Views/Setting/SettingPresentationModifiers.swift":
            "the share sheet is a system activity sheet, not a screen"
    ]

    @Test("every presented destination declares a screen")
    func presentedDestinationsAreTracked() throws {
        let sources = try Self.sourcesRoot()
        let views = sources.appendingPathComponent("Views")
        var offenders: [String] = []

        for url in try Self.files(under: views) {
            let relativePath = Self.relative(url, to: sources)
            let text = try String(contentsOf: url, encoding: .utf8)
            let presentations = Self.presentations(in: text)
            guard presentations > 0 else { continue }
            if Self.untrackedPresentationAllowlist[relativePath] != nil { continue }

            let declared = Self.declaredScreens(in: text)
            if declared < presentations {
                offenders.append("\(relativePath) presents \(presentations), declares \(declared)")
            }
        }

        #expect(
            offenders.isEmpty,
            "A view presents a destination without declaring its screen. Offenders: \(offenders.sorted())"
        )
    }

    @Test("a presentation and a screen are counted in the code, so a comment or a split call is read right")
    func countsReadTheCode() {
        let trailing = ".sheet(isPresented: $show) { EditView() } // TODO .analyticsScreen(.edit)\n"
        #expect(Self.presentations(in: trailing) == 1)
        #expect(Self.declaredScreens(in: trailing) == 0)
        #expect(Self.declaredScreens(in: ".sheet(isPresented: $show) { EditView() }\n/* .analyticsScreen(.edit) */\n") == 0)
        #expect(Self.presentations(in: "NavigationLink(\n    destination: EditView()\n) { Text(\"x\") }\n") == 1)
    }

    @Test("the allowlist stays honest")
    func allowlistMatchesReality() throws {
        let sources = try Self.sourcesRoot()
        var stale: [String] = []

        for (path, _) in Self.untrackedPresentationAllowlist {
            let url = sources.appendingPathComponent(path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                stale.append("\(path): file is gone")
                continue
            }
            let code = Self.strippingCommentsAndStrings(text)
            let presents = Self.presentationMarkers.contains { code.contains($0) }
            if !presents {
                stale.append("\(path): no presentation left, so the exception is stale")
            }
        }

        #expect(stale.isEmpty, "Exceptions that no longer apply must be removed: \(stale.sorted())")
    }

    @Test("every screen case is emitted by some code path")
    func noDeadScreenCases() throws {
        let sources = try Self.sourcesRoot()
        let declaration = sources.appendingPathComponent("Models/AnalyticsScreen.swift").standardizedFileURL
        let code = try Self.files(under: sources)
            .filter { $0.standardizedFileURL != declaration }
            .map { Self.strippingCommentsAndStrings(try String(contentsOf: $0, encoding: .utf8)) }
            .joined(separator: "\n")

        let dead = AnalyticsScreen.allCases
            .map { String(describing: $0) }
            .filter { !code.contains(".\($0)") }

        #expect(dead.isEmpty, "Screens declared but never emitted, so they can never appear in reports: \(dead)")
    }

    @Test("analytics collection is disabled only for emulator runs")
    func collectionFollowsTheEmulatorFlag() throws {
        let sources = try Self.sourcesRoot()
        let url = sources.appendingPathComponent("App/ParentodoApp.swift")
        let code = Self.strippingCommentsAndStrings(try String(contentsOf: url, encoding: .utf8))

        let disableSites = code.components(separatedBy: "disableCollection()").count - 1
        #expect(disableSites == 1, "Collection must be switched off in exactly one place, found \(disableSites)")

        let gated = code.range(
            of: "if UserRepository\\.useEmulators \\{\\s*FirebaseAnalyticsRepository\\.disableCollection\\(\\)",
            options: .regularExpression
        )
        #expect(
            gated != nil,
            "Disabling collection must sit behind UserRepository.useEmulators, or every dev TestFlight build collects nothing"
        )
        #expect(
            code.contains("FirebaseAnalyticsRepository.enableCollection()"),
            "A build that previously ran against the emulator leaves collection off on that device, so the app must re-enable it"
        )
    }

    @Test("screen identity is never built from a raw string")
    func noRawValueConstruction() throws {
        let sources = try Self.sourcesRoot()
        let offenders = try Self.files(under: sources)
            .filter { Self.strippingCommentsAndStrings(try String(contentsOf: $0, encoding: .utf8))
                .contains("AnalyticsScreen(rawValue:") }
            .map { Self.relative($0, to: sources) }

        #expect(offenders.isEmpty, "AnalyticsScreen(rawValue:) bypasses the typed vocabulary: \(offenders.sorted())")
    }

    @Test("a checkout reached through a symlink still yields Sources-relative paths")
    func relativePathAcrossSymlinkedRoot() throws {
        let real = URL(fileURLWithPath: "/private/tmp/parentodo-coverage-\(UUID().uuidString)")
        let views = real.appendingPathComponent("Sources/Views")
        try FileManager.default.createDirectory(at: views, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: real) }
        let file = views.appendingPathComponent("A.swift")
        try Data().write(to: file)
        let symlinkedRoot = URL(fileURLWithPath: "/tmp/\(real.lastPathComponent)/Sources")

        #expect(Self.relative(file, to: symlinkedRoot) == "Views/A.swift")
    }

    private static func presentations(in text: String) -> Int {
        let code = strippingCommentsAndStrings(text)
        return presentationMarkers.reduce(0) { total, marker in total + code.components(separatedBy: marker).count - 1 }
    }

    private static func declaredScreens(in text: String) -> Int {
        strippingCommentsAndStrings(text).components(separatedBy: ".analyticsScreen(").count - 1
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

    private static func relative(_ url: URL, to root: URL) -> String {
        url.resolvingSymlinksInPath().path
            .replacingOccurrences(of: root.resolvingSymlinksInPath().path + "/", with: "")
    }

    private enum CoverageError: Error {
        case sourcesRootNotFound
    }
}
