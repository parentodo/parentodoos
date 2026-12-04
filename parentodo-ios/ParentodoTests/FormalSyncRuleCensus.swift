import Foundation

/// Pins per shard how many rule edges hide (the code matched the model) and how many differ in their rule's fields, so
/// a code change that moves an edge between the two fails the shard instead of passing under the rule. A
/// full-tier-only shard is pinned once a full run records it with FORMAL_SYNC_RECORD_DIR.
enum FormalSyncRuleCensus {
    static let fileName = "rule-census.json"

    nonisolated(unsafe) private static var loaded: [String: [String: Int]]?

    @MainActor
    static func pinned() throws -> [String: [String: Int]] {
        if let loaded { return loaded }
        guard let folder = FormalSyncGraphBundle.folder else { throw FormalSyncGraphError.missingFixtures }
        let data = try Data(contentsOf: folder.appendingPathComponent(fileName))
        guard let census = try JSONSerialization.jsonObject(with: data) as? [String: [String: Int]] else {
            throw FormalSyncGraphError.line("\(fileName) is not shard -> rule census -> edges")
        }
        loaded = census
        return census
    }

    static func record(_ census: [String: Int], shard: String, in folder: String) throws {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(fileName)
        var pinned = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
        pinned[shard] = census.isEmpty ? nil : census
        let data = try JSONSerialization.data(withJSONObject: pinned, options: [.prettyPrinted, .sortedKeys])
        try (data + Data("\n".utf8)).write(to: url)
    }
}
