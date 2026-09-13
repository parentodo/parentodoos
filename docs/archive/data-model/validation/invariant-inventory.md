> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Invariant Inventory — State-Machine Policies

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Enumerate all legal states, transitions, and invariants for the 5 state-machine policies. This is Step 0 of user-pattern-policy-validation.md.

---

## Policy #3: Todo Status Machine (§2.2, §2.3)

### States (4)
```
pending   — Active task, in schedule
done      — Completed, immutable
skipped   — Skipped, immutable
archived  — Stored, can be restored (pending_purge_at=nil) or purged (pending_purge_at=now)
```

### Legal Transitions

| From | To | Condition | Trigger | Notes |
|------|-----|-----------|---------|-------|
| pending | done | Always | User marks complete | Min-interval not retroactively checked (done = past, immutable) |
| pending | skipped | Always | User marks skip | Same as done (immutable after) |
| pending | archived | Always | User archive / Member archive dialog / Guide unsubscribe | Path A/B/C (§2.5 Archive) |
| done | pending | Min-interval revert only | User undoes completion | Triggers min-interval check + dialog if violated (§2.3 M8) |
| skipped | archived | Always | User archive | Same rule as pending→archived |
| archived (pending_purge_at=nil) | pending | Always | User restore | Original status restored from previous_status field |
| archived (pending_purge_at=nil) | done | Always | User restore | Original status restored from previous_status field |
| archived (pending_purge_at=nil) | skipped | Always | User restore | Original status restored from previous_status field |
| archived (pending_purge_at=nil) | archived (pending_purge_at=now) | Always | User "permanent delete" + confirm | Triggers 10s Undo window |
| archived (pending_purge_at=now) | archived (pending_purge_at=nil) | Within 10s | User Undo | Reverts to archived (pending_purge_at=nil) |
| archived (pending_purge_at=now) | [hard delete] | After 10s | Cloud Function | No further transitions possible |
| archived (pending_purge_at=nil) | [hard delete] | After 30 days | Cloud Function | Auto-purge without Undo |

### Invariants (6)

**INV 3.1 — Done/Skipped Immutability**
```
Status ∈ {done, skipped} ⟹ [status is immutable except done→pending revert in 2.3 M8]
```
Justification: Past records (completed/skipped) should not change state retroactively

**INV 3.2 — Archived Restore to Original State**
```
status = archived ⟹ [previous_status ∈ {pending, done, skipped}]
restore() ⟹ [status := previous_status, archived_at := nil, pending_purge_at := nil]
```
Justification: Archived state is transient; restore reconstructs the pre-archived state

**INV 3.3 — Shift Intent Preservation on Baseline Recalc**
```
shift_intent ∈ {.none, .relativeOffset(Δ), .pinned} (immutable carriers)
On anchor change:
  - .none ⟹ baseline := newAnchor
  - .relativeOffset(Δ) ⟹ baseline := newAnchor + Δ
  - .pinned(date) ⟹ baseline unchanged (absolute date immutable)
```
Justification: User's shift intent should persist across anchor changes

**INV 3.4 — Min-Interval Validation Split Logic**
```
On pending → done: min_interval NOT checked
On done → pending (revert): min_interval checked ⟹ {hard block if chain shift, dialog if revert}
On pending shift (chain): min_interval checked ⟹ hard block if violated
```
Justification: Chain shift = intentional (hard block), Revert = side-effect (dialog + badge)

**INV 3.5 — Pending Purge Window (10s Undo)**
```
archived ∧ pending_purge_at ≠ nil ⟹ [hard delete must NOT occur until pending_purge_at + 10s]
```
Justification: User should have 10s to reconsider permanent delete

**INV 3.6 — Auto-Purge After 30 Days (No Undo)**
```
archived ∧ pending_purge_at = nil ∧ [archived_at + 30 days < now] ⟹ hard delete
```
Justification: Archived items left untouched for 30 days should be auto-cleaned

---

## Policy #2: Guide Subscription Lifecycle (§2.6)

### States (3)
```
active           — User subscribed, todos being generated
unsubscribed     — User clicked unsubscribe
resubscribed     — User resubscribed (reset or resume branch)
```

### Invariants (3)

**INV 2.1 — Deterministic Subscription ID**
```
subscription_id := "${guide_id}__${member_id}"
subscription_id is immutable across all lifecycle transitions
```
Justification: Subscription identity should not change; enables consistent querying

**INV 2.2 — Pending Todo Auto-Archive on Unsubscribe (Path C)**
```
On unsubscribe:
  ∀ todo ∈ [subscription_id ∧ status = pending] ⟹ archive
```
Justification: User unsubs = pending todos can't be scheduled anymore; auto-cleanup with user awareness

**INV 2.3 — Reset vs Resume Persistence**
```
Reset path: pending todos purged, new todos created
Resume path: pending todos restored from archived
```
Justification: User choice determines whether to start fresh or continue

---

## Policy #6: Member Lifecycle — Soft Delete → Hard Delete (§2.5)

### States (3)
```
active     — Member visible, todos active
archived   — Member soft-deleted (30-day grace period)
hard-deleted — Member document removed, cascades complete
```

### Invariants (5)

**INV 6.1 — Archive Cascade Paths (Only 3 Permitted)**
```
Archive can only occur via:
  (A) User directly archive todo
  (B) Member archive + user dialog "archive todos too?"
  (C) Guide unsubscribe → pending todos auto-archive
System MUST NOT auto-archive without explicit user intent or dialog
```
Justification: User surprise avoided; "archive = user-aware action" principle

**INV 6.2 — Member Soft Delete Preserves Subscription**
```
On Member archived: subscription_id unchanged, subscription recoverable
On Member restored: subscription.unsubscribed_at intact
```
Justification: Member can be restored → subscriptions should be restorable too

**INV 6.3 — Member Hard Delete Cascades to Subscriptions**
```
On Member hard delete:
  ∀ subscription ∈ [member_id] ⟹ subscription.unsubscribed_at := now
```
Justification: Orphan subscriptions must be cleaned up

**INV 6.4 — Todos Archive/Hard-Delete Coupling**
```
On Member archived: ∀ todo ∈ [member_id] ⟹ status := archived, pending_purge_at := nil
On Member hard delete: ∀ todo ∈ [member_id ∧ archived] ⟹ hard delete
```
Justification: Soft delete = todos suspended (recoverable), hard delete = permanent

**INV 6.5 — deletion_reason Lifecycle**
```
On Member archived: deletion_reason := nil
On Member hard delete: deletion_reason ∈ {selfLeft, removedByOther, accountDeleted}
On Member restored: deletion_reason := nil
```
Justification: Reason is only meaningful at hard delete

---

## Policy #9: Min-Interval Validation (§2.3, §2.3 M8)

### Invariants (5)

**INV 9.1 — Rule-Based Todos Only**
```
∀ todo ∈ min_interval_check: schedule_rule ≠ nil
Custom todos (schedule_rule = nil) EXCLUDED from min-interval scope
```
Justification: Medical safety rules are rule-to-rule, not rule-to-custom

**INV 9.2 — Sort Order Immutable in Phase 1**
```
Phase 1: Rule-based todo.sort_order is read-only
Custom todo.sort_order is mutable
Min-interval always evaluated against final sort_order
```
Justification: Locking rule order prevents accidental min-interval violations

**INV 9.3 — Hard Block on Chain Shift**
```
On user chain shift:
  If min_interval violated: hard block + "possible min date" suggestion
```
Justification: User deliberately pushing → medical safety explicit block

**INV 9.4 — Dialog on Done→Pending Revert**
```
On user revert (done → pending):
  If min_interval violated:
    → Confirm dialog (not hard block)
    → Badge on todo
    → User can proceed
```
Justification: Revert is "completing undo"; violation is side-effect

**INV 9.5 — Scope Limited to Subscription**
```
min_interval_from_previous only checks todos within same subscription_id
Different guides, different members' subscriptions excluded
```
Justification: Medical rules are guide-specific

---

## Policy #7: Subscription Deterministic ID Stability (§2.5)

**INV 7.1 — Deterministic ID Immutability**
```
subscription_id := "${guide_id}__${member_id}"
subscription_id NEVER changes across any lifecycle transition
```
Justification: Subscription identity is the anchor for all todo queries

---

## Summary

| Policy | Invariants | Critical Count |
|--------|---|---|
| #3 (Todo Status) | 6 | 2 (INV 3.4, 3.5) |
| #2 (Subscription Lifecycle) | 3 | 1 (INV 2.2) |
| #6 (Member Lifecycle) | 5 | 2 (INV 6.1, 6.3) |
| #9 (Min-Interval) | 5 | 2 (INV 9.3, 9.4) |
| #7 (Subscription ID) | 1 | 1 (INV 7.1) |
| **TOTAL** | **20** | **8** |

---

## Next Steps (AC2b)

- Cross-reference each invariant to scenarios in Step 1
- Confirm Step 6 gherkin tests cover the invariant
- Feed into Step 1.5 Cascade Catalog for invariant-cascade interactions
