import FirebaseFirestore
import Foundation
@testable import Parentodo

/// functions/test/formal-sync-graph-replay.test.js sends these entries to the real callable, so the server half runs
/// what this client sent, not what the model says it sends.
enum FormalSyncShiftRequests {
    static let fileName = "shift-requests.json"

    typealias Fixture = [String: [String: [String: Any]]]

    nonisolated(unsafe) private static var loaded: Fixture?

    @MainActor
    static func fixture() throws -> Fixture {
        if let loaded { return loaded }
        guard let folder = FormalSyncGraphBundle.folder else { throw FormalSyncGraphError.missingFixtures }
        let data = try Data(contentsOf: folder.appendingPathComponent(fileName))
        guard let fixture = try JSONSerialization.jsonObject(with: data) as? Fixture else {
            throw FormalSyncGraphError.line("\(fileName) is not scenario -> op key -> entry")
        }
        loaded = fixture
        return fixture
    }

    /// Drops the random operationId, the today that follows the model's day the request left on (shiftSend checks it),
    /// and created_at, which follows the op's number (FormalSyncClock.createdAt), not the op.
    static func entry(request: [String: Any], registration: [String: Any]) -> [String: Any] {
        [
            "request": json(request.filter { $0.key != "operationId" && $0.key != "today" }),
            "registration": json(registration.filter { $0.key != "created_at" })
        ]
    }

    static func text(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func differences(request: [String: Any], op: FormalSyncOp) -> [String] {
        var found: [String] = []
        if request["targetTodoId"] as? String != op.todo { found.append("targetTodoId \(request["targetTodoId"] ?? "nil") want \(op.todo)") }
        if request["mode"] as? String != mode(op) { found.append("mode \(request["mode"] ?? "nil") want \(mode(op))") }
        let intent = request["chainIntent"] as? [String: Any]
        if intent?["kind"] as? String != "relativeOffset" || !isOffset(intent?["offset"], day: op.delta) {
            found.append("chainIntent \(text(intent ?? [:])) want relativeOffset day \(op.delta)")
        }
        let expected = (request["expectedUpdatedAtByTodoId"] as? [String: Any] ?? [:]).mapValues { value in
            FormalSyncClock.rev(of: (value as? String).flatMap(date))
        }
        if expected != op.expected { found.append("expectedUpdatedAtByTodoId \(expected.sorted { $0.key < $1.key }) want \(op.expected.sorted { $0.key < $1.key })") }
        return found
    }

    static func differences(registration: [String: Any], op: FormalSyncOp, memberId: String) -> [String] {
        var found: [String] = []
        let payload = registration["payload"] as? [String: Any] ?? [:]
        if registration["type"] as? String != "scheduleShift" { found.append("type \(registration["type"] ?? "nil")") }
        for (key, value) in [("actor_member_id", registration["actor_member_id"]), ("payload.actor_member_id", payload["actor_member_id"])]
            where value as? String != memberId {
            found.append("\(key) \(value ?? "nil") want \(memberId)")
        }
        if payload["target_todo_id"] as? String != op.todo { found.append("target_todo_id \(payload["target_todo_id"] ?? "nil") want \(op.todo)") }
        if payload["mode"] as? String != mode(op) { found.append("payload.mode \(payload["mode"] ?? "nil") want \(mode(op))") }
        if !isOffset(payload["offset"], day: op.delta) { found.append("offset \(payload["offset"] ?? "nil") want day \(op.delta)") }
        let affected = (payload["affected_todo_ids"] as? [String] ?? []).sorted()
        if affected != op.ids.sorted() { found.append("affected_todo_ids \(affected) want \(op.ids.sorted())") }
        let expected = (payload["expected_updated_at_by_todo_id"] as? [String: Any] ?? [:]).mapValues { value in
            FormalSyncClock.rev(of: (value as? Timestamp).map(TodoMutationTimestampRepository.revisionDate))
        }
        if expected != op.expected { found.append("expected_updated_at_by_todo_id \(expected.sorted { $0.key < $1.key }) want \(op.expected.sorted { $0.key < $1.key })") }
        return found
    }

    private static func mode(_ op: FormalSyncOp) -> String {
        op.kind == "chain" ? TodoShiftMode.chain.rawValue : op.kind
    }

    /// An absent component counts as zero.
    private static func isOffset(_ value: Any?, day: Int) -> Bool {
        guard let offset = value as? [String: Any] else { return false }
        return offset.allSatisfy { key, value in value as? Int == (key == "day" ? day : 0) } && (offset["day"] as? Int ?? 0) == day
    }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    private static func json(_ value: Any) -> Any {
        switch value {
        case let timestamp as Timestamp: return iso(timestamp.dateValue())
        case let date as Date: return iso(date)
        case is FieldValue: return "serverTimestamp"
        case let object as [String: Any]: return object.mapValues(json)
        case let list as [Any]: return list.map(json)
        default: return value
        }
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

extension FormalSyncGraphDriver {
    func shiftSend(_ device: FormalSyncReplayDevice, op: FormalSyncOp, number: Int, request: [String: Any], day: Int)
        -> (differences: [String], entry: [String: Any]) {
        var found = FormalSyncShiftRequests.differences(request: request, op: op).map { "req.op\(number) \($0)" }
        let sentToday = FormalSyncClock.dayText(day)
        if request["today"] as? String != sentToday {
            found.append("req.op\(number) today \(request["today"] ?? "nil") want \(sentToday)")
        }
        let registration = (request["operationId"] as? String).flatMap { device.gated.registrations[$0] }
        if let registration {
            found += FormalSyncShiftRequests.differences(registration: registration, op: op, memberId: device.memberId)
                .map { "reg.op\(number) \($0)" }
        } else {
            found.append("reg.op\(number) no op doc registered under the request's operationId")
        }
        let entry = FormalSyncShiftRequests.entry(request: request, registration: registration ?? [:])
        let pinned = (try? FormalSyncShiftRequests.fixture())?[graph.header.scenario]?[op.requestKey]
        if let pinned {
            if FormalSyncShiftRequests.text(pinned) != FormalSyncShiftRequests.text(entry) {
                found.append("req.op\(number) differs from \(FormalSyncShiftRequests.fileName): \(FormalSyncShiftRequests.text(entry))")
            }
        } else {
            found.append("req.op\(number) \(op.requestKey) is not in \(FormalSyncShiftRequests.fileName)")
        }
        return (found.map { "\(device.name).\($0)" }, entry)
    }
}
