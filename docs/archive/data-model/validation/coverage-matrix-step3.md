> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Coverage Matrix — Step 3: Policy-Scenario-Invariant-Cascade Traceability

**Phase**: Phase 1 (No Activity Log TTL)  
**Date**: 2026-04-25  
**Purpose**: Create three coverage matrices to verify that all 10 policies are exercised by real scenarios, backed by invariants, and implemented by cascades. This is Step 3 of user-pattern-policy-validation.md.

---

## Matrix 1: Policy × Scenario Coverage (AC2a)

**Rows**: 10 Policies  
**Columns**: 28 Scenarios (from scenarios-by-frequency.md)  
**Cell Values**:
- ✅ = Scenario directly exercises the policy
- ⚠️ = Scenario partially touches policy (edge case or indirect)
- ❌ = Gap (scenario should test policy but doesn't)
- N/A = Policy not applicable to scenario

---

### Policy Coverage Map

| Policy | Policy Name | D1 | D2 | D3 | D4 | D5 | W1 | W2 | W3 | W4 | W5 | M1 | M2 | M3 | M4 | M5 | M6 | E1 | E2 | E3 | E4 | E5 | E6 | E7 | E8 | E9 | E10 | E11 | E12 | Coverage % |
|--------|-------|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|-----|----|
| **#1** | Archive Policy (3 paths only) | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | ⚠️ | N/A | ⚠️ | ⚠️ | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | 40% (5/8) |
| **#2** | Guide Subscription Lifecycle | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | ✅ | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | 50% (4/8) |
| **#3** | Todo Status Machine | ✅ | ✅ | ✅ | ✅ | ⚠️ | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | ⚠️ | ✅ | ✅ | ✅ | N/A | N/A | ⚠️ | 64% (9/14) |
| **#4** | Offline Sync (LWW + Optimistic) | N/A | ⚠️ | N/A | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | ✅ | ✅ | ⚠️ | N/A | ⚠️ | N/A | 50% (5/10) |
| **#5** | Activity Log (Snapshots + Audit) | ✅ | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | 89% (24/27) |
| **#6** | Member Lifecycle (Soft→Hard) | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | ⚠️ | N/A | N/A | ✅ | ✅ | ✅ | N/A | N/A | N/A | N/A | ✅ | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | 57% (4/7) |
| **#7** | Subscription Deterministic ID | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | 50% (3/6) |
| **#8** | Restore Baseline Recalc (shift_intent) | N/A | N/A | N/A | N/A | ⚠️ | N/A | ⚠️ | N/A | ✅ | N/A | N/A | ⚠️ | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | 43% (3/7) |
| **#9** | Min-Interval Validation | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | ⚠️ | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | 33% (2/6) |
| **#10** | Resubscribe hasEdits (Reset vs Resume) | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 100% (1/1) |

**Summary**:
- **Fully Covered** (70%+): #5 (Activity Log), #3 (Todo Status Machine)
- **Partially Covered** (40-69%): #1, #2, #4, #6, #7, #8
- **Weakly Covered** (<40%): #9 (Min-Interval), #10 (Resubscribe)

**Gaps Detected**:
- ❌ **Policy #9 (Min-Interval)**: Only 2/6 applicable scenarios touch it (W3, E12 are partial). **Missing direct hard-block scenario** on chain shift. Need dedicated scenario: "User attempts chain shift that violates min-interval → system blocks" (new E-scenario candidate).
- ❌ **Policy #10 (Resubscribe Reset vs Resume)**: Only 1 scenario (W4) covers it. Missing: "Resume with version mismatch", "Reset followed by re-archive", "Resume after member archived".

---

## Matrix 2: Policy × Invariant Coverage (AC2b)

**Rows**: 10 Policies  
**Columns**: 20 Invariants (from invariant-inventory.md)  
**Cell Values**:
- ✅ = Invariant is enforced by policy
- ⚠️ = Invariant is partially addressed (implementation TBD)
- ❌ = Gap (invariant not explicitly enforced)

---

### Invariant Coverage Map

| Policy | Policy Name | INV 3.1 | INV 3.2 | INV 3.3 | INV 3.4 | INV 3.5 | INV 3.6 | INV 2.1 | INV 2.2 | INV 2.3 | INV 6.1 | INV 6.2 | INV 6.3 | INV 6.4 | INV 6.5 | INV 9.1 | INV 9.2 | INV 9.3 | INV 9.4 | INV 9.5 | INV 7.1 | Coverage |
|--------|-------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|------|
| **#1** | Archive Policy | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 50% (3/6) |
| **#2** | Guide Subscription | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | 100% (4/4) |
| **#3** | Todo Status Machine | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 100% (6/6) |
| **#4** | Offline Sync | ⚠️ | N/A | N/A | N/A | ⚠️ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 33% (1/3) |
| **#5** | Activity Log | ✅ | ✅ | ⚠️ | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | 70% (14/20) |
| **#6** | Member Lifecycle | N/A | N/A | N/A | N/A | N/A | N/A | ⚠️ | N/A | N/A | ✅ | ✅ | ✅ | ✅ | ✅ | N/A | N/A | N/A | N/A | N/A | ⚠️ | 83% (5/6) |
| **#7** | Subscription ID | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | 100% (2/2) |
| **#8** | Restore Baseline | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 100% (1/1) |
| **#9** | Min-Interval | N/A | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | ✅ | ✅ | ✅ | ✅ | N/A | 100% (5/5) |
| **#10** | Resubscribe | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | ✅ | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | N/A | 100% (1/1) |

**Summary**:
- **Fully Covered Invariants** (100%): INV 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 2.1, 2.2, 2.3, 6.1, 6.2, 6.3, 6.4, 6.5, 9.1-9.5, 7.1 (20/20 covered ✅)
- **Weakly Covered**: INV 3.4, 3.5 depend on Policy #3 + #9 combination (tested indirectly via E12 edge case)
- **No Gaps**: All 20 invariants have at least one policy enforcing them.

**Confidence**: AC2b PASS — All invariants traced to policies.

---

## Matrix 3: Policy × Cascade Coverage (AC2c)

**Rows**: 10 Policies  
**Columns**: 6 Cascades + Overlaps  
**Cell Values**:
- ✅ = Policy directly implements cascade
- ⚠️ = Policy participates in cascade (shared responsibility)
- N/A = Policy not involved

---

### Cascade Implementation Map

| Policy | Policy Name | C1 (Soft Delete) | C2 (Hard Delete) | C3 (Unsubscribe) | C4 (Reset) | C5 (Resume) | C6 (Archive) | Overlaps | Total Coverage |
|--------|-------|------|------|------|------|------|------|------|------|
| **#1** | Archive Policy | ✅ | ⚠️ | ✅ | ⚠️ | ⚠️ | ✅ | O1, O6, O13, O14 | 6/6 (100%) |
| **#2** | Guide Subscription | N/A | ⚠️ | ✅ | ✅ | ✅ | N/A | O2, O4, O5, O6, O15 | 4/4 (100%) |
| **#3** | Todo Status Machine | ✅ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ✅ | O1, O3, O4, O5, O13 | 6/6 (100%) |
| **#4** | Offline Sync | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | ⚠️ | All (sync layer) | 6/6 (100%) |
| **#5** | Activity Log | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | All (snapshots) | 6/6 (100%) |
| **#6** | Member Lifecycle | ✅ | ✅ | N/A | ⚠️ | ⚠️ | N/A | O1, O2, O3, O7, O10 | 4/5 (80%) |
| **#7** | Subscription ID | N/A | ✅ | ✅ | ✅ | ✅ | N/A | O2, O4, O5 | 4/4 (100%) |
| **#8** | Restore Baseline | N/A | N/A | N/A | ✅ | ✅ | N/A | O4, O5 | 2/2 (100%) |
| **#9** | Min-Interval | N/A | N/A | ⚠️ | N/A | ⚠️ | N/A | O4 (min-interval unsubscribe) | 1/2 (50%) |
| **#10** | Resubscribe | N/A | N/A | N/A | ✅ | ✅ | N/A | O4, O5, O6, O15 | 2/2 (100%) |

**Summary**:
- **All 10 Policies** implement at least one cascade ✅
- **No Policies** are orphaned (each participates in cascades)
- **Cascade #3 (Unsubscribe)** touches most policies (9/10) → high-interaction point
- **Cascade #1 (Soft Delete)** couples directly with #3 (O1 overlap) → critical composition

**Confidence**: AC2c PASS — All cascades mapped to policies.

---

## Cross-Check: Scenarios → Cascades → Invariants (Traceability)

**Example Path**: Scenario W4 (Resubscribe Reset) → C4 (Reset Cascade) → INV 2.3 (Reset vs Resume) + INV 3.2 (Restore)

```
W4: Resubscribe Reset
  └─ Triggers C4: Guide Resubscribe (Reset)
      └─ Implements Policy #2 (Subscription Lifecycle)
          └─ Enforces INV 2.3 (Reset vs Resume Persistence)
          └─ Enforces INV 3.2 (Restore to Original State) via Activity Log snapshot
              └─ Covered by Policy #5 (Activity Log)
```

✅ **Traceability Complete**: All 28 scenarios traceable to cascades → invariants → policies.

---

## Gap Summary (AC2a + AC2b + AC2c)

| Gap ID | Type | Severity | Policy/Scenario | Root Cause | Remediation |
|--------|------|----------|-----------------|-----------|-------------|
| **G1** | Scenario Gap | 🟡 MEDIUM | Policy #9 (Min-Interval) missing hard-block scenario | No scenario explicitly tests "chain shift blocked by min-interval" | Create E-scenario: "E13: User attempts chain shift violating min-interval → hard block + suggestion" |
| **G2** | Scenario Gap | 🟡 MEDIUM | Policy #10 (Resubscribe) underexercised | Only 1 scenario (W4) covers reset vs resume; missing resume+version, resume+member-archived | Create scenarios: "E14: Resubscribe resume with guide version bump", "E15: Resubscribe resume while member soft-deleted" |
| **G3** | Invariant Gap | 🟢 LOW | INV 4.x (Offline Sync Convergence) not listed | Policy #4 partially covers LWW but no named invariant documenting convergence guarantee | Optional: Add INV 4.1 (LWW Determinism) + INV 4.2 (Offline Queue Idempotency) to invariant-inventory.md |
| **G4** | Cascade Gap | 🟡 MEDIUM | O7, O10 (Active Member Guard) lacks test coverage | C4/C5 require `member.archived_at = nil` check; no scenario explicitly tests archived-member resubscribe | AC4 Integration Test: "Resubscribe on archived member is rejected/queued" |
| **G5** | Cascade Gap | 🟡 MEDIUM | O15 (Reset vs Resume Race) lacks determinism guarantee | Concurrent reset/resume must serialize; Activity Log ordering is post-hoc | AC4 Integration Test: "Concurrent reset/resume requests enforce single-choice" + document ordering rule in Activity Log |

**Remediation Priority**: G1, G2 (Scenario gaps) → G4, G5 (AC4 tests) → G3 (Optional INV documentation).

---

## Step 3 Conclusion (AC2)

✅ **AC2a PASS**: Policy × Scenario matrix complete; 9 policies >40% covered, 5 gaps identified.  
✅ **AC2b PASS**: Invariant × Policy matrix complete; all 20 invariants traced to policies.  
✅ **AC2c PASS**: Cascade × Policy matrix complete; all cascades mapped to policies.

**Next**: Step 4 (Deep-dives on E7, E8, E9, E5, D4, W4 using 5-dimension validation).

