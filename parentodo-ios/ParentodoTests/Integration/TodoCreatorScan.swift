import Foundation
import Testing
@testable import Parentodo

/// todo-created-by round 2 (review 2026-11-26): the iOS behaviour backstop for OQ2. It does not care how a Todo payload
/// is built. Integration tests seed operations, never Todo documents, so every Todo in a test's families was written
/// by app or server code. After each test of a suite that carries `.todoCreatorScan`, this reads those families'
/// Todos from the emulator (REST, owner token, so a signed-out test is read too) and records an issue that names the
/// test for each Todo without a created_by_member_id key. AuthenticatedFamilyFixture registers the families.
@MainActor
enum TodoCreatorScanRegistry {
    private static var familiesByTest: [String: Set<String>] = [:]

    static func register(familyId: String) {
        guard !familyId.isEmpty, let test = Test.current else { return }
        familiesByTest[test.id.description, default: []].insert(familyId)
    }

    static func take(testId: String) -> Set<String> {
        familiesByTest.removeValue(forKey: testId) ?? []
    }
}

struct TodoCreatorScanTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        test.isSuite ? nil : self
    }

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        try await function()
        let familyIds = await TodoCreatorScanRegistry.take(testId: test.id.description)
        var missing: [String] = []
        for familyId in familyIds.sorted() {
            missing += try await Self.todosWithoutCreator(familyId: familyId).map { "\(familyId)/\($0)" }
        }
        if !missing.isEmpty {
            Issue.record("OQ2: Todos created without created_by_member_id in \(test.name): \(missing.joined(separator: ", "))")
        }
    }

    private static func todosWithoutCreator(familyId: String) async throws -> [String] {
        let base = "\(EmulatorEndpoints.firestoreBaseURL)/v1/projects/\(EmulatorEndpoints.projectID)"
            + "/databases/(default)/documents/family/\(familyId)/todos?pageSize=300"
        guard let url = URL(string: base) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let documents = body["documents"] as? [[String: Any]] ?? []
        return documents.compactMap { document in
            let fields = document["fields"] as? [String: Any] ?? [:]
            guard fields["created_by_member_id"] == nil, let name = document["name"] as? String else { return nil }
            return name.split(separator: "/").last.map(String.init)
        }
    }
}

extension Trait where Self == TodoCreatorScanTrait {
    /// After each test, fail on any Todo in the test's fixture families that lacks created_by_member_id.
    static var todoCreatorScan: Self { Self() }
}
