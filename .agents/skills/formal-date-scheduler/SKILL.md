---
name: formal-date-scheduler
description: "Formally verify fuzzy date resolution invariants (window well-formedness, occurred_on as record-only, read-time interval predicate, chain scope and intent derivation, client selection resolution) using TLA+ model checking."
---

# Formal Date Scheduler Verification

Use this skill whenever changes are made to `ScheduleResolver`, `DateSelection`, `IntervalStatus` / `ScheduleIntervalEvaluator`, `ScheduleShiftService`, the chain-shift planner (`planChainShiftCommit`, `selectShiftScope`, `shiftedIntentForExisting`, `sortChainCandidates`, `validateChainIntent` in `functions/src/lifecycle-shift.js`), or the server selection resolver (`resolveCustomSelection` in `functions/src/lifecycle-selection.js`), or when validating a fuzzy-date contract before implementation.

## What is Verified

The TLA+ model checks every interleaving of:

- Resolve: recompute a window from anchor, duration, and target alignment.
- Complete: pending -> done with an optional occurrence date.
- Revert: done -> pending, clearing the occurrence date.
- Solo shift: relative or pinned, target only.
- Chain shift: the chronological suffix from a target, one delta, per-Todo intent derivation.
- Selection resolve: turn a client selection (today, tomorrow, thisWeek, nextWeek, month with portion all/early/mid/late/date) into a window and a precision. It runs as a separate pass (`Mode = "selection"`), one exhaustive step per input.

### Core Invariants Proven

1. **WindowWellFormed**: every window in the model has `start <= end`. Catches a negative duration or a sign error.
2. **ResolveProducesProject**: a resolve step computes the window from the anchor and duration, independent of status. Catches a broken projection.
3. **OrderingCoversTodos**: the configured Todo set matches the ordered sequence.
4. **AnchorContained**: an unshifted window contains its anchor. Covers due date, birth date, school entry, and wedding anchors, which all resolve from the same anchor plus rule shape.
5. **OccurrenceWriteKeepsSchedule**: complete and revert never move the window or the shift intent. This is the "`occurred_on` is record-only" contract.
6. **PendingHasNoOccurrence**: a pending Todo carries no occurrence date. Catches a revert that forgets to clear `occurred_on`.
7. **ViolatedImpliesShortGap / SatisfiedImpliesGapMet / UnknownImpliesNoPredecessor**: the model's derived status satisfies the three defining implications of the pair predicate. The badge is derived, never stored; the model has no stored badge variable.
8. **ViolatedNotBlocked**: a violated badge never disables a write. This is the "min-interval hard block removed" contract. It does not forbid two close occurrences; the product promise is a visible badge.
9. **ChainScopeExact**: a chain shift updates exactly the chronological suffix, once each, with one delta, and leaves every other Todo untouched. The tie-break is modelled as `(windowStart, sortOrder, todoId)`.
10. **ChainIntentRule**: each chained Todo follows the three-case intent derivation: none -> relativeOffset(delta), relativeOffset(existing) -> relativeOffset(existing + delta), pinned -> pinned(start + delta, end + delta).
11. **SoloScopeExact**: a solo shift moves only the target and sets only its intent (relativeOffset for mode 1, pinned for mode 2).

### Selection Invariants Proven

The selection pass (`SelectionResolver.cfg`) explores every declared input once: every today anchor `0..6`, every first weekday `1..7`, and every real month length `28..31`.

12. **SelectionWindowWellFormed**: every resolved selection window has `start <= end`.
13. **SelectionPrecisionAgrees**: today/tomorrow/date -> `day`, thisWeek/nextWeek -> `week`, month all -> `month`, month portion -> `monthPortion`. The expected mapping is stated independently from the action's own helper.
14. **SelectionWeekLengthSeven**: a week selection spans exactly 7 days (`end - start = 6`).
15. **SelectionWeekStartNormalised**: the week begins on `firstWeekday` (1..7), today falls inside it, and nextWeek is exactly 7 days later.
16. **SelectionSingleDayAnchored**: today and tomorrow resolve to that single day.
17. **SelectionMonthPortionBoundaries**: early = 1-10, mid = 11-20, late = 21..month end, all = 1..month end, date = the chosen day; the end uses the abstract month length.
18. **SelectionMonthLengthRange**: a month selection is expressed against a real month length (28..31).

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
  - `functions/src/lifecycle-shift.js` (`planChainShiftCommit`, `selectShiftScope`, `shiftedIntentForExisting`, `sortChainCandidates`, `validateChainIntent`)
  - `functions/src/lifecycle-dates.js` (`isStrictCivilDate`, the planner's civil-date guard)
  - `functions/src/lifecycle.js` (re-exports `isStrictCivilDate`)
  - `functions/src/chain-shift.js` (calls the planner)
  - `functions/src/lifecycle-selection.js` (`resolveCustomSelection`, `resolveCustomWindow`)
- **Sync commit**: `5421f22`, the dev/build tip this branch was rebased onto and the last commit touching these files. The check was re-run on the rebased branch after it; `git log 5421f22..HEAD -- <covered files>` is empty. If it is non-empty, re-run the check before claiming verification.
- **Model scope**: core - 3 Todos, `MaxSteps = 4`, deltas `{1, 7}`, occurrence days `{0, 3, 7, 14, 30}`. Selection - `MaxSteps = 1`, today anchors `0..6`, first weekdays `1..7`, month lengths `{28, 29, 30, 31}`, days `{1, 28, 29, 30, 31}`.
- **State count**: core 187,669 distinct (554,101 generated, depth 5); selection 1,667 distinct (1,667 generated, depth 2). Both on `5421f22`.

## How to Run

```bash
.agents/skills/formal-date-scheduler/check.sh
```

- **Exit 0**: all invariants hold across every explored interleaving.
- **Exit 1**: an invariant is violated. `/tmp/formal-date-scheduler-out/report.md` names the failing pass and carries the shortest counterexample trace; per-pass TLC output is in `/tmp/formal-date-scheduler-out/core/tlc.log` and `/tmp/formal-date-scheduler-out/selection/tlc.log` (combined in `tlc.log`).
- **Exit 2**: toolchain missing (`tla2tools.jar` or Java). Report as blocked; do not claim verification.

The script runs two TLC passes over one module and is self-contained.

## Proving the Check Can Fail

Never edit the checked-in spec to make it fail. Copy the directory to `/tmp`, break one behavior, and run the copy's `check.sh`:

- Flatten `ChainIntent` to `relativeOffset(delta)` for every member -> `ChainIntentRule` fails (exit 1).
- Make `Revert` keep `occurredOn` -> `PendingHasNoOccurrence` fails (exit 1).
- Make `Scope` use `start > target.start` only -> `ChainScopeExact` fails (exit 1).
- Make the `early` month portion end at `monthStart + 8` -> `SelectionMonthPortionBoundaries` fails (exit 1).

## Modelling Boundaries (do not over-claim)

- Dates are integer day indices. Intent offsets are scalar day deltas. `DateComponents`, calendar arithmetic, and pinned precision are not modelled; component-wise accumulation and calendar clamping are checked by the Swift and Node tests, not here.
- One subscription, three Rule-based Todos, four mutations. Custom Todos, skipped and archived Todos, multiple subscriptions, and cross-subscription candidates are not modelled.
- Chain tie-break is `(window_start ASC, sort_order ASC, todo_id ASC)`, matching `sortChainCandidates` and `ScheduleShiftService.windowStartThenSortOrder` as settled in `63127cb` and recorded in `docs/data-model-decisions.md` (tie-break entry) and `docs/architecture/Todo.md`. `created_at` no longer decides chain scope on either side, so the earlier doc-vs-doc conflict is closed.
- Every modelled Todo has a `sort_order`. The `sort_order` missing branch (treated as `Int.max`, ordered last) is checked by `functions/test/lifecycle.test.js`, not here.
- `selectShiftScope` also accepts a legacy full-list request when the target is not first; the model covers only the suffix contract, which is what the planner writes.
- `occurred_on` is modelled as a state value; storage encoding is not modelled.
- Persistence, LWW merge, and offline queue replay are not modelled. The read-time predicate is assumed to run on the latest list.
- Selection dates are abstract: the selected month is `[monthStart, monthStart + monthLength - 1]` with `monthLength` in 28..31. Which year and month has which length, leap years, and month-end clamping are not modelled. `functions/test/lifecycle-selection.test.js` and `functions/test/lifecycle-selection-invariants.test.js` check them against real `Date` arithmetic.
- The selection model takes `day % 7` as the weekday, folding the real epoch offset into that constant shift. The normalisation formula is verified up to translation; the real calendar mapping is checked by the Node tests above.
- `isStrictCivilDate` string parsing, the `now ± 2 days` client-anchor guard, `firstWeekday` range, and the month `year`/`month`/`day` ranges are validation, not scheduling, and are not modelled: the selection pass enumerates valid requests only. `functions/test/lifecycle-selection.test.js` checks the rejection paths.
- The selection pass enumerates only valid inputs, so a rejected request has no modelled state; the model proves the resolved-window contract, not the error-code taxonomy or guard order.
- Selection resolution is a pure function of its inputs and does not touch Todo state, so `Mode` runs it as a separate one-step family instead of interleaving it with the Todo actions.
- `resolveCustomWindow` delegates to the modelled `resolveCustomSelection` whenever a selection is present. Its pinned-window path (`selection == null`: strict dates, `start <= end`, legacy precision `day`/`week`/`month`) and the `dueAt` day-precision guard, which applies to both paths, are not modelled; `functions/test/lifecycle-selection-invariants.test.js` checks them.
- `functions/test/lifecycle-selection-invariants.test.js` is not yet in `functions/package.json`'s `test` script; run it explicitly with `cd functions && node --test test/lifecycle-selection-invariants.test.js`.

## Maintenance and Updates

If the fuzzy-date behavior changes:

1. Update `FuzzyDateScheduler.tla` and the `.cfg` scenario.
2. Prove the model still fails on a broken copy under `/tmp`; never edit the checked-in spec for that proof.
3. Run `check.sh` and update the sync commit and state count above.
