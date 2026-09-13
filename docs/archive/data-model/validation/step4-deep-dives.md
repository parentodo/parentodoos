> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Step 4: Deep-Dives — 5-Dimension Validation of CRITICAL+HIGH Scenarios

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Validate 6 CRITICAL+HIGH scenarios across 5 dimensions (Medical Safety, Data Integrity, User Intent, UX Continuity, Temporal Correctness). Each scenario: ~1 page, includes current policy coverage assessment + remediation.

---

## Deep-Dive Methodology

For each scenario, evaluate:

1. **Medical Safety** — Does the scenario violate vaccine min-interval rules, medication schedules, or medical safety constraints?
2. **Data Integrity** — Can the scenario cause data loss, orphans, inconsistency, or state corruption?
3. **User Intent** — Does the scenario preserve user's explicit choice (e.g., "I marked it done")?
4. **UX Continuity** — Is the scenario transparent to the user? Does offline/sync behavior surprise them?
5. **Temporal Correctness** — Are operations ordered correctly? Is replay idempotent? Do clocks skew cause issues?

**Verdict**: PASS (policy sufficient) / REMEDIATE (policy gap, requires fix) / MONITOR (policy adequate, add test).

---

# E7: 2-Device Conflict (Same Member, Concurrent Edits)

**Severity**: 🔴 CRITICAL  
**Frequency**: Edge Case (low occurrence, high damage)  
**Scenario Summary**: User marks todo done on iPhone, simultaneously reschedules on iPad. Both writes rush to Firestore within <100ms.

---

## Dimension 1: Medical Safety
**Assessment**: ✅ NO MEDICAL RISK  
- Both "done" and "pending→pending (rescheduled)" are legal status transitions
- Neither violates min-interval (done is immutable, reschedule is deferred)
- **Verdict**: PASS — Medical safety not at risk

---

## Dimension 2: Data Integrity
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync, LWW) + Policy #5 (Activity Log)

**Risk Analysis**:
- LWW (Last-Write-Wins) ensures one write deterministically wins based on timestamp
- But what if both writes carry same timestamp (clock skew)? → Firestore ServerTimestamp mitigates (server-assigned)
- Activity Log captures both writes → can audit which won
- **Issue**: UI on Device A shows "done" (optimistic), Device B shows "rescheduled". Until sync (5s), user on Device A believes task is complete. If Device B's reschedule wins, Device A's screen reverts (surprise).

**Policy Gaps**:
- ❌ Policy #4 doesn't specify UX behavior on LWW revert (does device A get UI update? Alert?)
- ❌ Policy #5 (Activity Log) is silent on "user-notification" for LWW overwrites

**Verdict**: ⚠️ REMEDIATE

---

## Dimension 3: User Intent
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #3 (Todo Status Machine) + Policy #5 (Activity Log)

**Risk Analysis**:
- User A's explicit intent: "Mark this task done — I'm removing it from my todo list"
- If Device B's reschedule wins: User A's intent is silently negated (task resurrects from "done" back to "pending")
- User A is unaware of simultaneous edit on Device B → trust broken

**Intent Preservation Requirement**:
- **Option 1**: Both writes merge (conflict resolution) — but "done" and "pending" can't merge
- **Option 2**: Explicit winner (LWW, deterministic) — but UI must reflect winner, not loser
- **Option 3**: Defer to user (conflict dialog) — "Two edits happened simultaneously; which do you want?"

**Current Implementation**: Appears to be Option 2 (LWW), but Device A's UI doesn't update on sync revert.

**Policy Gaps**:
- ❌ Policy #3 (Status Machine) defines legal transitions but not conflict resolution UI
- ❌ Policy #4 (LWW) documents ordering but not "sync revert notification"

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 4: UX Continuity
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync)

**Risk Analysis**:
- Device A optimistic update: User marks done → UI removes from today panel immediately
- Device A user moves on (thinks task is done, forgotten)
- 5 seconds later (after Device B wins): Device A's sync fetches final state (pending + rescheduled)
- UI reverts: todo reappears in today panel with new date
- User: "Wait, I marked this done. Why is it back?" → Confidence erodes

**UX Pattern Issue**:
- Modern apps (Apple Reminders, Google Tasks) handle this via:
  - Conflict resolution UI: "You made 2 edits on different devices. Choose: Done OR Reschedule?"
  - OR: Transparent merging (cloud logic decides both apply)
  - OR: Prioritize most-recent device edits (sticky device affinity)
- ParenTodo currently has no conflict UI

**Policy Gaps**:
- ❌ Policy #4 silent on "conflict resolution UX"
- ❌ No mechanism to detect that user is on Device A; no device affinity logic

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 5: Temporal Correctness
**Assessment**: ✅ PASS (with caveats)  
**Current Policy Coverage**: Policy #4 (LWW + ServerTimestamp)

**Temporal Analysis**:
- Both writes use Firestore ServerTimestamp → server-assigned, monotonic, no client-clock skew
- LWW: `timestamp_A < timestamp_B` → B's write deterministically wins
- Ordering captured in Activity Log with timestamps → replay-safe
- **Caveat**: If 2 writes arrive exactly same millisecond, Firestore's tie-breaker is implementation-dependent (may be random)

**Idempotency Check**:
- If both writes retry: LWW winner remains consistent (idempotent per timestamp)
- ✅ Temporal correctness holds

**Verdict**: PASS (but document tie-breaker behavior)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #3 (Status Machine) | Defines legal transitions, silent on conflict resolution | ⚠️ Partial |
| #4 (Offline Sync) | LWW ensures deterministic order, silent on UX revert | ⚠️ Partial |
| #5 (Activity Log) | Captures both writes, no notification trigger | ⚠️ Partial |

---

## Remediation Steps (Priority: HIGH)

1. **Policy #4 Enhancement**: Document "LWW Conflict UI Behavior"
   - When sync fetches final state differing from optimistic, display alert: "Another edit on [Device Name] took priority. Final state: [state]. Undo available for 10s?"
   - Implement device affinity: Track `last_edited_device` on todo; if revert is from non-editing device, notify

2. **UX Addition**: Conflict Resolution Dialog
   - Detect simultaneous edits (timestamps within <1s of each other)
   - Present to user: "Which version: Done / Rescheduled to [date]?"
   - Honor user's choice as tie-breaker

3. **Activity Log Enhancement** (#5):
   - Add `conflict_resolved_by` field (device, user_dialog, or LWW)
   - Enables operator to audit conflict resolution

4. **Testing** (AC4):
   - Scenario: Mark done on iPhone, reschedule on iPad simultaneously
   - Assert: Final state is deterministic (one wins)
   - Assert: Device A receives sync revert notification
   - Assert: Activity Log captures both writes + resolution method

**Verdict**: 🟡 MONITOR + REMEDIATE (Medium-term: add conflict UI; Short-term: ensure Activity Log + LWW works correctly)

---

---

# E8: Network-Cascade Failure (Member Delete + Guide Unsubscribe + Sync Offline)

**Severity**: 🔴 CRITICAL  
**Frequency**: Edge Case (low occurrence, high damage)  
**Scenario Summary**: Member soft-deleted (triggers C1 cascade to archive 20 todos), but sync goes offline after archiving 10/20 todos. C3 (unsubscribe) fires separately, only finding 10 pending todos left.

---

## Dimension 1: Medical Safety
**Assessment**: ✅ NO MEDICAL RISK  
- Archive status (done, pending, archived) doesn't affect min-interval enforcement
- All todos are archived (immutable), so no medication schedule can be broken
- **Verdict**: PASS

---

## Dimension 2: Data Integrity
**Assessment**: 🔴 CRITICAL RISK  
**Current Policy Coverage**: Policy #1 (Archive Policy, 3 paths) + Policy #6 (Member Lifecycle)

**Risk Analysis**:
- C1 (Member soft-delete) must archive **all** pending todos atomically or with resumability
- If only 10/20 archived before sync breaks:
  - 10 todos: `status = archived, pending_purge_at = nil` (safe, recoverable)
  - 10 todos: `status = pending` (orphaned, no clear owner — member is archived)
- When C3 (Guide unsubscribe) fires:
  - Finds 10 pending todos → archives them
  - Misses 10 already-archived todos (already processed)
  - Result: Inconsistent cascade execution (partial + separate = fragmented)

**Cascade Composition Issue** (O1 overlap):
- C1 and C3 both operate on same subscription
- If C1 incomplete, C3 can fire independently, leaving todos in mixed states
- No rollback mechanism if cascade interrupted

**Policy Gaps**:
- ❌ Policy #6 (Member Soft Delete) doesn't specify "cascade atomicity" or "resume on network recovery"
- ❌ Policy #1 (Archive Policy) silent on "cascades must be resumable"
- ❌ C1 cascade lacks idempotency check on network retry

**Verdict**: 🔴 REMEDIATE (Critical)

---

## Dimension 3: User Intent
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #1 (Archive Path B: Member dialog confirms)

**Risk Analysis**:
- User initiated Member archive → explicit intent: "Remove this member and their todos"
- Partial cascade undermines intent: "I thought all todos were archived, but system left some pending?"
- User unaware that cascade is incomplete

**Intent Preservation**:
- System should either:
  - Complete cascade atomically (before returning to user), OR
  - Resume cascade on next network connection (transparent), OR
  - Inform user "Cascade incomplete, will resume on next sync"

**Policy Gaps**:
- ❌ Policy #6 silent on "partial cascade notifications"

**Verdict**: ⚠️ REMEDIATE (Medium priority)

---

## Dimension 4: UX Continuity
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync) + Activity Log

**Risk Analysis**:
- User archives member → app shows "Member archived" dialog
- User sees "Todos will be archived when device syncs"
- Device goes offline → 15min later, goes online briefly
- Partial sync (10/20 todos archived)
- Device goes offline again
- User is left in limbo: "Are my todos archived or not?"
- No clear indication that cascade is incomplete or will resume

**UX Pattern Issue**:
- No "Cascade Status" indicator (e.g., "Archiving 20 todos... 10/20 done, will resume on next sync")
- No "Resume Cascade" button if sync stalls

**Policy Gaps**:
- ❌ Policy #4 (Offline Sync) silent on "cascade progress indicator"
- ❌ No explicit "resumable cascade" behavior documented

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 5: Temporal Correctness
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync + Optimistic Update) + Activity Log

**Temporal Analysis**:
- C1 initiated at `t=0` (user archives member)
- Todos 1-10 archived locally at `t=0`, synced at `t=5s`
- Network offline at `t=5.5s` (after 10 synced, before 10-20 synced)
- C3 (Guide unsubscribe) initiated at `t=15s` (user unsubscribes)
- C3 queries pending todos: Finds todos 11-20 only (10-1 already synced as archived)
- Todos 11-20 archived by C3 at `t=15.5s`
- Network back online at `t=20s`
- Sync queue: Todos 11-20 (already archived by C3) + Todos 1-10 (cascade C1 remainder)
- **Conflict**: Todos 11-20 archived twice (once by C1 locally, once by C3)

**Idempotency Check**:
- Archiving already-archived todo is idempotent (✅)
- But ordering is non-deterministic: C3 may fire before C1's remainder syncs
- Activity Log captures both C1 and C3, but causal order may be ambiguous

**Issue**: C1 cascade should be atomic or resumable; partial execution breaks composition with C3.

**Verdict**: 🔴 REMEDIATE (Critical)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #1 (Archive Policy) | Specifies 3 paths, silent on atomic cascade | ⚠️ Partial |
| #4 (Offline Sync) | LWW + optimistic, silent on cascade resumability | ⚠️ Partial |
| #5 (Activity Log) | Captures events, silent on causal ordering under partial cascades | ⚠️ Partial |
| #6 (Member Lifecycle) | Defines soft delete, silent on atomic/resumable cascade | ⚠️ Partial |

---

## Remediation Steps (Priority: CRITICAL)

1. **Cascade Atomicity or Resumability** (Policy #6 Enhancement):
   - Option A: Make cascades atomic (all-or-nothing within timeout)
   - Option B: Make cascades resumable (local queue, sync on next network connection)
   - Recommendation: Option B (offline-first design, aligns with Phase 1 Activity Log)

2. **Cascade Resume Queue**:
   - Track "pending cascade operations" in local database
   - On network recovery, resume cascades in timestamp order
   - Add `cascade_id` to Activity Log to deduplicate re-applications

3. **User Notification**:
   - Display "Cascade in progress" banner during member archive
   - Show "Cascade complete" when sync finishes
   - Allow user to see cascade progress or manually trigger sync

4. **Cascade Composition Safety** (O1, O8 overlaps):
   - Document that C1 and C3 may execute independently; idempotent overlap is safe
   - Ensure Activity Log ordering prevents double-processing

5. **Testing** (AC4):
   - Scenario: Soft-delete member (20 todos) → sync 10, go offline → go online after C3 fires
   - Assert: All 20 todos eventually archived (idempotent)
   - Assert: Activity Log captures C1 + C3 in correct order
   - Assert: User sees "Cascade complete" notification

**Verdict**: 🔴 CRITICAL (Must remediate: either atomic cascades or resumable cascades + progress indicator)

---

---

# E9: 30-Day Archive Expiry + User Restore Race

**Severity**: 🔴 CRITICAL  
**Frequency**: Edge Case (30-day window, scheduled auto-purge)  
**Scenario Summary**: Todo archived 29d ago. Cloud function schedules hard-delete. User comes online with 15min left and tries to restore. Both operations race.

---

## Dimension 1: Medical Safety
**Assessment**: 🔴 CRITICAL RISK  
**Current Policy Coverage**: Policy #3 (Status Machine)

**Risk Analysis**:
- Archived todo may contain medical history (e.g., "Vaccine A administered 2d ago")
- 30-day auto-purge deletes without user undo (unlike 10s undo for user-initiated delete)
- If restore loses race: Medical record is permanently deleted (audit trail compromised)
- Compliance risk: HIPAA/local regulations may require longer retention for medical records

**Policy Gaps**:
- ❌ Policy #3 (INV 3.6, auto-purge) doesn't distinguish between "medical todos" and "routine todos"
- ❌ INV 3.6 assumes 30 days is sufficient grace period, but doesn't account for offline users

**Verdict**: 🔴 REMEDIATE (Critical)

---

## Dimension 2: Data Integrity
**Assessment**: 🔴 CRITICAL RISK  
**Current Policy Coverage**: Policy #3 (Status Machine: INV 3.5, 3.6) + Policy #5 (Activity Log)

**Risk Analysis**:
- Cloud function: `IF archived_at + 30d < now THEN hard_delete(todo)`
- User: `restore(todo_id)` from Device
- Race condition:
  - **If hard-delete wins**: `restore()` gets "document not found" (user sees error)
  - **If restore wins**: Todo restored, hard-delete skipped (user keeps todo)
  - **If both partially apply**: ⚠️ Firestore's atomic writes prevent this (transaction safety)

**Atomic Transaction Safety**:
- Firestore transactions are atomic → both or neither apply, not partial
- BUT: Cloud function (scheduled) and user request (online) may not use same transaction
- If user's `restore()` reaches server after cloud function's `hard_delete()` starts:
  - Hard-delete completes and commits
  - User's restore fails with "not found" (safe, no ghost state)

**Data Loss**:
- Activity Log snapshot captures pre-delete state → can recover data (but not automatically)
- Manual intervention required to restore from Activity Log

**Policy Gaps**:
- ❌ Policy #3 (INV 3.6) silent on "restore vs auto-delete race handling"
- ❌ Policy #5 (Activity Log) silent on "automatic recovery from snapshot"

**Verdict**: ⚠️ MONITOR (Firestore transactions ensure no ghost state, but data loss risk remains)

---

## Dimension 3: User Intent
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #3 (Status Machine: Restore Intent) + Policy #5 (Activity Log)

**Risk Analysis**:
- User intent: "I want to restore this archived todo"
- User's intent is explicit (conscious action)
- System's intent (auto-purge): "Delete archived todos older than 30 days" (passive, background)
- User is unaware of 30-day expiry window (silent, no notification)

**Intent Conflict**:
- If hard-delete wins: User's explicit restore is silently denied (no error shown? or error without explanation?)
- User doesn't understand why restore failed
- "I tried to restore my todo and the app said 'not found'. Did I lose it?"

**User Expectation**:
- Users expect "archived" to mean "recoverable for a while"
- 30 days is long, but not infinite; after 30 days, users may forget they archived something
- System should warn user when approaching 30-day expiry

**Policy Gaps**:
- ❌ Policy #3 (INV 3.6) silent on "notification before auto-purge"
- ❌ No "archive age indicator" (e.g., "Archived 29 days ago; will be deleted in 1 day")

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 4: UX Continuity
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #3 + UI (not explicitly documented)

**Risk Analysis**:
- User sees archived todo in "Archive" section
- No expiry countdown visible (user doesn't know 30-day window exists)
- After 30 days: Todo silently disappears from archive (or hard-deletes during sync)
- User: "Where did my archived todo go? I was going to restore it later!"

**UX Pattern Issue**:
- Apple Reminders: Deleted items stay in Trash for 30 days with countdown (visible)
- Google Tasks: Archived tasks have no auto-purge (explicit user action required)
- ParenTodo: Auto-purge without user-visible countdown

**Policy Gaps**:
- ❌ Policy #3 (INV 3.6) silent on "user-facing expiry indicator"
- ❌ No "Expiry Warning" notification at day 28 or day 29

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 5: Temporal Correctness
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync: ServerTimestamp)

**Temporal Analysis**:
- Cloud function: Checks `archived_at + 30d < now` at scheduled time (hourly)
- User's restore: Client-side timestamp when clicked (device local time)
- **Clock Skew Risk**:
  - If server clock ahead of device clock by >30 days: Auto-purge triggers early
  - If device clock way behind: 30-day window seems longer on device
  - ServerTimestamp (server-assigned) mitigates, but delete timestamp depends on Cloud Function's `now`

**Idempotency Check**:
- If hard-delete retries: Already deleted, idempotent (no ghost state)
- If restore retries after hard-delete: Still "not found", idempotent (but fails user's intent)

**Issue**: Temporal ordering is deterministic (Firestore transactions), but user is unaware of 30-day deadline.

**Verdict**: PASS (transactions ensure no corruption, but UX lacks deadline visibility)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #3 (Status Machine) | Defines 30-day auto-purge, silent on race + notification | ⚠️ Partial |
| #4 (Offline Sync) | ServerTimestamp ensures temporal correctness, silent on deadline visibility | ⚠️ Partial |
| #5 (Activity Log) | Snapshots preserve pre-delete state, no auto-recovery | ⚠️ Partial |

---

## Remediation Steps (Priority: CRITICAL)

1. **Archive Age Indicator** (UI):
   - Display "Archived X days ago" on todo card
   - Change color at day 25+ (amber warning) and day 29+ (red critical)

2. **Pre-Purge Notification** (Policy #3 Enhancement):
   - At day 27: Send push notification "Todo [name] will be permanently deleted in 3 days"
   - Offer quick "Restore Now" or "Keep in Archive" actions

3. **Cloud Function Logic** (Policy #3, INV 3.6):
   - Check if todo is medical-related (has `medical_category` field)
   - For medical todos: Extend retention to 90 days or indefinite (configurable per guide)
   - Log all auto-purges to audit trail (Activity Log)

4. **Restore-Delete Race Handling** (Policy #3):
   - Add user-friendly error message: "This todo was already deleted. Undo not possible. You can restore from Activity Log if needed."
   - Provide link to Activity Log snapshot for manual recovery

5. **Testing** (AC4):
   - Scenario: Archive todo, wait 29.9 days, come online, try to restore
   - Assert: User sees warning "X days until purge" before 30 days elapsed
   - Assert: Restore succeeds if initiated before 30-day deadline
   - Assert: Clear error message if restore attempted after hard-delete
   - Scenario: Medical todo archived 30 days ago
   - Assert: Medical todo is NOT auto-purged (extended retention)

**Verdict**: 🔴 CRITICAL (Must remediate: expiry indicator + pre-purge notification + medical todo handling)

---

---

# E5: Auth Account Deletion (Member Hard-Delete Cascade)

**Severity**: 🔴 CRITICAL (Compliance-driven)  
**Frequency**: Edge Case (user account deletion)  
**Scenario Summary**: User deletes Firebase Auth account. Backend Cloud Function initiates C2 (Member hard-delete) for all members. Cascade must complete atomically or with full cleanup.

---

## Dimension 1: Medical Safety
**Assessment**: ✅ NO MEDICAL RISK  
- Account deletion terminates all medical schedules (intended)
- No new todos will be generated (member is deleted)
- **Verdict**: PASS

---

## Dimension 2: Data Integrity
**Assessment**: 🔴 CRITICAL RISK  
**Current Policy Coverage**: Policy #6 (Member Lifecycle: C2 Cascade)

**Risk Analysis**:
- C2 must:
  1. Mark all subscriptions `unsubscribed_at := now` (orphan cleanup)
  2. Hard-delete all archived todos (space reclaim)
  3. Hard-delete member document (primary record)
- If any step fails midway:
  - Orphan subscriptions: Still reference deleted member
  - Orphaned todos: Still exist in database (space waste)
  - Dangling foreign keys: Future queries may fail

**Cascade Atomicity**:
- C2 should be atomic (all-or-nothing) or resumable
- If Cloud Function timeout mid-execution: Partial cascade left in database

**Policy Gaps**:
- ❌ Policy #6 (C2 Cascade) silent on "all-or-nothing vs resumable"
- ❌ No error handling documented for cascadeFailure scenarios
- ❌ No cleanup mechanism to resume failed cascades

**Verdict**: 🔴 REMEDIATE (Critical)

---

## Dimension 3: User Intent
**Assessment**: 🔴 CRITICAL RISK  
**Current Policy Coverage**: Policy #6 (Member Lifecycle)

**Risk Analysis**:
- User's intent: "Delete my account completely" (explicit, irreversible)
- GDPR/Privacy regulations: "Right to be forgotten" requires complete data erasure
- If cascade incomplete: User data partially remains (GDPR violation)

**Compliance Risk**:
- Orphan subscriptions: Still reference user (indirect identifier)
- Orphan todos: Associated with deleted member (PII implicit)
- Audit requirement: Must prove deletion was complete

**Policy Gaps**:
- ❌ Policy #6 silent on "compliance audit trail" for account deletion
- ❌ No documented "deletion verification" step (confirm all data erased)

**Verdict**: 🔴 REMEDIATE (Critical, compliance-driven)

---

## Dimension 4: UX Continuity
**Assessment**: ✅ NO UX CONCERN  
- User deletes account → account is gone, app is uninstalled or logged out
- No offline sync issues (user is logged out)
- **Verdict**: PASS

---

## Dimension 5: Temporal Correctness
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync: Activity Log) + Policy #5 (Activity Log)

**Temporal Analysis**:
- Auth delete event fires at `t=0`
- Cloud Function runs with delay (typically <5s, but SLA is fuzzy)
- If multiple members: Loop through members, delete each → O(N) time
- Activity Log captures deletion events, but order may be fuzzy if function retries

**Idempotency Check**:
- If Cloud Function retries: Member already hard-deleted → idempotent (safe)
- If member document already deleted: Retry finds "not found" → idempotent (no double-delete)

**Issue**: Temporal ordering is safe, but no explicit "cascade complete" verification.

**Verdict**: PASS (idempotent, but add completion verification)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #5 (Activity Log) | Captures deletion events, no compliance audit | ⚠️ Partial |
| #6 (Member Lifecycle) | Defines C2 cascade, silent on atomicity + compliance | ⚠️ Partial |

---

## Remediation Steps (Priority: CRITICAL)

1. **Cascade Atomicity** (Policy #6 Enhancement):
   - Implement transactional C2 cascade (Firestore batch write with rollback)
   - OR: Implement resumable cascade with idempotent queue (safer for offline-first)
   - Recommendation: Resumable cascade (Phase 1 aligns with offline-first)

2. **Deletion Verification** (Policy #6):
   - After C2 completes, query to verify:
     - No subscriptions reference deleted member
     - No todos reference deleted member
     - Member document no longer exists
   - Log verification result to Activity Log

3. **Compliance Audit Trail** (Policy #5 Enhancement):
   - Add `deletion_reason` field to Activity Log snapshot
   - Log values: `selfLeft` (user initiated), `removedByOther` (admin), `accountDeleted` (auth deletion)
   - Archive Activity Log snapshots indefinitely (compliance record)

4. **Error Handling** (Policy #6):
   - If C2 cascade fails: Retry with exponential backoff (up to 3 retries)
   - If final retry fails: Page on-call operator (data integrity issue)
   - Document SLA: "Account deletion must complete within 24 hours"

5. **Testing** (AC4):
   - Scenario: User deletes Firebase Auth account with 3 members and 50 todos
   - Assert: All members hard-deleted
   - Assert: All subscriptions marked unsubscribed (or deleted)
   - Assert: All archived todos deleted
   - Assert: No orphan documents remain (query audit)
   - Assert: Activity Log captures all deletions with reason

**Verdict**: 🔴 CRITICAL (Must remediate: atomic/resumable cascade + verification + compliance audit trail)

---

---

# D4: Offline Todo Mark Done + 30s Sync Delay + Undo

**Severity**: 🟠 HIGH  
**Frequency**: Daily (common offline scenario)  
**Scenario Summary**: Parent marks todo done offline. Within 15s (before sync), changes mind and undoes. Both "done" and "pending" writes race when network comes online.

---

## Dimension 1: Medical Safety
**Assessment**: ✅ NO MEDICAL RISK  
- Both transitions (done, pending) are legal
- No min-interval involved
- **Verdict**: PASS

---

## Dimension 2: Data Integrity
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #3 (Status Machine: INV 3.4 Revert) + Policy #4 (Offline Sync: LWW)

**Risk Analysis**:
- Local queue at `t=0`: `[action: done]`
- Local queue at `t=5s`: `[action: done, action: revert(done→pending)]` (append undo)
- Sync at `t=5-10s`: Both writes go to Firestore
- If revert write arrives first (timestamp earlier): LWW picks done (wrong!)
- If done write arrives first: LWW picks revert (correct)
- **Problem**: ClientTimestamp on local writes can be out-of-order if sync batches

**Idempotency Check**:
- If sync retries: Both writes re-apply, order depends on batch (fragile)

**Policy Gaps**:
- ❌ Policy #4 (Offline Sync) doesn't specify "operation order preservation" for queued writes
- ❌ Policy #3 (Status Machine) silent on "revert operation atomicity"

**Verdict**: ⚠️ REMEDIATE (Medium priority)

---

## Dimension 3: User Intent
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #3 (Status Machine: Revert Logic) + Activity Log

**Risk Analysis**:
- User's explicit intent: "I'm undoing my mark-done action" (within 15s window)
- If LWW picks "done" (wrong order): User's undo is silently negated
- User: "I marked it done, then changed my mind. Why is it marked done?"
- Trust broken: "Undo doesn't work."

**Intent Preservation Requirement**:
- System should honor operation order on same device (local-first write ordering)
- OR: Display conflict UI to user

**Policy Gaps**:
- ❌ Policy #3 (INV 3.4) defines revert behavior but assumes network is available
- ❌ Policy #4 silent on "operation order vs LWW timestamp conflict"

**Verdict**: 🔴 REMEDIATE (High priority)

---

## Dimension 4: UX Continuity
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #4 (Offline Sync) + Policy #3 (Status Machine UI)

**Risk Analysis**:
- User marks done (offline) → UI shows done (optimistic update)
- User taps undo → UI shows pending (optimistic revert)
- Sync happens → if LWW wrong, UI reverts to done (surprise)
- User sees state flip unexpectedly

**UX Pattern Issue**:
- Offline-first apps (Apple Notes, Notion) typically:
  - Queue operations in order (FIFO)
  - Sync preserves operation order
  - OR: Show sync conflict resolution UI

**Policy Gaps**:
- ❌ Policy #4 silent on "operation order in sync queue"

**Verdict**: ⚠️ REMEDIATE (Medium priority, add sync queue ordering)

---

## Dimension 5: Temporal Correctness
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #4 (ClientTimestamp) + Activity Log

**Temporal Analysis**:
- Operation 1 (mark done): `timestamp_1 = device_clock_t0`
- Operation 2 (undo): `timestamp_2 = device_clock_t5`
- Both sync at `t_sync = t5-10s`
- LWW: Compares `timestamp_1` vs `timestamp_2` (ClientTimestamp from device clock)
- **Issue**: If device clock skew (device ahead or behind), relative order may flip

**Clock Skew Example**:
- Device clock ahead: `timestamp_1 = 10:00:05.100`, `timestamp_2 = 10:00:05.050` (reversed!)
- LWW compares: `timestamp_2 < timestamp_1` → picks timestamp_1 (done), ignores undo (wrong!)

**Mitigation**: Firestore ServerTimestamp would fix, but offline writes must use ClientTimestamp first (unknown server clock while offline).

**Idempotency Check**:
- If both syncs retry: Order depends on ClientTimestamp, may be fragile

**Policy Gaps**:
- ❌ Policy #4 silent on "clock skew during offline sync"

**Verdict**: ⚠️ REMEDIATE (Medium priority, implement operation-order sync queue)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #3 (Status Machine) | Defines revert, silent on offline undo atomicity | ⚠️ Partial |
| #4 (Offline Sync) | LWW mechanism, silent on operation order + clock skew | ⚠️ Partial |

---

## Remediation Steps (Priority: MEDIUM)

1. **Sync Queue Ordering** (Policy #4 Enhancement):
   - Instead of LWW on individual writes, queue operations in FIFO order (local write sequence)
   - Sync applies operations in sequence (preserves user's undo order)
   - Each operation: `(action, timestamp, local_seq_num)`
   - Firestore transaction applies in order of `local_seq_num`

2. **Clock Skew Mitigation** (Policy #4):
   - Use ServerTimestamp for final write (once online)
   - For offline operations: Use combination of ClientTimestamp + local_seq_num as ordering key
   - Sync: Upload batch `[operation_1, operation_2, ...]` with sequence numbers
   - Server: Apply in sequence order, override with ServerTimestamp

3. **Revert Atomicity** (Policy #3, INV 3.4 Enhancement):
   - Undo operation should be atomic (can't be interrupted by sync)
   - If sync happens during undo: Undo must complete (transactional)

4. **Testing** (AC4):
   - Scenario: Mark done (offline), undo within 15s, go online
   - Assert: Final state is pending (undo succeeds)
   - Scenario: Mark done (offline), undo, go online, Device B reschedules same todo simultaneously
   - Assert: Operation order preserved (undo applies before reschedule, or explicit conflict UI)

**Verdict**: 🟡 MONITOR + REMEDIATE (Medium-term: implement operation-order sync queue; Short-term: add Activity Log + sync ordering verification)

---

---

# W4: Guide Resubscribe with Concurrent Edits (Reset vs Resume)

**Severity**: 🟠 HIGH  
**Frequency**: Weekly (user reviews guide, resubscribes)  
**Scenario Summary**: User unsubscribes from guide (C3: archives pending todos). Days later, resubscribes. While choosing reset/resume, guide version bumps (v1→v2). C4 (reset) and version detection race.

---

## Dimension 1: Medical Safety
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #2 (Guide Subscription) + Policy #8 (Restore Baseline)

**Risk Analysis**:
- Guide version bump (v1→v2): May include new medical rules or min-interval changes
- If reset doesn't use v2: User gets old medical rules (danger)
- Example: v1 "Vaccine A→B interval: 4 weeks", v2 "Vaccine A→B interval: 6 weeks"
- Reset using v1 may generate Vaccine B too soon (violates v2 rule)

**Safety Requirement**:
- Reset/Resume must always use latest guide version
- If version changes during resubscribe: System must re-validate or warn user

**Policy Gaps**:
- ❌ Policy #2 (C4, C5 cascades) silent on "version awareness"
- ❌ Policy #8 (Baseline recalc) doesn't address version mismatch

**Verdict**: ⚠️ REMEDIATE (Medium priority, but medical safety relevant)

---

## Dimension 2: Data Integrity
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #2 (Reset vs Resume) + Policy #10 (Resubscribe)

**Risk Analysis**:
- Reset (C4): Purges old archived todos, generates new todos from current guide version
- Resume (C5): Restores old archived todos, backfills new schedule gaps from current guide version
- Race scenario:
  1. Guide version detected as v1 (old)
  2. User selects "Reset"
  3. Guide version bumps to v2 (new)
  4. C4 generates todos from v2
  5. Result: Mixed v1 and v2 todos (version mismatch)

**Data Consistency Issue**:
- Todos generated from different guide versions may have conflicting baselines
- Example: v1 todos have baseline `2026-05-01`, v2 todos have baseline `2026-05-10` (new school year)
- Todos with same subscription_id but different baselines (inconsistent state)

**Policy Gaps**:
- ❌ Policy #2 (C4, C5) silent on "version locking" (must use fixed version, not dynamic)
- ❌ Policy #10 (Resubscribe) doesn't document "version change detection + user notification"

**Verdict**: ⚠️ REMEDIATE (Medium priority)

---

## Dimension 3: User Intent
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #2 (Reset vs Resume explicit choice)

**Risk Analysis**:
- User's explicit intent: "Reset (start fresh) OR Resume (continue)"
- User may intend reset based on v1 (old version), but system applies v2
- User unaware that version changed during resubscribe decision

**Intent Ambiguity**:
- "Reset" could mean:
  - "Start fresh with old guide version" (user's intent)
  - "Start fresh with latest guide version" (system's intent)
- If system uses latest version: User's intent is silently interpreted differently

**Policy Gaps**:
- ❌ Policy #2 silent on "version awareness at resubscribe dialog"
- ❌ No "version displayed to user" before reset/resume choice

**Verdict**: ⚠️ REMEDIATE (Medium priority, add version visibility)

---

## Dimension 4: UX Continuity
**Assessment**: ⚠️ MODERATE RISK  
**Current Policy Coverage**: Policy #2 (Reset vs Resume UI)

**Risk Analysis**:
- User sees dialog: "Reset OR Resume?" (no version info shown)
- User thinks: "Use the same guide I was following"
- System uses different version (if version bumped)
- User's expectations mismatch system behavior

**UX Pattern Issue**:
- Reminder apps (Apple Reminders) show "Reset" as "Delete all completed items, start fresh"
- ParenTodo's "Reset" is more complex (version + baseline recalc)
- Users may not understand version implications

**Policy Gaps**:
- ❌ Policy #2 dialog doesn't show version info
- ❌ No warning "This guide has a newer version available" before reset/resume choice

**Verdict**: ⚠️ REMEDIATE (Medium priority, add version display + warning)

---

## Dimension 5: Temporal Correctness
**Assessment**: 🔴 HIGH RISK  
**Current Policy Coverage**: Policy #2 (Mutual exclusion reset/resume) + Activity Log

**Temporal Analysis**:
- Guide version check at `t=0`: Finds version 1 (cached)
- User selects reset at `t=2s`: `reset()` queued
- Guide version bumps (remote) at `t=2.5s`: Cache invalidated
- Resubscribe handler at `t=3s`: Fetches fresh guide version → version 2
- C4 (reset cascade) at `t=3.5s`: Uses version 2 (newer than user's decision based on v1)

**Causality Issue**:
- User's decision (reset) was based on v1 state at `t=0`
- C4 execution uses v2 state at `t=3.5s`
- Causality is broken (decision and execution use different versions)

**Idempotency Check**:
- If C4 retries: Fetches fresh guide version (may be v3 if bumped again)
- Version keeps advancing; user's original intent (based on v1) is lost

**Policy Gaps**:
- ❌ Policy #2 silent on "version locking at decision time vs execution time"
- ❌ Policy #10 doesn't specify "fetch guide version timestamp for reset/resume"

**Verdict**: 🔴 REMEDIATE (High priority, implement version-aware reset/resume)

---

## Current Policies Assessment

| Policy | Coverage | Status |
|--------|----------|--------|
| #2 (Subscription Lifecycle) | Defines reset vs resume, silent on version awareness | ⚠️ Partial |
| #8 (Baseline Recalc) | Handles shift_intent, silent on version changes | ⚠️ Partial |
| #10 (Resubscribe) | Defines choice, silent on version mismatch | ⚠️ Partial |

---

## Remediation Steps (Priority: MEDIUM-HIGH)

1. **Version Locking** (Policy #2 Enhancement):
   - At resubscribe dialog: Fetch and lock current guide version (e.g., `guide_version_id`)
   - C4/C5 cascades: Use locked version, ignore future version bumps
   - Store `resubscribe_version_id` on subscription for audit trail

2. **Version Display** (UI):
   - Show version info in dialog: "Resume using [Guide Name] v2.1 (updated 2026-04-20)?"
   - Allow user to "View Changelog" if version changed since unsubscribe
   - Warn if version major bump detected (e.g., medical rules changed)

3. **Version Mismatch Detection** (Policy #2):
   - If resubscribe initiated with v1, but latest is v2: Warn user
   - Offer options: "Proceed with v2" OR "Check changelog before deciding"
   - Don't auto-upgrade version without user awareness

4. **Baseline Recalc with Version** (Policy #8):
   - Baseline recalc must account for guide version (baseline format may change)
   - Example: v1 baseline relative to school_entry_date, v2 baseline relative to calendar_year
   - If versions differ: Re-validate baseline calculation

5. **Testing** (AC4):
   - Scenario: Guide v1, unsubscribe, guide bumped to v2, user resubscribes (reset)
   - Assert: Reset uses v2 (latest at resubscribe time)
   - Assert: All generated todos have consistent baseline (no v1 + v2 mix)
   - Scenario: User unsubscribes v1, guide v2 available, user resubscribes
   - Assert: Dialog shows "Guide has been updated. v1 → v2. Review changelog?"
   - Assert: Reset uses locked v2 (not v3 if bumped during sync)

**Verdict**: 🟡 MONITOR + REMEDIATE (Medium-term: version locking + display; Short-term: Activity Log + version audit trail)

---

---

## Summary: Deep-Dive Verdicts

| Scenario | Medical Safety | Data Integrity | User Intent | UX Continuity | Temporal Correctness | Overall |
|----------|----------------|-----------------|-------------|---------------|----------------------|---------|
| **E7** | ✅ PASS | ⚠️ REMEDIATE | 🔴 REMEDIATE | 🔴 REMEDIATE | ✅ PASS | 🔴 CRITICAL |
| **E8** | ✅ PASS | 🔴 REMEDIATE | ⚠️ REMEDIATE | 🔴 REMEDIATE | 🔴 REMEDIATE | 🔴 CRITICAL |
| **E9** | 🔴 REMEDIATE | ⚠️ MONITOR | 🔴 REMEDIATE | 🔴 REMEDIATE | ✅ PASS | 🔴 CRITICAL |
| **E5** | ✅ PASS | 🔴 REMEDIATE | 🔴 REMEDIATE | ✅ PASS | ⚠️ MONITOR | 🔴 CRITICAL |
| **D4** | ✅ PASS | ⚠️ REMEDIATE | 🔴 REMEDIATE | ⚠️ REMEDIATE | ⚠️ REMEDIATE | 🟠 HIGH |
| **W4** | ⚠️ REMEDIATE | ⚠️ REMEDIATE | ⚠️ REMEDIATE | ⚠️ REMEDIATE | 🔴 REMEDIATE | 🟠 HIGH |

**Remediation Priorities**:
1. **CRITICAL (E7, E8, E9, E5)**: Address all 4 immediately before Phase 2
2. **HIGH (D4, W4)**: Address within 1-2 sprints

**Next Step**: Step 5 (Gaps & Recommendations) — Consolidate all 6 deep-dive remediation items into root-cause analysis + priority roadmap.
