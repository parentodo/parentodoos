import Foundation
@testable import Parentodo

// Lane NR's generated vectors (Fixtures/ShiftParity/vectors.json, scripts/tools/generate-shift-parity-vectors.js):
// one shift request each, with the outcome of the real server path (sortChainCandidates, selectShiftScope,
// planChainShiftCommit with the server's today). Keys inside a vector are snake_case.

struct ServerParityFile: Decodable {
    let version: Int
    let seed: Int
    let zones: [String]
    let count: Int
    let vectors: [ServerParityVector]
}

/// The server's offset: { year, month, week_of_year, day }, zeros written out.
struct ServerParityOffset: Decodable {
    let year: Int?
    let month: Int?
    let weekOfYear: Int?
    let day: Int?

    var components: DateComponents {
        DateComponents(year: year, month: month, day: day, weekOfYear: weekOfYear)
    }
}

struct ServerParityIntent: Decodable {
    let kind: String
    let offset: ServerParityOffset?
    let start: String?
    let end: String?

    var row: ShiftParityIntent {
        ShiftParityIntent(kind: kind, offset: offset.map { ShiftParityOffset($0.components) }, start: start, end: end)
    }
}

/// An input Todo, or a result row (result rows carry no kind and no sort_order).
struct ServerParityTodo: Decodable {
    let id: String
    let kind: String?
    let sortOrder: Int?
    let windowStart: String
    let windowEnd: String
    let shiftIntent: ServerParityIntent?

    var row: ShiftParityRow {
        ShiftParityRow(id: id, windowStart: windowStart, windowEnd: windowEnd, intent: shiftIntent?.row)
    }
}

struct ServerParityVector: Decodable {
    struct Result: Decodable {
        let ok: Bool
        let todos: [ServerParityTodo]?
        let error: String?
    }

    let id: String
    let zone: String
    let now: String
    let localToday: String
    let serverToday: String
    let kind: String
    let mode: String
    let target: String
    let delta: ServerParityOffset
    let todos: [ServerParityTodo]
    let result: Result

    var node: ShiftParityOutcome {
        guard result.ok else { return .refused(result.error ?? "no error code", planned: []) }
        return .moved((result.todos ?? []).map(\.row).sorted { $0.id < $1.id })
    }

    var input: String {
        let rows = todos.map { "\($0.row) so=\($0.sortOrder ?? 0)" }.joined(separator: "; ")
        return "\(zone) now=\(now) local=\(localToday) server=\(serverToday) \(kind) \(mode) \(target) "
            + "delta=\(ShiftParityOffset(delta.components)) todos=[\(rows)]"
    }
}

/// The whole Todo state after a request, or a refusal. A refusal keeps the rows the planner wrote, so a
/// difference can be told apart: same plan with a different today, or a different plan.
enum ShiftParityOutcome: CustomStringConvertible {
    case moved([ShiftParityRow])
    case refused(String, planned: [ShiftParityRow])
    case threw(String)

    func agrees(with other: ShiftParityOutcome) -> Bool {
        switch (self, other) {
        case let (.moved(lhs), .moved(rhs)): return lhs == rhs
        case let (.refused(lhs, _), .refused(rhs, _)): return lhs == rhs
        default: return false
        }
    }

    var description: String {
        switch self {
        case .moved(let rows): return "moved \(rows)"
        case let .refused(code, planned): return "refused \(code) (planned \(planned))"
        case .threw(let error): return "threw \(error)"
        }
    }
}

/// Runs one vector through the code the iOS Apply path runs, on a device whose today is the vector's
/// localToday: ScheduleEditViewModel.shiftedRows (the planner as the sheet calls it) and its no-past check for
/// Guide Todos; the stepper offset, customWindowEndsOnOrAfterToday and ScheduleShiftService.shiftCustomTodo for
/// custom Todos. The Guide check is restated here because executeShift's guard is private; it is the same
/// expression (every written row ends on or after today).
@MainActor
enum ServerParitySwiftRunner {
    static let pastWindow = "window_end_before_today"

    static func run(_ vector: ServerParityVector) -> ShiftParityOutcome {
        do {
            let todos = try vector.todos.map { try todo($0, custom: vector.kind == "custom") }
            guard let target = todos.first(where: { $0.id == vector.target }) else { return .threw("no target") }
            let store = FamilyDataStore()
            store.todos = todos
            let viewModel = ScheduleEditViewModel(todo: target, store: store, now: fixedNow(vector.localToday))
            let offset = vector.delta.components
            let plan = target.guideId == nil
                ? try customPlan(target, offset: offset, viewModel: viewModel)
                : try guidePlan(target, offset: offset, mode: vector.mode, viewModel: viewModel)
            let state = overlay(todos, plan.changed)
            return plan.allowed ? .moved(state) : .refused(pastWindow, planned: state)
        } catch {
            return .threw("\(error)")
        }
    }

    private static func guidePlan(
        _ target: Todo,
        offset: DateComponents,
        mode: String,
        viewModel: ScheduleEditViewModel
    ) throws -> (changed: [Todo], allowed: Bool) {
        let shiftMode: ScheduleEditViewModel.ShiftMode
        switch mode {
        case "chain": shiftMode = .withChain
        case "soloRelative": shiftMode = .soloRelative
        case "soloPinned": shiftMode = .soloPinned
        default: throw ServerParityError.unsupported("mode \(mode)")
        }
        let changed = try viewModel.shiftedRows(target: target, offset: offset, mode: shiftMode)
        guard !changed.isEmpty else { throw ServerParityError.unsupported("the planner moved nothing") }
        return (changed, changed.allSatisfy { $0.windowEnd >= viewModel.today })
    }

    /// The sheet moves a custom Todo's start by the stepper offset on its calendar, then by whole days.
    private static func customPlan(
        _ target: Todo,
        offset: DateComponents,
        viewModel: ScheduleEditViewModel
    ) throws -> (changed: [Todo], allowed: Bool) {
        guard let start = Date.fromISODateString(target.windowStart),
              let targetStart = offset.applyingAsSingleTodoOffset(to: start, calendar: viewModel.calendar) else {
            throw ServerParityError.unsupported("custom start \(target.windowStart) + \(offset)")
        }
        let allowed = try viewModel.customWindowEndsOnOrAfterToday(live: target, targetStart: targetStart)
        let shifted = try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: targetStart.isoDateString)
        return ([shifted], allowed)
    }

    private static func overlay(_ todos: [Todo], _ changed: [Todo]) -> [ShiftParityRow] {
        let moved = Dictionary(changed.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return todos.map { ShiftParityRow(todo: moved[$0.id] ?? $0) }.sorted { $0.id < $1.id }
    }

    private static func todo(_ input: ServerParityTodo, custom: Bool) throws -> Todo {
        Todo(
            id: input.id,
            guideId: custom ? nil : "parity-guide",
            subscriptionId: custom ? nil : "parity-sub",
            title: input.id,
            subjectKindOverride: custom ? .family : .member,
            subjectMemberIdOverride: custom ? nil : "parity-child",
            shiftIntent: try input.shiftIntent.map(shiftIntent) ?? (custom ? nil : .unchanged),
            sortOrder: input.sortOrder ?? 0,
            windowStart: input.windowStart,
            windowEnd: input.windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private static func shiftIntent(_ intent: ServerParityIntent) throws -> ShiftIntent {
        switch intent.kind {
        case "relativeOffset":
            guard let offset = intent.offset else { throw ServerParityError.unsupported("offset missing") }
            return .relativeOffset(offset.components)
        case "pinned":
            guard let start = intent.start, let end = intent.end else {
                throw ServerParityError.unsupported("pinned without start or end")
            }
            return .pinned(start: start, end: end, precision: .week)
        default:
            throw ServerParityError.unsupported("intent \(intent.kind)")
        }
    }
}

enum ServerParityError: Error, CustomStringConvertible {
    case unsupported(String)

    var description: String {
        switch self {
        case .unsupported(let what): return "UNSUPPORTED \(what)"
        }
    }
}

extension ShiftParityRow {
    init(todo: Todo) {
        let intent: ShiftParityIntent?
        switch todo.shiftIntent ?? .unchanged {
        case .unchanged: intent = nil
        case .relativeOffset(let offset):
            intent = ShiftParityIntent(kind: "relativeOffset", offset: ShiftParityOffset(offset), start: nil, end: nil)
        case .pinned(let start, let end, _):
            intent = ShiftParityIntent(kind: "pinned", offset: nil, start: start, end: end)
        }
        self.init(id: todo.id, windowStart: todo.windowStart, windowEnd: todo.windowEnd, intent: intent)
    }
}
