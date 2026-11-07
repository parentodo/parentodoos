---
name: formal-date-scheduler
description: "Formally verify fuzzy date resolution invariants (window well-formedness, occurred_on as record-only, read-time interval predicate, chain scope and intent derivation) using TLA+ model checking."
---

# Formal Date Scheduler Verification

Use this skill whenever changes are made to `ScheduleResolver`, `DateSelection`, `IntervalStatus` / `ScheduleIntervalEvaluator`, `ScheduleShiftService`, or the chain-shift planner (`planChainShiftCommit` in `functions/src/lifecycle.js`), or when validating a fuzzy-date contract before implementation.

## What is Verified

The TLA+ model checks every interleaving of:

- Resolve: recompute a window from anchor, duration, and target alignment.
- Complete: pending -> done with an optional occurrence date.
- Revert: done -> pending, clearing the occurrence date.
- Solo shift: relative or pinned, target only.
- Chain shift: the chronological suffix from a target, one delta, per-Todo intent derivation.

### Core Invariants Proven

1. **WindowWellFormed**: every resolved window has `start <= end`. Catches a negative duration or a sign error.
2. **AnchorContained**: an unshifted window contains its anchor. Covers due date, birth date, school entry, and wedding anchors, which all resolve from the same anchor plus rule shape.
3. **OccurrenceWriteKeepsSchedule**: complete and revert never move the window or the shift intent. This is the "`occurred_on` is record-only" contract.
4. **PendingHasNoOccurrence**: a pending Todo carries no occurrence date. Catches a revert that forgets to clear `occurred_on`.
5. **ViolatedImpliesShortGap / SatisfiedImpliesGapMet / UnknownImpliesNoPredecessor**: the three-state badge is exactly the pair predicate. Together they pin the read-time derivation, so the badge cannot disagree with the occurrence list.
6. **ViolatedNotBlocked**: a violated badge never disables a write. This is the "min-interval hard block removed" contract. It does not forbid two close occurrences; the product promise is a visible badge.
7. **ChainScopeExact**: a chain shift updates exactly the chronological suffix, once each, with one delta, and leaves every other Todo untouched.
8. **ChainIntentRule**: each chained Todo follows the documented intent derivation: none -> relativeOffset(delta), relativeOffset(existing) -> relativeOffset(existing + delta), pinned -> pinned(start + delta, end + delta).
9. **SoloScopeExact**: a solo shift moves only the target and sets only its intent (relativeOffset for mode 1, pinned for mode 2).

## Candidate Properties That Were Refined

Two candidate properties from the lane brief are not promised by the Round 5 documents and are deliberately not modelled:

- **"A recurring Todo's next occurrence is strictly after the previous one."** No recurrence engine exists. Guide items resolve independently from the anchor, and the documents define ordering only for the chain scope and the interval predicate. Replaced by WindowWellFormed, AnchorContained, and resolution totality.
- **"Two active occurrences cannot fall inside the minimum interval."** Round 5 removed the hard block on purpose. A short gap is allowed and must be shown as `violated`. Encoded as the three-state predicate plus ViolatedNotBlocked.

## Verified Code & Commit Sync

- **Covered files**:
  - `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift`
  - `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift`
  - `parentodo-ios/Parentodo/Sources/Models/ScheduleRule.swift`
  - `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift`
  - `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`
  - `parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift`
  - `functions/src/lifecycle.js` (`planChainShiftCommit`)
  - `functions/src/chain-shift.js`
- **Sync commit**: `33e8ff7` is the last commit touching these files; the model was run on that tree. If `git log 33e8ff7..HEAD -- <covered files>` is non-empty, re-run the check before claiming verification.
- **Model scope**: 3 Todos, 2 ordered predecessors, `MaxSteps = 2`, deltas `{1, 7}`, occurrence days `{0, 3, 7, 14, 30}`.
- **State count**: 1,117 distinct states (1,273 generated, depth 3).

## How to Run

```bash
.agents/skills/formal-date-scheduler/check.sh
```

- **Exit 0**: all invariants hold across every explored interleaving.
- **Exit 1**: an invariant is violated. `/tmp/formal-date-scheduler-out/report.md` carries the shortest counterexample trace; full TLC output is in `/tmp/formal-date-scheduler-out/tlc.log`.
- **Exit 2**: toolchain missing (`tla2tools.jar` or Java). Report as blocked; do not claim verification.

The script runs TLC directly and is self-contained.

## Proving the Check Can Fail

Never edit the checked-in spec to make it fail. Copy the directory to `/tmp`, break one behavior, and run the copy's `check.sh`:

- Flatten `ChainIntent` to `relativeOffset(delta)` for every member -> `ChainIntentRule` fails (exit 1).
- Make `Revert` keep `occurredOn` -> `PendingHasNoOccurrence` fails (exit 1).
- Make `Scope` use `start > target.start` only -> `ChainScopeExact` fails (exit 1).

## Modelling Boundaries (do not over-claim)

- Dates are integer day indices. Month portions are represented by window durations, not by a real calendar; leap years and locale calendars are out of scope.
- One subscription, three Todos, two mutations. Larger fan-out and longer histories are not explored.
- The interval predicate assumes every Todo is Rule-based. Archived and skipped Todos are not modelled; the document excludes them from the candidate set.
- **Known code divergence**: none outstanding for the modelled paths. The production callable now derives each chained Todo's intent from its stored intent and scopes a solo request to the target only.
- **Shift mode ABI**: `TodoScheduleShiftPayload.mode` (`soloRelative`, `soloPinned`, `chain`) is carried through the durable operation to `commitChainShift`. Payloads without `mode` read as `chain`. The scope and the intent derivation both depend on it; a client that omits it gets chain behavior.
- The legacy `pinned` chainIntent branch is modelled only as "the target keeps pinned intent at the requested dates".
- Persistence, LWW merge, and offline queue replay are not modelled. The read-time predicate is assumed to run on the latest list.
- `occurred_on` is modelled as a state value; storage encoding is not modelled.

## Maintenance and Updates

If the fuzzy-date behavior changes:

1. Update `FuzzyDateScheduler.tla` and the `.cfg` scenario.
2. Prove the model still fails on a broken copy under `/tmp`; never edit the checked-in spec for that proof.
3. Run `check.sh` and update the sync commit and state count above.
