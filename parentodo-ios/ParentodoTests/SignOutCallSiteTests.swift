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

    /// Session.swift also calls it, on itself, when the SDK signs the user out.
    /// SignInService calls it 3 times: prepareSession (.sessionInvalid when the signed-in session cannot be prepared),
    /// refuseDeletedAccount (an already-requested deletion) and validatedSession (the launch found the session ended: account gone or invalid).
    private static let sessionSignOutCallers: [String: Int] = [
        "AccountDeletionService.swift": 1,
        "SettingViewModel.swift": 1,
        "SignInService.swift": 3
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

    private static func callSites(matching needle: String, from testFile: String = #filePath) throws -> [String: Int] {
        let root = URL(fileURLWithPath: testFile)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var counts: [String: Int] = [:]
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            let hits = lines.filter { ($0.components(separatedBy: "//").first ?? $0).contains(needle) }.count
            if hits > 0 { counts[url.lastPathComponent] = hits }
        }
        return counts
    }
}
