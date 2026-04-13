import Foundation
import Observation

/// Foundation-only model for family member data (no Firebase imports).
struct FamilyMemberInfo: Identifiable, Sendable {
    let id: String
    let name: String
    let role: String       // "parent" or "child"
    let gender: String
    let isBorn: Bool
    let birthDate: Date?

    var isChild: Bool { role == "child" }
    var isParent: Bool { role == "parent" }

    var avatarStyle: FamilyMember.FamilyAvatarStyle {
        if role == "parent" {
            return gender == "female" ? .mama : .papa
        }
        switch gender {
        case "Boy": return .toddlerBoy
        case "Girl": return .toddlerGirl
        default: return .baby
        }
    }
}

/// Shared data store for the entire family — injected via @Environment.
/// Single source of truth: loaded once, shared across all tabs.
@Observable @MainActor
final class FamilyDataStore {
    private let todoRepo: TodoRepositoryProtocol
    private let familyRepo: FamilyRepositoryProtocol
    private let userRepo: UserRepositoryProtocol

    // Raw data
    var todos: [Todo] = [] {
        didSet {
            recompute()
            onTodosChanged?(todos, members)
        }
    }

    /// Callback for notification rescheduling — set by RescheduleCoordinator in App layer.
    /// Uses a closure to avoid importing App-layer types in Models.
    var onTodosChanged: (([Todo], [FamilyMemberInfo]) -> Void)?

    /// Callback fired once after the family is loaded (familyId resolved, members fetched).
    /// Used to trigger BriefingConfig load in App layer.
    var onFamilyLoaded: ((String) -> Void)?
    var members: [FamilyMemberInfo] = []
    var activeGuides: [GuideRecord] = []
    var availableGuides: [Guide] = []

    // Computed stats
    private(set) var groupedTodos: [TimeCategory: [Todo]] = [:]
    private(set) var completedCount: Int = 0
    private(set) var totalCount: Int = 0
    private(set) var deletedCount: Int = 0

    var lastError: String?
    var isLoaded = false
    var familyId: String?
    /// Opaque handle for the Firestore snapshot listener (Any to avoid Firebase import).
    private var todosListenerHandle: AnyObject?

    init(
        todoRepo: TodoRepositoryProtocol? = nil,
        familyRepo: FamilyRepositoryProtocol? = nil,
        userRepo: UserRepositoryProtocol? = nil
    ) {
        self.todoRepo = todoRepo ?? TodoRepository()
        self.familyRepo = familyRepo ?? FamilyRepository()
        self.userRepo = userRepo ?? UserRepository()
        self.availableGuides = GuideLoader.loadAll()
    }

    // MARK: - Load

    func loadIfNeeded(uid: String) async {
        guard !isLoaded else { return }
        do {
            if familyId == nil {
                familyId = try await userRepo.fetchFamilyId(uid: uid)
            }
            guard let familyId else { return }

            // Start real-time listener for todos (picks up changes from other devices)
            if todosListenerHandle == nil {
                let handle = todoRepo.listenToTodos(familyId: familyId) { [weak self] newTodos in
                    self?.todos = newTodos
                }
                todosListenerHandle = handle
            }

            // One-shot fetch for members and guides (change infrequently)
            async let fetchedMembers = fetchMembers(familyId: familyId)
            async let fetchedGuides = todoRepo.fetchGuides(familyId: familyId)

            members = try await fetchedMembers
            activeGuides = try await fetchedGuides
            isLoaded = true
            onFamilyLoaded?(familyId)

            // Backfill task_type for todos created before taskType was introduced
            await migrateTaskTypesIfNeeded(familyId: familyId)
        } catch {
            CrashLogger.debugLog("[FamilyDataStore] load error: \(error)")
        }
    }

    // MARK: - Task Type Migration

    private static let hasMigratedTaskTypesKey = "hasMigratedTaskTypes"

    private func migrateTaskTypesIfNeeded(familyId: String) async {
        guard !UserDefaults.standard.bool(forKey: Self.hasMigratedTaskTypesKey) else { return }

        let updates = TaskTypeMigration.migrateIfNeeded(todos: todos, guides: availableGuides)
        guard !updates.isEmpty else {
            UserDefaults.standard.set(true, forKey: Self.hasMigratedTaskTypesKey)
            return
        }

        do {
            try await todoRepo.updateTaskTypes(familyId: familyId, updates: updates)
            // Optimistically apply to in-memory todos
            for update in updates {
                if let idx = todos.firstIndex(where: { $0.id == update.todoId }) {
                    todos[idx] = Todo(
                        id: todos[idx].id,
                        guideId: todos[idx].guideId,
                        guideItemId: todos[idx].guideItemId,
                        title: todos[idx].title,
                        assignedMemberId: todos[idx].assignedMemberId,
                        scheduleRule: todos[idx].scheduleRule,
                        userDeltaDays: todos[idx].userDeltaDays,
                        sortOrder: todos[idx].sortOrder,
                        windowStart: todos[idx].windowStart,
                        windowEnd: todos[idx].windowEnd,
                        precision: todos[idx].precision,
                        dueAt: todos[idx].dueAt,
                        memo: todos[idx].memo,
                        status: todos[idx].status,
                        completedAt: todos[idx].completedAt,
                        taskType: update.taskType
                    )
                }
            }
            UserDefaults.standard.set(true, forKey: Self.hasMigratedTaskTypesKey)
            CrashLogger.debugLog("[FamilyDataStore] migrated \(updates.count) task types")
        } catch {
            CrashLogger.debugLog("[FamilyDataStore] migrateTaskTypes error: \(error)")
            // Do not set the flag — retry on next launch
        }
    }

    // MARK: - Computed Access

    var childMembers: [FamilyMemberInfo] {
        members.filter(\.isChild)
    }

    var parentMembers: [FamilyMemberInfo] {
        members.filter(\.isParent)
    }

    var completionPercentage: Int {
        guard totalCount > 0 else { return 0 }
        return completedCount * 100 / totalCount
    }

    var completionRatio: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    func memberStats() -> [MemberStat] {
        let openTodos = todos.filter { $0.status != .deleted }
        var statsByMember: [String: (completed: Int, total: Int)] = [:]

        for todo in openTodos {
            let memberId = todo.assignedMemberId
            let memberName = members.first { $0.id == memberId }?.name ?? memberId
            var stat = statsByMember[memberName] ?? (0, 0)
            stat.total += 1
            if todo.status == .done { stat.completed += 1 }
            statsByMember[memberName] = stat
        }

        return statsByMember.map { MemberStat(name: $0.key, completed: $0.value.completed, total: $0.value.total) }
            .sorted { $0.name < $1.name }
    }

    func todosFor(_ category: TimeCategory) -> [Todo] {
        groupedTodos[category] ?? []
    }

    var rescheduleItems: [Todo] {
        groupedTodos[.reschedule]?.filter { $0.status == .open } ?? []
    }

    // MARK: - Guide Creation

    func createFromGuide(guide: Guide, memberId: String, anchorDate: Date) async throws {
        guard let familyId else { return }
        try await todoRepo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: anchorDate
        )
    }

    // MARK: - Mutations

    func toggleTodo(_ id: String) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let currentStatus = todos[index].status
        let newStatus: TodoStatus = (currentStatus == .open) ? .done : .open
        todos[index].status = newStatus

        Task {
            do {
                try await todoRepo.toggleTodoStatus(
                    familyId: familyId,
                    todoId: id,
                    currentStatus: currentStatus
                )
            } catch {
                todos[index].status = currentStatus
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] toggleTodo error: \(error)")
            }
        }
    }

    func softDeleteTodo(_ id: String) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let previousStatus = todos[index].status
        todos[index].status = .deleted  // Optimistic UI update

        Task {
            do {
                try await todoRepo.softDeleteTodo(familyId: familyId, todoId: id)
            } catch {
                todos[index].status = previousStatus  // Rollback
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] softDeleteTodo error: \(error)")
            }
        }
    }

    // MARK: - Schedule Shift

    func applyShiftWithChain(todoId: String, deltaDays: Int) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

        lastError = nil
        let snapshot = todos  // Rollback point
        let changed = ScheduleShiftService.shiftWithChain(target: target, allTodos: todos, deltaDays: deltaDays)
        guard !changed.isEmpty else { return }

        // Optimistic update
        for shifted in changed {
            if let idx = todos.firstIndex(where: { $0.id == shifted.id }) {
                todos[idx] = shifted
            }
        }

        let updates = changed.map { todo in
            (todoId: todo.id, fields: shiftFields(for: todo))
        }

        Task {
            do {
                try await todoRepo.batchUpdateTodos(familyId: familyId, updates: updates)
            } catch {
                todos = snapshot
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] applyShiftWithChain error: \(error)")
            }
        }
    }

    func applyShiftSolo(todoId: String, newStartDate: String) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

        lastError = nil
        let snapshot = todos
        let changed = ScheduleShiftService.shiftSolo(target: target, allTodos: todos, newStartDate: newStartDate)
        guard !changed.isEmpty else { return }

        for shifted in changed {
            if let idx = todos.firstIndex(where: { $0.id == shifted.id }) {
                todos[idx] = shifted
            }
        }

        let updates = changed.map { todo in
            (todoId: todo.id, fields: shiftFields(for: todo))
        }

        Task {
            do {
                try await todoRepo.batchUpdateTodos(familyId: familyId, updates: updates)
            } catch {
                todos = snapshot
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] applyShiftSolo error: \(error)")
            }
        }
    }

    func applyCustomShift(todoId: String, newStartDate: String) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

        lastError = nil
        let snapshot = todos
        let shifted = ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: newStartDate)

        if let idx = todos.firstIndex(where: { $0.id == todoId }) {
            todos[idx] = shifted
        }

        let updates = [(todoId: shifted.id, fields: shiftFields(for: shifted))]

        Task {
            do {
                try await todoRepo.batchUpdateTodos(familyId: familyId, updates: updates)
            } catch {
                todos = snapshot
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] applyCustomShift error: \(error)")
            }
        }
    }

    private func shiftFields(for todo: Todo) -> [String: Any] {
        var fields: [String: Any] = [
            "window_start": todo.windowStart,
            "window_end": todo.windowEnd,
            "user_delta_days": todo.userDeltaDays,
            "sort_order": todo.sortOrder
        ]
        if let dueAt = todo.dueAt {
            fields["due_at"] = dueAt
        } else {
            fields["due_at"] = NSNull()
        }
        return fields
    }

    // MARK: - Private

    private func recompute() {
        var grouped: [TimeCategory: [Todo]] = [:]
        var completed = 0
        var total = 0
        var deleted = 0

        for todo in todos {
            if todo.status == .deleted {
                deleted += 1
                continue
            }
            total += 1
            if todo.status == .done { completed += 1 }
            let category = TimeCategory.from(windowStart: todo.windowStart)
            grouped[category, default: []].append(todo)
        }

        groupedTodos = grouped
        completedCount = completed
        totalCount = total
        deletedCount = deleted
    }

    private func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        return try await todoRepo.fetchMembers(familyId: familyId)
    }
}
