---
name: formal-date-scheduler
description: "Formally verify the schedule shift rules (chain suffix and tie-break, intent derivation, solo relative accumulation, no past windows after a shift, occurred_on as record-only) and custom selection resolution with TLA+, and export TLC traces that the Swift and Node replay tests run against the real code."
---

# Formal Date Scheduler Verification

Use this skill whenever changes are made to `ScheduleShiftService`, `DataModelSchedulePolicy` (`shiftSoloIntent`, `applyShiftWindow`), the chain-shift planner (`planChainShiftCommit`, `selectShiftScope`, `shiftedIntentForExisting`, `sortChainCandidates` in `functions/src/lifecycle-shift.js`, `commitChainShift` in `functions/src/chain-shift.js`), or the server selection resolver (`resolveCustomSelection` in `functions/src/lifecycle-selection.js`).

The model is the shared formal-trace contract (lane brief 2026-11-22, "Shared contract: formal trace file"). It is a hand-written description, so on its own it proves only that the rules agree with each other. The link to the real code is the trace export: every trace in `parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc/` is a behaviour TLC checked, and the Swift and Node replay tests drive the real functions with it and compare the whole Todo state after every step.

## What is Modelled

Four Todos: `t1`, `t2`, `t3` are Guide Todos of one subscription, `t4` is a custom Todo. `sort_order` is t1 = 2, t2 = t3 = 1, so a shared start is ordered by `sort_order` and then by id. Three initial scenarios:

- `tie`: t1..t3 share start 0, so the tie-break decides every chain scope. t4 starts first (-1..0), so no Guide chain reaches it.
- `spread`: a past Guide Todo and a past custom Todo, today = 2.
- `edge`: windows that end on today, so a 1-day shift lands on the floor (accepted) or one day past it (refused).

Actions, every interleaving up to `MaxSteps = 4`:

- **Complete(t, occurredOn)**: pending -> done, occurredOn null, 0 or 5.
- **Revert(t)**: done -> pending, occurredOn cleared.
- **ShiftSolo(t, delta, relative | pinned)**, delta in {-7, -1, 1, 7}, pending target only.
- **ShiftChain(t, delta)**, pending Guide target only. The scope follows the contract text: the target and every Todo after it in (window.start ASC, sort_order ASC, id ASC), any kind and any status.
- **Refusal**: a shift where any Todo it would move ends before today is recorded as refused (`ok: false`, `past_window`), and nothing changes.

Ghost state: `pre` (the Todos before the last step), `last` (the step and whether it was accepted), `base` (the window each Todo was created with) and `lostBase` (a solo relative shift dropped a pinned intent without an anchor).

### Where the code is expected to differ from the contract

- The chain suffix follows the contract text, so a done Todo or a custom Todo after the target moves with the chain. Both codes keep only pending Todos of the target's subscription: Node `commitChainShift` filters `status === "pending"` candidates of one `subscription_id`, and Swift `shiftWithChain` filters `status.isActive` Todos with the target's `guideId` and `subscriptionId`. 46 of the 300 traces have such a chain step, and the replays report the difference.

### Rules beyond the contract (both codes agree, so the model follows them)

- A solo shift of a custom Todo always pins, in relative mode too. Node pins a single row with no `guide_id` and no `subscription_id`. Swift has `shiftCustomTodo`, which pins.
- A solo relative shift over a pinned intent drops the pin and starts `relativeOffset(delta)` when no anchor is known. Node: `soloRelative` passes `existing = null`. Swift: `shiftSoloIntent` falls through to `.relativeOffset(offset)`. With an anchor, both re-measure the offset from the anchor baseline (the pinned bridge); the model does not cover that case.
- Not modelled because the codes disagree, and not in any exported trace:
  - a chain shift of a custom Todo: Node pins it alone, Swift returns `[]`.
  - a shift of a done target: Node refuses it with `target_not_pending`, and Swift's `shiftSolo` does not check.
  - a zero delta: Swift returns `[]`.

## Invariants Proven

None of them calls an action helper (`Moved`, `SortsBefore`, `ChainScope`, `ChainIntent`, `SoloIntent`) or trusts a value the action computed. Each one compares the state with the ghost pre-state and a definition written from the contract. The chain order is written a second way, as a lexicographic `KeyLess` over `<<start, sort_order, id>>`. Literal `ASSUME` examples pin it, including "a same-start Todo with a lower sort_order is not in the suffix". The action instead sorts by rank and slices.

Core pass (`FuzzyDateScheduler.cfg`):

1. **WindowWellFormed**: every window has `start <= end`.
2. **PendingHasNoOccurrence**: a pending Todo has no occurredOn.
3. **StatusWriteKeepsSchedule**: complete and revert are always accepted. They write only the target's status and occurredOn, and never move a window or an intent.
4. **RefusedStepKeepsState**: a refused step changes nothing.
5. **ShiftKeepsStatus**: a shift never writes status or occurredOn.
6. **NoPastWindowAfterShift**: after an accepted shift, no window that moved ends before today, chain successors included. An untouched past Todo is legal.
7. **RefusalOnlyWhenPast**: a shift is refused only when a Todo it would move would end before today. With 6, this pins the rule in both directions.
8. **ChainMovesExactSuffix**: an accepted chain shift moves exactly the contract suffix, each member once by delta, and leaves every other Todo untouched.
9. **SoloMovesOnlyTarget**: an accepted solo shift moves the target by delta and nothing else.
10. **ChainIntentRule**: none -> relativeOffset(delta), relativeOffset(x) -> relativeOffset(x + delta), pinned(s, e) -> pinned(s + delta, e + delta), stated as differences against the pre-state.
11. **SoloIntentRule**: pinned mode and every custom Todo pin the new window. Relative mode on a Guide Todo adds delta to an existing relativeOffset (d0cd4a28) and otherwise starts at delta.
12. **IntentExplainsWindow**: a state invariant that holds in every state, whatever the history. A pinned intent is the window. relativeOffset(x) is the created window moved by x. No intent is the created window. Todos with `lostBase` are exempt.

Selection pass (`SelectionResolver.cfg`): every today anchor `0..6`, every first weekday `1..7`, every real month length `28..31`, one step each.

13. **SelectionWindowWellFormed**: every resolved selection window has `start <= end`.
14. **SelectionPrecisionAgrees**: today/tomorrow/date -> `day`, thisWeek/nextWeek -> `week`, month all -> `month`, month portion -> `monthPortion`, stated apart from the action's helper.
15. **SelectionWeekLengthSeven**: a week selection spans exactly 7 days.
16. **SelectionWeekStartNormalised**: the week begins on `firstWeekday`, today falls inside it, and nextWeek is exactly 7 days later.
17. **SelectionSingleDayAnchored**: today and tomorrow resolve to that single day.
18. **SelectionMonthPortionBoundaries**: early = 1-10, mid = 11-20, late = 21..month end, all = 1..month end, date = the chosen day.
19. **SelectionMonthLengthRange**: a month selection uses a real month length (28..31).

### What the old model got wrong (fixed 2026-11-22)

- The chain tie-break was inverted: it included a same-start Todo with a lower `sort_order`. The code excludes it.
- A solo relative shift replaced the offset. Since d0cd4a28 the code adds to it.
- `ChainScopeExact`, `ChainIntentRule`, `SoloScopeExact` and the three interval-status implications restated the action's own formula, so a wrong action could not fail them. `ResolveProducesProject` and `AnchorContained` checked `Project` against itself.
- There was no today, no refusal and no custom Todo. Anchors were one constant.

The interval-status predicate (`IntervalStatus.swift`) and anchor resolution (`ScheduleResolver*.swift`, `ScheduleRule.swift`) are no longer modelled, so they left `coverage.txt`. Their old invariants were definitional, and the Swift unit tests check those functions. `ViolatedNotBlocked` is subsumed by **RefusalOnlyWhenPast**: the past floor is the only reason a shift is refused.

## How to Run

```bash
.agents/skills/formal-date-scheduler/check.sh            # both passes, about 80 s
.agents/skills/formal-date-scheduler/mutations.sh        # 22 mutants, about 7 min
.agents/skills/formal-date-scheduler/export-traces.sh    # rewrites FormalTraces/tlc/, about 20 s
```

Toolchain: Java (`$JAVA`, else `java` on PATH, else the old Homebrew openjdk@17 path), and `tla2tools.jar` (`$TLA2TOOLS`, else `~/.local/share/tla/tla2tools.jar`, else the TLA+ Toolbox copy). The export pins tla2tools 2.19 (sha256 `936a2620…0e88`, from https://github.com/tlaplus/tlaplus/releases) and Node for the converter.

check.sh exit codes:

- **Exit 0**: every invariant holds in both passes.
- **Exit 1**: an invariant is violated. `/tmp/formal-date-scheduler-out/report.md` names the failing pass and carries the shortest counterexample trace.
- **Exit 2**: the toolchain is missing. Report the check as blocked, and do not claim verification.

State counts against the code at 77aa302c: core 1,601,361 distinct (5,508,379 generated, depth 5), selection 1,667 distinct (depth 2).

## Proving the Check Can Fail

Never edit the checked-in spec to make it fail. `mutations.sh` reads `mutations.txt`. For each block it copies this folder to a temp dir under /tmp and applies one mutation to the behaviour (never to the invariant). It keeps only the named invariant in that pass's cfg and runs the copy's `check.sh`. It requires exit 1, and it requires TLC to name that invariant as violated. A parse error or the wrong invariant fails the proof. So does an invariant with no mutant. Result on 77aa302c, every row exit 1 and named:

| Invariant | Mutation |
|-----------|----------|
| WindowWellFormed | a shift leaves the window end behind |
| PendingHasNoOccurrence | revert keeps occurred_on |
| StatusWriteKeepsSchedule | complete clears the shift intent |
| RefusedStepKeepsState | a refused shift still moves the target |
| ShiftKeepsStatus | a solo shift marks the target done |
| NoPastWindowAfterShift | chain checks the past floor on the target only |
| NoPastWindowAfterShift | solo never refuses a past window |
| RefusalOnlyWhenPast | the floor refuses end = today (`<=` for `<`) |
| ChainMovesExactSuffix | tie-break inverted: a same-start Todo with a lower sort_order joins the chain (the old model's mistake) |
| ChainMovesExactSuffix | id tie-break inverted |
| SoloMovesOnlyTarget | solo also moves same-start siblings |
| ChainIntentRule | chain relativeOffset replaces instead of adds |
| SoloIntentRule | solo relative offset replaces instead of adds (the bug fixed in d0cd4a28) |
| IntentExplainsWindow | chain leaves a pinned intent end behind |
| IntentExplainsWindow | solo relative offset replaces instead of adds |
| SelectionWindowWellFormed | tomorrow ends on today |
| SelectionPrecisionAgrees | a week selection reports day precision |
| SelectionWeekLengthSeven | thisWeek ends one day early |
| SelectionWeekStartNormalised | week start ignores the 1-based firstWeekday |
| SelectionSingleDayAnchored | today resolves to tomorrow |
| SelectionMonthPortionBoundaries | early portion ends on day 9 |
| SelectionMonthLengthRange | a 27-day month enters the input domain (SelectionResolver.cfg) |

## Trace Export

`export-traces.sh` runs TLC `-simulate` over `TraceExport.cfg`: 300 behaviours, seed 20310106, one worker, `MaxSteps = 4`. Every core invariant is checked on every simulated state. At depth 4 the `ExportTrace` operator prints the trace as one JSON line in the contract shape; the JSON is built in TLA+ (`TraceJson`), so no TLA value parser is involved. TLC evaluates the operator on every successor of the last state, so the converter groups lines that share the first three steps and keeps the one with the smallest sha256. It then checks the shape (version 1, contract actions only, a full Todo state after every accepted step, `past_window` on every refusal). It requires at least 200 traces and at least one refusal. It names each file `tlc-` plus the first 16 hex digits of its sha256, writes one compact line per file, and replaces the earlier exported files. A rerun with the same jar writes the same bytes.

Trace conventions: `epoch` 2031-01-06 (a Monday), day N = epoch + N. Windows are inclusive. `intent` null is "no intent". A refused step's `expect` is `{"ok": false, "error": "past_window"}` (Node: `window_end_before_today`). Current export: 300 traces, 277 refused steps.

## Modelling Boundaries (do not over-claim)

- Days are integers, and offsets are day counts. Month and year components, calendar clamping, inclusive-end shifting across month ends (`shiftInclusiveEnd`), time zones, and the server's UTC-12 "earliest civil today" are not modelled. The trace replays with real calendars, and step 4 of the plan (random calendar and time-zone comparison), cover those.
- One subscription and one subject member. Skipped, archived and deleted Todos, cross-subscription candidates, `selectShiftScope`'s legacy full-list request, stale `updated_at` conflicts, anchor conflicts, persistence, LWW merge and offline queue replay are not modelled.
- Anchors are abstract: `base` is the created window. The anchor replay (`replaysStoredWindow`, `shiftWindowFromAnchor`, the pinned bridge) is not modelled. The traces carry no anchors, so the replays run the no-anchor path, which shifts from the stored window.
- `today` is fixed within a behaviour. A day passing between steps is not modelled.
- Selection dates are abstract: the month is `[monthStart, monthStart + monthLength - 1]` and `day % 7` is the weekday. Validation (`isStrictCivilDate`, the `now ± 2 days` guard, input ranges) and `resolveCustomWindow`'s pinned path are not modelled; `functions/test/lifecycle-selection.test.js` and `functions/test/lifecycle-selection-invariants.test.js` check them.

## Verified Code & Commit Sync

- Covered files: `coverage.txt`.
- Re-run against those files at `77aa302c` (origin/dev/build, 2026-11-22). The `sync` line still reads `5421f22` because `scripts/verify/check-formal-sync.test.js` ("real history") takes its sha from `coverage.txt` and expects `79d5d85a` to count as drift. Move it after that test pins `5421f22` as a literal.

## Maintenance and Updates

If the shift or selection behaviour changes:

1. Update `FuzzyDateScheduler.tla` and the cfgs to the new rule.
2. Run `check.sh`, then `mutations.sh`. Add a mutant for every new invariant.
3. Run `export-traces.sh` and commit the regenerated traces with the model.
4. Update the state counts above and the `sync` line in `coverage.txt`.
