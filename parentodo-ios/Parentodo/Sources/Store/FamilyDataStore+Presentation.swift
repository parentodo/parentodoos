import Foundation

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
    /// Read-time interval state for a displayed Todo. This is derived from the
    /// current raw Todo collection and is never stored or written.
    func intervalStatus(for todo: Todo) -> IntervalStatus {
        ScheduleIntervalEvaluator.status(for: todo, in: todos)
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

    func detectGuideUpgradeNotice(oldTodos: [Todo], newTodos: [Todo]) {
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
