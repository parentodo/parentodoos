> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Step 5: Gaps & Recommendations — Root-Cause Analysis + Roadmap

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Consolidate all gaps from Steps 0-4 into root-cause categories. Provide prioritized recommendations for policy updates, implementation changes, and testing requirements.

---

## Consolidated Gap Inventory

### Policy Gaps (by Root Cause)

| Gap Category | Root Cause | Affected Scenarios | Policies | Severity |
|--------------|-----------|-------------------|----------|----------|
| **Conflict Resolution Missing** | LWW orders writes deterministically, but UX doesn't reflect winner (device A shows loser) | E7 | #3, #4 | 🔴 CRITICAL |
| **Cascade Atomicity Undefined** | Cascades can be interrupted by network failure; no resume mechanism or all-or-nothing guarantee | E8, E5 | #1, #6 | 🔴 CRITICAL |
| **Archive Expiry Notification Missing** | 30-day auto-purge happens silently; user unaware of deadline | E9 | #3 | 🔴 CRITICAL |
| **Operation Order in Offline Queue** | LWW compares timestamps, not operation sequence; clock skew can reverse order | D4 | #4 | 🟠 HIGH |
| **Version Locking at Resubscribe** | Guide version can change during reset/resume dialog; no locking mechanism | W4 | #2, #8, #10 | 🟠 HIGH |
| **Cascade Composition Incomplete** | Overlaps (O7, O10) require "active member guard"; not enforced | E7, W4 | #6 | 🟡 MEDIUM |
| **Min-Interval Scenario Coverage** | Only 2/6 scenarios test min-interval hard-block; missing dedicated scenario | Policy #9 coverage gap | #9 | 🟡 MEDIUM |

---

## Root-Cause Analysis (by Category)

### Category 1: **Offline Sync Architecture**

**Root Cause**: Current offline design uses LWW (Last-Write-Wins) + optimistic updates, but doesn't preserve operation order on same device.

**Affected Gaps**:
- D4 (undo race): Operation order lost when syncing queued writes
- E7 (2-device conflict): LWW doesn't account for UX expectations (device A's optimistic update reverts)
- E8 (partial cascade): Cascade state machine not resumable; partial execution leaves orphans

**Why This Matters**:
- Offline-first apps rely on operation ordering (CRDT, OT, or explicit queue)
- ParenTodo uses LWW (simpler) but misses order preservation for single-device edits
- Clock skew on D4 scenario breaks revert atomicity

**Recommendation**:
- **Short-term** (Phase 1): Implement FIFO sync queue with sequence numbers (`local_seq_num`)
  - Each write: `(action, timestamp, local_seq_num, device_id)`
  - Sync: Upload batch in order, apply server-side in sequence
  - Fallback: If sync reordered, Activity Log + manual audit trail

- **Long-term** (Phase 2+): Evaluate CRDT (Conflict-free Replicated Data Type)
  - Automerge, Yjs, or similar for state reconciliation
  - More robust than LWW for multi-device edits

**Implementation Impact**: 1-2 sprints (sync queue rewrite)

---

### Category 2: **Cascade Completeness & Resumability**

**Root Cause**: Cascades (C1-C6) are not guaranteed atomic or resumable. Network interruption mid-cascade leaves inconsistent state.

**Affected Gaps**:
- E8 (partial member soft-delete): 10/20 todos archived, then sync breaks
- E5 (account deletion): Multi-member C2 cascade may fail midway
- O1-O15 overlaps: Idempotent if cascades complete, broken if partial

**Why This Matters**:
- GDPR "right to be forgotten" requires complete member deletion (E5)
- Cascades involve multiple collections (todos, subscriptions, members); can't be single transaction
- Partial execution creates orphans (orphan subscriptions, orphan todos)

**Recommendation**:
- **Short-term** (Phase 1): Document cascades as "resumable"
  - Add `cascade_id` to Activity Log (groups related operations)
  - On network recovery: Resume cascade from last successful operation
  - Idempotency: Re-applying already-completed steps is safe (LWW)

- **Medium-term** (1-2 sprints): Implement cascade resume queue
  - Local queue: `[{cascade_id, operation_id, status=pending/done}]`
  - On sync: Upload batch, mark operation as done on success
  - Retry mechanism: Exponential backoff, max 3 retries
  - Operator alert: Page on-call if cascade fails 3 times (data integrity issue)

- **Long-term** (Phase 2+): Transactional cascades
  - Use Firestore composite writes (batch operations)
  - OR: Saga pattern with compensating transactions for rollback

**Implementation Impact**: 2-3 sprints (cascade resume queue + retry logic)

---

### Category 3: **User Notification on State Changes**

**Root Cause**: Policies define state transitions but don't require user-facing notifications for unexpected reversals (LWW rewrites, archive expiry, cascades).

**Affected Gaps**:
- E7 (LWW revert): Device A's done → pending revert after sync
- E9 (archive expiry): 30-day auto-purge without warning
- E8 (partial cascade): User unaware cascade is incomplete

**Why This Matters**:
- Users trust offline edits will persist (optimistic update promise)
- Silent reversals break trust ("I marked it done, it disappeared!")
- Expirations without deadline visibility surprise users

**Recommendation**:
- **Short-term** (Phase 1): Add notification triggers for state reversals
  - LWW revert: Push notification "Edit from another device took priority"
  - Cascade incomplete: Banner "Archiving in progress… (10/20 complete)"
  - Archive expiry: Notification at day 27 "Todo expires in 3 days"

- **Medium-term** (1-2 sprints): Implement notification system
  - Queue notifications in Activity Log
  - Display at session start or in background
  - Allow user to "Undo" recent state reversals

- **Long-term** (Phase 2+): Conflict resolution UI
  - When LWW revert detected: Show dialog "Edit conflict. Choose: [A] Done OR [B] Reschedule?"
  - Let user decide instead of silent LWW

**Implementation Impact**: 1 sprint (notification system + UI) + 1-2 sprints (conflict UI)

---

### Category 4: **Version-Aware Guide Updates**

**Root Cause**: Guides can be updated (new version, changed medical rules) while user is in resubscribe flow. Cascade uses latest version, not version current at decision time.

**Affected Gaps**:
- W4 (resubscribe reset/resume): Version mismatch if guide bumped during dialog
- Medical safety: New min-interval rules not applied to old todos, or vice versa

**Why This Matters**:
- Guide versions define medical safety rules (min-interval, baseline, etc.)
- Todos generated from inconsistent versions have conflicting baselines
- User's reset/resume decision may be based on outdated version info

**Recommendation**:
- **Short-term** (Phase 1): Version locking at resubscribe
  - Store `resubscribe_guide_version` when dialog opens
  - C4/C5 cascades: Use locked version, ignore later bumps
  - Activity Log: Record `version_used` and `latest_version_available`

- **Medium-term** (1-2 sprints): Version change detection
  - Detect if version bumped since unsubscribe
  - Show user "Guide has been updated. Review changelog?"
  - Allow user to "View Changelog" before reset/resume
  - Warn if major version bump (medical rules changed)

- **Long-term** (Phase 2+): Version migration for existing todos
  - If guide version changes: Auto-migrate old todos' baselines to new version
  - OR: Mark todos as "version mismatch" and require user review

**Implementation Impact**: 1 sprint (version locking) + 1-2 sprints (changelog UI + detection)

---

### Category 5: **State-Machine Edge Cases**

**Root Cause**: Policies define state transitions for happy path, but edge cases (offline undo, min-interval with archive, member archived during resubscribe) have incomplete rules.

**Affected Gaps**:
- D4 (offline undo + concurrent sync): Undo should be atomic, but offline operation may race with sync
- W3 (unsubscribe with min-interval violation): Archive allowed (violation muted), but resume must re-validate
- E9 (restore vs auto-purge race): Firestore transactions prevent partial apply, but user experience (error msg) unclear

**Why This Matters**:
- Each edge case is low-probability but high-impact (medical safety, data loss)
- State machine must handle all legal combinations of transitions + external events

**Recommendation**:
- **Short-term** (Phase 1): Document edge-case handling in policies
  - Policy #3 (Status Machine): Add section "Edge Case Transitions"
  - Policy #4 (Offline Sync): Add section "Revert Atomicity"
  - Policy #9 (Min-Interval): Add section "Archive Nullification"
  - For each edge case: Precondition → action → postcondition (testable)

- **Medium-term** (1 sprint): Add scenario-specific tests (Step 6 gherkin output)
  - E7: 2-device LWW resolution
  - D4: Offline undo atomicity
  - E9: Archive expiry race

- **Long-term** (Phase 2+): Formal state-machine verification
  - Use TLA+, Alloy, or model checking to verify all legal transition combos
  - Catch missing edge cases before implementation

**Implementation Impact**: 1 sprint (documentation) + 1-2 sprints (tests)

---

## Policy-by-Policy Remediation Summary

| Policy | Gap | Severity | Remediation | Sprint |
|--------|-----|----------|-------------|--------|
| **#1 (Archive)** | Cascade atomicity undefined | 🔴 CRITICAL | Document "3 paths must be resumable" | 2 |
| **#2 (Subscription)** | Version locking missing at resubscribe | 🟠 HIGH | Lock guide_version during C4/C5 | 1 |
| **#3 (Status Machine)** | Archive expiry notification missing; edge cases undocumented | 🔴 CRITICAL + 🟡 MEDIUM | Add pre-purge notification + edge case doc | 1 + 2 |
| **#4 (Offline Sync)** | Operation order lost; LWW revert UX missing | 🔴 CRITICAL + 🟠 HIGH | Implement FIFO sync queue; add revert notification | 2 |
| **#5 (Activity Log)** | Cascade tracing incomplete; conflict resolution untraced | 🟡 MEDIUM | Add `cascade_id`, `conflict_resolved_by` fields | 1 |
| **#6 (Member Lifecycle)** | Cascade C2 atomicity undefined; active member guard missing | 🔴 CRITICAL + 🟡 MEDIUM | Document C2 as resumable; add member.archived_at check in C4/C5 | 2 |
| **#7 (Subscription ID)** | No gaps | ✅ PASS | — | — |
| **#8 (Baseline Recalc)** | Version-aware baseline missing | 🟠 HIGH | Account for guide version in recalc | 2 |
| **#9 (Min-Interval)** | Scenario coverage weak | 🟡 MEDIUM | Add E13 scenario (hard-block on chain shift) | 1 |
| **#10 (Resubscribe)** | Version awareness missing; reset vs resume edge cases undocumented | 🟠 HIGH | Lock guide_version + document edge cases | 1 + 2 |

---

## Remediation Roadmap

### Phase 1 (Current) — Immediate (Next 2-3 Sprints)

**Sprint 1 (Documentation + Quick Fixes)**:
- ✅ Update Policy #3 (Status Machine): Add archive expiry notification + edge case transitions
- ✅ Update Policy #5 (Activity Log): Add `cascade_id`, `conflict_resolved_by` fields
- ✅ Update Policy #9 (Min-Interval): Add E13 scenario coverage
- ✅ Create guide version locking mechanism (Policy #2, #10)
- ⚠️ **Blocker**: Requires code changes; coordinate with implementation team

**Sprint 2 (Sync Queue + Cascade Resume)**:
- ✅ Implement FIFO sync queue with `local_seq_num` (Policy #4)
- ✅ Add sync revert notification (Policy #4, UI)
- ✅ Implement cascade resume queue (Policy #1, #6)
- ✅ Add `member.archived_at` guard in C4/C5 (Policy #6)
- ⚠️ **Blocker**: Offline sync rewrite; 2-3 week effort

**Sprint 3 (Testing + Policy Docs)**:
- ✅ Write gherkin tests for E7, E8, E9, E5, D4, W4 (Step 6 output)
- ✅ Document Policy #8 (Baseline Recalc) with version awareness
- ✅ Finalize Edge Case section in Policy #3, #4, #6

**Phase 1 Exit Criteria** (before moving to Phase 2):
- ✅ All CRITICAL gaps (E7, E8, E9, E5) have remediation PRs submitted
- ✅ Sync queue (Policy #4) tested and deployed
- ✅ Cascade resume queue (Policy #1, #6) tested and deployed
- ✅ Archive expiry notification (Policy #3) deployed
- ✅ All 6 integration tests (Step 6) passing

---

### Phase 2 (Post-Implementation) — Medium-term (Sprints 4-6)

**Sprint 4-5 (Conflict Resolution UI + Cascade Migrations)**:
- Implement LWW conflict resolution dialog (E7)
- Migrate cascade logic from resumable to transactional (if justified by complexity)
- Add version migration for guide updates (Policy #8)

**Sprint 6 (Formal Verification)**:
- Implement TLA+ / Alloy state-machine verification
- Identify remaining edge cases
- Document verified transitions

---

## Risk Mitigation: What Happens If We Don't Fix These?

| Gap | Scenario | Impact | Likelihood | Damage |
|-----|----------|--------|------------|--------|
| **No sync queue** | D4 (offline undo race) | User's undo fails silently | 🟡 MEDIUM | Loss of user trust, undo feature unusable offline |
| **No cascade resume** | E8 (partial member delete) | Orphan todos accumulate | 🔴 HIGH | Data bloat, compliance violation (GDPR) |
| **No archive expiry notification** | E9 (silent hard-delete after 30d) | Medical records deleted without warning | 🔴 HIGH | Compliance violation, user unable to audit/recover |
| **No version locking** | W4 (guide bumped during resubscribe) | Mixed baseline versions in todos | 🟠 MEDIUM | Schedule inconsistency, medical safety drift |
| **No LWW revert notification** | E7 (done → pending revert) | User loses trust in app | 🟠 MEDIUM | Adoption risk, feature confidence erodes |
| **No member active guard** | E7, W4, O7, O10 | Cascade fires on archived member | 🟡 MEDIUM | Edge case scenario, but if occurs = unexpected state |

---

## Success Criteria (AC5: Verification Complete)

✅ **All CRITICAL gaps** have remediation PRs merged and deployed:
- E7: LWW revert notification + sync queue
- E8: Cascade resume queue + Activity Log tracing
- E9: Archive expiry notification + pre-purge warning
- E5: Cascade resume queue + deletion verification

✅ **All HIGH gaps** have remediation planned and in-flight:
- D4: Sync queue with operation ordering
- W4: Guide version locking + changelog detection

✅ **All integration tests passing** (Step 6):
- 6 CRITICAL+HIGH scenarios fully covered
- Cascade overlaps (O1-O15) tested for idempotency

✅ **Policy documentation updated** with edge cases, notifications, and temporal correctness notes

✅ **Activity Log observability complete**:
- All cascades traced via `cascade_id`
- All conflicts recorded via `conflict_resolved_by`
- All version decisions recorded via `guide_version_used`

---

## Next Step: Step 6 (Integration Test Scenarios)

Step 6 will produce gherkin format test cases for:
1. E7: 2-Device conflict resolution + LWW revert notification
2. E8: Network cascade failure + resume on recovery
3. E9: Archive expiry race + pre-purge notification
4. E5: Account deletion cascade completeness
5. D4: Offline undo atomicity + sync queue ordering
6. W4: Version-aware reset/resume + guide version locking

Each test will be directly implementable and shippable to QA.

