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
    let birthCivilDate: String?
    let anchors: [MemberAnchor]
    let archivedAt: Date?
    let archivedBy: String?
    let deletedAt: Date?
    let scheduledHardDeleteAt: Date?
    let userId: String?
    let revision: Int

    init(
        id: String,
        name: String,
        role: String,
        gender: String,
        isBorn: Bool,
        birthDate: Date?,
        birthCivilDate: String? = nil,
        anchors: [MemberAnchor] = [],
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        scheduledHardDeleteAt: Date? = nil,
        userId: String? = nil,
        revision: Int = 0
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.gender = gender
        self.isBorn = isBorn
        self.birthDate = birthDate
        self.birthCivilDate = birthCivilDate
        self.anchors = anchors
        self.archivedAt = archivedAt
        self.archivedBy = archivedBy
        self.deletedAt = deletedAt
        self.scheduledHardDeleteAt = scheduledHardDeleteAt
        self.userId = userId
        self.revision = revision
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
    let userRepo: UserRepositoryProtocol

    /// Device clock, injected so a test can advance the day deterministically.
    @ObservationIgnored var clock: () -> Date
    /// Device calendar with its time zone, injected so a test can simulate a flight.
    @ObservationIgnored var calendar: () -> Calendar
    /// The signed-in uid for a Siri capture that arrives before the store has loaded. Injected from Session
    /// so the Store never imports Firebase.
    let authUid: @MainActor () -> String?
    /// The one Guide switch. Read only by the `guides` getter; the engine never reads it.
    let guideAvailability: GuideAvailability

    // Raw data
    var authoritativeTodos: [Todo] = []
    var mutationOperations: [TodoMutationOperation] = []
    var reportedTerminalOperationIDs: Set<String> = []
    @ObservationIgnored
    var todoMutationOwners: [String: [TodoMutationStep]] = [:]
    @ObservationIgnored
    var todoMutationResultOwners: [String: UUID] = [:]
    @ObservationIgnored
    var permanentDeleteOwners: [String: UUID] = [:]
    var todos: [Todo] = [] {
        didSet {
            invalidateTodoMutationOwners(previous: oldValue, current: todos)
            detectGuideUpgradeNotice(oldTodos: oldValue, newTodos: todos)
            recompute()
            todosRevision += 1
        }
    }

    /// Increments on every todos change — used by SwiftUI .onChange to detect any mutation.
    private(set) var todosRevision: Int = 0

    // Callbacks removed — ParentodoApp uses .onChange(of: todosRevision) instead
    var members: [FamilyMemberInfo] = []
    /// Members whose re-read after an archive or restore failed, so their revision may be stale.
    @ObservationIgnored
    var membersWithUnreadRevision: Set<String> = []
    var activeGuides: [GuideRecord] = []
    var availableGuides: [Guide] = []
    var selectedFilterMemberIds: Set<String> = []
    var selectedFilterGuideIds: Set<String> = []
    var includesUnguidedFilter = false
    var guideUpgradeNotice: String?
    /// S-6: where Guide adds that created nothing are kept until Home shows them.
    @ObservationIgnored
    var guideEndedNotices = GuideEndedNoticeLog.shared
    var locallyEndedOperations = LocallyEndedOperationLog.shared

    // Computed stats
    private(set) var groupedTodos: [TimeCategory: [Todo]] = [:]
    private(set) var completedCount: Int = 0
    private(set) var totalCount: Int = 0
    private(set) var deletedCount: Int = 0

    var lastError: String?
    /// Set only when a write fails after its optimistic update was applied, so the
    /// Home screen can tell the user instead of silently reverting the row.
    var mutationError: String?
    var isLoaded = false
    var hiddenHomeCategories: Set<TimeCategory> = [] {
        didSet {
            PreferenceStore.saveHiddenHomeCategories(hiddenHomeCategories.map(\.rawValue))
        }
    }
    var todosListenerFailed = false
    var subscriptionsListenerFailed = false
    var familyId: String?
    var currentUserId: String?
    @ObservationIgnored
    var familyContextGeneration = 0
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
    nonisolated(unsafe) var todosListenerHandle: ListenerHandle?
    @ObservationIgnored
    nonisolated(unsafe) var mutationOperationsListenerHandle: ListenerHandle?
    @ObservationIgnored
    nonisolated(unsafe) private var timeEnvironmentObservers: [NSObjectProtocol] = []

    init(
        todoRepo: TodoRepositoryProtocol? = nil,
        familyRepo: FamilyRepositoryProtocol? = nil,
        userRepo: UserRepositoryProtocol? = nil,
        clock: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        authUid: @escaping @MainActor () -> String? = { nil },
        guideAvailability: GuideAvailability = .offered
    ) {
        self.todoRepo = todoRepo ?? TodoRepository()
        self.familyRepo = familyRepo ?? FamilyRepository()
        self.userRepo = userRepo ?? UserRepository()
        self.clock = clock
        self.calendar = calendar
        self.authUid = authUid
        self.guideAvailability = guideAvailability
        self.availableGuides = GuideLoader.loadAll()
        self.hiddenHomeCategories = Self.loadHiddenHomeCategories()
        observeTimeEnvironmentChanges()
    }

    deinit {
        // `deinit` is nonisolated; `cancel()` is not MainActor-isolated either,
        // so this is a safe direct call that handles the case where `close()`
        // was never invoked explicitly.
        todosListenerHandle?.cancel()
        mutationOperationsListenerHandle?.cancel()
        for observer in timeEnvironmentObservers {
            NotificationCenter.default.removeObserver(observer)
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
        StatusSummary.percent(completed: completedCount, of: totalCount)
    }

    var completionRatio: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    /// Posted when the device's civil day can move: midnight, a clock set, or a time zone change.
    static let timeEnvironmentChanges: [Notification.Name] = [
        .NSSystemTimeZoneDidChange, .NSCalendarDayChanged, .NSSystemClockDidChange
    ]

    // MARK: - Private

    /// Grouped sections are cached, so cached buckets must be dropped when the
    /// device day or time zone moves under the store.
    private func observeTimeEnvironmentChanges() {
        let center = NotificationCenter.default
        timeEnvironmentObservers = Self.timeEnvironmentChanges.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.recompute() }
                } else {
                    Task { @MainActor in self?.recompute() }
                }
            }
        }
    }

    private func recompute() {
        let now = clock()
        let cal = calendar()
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
            let category = TimeCategory.from(
                windowStart: todo.windowStart,
                windowEnd: todo.windowEnd,
                today: now,
                calendar: cal
            )
            grouped[category, default: []].append(todo)
        }

        groupedTodos = grouped
        completedCount = completed
        totalCount = total
        deletedCount = deleted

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
        case .all: AppStrings.home("time.category.all_time", defaultValue: rawValue)
        case .thisYear: AppStrings.home("time.category.this_year", defaultValue: rawValue)
        case .thisMonth: AppStrings.home("time.category.this_month", defaultValue: rawValue)
        case .thisWeek: AppStrings.home("time.category.this_week", defaultValue: rawValue)
        }
    }
}

extension FamilyDataStore {
    /// Home's alerts dismiss through these, so a View never writes store state.
    func dismissMutationError() {
        mutationError = nil
    }

    func dismissGuideUpgradeNotice() {
        guideUpgradeNotice = nil
    }

    /// The Setting screen's switch for one Home time category calls this.
    func setHomeCategory(_ category: TimeCategory, visible: Bool) {
        if visible {
            hiddenHomeCategories.remove(category)
        } else {
            hiddenHomeCategories.insert(category)
        }
    }
}
