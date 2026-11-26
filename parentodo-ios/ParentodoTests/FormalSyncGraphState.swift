import Foundation

/// One state of a sync graph, decoded from its canonical JSON line. Functions over 1..N are arrays (op 1 first),
/// an empty function is []. Only what the replay drives or compares is decoded.
struct FormalSyncRow: Equatable, Sendable, CustomStringConvertible {
    let start: Int
    let status: String
    let rev: Int

    var description: String { "\(start),\(status),\(rev)" }
}

struct FormalSyncSlot: Equatable, Sendable {
    let op: Int
    let phase: String
    let out: String
    let ack: String

    var isEmpty: Bool { phase == "none" }
}

struct FormalSyncLineageStep: Equatable, Sendable, CustomStringConvertible {
    let previous: FormalSyncRow
    let optimistic: FormalSyncRow
    let failed: Bool
    let op: Int

    var description: String { "op\(op) \(previous)->\(optimistic)\(failed ? " failed" : "")" }
}

struct FormalSyncDrain: Sendable {
    let run: Bool
    let again: Bool
    let loaded: Bool
    let confirmed: Set<Int>
    let list: Set<Int>
    let slot: FormalSyncSlot
}

struct FormalSyncOp: Sendable {
    let kind: String
    let device: String
    let todo: String
    let delta: Int
    let ids: [String]
    let expected: [String: Int]

    var isShift: Bool { kind == "chain" || kind == "solo" }

    /// Must match opKey in functions/test/formal-sync-graph-replay.test.js.
    var requestKey: String {
        let labels = expected.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        return "\(kind) \(device) \(todo) \(delta) ids=\(ids.joined(separator: ",")) exp=\(labels)"
    }
}

struct FormalSyncDeviceState: Sendable {
    let auth: [String: FormalSyncRow]
    let view: [String: FormalSyncRow]
    let lineage: [String: [FormalSyncLineageStep]]
    let owner: [String: Int]
    let pending: [Int]
    let cacheOps: [String]
    let direct: FormalSyncSlot
    let drain: FormalSyncDrain
    let reported: Set<Int>
    let retry: Bool
    let scheduled: Bool
    let online: Bool
    let base: Bool
    let pc: Int

    func cacheOp(_ op: Int) -> String { pending.contains(op) ? "queued" : cacheOps[op - 1] }
}

struct FormalSyncState: Sendable {
    let server: [String: FormalSyncRow]
    let serverOps: [(state: String, code: String)]
    let ops: [FormalSyncOp]
    let rev: Int
    let today: Int
    let nextOp: Int
    /// family.active_parent_user_ids: the uids Deactivate has not removed.
    let active: Set<String>
    let devices: [String: FormalSyncDeviceState]

    init(line: Substring) throws {
        guard let json = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            throw FormalSyncGraphError.line(String(line.prefix(80)))
        }
        let parse = FormalSyncStateParser(json: json)
        server = try parse.rows(json["srv"])
        serverOps = try parse.list(json["srvOps"]).map { op in
            let fields = try parse.object(op)
            return (try parse.string(fields["st"]), try parse.string(fields["code"]))
        }
        ops = try parse.list(json["ops"]).map { op in
            let fields = try parse.object(op)
            return FormalSyncOp(
                kind: try parse.string(fields["kind"]), device: try parse.string(fields["dev"]),
                todo: try parse.string(fields["todo"]), delta: try parse.int(fields["delta"]),
                ids: try parse.list(fields["ids"]).map { try parse.string($0) },
                expected: try parse.object(fields["exp"]).mapValues { try parse.int($0) }
            )
        }
        rev = try parse.int(json["rev"])
        today = try parse.int(json["today"])
        nextOp = try parse.int(json["nextOp"])
        active = Set(try parse.list(json["active"]).map { try parse.string($0) })
        var devices: [String: FormalSyncDeviceState] = [:]
        for name in try parse.object(json["online"]).keys {
            devices[name] = try parse.device(name)
        }
        self.devices = devices
    }
}

private struct FormalSyncStateParser {
    let json: [String: Any]

    func device(_ name: String) throws -> FormalSyncDeviceState {
        func field(_ key: String) throws -> Any? { try object(json[key])[name] }
        let lineage = try object(try field("lin")).mapValues { steps in
            try list(steps).map { step in
                let fields = try object(step)
                return FormalSyncLineageStep(
                    previous: try row(fields["prev"]), optimistic: try row(fields["opt"]),
                    failed: try bool(fields["failed"]), op: try int(fields["op"])
                )
            }
        }
        let drain = try object(try field("drain"))
        return FormalSyncDeviceState(
            auth: try rows(try field("auth")),
            view: try rows(try field("view")),
            lineage: lineage,
            owner: try object(try field("own")).mapValues { try int($0) },
            pending: try list(try field("pend")).map { try int($0) },
            cacheOps: try list(try field("cacheOps")).map { try string($0) },
            direct: try slot(try field("direct")),
            drain: FormalSyncDrain(
                run: try bool(drain["run"]), again: try bool(drain["again"]), loaded: try bool(drain["loaded"]),
                confirmed: Set(try list(drain["conf"]).map { try int($0) }),
                list: Set(try list(drain["list"]).map { try int($0) }),
                slot: try slot(drain["slot"])
            ),
            reported: Set(try list(try field("reported")).map { try int($0) }),
            retry: try bool(try field("retry")),
            scheduled: try bool(try field("sched")),
            online: try bool(try field("online")),
            base: try bool(try field("base")),
            pc: try int(try field("pc"))
        )
    }

    func slot(_ value: Any?) throws -> FormalSyncSlot {
        let fields = try object(value)
        return FormalSyncSlot(
            op: try int(fields["op"]), phase: try string(fields["ph"]), out: try string(fields["out"]),
            ack: try string(fields["ack"])
        )
    }

    func rows(_ value: Any?) throws -> [String: FormalSyncRow] {
        if let empty = value as? [Any], empty.isEmpty { return [:] }
        return try object(value).mapValues(row)
    }

    func row(_ value: Any?) throws -> FormalSyncRow {
        let fields = try object(value)
        return FormalSyncRow(start: try int(fields["start"]), status: try string(fields["status"]), rev: try int(fields["rev"]))
    }

    func object(_ value: Any?) throws -> [String: Any] {
        if let object = value as? [String: Any] { return object }
        if let empty = value as? [Any], empty.isEmpty { return [:] }
        throw FormalSyncGraphError.line("not an object: \(String(describing: value))")
    }

    func list(_ value: Any?) throws -> [Any] {
        guard let list = value as? [Any] else { throw FormalSyncGraphError.line("not a list: \(String(describing: value))") }
        return list
    }

    func string(_ value: Any?) throws -> String {
        guard let text = value as? String else { throw FormalSyncGraphError.line("not a string: \(String(describing: value))") }
        return text
    }

    func int(_ value: Any?) throws -> Int {
        guard let number = value as? NSNumber else {
            throw FormalSyncGraphError.line("not an int: \(String(describing: value))")
        }
        return number.intValue
    }

    func bool(_ value: Any?) throws -> Bool {
        guard let flag = value as? Bool else { throw FormalSyncGraphError.line("not a bool: \(String(describing: value))") }
        return flag
    }
}
