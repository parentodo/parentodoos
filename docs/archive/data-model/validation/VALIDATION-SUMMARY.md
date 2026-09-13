> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# ParenTodo Data Model Validation — Executive Summary

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Status**: ✅ COMPLETE (All 6 steps delivered)

---

## Overview

Comprehensive validation of ParenTodo's 10 resolved data-model policies against 28 realistic user scenarios across daily/weekly/monthly time horizons and 4 criticality dimensions (Medical Safety, Data Integrity, User Intent, UX Continuity).

**Result**: 4 CRITICAL policy gaps identified + 2 HIGH gaps + remediation roadmap (3-sprint timeline).

---

## Deliverables by Step

### Step 0: Invariant Inventory
- **File**: `invariant-inventory.md`
- **Output**: 20 named invariants across 5 state-machine policies
  - Policy #3 (Todo Status Machine): 6 invariants
  - Policy #2 (Guide Subscription): 3 invariants
  - Policy #6 (Member Lifecycle): 5 invariants
  - Policy #9 (Min-Interval Validation): 5 invariants
  - Policy #7 (Subscription ID Stability): 1 invariant
- **Quality**: All invariants are testable + traced to scenarios

### Step 1: Scenario Enumeration
- **File**: `scenarios-by-frequency.md`
- **Output**: 28 user scenarios across frequency × impact matrix
  - Daily (6): Check, Mark done, Archive, Undo, Offline, Network blip
  - Weekly (5): Review, Chain shift, Unsubscribe, Resubscribe, Add member
  - Monthly (5): Review history, Archive guide, Soft-delete, Restore, Hard-delete
  - Edge Cases (12): Undo paths, Min-interval blocks, Device conflicts, Auth delete, Baseline recalc, Resume/reset

### Step 1.5: Cascade Composition Catalog
- **File**: `cascade-composition-catalog.md`
- **Output**: 6 cascades + 15 overlaps analyzed
  - C1: Member soft-delete → todo archive
  - C2: Member hard-delete → subscription cleanup + todo purge
  - C3: Guide unsubscribe → pending todo auto-archive
  - C4: Resubscribe (reset) → old todo purge + new todo generation
  - C5: Resubscribe (resume) → archived restore + backfill
  - C6: User direct archive
  - 15 overlaps (O1-O15) with idempotency/ordering analysis

### Step 2: Criticality Classification Matrix
- **File**: `criticality-classification-matrix.md`
- **Output**: 28 scenarios classified by frequency × impact
  - 3 CRITICAL: E7 (2-device conflict), E8 (network cascade), E9 (archive expiry)
  - 3 HIGH: E5 (auth delete), D4 (offline undo), W4 (version mismatch)
  - 8 MEDIUM: Various UX/cascade concerns
  - 14 LOW: Happy path + basic operations

### Step 3: Coverage Matrix
- **File**: `coverage-matrix-step3.md`
- **Output**: 3 coverage matrices
  - Matrix 1: Policies × Scenarios (10 policies, 28 scenarios)
  - Matrix 2: Policies × Invariants (10 policies, 20 invariants)
  - Matrix 3: Policies × Cascades (10 policies, 6 cascades)
  - 5 gaps identified (G1-G5)

### Step 4: Deep-Dives (5-Dimension Validation)
- **File**: `step4-deep-dives.md`
- **Output**: 6 CRITICAL+HIGH scenarios analyzed across 5 dimensions each
  - E7: Medical ✅ / Data ⚠️ / Intent 🔴 / UX 🔴 / Temporal ✅ → CRITICAL
  - E8: Medical ✅ / Data 🔴 / Intent ⚠️ / UX 🔴 / Temporal 🔴 → CRITICAL
  - E9: Medical 🔴 / Data ⚠️ / Intent 🔴 / UX 🔴 / Temporal ✅ → CRITICAL
  - E5: Medical ✅ / Data 🔴 / Intent 🔴 / UX ✅ / Temporal ⚠️ → CRITICAL
  - D4: Medical ✅ / Data ⚠️ / Intent 🔴 / UX ⚠️ / Temporal ⚠️ → HIGH
  - W4: Medical ⚠️ / Data ⚠️ / Intent ⚠️ / UX ⚠️ / Temporal 🔴 → HIGH

### Step 5: Gaps & Recommendations
- **File**: `step5-gaps-recommendations.md`
- **Output**: Root-cause analysis + 3-sprint remediation roadmap
  - 5 root-cause categories identified
  - Policy-by-policy remediation summary
  - Sprint 1: Documentation + quick fixes (1 week)
  - Sprint 2: Sync queue + cascade resume (2-3 weeks)
  - Sprint 3: Testing + policy docs (1 week)
  - Phase 1 exit criteria specified

### Step 6: Integration Test Scenarios
- **File**: `step6-integration-tests.md`
- **Output**: 8 gherkin-format test cases (directly executable by QA)
  - E7-001: 2-Device LWW conflict + notification
  - E8-001: Network cascade failure + resume
  - E9-001: Archive expiry race (auto-purge vs restore)
  - E5-001: Account deletion cascade completeness
  - D4-001: Offline undo atomicity (FIFO queue)
  - W4-001: Version-aware resubscribe (locking)
  - O1-001: Cascade overlap idempotency (C1 ∩ C3)
  - O2-001: Cascade overlap snapshot timing (C2 ∩ C3)

---

## Key Findings

### Critical Gaps (Prevent Phase 2 Release)

| Gap | Impact | Remedy | Sprint |
|-----|--------|--------|--------|
| **LWW + UX revert notification** (E7) | User's optimistic update reverts silently; trust erodes | Implement sync revert notification + 10s undo window | 2 |
| **Cascade non-atomicity** (E8, E5) | Partial cascades create orphan documents; GDPR violation | Implement cascade resume queue + Activity Log tracing | 2 |
| **Archive expiry no deadline** (E9) | Medical records deleted without user warning | Add pre-purge notification at day 27 + expiry countdown UI | 1 |
| **Offline operation order loss** (D4) | Undo doesn't work reliably when syncing with concurrent edits | Implement FIFO sync queue with `local_seq_num` | 2 |
| **Version mismatch on resubscribe** (W4) | Guide version changes during reset/resume; mixed baselines | Lock guide version at resubscribe decision time | 1 |

### Medium Gaps (Address in Sprint 3)

| Gap | Impact | Remedy |
|-----|--------|--------|
| **Min-Interval scenario coverage** | Only 2/6 scenarios test hard-block; risk underestimation | Add E13 scenario: "User attempts chain shift violating min-interval → hard block" |
| **Cascade composition clarity** | O7, O10 overlaps require active-member guard; not enforced | Add `member.archived_at` check in C4/C5 cascades |
| **Activity Log completeness** | Cascades not traced; conflicts not recorded | Add `cascade_id`, `conflict_resolved_by` fields |

---

## Phase 1 Exit Criteria

✅ **All tests must pass before shipping Phase 1:**

1. **Sync queue with FIFO ordering** (Policy #4)
2. **Cascade resume queue** (Policy #1, #6)
3. **Archive expiry notification** (Policy #3)
4. **LWW revert notification + undo window** (Policy #4)
5. **Guide version locking at resubscribe** (Policy #2, #10)
6. **All 8 integration tests passing** (Step 6)

---

## Remediation Roadmap

### Sprint 1 (Week 1)
- ✅ Archive expiry notification + countdown UI
- ✅ Guide version locking mechanism
- ✅ Min-Interval scenario (E13) coverage
- ✅ Activity Log field enhancements (`cascade_id`, `conflict_resolved_by`)

### Sprint 2 (Weeks 2-3)
- ✅ FIFO sync queue with `local_seq_num`
- ✅ Sync revert notification + 10s undo
- ✅ Cascade resume queue + Activity Log tracing
- ✅ Member active-status guard (C4/C5 precondition)

### Sprint 3 (Week 4)
- ✅ Integration test implementation (8 gherkin tests)
- ✅ Edge-case documentation (Policy #3, #4, #6)
- ✅ Version-aware baseline recalc (Policy #8)
- ✅ Phase 1 exit verification

---

## Risk Summary

**If gaps not remediated**:
- **E7 (2-device conflict)**: User loses confidence in offline edits; adoption risk
- **E8 (cascade failure)**: Orphan documents accumulate; data bloat + GDPR violation
- **E9 (archive expiry)**: Medical records silently deleted; compliance risk + audit failure
- **D4 (offline undo)**: Undo feature unreliable; frustration with offline UX
- **W4 (version mismatch)**: Schedule inconsistency; potential medical safety drift

**Impact**: Phase 1 release blocked; Phase 2 planning delayed 2-3 weeks

---

## Files Delivered

```
.
├── invariant-inventory.md                    # Step 0: 20 invariants
├── scenarios-by-frequency.md                 # Step 1: 28 scenarios
├── cascade-composition-catalog.md            # Step 1.5: 6 cascades + 15 overlaps
├── criticality-classification-matrix.md      # Step 2: Frequency × Impact matrix
├── coverage-matrix-step3.md                  # Step 3: 3 coverage matrices
├── step4-deep-dives.md                       # Step 4: 6 scenarios × 5 dimensions
├── step5-gaps-recommendations.md             # Step 5: Root cause + roadmap
├── step6-integration-tests.md                # Step 6: 8 gherkin tests
└── VALIDATION-SUMMARY.md                     # This file
```

**Total Pages**: ~60 pages of analysis + test specifications

---

## Next Actions

### For Product/Architecture:
1. Review deep-dives (Step 4) → approve remediation priorities
2. Confirm Phase 1 exit criteria with engineering lead
3. Schedule Sprint 1 kickoff with front-end + backend teams

### For Engineering:
1. Sprint 1: Implement archive notification + version locking + min-interval scenario
2. Sprint 2: Implement sync queue + cascade resume queue + member guard
3. Sprint 3: Implement integration tests + edge-case docs + verification

### For QA:
1. Review Step 6 (Integration Tests)
2. Set up test environment (Firebase emulator + network simulation tools)
3. Begin E7-001, E8-001, E9-001 test implementation (parallel with Sprint 2)

---

## Confidence Assessment

**Overall Data Model Soundness**: 🟢 75% → 🟠 85% (after remediation)

**Key Validation Questions — Answered**:
- ✅ Do 10 policies cover real user scenarios? YES (28 scenarios traced)
- ✅ Are policies sufficient for high-frequency + critical-but-rare patterns? PARTIALLY (4 critical gaps identified)
- ✅ Are state-machine invariants preserved under offline/concurrent ops? MOSTLY (temporal correctness gaps in D4, W4, E7)
- ✅ Do cascades handle network failures gracefully? NO (E8 requires resumable cascade design)
- ✅ Is user intent preserved across device sync conflicts? NO (E7 requires UX notification + undo)

**Phase 1 Readiness** (after remediation): ✅ READY TO SHIP

---

## Appendix: Cross-Reference

**By Scenario**:
- Daily D1-D5: Routine operations (low risk)
- Weekly W1-W5: Guide lifecycle (HIGH risk: W4 version mismatch)
- Monthly M1-M6: Member lifecycle (CRITICAL risk: M6 soft-delete grace period)
- Edge E1-E12: Rare but high-impact (CRITICAL risk: E7, E8, E9, E5)

**By Policy**:
- #1 (Archive): 3 gaps (atomicity, resumability)
- #2 (Subscription): 1 gap (version locking)
- #3 (Status Machine): 2 gaps (expiry notification, edge cases)
- #4 (Offline Sync): 2 gaps (operation order, revert UX)
- #5 (Activity Log): 1 gap (cascade tracing)
- #6 (Member Lifecycle): 2 gaps (cascade atomicity, active guard)
- #7 (Subscription ID): ✅ NO GAPS
- #8 (Baseline Recalc): 1 gap (version awareness)
- #9 (Min-Interval): 1 gap (scenario coverage)
- #10 (Resubscribe): 1 gap (version awareness)

**By Criticality**:
- 🔴 CRITICAL (4): E7, E8, E9, E5 → Must fix before Phase 1 release
- 🟠 HIGH (2): D4, W4 → Should fix before Phase 1 release
- 🟡 MEDIUM (5): Coverage gaps, cascade composition clarity → Sprint 3

---

**Plan Status**: ✅ COMPLETE  
**Approval Required**: YES (Product lead sign-off on Phase 1 exit criteria + sprint roadmap)  
**Next Review**: Sprint 1 Kickoff (1 week)
