> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Criticality Classification Matrix — Scenario Priority Analysis

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Classify 28 scenarios by frequency × impact to identify HIGH/CRITICAL candidates for Step 4 deep-dives. This is Step 2 of user-pattern-policy-validation.md.

**Methodology**:
- **Frequency** (axis 1): Daily, Weekly, Monthly, Edge Case
- **Impact** (axis 2 - max damage if policy violation occurs):
  - **CRITICAL** — Medical safety breach, data loss, or irreversible state corruption
  - **HIGH** — Subscription/member lifecycle broken, offline user blocked, sync cascade failure
  - **MEDIUM** — UX friction, partial data inconsistency, operator intervention required
  - **LOW** — UI polish issue, non-blocking warning, manual recovery available

---

## Classification Matrix

```
        Impact: LOW | MEDIUM | HIGH | CRITICAL
Freq:                                          
Daily   D1, D2, D3  | D5      | D4    | —
Weekly  W1, W2      | W3, W5  | W4    | —
Monthly M1, M2, M3  | M4, M5  | M6    | —
Edge    E1, E2, E3, | E4, E6, | E5    | E7, E8, E9
        E10, E11    | E12     |       |
```

---

## HIGH/CRITICAL Scenarios (Deep-Dive Candidates for Step 4)

### ⚠️ CRITICAL: E7 — 2-Device Conflict (Same Member, Concurrent Edits)

**Frequency**: Edge Case (Low occurrence, high damage potential)

**Precondition**:
- Same Member (me@family.com) logged in on 2 devices (iPhone, iPad)
- Device A: pending todo visible, network online
- Device B: same pending todo visible, network online
- Sync interval: 5s (normal)

**Action**:
1. Device A: User marks todo as done, taps submit
2. Device B: Simultaneously, user shifts same todo to tomorrow (reschedule)
3. Both requests hit Firestore within <100ms (both devices have good network)

**Expected Outcome**:
- **LWW (Last-Write-Wins) Policy**: Whichever write commits last (timestamp-based) determines final state
- Device B's reschedule should win OR Device A's done should win (deterministic per LWW)
- No data loss: Activity Log captures both operations
- User on Device A sees final state resolved (no stale view)

**Why CRITICAL**:
1. **Data Integrity Risk**: If timestamps not properly ordered, both writes could apply (done + rescheduled = inconsistent state)
2. **User Intent Risk**: User on Device A marked done (intent: task complete). If reschedule wins, user surprised ("I marked it done!").
3. **Sync Transparency Risk**: 5s sync means 5-10s of local divergence. User A may have already moved on (thinking done), then state reverts.

**Policy Relevance**:
- Policy #4 (Offline Sync): LWW + Optimistic Update conflict resolution
- Policy #3 (Todo Status Machine): Both done and pending→pending are legal transitions
- INV 9.4 (Min-Interval on Revert): If B's reschedule shifts past min-interval, INV 9.4 may block, leaving A's done stranded

**Cascades Involved**: None (single todo, no cascade)

**Criticality Score**: 9/10 — High-frequency user action, trust-breaking if resolved wrong.

---

### ⚠️ CRITICAL: E8 — Network-Cascade Failure (Member Delete + Guide Unsubscribe + Sync Offline)

**Frequency**: Edge Case (Low occurrence, high damage potential)

**Precondition**:
- Member archived (Member A, soft-delete initiated), 20 pending todos in 3 guides
- Cascade C1 queued: archive all 20 pending todos
- Sync state: Device offline for 15min (poor network)
- C1 partially applied: 10 todos archived locally, 10 still pending (incomplete cascade)

**Action**:
1. User goes online briefly (15s window)
2. Partial cascade syncs (10 archived todos synced up)
3. Network fails again before guide unsubscribe cascade (C3) syncs
4. 10 pending todos never reach cascade queue on device
5. User notices "still seeing old todos" after going online

**Expected Outcome**:
- **Completeness**: All 20 todos from C1 must be archived (no stragglers)
- **Idempotency**: If sync retries, C1 re-applies to already-archived todos (safe, no double-count)
- **Observability**: Activity Log captures partial + full cascade attempts

**Why CRITICAL**:
1. **Data Integrity Risk**: Partial cascade = inconsistent state (10 archived, 10 pending in same subscription)
2. **Cascading Failure**: If guide unsubscribe fires separately (C3), it may only archive the 10 pending todos, leaving the 10 archived-by-C1 todos orphaned
3. **User Surprise**: User unsubscribes but sees "old pending todos" still visible

**Policy Relevance**:
- Policy #1 (Archive Policy): Cascade must be atomic (all-or-nothing, or idempotent + resumable)
- Policy #6 (Member Lifecycle): Soft delete cascade must complete even under poor network
- O1 (Cascade Overlap C1 ∩ C3): If C1 incomplete when C3 fires, overlap resolution breaks

**Cascades Involved**: C1 (Member soft-delete), C3 (Guide unsubscribe)

**Criticality Score**: 9/10 — Network failures are common in mobile. Partial cascades are silent failure vectors.

---

### ⚠️ CRITICAL: E9 — 30-Day Archive Expiry + User Restore Race

**Frequency**: Edge Case (Scheduled by cloud function, 30-day window)

**Precondition**:
- Todo archived 29 days ago (pending_purge_at = nil, safe from 10s undo)
- Cloud function scheduled to check expiry every hour
- User has 1 hour left before hard-delete triggers
- User offline for 45min, then goes online (15min window before expiry)

**Action**:
1. Cloud function checks and sees: `archived_at + 30 days < now` → hard-delete queued
2. User comes online (15min window)
3. User tries to restore todo (pending → restore from archived)
4. Restore request and hard-delete request race in Firestore

**Expected Outcome**:
- **Deterministic Winner**: Either restore or hard-delete wins (LWW per timestamp)
- If hard-delete wins: Restore fails with "not found" (user sees error)
- If restore wins: Todo restored, hard-delete skipped

**Why CRITICAL**:
1. **Data Integrity Risk**: If both partially apply, todo could be restored AND deleted (ghostly state)
2. **Medical Safety Risk**: If restore loses race, medical-history todo is permanently deleted (may be needed for audit/compliance)
3. **User Surprise**: User didn't know 30-day window was expiring. Silent hard-delete without undo warning.

**Policy Relevance**:
- Policy #3 (Todo Status Machine): Transition archived → pending must be atomic
- INV 3.5, INV 3.6 (Archive Expiry): 10s undo + 30-day auto-purge windows must not overlap
- INV 3.2 (Restore to Original): Restore must recover full todo state, not partial

**Cascades Involved**: None (single todo restore vs auto-purge)

**Criticality Score**: 8/10 — 30-day window is rare, but data loss is catastrophic.

---

### 🔴 HIGH: E5 — Auth Account Deletion (Member Hard-Delete Cascade)

**Frequency**: Edge Case (User account deletion)

**Precondition**:
- User (Parent) deletes Firebase Auth account (e.g., "Delete Account" in settings)
- App has 2 members (Parent, Child) with 50 todos across 5 guides
- Network: online

**Action**:
1. User clicks "Delete Account" → Firebase Auth account deleted
2. App backend receives auth delete event (Cloud Function triggered)
3. Cloud Function initiates C2 (Member hard-delete) for all Member records linked to user

**Expected Outcome**:
- **Cascade Completeness**: C2 hard-deletes all members + todos + subscriptions
- **Activity Log Preservation**: All snapshots archived (outlive hard-deleted docs)
- **No Orphans**: No subscription, member, or todo left in system

**Why HIGH (Not CRITICAL)**:
1. **Data Integrity**: If C2 partially fails (some members deleted, others stranded), orphans accumulate
2. **Compliance Risk**: GDPR "right to be forgotten" — must fully delete user data
3. **Not Medical Safety**: No active medical rules at play (account already deleted)

**Policy Relevance**:
- Policy #6 (Member Lifecycle): Hard delete must cascade completely
- INV 6.3 (Cascades to Subscriptions): All subscriptions must be marked unsubscribed
- C2 Cascade: Must execute atomically

**Cascades Involved**: C2 (Member hard-delete) × N members

**Criticality Score**: 8/10 — Compliance-critical, but rare (user account deletion).

---

### 🔴 HIGH: D4 — Offline Todo Mark Done + 30s Sync Delay + Undo

**Frequency**: Daily (Common offline scenario)

**Precondition**:
- Parent marks todo as done while offline (no network)
- Optimistic update: Local UI shows done, todo moved out of today panel
- Sync queue: Write enqueued, waiting for network
- Parent changes mind within 15s (before sync happens) and taps undo

**Action**:
1. Parent marks done (offline) → optimistic update applied locally
2. Network still offline, sync waits 2-5s retry window
3. Parent taps undo button (done → pending)
4. Network comes online at same moment
5. Both "done" and "pending" writes rush toward Firestore

**Expected Outcome**:
- **LWW Winner**: Whichever write timestamp is later wins
- If "pending" (undo) arrives last: Todo restored to pending (correct)
- If "done" arrives last: Todo reverts to done (user confused, undo failed)
- **Idempotency**: Multiple undos don't corrupt state

**Why HIGH (Not CRITICAL)**:
1. **UX Risk**: If undo fails silently, user loses confidence in offline edits
2. **Not Medical Safety**: Simple mark-done, not a min-interval violation
3. **Not Data Loss**: Activity Log captures both writes, can be reviewed

**Policy Relevance**:
- Policy #3 (Todo Status Machine): INV 3.4 revert logic
- Policy #4 (Offline Sync): LWW conflict resolution, optimistic update + deferred sync

**Cascades Involved**: None (single todo)

**Criticality Score**: 7/10 — High frequency, moderate damage (UX confusion).

---

### 🔴 HIGH: W4 — Guide Resubscribe with Concurrent Edits (Reset vs Resume)

**Frequency**: Weekly (User reviews schedule, decides to reset/resume)

**Precondition**:
- Guide unsubscribed 2 days ago (C3: pending todos archived)
- Member has 5 archived pending todos
- User opening guide resubscribe dialog
- Network: online

**Action**:
1. User sees dialog: "Reset (start fresh) OR Resume (continue)?"
2. User takes 5s to decide
3. Meanwhile, background sync detects guide has new version (bump from v1 → v2)
4. Simultaneously with user choice, guide version check returns new version

**Expected Outcome**:
- **Version Handling**: Resubscribe uses latest guide version (v2), not old (v1)
- If reset: Generate new todos from v2, discard archived from v1
- If resume: Restore archived from v1, backfill gaps from v2
- No double-generation or lost todos

**Why HIGH**:
1. **Complexity**: Reset vs Resume with version mismatch is tricky state machine
2. **Data Consistency**: If version change not detected, user may restore v1 todos while generating v2 todos (duplicate or conflicting baseline)
3. **Not CRITICAL**: No medical safety risk (can be corrected by user)

**Policy Relevance**:
- Policy #2 (Guide Subscription Lifecycle): INV 2.3 (reset vs resume)
- C4 (Resubscribe Reset), C5 (Resubscribe Resume): Version-aware generation
- O4, O5 (Cascade Overlaps): Reset + version bump, Resume + version bump

**Cascades Involved**: C4 or C5 (depending on choice), with version detection

**Criticality Score**: 7/10 — Weekly frequency, state machine complexity.

---

### 🟡 MEDIUM: W3 — Guide Unsubscribe with Pending Min-Interval Violations

**Frequency**: Weekly (User reviews guides, unsubscribes)

**Precondition**:
- Guide: "Vaccine Schedule" with todos spaced 4-week intervals
- Current pending todos: Vaccine A (done), Vaccine B (pending, due in 2 days)
- Min-interval rule: B must be ≥4 weeks after A
- User clicks "Unsubscribe" while B is still pending (violating rule)

**Action**:
1. User clicks "Unsubscribe Guide"
2. C3 triggers: Archive all pending todos (including Vaccine B, which violates min-interval)

**Expected Outcome**:
- **Archive Allowed**: Unsubscribe archives even if pending todo violates min-interval (archive = removal from schedule, so violation is moot)
- **Activity Log**: Captures unsubscribe + archive with violation note
- **Resubscribe Safety**: If user resumes later, system must either re-check or warn user

**Why MEDIUM (Not HIGH)**:
1. **Medical Safety Not Breached**: Archive = removal from schedule, so violation is nullified
2. **Resubscribe Risk**: If user resumes and old todo is restored, min-interval violation resurfaces (must re-validate on resume)
3. **Operator Visibility**: Activity Log captures violation for audit

**Policy Relevance**:
- Policy #9 (Min-Interval Validation): INV 9.5 (subscription-scoped)
- INV 9.4 (Dialog on Revert): But archive ≠ revert, so dialog not needed
- Policy #2 (Unsubscribe): C3 archives regardless of constraint violations

**Cascades Involved**: C3 (Guide Unsubscribe)

**Criticality Score**: 5/10 — Weekly frequency, but archive nullifies medical risk.

---

### 🟡 MEDIUM: M6 — Member Hard-Delete with Pending Undo Window

**Frequency**: Monthly (Family member leaves, account deleted)

**Precondition**:
- Member soft-deleted 5 days ago (in 30-day grace period)
- Member has 15 todos (some archived by C1, some still pending)
- Parent initiates hard-delete (clicks "Permanently Delete")
- 10s undo window active for hard-delete confirmation

**Action**:
1. Parent clicks "Delete Member (Permanent)"
2. Confirmation dialog: "You have 10 seconds to undo"
3. Parent changes mind after 3s, taps Undo
4. C2 hard-delete was queued but not yet committed

**Expected Outcome**:
- **Undo Success**: Member restored to archived state (pending_purge_at := nil again)
- **Cascade Rollback**: Todos and subscriptions restored (if cascaded)
- **Activity Log**: Captures both hard-delete + undo

**Why MEDIUM (Not HIGH)**:
1. **Data Integrity**: If undo fails, member is permanently deleted (no recovery)
2. **Not CRITICAL**: 10s undo is explicit and visible (user aware)
3. **Not Medical Safety**: No active medical rules after member deletion

**Policy Relevance**:
- Policy #6 (Member Lifecycle): INV 6.1 (archive paths), INV 6.2 (soft delete reversible)
- INV 3.5 (10s Undo Window): Applies to todos, also applies to member hard-delete
- C2 Cascade: Must support rollback within undo window

**Cascades Involved**: C2 (Member hard-delete) with rollback

**Criticality Score**: 6/10 — Monthly frequency, explicit undo window.

---

## Frequency × Impact Summary

| Criticality | Count | Scenarios | Avg Frequency | Risk Pattern |
|-------------|-------|-----------|---------------|--------------|
| **CRITICAL** | 3 | E7, E8, E9 | Edge Case | Concurrent ops, partial cascades, race conditions |
| **HIGH** | 3 | E5, D4, W4 | Daily–Weekly–Edge | Cascade completeness, offline sync, version mismatch |
| **MEDIUM** | 8 | D5, W3, W5, M4, M5, M6, E4, E6, E12 | Daily–Monthly | UX friction, min-interval with archive, soft-delete grace |
| **LOW** | 14 | D1, D2, D3, W1, W2, M1, M2, M3, E1, E2, E3, E10, E11, E12 | Daily–Monthly | Happy path, basic operations, no conflicts |

---

## Step 4 Deep-Dive Candidates (6 CRITICAL + HIGH)

**MUST deep-dive** (Step 4 will produce 5-7 analyses, ~1 page each):

1. **E7** — 2-Device Conflict (LWW + User Intent)
2. **E8** — Network-Cascade Failure (Partial cascade + offline)
3. **E9** — 30-Day Archive Expiry Race (Auto-purge + user restore)
4. **E5** — Auth Account Deletion (Cascade completeness)
5. **D4** — Offline Undo + Concurrent Sync (Optimistic update conflict)
6. **W4** — Resubscribe Reset/Resume + Version Mismatch (State machine complexity)

**Optional 7th** (if time):
- **W3** — Unsubscribe with Min-Interval Violation (Archive nullification)

---

## Next Steps

1. **Step 3**: Coverage Matrix (policies × scenarios, policies × invariants, policies × cascades)
2. **Step 4**: Deep-dives on E7, E8, E9, E5, D4, W4 (6 focused analyses, 5-dimension validation each)
3. **Step 5**: Gaps & Recommendations (root cause, severity, next steps)
4. **Step 6**: Integration Test Scenarios (gherkin format, covering gaps + overlaps)
