import Foundation
import FirebaseFirestore

enum TodoLifecycleResponseDecoder {
    static func resultBody(from data: Data) throws -> [String: Any] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = json["result"] as? [String: Any] else {
            throw TodoLifecycleAPIError.schema("Malformed response")
        }
        return body
    }

    static func customTodoWindowResolution(
        from body: [String: Any]
    ) throws -> TodoCustomTodoWindowResolution {
        guard let windowStart = body["window_start"] as? String,
              let windowEnd = body["window_end"] as? String,
              let precisionRaw = body["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let expiresRaw = body["expires_at"] as? String,
              let expiresAt = parseISO8601(expiresRaw) else {
            throw TodoLifecycleAPIError.schema("Missing or malformed custom Todo window resolution")
        }
        let dueAt: Date?
        if let dueRaw = body["due_at"] as? String {
            guard let parsed = parseISO8601(dueRaw) else {
                throw TodoLifecycleAPIError.schema("Malformed custom Todo due_at")
            }
            dueAt = parsed
        } else if body["due_at"] == nil || body["due_at"] is NSNull {
            dueAt = nil
        } else {
            throw TodoLifecycleAPIError.schema("Malformed custom Todo due_at")
        }
        return TodoCustomTodoWindowResolution(
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt,
            expiresAt: expiresAt
        )
    }

    static func mutationResult(
        from body: [String: Any]
    ) throws -> TodoMutationResult {        let updatedAt = try requiredDate(
            in: body,
            key: "updatedAt",
            message: "Missing or malformed updatedAt"
        )
        let acknowledgedAt = try requiredDate(
            in: body,
            key: "acknowledgedAt",
            message: "Missing or malformed acknowledgedAt"
        )
        return TodoMutationResult(
            updatedAt: updatedAt,
            activityId: body["activityId"] as? String,
            acknowledgedAt: acknowledgedAt
        )
    }

    static func committedReceipts(
        from data: Data,
        snapshotKey: String
    ) throws -> [TodoLifecycleMutationReceipt] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = json["result"] as? [String: Any] else {
            throw TodoLifecycleAPIError.schema(
                "Missing or malformed committed Todo snapshots"
            )
        }
        return try committedReceipts(from: body, snapshotKey: snapshotKey)
    }

    private static func committedReceipts(
        from body: [String: Any],
        snapshotKey: String
    ) throws -> [TodoLifecycleMutationReceipt] {
        let updatedAt = try requiredDate(
            in: body,
            key: "updatedAt",
            message: "Missing or malformed committed Todo snapshots"
        )
        let acknowledgedAt = try requiredDate(
            in: body,
            key: "acknowledgedAt",
            message: "Missing or malformed committed Todo snapshots"
        )
        guard let snapshots = body[snapshotKey] as? [[String: Any]], !snapshots.isEmpty else {
            throw TodoLifecycleAPIError.schema("Missing or malformed committed Todo snapshots")
        }
        let todos = snapshots.compactMap { todo(from: $0) }
        guard todos.count == snapshots.count, !todos.isEmpty else {
            throw TodoLifecycleAPIError.schema("Malformed committed Todo snapshots")
        }
        return [TodoLifecycleMutationReceipt(
            updatedAt: updatedAt,
            acknowledgedAt: acknowledgedAt,
            todos: todos
        )]
    }

    private static func requiredDate(
        in body: [String: Any],
        key: String,
        message: String
    ) throws -> Date {
        guard let value = body[key] as? String,
              let date = parseISO8601(value) else {
            throw TodoLifecycleAPIError.schema(message)
        }
        return date
    }

    private static func todo(from snapshot: [String: Any]) -> Todo? {
        guard let id = snapshot["id"] as? String else {
            return nil
        }
        return TodoRepository.todoFromTransactionData(
            id: id,
            data: normalizedTimestampData(snapshot)
        )
    }

    private static func normalizedTimestampData(
        _ snapshot: [String: Any]
    ) -> [String: Any] {
        snapshot.reduce(into: snapshot) { result, entry in
            guard timestampKeys.contains(entry.key),
                  let value = entry.value as? String,
                  let date = parseISO8601(value) else {
                return
            }
            result[entry.key] = Timestamp(date: date)
        }
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static let timestampKeys: Set<String> = [
        "updated_at",
        "created_at",
        "due_at",
        "completed_at",
        "archived_at",
        "deleted_at",
        "pending_purge_at"
    ]
}
