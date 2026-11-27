import Foundation
import Testing
@testable import Parentodo

@Suite("FirestoreFactory")
struct FirestoreFactoryTests {
    @Test("Only FirestoreFactory asks the SDK for a Firestore instance")
    func onlyTheFactoryCallsTheSDK() throws {
        let root = try Self.sourcesRoot()
        var offenders: [String] = []
        for file in try SwiftSourceScan.swiftFiles(under: root) where file.url.lastPathComponent != "FirestoreFactory.swift" {
            offenders += Self.sdkCalls(in: file.scan).map { "\(file.url.lastPathComponent):\($0)" }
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

    @Test("A call split over lines is found, and a comment, a string or a URL's // is not a call")
    func sdkCallsAreFoundInTheCode() {
        #expect(Self.sdkCalls(in: SwiftSourceScan("let db = Firestore\n    .firestore(\n        app: app)\n")) == [1])
        #expect(Self.sdkCalls(in: SwiftSourceScan("let u = \"https://x\"; let db = Firestore.firestore()\n")) == [1])
        let quiet = SwiftSourceScan("// Firestore.firestore()\nlet s = \"Firestore.firestore(\"\n")
        #expect(Self.sdkCalls(in: quiet).isEmpty)
    }

    /// The 1-based line of each SDK call, read in the code (SwiftSourceScan), not line by line.
    private static func sdkCalls(in scan: SwiftSourceScan) -> [Int] {
        scan.matches(of: "Firestore.firestore(").map(\.line)
    }

    private static func sourcesRoot(from testFile: String = #filePath) throws -> URL {
        let root = URL(fileURLWithPath: testFile)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources")
        try #require(FileManager.default.fileExists(atPath: root.path), "Sources not found at \(root.path)")
        return root
    }
}
