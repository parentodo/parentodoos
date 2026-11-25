import FirebaseFirestore
import Foundation
@testable import Parentodo

/// Runs one anchor-graph edge through the code the app runs. The edge's source state becomes a fresh FamilyDataStore
/// (Todos with their anchor_ref and schedule_rule, the child member with its civil birth date, and the active Guides
/// whose subscriptions are decoded from Firestore-shaped documents by GuideSubscription(id:firestoreData:)), so
/// scheduleAnchorDates and anchorConflictTodoIds run on every shift. Then:
///   ShiftSolo, ShiftChain     ScheduleEditViewModel (the past floor) -> FamilyDataStore -> ScheduleShiftService
///   Complete, Revert          FamilyDataStore.toggleTodo
///   ArchiveTodo, RestoreTodo  TodoRepository.clientLifecycleFields over the Todo document; a restore reads the anchor
///                             Member and subscription documents as the restore transaction does (Q-07)
///   EditBirth                 FamilyRepository.memberBirthDateUpdate (the fields iOS writes)
///   SubscribeStale            FamilyDataStore.createFromGuide (its SR-029 drop of ended items has no edge) ->
///                             TodoRepository.guideCreatePayload, with the device's cached civil birth date
/// The repository is a mock whose commit returns the rows the store itself planned, so a shift's compared state is
/// the Swift planner's output.
@MainActor
final class FormalAnchorGraphDriver {
    struct Result: Equatable {
        /// "ok" or the model's refusal reason, else the Swift message.
        let outcome: String
        let todos: [AnchorTodo?]
        /// "civil,ts,row" after EditBirth, else nil.
        let member: String?
    }

    private static let childId = "child-1"
    private static let actorId = "parent-1"

    let header: FormalAnchorGraph.Header
    private var civil: [Int: String] = [:]
    private var dayOf: [String: Int] = [:]
    private var guideCache: [String: [GuideRecord]] = [:]
    private let repo = MockTodoRepository()
    private let store: FamilyDataStore

    init(header: FormalAnchorGraph.Header) throws {
        self.header = header
        for day in Self.earliestDay...400 {
            let text = try ScheduleShiftService.addDays(day, to: header.epoch)
            civil[day] = text
            dayOf[text] = day
        }
        store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        repo.chainShiftHandler = { [weak repo, weak store] in
            guard let repo, let store else { return [] }
            let ids = Set(repo.capturedChainShiftAffectedTodoIds)
            return store.todos.filter { ids.contains($0.id) }
        }
    }

    static let reasons: [String: String] = [
        AppStrings.guides(
            "schedule.error.invalid_target_date",
            defaultValue: "The selected schedule date is invalid."
        ): "past_window",
        ErrorText.shiftAnchorNeedsReview: "guide_anchor_conflict"
    ]

    func run(_ step: AnchorStep, from state: AnchorState) async throws -> Result {
        switch step.action {
        case "ShiftSolo", "ShiftChain": return try await shift(step, state)
        case "Complete", "Revert": return try await toggle(step, state)
        case "ArchiveTodo", "RestoreTodo": return try lifecycle(step, state)
        case "EditBirth": return try birth(step, state)
        case "SubscribeStale": return try await subscribe(step, state)
        default: throw FormalGraphError.line(step.description)
        }
    }

    private func prepare(_ state: AnchorState, today: Int? = nil) throws {
        repo.toggleCalled = false
        repo.chainShiftTransactionCalled = false
        repo.capturedChainShiftAffectedTodoIds = []
        repo.capturedGuide = nil
        store.lastError = nil
        store.clock = fixedNow(try day(today ?? state.today))
        store.todos = try state.todos.indices.compactMap { try makeTodo(index: $0, state: state) }
        store.members = [
            FamilyMemberInfo(id: Self.actorId, name: "Parent", role: "parent", gender: "female", isBorn: true,
                             birthDate: nil, userId: "user-1"),
            FamilyMemberInfo(id: Self.childId, name: "Child", role: "child", gender: "female", isBorn: true,
                             birthDate: nil, birthCivilDate: try state.civil.map { try birthCivil($0) },
                             archivedAt: state.archived ? Date(timeIntervalSince1970: 1_924_000_000) : nil)
        ]
        store.activeGuides = try guides(state)
    }

    /// The same shift with the clock on the earliest day the driver knows, so no past-window floor can refuse it. The
    /// replay reads the code's moved windows from it when G36 claims an ok>past_window flip.
    func shiftWithoutFloor(_ step: AnchorStep, from state: AnchorState) async throws -> Result {
        try await shift(step, state, today: Self.earliestDay)
    }

    private static let earliestDay = -400

    private func shift(_ step: AnchorStep, _ state: AnchorState, today: Int? = nil) async throws -> Result {
        try prepare(state, today: today)
        let id = header.todos[step.target].id
        guard let live = store.todos.first(where: { $0.id == id }) else { throw FormalGraphError.line(step.description) }
        let viewModel = ScheduleEditViewModel(todo: live, store: store, now: fixedNow(try day(today ?? state.today)))
        viewModel.sheetStep = .shiftModeSelect
        if step.months != 0 { viewModel.adjustMonths(step.months) }
        if step.days != 0 { viewModel.adjustDays(step.days) }
        let mode: ScheduleEditViewModel.ShiftMode = step.action == "ShiftChain"
            ? .withChain : step.mode == "pinned" ? .soloPinned : .soloRelative
        await viewModel.executeShift(mode: mode)
        let message = viewModel.errorMessage ?? store.lastError
        let outcome = repo.chainShiftTransactionCalled && message == nil ? "ok" : refusal(message)
        return Result(outcome: outcome, todos: try after(state), member: nil)
    }

    private func toggle(_ step: AnchorStep, _ state: AnchorState) async throws -> Result {
        try prepare(state)
        await store.toggleTodo(header.todos[step.target].id)?.value
        let outcome = repo.toggleCalled && store.lastError == nil ? "ok" : refusal(store.lastError)
        return Result(outcome: outcome, todos: try after(state), member: nil)
    }

    /// The Todo document after the client's archive or restore write. A restore reads the documents
    /// TodoRestoreWindow.anchorDocumentIds names, as the restore transaction does, so the Q-07 recompute runs, and the
    /// compared window is the one the write leaves. A trigger is pending when the write moves the Todo back to pending
    /// (the server's reactivation trigger, AR-09).
    private func lifecycle(_ step: AnchorStep, _ state: AnchorState) throws -> Result {
        guard let todo = state.todos[step.target] else { throw FormalGraphError.line(step.description) }
        let id = header.todos[step.target].id
        var data = try todoDocument(index: step.target, state: state)
        guard TodoRepository.todoFromTransactionData(id: id, data: data) != nil else {
            throw FormalGraphError.line("\(id) document does not decode")
        }
        let restore = step.action == "RestoreTodo"
        let request = TodoClientLifecycleRequest(
            todoId: id, actorMemberId: Self.actorId, target: restore ? .restore : .archive, occurredOn: nil
        )
        let anchors = try TodoRestoreWindow.anchorDocumentIds(todoId: id, todoData: data).map { ids in
            TodoRestoreAnchorDocuments(
                member: ids.memberId == Self.childId ? try memberDocument(state) : nil,
                subscription: try ids.subscriptionId.flatMap { name in
                    try ["s1", "s2"].firstIndex(of: name).map { try subscriptionDocument(index: $0, state: state) }
                }
            )
        }
        let unpinned: Bool = { if case .pinned = todo.intent { return false } else { return true } }()
        if restore, todo.prev == "p", state.hasRule[step.target], unpinned, anchors == nil {
            throw FormalGraphError.line("\(id) restore reads no anchor documents")
        }
        let outcome: String
        do {
            let fields = try TodoRepository.clientLifecycleFields(
                request: request, todoData: data, now: Date(timeIntervalSince1970: 1_924_000_000),
                restoreAnchors: restore ? anchors : nil
            )
            for (key, value) in fields {
                if value is NSNull { data.removeValue(forKey: key) } else { data[key] = value }
            }
            outcome = "ok"
        } catch {
            outcome = "error \(error)"
        }
        var todos = state.todos
        let written = try code(data["status"] as? String)
        todos[step.target] = AnchorTodo(
            status: written, start: try dayNumber(data["window_start"] as? String ?? ""),
            end: try dayNumber(data["window_end"] as? String ?? ""),
            prev: try (data["previous_status"] as? String).map(code) ?? "-",
            byCascade: data["member_archive_provenance"] != nil, intent: todo.intent,
            due: Self.due(before: todo, status: written)
        )
        return Result(outcome: outcome, todos: todos, member: nil)
    }

    /// The Todo's Firestore document in the field shapes TodoRepository writes and decodes.
    private func todoDocument(index: Int, state: AnchorState) throws -> [String: Any] {
        guard let todo = state.todos[index], let row = try makeTodo(index: index, state: state) else {
            throw FormalGraphError.line(header.todos[index].id)
        }
        let meta = header.todos[index]
        var data: [String: Any] = [
            "title": meta.id,
            "status": row.status.rawValue,
            "precision": row.precision.rawValue,
            "guide_id": "guide-\(meta.subscription)",
            "subscription_id": meta.subscription,
            "subject_kind": "member",
            "subject_member_id": Self.childId,
            "anchor_ref": ["owner_member_id": Self.childId,
                           "kind": meta.anchorKind == "birth" ? "birth_date" : "school_entry_date"],
            "shift_intent": TodoRepository.encodeShiftIntentForTransaction(row.shiftIntent ?? .unchanged),
            "window_start": row.windowStart,
            "window_end": row.windowEnd,
            "sort_order": meta.sortOrder
        ]
        if let rule = row.scheduleRule { data["schedule_rule"] = TodoRepository.encodeScheduleRuleForGuideCreation(rule) }
        if let previous = row.previousStatus { data["previous_status"] = previous.rawValue }
        if todo.byCascade {
            data["member_archive_provenance"] = ["member_id": Self.childId, "operation_id": "seed-archive"]
        }
        return data
    }

    /// The child Member's document fields a restore reads (TodoRestoreWindow: birth_civil_date only).
    private func memberDocument(_ state: AnchorState) throws -> [String: Any] {
        var data: [String: Any] = ["role": "child"]
        if let name = state.civil { data["birth_civil_date"] = try birthCivil(name) }
        return data
    }

    /// The member fields iOS writes for a birth date picked as the edge's civil date. ts is the model's Timestamp
    /// name when the written Timestamp is that civil date's (they agree), row is "written" when anchors[] is written.
    private func birth(_ step: AnchorStep, _ state: AnchorState) throws -> Result {
        let civilText = try birthCivil(step.mode)
        guard let picked = Date.fromISODateString(civilText) else { throw FormalGraphError.line(civilText) }
        let fields = FamilyRepository.memberBirthDateUpdate(
            birthDate: picked,
            anchors: [MemberAnchor(memberId: Self.childId, kind: .birthDate, date: picked)],
            memberId: Self.childId
        )
        let writtenCivil = fields["birth_civil_date"] as? String
        let name = header.births.first { (try? birthCivil($0.key)) == writtenCivil }?.key ?? "?\(writtenCivil ?? "-")"
        let stamp = (fields["birth_date"] as? Timestamp)?.dateValue()
        let agrees = writtenCivil.flatMap(CivilDatePolicy.parse) == stamp
        let ts = agrees ? header.births[name]?.timestamp ?? "?" : "?"
        let row = fields["anchors"] == nil ? state.row : "written"
        return Result(outcome: "ok", todos: state.todos, member: "\(name),\(ts),\(row)")
    }

    /// A device whose cached civil birth date is the step's adds the Guide that holds the target, as GuideDetailView
    /// does. The store keeps the items whose window has not ended and hands that Guide to the repository; the mock
    /// captures it, and guideCreatePayload builds the Todo creates the real repository queues from it. prev, byCascade
    /// and due of the created Todo are the driver's literals, so comparing them checks the driver, not app code. The
    /// model's SubscribeStale always creates the target, so the SR-029 drop of an item whose window has ended has no
    /// edge here.
    private func subscribe(_ step: AnchorStep, _ state: AnchorState) async throws -> Result {
        try prepare(state)
        let meta = header.todos[step.target]
        guard meta.anchorKind == "birth", let rule = header.rules.first(where: { $0.name == meta.rule }),
              let anchor = GuideAnchorResolution.civilNoonAnchor(
                kind: .birthDate, birthCivilDate: try birthCivil(step.mode), subscription: nil
              ) else { throw FormalGraphError.line(step.description) }
        let guide = Guide(
            id: "guide-\(meta.subscription)", anchorType: .birthDate, schoolSystem: nil, title: meta.id, subtitle: "",
            icon: "", items: [GuideItem(id: meta.id, title: meta.id, scheduleRule: Self.scheduleRule(rule),
                                        sortOrder: meta.sortOrder, taskType: nil)]
        )
        var created: Todo?
        let outcome: String
        do {
            try await store.createFromGuide(guide: guide, memberId: Self.childId, anchorDate: anchor)
            if let kept = repo.capturedGuide {
                created = try TodoRepository.guideCreatePayload(guide: kept, memberId: Self.childId, anchorDate: anchor)
                    .todos.first
            }
            outcome = "ok"
        } catch {
            outcome = "error \(error)"
        }
        var todos = state.todos
        todos[step.target] = try created.map { row in
            AnchorTodo(status: try code(row.status.rawValue), start: try dayNumber(row.windowStart),
                       end: try dayNumber(row.windowEnd), prev: "-", byCascade: false,
                       intent: try graphIntent(row.shiftIntent), due: "c")
        }
        return Result(outcome: outcome, todos: todos, member: nil)
    }

    private func refusal(_ message: String?) -> String {
        guard let message else { return "no message" }
        return Self.reasons[message] ?? "unmapped '\(message)'"
    }

    /// The Todos after a store step: windows, intent and status from the store; prev, byCascade and the pending
    /// trigger stay the model's (the store does not hold them), except that a move back to pending queues one.
    private func after(_ state: AnchorState) throws -> [AnchorTodo?] {
        try state.todos.enumerated().map { index, before in
            guard var todo = before else { return nil }
            guard let row = store.todos.first(where: { $0.id == header.todos[index].id }) else {
                throw FormalGraphError.line(header.todos[index].id)
            }
            todo.start = try dayNumber(row.windowStart)
            todo.end = try dayNumber(row.windowEnd)
            todo.intent = try graphIntent(row.shiftIntent)
            todo.status = try code(row.status.rawValue)
            todo.due = Self.due(before: before ?? todo, status: todo.status)
            return todo
        }
    }

    static func due(before: AnchorTodo, status: Character) -> Character {
        guard status == "p", before.status != "p", before.due != "c" else { return before.due }
        return "r"
    }

    private func makeTodo(index: Int, state: AnchorState) throws -> Todo? {
        guard let todo = state.todos[index] else { return nil }
        let meta = header.todos[index]
        guard let rule = header.rules.first(where: { $0.name == meta.rule }) else { throw FormalGraphError.line(meta.rule) }
        return Todo(
            id: meta.id,
            guideId: "guide-\(meta.subscription)",
            subscriptionId: meta.subscription,
            title: meta.id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: Self.childId,
            anchorRef: AnchorRef(ownerMemberId: Self.childId, kind: meta.anchorKind == "birth" ? .birthDate : .schoolEntryDate),
            scheduleRule: state.hasRule[index] ? Self.scheduleRule(rule) : nil,
            shiftIntent: try shiftIntent(todo.intent),
            sortOrder: meta.sortOrder,
            windowStart: try day(todo.start),
            windowEnd: try day(todo.end),
            precision: rule.durationMonths > 0 ? .month : rule.durationDays == 7 ? .week : .period,
            dueAt: nil,
            memo: nil,
            status: try status(todo.status),
            completedAt: nil,
            taskType: nil,
            createdAt: nil,
            previousStatus: todo.prev == "-" ? nil : try status(todo.prev)
        )
    }

    private static func scheduleRule(_ rule: FormalAnchorGraph.Rule) -> ScheduleRule {
        func parts(_ months: Int, _ days: Int) -> DateComponents {
            DateComponents(month: months == 0 ? nil : months, day: days == 0 ? nil : days)
        }
        return ScheduleRule(
            distance: parts(rule.distanceMonths, rule.distanceDays),
            target: rule.targetDay > 0 ? DateComponents(day: rule.targetDay) : nil,
            windowDuration: .components(parts(rule.durationMonths, rule.durationDays))
        )
    }

    /// The active Guides of a state: one per subscription, each decoded from its document as the app reads it.
    private func guides(_ state: AnchorState) throws -> [GuideRecord] {
        let key = "\(state.conflict) \(state.anchors)"
        if let cached = guideCache[key] { return cached }
        let records = try ["s1", "s2"].enumerated().map { index, name -> GuideRecord in
            let kind: AnchorType = index == 0 ? .birthDate : .schoolEntryDate
            let subscription = try GuideSubscription(id: name, firestoreData: try subscriptionDocument(index: index, state: state))
            return GuideRecord(id: "guide-\(name)", sourceGuideId: "guide-\(name)", anchorType: kind, subscriptions: [subscription])
        }
        guideCache[key] = records
        return records
    }

    /// The Firestore document of subscription s1 (birth) or s2 (school entry).
    private func subscriptionDocument(index: Int, state: AnchorState) throws -> [String: Any] {
        let name = index == 0 ? "s1" : "s2"
        let kind: AnchorType = index == 0 ? .birthDate : .schoolEntryDate
        var document: [String: Any] = [
            "guide_id": "guide-\(name)",
            "subject_kind": "member",
            "subject_member_id": Self.childId,
            "anchor_ref": ["owner_member_id": Self.childId, "kind": kind.rawValue],
            "guide_version": 1,
            "subscribed_at": Timestamp(seconds: 1_900_000_000, nanoseconds: 0)
        ]
        if let anchor = state.anchors[index] {
            let date = try day(anchor)
            var fields: [String: Any] = ["kind": kind.rawValue, "date": date]
            if kind == .schoolEntryDate {
                // A school anchor decodes only with the school system that produced it (GuideAnchor.swift).
                let parts = date.split(separator: "-").compactMap { Int($0) }
                fields["entry_year"] = parts[0]
                fields["school_system"] = ["entry_month": parts[1], "entry_day": parts[2], "birth_year_offset": 6]
            }
            document["anchor"] = fields
        }
        if state.conflict[index] { document["anchor_backfill"] = "conflict" }
        return document
    }

    private func birthCivil(_ name: String) throws -> String {
        guard let birth = header.births[name] else { throw FormalGraphError.line(name) }
        return try day(birth.day)
    }

    private func status(_ code: Character) throws -> TodoStatus {
        switch code {
        case "p": return .pending
        case "d": return .done
        case "a": return .archived
        default: throw FormalGraphError.line("status \(code)")
        }
    }

    private func code(_ raw: String?) throws -> Character {
        switch raw {
        case "pending": return "p"
        case "done": return "d"
        case "archived": return "a"
        default: throw FormalGraphError.line("status \(raw ?? "nil")")
        }
    }

    private func day(_ value: Int) throws -> String {
        guard let text = civil[value] else { throw FormalGraphError.line("day \(value)") }
        return text
    }

    private func dayNumber(_ text: String) throws -> Int {
        if let day = dayOf[text] { return day }
        return try ScheduleShiftService.daysBetween(header.epoch, text)
    }

    private func shiftIntent(_ intent: AnchorTodo.Intent) throws -> ShiftIntent {
        switch intent {
        case .none: return .unchanged
        case let .relative(months, days): return .relativeOffset(DateComponents(month: months, day: days))
        case let .pinned(start, end): return .pinned(start: try day(start), end: try day(end), precision: .day)
        }
    }

    private func graphIntent(_ intent: ShiftIntent?) throws -> AnchorTodo.Intent {
        switch intent ?? .unchanged {
        case .unchanged:
            return .none
        case .relativeOffset(let offset):
            guard (offset.year ?? 0) == 0 else { throw FormalGraphError.line("relativeOffset \(offset) has a year") }
            return .relative(months: offset.month ?? 0, days: (offset.day ?? 0) + 7 * (offset.weekOfYear ?? 0))
        case .pinned(let start, let end, _):
            return .pinned(start: try dayNumber(start), end: try dayNumber(end))
        }
    }
}
