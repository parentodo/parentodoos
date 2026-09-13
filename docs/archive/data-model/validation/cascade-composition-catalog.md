> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Cascade Composition Catalog — Policy Interaction Analysis

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Enumerate all cascades and their overlaps (composition interactions). This is Step 1.5 of user-pattern-policy-validation.md.

---

## Cascade Definition

**Cascade** = A policy-triggered sequence of mutations affecting multiple documents/collections in a deterministic order.

**Overlap** = Two or more cascades executing on the same domain object (e.g., a Todo) due to concurrent or sequential user actions, requiring explicit composition rules to ensure invariant preservation.

---

## 6 Core Cascades

### C1: Member Soft Delete → Todo Archive + Subscription Preserve

**Trigger**: User or system soft-deletes a Member (sets `archived_at`, `pending_purge_at=nil`, `deletion_reason=nil`)

**Scope**: All Todos owned by Member (Policy #6, INV 6.4)

**Postconditions**:
```
∀ todo ∈ [member_id] ⟹ status := archived, pending_purge_at := nil
Subscription(member_id) ⟹ subscription remains addressable (recoverable)
Activity Log snapshot captures pre-cascade state
```

**Resolution Rule** (from data-model-decisions.md §2.5):
> "Soft delete is transient; todos suspended (recoverable), subscriptions preserved for restore path"

**Scenarios Triggered**: W5 (Add member recovery path), M4 (Soft-delete member), M5 (Restore member)

---

### C2: Member Hard Delete → Subscription Cleanup + Archive Hard Delete

**Trigger**: Member `pending_purge_at` timestamp exceeds `archived_at + 10s` (Undo window closed) OR cloud function auto-purges after 30 days

**Scope**: 
1. All Subscriptions owned by Member → mark `unsubscribed_at := now`
2. All Todos owned by Member with `status = archived` → hard delete
3. Activity Log snapshots archived (outlive hard-deleted entities)

**Postconditions** (Policy #6, INV 6.3):
```
∀ subscription ∈ [member_id] ⟹ subscription.unsubscribed_at := now
∀ todo ∈ [member_id ∧ archived] ⟹ hard delete
All non-archived todos left untouched (no cascade, user must archive first)
Activity Log remains queryable via snapshot references
```

**Resolution Rule**:
> "Hard delete is permanent; orphan subscriptions cleaned up, pending todos preserved (user restore path), archived todos purged (space reclaim)"

**Scenarios Triggered**: M6 (Hard-delete member), E5 (Auth account deletion)

---

### C3: Guide Unsubscribe → Pending Todo Auto-Archive (Path C)

**Trigger**: User clicks "Unsubscribe" in guide detail (or member archived via dialog "archive todos too?")

**Scope**: All Todos with `subscription_id` matching the unsubscribed guide (Policy #2, INV 2.2)

**Postconditions**:
```
∀ todo ∈ [subscription_id ∧ status = pending] ⟹ status := archived, pending_purge_at := nil
subscription.unsubscribed_at := now
subscription_id remains immutable (enables resubscribe recovery)
Done/Skipped todos left untouched (immutable, already completed)
```

**Resolution Rule** (from data-model-decisions.md §2.6):
> "Guide unsubscribe = user no longer wants these todos scheduled. Pending todos auto-archived with user awareness (not silent). Done/Skipped historical records preserved."

**Scenarios Triggered**: W3 (Unsubscribe guide), W4 (Resubscribe with reset/resume)

---

### C4: Guide Resubscribe (Reset Branch) → Pending Purge + New Todo Generation

**Trigger**: User resubscribes to same guide after unsubscribe, selects "Start fresh" (reset, not resume)

**Scope**:
1. All Todos with `subscription_id` and `status = archived ∧ pending_purge_at = nil` (from C3) → set `pending_purge_at := now` (trigger 10s Undo, then hard-delete)
2. Generate new Todos from latest Guide version into same `subscription_id`

**Postconditions** (Policy #2, INV 2.3):
```
Old pending todos scheduled for purge (user sees "old todos being cleared")
New todos created with same subscription_id, baseline recalculated per current anchor values
subscription.unsubscribed_at := nil, subscription.resubscribed_at := now
Activity Log captures both purge and generation events
```

**Resolution Rule**:
> "Reset = start fresh. Old pending todos not carried forward, marked for deletion with Undo window. New todos generated from latest guide version."

**Scenarios Triggered**: W4.1 (Resubscribe reset), E9 (Guide version bump → old todos purged)

---

### C5: Guide Resubscribe (Resume Branch) → Archived Restore + New Todo Generation

**Trigger**: User resubscribes after unsubscribe, selects "Continue from where you left off" (resume, not reset)

**Scope**:
1. All Todos with `subscription_id` and `status = archived ∧ pending_purge_at = nil` (from C3) → restore to `previous_status` (pending/done/skipped), `archived_at := nil`
2. Generate new Todos for schedule gaps (since unsubscribe date until now) + future

**Postconditions** (Policy #2, INV 2.3):
```
Archived pending todos restored to pending state (continuity preserved)
New todos generated for schedule gaps (e.g., 1 week missed = 2 new todos added)
subscription.unsubscribed_at := nil, subscription.resubscribed_at := now
baseline recalculated per shift_intent (INV 3.3)
Activity Log captures restore + generation events
```

**Resolution Rule**:
> "Resume = continue journey. Archived pending todos restored, new todos backfilled for missed schedule windows."

**Scenarios Triggered**: W4.2 (Resubscribe resume)

---

### C6: Todo Archive (User Direct) → Interaction with Member Soft Delete

**Trigger**: User directly archives a Todo (Path A: pending/done/skipped → archived with `pending_purge_at=nil`)

**Scope**: Single Todo (Policy #6, INV 6.1)

**Postconditions**:
```
status := archived, pending_purge_at := nil, archived_at := now
Activity Log snapshot captures pre-archive todo state
This is a user-aware action (not silent cascade)
```

**Resolution Rule** (from data-model-decisions.md §2.5):
> "Archive policy has 3 permitted paths: (A) user direct, (B) member archive dialog, (C) guide unsubscribe. No other auto-archive."

**Scenarios Triggered**: D3 (Archive todo), M1 (Archive guide → member dialog C-path trigger)

---

## 15 Cascade Overlaps (Composition Analysis)

### O1: C1 ∩ C3 — Member Soft Delete + Guide Unsubscribe (Same Member)

**Scenario**: Member archived AND simultaneously (or shortly after) guide unsubscribe fires.

**Conflict**: Both cascade attempt to archive pending todos in same subscription.

**Resolution Rule** (Deterministic Ordering):
```
If Member.archived_at < Guide.unsubscribed_at:
  → C1 archives todos first (C1: pending → archived)
  → C3 finds no pending todos (C3: no-op on already archived)
  
If Guide.unsubscribed_at < Member.archived_at:
  → C3 archives pending todos first
  → C1 finds archived todos, leaves as-is (idempotent)

Invariant: ∀ todo ∈ [subscription] ⟹ status = archived regardless of order
Activity Log captures both events in timestamp order
```

**Evidence**: Policy #6 (INV 6.1), Policy #2 (INV 2.2) — both specify archive-only paths, permitting idempotent overlap.

**Risk Level**: 🟢 LOW — Idempotent, no data loss, ordering captured in Activity Log.

---

### O2: C2 ∩ C3 — Member Hard Delete + Guide Unsubscribe

**Scenario**: Member hard-delete window (10s Undo or 30-day auto-purge) and guide unsubscribe execute concurrently or in quick succession.

**Conflict**: C2 marks subscription `unsubscribed_at := now` AND may delete archived todos. C3 tries to unsubscribe (already done by C2).

**Resolution Rule**:
```
If Member hard-delete commences first:
  → C2 sets subscription.unsubscribed_at (idempotent if already set)
  → C2 hard-deletes archived todos
  → C3 finds subscription.unsubscribed_at already set (C3: no-op)
  
If Guide unsubscribe commences first:
  → C3 archives pending todos, sets subscription.unsubscribed_at
  → C2 finds todos already archived, proceeds with hard-delete
  
Invariant: subscription.unsubscribed_at is set exactly once (or recovered from Activity Log)
```

**Evidence**: Policy #6 (INV 6.3), Policy #2 (INV 2.2) — subscription cleanup idempotent.

**Risk Level**: 🟢 LOW — Both cascades commute; Activity Log ordering definitive.

**⚠️ Caveat**: If C2 deletes subscription before Activity Log snapshot is captured, C3 cannot query subscription state. Depends on **snapshot timing** (AC4: Integration test required).

---

### O3: C1 ∩ C2 — Member Soft Delete + Member Hard Delete (Same Member)

**Scenario**: Member soft-deleted, then hard-delete window triggers (10s or 30-day).

**Conflict**: C1 archived todos with `pending_purge_at=nil`. C2 hard-deletes all archived todos.

**Resolution Rule** (Sequential, Deterministic):
```
C1 runs first (soft delete):
  → Todos: status := archived, pending_purge_at := nil
  → subscription preserved

Later, C2 runs (hard delete):
  → subscription.unsubscribed_at := now
  → Todos with status=archived → hard delete
  
Invariant: Todos archived by C1 are eligible for C2 hard-delete (no conflict on pending_purge_at value)
```

**Evidence**: Policy #6 design explicitly chains soft → hard delete. See INV 6.4.

**Risk Level**: 🟢 LOW — By-design sequential composition.

---

### O4: C3 ∩ C4 — Guide Unsubscribe + Resubscribe (Reset)

**Scenario**: User unsubscribes guide, app processes C3 (archive pending todos), then immediately user resubscribes with reset.

**Conflict**: C3 leaves archived todos; C4 must purge them and create new todos (same subscription_id).

**Resolution Rule** (Sequential within Single Subscription Lifecycle):
```
C3 executes:
  → subscription.unsubscribed_at := now
  → pending todos archived (pending_purge_at = nil)

User resubscribes (reset branch):
  → C4 finds archived todos with pending_purge_at=nil
  → C4 sets pending_purge_at := now (begin 10s Undo window)
  → C4 generates new todos
  → subscription.unsubscribed_at := nil (resume journey)

Invariant: subscription_id is immutable; old todos purged, new todos created under same ID
```

**Evidence**: Policy #2 (INV 2.3) — reset vs resume explicitly distinguished.

**Risk Level**: 🟡 MEDIUM — Depends on correct identification of "old todos" vs "new todos" in same subscription. Requires **sort_order or created_at boundary** (AC4: Integration test required).

---

### O5: C3 ∩ C5 — Guide Unsubscribe + Resubscribe (Resume)

**Scenario**: User unsubscribes guide (C3 archives pending todos), then immediately user resubscribes with resume.

**Conflict**: C3 archived todos; C5 must restore them and generate backfill todos (same subscription_id).

**Resolution Rule** (Sequential within Single Subscription Lifecycle):
```
C3 executes:
  → subscription.unsubscribed_at := now
  → pending todos archived (pending_purge_at = nil, preserved for restore)

User resubscribes (resume branch):
  → C5 finds archived todos (pending_purge_at = nil)
  → C5 restores to previous_status (pending/done/skipped)
  → C5 generates backfill todos for schedule gaps
  → subscription.unsubscribed_at := nil
  
Invariant: Restored todos recover previous_status from Activity Log snapshot
Baseline recalculated per shift_intent (INV 3.3)
```

**Evidence**: Policy #2 (INV 2.2) — archive-on-unsubscribe is transient (pending_purge_at=nil enables restore).

**Risk Level**: 🟡 MEDIUM — Depends on `previous_status` field and Activity Log snapshot availability. Phase 1 guarantees snapshot (no TTL). **Phase 2 risk if TTL expires** (outside scope, Phase 1 locked).

---

### O6: C4 ∩ C5 — Cannot Occur (Mutually Exclusive Reset vs Resume)

**Scenario**: User selects both reset AND resume on same resubscribe action.

**Resolution**: **Mutually exclusive** — Resubscribe dialog must enforce single choice (UI constraint, not cascade constraint).

**Risk Level**: 🟢 N/A — Design ensures only one path executes.

---

### O7: C1 ∩ C4 — Member Soft Delete + Guide Resubscribe (Reset)

**Scenario**: Member soft-deleted (todos archived by C1), then guide resubscribed with reset (C4 purges and regenerates).

**Conflict**: C1 archived todos owned by soft-deleted member. C4 tries to generate new todos into member's subscription.

**Resolution Rule**:
```
C1 executes:
  → All todos archived (member soft-deleted)
  → subscription preserved

Later, C4 executes (guide resubscribe reset):
  → C4 attempts to purge archived todos and create new todos
  → But member is archived (soft-deleted), so new todos should NOT be created
    (archived member has no active subscriptions)

Invariant: New todo generation (C4, C5) only occurs if member is active
Status check: member.archived_at = nil before creating new todos
```

**Evidence**: Policy #6 (INV 6.4) — soft-delete suspends todos. New todo creation requires member to be active.

**Risk Level**: 🟡 MEDIUM — **Precondition check required**: C4/C5 must verify `member.archived_at = nil` before generating new todos. If member remains archived, resubscribe should be blocked or queued. **AC4: Integration test required** to verify resubscribe on archived member is rejected/queued.

---

### O8: C2 ∩ C4 — Member Hard Delete + Guide Resubscribe (Reset)

**Scenario**: Member hard-deleted (all subscriptions marked `unsubscribed_at`, todos hard-deleted). User somehow triggers guide resubscribe on hard-deleted member.

**Conflict**: C2 removes subscription and todos. C4 tries to purge and regenerate.

**Resolution Rule**:
```
C2 executes:
  → subscription.unsubscribed_at := now
  → Archived todos hard-deleted
  → Member document hard-deleted (no recovery path)

C4 cannot execute because:
  → subscription_id no longer exists (hard-deleted by C2)
  → C4 precondition check fails: subscription not found → error/no-op

Invariant: Hard-deleted members cannot trigger new cascades
```

**Evidence**: Policy #6 — hard delete is terminal (no recovery path).

**Risk Level**: 🟢 LOW — C2 is terminal; C4 precondition check prevents orphan operations.

---

### O9: C2 ∩ C5 — Member Hard Delete + Guide Resubscribe (Resume)

**Scenario**: Same as O8 — member hard-deleted, user attempts resubscribe (resume).

**Resolution**: Same as O8 — C5 precondition check fails, C5 does not execute.

**Risk Level**: 🟢 LOW — C2 terminal state prevents C5 execution.

---

### O10: C1 ∩ C5 — Member Soft Delete + Guide Resubscribe (Resume)

**Scenario**: Member soft-deleted (todos archived by C1), then guide resubscribed with resume (C5 restores).

**Conflict**: C1 archived todos. C5 restores from archived (should work). But member is soft-deleted.

**Resolution Rule**:
```
C1 executes:
  → Todos archived
  → Member soft-deleted (archived_at set, pending_purge_at = nil)

C5 executes (guide resubscribe resume):
  → C5 restores archived todos to previous_status
  → C5 attempts to generate backfill todos
  → BUT: member.archived_at ≠ nil → member is not active
  
Precondition check: member.archived_at = nil required before generating new todos

If member is still archived:
  → C5 restores existing todos (idempotent, safe)
  → C5 skips backfill generation (member not active)
  
If member is restored before C5:
  → C5 restores todos (member now active)
  → C5 generates backfill todos normally
```

**Evidence**: Policy #6 (INV 6.2) — member soft-delete is reversible. Restoration re-activates subscriptions.

**Risk Level**: 🟡 MEDIUM — Depends on **member active-status check** before generating backfill todos. **AC4: Integration test required** to verify C5 behavior when member is soft-deleted at generation time.

---

### O11: C1 ∩ C1 — Member Soft Delete Called Twice (Idempotency)

**Scenario**: Member soft-delete triggered twice (e.g., retry, network-deferred sync, or bug).

**Conflict**: C1 idempotent? `status := archived` is idempotent, but `archived_at` overwrite and `deletion_reason = nil` may collide.

**Resolution Rule**:
```
First C1:
  → todo.status := archived, pending_purge_at := nil, archived_at := now
  → member.archived_at := now, pending_purge_at := nil, deletion_reason := nil

Second C1 (retry):
  → todo.status := archived (already archived, idempotent)
  → pending_purge_at := nil (already nil, idempotent)
  → archived_at := now (overwrite with same/later timestamp, safe if LWW)
  → member similarly: idempotent per LWW

Invariant: C1 is idempotent (safe to retry)
```

**Evidence**: Policy #6 design uses immutable-after-field patterns. Activity Log captures both invocations.

**Risk Level**: 🟢 LOW — Idempotent by design (LWW ensures convergence).

---

### O12: C3 ∩ C3 — Guide Unsubscribe Called Twice

**Scenario**: Guide unsubscribe triggered twice (e.g., user taps "Unsubscribe" twice, or network retry).

**Conflict**: C3 idempotent?

**Resolution Rule**:
```
First C3:
  → subscription.unsubscribed_at := now
  → ∀ todo ∈ [subscription ∧ pending] → status := archived, pending_purge_at := nil

Second C3 (retry):
  → subscription.unsubscribed_at := now (overwrite with same/later, idempotent per LWW)
  → ∀ todo ∈ [subscription ∧ pending] → already archived (nothing to archive, idempotent)

Invariant: C3 is idempotent
```

**Evidence**: Policy #2 (INV 2.2) — archive operation is idempotent (status already archived).

**Risk Level**: 🟢 LOW — Idempotent by design.

---

### O13: C6 ∩ C1 — User Archive Todo + Member Soft Delete

**Scenario**: User archives a todo (C6), then member is soft-deleted (C1).

**Conflict**: C6 already set `status := archived`. C1 also tries to archive.

**Resolution Rule**:
```
C6 executes (user archives):
  → status := archived, pending_purge_at := nil, archived_at := now

C1 executes (member soft-delete):
  → ∀ todo ∈ [member] → status := archived (already archived by C6, idempotent)

Invariant: C1 is idempotent even if some todos already archived by C6
```

**Evidence**: Policy #3 (INV 3.1) — archive state is idempotent. Policy #6 (INV 6.4) — soft-delete cascade archives all todos regardless of prior state.

**Risk Level**: 🟢 LOW — Idempotent composition.

---

### O14: C6 ∩ C3 — User Archive Todo + Guide Unsubscribe

**Scenario**: User archives a todo (C6), then guide unsubscribe fires (C3).

**Conflict**: C6 already archived. C3 tries to archive pending todos (but this one is already archived).

**Resolution Rule**:
```
C6 executes:
  → status := archived

C3 executes:
  → Looks for pending todos in subscription
  → Finds this todo with status=archived (not pending), skips it

Invariant: C3 only archives pending todos; already-archived todos left alone (idempotent)
```

**Evidence**: Policy #3 (INV 3.1) — archive state immutable. Policy #2 (INV 2.2) — C3 archives pending todos only.

**Risk Level**: 🟢 LOW — Idempotent selection logic.

---

### O15: C4 ∩ C5 — Reset and Resume Cannot Co-Execute

**Scenario**: Same user triggers both reset and resume (race condition at resubscribe).

**Conflict**: C4 purges old todos; C5 restores them.

**Resolution Rule**: **UI/Logic Constraint** — Resubscribe dialog enforces single choice (mutual exclusion at application level, not cascade level).

```
Before cascades fire:
  → Dialog: "Reset (start fresh) OR Resume (continue)?" — single-select
  → Backend receives exactly one choice
  → Exactly one cascade (C4 or C5) queued and executed

If somehow both are queued:
  → Timestamp ordering in Activity Log determines which completed last (LWW)
  → If C4 last: purged state wins (old todos deleted)
  → If C5 last: restored state wins (old todos recovered)
  
Activity Log captures conflict, operator can investigate via snapshots
```

**Evidence**: Policy #2 (INV 2.3) — reset vs resume explicitly alternative.

**Risk Level**: 🟡 MEDIUM — Depends on **UI enforcement + Activity Log observability**. **AC4: Integration test required** to verify that concurrent reset/resume requests are serialized or rejected.

---

## Summary Table

| Overlap ID | Cascades | Risk Level | Key Invariant | AC4 Test Required |
|------------|----------|------------|---------------|-------------------|
| O1 | C1 ∩ C3 | 🟢 LOW | Idempotent archive | No |
| O2 | C2 ∩ C3 | 🟢 LOW | Subscription cleanup idempotent | **Yes** (snapshot timing) |
| O3 | C1 ∩ C2 | 🟢 LOW | Soft → Hard delete chain | No |
| O4 | C3 ∩ C4 | 🟡 MEDIUM | Reset purges old todos | **Yes** (boundary detection) |
| O5 | C3 ∩ C5 | 🟡 MEDIUM | Resume restores via Activity Log | **Yes** (Phase 1 snapshot) |
| O6 | C4 ∩ C5 | 🟢 N/A | UI mutual exclusion | No |
| O7 | C1 ∩ C4 | 🟡 MEDIUM | Active member check | **Yes** (member state guard) |
| O8 | C2 ∩ C4 | 🟢 LOW | Hard-delete terminal | No |
| O9 | C2 ∩ C5 | 🟢 LOW | Hard-delete terminal | No |
| O10 | C1 ∩ C5 | 🟡 MEDIUM | Active member check | **Yes** (member state guard) |
| O11 | C1 ∩ C1 | 🟢 LOW | Idempotent per LWW | No |
| O12 | C3 ∩ C3 | 🟢 LOW | Idempotent per LWW | No |
| O13 | C6 ∩ C1 | 🟢 LOW | Idempotent archive | No |
| O14 | C6 ∩ C3 | 🟢 LOW | Idempotent selection | No |
| O15 | C4 ∩ C5 | 🟡 MEDIUM | UI + Activity Log ordering | **Yes** (serialization guarantee) |

---

## AC4 Integration Test Candidates

**HIGH PRIORITY** (MEDIUM-risk overlaps requiring explicit test coverage):

1. **O2**: Member hard-delete + Guide unsubscribe (snapshot timing interaction)
2. **O4**: Guide unsubscribe + Resubscribe reset (old todo boundary detection)
3. **O5**: Guide unsubscribe + Resubscribe resume (Activity Log restoration correctness)
4. **O7**: Member soft-delete + Resubscribe reset (active member guard)
5. **O10**: Member soft-delete + Resubscribe resume (active member guard + backfill)
6. **O15**: Concurrent reset/resume at resubscribe (serialization + LWW ordering)

---

## Cascade-Scenario Cross-Reference

| Cascade | Triggered By Scenario | Frequency |
|---------|----------------------|-----------|
| C1 | M4, M5 | Monthly |
| C2 | M6, E5 | Monthly / Edge |
| C3 | W3, W4 | Weekly |
| C4 | W4.1, E9 | Weekly / Edge |
| C5 | W4.2 | Weekly |
| C6 | D3, M1 | Daily / Monthly |

---

## Next Steps (AC2c → AC3)

1. **AC2c Verification**: Review all overlaps against data-model-decisions.md §2.3 - §2.6 (resolution rules)
2. **AC3 Input**: Feed cascade + overlap catalog into Step 2 (Criticality Classification) — HIGH/CRITICAL scenarios will involve multiple cascades
3. **AC4 Preparation**: Extract 6 HIGH-priority overlaps as integration test skeletons (Step 6 gherkin output)
