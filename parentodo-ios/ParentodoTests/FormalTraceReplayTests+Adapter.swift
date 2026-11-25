import Foundation
@testable import Parentodo

/// Drives one formal trace through the code the app runs on Apply:
/// ScheduleEditViewModel (the "no past schedules" guard) -> FamilyDataStore -> ScheduleShiftService,
/// and FamilyDataStore.toggleTodo for Complete / Revert. The repository is a mock whose commit
/// returns the rows the store itself planned, so the compared state is the Swift planner's output.
@MainActor
final class FormalTraceSwiftAdapter {
    enum Outcome: Equatable {
        case applied
        case refused(code: String?, message: String?)
        case unsupported(String)
    }

    /// Real refusal messages mapped to the trace error codes. One table, per the trace contract.
    static var errorCodes: [String: String] {
        [
            AppStrings.guides(
                "schedule.error.invalid_target_date",
                defaultValue: "The selected schedule date is invalid."
            ): "past_window",
            ErrorText.shiftTargetNotPending: "not_pending",
            ErrorText.occurredOnInFuture: "future_occurrence"
        ]
    }

    private static let guideId = "formal-guide"
    private static let subscriptionId = "formal-sub"
    /// A Todo without "subject" is for this member, as in the Node replay.
    private static let childId = "child-1"

    let days: FormalTraceDays
    let today: String
    let repo = MockTodoRepository()
    let store: FamilyDataStore

    let subscriptions: [String: FormalTraceSubscription]
    let subjects: [String: String]

    init(trace: FormalTrace) throws {
        days = FormalTraceDays(epoch: trace.epoch)
        subscriptions = trace.subscriptions
        subjects = trace.subjects
        today = try days.civil(trace.today)
        store = FamilyDataStore(
            todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository(), clock: fixedNow(today)
        )
        seedActor(in: store)
        store.todos = try trace.todos.map(makeTodo)
        repo.chainShiftHandler = { [weak repo, weak store] in
            guard let repo, let store else { return [] }
            let ids = Set(repo.capturedChainShiftAffectedTodoIds)
            return store.todos.filter { ids.contains($0.id) }
        }
    }

    func state() throws -> [FormalTraceTodo] {
        try store.todos.map(traceTodo).sorted { $0.id < $1.id }
    }

    func perform(_ step: FormalTraceStep) async throws -> Outcome {
        guard let live = store.todos.first(where: { $0.id == step.target }) else {
            return .unsupported("\(step.action): target \(step.target) is not in the state")
        }
        switch step.action {
        case "Complete":
            guard live.status == .pending else {
                return .unsupported("Complete on a \(live.status.rawValue) Todo: Swift only has a status toggle")
            }
            return await toggle(live.id, occurredOn: try step.occurredOn.map(days.civil))
        case "Revert":
            guard live.status == .done else {
                return .unsupported("Revert on a \(live.status.rawValue) Todo: Swift only has a status toggle")
            }
            return await toggle(live.id, occurredOn: nil)
        case "ShiftSolo", "ShiftChain":
            guard let delta = step.delta else { return .unsupported("\(step.action) without delta") }
            guard let mode = Self.shiftMode(action: step.action, mode: step.mode) else {
                return .unsupported("\(step.action) mode \(step.mode ?? "nil")")
            }
            return await shift(live, delta: delta, mode: mode)
        default:
            return .unsupported(step.action)
        }
    }

    private static func shiftMode(action: String, mode: String?) -> ScheduleEditViewModel.ShiftMode? {
        switch (action, mode) {
        case ("ShiftChain", nil): return .withChain
        case ("ShiftSolo", "relative"): return .soloRelative
        case ("ShiftSolo", "pinned"): return .soloPinned
        default: return nil
        }
    }

    private func toggle(_ id: String, occurredOn: String?) async -> Outcome {
        repo.toggleCalled = false
        store.lastError = nil
        await store.toggleTodo(id, occurredOn: occurredOn)?.value
        if repo.toggleCalled, store.lastError == nil { return .applied }
        return .refused(code: store.lastError.flatMap { Self.errorCodes[$0] }, message: store.lastError)
    }

    /// Each action runs the call it names, as the Node replay does. A ShiftSolo on a custom Todo is the custom
    /// shift (the sheet's only move for it); a ShiftChain runs the chain path for any Todo, though the sheet
    /// offers the chain mode only for Guide Todos.
    private func shift(_ live: Todo, delta: Int, mode: ScheduleEditViewModel.ShiftMode) async -> Outcome {
        repo.chainShiftTransactionCalled = false
        store.lastError = nil
        let viewModel = ScheduleEditViewModel(todo: live, store: store, now: fixedNow(today))
        viewModel.sheetStep = .shiftModeSelect
        viewModel.adjustDays(delta)
        if live.guideId == nil, mode != .withChain {
            await viewModel.executeCustomShift()
        } else {
            await viewModel.executeShift(mode: mode)
        }
        let message = viewModel.errorMessage ?? store.lastError
        if repo.chainShiftTransactionCalled, message == nil { return .applied }
        return .refused(code: message.flatMap { Self.errorCodes[$0] }, message: message)
    }

    private func makeTodo(_ todo: FormalTraceTodo) throws -> Todo {
        let isGuide = todo.kind == "guide"
        return Todo(
            id: todo.id,
            guideId: isGuide ? Self.guideId : nil,
            subscriptionId: try subscriptionId(for: todo, isGuide: isGuide),
            title: todo.id,
            subjectKindOverride: isGuide || subjects[todo.id] != nil ? .member : .family,
            subjectMemberIdOverride: isGuide ? subjects[todo.id] ?? Self.childId : subjects[todo.id],
            shiftIntent: try todo.intent.map(shiftIntent) ?? (isGuide ? .unchanged : nil),
            sortOrder: todo.sortOrder,
            windowStart: try days.civil(todo.window.start),
            windowEnd: try days.civil(todo.window.end),
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: todo.status == "done" ? .done : .pending,
            completedAt: nil,
            occurredOn: try todo.occurredOn.map(days.civil),
            taskType: nil,
            createdAt: nil
        )
    }

    /// As the Node replay reads it: a Guide Todo is in its named "subscription", else the shared one; a custom
    /// Todo has none, and a custom Todo that names one is a malformed trace.
    private func subscriptionId(for todo: FormalTraceTodo, isGuide: Bool) throws -> String? {
        switch (subscriptions[todo.id] ?? .unspecified, isGuide) {
        case (.named(let id), true): return id
        case (_, true): return Self.subscriptionId
        case (.named(let id), false):
            throw FormalTraceCatalogError.unreadable(todo.id, NSError(
                domain: "custom trace todo has subscription \(id)", code: 0
            ))
        case (_, false): return nil
        }
    }

    private func shiftIntent(_ intent: FormalTraceIntent) throws -> ShiftIntent {
        switch intent {
        case .relativeOffset(let delta):
            return .relativeOffset(DateComponents(day: delta))
        case .pinned(let start, let end):
            return .pinned(start: try days.civil(start), end: try days.civil(end), precision: .week)
        case .unrepresentable(let text):
            throw FormalTraceCatalogError.unreadable("intent", NSError(domain: text, code: 0))
        }
    }

    private func traceTodo(_ todo: Todo) throws -> FormalTraceTodo {
        FormalTraceTodo(
            id: todo.id,
            sortOrder: todo.sortOrder,
            kind: todo.guideId == nil ? "custom" : "guide",
            window: FormalTraceWindow(start: try days.day(todo.windowStart), end: try days.day(todo.windowEnd)),
            status: todo.status.rawValue,
            occurredOn: try todo.occurredOn.map(days.day),
            intent: try traceIntent(todo.shiftIntent)
        )
    }

    private func traceIntent(_ intent: ShiftIntent?) throws -> FormalTraceIntent? {
        switch intent ?? .unchanged {
        case .unchanged:
            return nil
        case .relativeOffset(let offset):
            guard (offset.year ?? 0) == 0, (offset.month ?? 0) == 0 else {
                return .unrepresentable("relativeOffset\(offset)")
            }
            return .relativeOffset(days: (offset.day ?? 0) + 7 * (offset.weekOfYear ?? 0))
        case .pinned(let start, let end, _):
            return .pinned(start: try days.day(start), end: try days.day(end))
        }
    }
}
