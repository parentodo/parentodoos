import Foundation

private struct MemberStatAccumulator {
    let name: String
    var completed = 0
    var total = 0
}

/// The Status tab's headline numbers for one period, as its percentage and rows show them.
struct StatusSummary: Equatable {
    let completed: Int
    let total: Int
    /// Archived Todos are outside `total`, so the row shows this count alone, never as a fraction.
    let archived: Int

    var percentage: Int { Self.percent(completed: completed, of: total) }
    var completedValue: String { "\(completed)/\(total)" }
    var archivedValue: String { "\(archived)" }

    /// Nearest whole percent, except that 100 means every Todo is done and 0 means none is.
    static func percent(completed: Int, of total: Int) -> Int {
        guard total > 0, completed > 0 else { return 0 }
        guard completed < total else { return 100 }
        return min(max(Int((Double(completed) * 100 / Double(total)).rounded()), 1), 99)
    }
}

// MARK: - Member lookup + Guide browsing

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

    /// The Guides the family subscribes to, in bundle order: the Status tab's Guide rows.
    /// Unsubscribed Guides drop out, as they do in Settings.
    var statusGuides: [Guide] {
        let subscribed = Set(activeGuides.filter { $0.unsubscribedAt == nil }.map(\.sourceGuideId))
        return availableGuides.filter { subscribed.contains($0.id) }
    }

    func statusSummary(for period: StatusPeriod) -> StatusSummary {
        StatusSummary(
            completed: completedCount(for: period),
            total: totalCount(for: period),
            archived: deletedCount(for: period)
        )
    }

    func memberStats(for period: StatusPeriod) -> [MemberStat] {
        buildMemberStats(from: filteredTodos(for: period))
    }

    func memberStats() -> [MemberStat] {
        buildMemberStats(from: todos)
    }

    /// Completed and total counts per Guide, so the Status rows stop repeating the
    /// family-wide totals. Todos with no Guide are not represented in this table.
    func guideStats(for period: StatusPeriod) -> [String: (completed: Int, total: Int)] {
        var statsByGuide: [String: (completed: Int, total: Int)] = [:]
        for todo in filteredTodos(for: period) where !todo.status.isRemoved {
            guard let guideId = todo.guideId else { continue }
            var stat = statsByGuide[guideId] ?? (0, 0)
            stat.total += 1
            if todo.status == .done { stat.completed += 1 }
            statsByGuide[guideId] = stat
        }
        return statsByGuide
    }

    private func statSubject(for todo: Todo) -> StatSubject {
        if let memberId = todo.subjectMemberId { return .member(MemberID(raw: memberId)) }
        switch todo.subjectKind {
        case .family: return .family
        default: return .undetermined
        }
    }

    private func buildMemberStats(from sourceTodos: [Todo]) -> [MemberStat] {
        var statsBySubject: [StatSubject: MemberStatAccumulator] = [:]
        for todo in sourceTodos where !todo.status.isRemoved {
            let subject = statSubject(for: todo)
            var stat = statsBySubject[subject] ?? MemberStatAccumulator(name: resolveMemberName(for: todo))
            stat.total += 1
            if todo.status == .done { stat.completed += 1 }
            statsBySubject[subject] = stat
        }
        return statsBySubject
            .map { MemberStat(id: $0.key, name: $0.value.name, completed: $0.value.completed, total: $0.value.total) }
            .sorted { $0.name < $1.name }
    }

    private func resolveMemberName(for todo: Todo) -> String {
        if let memberId = todo.subjectMemberId,
           let name = members.first(where: { $0.id == memberId })?.name {
            return name
        }
        switch todo.subjectKind {
        case .family:
            return AppStrings.common("app.subject.family", defaultValue: "Family")
        case .undetermined:
            return AppStrings.common("app.subject.undetermined", defaultValue: "Undetermined")
        case .member:
            return AppStrings.common("app.subject.member", defaultValue: "Member")
        }
    }

    func subjectDisplayName(for todo: Todo) -> String? {
        switch todo.subjectKind {
        case .member:
            guard let memberId = todo.subjectMemberId else { return nil }
            return membersById[memberId]?.name
        case .family:
            return AppStrings.common("app.subject.family", defaultValue: "Family")
        case .undetermined:
            return AppStrings.common("app.subject.undetermined", defaultValue: "Undetermined")
        }
    }

    func displayTitle(for todo: Todo, locale: Locale = .current) -> String {
        TodoTitleResolver.displayTitle(for: todo, guides: availableGuides, locale: locale)
    }
    /// Read-time interval state for a displayed Todo. This is derived from the
    /// current raw Todo collection and is never stored or written.
    func intervalStatus(for todo: Todo) -> IntervalStatus {
        ScheduleIntervalEvaluator.status(for: todo, in: todos)
    }
    /// SR-097 (Q-12): the interval a done Todo would break after a done → pending revert, or
    /// nil when the revert keeps it. Home asks for confirmation before such a revert.
    func intervalViolationAfterRevert(of todo: Todo) -> IntervalViolation? {
        var reverted = todo
        reverted.status = .pending
        reverted.occurredOn = nil
        return ScheduleIntervalEvaluator.violation(for: reverted, in: todos)
    }

    /// SR-097: the copy for that confirmation, naming both Todos and the interval.
    func revertIntervalPrompt(for todo: Todo) -> RevertIntervalPrompt? {
        guard let violation = intervalViolationAfterRevert(of: todo) else { return nil }
        return RevertIntervalPrompt(
            todoId: todo.id,
            todoTitle: displayTitle(for: todo),
            previousTitle: displayTitle(for: violation.previous),
            interval: MinimumIntervalText.format(violation.minimumInterval, calendar: calendar())
        )
    }
    /// Read-time window projection. Callers provide the current anchor because
    /// cached Todo windows remain the safe presentation fallback when it is absent.
    func windowResolution(for todo: Todo, anchor: Date?) -> WindowResolution {
        ScheduleResolver.resolveWindow(todo: todo, anchor: anchor)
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

    /// The todos a notification names, with Guide titles resolved by the Store, never by the App (U28).
    func notificationTitledTodos() -> [Todo] {
        TodoTitleResolver.displayTitled(todos, guides: availableGuides)
    }

    /// What a notification title depends on: the Guide ids (U28).
    func notificationGuideIDs() -> [String] {
        availableGuides.map(\.id)
    }

    func detectGuideUpgradeNotice(oldTodos: [Todo], newTodos: [Todo]) {
        guard !oldTodos.isEmpty else { return }
        let oldVersions = Dictionary(uniqueKeysWithValues: oldTodos.map { ($0.id, $0.guideVersion ?? 0) })
        if newTodos.contains(where: { todo in
            guard let oldVersion = oldVersions[todo.id],
                  let newVersion = todo.guideVersion else { return false }
            return newVersion > oldVersion
        }) {
            guideUpgradeNotice = AppStrings.home("home.alert.guide_update.title", defaultValue: "Guide Update")
        }
    }
}
