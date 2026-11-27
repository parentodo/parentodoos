import FirebaseFirestore
import Foundation
import os
@testable import Parentodo

/// Runs one device stack per model device over one shared fake server: the real FamilyDataStore, the real
/// TodoRepository and the real lifecycle API client, with the S1 storage fake, the URLProtocol stub, the drain
/// launcher, the retry wait and the clocks as the only fakes. Each model step is one call into that code or one
/// release of a hold; FormalSyncGraphDriver+Compare.swift says what is compared after it.
@MainActor
final class FormalSyncGraphDriver {
    nonisolated static let familyId = "family-1"

    let graph: FormalSyncGraph
    let server = FakeSyncServer(clock: FormalSyncClock.label(0))
    private(set) var devices: [String: FormalSyncReplayDevice] = [:]
    var today: Int {
        didSet {
            let value = today
            day.withLock { $0 = value }
        }
    }
    /// The lifecycle API client reads now off the main actor, so its clock follows the model's day.
    let day = OSAllocatedUnfairLock(initialState: 0)
    var repoNow = FormalSyncClock.label(0)
    private(set) var opNumbers: [String: Int] = [:]
    private var nextOpNumber = 1
    var problems: [String] = []
    /// Waits that ran to settleDeadline. Each one is already a difference; replayShard stops a shard after two edges
    /// that hit it, so a shard whose code never makes the hold the model expects fails inside its allowance.
    var deadlineHits = 0
    var recorded: [String: [String: Any]] = [:]

    init(graph: FormalSyncGraph) {
        self.graph = graph
        today = graph.header.constants.today0
        let today0 = today
        day.withLock { $0 = today0 }
        let tag = UUID().uuidString.prefix(8).lowercased()
        let uids = graph.header.constants.devices
        let members = uids.values.sorted().map(FormalSyncClock.parent) + [FormalSyncClock.child]
        for (name, uid) in uids.sorted(by: { $0.key < $1.key }) {
            devices[name] = FormalSyncReplayDevice(
                name: name, uid: uid, host: "\(tag)-\(name).formal-sync.invalid", members: members, driver: self
            )
        }
    }

    var storeNow: Date { FormalSyncClock.noon(today) }

    /// The server family doc's active_parent_user_ids, which the Rules read.
    var activeParents: Set<String> {
        Set(server.documents[FormalSyncClock.familyPath]?["active_parent_user_ids"] as? [String] ?? [])
    }

    func name(_ operation: TodoMutationOperation) {
        guard opNumbers[operation.id] == nil else { return }
        opNumbers[operation.id] = nextOpNumber
        nextOpNumber += 1
    }

    func opNumber(_ id: String?) -> Int { id.flatMap { opNumbers[$0] } ?? -1 }

    func setUp(_ initial: FormalSyncState) async throws {
        server.documents[FormalSyncClock.familyPath] = ["active_parent_user_ids": initial.active.sorted()]
        for (todo, rank) in graph.header.constants.todos {
            guard let row = initial.server[todo] else { continue }
            server.documents[FormalSyncClock.todoPath(todo)] = FormalSyncClock.todoDocument(todo, rank: rank, row: row)
        }
        for device in devices.values.sorted(by: { $0.name < $1.name }) {
            try await device.store.prepareFamilyContext(familyId: Self.familyId, uid: device.uid)
            device.storage.refreshCacheFromServer(collection: "todos", familyId: Self.familyId)
            device.storage.refreshCacheFromServer(collection: "operations", familyId: Self.familyId)
            device.storage.deliverTodoSnapshot()
            await device.storage.deliverOperationSnapshot()
        }
        let found = await settle(initial) + differences(initial)
        guard found.isEmpty else { throw FormalSyncGraphError.line("initial state: \(found)") }
    }

    func run(_ edge: FormalSyncGraph.Edge, from source: FormalSyncState, to target: FormalSyncState) async throws
        -> [String] {
        problems = []
        let words = edge.words.map(String.init)
        let action = words[0]
        let device = words.count > 1 ? devices[words[1]] : nil
        let path = words.count > 2 ? words[2] : "-"
        let choice = words.count > 3 ? words[3] : "-"
        nextOpNumber = source.nextOp
        if let device { device.holds.origin = path == "direct" || action == "UserShift" ? .direct : .drain }
        switch (action, device) {
        case ("DayPasses", _):
            today += 1
        case ("Deactivate", _):
            // The parent leaves: the family doc drops the uid, so the Rules and the callable refuse it from here on.
            let remaining = activeParents.subtracting([words[1]]).sorted()
            server.documents[FormalSyncClock.familyPath]?["active_parent_user_ids"] = remaining
        case ("UserShift", let device?):
            try userShift(device, source: source, target: target)
        case ("UserToggle", let device?):
            try await userToggle(device, source: source, target: target)
        case ("SyncOpWrite", let device?):
            device.storage.flushPendingWrites(count: 1)
        case ("DrainStart", let device?):
            device.holds.origin = .drain
            if device.launches == 0 { problems.append("\(device.name).sched DrainStart with no drain launched") }
            device.launches -= 1
            let repo = device.repo
            Task { await repo.drainOperations(familyId: Self.familyId) }
        case ("RetryFires", let device?):
            device.holds.origin = .drain
            release(device, .retry, op: nil, origin: nil, .proceed)
        case ("DrainPick", let device?):
            if let state = source.devices[device.name], state.drain.run, state.drain.slot.isEmpty, !state.drain.loaded {
                release(device, .load, op: nil, origin: nil, .proceed)
            }
        case ("Send", let device?):
            try send(device, path: path, choice: choice, edge: edge, source: source, target: target)
        case ("Ack", let device?):
            let slot = try slot(of: device, path, in: source)
            release(device, .ack, op: slot.op, origin: FormalSyncHold.Origin(rawValue: path), choice == "fail" ? .fail(FakeTodoSyncStorage.unavailable) : .proceed)
        case ("DrainFail", let device?):
            let slot = try slot(of: device, "drain", in: source)
            release(device, .failure, op: slot.op, origin: .drain, .proceed)
        case ("StoreResult", let device?):
            release(device, .store, op: nil, origin: nil, .proceed)
            if let task = device.directTask { await finish(task, "\(device.name).store call") }
            device.directTask = nil
        case ("DeliverTodos", let device?):
            device.storage.refreshCacheFromServer(collection: "todos", familyId: Self.familyId)
            device.storage.deliverTodoSnapshot()
        case ("DeliverOps", let device?):
            device.storage.refreshCacheFromServer(collection: "operations", familyId: Self.familyId)
            await device.storage.deliverOperationSnapshot()
        case ("GoOffline", let device?):
            device.storage.isOnline = false
        case ("GoOnline", let device?):
            device.storage.isOnline = true
            device.repo.scheduleDrain(familyId: Self.familyId)
        default:
            throw FormalSyncGraphError.unsupported(String(edge.action))
        }
        let settled = await settle(target)
        if action == "UserShift" || action == "UserToggle", let device { device.nameTokens(as: source.nextOp) }
        return problems + settled + differences(target)
    }

    func tearDown() async {
        for device in devices.values {
            device.holds.releaseAll()
            FormalSyncURLProtocol.unregister(host: device.host)
        }
        for _ in 0..<20 { await Task.yield() }
        for device in devices.values {
            device.holds.releaseAll()
            UserDefaults().removePersistentDomain(forName: device.ledgerSuite)
        }
    }

    private func userShift(_ device: FormalSyncReplayDevice, source: FormalSyncState, target: FormalSyncState) throws {
        guard let model = source.devices[device.name],
              let script = graph.header.constants.script[device.name], script.indices.contains(model.pc - 1) else {
            throw FormalSyncGraphError.line("UserShift past the script of \(device.name)")
        }
        let entry = script[model.pc - 1]
        guard entry.kind == "chain" else { throw FormalSyncGraphError.unsupported("UserShift \(entry.kind)") }
        let applies = canApply(device, todo: entry.todo, delta: entry.delta)
        guard target.nextOp > source.nextOp else {
            if model.view[entry.todo]?.status == "pending", applies {
                problems.append("the sheet allows the shift the model refuses (past check)")
            }
            return
        }
        if !applies { problems.append("the sheet refuses the shift the model takes (past check)") }
        repoNow = FormalSyncClock.createdAt(source.nextOp)
        let store = device.store
        device.directTask = Task { await store.applyShiftWithChain(todoId: entry.todo, deltaDays: entry.delta) }
    }

    private func userToggle(_ device: FormalSyncReplayDevice, source: FormalSyncState, target: FormalSyncState) async throws {
        guard target.nextOp > source.nextOp else { return }
        let op = target.ops[source.nextOp - 1]
        repoNow = FormalSyncClock.createdAt(source.nextOp)
        guard let task = device.store.toggleTodo(op.todo) else {
            problems.append("toggleTodo(\(op.todo)) started nothing: \(device.store.lastError ?? "")")
            return
        }
        await finish(task, "\(device.name).toggleTodo(\(op.todo))")
    }

    /// Waits for a store call the step started, as long as settle waits for a hold. A call that never returns is a
    /// difference of the step, not a hang of the shard.
    private func finish(_ task: Task<Void, Never>, _ call: String) async {
        let done = OSAllocatedUnfairLock(initialState: false)
        Task {
            await task.value
            done.withLock { $0 = true }
        }
        let clock = ContinuousClock()
        let deadline = clock.now + Self.settleDeadline
        while !done.withLock({ $0 }) {
            if clock.now > deadline {
                deadlineHits += 1
                problems.append("\(call) never returned")
                return
            }
            await Task.yield()
        }
    }

    private func send(
        _ device: FormalSyncReplayDevice, path: String, choice: String, edge: FormalSyncGraph.Edge,
        source: FormalSyncState, target: FormalSyncState
    ) throws {
        let slot = try slot(of: device, path, in: source)
        let op = source.ops[slot.op - 1]
        guard op.isShift else {
            server.clock = FormalSyncClock.label(source.rev + 1)
            repoNow = server.clock
            release(device, .clientTxn, op: slot.op, origin: FormalSyncHold.Origin(rawValue: path),
                    choice == "lose" ? .proceedThenFail(FakeTodoSyncStorage.unavailable) : .proceed)
            return
        }
        guard let hold = device.holds.holds.first(where: {
            $0.kind == .request && $0.origin.rawValue == path && opNumber($0.operationId) == slot.op
        }), let wire = device.holds.take(hold) else {
            problems.append("no held request for op\(slot.op) \(path)")
            return
        }
        let shift = shiftSend(device, op: op, number: slot.op, request: hold.body)
        problems += shift.differences
        recorded[op.requestKey] = shift.entry
        guard edge.outcome != "network" else {
            wire.fail(.notConnectedToInternet)
            return
        }
        if edge.outcome == "403 permission-denied not_active_parent", activeParents.contains(device.uid) {
            problems.append("\(device.name).reply \(edge.outcome) but \(device.uid) is an active parent on the server")
        }
        writeServerShift(from: source, to: target, actor: devices[op.device]?.memberId ?? "")
        if choice == "lose" {
            wire.fail(.networkConnectionLost)
        } else {
            answer(wire, edge.outcome, target: target)
        }
    }

    private func slot(of device: FormalSyncReplayDevice, _ path: String, in state: FormalSyncState) throws -> FormalSyncSlot {
        guard let model = state.devices[device.name] else { throw FormalSyncGraphError.line("no device \(device.name)") }
        return path == "direct" ? model.direct : model.drain.slot
    }

    private func release(
        _ device: FormalSyncReplayDevice, _ kind: FormalSyncHold.Kind, op: Int?, origin: FormalSyncHold.Origin?, _ release: FormalSyncRelease
    ) {
        guard let hold = device.holds.holds.first(where: {
            $0.kind == kind && (origin == nil || $0.origin == origin) && (op == nil || opNumber($0.operationId) == op)
        }) else {
            problems.append("no \(kind.rawValue) hold for op\(op ?? 0) \(origin?.rawValue ?? "")")
            return
        }
        device.holds.release(hold, release)
    }


    /// The schedule sheet's own feasibility check after the user presses the day arrow `delta` times.
    private func canApply(_ device: FormalSyncReplayDevice, todo: String, delta: Int) -> Bool {
        let store = device.store
        guard let target = store.todos.first(where: { $0.id == todo }) else { return false }
        let sheet = ScheduleEditViewModel(todo: target, store: store, now: { store.clock() })
        sheet.step(.day, by: delta)
        return sheet.canApply(.withChain)
    }
}
