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
        didSet { recompute() }
    }
    var members: [FamilyMemberInfo] = []
    var activeGuides: [GuideRecord] = []
    var availableGuides: [Guide] = []

    // Computed stats
    private(set) var groupedTodos: [TimeCategory: [Todo]] = [:]
    private(set) var completedCount: Int = 0
    private(set) var totalCount: Int = 0
    private(set) var deletedCount: Int = 0

    var isLoaded = false
    var familyId: String?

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

            async let fetchedTodos = todoRepo.fetchTodos(familyId: familyId)
            async let fetchedMembers = fetchMembers(familyId: familyId)
            async let fetchedGuides = todoRepo.fetchGuides(familyId: familyId)

            todos = try await fetchedTodos
            members = try await fetchedMembers
            activeGuides = try await fetchedGuides
            isLoaded = true
        } catch {
            CrashLogger.debugLog("[FamilyDataStore] load error: \(error)")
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

    // MARK: - Mutations

    func toggleTodo(_ id: String) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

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
                CrashLogger.debugLog("[FamilyDataStore] toggleTodo error: \(error)")
            }
        }
    }

    func softDeleteTodo(_ id: String) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        let previousStatus = todos[index].status
        todos[index].status = .deleted  // Optimistic UI update

        Task {
            do {
                try await todoRepo.softDeleteTodo(familyId: familyId, todoId: id)
            } catch {
                todos[index].status = previousStatus  // Rollback
                CrashLogger.debugLog("[FamilyDataStore] softDeleteTodo error: \(error)")
            }
        }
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
        let raw = try await fetchMemberDocs(familyId: familyId)
        return raw
    }

    private func fetchMemberDocs(familyId: String) async throws -> [FamilyMemberInfo] {
        // Use the todoRepo's db access pattern — fetch from members subcollection
        // This goes through a new repository method
        return try await (todoRepo as? TodoRepository)?.fetchMembers(familyId: familyId) ?? []
    }
}
