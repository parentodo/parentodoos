> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Step 6: Integration Test Scenarios — Gherkin Format for QA

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Provide concrete, implementable integration test cases (gherkin format) covering 6 CRITICAL+HIGH scenarios + 3 cascade overlaps. Each test is directly executable by QA team.

**Format**: BDD (Behavior-Driven Development) using Gherkin syntax.

---

## Test Environment Setup

**Preconditions** (same for all tests):
- Firebase emulator running (auth + firestore)
- 2 test devices (iPhone sim + iPad sim, both logged in as same user)
- Network conditions controllable (throttle, offline, latency injection)
- Activity Log queries available for post-test audit

**Fixtures**:
- Guide "Vaccine Schedule" (v1.0, medical category)
- Family "TestFamily" with Member "Parent1" + "Child1"
- Custom test utilities:
  - `force_offline()` / `go_online()` (network control)
  - `query_activity_log(subscription_id)` (audit trail)
  - `assert_todo_status(todo_id, status)` (state verification)

---

## TEST E7-001: 2-Device Concurrent Edits (LWW + Revert Notification)

**Scenario**: User marks todo done on iPhone, reschedules on iPad simultaneously. Sync resolves via LWW. iPhone user receives notification of state revert.

```gherkin
Feature: E7 - 2-Device Conflict Resolution (LWW + UX Notification)
  Scenario: iPhone marks done, iPad reschedules, LWW winner notifies loser device
    Given User "Parent1" is logged in on both iPhone and iPad
    And both devices are online with stable network
    And todo "VitaminD" is visible on both devices with status=pending
    And sync interval is set to 5 seconds

    When iPhone user taps "Mark Complete" button
    And iPad user simultaneously (within 100ms) opens reschedule dialog
    And iPad user selects "Tomorrow" and confirms

    Then iPhone shows optimistic update: "VitaminD" status=done (removed from today panel)
    And iPad shows optimistic update: "VitaminD" status=pending, baseline=tomorrow
    And after 5 seconds (sync fires):
      | Device | Final Status | LWW Timestamp Comparison |
      | iPhone | done OR pending | First-write loses race to second-write's timestamp |
      | iPad   | done OR pending | Second-write wins (higher ServerTimestamp) |
    And Activity Log contains both writes with timestamps
    And the losing-device user receives push notification:
      "Edit from another device took priority. Final status: [status]. Undo available?"

    And if user taps "Undo" within 10s:
      Then state reverts to immediate-pre-LWW state (previous_status from Activity Log)
      And notification dismissed

    And if user ignores notification (>10s or taps close):
      Then LWW state persists
      And Activity Log records "undo_window_expired"
```

**Assertions** (Automated):
```
✅ assert_activity_log_count(query: {todo_id="VitaminD"}) == 2  // Both writes captured
✅ assert_lww_winner(device_id_1="iPhone", device_id_2="iPad") in ["iPhone", "iPad"]  // One wins
✅ assert_notification_received(device_id="loser_device", text_contains="priority")
✅ assert_todo_status("VitaminD") == LWW_winner_status  // UI reflects winner
```

**Expected Duration**: ~2 minutes (setup + network delay)

---

## TEST E8-001: Network Cascade Failure (Partial Soft-Delete + Resume)

**Scenario**: Member soft-delete cascades to archive 20 todos. After 10 synced, network fails. On recovery, cascade resumes and completes.

```gherkin
Feature: E8 - Network Cascade Failure + Resume
  Scenario: Member soft-delete with 20 todos, network breaks mid-cascade, resumes on recovery
    Given Member "Child1" has 20 pending todos across 3 guides
    And all todos are unarchived (status=pending)
    And device is online with stable network

    When User clicks "Archive Member" → "Archive all todos?"
    And Archive Member dialog confirms (Path B cascade)
    And Member soft-delete cascade (C1) starts:
      Archiving todos 1-20 (batches of 10)
      Wait 3 seconds after batch 1 (10 archived, synced)
      Then force_offline()

    Then Locally: todos 1-10 show status=archived, pending_purge_at=nil
    And todos 11-20 still show status=pending
    And sync queue has: [archive_todo_11, archive_todo_12, ..., archive_todo_20]

    When Device goes online again (after 30 seconds offline)
    And sync fires:
      Cascade resumes: todos 11-20 synced with status=archived
      Sync completes

    Then Activity Log shows:
      [
        {action: "member_archived", member_id="Child1", timestamp=t0},
        {action: "todo_archived", todo_id="1", cascade_id="C1", timestamp=t0},
        ...
        {action: "todo_archived", todo_id="10", cascade_id="C1", timestamp=t0, sync_status="synced"},
        {action: "network_interrupted", timestamp=t3},
        {action: "todo_archived", todo_id="11", cascade_id="C1", timestamp=t3, sync_status="pending"},
        ...
        {action: "todo_archived", todo_id="20", cascade_id="C1", timestamp=t3, sync_status="synced"},
        {action: "cascade_completed", cascade_id="C1", status="complete"}
      ]

    And no orphan todos remain: All 20 todos have status=archived
    And Member soft-delete is marked as "cascade_complete"
```

**Assertions** (Automated):
```
✅ assert_todo_count(filter: {member_id="Child1", status="archived"}) == 20
✅ assert_activity_log_contains(filter: {cascade_id="C1"}) == 20  // All captures
✅ assert_no_orphan_todos(member_id="Child1")
✅ assert_sync_queue_empty()  // Cascade complete
```

**Expected Duration**: ~3 minutes (including offline window)

---

## TEST E9-001: Archive Expiry Race (30-Day Auto-Purge + Restore)

**Scenario**: Todo archived 29 days ago. Cloud function schedules hard-delete. User comes online and tries to restore. Race condition handled gracefully.

```gherkin
Feature: E9 - Archive Expiry Race (30-Day Auto-Purge + User Restore)
  Scenario: Todo approaching 30-day expiry, user attempts restore before hard-delete
    Given todo "OldVaccine" archived 29 days ago
    And archived_at = now - 29 days
    And pending_purge_at = nil (safe from 10s undo)
    And Cloud Function scheduled to check expiry at: now + 15 minutes

    When Device has been offline for 45 minutes
    And now User comes online (15 minutes before Cloud Function runs)
    And User navigates to Archive section and taps "Restore" on "OldVaccine"

    Then Restore request sent to server with:
      {action: "restore_todo", todo_id="OldVaccine", previous_status=["pending"|"done"|"skipped"]}

    And at same moment (t + 100ms), Cloud Function checks expiry:
      IF archived_at + 30 days < now THEN hard_delete(todo_id)

    Then Firestore transaction resolves race:
      IF restore committed first:
        → Todo status restored to previous_status
        → Hard-delete operation skipped (todo no longer archived)
        → User sees "Restore successful"
      IF hard_delete committed first:
        → Restore operation fails with "document not found"
        → User sees error: "This todo was already deleted. Restore from Activity Log?"
        → Activity Log snapshot is still queryable (Phase 1 no TTL)

    And Activity Log contains both attempts:
      {action: "restore_attempted", todo_id="OldVaccine", timestamp=t, result="success"|"not_found"}
      {action: "hard_delete_auto", todo_id="OldVaccine", timestamp=t+0.1s, reason="30_day_expiry"}

    And User can recover from Activity Log if needed:
      Manual step: Query Activity Log snapshot, extract pre-delete state, create new todo
```

**Variant A: Restore Wins**
```
✅ assert_todo_status("OldVaccine") in ["pending", "done", "skipped"]  // Restored
✅ assert_todo_not_exists_with_status("archived")
```

**Variant B: Hard-Delete Wins**
```
✅ assert_todo_not_found("OldVaccine")
✅ assert_error_message_contains("deleted")
✅ assert_activity_log_snapshot_exists("OldVaccine")  // Recoverable
```

**Expected Duration**: ~2 minutes (setup + user action + Cloud Function delay)

---

## TEST E5-001: Account Deletion Cascade (Complete Member Hard-Delete)

**Scenario**: User deletes Firebase Auth account. Backend Cloud Function initiates C2 (Member hard-delete) for all members. Cascade must complete without orphans.

```gherkin
Feature: E5 - Account Deletion Cascade (Complete Member Hard-Delete)
  Scenario: Auth account deletion triggers complete member hard-delete cascade
    Given User "Parent1" with:
      - 2 Members: "Child1" (50 todos), "Child2" (30 todos)
      - 5 active guide subscriptions
      - Status: active (no prior soft-delete)

    When User navigates to Settings → "Delete Account"
    And User confirms: "This action cannot be undone. All data will be deleted."
    And Firebase Auth account is deleted

    Then Cloud Function triggers:
      OnDelete event: auth_user(uid="Parent1") → initiate_member_cascade()

    And C2 (Member Hard-Delete) executes for each member:
      1. Member "Child1" hard-delete:
         - subscription_id_1, subscription_id_2 → mark unsubscribed_at := now
         - All archived todos → hard-delete
         - Member document → hard-delete
         - Activity Log snapshots → preserved (Phase 1 no TTL)
      2. Member "Child2" hard-delete:
         - subscription_id_3, subscription_id_4, subscription_id_5 → mark unsubscribed_at := now
         - All archived todos → hard-delete
         - Member document → hard-delete
         - Activity Log snapshots → preserved

    And Cascade Completion Verification:
      Query all subscriptions: SELECT * FROM subscriptions WHERE member_id IN ("Child1", "Child2")
      → Result: Empty (or all marked unsubscribed_at ≠ nil)
      Query all todos: SELECT * FROM todos WHERE member_id IN ("Child1", "Child2")
      → Result: Empty (or all deleted)
      Query all members: SELECT * FROM members WHERE family_id="TestFamily"
      → Result: Empty (both members deleted)

    And Activity Log maintains auditability:
      Query Activity Log: SELECT * WHERE member_id IN ("Child1", "Child2")
      → Snapshots captured before deletion (recoverable for compliance audit)
      Activity Log contains: {action: "member_hard_deleted", member_id="Child1", deletion_reason="accountDeleted"}

    And Compliance Verification (GDPR):
      ✅ No direct member references remain
      ✅ No orphan subscriptions
      ✅ No orphan todos (archived or pending)
      ✅ Activity Log is audit trail (operator can manually verify deletion)
```

**Assertions** (Automated):
```
✅ assert_member_count(filter: {family_id="TestFamily"}) == 0
✅ assert_subscription_count(filter: {member_id IN ("Child1", "Child2")}) == 0
✅ assert_todo_count(filter: {member_id IN ("Child1", "Child2")}) == 0
✅ assert_activity_log_contains(filter: {deletion_reason="accountDeleted"}, count: 2)  // 2 members
✅ query_activity_log_snapshots("Child1") → returns snapshots (recoverability proof)
```

**Expected Duration**: ~1 minute (cascade execution is synchronous in emulator)

---

## TEST D4-001: Offline Undo Atomicity (Operation Order in Sync Queue)

**Scenario**: User marks todo done offline. Within 15s, undoes. Both writes race on sync. Undo must win (operation order preserved).

```gherkin
Feature: D4 - Offline Undo Atomicity (FIFO Sync Queue)
  Scenario: Mark done offline, undo within 15s, sync preserves operation order
    Given todo "Bedtime" is pending
    And device is offline (no network)
    And sync interval is 30 seconds (deferred)

    When User marks "Bedtime" done
    Then Optimistic update applied immediately: UI shows status=done
    And write added to sync queue: [{action: "mark_done", todo_id: "Bedtime", local_seq_num: 1}]

    When User taps "Undo" within 5 seconds
    Then Optimistic revert applied: UI shows status=pending
    And write appended to sync queue: [{action: "mark_done", ...}, {action: "revert", todo_id: "Bedtime", local_seq_num: 2}]

    When Device comes online (network restored)
    And sync fires (after 30s retry):
      Sync uploads batch: [
        {action: "mark_done", todo_id: "Bedtime", local_seq_num: 1, client_timestamp: t0},
        {action: "revert", todo_id: "Bedtime", local_seq_num: 2, client_timestamp: t5}
      ]

    Then Server applies in order (local_seq_num):
      Step 1: status := done (timestamp_1)
      Step 2: status := pending (timestamp_2, overrides step 1)

    And Final state: status = pending (undo won)
    And Activity Log shows:
      {action: "mark_done", todo_id: "Bedtime", timestamp: t0}
      {action: "revert", todo_id: "Bedtime", timestamp: t5}

    And if user clicks undo again (after undo already applied):
      UI shows: "Already pending" (idempotent, no-op)
```

**Assertions** (Automated):
```
✅ assert_todo_status("Bedtime") == "pending"  // Undo wins
✅ assert_activity_log_count(query: {todo_id="Bedtime"}) == 2  // Both writes
✅ assert_activity_log_order(timestamps) == [t0, t5]  // Chronological
```

**Variant: Network Clock Skew** (stress test)
```
Variant: Device clock skew (device ahead by 5 minutes)
  When mark_done: client_timestamp = t0 + 5m
  When undo: client_timestamp = t5 + 5m
  Then server comparison: (t0+5m) vs (t5+5m) → still t5+5m wins
  ✅ Undo succeeds despite clock skew (local_seq_num tie-breaker)
```

**Expected Duration**: ~2 minutes (setup + offline simulation)

---

## TEST W4-001: Version-Aware Resubscribe (Guide Version Locking)

**Scenario**: User unsubscribes guide v1. During resubscribe dialog, guide bumps to v2. Reset cascade should use locked version (v1 or v2, but consistent).

```gherkin
Feature: W4 - Version-Aware Resubscribe (Guide Version Locking)
  Scenario: Guide version bumps during resubscribe dialog, cascade uses locked version
    Given guide "Vaccine Schedule" version=1.0 (min_interval: 4 weeks)
    And user unsubscribed 2 days ago
    And device is online
    And 5 pending todos archived from guide v1

    When User opens guide and taps "Resubscribe"
    Then Dialog displays:
      "Resubscribe using Vaccine Schedule v1.0"
      [Reset (start fresh)] [Resume (continue)]
      [View Changelog] link

    And version_id is locked: resubscribe_version_id := 1  // Current version

    When User clicks [View Changelog]
    Then Changelog shows (simulated):
      "v1.0 → v2.0 (Apr 25, 2026): Updated min-interval Vaccine B to 6 weeks"

    When User returns to dialog (changelog window)
    And Guide version bumps to 2.0 remotely (simulated API response)
    And User clicks [Reset]

    Then C4 (Reset Cascade) executes:
      USING locked guide_version = 1.0 (not latest 2.0)
      Generate new todos from v1.0 baseline
      All generated todos have consistent baseline

    And Activity Log records:
      {action: "resubscribe_initiated", version_locked: 1.0, timestamp: t0}
      {action: "guide_version_bumped", version: 2.0, timestamp: t1}
      {action: "reset_executed", guide_version_used: 1.0, timestamp: t2}

    And Medical Safety Check:
      ✅ All generated todos use v1.0 min-interval (4 weeks)
      ✅ No todos generated from v2.0 rules (6 weeks)
      ✅ When guide evolves further: Explicit version migration step required
```

**Variant: Resume After Version Bump**
```
Variant: User selects Resume instead of Reset
  When User clicks [Resume]
  Then C5 (Resume Cascade):
    Restores 5 archived pending todos (from v1.0)
    Backfills schedule gaps using v1.0 baseline
    All restored + backfilled todos have v1.0 baseline
    If version mismatch detected: Warning badge "Guide updated, baseline may differ"
```

**Assertions** (Automated):
```
✅ assert_subscription_field("resubscribe_version_id") == 1  // Locked at decision time
✅ assert_all_generated_todos_have_baseline(version: 1.0)
✅ assert_activity_log_contains(action: "reset_executed", guide_version_used: 1.0)
```

**Expected Duration**: ~2 minutes

---

## TEST O1-001: Cascade Overlap (Member Soft-Delete + Guide Unsubscribe)

**Scenario**: Member soft-delete and guide unsubscribe fire on same subscription. Both try to archive pending todos. Idempotent overlap must work.

```gherkin
Feature: O1 - Cascade Overlap (C1 ∩ C3: Soft-Delete + Unsubscribe)
  Scenario: Member archived AND guide unsubscribe fires, both cascade archive same todos
    Given Member "Child1" with subscription_id="guide1__child1"
    And 10 pending todos in subscription
    And guide "Guide1" is active

    When User initiates Member soft-delete
    And simultaneously (within 1s) User clicks "Unsubscribe" on Guide1

    Then C1 (Member soft-delete) fires first:
      ∀ todo ∈ [subscription] → status := archived
      Activity Log: {action: "member_archived", member_id="Child1"}
      Activity Log: {action: "todo_archived", cascade_id="C1", count: 10}

    And C3 (Guide unsubscribe) fires:
      Query pending todos in subscription → EMPTY (already archived by C1)
      No-op: Already archived, nothing to do
      Activity Log: {action: "guide_unsubscribed", subscription_id="guide1__child1"}

    Then Final state:
      ✅ All 10 todos: status = archived
      ✅ subscription.unsubscribed_at = now
      ✅ member.archived_at = now
      ✅ No double-archive (idempotent)
      ✅ Activity Log captures both events in order

    And if cascades execute in reverse order (C3 before C1):
      Then C3 archives 10 pending todos
      Then C1 finds 10 already-archived todos, skips (idempotent)
      ✅ Same final state (order-independent)
```

**Assertions** (Automated):
```
✅ assert_todo_count(filter: {subscription_id="guide1__child1", status="archived"}) == 10
✅ assert_activity_log_contains(cascade_id="C1") >= 1  // C1 fired
✅ assert_activity_log_contains(cascade_id="C3") >= 1  // C3 fired
✅ assert_no_duplicate_archives()  // Idempotent
```

**Expected Duration**: ~1 minute

---

## TEST O2-001: Cascade Overlap (Hard-Delete + Unsubscribe with Snapshot Timing)

**Scenario**: Member hard-delete and guide unsubscribe race. Subscription snapshot must be captured before deletion.

```gherkin
Feature: O2 - Cascade Overlap (C2 ∩ C3: Hard-Delete + Unsubscribe, Snapshot Timing)
  Scenario: Member hard-delete cascades, unsubscribe fires, both affect same subscription
    Given Member "Child1" (soft-deleted 5 days ago)
    And subscription_id="guide1__child1" (unsubscribed_at=nil, active)
    And 20 archived todos
    And Cloud Function scheduled: Member hard-delete at now + 10 seconds

    When User unsubscribes Guide1 (C3 fires)
    Then subscription.unsubscribed_at := now
    And Activity Log snapshot captured: subscription (before any modification)

    And simultaneously, Cloud Function hard-delete fires (C2):
      subscription.unsubscribed_at := now (idempotent)
      ∀ todo ∈ [archived] → hard-delete (20 todos)

    Then Activity Log contains:
      {action: "subscription_snapshot", subscription_id="guide1__child1", captured_at: t_C3}
      {action: "hard_delete_todos", cascade_id="C2", count: 20, timestamp: t_C2}
      {action: "guide_unsubscribed", cascade_id="C3", timestamp: t_C3}

    And Snapshot Auditability:
      ✅ Subscription state before any cascade is captured
      ✅ Operator can recover subscription info from snapshot (even after hard-delete)
      ✅ Activity Log enables compliance audit
```

**Assertions** (Automated):
```
✅ assert_activity_log_snapshot_exists(subscription_id="guide1__child1")
✅ assert_subscription_hard_deleted() == true
✅ assert_activity_log_timestamps_ordered(C3_before_C2_or_C2_before_C3)  // Order captured
```

**Expected Duration**: ~1 minute

---

## Summary Table: Test Coverage

| Test ID | Scenario | Criticality | Cascades | Overlaps | Duration |
|---------|----------|-------------|----------|----------|----------|
| E7-001 | 2-Device LWW conflict | 🔴 CRITICAL | None | — | 2 min |
| E8-001 | Network cascade failure + resume | 🔴 CRITICAL | C1 | — | 3 min |
| E9-001 | Archive expiry race | 🔴 CRITICAL | None | — | 2 min |
| E5-001 | Account deletion cascade | 🔴 CRITICAL | C2 | — | 1 min |
| D4-001 | Offline undo atomicity | 🟠 HIGH | None | — | 2 min |
| W4-001 | Version-aware resubscribe | 🟠 HIGH | C4/C5 | — | 2 min |
| O1-001 | C1 ∩ C3 overlap (idempotent) | 🟡 MEDIUM | C1, C3 | O1 | 1 min |
| O2-001 | C2 ∩ C3 overlap (snapshot) | 🟡 MEDIUM | C2, C3 | O2 | 1 min |

**Total Test Duration**: ~14 minutes (can run in parallel)

---

## Test Execution Checklist

- [ ] **Environment Setup**: Firebase emulator + 2 test devices configured
- [ ] **Network Tools**: Offline simulation + latency injection available
- [ ] **Activity Log Queries**: Test utilities can query and assert on Activity Log
- [ ] **Fixtures Created**: Guide, Members, Subscriptions ready for tests
- [ ] **E7-001**: Passing (2-device conflict)
- [ ] **E8-001**: Passing (cascade resume)
- [ ] **E9-001**: Passing (expiry race)
- [ ] **E5-001**: Passing (complete deletion)
- [ ] **D4-001**: Passing (undo atomicity)
- [ ] **W4-001**: Passing (version locking)
- [ ] **O1-001**: Passing (C1 ∩ C3 idempotency)
- [ ] **O2-001**: Passing (C2 ∩ C3 snapshot)
- [ ] **All tests** passing before Phase 1 release

---

## Next Steps

1. **Hand off to QA**: Provide gherkin tests + network simulation tools
2. **Monitor CI**: Add tests to continuous integration pipeline
3. **Coverage Dashboard**: Track test pass rate, flakiness, timing
4. **Roadmap**: Align test delivery with Sprint 1-3 remediation timeline (Step 5)

