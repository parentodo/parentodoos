import Foundation
import FirebaseFirestore
@testable import Parentodo

/// Test-target-only transport for server-finalized projection snapshots in the local emulator.
@MainActor
struct ProjectionFixtureTransport: Sendable {
    let baseURL: URL
    let projectID: String
    let database: String
    let uniqueRoot: String
    private let authorization: String
    private let session: URLSession

    init(
        baseURL: URL = URL(string: EmulatorEndpoints.firestoreBaseURL)!,
        projectID: String = "parentodo-4e4c6",
        database: String = "(default)",
        uniqueRoot: String,
        authorization: String = "Bearer owner",
        session: URLSession = .shared
    ) throws {
        guard baseURL.scheme == "http", baseURL.host == EmulatorEndpoints.host,
              baseURL.port == EmulatorEndpoints.firestorePort else {
            throw ProjectionFixtureError.refused(
                "emulator endpoint must be loopback:\(EmulatorEndpoints.firestorePort)"
            )
        }
        guard projectID == "parentodo-4e4c6", database == "(default)" else {
            throw ProjectionFixtureError.refused("project and database are fixed to the local default emulator")
        }
        guard authorization == "Bearer owner" else {
            throw ProjectionFixtureError.refused("admin credential is invalid")
        }
        guard Self.isSafeRoot(uniqueRoot) else {
            throw ProjectionFixtureError.refused("unique root is invalid")
        }
        self.baseURL = baseURL
        self.projectID = projectID
        self.database = database
        self.uniqueRoot = uniqueRoot
        self.authorization = authorization
        self.session = session
    }

    func patch(path: String, fields: [String: Any]) async throws {
        try await request(method: "PATCH", path: path, body: ["fields": fields.mapValues(Self.encodeValue)])
    }

    func delete(path: String) async throws {
        try await request(method: "DELETE", path: path, body: nil)
    }

    func read(path: String) async throws -> [String: Any] {
        let data = try await request(method: "GET", path: path, body: nil)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fields = object["fields"] as? [String: Any] else { return [:] }
        return fields.mapValues(Self.decodeValue)
    }

    func documentIDs(collectionPath: String) async throws -> [String] {
        let data = try await request(method: "GET", path: collectionPath, body: nil)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let documents = object?["documents"] as? [[String: Any]] ?? []
        return documents.compactMap { ($0["name"] as? String)?.split(separator: "/").last.map(String.init) }
    }

    private func request(method: String, path: String, body: [String: Any]?) async throws -> Data {
        let documentPath = try validatedPath(path)
        var url = baseURL
        url.append(path: "v1/projects/\(projectID)/databases/\(database)/documents/\(documentPath)")
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ProjectionFixtureError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    private func validatedPath(_ path: String) throws -> String {
        let root = uniqueRoot.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidate = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !candidate.isEmpty, candidate == root || candidate.hasPrefix(root + "/"),
              !candidate.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw ProjectionFixtureError.refused("path is outside the unique fixture root")
        }
        return candidate
    }

    private static func isSafeRoot(_ root: String) -> Bool {
        let parts = root.split(separator: "/")
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func encodeValue(_ value: Any) -> [String: Any] {
        switch value {
        case let value as String: return ["stringValue": value]
        case let value as Int: return ["integerValue": String(value)]
        case let value as Int64: return ["integerValue": String(value)]
        case let value as Bool: return ["booleanValue": value]
        case _ as NSNull: return ["nullValue": NSNull()]
        case let value as Timestamp: return ["timestampValue": ISO8601DateFormatter().string(from: value.dateValue())]
        case let value as Date: return ["timestampValue": ISO8601DateFormatter().string(from: value)]
        case let value as [String: Any]: return ["mapValue": ["fields": value.mapValues(encodeValue)]]
        case let value as [String: String]: return ["mapValue": ["fields": value.mapValues(encodeValue)]]
        case let value as [String: Int]: return ["mapValue": ["fields": value.mapValues(encodeValue)]]
        case let value as [String: Bool]: return ["mapValue": ["fields": value.mapValues(encodeValue)]]
        case let value as [Any]: return ["arrayValue": ["values": value.map(encodeValue)]]
        default: fatalError("unsupported projection fixture value")
        }
    }

    private static func decodeValue(_ value: Any) -> Any {
        guard let value = value as? [String: Any] else { return value }
        if let string = value["stringValue"] as? String { return string }
        if let integer = value["integerValue"] as? String { return Int(integer) ?? Int64(integer) ?? integer }
        if let bool = value["booleanValue"] as? Bool { return bool }
        if value["nullValue"] != nil { return NSNull() }
        if let timestamp = value["timestampValue"] as? String {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return fractional.date(from: timestamp) ?? ISO8601DateFormatter().date(from: timestamp) ?? timestamp
        }
        // The REST API omits "fields" and "values" for an empty map or array.
        if let map = value["mapValue"] as? [String: Any] { return (map["fields"] as? [String: Any] ?? [:]).mapValues(decodeValue) }
        if let array = value["arrayValue"] as? [String: Any] { return (array["values"] as? [Any] ?? []).map(decodeValue) }
        return value
    }
}

enum ProjectionFixtureError: Error, Equatable {
    case refused(String)
    case http(Int)
}

@MainActor
struct ProjectionFixtureSupport {
    let familyId: String
    let transport: ProjectionFixtureTransport

    init(familyId: String) throws {
        self.familyId = familyId
        self.transport = try ProjectionFixtureTransport(uniqueRoot: "family/\(familyId)")
    }

    func patch(_ collection: String, _ document: String, _ fields: [String: Any]) async throws {
        try await transport.patch(path: "family/\(familyId)/\(collection)/\(document)", fields: fields)
    }

    func merge(_ collection: String, _ document: String, _ fields: [String: Any]) async throws {
        var complete = try await read(collection, document)
        complete.merge(fields) { _, replacement in replacement }
        try await patch(collection, document, complete)
    }

    /// A pending family Todo carrying every stored field, so Rules and the client decoder accept it.
    /// `overrides` replaces any default.
    func seedPendingTodo(
        _ todoId: String, updatedBy: String, updatedAt: Date, overrides: [String: Any] = [:]
    ) async throws {
        var fields: [String: Any] = [
            "title": todoId, "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(), "guide_id": NSNull(), "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(), "subscription_id": NSNull(), "guide_version": NSNull(),
            "anchor_ref": NSNull(), "anchor_offset": NSNull(), "schedule_rule": NSNull(),
            "shift_intent": ["kind": "none"], "sort_order": 1,
            "window_start": "2026-11-01", "window_end": "2026-11-01",
            "precision": Precision.day.rawValue, "status": TodoStatus.pending.rawValue,
            "memo": NSNull(), "completed_at": NSNull(), "completed_by": NSNull(),
            "archived_at": NSNull(), "archived_by": NSNull(), "deleted_at": NSNull(),
            "pending_purge_at": NSNull(), "previous_status": NSNull(), "task_type": NSNull(),
            "created_at": Timestamp(date: updatedAt), "updated_at": Timestamp(date: updatedAt),
            "updated_by": updatedBy
        ]
        fields.merge(overrides) { _, override in override }
        try await patch("todos", todoId, fields)
    }

    func patchFamily(_ fields: [String: Any]) async throws {
        try await transport.patch(path: "family/\(familyId)", fields: fields)
    }

    func readFamily() async throws -> [String: Any] {
        try await transport.read(path: "family/\(familyId)")
    }

    func documentIDs(_ collection: String) async throws -> [String] {
        try await transport.documentIDs(collectionPath: "family/\(familyId)/\(collection)")
    }

    func read(_ collection: String, _ document: String) async throws -> [String: Any] {
        try await transport.read(path: "family/\(familyId)/\(collection)/\(document)")
    }

    func delete(_ collection: String, _ document: String) async throws {
        try await transport.delete(path: "family/\(familyId)/\(collection)/\(document)")
    }
    func cleanup(paths: [String]) async throws {
        for path in paths.sorted(by: { $0.split(separator: "/").count > $1.split(separator: "/").count }) {
            try await transport.delete(path: path)
        }
    }
}
