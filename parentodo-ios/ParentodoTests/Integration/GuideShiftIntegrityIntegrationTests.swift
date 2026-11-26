import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

/// Target set is the pending suffix of one subscription ordered by
/// (window_start, sort_order, id), matching `ScheduleShiftService.shiftWithChain`
/// and the lifecycle callable. Fixtures seed only the pre-shift family; post-shift
/// assertions read the Store listener's authoritative snapshot.
@Suite("Guide Shift Integrity", .serialized, .tags(.integration), .todoCreatorScan)
struct GuideShiftIntegrityIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw ShiftFixtureError.emulatorUnavailable
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("solo relative shift moves only the target and accumulates the stored offset both ways")
    @MainActor
    func soloRelativeForwardThenBackward() async throws {
        let family = try await makeShiftFamily(prefix: "shift-solo-relative")
        defer { family.store.resetSession(); family.auth.signOut() }
        let before = family.authoritativeSnapshot()

        try await family.shiftSolo(offset: 7, intent: .relative)
        try await family.waitForTarget(start: "2099-03-17", end: "2099-03-19")

        var target = try family.authoritativeTodo(family.targetId)
        #expect(target.windowStart == "2099-03-17")
        #expect(target.windowEnd == "2099-03-19")
        #expect(target.precision == .day)
        try expectRelativeIntent(target.shiftIntent, day: 7)
        try family.expectUnchanged(before, excluding: [family.targetId])

        try await family.shiftSolo(offset: -7, intent: .relative)
        try await family.waitForTarget(start: "2099-03-10", end: "2099-03-12")

        target = try family.authoritativeTodo(family.targetId)
        #expect(target.windowStart == "2099-03-10")
        #expect(target.windowEnd == "2099-03-12")
        try expectRelativeIntent(target.shiftIntent, day: 0)
        try family.expectUnchanged(before, excluding: [family.targetId])
    }

    @Test("solo pinned shift pins the moved window and keeps it after the reverse shift")
    @MainActor
    func soloPinnedForwardThenBackward() async throws {
        let family = try await makeShiftFamily(prefix: "shift-solo-pinned")
        defer { family.store.resetSession(); family.auth.signOut() }
        let before = family.authoritativeSnapshot()

        try await family.shiftSolo(offset: 7, intent: .pinned)
        try await family.waitForTarget(start: "2099-03-17", end: "2099-03-19")

        var target = try family.authoritativeTodo(family.targetId)
        #expect(target.windowStart == "2099-03-17")
        #expect(target.windowEnd == "2099-03-19")
        try expectPinnedIntent(target.shiftIntent, start: "2099-03-17", end: "2099-03-19")
        try family.expectUnchanged(before, excluding: [family.targetId])

        try await family.shiftSolo(offset: -7, intent: .pinned)
        try await family.waitForTarget(start: "2099-03-10", end: "2099-03-12")

        target = try family.authoritativeTodo(family.targetId)
        #expect(target.windowStart == "2099-03-10")
        #expect(target.windowEnd == "2099-03-12")
        try expectPinnedIntent(target.shiftIntent, start: "2099-03-10", end: "2099-03-12")
        try family.expectUnchanged(before, excluding: [family.targetId])
    }

    @Test("chain shift moves the pending suffix, keeps pinned intent and leaves every other row intact")
    @MainActor
    func chainForwardThenBackward() async throws {
        let family = try await makeShiftFamily(prefix: "shift-chain")
        defer { family.store.resetSession(); family.auth.signOut() }
        let before = family.authoritativeSnapshot()
        let revisionBefore = family.store.todosRevision

        try await family.shiftChain(offset: 7)
        try await family.waitForChain(target: "2099-03-17", successor: "2099-03-27", pinned: "2099-04-08")

        let target = try family.authoritativeTodo(family.targetId)
        #expect(target.windowStart == "2099-03-17")
        #expect(target.windowEnd == "2099-03-19")
        try expectRelativeIntent(target.shiftIntent, day: 7)

        let successor = try family.authoritativeTodo(family.successorId)
        #expect(successor.windowStart == "2099-03-27")
        #expect(successor.windowEnd == "2099-04-01")
        try expectRelativeIntent(successor.shiftIntent, day: 7)

        let pinned = try family.authoritativeTodo(family.pinnedId)
        #expect(pinned.windowStart == "2099-04-08")
        #expect(pinned.windowEnd == "2099-04-12")
        try expectPinnedIntent(pinned.shiftIntent, start: "2099-04-08", end: "2099-04-12")

        try family.expectUnchanged(
            before,
            excluding: [family.targetId, family.successorId, family.pinnedId]
        )
        #expect(family.store.todosRevision > revisionBefore)

        try await family.shiftChain(offset: -7)
        try await family.waitForChain(target: "2099-03-10", successor: "2099-03-20", pinned: "2099-04-01")

        let revertedTarget = try family.authoritativeTodo(family.targetId)
        #expect(revertedTarget.windowStart == "2099-03-10")
        #expect(revertedTarget.windowEnd == "2099-03-12")
        try expectRelativeIntent(revertedTarget.shiftIntent, day: 0)

        let revertedSuccessor = try family.authoritativeTodo(family.successorId)
        #expect(revertedSuccessor.windowStart == "2099-03-20")
        #expect(revertedSuccessor.windowEnd == "2099-03-25")
        try expectRelativeIntent(revertedSuccessor.shiftIntent, day: 0)

        let revertedPinned = try family.authoritativeTodo(family.pinnedId)
        #expect(revertedPinned.windowStart == "2099-04-01")
        #expect(revertedPinned.windowEnd == "2099-04-05")
        try expectPinnedIntent(revertedPinned.shiftIntent, start: "2099-04-01", end: "2099-04-05")

        try family.expectUnchanged(
            before,
            excluding: [family.targetId, family.successorId, family.pinnedId]
        )
    }
}

@MainActor
private struct ShiftFamilyFixture {
    let auth: AuthenticatedFamilyFixture
    let store: FamilyDataStore
    let targetId = "shift-target"
    let successorId = "shift-successor"
    let predecessorId = "shift-predecessor"
    let otherMemberId = "shift-other-member"
    let otherGuideId = "shift-other-guide"
    let pinnedId = "shift-pinned"
    let doneId = "shift-done"

    var allIds: [String] {
        [targetId, successorId, predecessorId, otherMemberId, otherGuideId, pinnedId, doneId]
    }

    func authoritativeTodo(_ id: String) throws -> Todo {
        try #require(store.authoritativeTodos.first { $0.id == id })
    }

    func authoritativeSnapshot() -> [String: Todo] {
        Dictionary(uniqueKeysWithValues: store.authoritativeTodos.map { ($0.id, $0) })
    }

    func expectUnchanged(
        _ snapshot: [String: Todo],
        excluding excluded: Set<String>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        for id in allIds where !excluded.contains(id) {
            let expected = try #require(snapshot[id], sourceLocation: sourceLocation)
            let actual = try authoritativeTodo(id)
            #expect(actual == expected, "\(id) changed beyond the shift scope", sourceLocation: sourceLocation)
        }
    }

    func shiftSolo(offset: Int, intent: ScheduleShiftService.SoloIntent) async throws {
        await store.applyShiftSolo(todoId: targetId, offset: DateComponents(day: offset), intent: intent)
        #expect(store.lastError == nil, "lastError: \(store.lastError ?? "nil")")
    }

    func shiftChain(offset: Int) async throws {
        await store.applyShiftWithChain(todoId: targetId, offset: DateComponents(day: offset))
        #expect(store.lastError == nil, "lastError: \(store.lastError ?? "nil")")
    }

    func waitForTarget(start: String, end: String) async throws {
        try await waitForAuthoritativeState("target \(start)..\(end)") {
            let target = store.authoritativeTodos.first { $0.id == targetId }
            return target?.windowStart == start && target?.windowEnd == end
        }
    }

    func waitForChain(
        target: String,
        successor: String,
        pinned: String
    ) async throws {
        try await waitForAuthoritativeState("chain \(target) / \(successor) / \(pinned)") {
            let byId = Dictionary(
                uniqueKeysWithValues: store.authoritativeTodos.map { ($0.id, $0.windowStart) }
            )
            return byId[self.targetId] == target
                && byId[self.successorId] == successor
                && byId[self.pinnedId] == pinned
        }
    }

    /// The listener has no exposed completion callback, so the test waits on the
    /// authoritative snapshot with a deadline instead of trusting the optimistic write.
    private func waitForAuthoritativeState(
        _ description: String,
        timeout: Duration = .seconds(100),
        matches: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !matches() {
            guard ContinuousClock.now < deadline else {
                Issue.record("timed out waiting for \(description)")
                throw ShiftFixtureError.timeout
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

@MainActor
private func makeShiftFamily(prefix: String) async throws -> ShiftFamilyFixture {
    let auth = try await AuthenticatedFamilyFixture.make(prefix: prefix, includeChild: true)
    let childId = try #require(auth.childMemberIds.first)
    let support = try ProjectionFixtureSupport(familyId: auth.familyId)
    let stamp = Timestamp(date: Date(timeIntervalSince1970: 1_800_000_000))
    let guideA = "guide-a"
    let guideB = "guide-b"
    let parentSubscription = "\(guideA)__\(auth.parentMemberId)"
    let childSubscription = "\(guideA)__\(childId)"

    try await support.patch("todos", "shift-target", todoFields(
        title: "Target", memberId: auth.parentMemberId, guideId: guideA,
        subscriptionId: parentSubscription, itemId: "item-target", sortOrder: 10,
        windowStart: "2099-03-10", windowEnd: "2099-03-12", stamp: stamp,
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-successor", todoFields(
        title: "Successor", memberId: auth.parentMemberId, guideId: guideA,
        subscriptionId: parentSubscription, itemId: "item-successor", sortOrder: 20,
        windowStart: "2099-03-20", windowEnd: "2099-03-25", stamp: stamp,
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-predecessor", todoFields(
        title: "Predecessor", memberId: auth.parentMemberId, guideId: guideA,
        subscriptionId: parentSubscription, itemId: "item-predecessor", sortOrder: 5,
        windowStart: "2099-03-01", windowEnd: "2099-03-02", stamp: stamp,
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-other-member", todoFields(
        title: "Sibling member", memberId: childId, guideId: guideA,
        subscriptionId: childSubscription, itemId: "item-other-member", sortOrder: 15,
        windowStart: "2099-03-15", windowEnd: "2099-03-16", stamp: stamp,
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-other-guide", todoFields(
        title: "Other guide", memberId: auth.parentMemberId, guideId: guideB,
        subscriptionId: "\(guideB)__\(auth.parentMemberId)", itemId: "item-other-guide",
        sortOrder: 10, windowStart: "2099-03-18", windowEnd: "2099-03-19", stamp: stamp,
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-pinned", todoFields(
        title: "Pinned", memberId: auth.parentMemberId, guideId: guideA,
        subscriptionId: parentSubscription, itemId: "item-pinned", sortOrder: 30,
        windowStart: "2099-04-01", windowEnd: "2099-04-05", stamp: stamp,
        intent: ["kind": "pinned", "start": "2099-04-01", "end": "2099-04-05", "precision": Precision.day.rawValue],
        actorMemberId: auth.parentMemberId
    ))
    try await support.patch("todos", "shift-done", todoFields(
        title: "Done", memberId: auth.parentMemberId, guideId: guideA,
        subscriptionId: parentSubscription, itemId: "item-done", sortOrder: 40,
        windowStart: "2099-04-10", windowEnd: "2099-04-12", stamp: stamp,
        status: .done, completedAt: stamp, actorMemberId: auth.parentMemberId
    ))

    let api = TodoLifecycleAPIClientRepository(clock: .device)
    let repo = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
    let store = FamilyDataStore(
        todoRepo: repo,
        familyRepo: FamilyRepository(),
        userRepo: UserRepository()
    )
    await store.loadIfNeeded(uid: auth.uid)
    #expect(store.familyId == auth.familyId, "store must load the fixture family")
    let deadline = ContinuousClock.now.advanced(by: .seconds(100))
    while store.authoritativeTodos.count < 7 {
        guard ContinuousClock.now < deadline else {
            Issue.record("timed out waiting for the initial authoritative snapshot")
            throw ShiftFixtureError.timeout
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    return ShiftFamilyFixture(auth: auth, store: store)
}

private func todoFields(
    title: String,
    memberId: String,
    guideId: String,
    subscriptionId: String,
    itemId: String,
    sortOrder: Int,
    windowStart: String,
    windowEnd: String,
    stamp: Timestamp,
    status: TodoStatus = .pending,
    intent: [String: Any] = ["kind": "none"],
    completedAt: Timestamp? = nil,
    actorMemberId: String
) -> [String: Any] {
    var fields: [String: Any] = [
        "title": title,
        "subject_kind": SubjectKind.member.rawValue,
        "subject_member_id": memberId,
        "guide_id": guideId,
        "source_guide_id": guideId,
        "source_guide_item_id": "\(guideId)-\(itemId)",
        "subscription_id": subscriptionId,
        "guide_version": 1,
        "anchor_ref": ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": memberId],
        "anchor_offset": NSNull(),
        "schedule_rule": NSNull(),
        "shift_intent": intent,
        "sort_order": sortOrder,
        "window_start": windowStart,
        "window_end": windowEnd,
        "precision": Precision.day.rawValue,
        "status": status.rawValue,
        "memo": NSNull(),
        "completed_at": NSNull(),
        "completed_by": NSNull(),
        "archived_at": NSNull(),
        "archived_by": NSNull(),
        "deleted_at": NSNull(),
        "pending_purge_at": NSNull(),
        "previous_status": NSNull(),
        "task_type": TaskType.annualCalendarEvent.rawValue,
        "created_at": stamp,
        "updated_at": stamp,
        "updated_by": actorMemberId,
    ]
    if let completedAt {
        fields["completed_at"] = completedAt
        fields["completed_by"] = actorMemberId
        fields["previous_status"] = TodoStatus.pending.rawValue
    }
    return fields
}

private func expectRelativeIntent(
    _ intent: ShiftIntent?,
    day: Int,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    guard case .relativeOffset(let offset)? = intent else {
        Issue.record("expected a relative offset intent, got \(String(describing: intent))", sourceLocation: sourceLocation)
        return
    }
    #expect(offset.day == day, "relative day \(String(describing: offset.day)) != \(day)", sourceLocation: sourceLocation)
    #expect((offset.year ?? 0) == 0, sourceLocation: sourceLocation)
    #expect((offset.month ?? 0) == 0, sourceLocation: sourceLocation)
    #expect((offset.weekOfYear ?? 0) == 0, sourceLocation: sourceLocation)
}

private func expectPinnedIntent(
    _ intent: ShiftIntent?,
    start: String,
    end: String,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    guard case .pinned(let actualStart, let actualEnd, let precision)? = intent else {
        Issue.record("expected a pinned intent, got \(String(describing: intent))", sourceLocation: sourceLocation)
        return
    }
    #expect(actualStart == start, sourceLocation: sourceLocation)
    #expect(actualEnd == end, sourceLocation: sourceLocation)
    #expect(precision == .day, sourceLocation: sourceLocation)
}

private enum ShiftFixtureError: Error, CustomStringConvertible {
    case emulatorUnavailable
    case timeout

    var description: String {
        switch self {
        case .emulatorUnavailable:
            return "Firebase emulator not reachable"
        case .timeout:
            return "Timed out waiting for the Firestore listener snapshot"
        }
    }
}
