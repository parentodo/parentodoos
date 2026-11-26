import Foundation
import Observation

/// An op this device ended itself (review sync-d-d7, SY-11, model switch LC5e). The server answered with a terminal
/// result, but the Rules let only an active parent write the op doc, so an inactive parent's device cannot record the
/// rejection there and would re-send the op forever. The device keeps the op here instead: the drain skips it, and
/// Home shows its alert once.
struct LocallyEndedOperation: Codable, Equatable, Sendable {
    let familyId: String
    let operationId: String
    let kind: String
    let code: String
    var alerted: Bool
}

@Observable @MainActor
final class LocallyEndedOperationLog {
    static let shared = LocallyEndedOperationLog()
    private static let key = "locally_ended_operations"
    /// The newest entries are kept; an old ended op no longer has a doc any device would drain.
    private static let limit = 200

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var entries: [LocallyEndedOperation]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = Self.load(from: defaults)
    }

    func record(_ entry: LocallyEndedOperation) {
        guard !contains(familyId: entry.familyId, operationId: entry.operationId) else { return }
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        save()
    }

    func contains(familyId: String, operationId: String) -> Bool {
        entries.contains { $0.familyId == familyId && $0.operationId == operationId }
    }

    func pendingAlert(familyId: String) -> LocallyEndedOperation? {
        entries.first { $0.familyId == familyId && !$0.alerted }
    }

    func markAlerted(_ entry: LocallyEndedOperation) {
        guard let index = entries.firstIndex(where: {
            $0.familyId == entry.familyId && $0.operationId == entry.operationId
        }) else { return }
        entries[index].alerted = true
        save()
    }

    /// A stored list that no longer decodes is dropped: the ops in it would be re-sent and ended again.
    private static func load(from defaults: UserDefaults) -> [LocallyEndedOperation] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            return try JSONDecoder().decode([LocallyEndedOperation].self, from: data)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "LocallyEndedOperationLog", code: 1, message: "decode failed"))
            return []
        }
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: Self.key)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "LocallyEndedOperationLog", code: 2, message: "encode failed"))
        }
    }
}
