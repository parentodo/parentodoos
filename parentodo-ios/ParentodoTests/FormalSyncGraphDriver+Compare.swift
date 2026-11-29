import FirebaseFirestore
import Foundation
@testable import Parentodo

/// What a replay compares after each step, and how the fed server step is written. Ghost variables (applied, told,
/// sent, cause, belief) are not in the exported states, so the alerts a step raises are not compared here.
extension FormalSyncGraphDriver {
    /// Waits until every device's code is parked at the holds the target names and no released drain pass or retry
    /// wait is still on its way to its next hold or its end. Matching holds alone are not enough: an ack or a load
    /// that ends a pass removes the device's last hold before the pass commits and finishes, and on a loaded host the
    /// pass's own awaits can let any number of this loop's yields run first. The deadline bounds a failure only: a step
    /// that settles returns at once, so the deadline costs a green run nothing. It is 60 s, because a loaded or cold host
    /// held a step's code off the CPU for more than the old 2 s (a gate sample run failed four shards and two tests in its
    /// first two minutes; settleWaitsOutASlowHost pins it). Owner order 2026-11-26: wide bounds, never shorter ones.
    static let settleDeadline: Duration = .seconds(60)

    func settle(
        _ target: FormalSyncState, within wait: Duration = FormalSyncGraphDriver.settleDeadline
    ) async -> [String] {
        let expected = expectedHolds(target)
        let clock = ContinuousClock()
        let deadline = clock.now + wait
        var stable = 0
        while true {
            if actualHolds() == expected, !devices.values.contains(where: { isWorking($0) }) {
                stable += 1
                if stable >= 4 { return [] }
            } else {
                stable = 0
            }
            if clock.now > deadline {
                deadlineHits += 1
                let actual = actualHolds()
                let working = devices.filter { isWorking($0.value) }.keys.sorted().map { "\($0) never parked" }
                let differences = Set(actual.keys).union(expected.keys).sorted().compactMap { name in
                    actual[name] == expected[name] ? nil : "\(name).holds \(actual[name] ?? []) want \(expected[name] ?? [])"
                }
                return ["settle reached its deadline with \(stable) of 4 stable samples"] + working + differences
            }
            await Task.yield()
        }
    }

    /// A drain pass that runs and waits at no drain hold, or a retry task that is scheduled and waits at no retry hold,
    /// is between two holds: the code still has work to do before the step's state is final.
    func isWorking(_ device: FormalSyncReplayDevice) -> Bool {
        let holds = device.holds.holds
        let draining = device.repo.operationDrainFamilies.contains(Self.familyId)
            && !holds.contains(where: { $0.origin == .drain })
        let retrying = device.repo.operationDrainRetries[Self.familyId] != nil
            && !holds.contains(where: { $0.kind == .retry })
        return draining || retrying
    }

    func actualHolds() -> [String: [String]] {
        devices.mapValues { device in
            device.holds.holds.map { hold in
                switch hold.kind {
                case .load, .store, .retry: hold.kind.rawValue
                default: "\(hold.kind.rawValue) op\(opNumber(hold.operationId)) \(hold.origin.rawValue)"
                }
            }.sorted()
        }
    }

    func expectedHolds(_ state: FormalSyncState) -> [String: [String]] {
        state.devices.mapValues { device in
            var holds: [String] = []
            if let direct = Self.slotHold(device.direct, origin: "direct", state: state) { holds.append(direct) }
            if let drain = Self.drainView(device.drain, state: state).hold { holds.append(drain) }
            if device.retry { holds.append("retry") }
            return holds.sorted()
        }
    }

    /// The model picks each listed op in its own DrainPick step, which the code takes without a suspension: after a load
    /// or after an op returns, the code has already picked the next listed op. Compare the model's drain in the code's
    /// terms. The model ends a pass in the step where the code does (S2b), so a running model drain is never past its list.
    static func drainView(_ drain: FormalSyncDrain, state: FormalSyncState) -> (run: Bool, again: Bool, hold: String?) {
        guard drain.run else { return (false, drain.again, nil) }
        if !drain.slot.isEmpty { return (true, drain.again, slotHold(drain.slot, origin: "drain", state: state)) }
        if !drain.loaded { return (true, drain.again, "load") }
        let next = drain.list.subtracting(drain.confirmed).min()
        return (true, drain.again, next.map { "\(callKind($0, state)) op\($0) drain" })
    }

    private static func slotHold(_ slot: FormalSyncSlot, origin: String, state: FormalSyncState) -> String? {
        switch slot.phase {
        case "call": return "\(callKind(slot.op, state)) op\(slot.op) \(origin)"
        case "replied": return "\(slot.out == "ok" ? "ack" : "failure") op\(slot.op) \(origin)"
        case "store": return "store"
        default: return nil
        }
    }

    private static func callKind(_ op: Int, _ state: FormalSyncState) -> String {
        ["chain", "solo"].contains(state.ops[op - 1].kind) ? "request" : "clientTxn"
    }

    func differences(_ target: FormalSyncState) -> [String] {
        var found: [String] = []
        for (todo, row) in target.server.sorted(by: { $0.key < $1.key }) {
            let code = FormalSyncClock.row(of: server.documents[FormalSyncClock.todoPath(todo)])
            if code != row { found.append("srv.\(todo) \(code.map(String.init(describing:)) ?? "missing") want \(row)") }
        }
        let active = activeParents
        if active != target.active { found.append("active \(active.sorted()) want \(target.active.sorted())") }
        let ids = Dictionary(uniqueKeysWithValues: opNumbers.map { ($0.value, $0.key) })
        for op in 1..<target.nextOp {
            let document = ids[op].flatMap { server.documents[FormalSyncClock.operationPath($0)] }
            let code = (document?["state"] as? String ?? "absent", Self.modelCode(document?["last_error_code"]))
            let model = target.serverOps[op - 1]
            if code != (model.state, model.code) { found.append("srvOps.op\(op) \(code) want \(model)") }
        }
        for (name, model) in target.devices.sorted(by: { $0.key < $1.key }) {
            guard let device = devices[name] else {
                found.append("\(name) has no code device")
                continue
            }
            found += differences(device, model, target: target, ids: ids).map { "\(name).\($0)" }
        }
        return found
    }

    private func differences(
        _ device: FormalSyncReplayDevice, _ model: FormalSyncDeviceState, target: FormalSyncState, ids: [Int: String]
    ) -> [String] {
        var found: [String] = []
        let store = device.store
        func rows(_ todos: [Todo]) -> [String: FormalSyncRow] {
            Dictionary(todos.map { ($0.id, FormalSyncClock.row(of: $0)) }, uniquingKeysWith: { first, _ in first })
        }
        if rows(store.todos) != model.view || store.todos.count != model.view.count {
            found.append("view \(store.todos.count) rows \(rows(store.todos)) want \(model.view)")
        }
        if rows(store.authoritativeTodos) != model.auth || store.authoritativeTodos.count != model.auth.count {
            found.append("auth \(store.authoritativeTodos.count) rows \(rows(store.authoritativeTodos)) want \(model.auth)")
        }
        for todo in Set(model.lineage.keys).union(store.todoMutationOwners.keys).sorted() {
            let code = (store.todoMutationOwners[todo] ?? []).map { step in
                FormalSyncLineageStep(
                    previous: FormalSyncClock.row(of: step.token.previous),
                    optimistic: FormalSyncClock.row(of: step.token.optimistic),
                    failed: step.failed, op: device.op(of: step.token.revision)
                )
            }
            if code != model.lineage[todo] ?? [] { found.append("lin.\(todo) \(code) want \(model.lineage[todo] ?? [])") }
            let owner = device.op(of: store.todoMutationResultOwners[todo])
            if owner != model.owner[todo] ?? 0 { found.append("own.\(todo) op\(owner) want op\(model.owner[todo] ?? 0)") }
        }
        let pending = device.storage.pendingWritePaths.map { opNumber($0.documentID) }
        if pending != model.pending { found.append("pend \(pending) want \(model.pending)") }
        for op in 1..<target.nextOp {
            // LC5e: the model's cacheOps "ended" is the device's LocallyEndedOperationLog entry, and an ended op's
            // cached doc is no longer tracked; a pending op still reads "queued" (cacheOp).
            let ended = ids[op].map { device.ledger.contains(familyId: Self.familyId, operationId: $0) } ?? false
            let modelEnded = model.cacheOps[op - 1] == "ended"
            if ended != modelEnded { found.append("cacheOps.op\(op) ended \(ended) want \(modelEnded)") }
            guard model.cacheOp(op) != "ended" else { continue }
            let cached = ids[op].flatMap { device.storage.cache[FormalSyncClock.operationPath($0)] }
            let state = cached?["state"] as? String ?? "absent"
            if state != model.cacheOp(op) { found.append("cacheOps.op\(op) \(state) want \(model.cacheOp(op))") }
        }
        let reported = Set(store.reportedTerminalOperationIDs.map { opNumber($0) })
        if reported != model.reported { found.append("reported \(reported.sorted()) want \(model.reported.sorted())") }
        if device.launches != model.scheduled { found.append("sched \(device.launches) want \(model.scheduled)") }
        let retry = device.repo.operationDrainRetries[Self.familyId] != nil
        if retry != model.retry { found.append("retry \(retry) want \(model.retry)") }
        let drain = Self.drainView(model.drain, state: target)
        let running = device.repo.operationDrainFamilies.contains(Self.familyId)
        let again = device.repo.operationDrainFamilies.contains(device.repo.pendingOperationDrainKey(familyId: Self.familyId))
        if running != drain.run || again != drain.again {
            found.append("drain run \(running) again \(again) want run \(drain.run) again \(drain.again)")
        }
        if device.storage.isOnline != model.online { found.append("online \(device.storage.isOnline) want \(model.online)") }
        return found
    }

    private static func modelCode(_ value: Any?) -> String {
        switch value as? String {
        case nil: ""
        case "invalid_request": "invalid"
        case "permission_denied": "permission"
        case "schedule_in_past": "past"
        case let code?: code
        }
    }

    /// Writes the successor's Todos the way planChainShiftCommit does for a relative chain shift: the window, the
    /// accumulated shift_intent and anchor_offset, updated_at (the model's label) and updated_by.
    func writeServerShift(from source: FormalSyncState, to target: FormalSyncState, actor: String) {
        for (todo, row) in target.server where source.server[todo] != row {
            let path = FormalSyncClock.todoPath(todo)
            var document = server.documents[path] ?? [:]
            let delta = row.start - (source.server[todo]?.start ?? row.start)
            let intent = document["shift_intent"] as? [String: Any]
            let prior = (intent?["offset"] as? [String: Any])?["day"] as? Int ?? 0
            let offset: [String: Any] = ["year": 0, "month": 0, "week_of_year": 0, "day": prior + delta]
            document["window_start"] = FormalSyncClock.dayText(row.start)
            document["window_end"] = FormalSyncClock.dayText(row.start)
            document["precision"] = "day"
            document["status"] = row.status
            document["shift_intent"] = ["kind": "relativeOffset", "offset": offset]
            document["anchor_offset"] = offset
            document["updated_at"] = Timestamp(date: FormalSyncClock.label(row.rev))
            document["updated_by"] = actor
            server.documents[path] = document
        }
    }

    /// Answers a held commitChainShift request with the edge's wire reply, in the callable protocol's shape: 200
    /// {result: {ok, updatedTodoIds, updatedTodos, updatedAt, acknowledgedAt}} (callableTodoSnapshot rows, dates as
    /// ISO strings), or {error: {status, message, details: {reason}}} with the HTTP status.
    func answer(_ wire: FormalSyncURLProtocol, _ outcome: Substring, target: FormalSyncState) {
        let reply = Self.reply(outcome, documents: server.documents, rev: target.rev)
        problems += reply.problems
        wire.respond(status: reply.status, json: reply.json)
    }

    static func reply(_ outcome: Substring, documents: [String: [String: Any]], rev: Int)
        -> (status: Int, json: [String: Any], problems: [String]) {
        let words = outcome.split(separator: " ").map(String.init)
        let status = Int(words.first ?? "") ?? 500
        guard status == 200 else {
            let callable = (words.count > 1 ? words[1] : "internal").uppercased().replacingOccurrences(of: "-", with: "_")
            let message = words.dropFirst(2).joined(separator: " ")
            // callableError sends a mapped reason as details.reason too (index-shared.js); internal has none.
            var error: [String: Any] = ["status": callable, "message": message]
            if status != 500 { error["details"] = ["reason": message] }
            return (status, ["error": error], [])
        }
        var snapshots: [[String: Any]] = []
        var problems: [String] = []
        for text in words.dropFirst(2) {
            let fields = text.split(separator: ",").map(String.init)
            let document = documents[FormalSyncClock.todoPath(fields[0])] ?? [:]
            if let row = FormalSyncClock.row(of: document), "\(fields[0]),\(row)" != text {
                problems.append("reply row \(text) but the server holds \(row)")
            }
            snapshots.append(callableSnapshot(document, id: fields[0]))
        }
        let now = iso(FormalSyncClock.label(rev))
        let ids = snapshots.compactMap { $0["id"] as? String }.sorted()
        return (200, ["result": [
            "ok": true, "updatedTodoIds": ids, "updatedTodos": snapshots, "updatedAt": now, "acknowledgedAt": now
        ]], problems)
    }

    private static func callableSnapshot(_ document: [String: Any], id: String) -> [String: Any] {
        var snapshot = document.mapValues { value -> Any in
            (value as? Timestamp).map { iso($0.dateValue()) } ?? value
        }
        snapshot["id"] = id
        return snapshot
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
