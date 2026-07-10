import Foundation
import Observation

/// Foundation-only model for family member data (no Firebase imports).
struct FamilyMemberInfo: Identifiable, Sendable {
    let id: String
    let name: String
    let role: String       // raw Firestore value; prefer memberRole in new code
    let gender: String
    let isBorn: Bool
    let birthDate: Date?
    let anchors: [MemberAnchor]
    let archivedAt: Date?
    let archivedBy: String?
    let deletedAt: Date?
    let scheduledHardDeleteAt: Date?
    let userId: String?

    init(
        id: String,
        name: String,
        role: String,
        gender: String,
        isBorn: Bool,
        birthDate: Date?,
        anchors: [MemberAnchor] = [],
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        scheduledHardDeleteAt: Date? = nil,
        userId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.gender = gender
        self.isBorn = isBorn
        self.birthDate = birthDate
        self.anchors = anchors
        self.archivedAt = archivedAt
        self.archivedBy = archivedBy
        self.deletedAt = deletedAt
        self.scheduledHardDeleteAt = scheduledHardDeleteAt
        self.userId = userId
    }

    var memberRole: MemberRole? { MemberRole(rawValue: role) }
    var isArchived: Bool { archivedAt != nil }
    var isDeleted: Bool { deletedAt != nil }
    var isChild: Bool { memberRole == .child }
    var isParent: Bool { memberRole == .parent }

    var avatarStyle: FamilyMember.FamilyAvatarStyle {
        if memberRole == .parent {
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
    let todoRepo: TodoRepositoryProtocol
    let familyRepo: FamilyRepositoryProtocol
    private let userRepo: UserRepositoryProtocol

    // Raw data
    var todos: [Todo] = [] {
        didSet {
            detectGuideUpgradeNotice(oldTodos: oldValue, newTodos: todos)
            recompute()
            todosRevision += 1
        }
    }

    /// Increments on every todos change — used by SwiftUI .onChange to detect any mutation.
    private(set) var todosRevision: Int = 0

    // Callbacks removed — ParentodoApp uses .onChange(of: todosRevision) instead
    var members: [FamilyMemberInfo] = []
    var activeGuides: [GuideRecord] = []
    var availableGuides: [Guide] = []
    var activityFeed: [TodoActivity] = []
    var isActivityFeedLoading = false
    private var activityFeedRequestID = UUID()
    var selectedFilterMemberIds: Set<String> = []
    var selectedFilterGuideIds: Set<String> = []
    var includesUnguidedFilter = false
    var guideUpgradeNotice: String?

    // Computed stats
    private(set) var groupedTodos: [TimeCategory: [Todo]] = [:]
    private(set) var completedCount: Int = 0
    private(set) var totalCount: Int = 0
    private(set) var deletedCount: Int = 0

    var lastError: String?
    var isLoaded = false
    var familyId: String?
    var currentUserId: String?
    /// Typed handle for the Firestore snapshot listener — the wrapper lives in
    /// Repositories/ so Models/ stays Firebase-free. MUST be cancelled in
    /// `deinit` or `close()` — otherwise the Firestore gRPC channel stays alive
    /// and the test host process won't exit (manifests as 300s xcodebuild hang).
    ///
    /// Attributes explained:
    ///   - `@ObservationIgnored`: this is internal infrastructure, not observable
    ///     state. Without it, the `@Observable` macro wraps the property with
    ///     `@ObservationTracked`, which is incompatible with `nonisolated`.
    ///   - `nonisolated(unsafe)`: allows the nonisolated `deinit` (Swift 6) to
    ///     call `.cancel()`. Sound because `FirestoreListenerHandle.cancel()` is
    ///     idempotent/thread-safe and deinit runs only after all MainActor
    ///     references are released. Plain `nonisolated` is rejected by the
    ///     compiler for mutable stored properties.
    @ObservationIgnored
    nonisolated(unsafe) private var todosListenerHandle: ListenerHandle?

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

    /// Idempotent cleanup — cancels the active Firestore listener so the
    /// underlying gRPC channel can be released. Tests call this explicitly
    /// between suites; `deinit` is the last-line safety net.
    func close() {
        todosListenerHandle?.cancel()
        todosListenerHandle = nil
    }

    deinit {
        // `deinit` is nonisolated; `cancel()` is not MainActor-isolated either,
        // so this is a safe direct call that handles the case where `close()`
        // was never invoked explicitly.
        todosListenerHandle?.cancel()
    }

    // MARK: - Load

    func loadIfNeeded(uid: String) async {
        guard !isLoaded else { return }
        do {
            currentUserId = uid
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

            // Supplement availableGuides with cross-region guides from active family guides.
            // GuideLoader.load(id:) ignores locale filter, loading by bundle filename.
            let loadedIds = Set(availableGuides.map(\.id))
            for record in activeGuides where !loadedIds.contains(record.sourceGuideId) {
                if let guide = GuideLoader.load(id: record.sourceGuideId) {
                    availableGuides.append(guide)
                } else {
                    CrashLogger.debugLog(
                        "[FamilyDataStore] cross-region guide not in bundle: \(record.sourceGuideId)"
                    )
                }
            }
            if availableGuides.count > loadedIds.count {
                availableGuides.sort { $0.id < $1.id }
            }

            isLoaded = true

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
            let actorMemberId = try currentActorMemberId()
            try await todoRepo.updateTaskTypes(
                familyId: familyId,
                updates: updates,
                actorMemberId: actorMemberId
            )
            // Optimistically apply to in-memory todos
            for update in updates {
                if let idx = todos.firstIndex(where: { $0.id == update.todoId }) {
                    todos[idx] = todos[idx].replacingTaskType(update.taskType)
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
        members.filter { $0.isChild && !$0.isArchived && !$0.isDeleted }
    }

    var subjectMembers: [FamilyMemberInfo] {
        members.filter { member in
            member.memberRole != nil && !member.isArchived && !member.isDeleted
        }
    }

    var parentMembers: [FamilyMemberInfo] {
        members.filter { $0.isParent && !$0.isArchived && !$0.isDeleted }
    }

    var completionPercentage: Int {
        guard totalCount > 0 else { return 0 }
        return completedCount * 100 / totalCount
    }

    var completionRatio: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    // MARK: - Period-Filtered Access

    private func filteredTodos(for period: StatusPeriod) -> [Todo] {
        let cal = Calendar.current
        let now = Date()
        switch period {
        case .all:
            return todos
        case .thisYear:
            let prefix = String(format: "%04d", cal.component(.year, from: now))
            return todos.filter { $0.windowStart.hasPrefix(prefix) }
        case .thisMonth:
            let prefix = String(
                format: "%04d-%02d",
                cal.component(.year, from: now),
                cal.component(.month, from: now)
            )
            return todos.filter { $0.windowStart.hasPrefix(prefix) }
        case .thisWeek:
            let today = cal.startOfDay(for: now)
            guard let weekStart = cal.date(byAdding: .day, value: -6, to: today) else { return [] }
            let startStr = Self.isoDateString(from: weekStart)
            let endStr = Self.isoDateString(from: today)
            return todos.filter { $0.windowStart >= startStr && $0.windowStart <= endStr }
        }
    }

    private static func isoDateString(from date: Date) -> String {
        let cal = Calendar.current
        return String(
            format: "%04d-%02d-%02d",
            cal.component(.year, from: date),
            cal.component(.month, from: date),
            cal.component(.day, from: date)
        )
    }

    func completedCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter { $0.status == .done }.count
    }

    func totalCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter { !$0.status.isRemoved }.count
    }

    func deletedCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter(\.status.isRemoved).count
    }

    func completionRatio(for period: StatusPeriod) -> Double {
        let total = totalCount(for: period)
        guard total > 0 else { return 0 }
        return Double(completedCount(for: period)) / Double(total)
    }

    func completionPercentage(for period: StatusPeriod) -> Int {
        let total = totalCount(for: period)
        guard total > 0 else { return 0 }
        return completedCount(for: period) * 100 / total
    }

    func todosFor(_ category: TimeCategory) -> [Todo] {
        applyHomeFilters(to: groupedTodos[category] ?? [])
    }

    var rescheduleItems: [Todo] {
        applyHomeFilters(to: Self.overduePendingTodos(from: todos, today: Date().isoDateString))
    }

    static func overduePendingTodos(from todos: [Todo], today: String) -> [Todo] {
        OverduePendingTodoQuery(today: today).apply(to: todos)
    }

    // MARK: - Activity Feed

    func loadActivityFeed(
        startDate: Date,
        endDate: Date,
        limit: Int = 50
    ) async {
        guard let familyId else { return }
        let requestID = UUID()
        activityFeedRequestID = requestID
        isActivityFeedLoading = true
        defer {
            if activityFeedRequestID == requestID {
                isActivityFeedLoading = false
            }
        }
        do {
            let loaded = try await todoRepo.fetchActivityFeed(
                familyId: familyId,
                startDate: startDate,
                endDate: endDate,
                limit: limit
            )
            guard activityFeedRequestID == requestID else { return }
            activityFeed = loaded
        } catch {
            guard activityFeedRequestID == requestID else { return }
            lastError = error.localizedDescription
            CrashLogger.debugLog("[FamilyDataStore] loadActivityFeed error: \(error)")
        }
    }

    // MARK: - Guide Creation

    func createFromGuide(guide: Guide, memberId: String, anchorDate: Date) async throws {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Family not loaded. Please try again."]
            )
        }
        try TodoCreateMutationValidator.validateGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId
        )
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
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        let currentStatus = todos[index].status
        let previousCompletedAt = todos[index].completedAt
        let previousCompletedBy = todos[index].completedBy
        do {
            try TodoUpdateMutationValidator.validateStatusToggle(
                familyId: familyId,
                todoId: id,
                currentStatus: currentStatus,
                actorMemberId: actorMemberId
            )
        } catch {
            lastError = error.localizedDescription
            return
        }

        let newStatus: TodoStatus = currentStatus == .pending ? .done : .pending
        todos[index].status = newStatus
        if newStatus == .done {
            todos[index].completedAt = Date()
            todos[index].completedBy = actorMemberId
        } else {
            todos[index].completedAt = nil
            todos[index].completedBy = nil
        }

        Task {
            do {
                try await todoRepo.toggleTodoStatus(
                    familyId: familyId,
                    todoId: id,
                    currentStatus: currentStatus,
                    actorMemberId: actorMemberId
                )
            } catch {
                todos[index].status = currentStatus
                todos[index].completedAt = previousCompletedAt
                todos[index].completedBy = previousCompletedBy
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] toggleTodo error: \(error)")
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
            if todo.status.isRemoved {
                deleted += 1
                continue
            }
            total += 1
            if todo.status == .done { completed += 1 }
            guard todo.status == .pending else { continue }
            let category = TimeCategory.from(windowStart: todo.windowStart, windowEnd: todo.windowEnd)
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

// MARK: - Member lookup + Guide browsing (extension to stay under type_body_length)

extension FamilyDataStore {
    /// O(1) lookup by member id. Recomputed whenever `members` changes and
    /// kept inside the @Observable so dependents (HomeView rows, etc.) only
    /// re-read when members actually mutate. Replaces hot-path calls to
    /// `members.first { $0.id == memberId }` which were O(N) per row.
    var membersById: [String: FamilyMemberInfo] {
        Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
    }

    /// Locale-filtered guides for discovery/browsing (ContentsView only).
    /// Cross-region guides already activated by the family are excluded here
    /// to prevent duplicate activation. Use `availableGuides` for lookups.
    var browsableGuides: [Guide] {
        let region = GuideLoader.currentRegion
        return availableGuides.filter { guide in
            guard let prefix = guide.id.split(separator: "_").first.map(String.init) else {
                return true
            }
            return GuideLoader.prefixToRegion[prefix] == region
                || !GuideLoader.prefixToRegion.keys.contains(prefix)
        }
    }

    func memberStats(for period: StatusPeriod) -> [MemberStat] {
        let open = filteredTodos(for: period).filter { !$0.status.isRemoved }
        var statsByMember: [String: (completed: Int, total: Int)] = [:]
        for todo in open {
            let memberName = resolveMemberName(for: todo)
            var stat = statsByMember[memberName] ?? (0, 0)
            stat.total += 1
            if todo.status == .done { stat.completed += 1 }
            statsByMember[memberName] = stat
        }
        return statsByMember
            .map { MemberStat(name: $0.key, completed: $0.value.completed, total: $0.value.total) }
            .sorted { $0.name < $1.name }
    }

    func memberStats() -> [MemberStat] {
        let openTodos = todos.filter { !$0.status.isRemoved }
        var statsByMember: [String: (completed: Int, total: Int)] = [:]
        for todo in openTodos {
            let memberName = resolveMemberName(for: todo)
            var stat = statsByMember[memberName] ?? (0, 0)
            stat.total += 1
            if todo.status == .done { stat.completed += 1 }
            statsByMember[memberName] = stat
        }
        return statsByMember
            .map { MemberStat(name: $0.key, completed: $0.value.completed, total: $0.value.total) }
            .sorted { $0.name < $1.name }
    }

    private func resolveMemberName(for todo: Todo) -> String {
        if let memberId = todo.subjectMemberId,
           let name = members.first(where: { $0.id == memberId })?.name {
            return name
        }
        switch todo.subjectKind {
        case .family:
            return AppStrings.localized("app.subject.family", defaultValue: "Family")
        case .undetermined:
            return AppStrings.localized("app.subject.undetermined", defaultValue: "Undetermined")
        case .member:
            return AppStrings.localized("app.subject.member", defaultValue: "Member")
        }
    }

    func subjectDisplayName(for todo: Todo) -> String? {
        switch todo.subjectKind {
        case .member:
            guard let memberId = todo.subjectMemberId else { return nil }
            return membersById[memberId]?.name
        case .family:
            return AppStrings.localized("app.subject.family", defaultValue: "Family")
        case .undetermined:
            return AppStrings.localized("app.subject.undetermined", defaultValue: "Undetermined")
        }
    }

    func displayTitle(for todo: Todo, locale: Locale = .current) -> String {
        TodoTitleResolver.displayTitle(for: todo, guides: availableGuides, locale: locale)
    }

    var hasHomeFilters: Bool {
        !selectedFilterMemberIds.isEmpty || !selectedFilterGuideIds.isEmpty || includesUnguidedFilter
    }

    func setHomeFilters(memberIds: Set<String>, guideIds: Set<String>, includesUnguided: Bool) {
        selectedFilterMemberIds = memberIds
        selectedFilterGuideIds = guideIds
        includesUnguidedFilter = includesUnguided
    }

    func clearHomeFilters() {
        selectedFilterMemberIds = []
        selectedFilterGuideIds = []
        includesUnguidedFilter = false
    }

    func applyHomeFilters(to source: [Todo]) -> [Todo] {
        guard hasHomeFilters else { return source }
        return source.filter { todo in
            let memberMatch = selectedFilterMemberIds.isEmpty
                || todo.subjectMemberId.map(selectedFilterMemberIds.contains) == true
                || todo.anchorRef.map { selectedFilterMemberIds.contains($0.ownerMemberId) } == true
            let guideMatch = selectedFilterGuideIds.isEmpty
                || todo.guideId.map { selectedFilterGuideIds.contains($0) } == true
                || (includesUnguidedFilter && todo.guideId == nil)
            return memberMatch && guideMatch
        }
    }

    private func detectGuideUpgradeNotice(oldTodos: [Todo], newTodos: [Todo]) {
        guard !oldTodos.isEmpty else { return }
        let oldVersions = Dictionary(uniqueKeysWithValues: oldTodos.map { ($0.id, $0.guideVersion ?? 0) })
        if newTodos.contains(where: { todo in
            guard let oldVersion = oldVersions[todo.id],
                  let newVersion = todo.guideVersion else { return false }
            return newVersion > oldVersion
        }) {
            guideUpgradeNotice = AppStrings.localized("home.alert.guide_update.title", defaultValue: "Guide Update")
        }
    }
}

// MARK: - StatusPeriod

enum StatusPeriod: String, CaseIterable, Identifiable {
    case all = "All Time"
    case thisYear = "This Year"
    case thisMonth = "This Month"
    case thisWeek = "This Week"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: AppStrings.localized("time.category.all_time", defaultValue: rawValue)
        case .thisYear: AppStrings.localized("time.category.this_year", defaultValue: rawValue)
        case .thisMonth: AppStrings.localized("time.category.this_month", defaultValue: rawValue)
        case .thisWeek: AppStrings.localized("time.category.this_week", defaultValue: rawValue)
        }
    }
}
