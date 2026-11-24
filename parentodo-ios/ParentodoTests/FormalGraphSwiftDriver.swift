import Foundation
@testable import Parentodo

/// Runs one state-graph edge through the code the app runs: the Todos of the edge's source state go into a fresh
/// FamilyDataStore, then ScheduleEditViewModel (the "no past schedules" floor) -> FamilyDataStore ->
/// ScheduleShiftService for a shift, and FamilyDataStore.toggleTodo for Complete and Revert. The repository is a
/// mock whose commit returns the rows the store itself planned, so the compared state is the Swift planner's output.
@MainActor
final class FormalGraphSwiftDriver {
    enum Outcome: Equatable {
        case applied
        /// The refusal mapped to the model's reason, else the Swift message.
        case refused(String)
    }

    private static let guideId = "formal-guide"
    private static let childId = "child-1"

    let header: FormalStateGraph.Header
    private var civil: [Int: String] = [:]
    private var dayOf: [String: Int] = [:]
    private let repo = MockTodoRepository()
    private let store: FamilyDataStore

    init(header: FormalStateGraph.Header) throws {
        self.header = header
        for day in -40...40 {
            let text = try ScheduleShiftService.addDays(day, to: header.epoch)
            civil[day] = text
            dayOf[text] = day
        }
        store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        repo.chainShiftHandler = { [weak repo, weak store] in
            guard let repo, let store else { return [] }
            let ids = Set(repo.capturedChainShiftAffectedTodoIds)
            return store.todos.filter { ids.contains($0.id) }
        }
    }

    /// Real refusal messages mapped to the model's refusal reasons, read through their localization keys so the
    /// map holds in any simulator language. not_in_guide_chain is iOS's own refusal; the model has no such reason.
    static let reasons: [String: String] = [
        AppStrings.guides(
            "schedule.error.invalid_target_date",
            defaultValue: "The selected schedule date is invalid."
        ): "past_window",
        ErrorText.shiftNotInGuideChain: "not_in_guide_chain",
        ErrorText.shiftTargetNotPending: "not_pending",
        ErrorText.occurredOnInFuture: "future_occurrence"
    ]

    func run(_ step: FormalGraphStep, from state: FormalGraphState) async throws -> (Outcome, [FormalGraphTodo]) {
        repo.toggleCalled = false
        repo.chainShiftTransactionCalled = false
        repo.capturedChainShiftAffectedTodoIds = []
        store.lastError = nil
        store.clock = fixedNow(try day(state.today))
        store.todos = try state.todos.indices.map { try makeTodo(index: $0, state: state) }
        let id = header.todos[step.target].id
        guard let live = store.todos.first(where: { $0.id == id }) else { throw FormalGraphError.line(step.description) }
        let outcome: Outcome
        switch step.action {
        case "Complete", "Revert":
            outcome = await toggle(id, occurredOn: try step.occurredOn.map(day), store: store, repo: repo)
        case "ShiftSolo", "ShiftChain":
            guard let delta = step.delta else { throw FormalGraphError.line(step.description) }
            let mode: ScheduleEditViewModel.ShiftMode = step.action == "ShiftChain"
                ? .withChain : step.mode == "pinned" ? .soloPinned : .soloRelative
            outcome = await shift(live, delta: delta, mode: mode, today: try day(state.today), store: store, repo: repo)
        default:
            throw FormalGraphError.line(step.description)
        }
        let after = try header.todos.map { todo in
            guard let row = store.todos.first(where: { $0.id == todo.id }) else { throw FormalGraphError.line(todo.id) }
            return try graphTodo(row)
        }
        return (outcome, after)
    }

    private func toggle(_ id: String, occurredOn: String?, store: FamilyDataStore, repo: MockTodoRepository) async -> Outcome {
        await store.toggleTodo(id, occurredOn: occurredOn)?.value
        if repo.toggleCalled, store.lastError == nil { return .applied }
        return refusal(store.lastError)
    }

    /// A ShiftSolo on a custom Todo is the custom shift (the sheet's only move for it); a ShiftChain runs the chain
    /// path for any Todo, though the sheet offers the chain mode only for Guide Todos.
    private func shift(
        _ live: Todo, delta: Int, mode: ScheduleEditViewModel.ShiftMode, today: String,
        store: FamilyDataStore, repo: MockTodoRepository
    ) async -> Outcome {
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
        return refusal(message)
    }

    private func refusal(_ message: String?) -> Outcome {
        guard let message else { return .refused("no message") }
        return .refused(Self.reasons[message] ?? "unmapped '\(message)'")
    }

    private func day(_ value: Int) throws -> String {
        guard let text = civil[value] else { throw FormalGraphError.line("day \(value)") }
        return text
    }

    private func dayNumber(_ text: String) throws -> Int {
        if let day = dayOf[text] { return day }
        return try ScheduleShiftService.daysBetween(header.epoch, text)
    }

    private func makeTodo(index: Int, state: FormalGraphState) throws -> Todo {
        let meta = header.todos[index]
        let todo = state.todos[index]
        let isGuide = meta.kind == "guide"
        return Todo(
            id: meta.id,
            guideId: isGuide ? Self.guideId : nil,
            subscriptionId: isGuide ? state.subscriptions[index] : nil,
            title: meta.id,
            subjectKindOverride: isGuide ? .member : .family,
            subjectMemberIdOverride: isGuide ? Self.childId : nil,
            shiftIntent: try todo.intent.map(shiftIntent) ?? (isGuide ? .unchanged : nil),
            sortOrder: meta.sortOrder,
            windowStart: try day(todo.start),
            windowEnd: try day(todo.end),
            // The model has no precision. No shift rule in its range reads it (shifts move by whole days), so the
            // Node replay's "day" and this .week give the same result.
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: todo.done ? .done : .pending,
            completedAt: nil,
            occurredOn: try todo.occurredOn.map(day),
            taskType: nil,
            createdAt: nil
        )
    }

    private func shiftIntent(_ intent: FormalGraphTodo.Intent) throws -> ShiftIntent {
        switch intent {
        case .relativeOffset(let days): return .relativeOffset(DateComponents(day: days))
        case .pinned(let start, let end): return .pinned(start: try day(start), end: try day(end), precision: .week)
        }
    }

    private func graphTodo(_ todo: Todo) throws -> FormalGraphTodo {
        FormalGraphTodo(
            start: try dayNumber(todo.windowStart),
            end: try dayNumber(todo.windowEnd),
            done: todo.status == .done,
            occurredOn: try todo.occurredOn.map(dayNumber),
            intent: try graphIntent(todo.shiftIntent)
        )
    }

    private func graphIntent(_ intent: ShiftIntent?) throws -> FormalGraphTodo.Intent? {
        switch intent ?? .unchanged {
        case .unchanged:
            return nil
        case .relativeOffset(let offset):
            guard (offset.year ?? 0) == 0, (offset.month ?? 0) == 0 else {
                throw FormalGraphError.line("relativeOffset \(offset) has no day form")
            }
            return .relativeOffset((offset.day ?? 0) + 7 * (offset.weekOfYear ?? 0))
        case .pinned(let start, let end, _):
            return .pinned(try dayNumber(start), try dayNumber(end))
        }
    }
}
