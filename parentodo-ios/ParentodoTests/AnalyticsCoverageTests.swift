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

        for (url, scan) in try SwiftSourceScan.swiftFiles(under: views) {
            let relativePath = Self.relative(url, to: sources)
            let presentations = Self.presentations(in: scan)
            guard presentations > 0 else { continue }
            if Self.untrackedPresentationAllowlist[relativePath] != nil { continue }

            let declared = Self.declaredScreens(in: scan)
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
        let trailing = SwiftSourceScan(".sheet(isPresented: $show) { EditView() } // TODO .analyticsScreen(.edit)\n")
        #expect(Self.presentations(in: trailing) == 1)
        #expect(Self.declaredScreens(in: trailing) == 0)
        let commented = SwiftSourceScan(".sheet(isPresented: $show) { EditView() }\n/* .analyticsScreen(.edit) */\n")
        #expect(Self.declaredScreens(in: commented) == 0)
        let link = SwiftSourceScan("NavigationLink(\n    destination: EditView()\n) { Text(\"x\") }\n")
        #expect(Self.presentations(in: link) == 1)
    }

    @Test("the allowlist stays honest")
    func allowlistMatchesReality() throws {
        let sources = try Self.sourcesRoot()
        var stale: [String] = []

        for (path, _) in Self.untrackedPresentationAllowlist {
            let url = sources.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                stale.append("\(path): file is gone")
                continue
            }
            if Self.presentations(in: try SwiftSourceScan.readSwift(at: url)) == 0 {
                stale.append("\(path): no presentation left, so the exception is stale")
            }
        }

        #expect(stale.isEmpty, "Exceptions that no longer apply must be removed: \(stale.sorted())")
    }

    @Test("every screen case is emitted by some code path")
    func noDeadScreenCases() throws {
        let sources = try Self.sourcesRoot()
        let declaration = sources.appendingPathComponent("Models/AnalyticsScreen.swift").standardizedFileURL
        let scans = try SwiftSourceScan.swiftFiles(under: sources)
            .filter { $0.url.standardizedFileURL != declaration }
            .map(\.scan)

        let dead = AnalyticsScreen.allCases
            .map { String(describing: $0) }
            .filter { screen in scans.allSatisfy { $0.count(of: ".\(screen)") == 0 } }

        #expect(dead.isEmpty, "Screens declared but never emitted, so they can never appear in reports: \(dead)")
    }

    @Test("analytics collection is disabled only for emulator runs")
    func collectionFollowsTheEmulatorFlag() throws {
        let sources = try Self.sourcesRoot()
        let url = sources.appendingPathComponent("App/ParentodoApp.swift")
        let scan = try SwiftSourceScan.readSwift(at: url)

        let disableSites = scan.count(of: "disableCollection()")
        #expect(disableSites == 1, "Collection must be switched off in exactly one place, found \(disableSites)")

        let gated = scan.count(of: "if UserRepository.useEmulators { FirebaseAnalyticsRepository.disableCollection()")
        #expect(
            gated == 1,
            "Disabling collection must sit behind UserRepository.useEmulators, or every dev TestFlight build collects nothing"
        )
        #expect(
            scan.count(of: "FirebaseAnalyticsRepository.enableCollection()") > 0,
            "A build that previously ran against the emulator leaves collection off on that device, so the app must re-enable it"
        )
    }

    @Test("screen identity is never built from a raw string")
    func noRawValueConstruction() throws {
        let sources = try Self.sourcesRoot()
        let offenders = try SwiftSourceScan.swiftFiles(under: sources)
            .filter { $0.scan.count(of: "AnalyticsScreen(rawValue:") > 0 }
            .map { Self.relative($0.url, to: sources) }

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

    /// Presentations and screens are counted in the code (SwiftSourceScan): a comment or a string does not count, and a
    /// call split over lines does.
    private static func presentations(in scan: SwiftSourceScan) -> Int {
        presentationMarkers.reduce(0) { total, marker in total + scan.count(of: marker) }
    }

    private static func declaredScreens(in scan: SwiftSourceScan) -> Int {
        scan.count(of: ".analyticsScreen(")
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

    private static func relative(_ url: URL, to root: URL) -> String {
        url.resolvingSymlinksInPath().path
            .replacingOccurrences(of: root.resolvingSymlinksInPath().path + "/", with: "")
    }

    private enum CoverageError: Error {
        case sourcesRootNotFound
    }
}
