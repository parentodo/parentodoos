import Foundation
import Testing

/// Session.signOut(reason:) is the single sign-out path (account deletion design, section 5): it erases
/// the device and rebuilds the session graph. A new caller of the raw Auth sign-out would skip both.
@Suite("Sign-out call sites")
struct SignOutCallSiteTests {
    private static let rawSignOutFiles: Set<String> = [
        "AuthRepository.swift",
        "DeviceDataEraser.swift",
        // DEBUG --resetAuth runs at launch, before a session or any user data exists.
        "ParentodoApp.swift"
    ]

    /// Session.swift also calls it, on itself, when the SDK signs the user out (no receiver, so the needle skips it).
    /// LoginViewModel calls it 3 times: prepareSession (.sessionInvalid when the signed-in session cannot be prepared),
    /// refuseDeletedAccount (an already-requested deletion) and validatedSession, which checkExistingSession calls
    /// (the session ended: account gone or invalid).
    /// Calls are counted in the code, not by line (SwiftSourceScan): a call split over lines counts, and a comment or a
    /// string literal does not.
    private static let sessionSignOutCallers: [String: Int] = [
        "AccountDeletionViewModel.swift": 1,
        "LoginViewModel.swift": 3,
        "SettingViewModel.swift": 1
    ]

    @Test("only the Auth repository, the eraser and the DEBUG reset call the raw sign-out")
    func rawSignOutIsConfined() throws {
        let offenders = try Self.callSites(matching: ".signOut()").keys.filter { !Self.rawSignOutFiles.contains($0) }
        #expect(offenders.isEmpty, "Call Session.signOut(reason:) instead of the raw sign-out in: \(offenders.sorted())")
    }

    @Test("every caller of Session.signOut(reason:) is listed here")
    func sessionSignOutCallersAreListed() throws {
        #expect(try Self.callSites(matching: ".signOut(reason:") == Self.sessionSignOutCallers)
    }

    @Test("a caller split over lines is counted, and a comment or a string literal is not")
    func callSitesAreCountedInTheCode() {
        let files = [
            (name: "Split.swift", text: "try await session\n    .signOut(\n        reason: .userRequested)\n"),
            (name: "Twice.swift", text: "a.signOut(reason: .x); b.signOut(reason: .y)\n"),
            (name: "Quiet.swift", text: "// session.signOut(reason: .x)\n/* .signOut(reason: */ let s = \".signOut(reason:\"\n")
        ].map { (name: $0.name, scan: SwiftSourceScan($0.text)) }
        #expect(Self.callSites(matching: ".signOut(reason:", in: files) == ["Split.swift": 1, "Twice.swift": 2])
        let raw = [(name: "Raw.swift", scan: SwiftSourceScan("Auth.auth()\n    .signOut(\n)"))]
        #expect(Self.callSites(matching: ".signOut()", in: raw) == ["Raw.swift": 1])
    }

    private static func callSites(matching needle: String, from testFile: String = #filePath) throws -> [String: Int] {
        let root = URL(fileURLWithPath: testFile)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources")
        let files = try SwiftSourceScan.swiftFiles(under: root).map { (name: $0.url.lastPathComponent, scan: $0.scan) }
        try #require(!files.isEmpty, "no Swift files under \(root.path)")
        return callSites(matching: needle, in: files)
    }

    private static func callSites(
        matching needle: String, in files: [(name: String, scan: SwiftSourceScan)]
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for file in files {
            let hits = file.scan.count(of: needle)
            if hits > 0 { counts[file.name, default: 0] += hits }
        }
        return counts
    }
}
