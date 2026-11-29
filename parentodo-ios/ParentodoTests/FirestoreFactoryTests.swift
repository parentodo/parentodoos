// replay-pin: a60e966d283c
import Foundation
import Testing
@testable import Parentodo

@Suite("FirestoreFactory")
struct FirestoreFactoryTests {
    @Test("Only FirestoreFactory asks the SDK for a Firestore instance")
    func onlyTheFactoryCallsTheSDK() throws {
        let root = try Self.sourcesRoot()
        var offenders: [String] = []
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard url.lastPathComponent != "FirestoreFactory.swift" else { continue }
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where Self.callsTheSDK(line) {
                offenders.append("\(url.lastPathComponent):\(index + 1)")
            }
        }
        #expect(
            offenders.isEmpty,
            """
            An instance made outside FirestoreFactory misses the cache and emulator settings, and the \
            device eraser cannot terminate it. Call FirestoreFactory.configured(database:) at: \(offenders.sorted())
            """
        )
    }

    @Test("The emulator uses the unnamed instance, the emulator host and a memory cache")
    func emulatorPlan() {
        let plan = FirestoreSettingsPlan.make(database: "(default)", useEmulators: true)
        #expect(plan == FirestoreSettingsPlan(
            namedDatabase: nil, emulatorHost: EmulatorEndpoints.firestoreHost, cache: .memory
        ))
    }

    @Test("A release database uses its named instance, the real host and the persistent cache")
    func productionPlan() {
        let plan = FirestoreSettingsPlan.make(database: "parentodo-prod", useEmulators: false)
        #expect(plan == FirestoreSettingsPlan(namedDatabase: "parentodo-prod", emulatorHost: nil, cache: .persistent))
    }

    private static func callsTheSDK(_ line: String) -> Bool {
        let code = line.components(separatedBy: "//").first ?? line
        return code.contains("Firestore.firestore(")
    }

    // replay-path: parentodo-ios/Parentodo/Sources
    private static func sourcesRoot(from testFile: String = #filePath) throws -> URL {
        let root = URL(fileURLWithPath: testFile)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources")
        try #require(FileManager.default.fileExists(atPath: root.path), "Sources not found at \(root.path)")
        return root
    }
}
