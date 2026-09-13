> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# CRITICAL Gaps — Policy Enhancement Solutions

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Design policy enhancements to close 4 CRITICAL gaps identified in Step 4 validation.

**Gap Map**:
- **E7** (2-device conflict) → Policy #3, #4 enhancement
- **E8** (cascade atomicity) → Policy #1, #6 enhancement
- **E9** (archive expiry) → Policy #3 enhancement
- **E5** (account deletion) → Policy #6 enhancement

---

## Gap E7: LWW Conflict Resolution Without User Notification

### Problem Statement

**Current Behavior**: Device A edits a Todo offline and marks it `.done`. Device B independently changes the same Todo to a different date (`.pinned`). LWW resolves to Device B's write (later timestamp). Device A syncs and sees its `.done` status silently revert to Device B's state without any notification. User trusts offline edits will persist but sees them vanish.

**Validation Scenario**: E7 from Step 4 deep-dive.

**Root Cause**: Policy #4 (Offline Sync) uses LWW conflict resolution but doesn't require:
1. User notification when an optimistic update is overwritten
2. Undo window to recover the lost edit
3. Activity Log tracing to help user understand what happened

### Solution Design

#### Enhanced Policy #4: Offline Sync + LWW Revert Notification

**Enhancement Scope**: Add §2.4-bis "LWW Revert Notification & Undo Window" to data-model-decisions.md after §2.4.

**New Data Model Fields**:

```swift
struct Activity {
    // ... existing fields
    // NEW for E7 solution:
    var conflict_resolved_by: String?        // "lww-device-{device_id}" — identifies which device's write won
    var conflict_loser_todo_id: String?      // Reference to the overwritten Todo snapshot
}

struct Todo {
    // ... existing fields
    // NEW for UI notification:
    var conflict_marker: ConflictMarker?     // Non-persistent UI hint; cleared on display
}

enum ConflictMarker {
    case lwwRevert(winnerValue: String, at: Timestamp, undo_until: Timestamp)  // Undo valid until this timestamp
}
```

**Policy Rules**:

1. **Conflict Detection** (Server-side, Firestore Batch):
   - When a write arrives with `updated_at` < Firestore server timestamp and conflicts with existing Doc (determined by Firestore write timestamp), LWW winner is the write with **later `updated_at`**.
   - Log both versions in Activity Log: one record with `before_snapshot` = loser, `after_snapshot` = winner, plus `conflict_resolved_by = "lww-device-{device_id}"`.

2. **Undo Window** (Client-side, 10-second grace period):
   - On sync response containing LWW revert: Client receives `{conflict_marker: .lwwRevert(winnerValue, undo_until: now + 10s), reason: "edit from device [name] took priority")}`.
   - Display **transient notification**: "Edit from another device took priority. [Undo] (10s)"
   - If user taps [Undo] within 10s: Send compensating write with original value + `updated_at = now` (pushes conflict winner back, latest write wins).
   - If 10s expires: Dismiss notification, keep winner value. Activity Log records undo acceptance/rejection via new action `.todoUndoRejected` or implicit (no undo write sent).

3. **Activity Log Recording**:
   - Action: `.lwwConflictResolved` (new action type)
   - Captures: `conflict_resolved_by`, original loser snapshot, new winner snapshot, `reason`
   - Links: Both device writes preserved in separate Activity records for audit trail
   - Timestamp: Server-generated to disambiguate sync order

**Firestore Rules Enforcement** (§4.2 Rules update):

```
// Pseudo-rule: detect incoming write timestamp vs existing doc
if (existing.updated_at > incoming.updated_at) {
  // Incoming is stale; apply LWW and log conflict
  allow write if (logConflictToActivity(incoming, existing));
}
```

**Activity Log `.lwwConflictResolved` Record Structure**:

```swift
Activity {
    action: .lwwConflictResolved
    target_todo_ids: [todo_id]      // Single todo involved in conflict
    before_snapshot: [loserSnapshot] // Overwritten version (Device A's edit)
    after_snapshot: [winnerSnapshot] // Final version (Device B's edit, won via LWW)
    conflict_resolved_by: "lww-device-{device_id}"  // Identifies winner device
    reason: "Device B edit had later timestamp"
    created_at: Timestamp (server-assigned)
}
```

**Acceptance Criteria**:

- ✅ Device A offline edit marked `.done`, Device B sync changes same Todo → Activity Log records `.lwwConflictResolved` with before=[A's version], after=[B's version]
- ✅ Device A receives notification "Edit from Device B took priority [Undo]" within 2s of sync
- ✅ User taps [Undo] within 10s → Device A's value restored, marked `updated_at = now` (becomes new winner via LWW)
- ✅ Undo timer expires without user action → Notification dismissed, winner value persists
- ✅ Snapshot test: Activity Log `conflict_resolved_by` field correctly populated with device identifier
- ✅ Integration test: Two-device conflict simulation (E7-001 from Step 6)

---

## Gap E8: Cascade Atomicity & Network Resilience

### Problem Statement

**Current Behavior**: User soft-deletes a family member. Policy #1 (Archive Cascade) triggers bulk archive of all member's Todos. After archiving 10/20 Todos, network drops. Client retries but doesn't track progress. Result: 10 Todos archived, 10 remain pending. Activity Log incomplete.

**Validation Scenario**: E8 from Step 4 deep-dive.

**Root Cause**: Cascades (C1-C6) are modeled as single batch operations but aren't resumable. If sync fails mid-cascade, there's no way to:
1. Track which operations succeeded
2. Resume from last checkpoint
3. Ensure idempotency (replaying operations is safe)

**Compliance Risk**: GDPR "right to be forgotten" (E5 account deletion) requires **complete cascade** with verification. Partial execution is a compliance violation.

### Solution Design

#### Enhanced Policy #1 (Archive Cascade) & Policy #6 (Member Lifecycle)

**Enhancement Scope**: Add §3.1-bis "Cascade Resumability & Activity Log Tracing" to data-model-decisions.md.

**New Data Model Fields**:

```swift
struct Activity {
    // ... existing fields
    // NEW for E8 solution:
    var cascade_id: String?                  // UUID, groups related operations in same cascade
    var cascade_operation_index: Int?        // 0-based; indicates position in cascade sequence
    var cascade_status: CascadeStatus?       // pending / succeeded / failed
}

enum CascadeStatus: String {
    case pending              // Queued but not yet synced
    case succeeded            // Server confirmed
    case failed_retriable      // Transient error; retryable
    case failed_permanent      // Permanent error; manual intervention required
}

// NEW: Cascade Resume Queue (local client-side, not persisted to Firestore)
struct CascadeTask {
    var cascade_id: String
    var operation_index: Int
    var action: CascadeAction               // Enum: archive, delete, etc.
    var target_ids: [String]                // Affected Todo/Member IDs
    var status: CascadeStatus = .pending
    var retry_count: Int = 0
    var created_at: Date
}
```

**Policy Rules**:

1. **Cascade Identification & Grouping**:
   - Every cascade-initiating operation (Member soft-delete, unsubscribe) generates unique `cascade_id` (UUID).
   - All Activity records created as part of the cascade share the same `cascade_id`.
   - Example: Member soft-delete cascade C1 generates `cascade_id = "abc-123"`, archiving 20 Todos creates 20 Activity records each tagged `cascade_id = "abc-123"`.

2. **Resumability Mechanism**:
   - Client maintains local **Cascade Resume Queue** (in-memory or SQLite, not synced to Firestore).
   - When cascade starts: Add all operations to queue with status = `.pending`.
   - As each operation syncs successfully: Mark `status = .succeeded` in Activity Log.
   - On network error:
     - Mark operation `status = .failed_retriable` in Activity Log.
     - Pause cascade queue.
     - On network recovery: Resume queue from first `.pending` or `.failed_retriable` operation.
     - **Idempotency guarantee**: Reapplying already-succeeded operations (determined by checking Firestore Doc's `updated_at` timestamp) is safe under LWW — if Todo is already archived, reapplying archive is no-op.

3. **Cascade Composition Safety** (O1-O15 Overlaps):
   - When multiple cascades could conflict (e.g., Member soft-delete C1 overlapping with unsubscribe C3), **Activity Log provides ordering guarantee**: cascades are sequenced by `cascade_id` creation timestamp. Replay in order ensures deterministic result.
   - **Active Member Guard** (O7, O10 overlap): If soft-deleted member's cascade overlaps with active member's cascade, Activity Log sequencing + Firestore LWW ensures one cascade completes fully before the other begins.

4. **Monitoring & Alerts**:
   - Client logs cascade progress: "C1-Member-Delete: 10/20 operations synced".
   - If cascade status = `.failed_retriable` for > 5 minutes: **Debug banner** ("Archiving in progress… stuck. Please check connection.")
   - If cascade reaches max retries (3): Mark status = `.failed_permanent`, escalate to analytics (data integrity incident).

**Acceptance Criteria**:

- ✅ Member soft-delete cascade generates unique `cascade_id` in Activity Log
- ✅ Each cascading Todo archive tagged with same `cascade_id` + sequential `cascade_operation_index`
- ✅ Network error mid-cascade: Queue marked `.failed_retriable`, paused
- ✅ Network recovery: Resume queue continues from first pending operation
- ✅ Reapplying already-archived Todo (idempotency): Firestore Batch detects existing archive state, no duplicate record
- ✅ Activity Log shows complete history: N operations tagged with cascade_id, all showing succeeded status after recovery
- ✅ Integration test: Simulated network drop during member soft-delete (E8-001 from Step 6)
- ✅ Compliance test: Account deletion (E5) cascade completes 100% despite multiple network interruptions

---

## Gap E9: Archive Expiry Silent Auto-Purge

### Problem Statement

**Current Behavior**: User archives a Todo. Policy #3 (Status Machine) sets `pending_purge_at = now + 30 days`. After 30 days, todo is automatically purged from Firestore without any user-facing notification. User doesn't see the archived item disappear; data vanishes silently.

**Validation Scenario**: E9 from Step 4 deep-dive.

**Root Cause**: Policy #3 defines auto-purge behavior but doesn't require:
1. Pre-purge notification at day 27 ("expires in 3 days")
2. Countdown UI in archive view showing "Expires in X days"
3. Extended retention for medical Todos (vaccine records should never auto-delete)

### Solution Design

#### Enhanced Policy #3: Status Machine + Archive Expiry Notification

**Enhancement Scope**: Add §2.5-bis "Archive Expiry Notification & Medical Todo Retention" to data-model-decisions.md after §2.5.

**New Data Model Fields**:

```swift
struct Todo {
    // ... existing fields
    // Existing:
    var pending_purge_at: Timestamp?         // 30 days from archive (Phase 1)
    
    // NEW for E9 solution:
    var is_medical_record: Bool = false      // Indicates vaccine/medical record (no auto-purge)
    var purge_warning_sent_at: Timestamp?    // Tracks if day-27 notification was sent
}

// Activity Log additions:
struct Activity {
    var action: enum {
        // ... existing
        case todoPurgeWarningNotified        // Day 27 notification sent
        case todoPurged                      // Actual purge completed
    }
}
```

**Policy Rules**:

1. **Pre-Purge Notification (Day 27)**:
   - At Day 27 (when `pending_purge_at - 3 days` is reached):
     - Server generates Activity record `.todoPurgeWarningNotified` if `purge_warning_sent_at == nil`.
     - Client receives notification: "This Todo expires in 3 days. Archive will be permanently deleted."
     - Button options: `[Keep Archive]` (extends expiry by 30 more days, resets `pending_purge_at`), `[Delete Now]` (immediate purge)
     - Set `purge_warning_sent_at = now` (prevents repeated notifications).

2. **Countdown UI (Archive View)**:
   - In the archive list, show remaining days: "Expires in 27 days", "Expires in 3 days", "Deleting today"
   - Color coding: Green (>7 days), Yellow (3-7 days), Red (< 3 days, delete today).
   - Tapping a todo shows full expiry details + [Keep] / [Delete] buttons.

3. **Medical Record Exemption**:
   - If `is_medical_record == true` (e.g., vaccine record, doctor visit):
     - **Skip auto-purge entirely**. Set `pending_purge_at = nil` (no expiry timer).
     - Archive view marks with badge: **🏥 Medical Record (Permanent Archive)**.
   - Rationale: Vaccine records are legal/medical proof. Auto-delete violates record-keeping regulations (medical history retention 7-10 years typical).
   - Implementation: UI/backend explicitly set `is_medical_record = true` for certain Guide types (e.g., "Vaccination Schedule" Guide has medical_todo_template flag).

4. **Activity Log Recording**:
   - Action: `.todoPurgeWarningNotified` (new)
     - Captures: `target_todo_ids`, `scheduled_purge_at`, `notification_method` (push/in-app)
   - Action: `.todoPurged` (updated from existing)
     - Captures: `target_todo_ids`, `reason` (auto-purge after 30 days OR user-initiated delete)
   - Action: `.todoExpiryExtended` (new, if user taps [Keep])
     - Captures: `target_todo_ids`, `new_pending_purge_at`

**Acceptance Criteria**:

- ✅ Todo archived at day 0 → `pending_purge_at = day 30`
- ✅ Day 27 reached → Activity record `.todoPurgeWarningNotified` created
- ✅ User receives notification "Expires in 3 days [Keep] [Delete]"
- ✅ User taps [Keep] → `pending_purge_at` extended to day 60, Activity record `.todoExpiryExtended` created
- ✅ Day 30 reached (no user action) → Todo purged, Activity record `.todoPurged` with reason auto-purge
- ✅ Archive view shows countdown: "Expires in 3 days" (red), "Expires in 10 days" (yellow)
- ✅ Medical Todo marked `is_medical_record = true` → No expiry timer set, archive permanent
- ✅ Archive view badge: 🏥 Medical Record (Permanent Archive) displayed
- ✅ Snapshot test: Medical Todo JSON has `pending_purge_at = nil`
- ✅ Integration test: Archive expiry lifecycle (E9-001 from Step 6)

---

## Gap E5: Account Deletion GDPR Compliance & Cascade Completeness

### Problem Statement

**Current Behavior**: User requests account deletion. Policy #6 (Member Lifecycle) triggers multi-member cascade C2 (hard-delete all members' data). After deleting member A (20 operations), family also has member B (15 operations). If B's deletion fails mid-way after only 5 operations, the request appears complete but leaves 10 orphaned Todos/subscriptions. User's data isn't fully deleted. GDPR "right to be forgotten" violation.

**Validation Scenario**: E5 from Step 4 deep-dive.

**Root Cause**: Policy #6 defines member deletion but doesn't guarantee:
1. **All-or-nothing cascade**: All members' data must be deleted together, or none.
2. **Deletion verification**: Post-deletion audit to confirm complete removal.
3. **Compliance logging**: Deletion request + verification records for legal audit.

### Solution Design

#### Enhanced Policy #6: Member Lifecycle + Cascade Completeness Verification

**Enhancement Scope**: Add §3.6-bis "Account Deletion Cascade Completeness & GDPR Verification" to data-model-decisions.md after §3.6.

**New Data Model Fields**:

```swift
struct FamilyMember {
    // ... existing fields
    // NEW for E5 solution:
    var deletion_requested_at: Timestamp?    // Marks deletion initiation (not yet deleted)
    var deletion_verified_at: Timestamp?     // Post-deletion verification completed
    var deletion_verification_hash: String?  // SHA-256 hash of deleted data snapshot (for audit)
}

// Audit Log (separate from Activity Log, for compliance):
struct DeletionAuditRecord {
    var deletion_request_id: String          // UUID, tracks entire deletion request
    var member_id: String
    var family_id: String
    var initiated_by: String                 // memberId of user who requested
    var initiated_at: Timestamp
    var cascade_id: String                   // Links to Activity Log cascades
    
    // Deletion verification:
    var deletion_completed_at: Timestamp?
    var verification_results: VerificationResults
    var compliance_status: ComplianceStatus  // pending / verified / failed
}

enum VerificationResults {
    case complete(
        todos_deleted: Int,
        subscriptions_deleted: Int,
        members_deleted: Int,
        verification_hash: String
    )
    case incomplete(
        todos_deleted: Int,
        todos_remaining: Int,
        subscriptions_deleted: Int,
        subscriptions_remaining: Int
    )
    case error(message: String)
}

enum ComplianceStatus: String {
    case pending
    case verified         // ✅ GDPR compliant deletion confirmed
    case failed           // ❌ Incomplete; manual intervention required
}
```

**Policy Rules**:

1. **Deletion Request Initiation**:
   - User requests account deletion → Server creates DeletionAuditRecord with `compliance_status = .pending`.
   - Set `deletion_requested_at = now` on parent family Member (mark for deletion, don't delete yet).
   - Display confirmation dialog: "All your family data will be permanently deleted (N Todos, M subscriptions). This cannot be undone."

2. **Cascade Completeness (Multi-Member C2)**:
   - Family deletion touches **all active members** (not just deleter).
   - Deletion cascade C2 generates single `cascade_id`, operations sequenced:
     - Phase 1: Soft-delete all members (`status = archived`, set `deletion_requested_at`).
     - Phase 2: Delete all Todos for all members.
     - Phase 3: Delete all GuideSubscriptions for all members.
     - Phase 4: Hard-delete all member records.
   - **Atomicity semantic**: All phases must succeed or cascade rolls back (Firestore Batch atomic semantics).
   - If network fails mid-cascade: Resume queue (§E8 Cascade Resumability) continues until completion.

3. **Post-Deletion Verification** (Compliance verification):
   - After cascade completes with status = `.succeeded`:
     - Server runs verification query: Count remaining Todos/Subscriptions for all deleted members.
     - If count == 0 → `compliance_status = .verified`, record snapshot hash.
     - If count > 0 → `compliance_status = .failed`, log orphans, escalate to operator.
   - Store VerificationResults in DeletionAuditRecord (immutable, for audit trail).
   - Set `deletion_verified_at = now` (timestamp deletion was legally complete).

4. **Cascade Resume Integration (Shared with E8)**:
   - E5 cascade uses **same resume queue mechanism as E8** — no duplicate implementation needed.
   - DeletionAuditRecord links to Activity Log via `cascade_id` for complete traceability.
   - Resume queue handles network failures mid-cascade (if A's 20 operations sync, but B's 15 operations fail after 5, resume continues from operation 6).

5. **Deletion Verification Hash**:
   - Before deletion begins: Compute SHA-256 hash of all targeted data:
     ```
     hash(sorted_todo_ids + sorted_subscription_ids + member_ids)
     ```
   - After deletion: Re-compute same hash from remaining data (should be empty, hash mismatch detected).
   - Store original hash in DeletionAuditRecord for **audit trail** (proves what was targeted).

6. **Activity Log + Compliance Audit**:
   - Activity Log: `.memberHardDeleted` action cascades normally (Activity records for each Todo deletion), tagged with `cascade_id`.
   - Compliance Audit: Separate immutable DeletionAuditRecord (not in Activity Log) for legal retention (7-10 years).
   - Both link via `deletion_request_id` + `cascade_id` for complete traceability.

**Acceptance Criteria**:

- ✅ Family with members A, B, C → deletion_request creates DeletionAuditRecord with `compliance_status = .pending`
- ✅ Cascade C2 deletes all members' data atomically (all phases succeed)
- ✅ Post-cascade verification: Count remaining Todos/Subscriptions for A, B, C = 0
- ✅ DeletionAuditRecord updated: `compliance_status = .verified`, `deletion_verified_at = now`, `deletion_verification_hash` populated
- ✅ Orphan detection: If 5/20 Todos remain → `compliance_status = .failed`, VerificationResults shows incomplete counts
- ✅ Activity Log: All member + todo deletion actions tagged with same `cascade_id` + sequenced `cascade_operation_index`
- ✅ Audit Log: DeletionAuditRecord immutable, preserved for 10 years (separate from Firestore Rules TTL)
- ✅ Hash verification: Pre-deletion hash ≠ post-deletion hash proves data was actually removed
- ✅ Integration test: Multi-member account deletion with mid-cascade network failure (E5-001 from Step 6)
- ✅ Compliance audit: DeletionAuditRecord correctly shows verified status after deletion

---

## Summary: Policy Enhancements Required

| Gap | Policy | Enhancement | Effort | Notes |
|-----|--------|-------------|--------|-------|
| **E7** | #3, #4 | Add LWW revert notification + 10s undo window | Sprint 1 (Activity Log field) + Sprint 2 (notification UI with E8) | Notification UI bundled with Sync Queue implementation |
| **E8** | #1, #6 | Cascade resume queue + resumability semantics | 2 sprints (queue impl + retry logic + tests) | Enables both E8 and E5 cascade resilience |
| **E9** | #3 | Pre-purge notification + medical record exemption | 1 sprint (notification + UI countdown) | Can be parallel with Sprint 1 |
| **E5** | #6 | Cascade completeness verification + GDPR audit log | 1-2 sprints (reuses E8 cascade queue; verification queries + audit log only) | Reuses cascade resume queue from E8; no duplicate implementation |

**Total Phase 1 work: 5-6 sprints** to close all CRITICAL gaps and achieve production readiness.

**Sprint Allocation**:
- **Sprint 1**: E9 (archive expiry) + E7 Activity Log field (`conflict_resolved_by`)
- **Sprint 2**: E8 (cascade resume queue) + E7 notification UI + E5 verification logic
- **Sprint 3**: Integration tests + policy documentation finalization

---

## Next Steps

1. **Update data-model-decisions.md**: Integrate these 4 enhancement sections into sections §2.4-bis, §3.1-bis, §2.5-bis, §3.6-bis.
   - Include Sprint allocation timeline
   - Cross-reference cascade resume queue reuse (E8 → E5)

2. **Firestore Rules review & update** (§4.2): 
   - Enforce LWW conflict detection (E7)
   - Support cascade resume idempotency (E8, E5)
   - Add cascade_id field validation

3. **Create acceptance test suite**: Map each AC to Gherkin test (reference Step 6):
   - E7-001: 2-device LWW conflict + revert notification
   - E8-001: Cascade resume on network failure
   - E9-001: Archive expiry lifecycle + medical record exemption
   - E5-001: Account deletion completeness verification

4. **Implementation roadmap**:
   - Sprint 1 (E9 + E7 field): 1 week
   - Sprint 2 (E8 + E7 UI + E5 verification): 2 weeks
   - Sprint 3 (tests + finalization): 1 week
   - Total: 4 weeks (1 month) to close all CRITICAL gaps

5. **Validation checklist** before Phase 1 release:
   - ✅ All 4 CRITICAL gaps have code PRs merged
   - ✅ Activity Log includes `cascade_id`, `conflict_resolved_by`, `purge_warning_sent_at` fields
   - ✅ DeletionAuditRecord collection created with proper schema
   - ✅ All 6 integration tests (Step 6) passing
   - ✅ data-model-decisions.md fully integrated with enhancement sections
