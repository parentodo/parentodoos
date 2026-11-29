---
name: formal-date-scheduler
description: "Formally verify the schedule shift rules (chain suffix and tie-break, intent derivation, solo relative accumulation, no past windows after a shift, the refusal reasons decided 2026-11-22, occurred_on as record-only and never in the future) and custom selection resolution with the create-time past refusal, with TLA+, and export TLC traces and the full core state graph that the Swift and Node replay tests run against the real code."
---

# Formal Date Scheduler Verification

Use this skill whenever changes are made to `ScheduleShiftService`, `DataModelSchedulePolicy` (`shiftSoloIntent`, `applyShiftWindow`), the chain-shift planner (`planChainShiftCommit`, `selectShiftScope`, `shiftedIntentForExisting`, `sortChainCandidates` in `functions/src/lifecycle-shift.js`, `commitChainShift` in `functions/src/chain-shift.js`), the server selection resolver (`resolveCustomSelection` in `functions/src/lifecycle-selection.js`), the Swift no-past floor (`ScheduleEditViewModel+Feasibility.swift` and `ScheduleEditViewModel+Execution.swift`: the shift service takes `today` but never reads it, so the floor lives in the view model), or Complete and Revert (`FamilyDataStore+TodoToggle.swift`). Node has no Complete or Revert path: a completion is a client Firestore write that `firestore.rules` checks.

The model is the shared formal-trace contract (lane brief 2026-11-22, "Shared contract: formal trace file"), with the chain scope as corrected in round 2: "Chain suffix = pending Todos of the same Guide subscription after the target in (window.start, sortOrder, id) order; done and custom Todos stay put. Custom Todo solo shifts are pinned." The schedule shift rules catalog on branch formal/rules-catalog names these SR-060, SR-061 and SR-062. It is a hand-written description, so on its own it proves only that the rules agree with each other. The link to the real code is the trace export: every trace in `parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc/` is a behaviour TLC checked, and the Swift and Node replay tests drive the real functions with it and compare the whole Todo state after every step.

## What is Modelled

The owner decided the open shift rules on 2026-11-22 (catalog `docs/policies/domain/schedule-shift-rules.md`, "결정됨"). The model states each decision in its scope before the code does it, so a replay fails where the code is behind; the Node replay lists those steps in `KNOWN_DIFFERENCES` with the rule id and decision.

Four Todos: `t1`, `t2`, `t3` are Guide Todos, `t4` is a custom Todo. Guide subscriptions are the constant set `{s1, s2}`; every Guide Todo has one and the custom Todo has none (`subscription: null` in the traces, an `ASSUME` per SR-060). `sort_order` is t1 = 2, t2 = t3 = 1, so a shared start is ordered by `sort_order` and then by id. Seven initial scenarios:

- `tie`: t1..t3 share start 0 and subscription s1, so the tie-break decides every chain scope. t4 starts first (-1..0), so no chain order puts it after a Guide target.
- `split`: the `tie` windows with t1 in s2. A chain from t2 or t3 leaves t1 behind, and a chain from t3 by -7 is accepted although t1 would end before today (in `tie` the same step is refused).
- `spread`: a past Guide Todo and a past custom Todo, today = 2. t2 is in s2, so a chain from t1 skips t2 and the custom t4.
- `edge`: windows that end on today, so a 1-day shift lands on the floor (accepted) or one day past it (refused).
- `serverAhead`, `serverBehind`, `serverFar`: the `edge` windows with a server date one day after, one day before, and two days after the client's civil today (Q-03). The floor uses the client today; `serverFar` is outside the accepted 1 day, so every shift there is refused.

Actions, every interleaving up to `MaxSteps = 4`:

- **Complete(t, occurredOn)**: pending -> done, occurredOn null, 0 or 5. An occurredOn after today is refused (`future_occurrence`, Q-06, SR-090); today and past days are accepted.
- **Revert(t)**: done -> pending, occurredOn cleared.
- **ShiftSolo(t, delta, relative | pinned)**, delta in {-7, -1, 1, 7}, any target. A done target is refused (`not_pending`, owner decision 2026-11-22: "refuse, as the server") and nothing moves, in the same refusal order as ShiftChain.
- **ShiftChain(t, delta)**, any target. A done target is refused (`not_pending`, decision 2026-11-22, SR-045) and nothing moves. A custom target moves alone and pins its new window (decision 2026-11-22, SR-067). For a pending Guide target the scope is the corrected contract: the target and the pending Todos of the same Guide subscription after it in (window.start ASC, sort_order ASC, id ASC). Done Todos, custom Todos and other subscriptions stay put. This is what both codes do: Node `commitChainShift` queries the target's `subscription_id` and keeps `status === "pending"`; Swift `shiftWithChain` keeps `status.isActive` (pending only) with the target's `guideId` and `subscriptionId`.
- **ShiftChain pinned**: a chain request with a pinned chainIntent (the target's window moved by delta) is refused (`invalid_chain_intent`, Q-05, SR-065). The refusal does not depend on the target or the delta, so one instance (t2, +7) stands for all and does not crowd the traces.
- **Today range (Q-03, SR-006)**: a shift carries the client's civil today; when it is more than one day from the server date the shift is refused (`today_out_of_range`). Otherwise the floor uses the client today. Since 2026-11-25 (lane fix/server-q03-zone) the server derives that day itself: the request names the device's IANA time zone, and the server takes the civil date of its own clock in that zone when it evaluates the request (`shiftCivilToday`, `functions/src/client-civil-today.js`). No real zone is more than a day from the server date, so `today_out_of_range` stands for a request whose day the server cannot read. The Node replays send a zone that is no IANA id for it (`invalid_client_time_zone`, refused at the same point, after the chain intent and before any Todo read, with nothing written), and otherwise a server clock and zone whose civil date is the trace's today (`formal-replay-harness.js` `clockFor`).
- **Refusal**: a refused step is recorded with its reason (`ok: false`, `error`), and nothing changes. A shift where any Todo it would move ends before the client today is refused with `past_window` (Q-02, SR-080). A Todo the chain does not move never causes a refusal. When several reasons apply, the first in this order wins: `invalid_chain_intent`, `today_out_of_range`, `not_pending`, `past_window`. The order is derived from the server (request checks, then the target's status, then the floor), not decided by the owner; a code lane that picks another order changes the error of the overlapping steps.

Ghost state: `pre` (the Todos before the last step), `last` (the step and whether it was accepted), `base` (the window each Todo was created with) `lostBase` (a solo relative shift dropped a pinned intent without an anchor) and `preLostBase` (`lostBase` before the last step).

### Rules beyond the contract (both codes agree, so the model follows them)

- A solo shift of a custom Todo always pins, in relative mode too. Node pins a single row with no `guide_id` and no `subscription_id`. Swift has `shiftCustomTodo`, which pins.
- A solo relative shift over a pinned intent drops the pin and starts `relativeOffset(delta)` when no anchor is known. Node: `soloRelative` passes `existing = null`. Swift: `shiftSoloIntent` falls through to `.relativeOffset(offset)`. With an anchor, both re-measure the offset from the anchor baseline (the pinned bridge); the model does not cover that case.
- Decided 2026-11-22 and now modelled: a chain shift of a custom Todo moves it alone, pinned (SR-067), and a chain shift of a done target is refused (SR-045). Node and Swift `shiftWithChain` both do this (Swift since fix/ios-chain-target, `002c140b`: `targetNotPending`, then the pinned custom move). A solo shift of a done target is refused with `not_pending` (Node refuses it with `target_not_pending`; Swift's `shiftSolo` still moves it, so its replays list it; modelled in round 5 of the state-graph lane, 2026-11-23).
- Not modelled, and not in any exported trace:
  - a zero delta: Swift returns `[]`. 17cc7ba3 made a zero solo relative shift a no-op on Node too (its message says the planner wrote `relativeOffset(0)` before), and 771590e6 reverted it, so the covered files carry neither change.

### Known code-vs-decision differences outside the model (owner decisions 2026-11-22)

- Custom Todo month or year shift (Q-10, its whole-month exception, OD-2): the start moves by the month rule and the window keeps its length in days, except that a whole-calendar-month window moved to a new start on a 1st becomes the whole month of the new start, whatever the offset form (month, year, or the day offset iOS sends). Days are integers in this model and offsets are day counts, so this rule is outside it (see Modelling Boundaries): no state, action or invariant changes. The server does it since lane fix/server-custom-month (2026-11-23): `planChainShiftCommit` in `functions/src/lifecycle-shift.js` gives a Custom Todo the day-count end, or the whole-month end, in place of `shiftInclusiveEnd`; Guide Todos are unchanged. The 9 `custom-month-end` parity vectors now agree with iOS. iOS `shiftCustomTodo` still moves by whole days (`addDays`) and has no whole-month exception, so a whole-month Custom window moved to a 1st still differs (iOS optimistic 03-01..03-28, server 03-01..03-31). The iOS fix is a separate lane.

## Invariants Proven

None of them calls an action helper (`Moved`, `SortsBefore`, `ChainScope`, `ChainIntent`, `SoloIntent`). Each one compares the state with the ghost pre-state and a definition written from the contract. Besides the Todos, the action writes two values the invariants read: the step record `last`, and the `lostBase` flag that invariant 12 reads. Invariant 13 checks every `lostBase` write against the pre-state and the recorded step, so the action cannot widen the exemption. The chain order is written a second way, as a lexicographic `KeyLess` over `<<start, sort_order, id>>`. Literal `ASSUME` examples pin it, including "a same-start Todo with a lower sort_order is not in the suffix". The action instead sorts by rank and slices.

Core pass (`FuzzyDateScheduler.cfg`):

1. **WindowWellFormed**: every window has `start <= end`.
2. **PendingHasNoOccurrence**: a pending Todo has no occurredOn.
3. **StatusWriteKeepsSchedule**: complete and revert write only the target's status and occurredOn, and never move a window or an intent. The one refusal is a Complete whose occurredOn is after today (`future_occurrence`); every revert is accepted.
4. **RefusedStepKeepsState**: a refused step changes nothing.
5. **ShiftKeepsStatus**: a shift never writes status or occurredOn.
6. **NoPastWindowAfterShift**: after an accepted shift, no window that moved ends before today, chain successors included. An untouched past Todo is legal.
7. **RefusalOnlyWhenPast**: a `past_window` refusal happens only when a Todo the shift would move would end before today. With 6, this pins the rule in both directions.
8. **ChainMovesExactSuffix**: an accepted chain shift moves exactly the contract suffix (the pending Todos of the target's subscription from the target on), each member once by delta, and leaves every other Todo untouched: done Todos, custom Todos and other subscriptions included. A custom target moves alone.
9. **SoloMovesOnlyTarget**: an accepted solo shift moves the target by delta and nothing else.
10. **ChainIntentRule**: none -> relativeOffset(delta), relativeOffset(x) -> relativeOffset(x + delta), pinned(s, e) -> pinned(s + delta, e + delta), stated as differences against the pre-state. A custom Todo pins its new window.
11. **SoloIntentRule**: pinned mode and every custom Todo pin the new window. Relative mode on a Guide Todo adds delta to an existing relativeOffset (d0cd4a28) and otherwise starts at delta.
12. **IntentExplainsWindow**: a state invariant that holds in every state, whatever the history. A pinned intent is the window. relativeOffset(x) is the created window moved by x. No intent is the created window. A Todo with `lostBase` is exempt from the relativeOffset case only.
13. **LostBaseOnlyOnPinDrop**: `lostBase` is never cleared, and it is set only by an accepted relative solo shift of a Guide Todo whose intent was pinned before the step. Before round 3 the action could set it on any step and switch invariant 12 off for that Todo (review formal-fm-r1, should-fix 3).
21. **ShiftRefusalReason**: every shift outcome has exactly one reason, read from the pre-state and the recorded request in the order above: pinned chain -> `invalid_chain_intent`; client today more than one day from the server date -> `today_out_of_range`; target not pending -> `not_pending`; a moved Todo would end before the client today -> `past_window`; otherwise accepted. "Accept anyway" and "refuse anyway" both fail it.
22. **OccurrenceNotInFuture**: no Todo records an occurredOn after today (Q-06). Past days are allowed.

Selection pass (`SelectionResolver.cfg`): every today anchor `0..6`, every first weekday `1..7`, every real month length `28..31`, one step each. These invariants predate the rewrite and mostly restate the resolver's formulas (`SelectionMonthPortionBoundaries` repeats `SelectionWindow`, `SelectionPrecisionAgrees` reorders `SelectionPrecisionOf`), so they prove the formulas agree with each other, not with the code. The link to the code is `functions/test/lifecycle-selection.test.js` and `functions/test/lifecycle-selection-invariants.test.js`; no trace covers selection.

14. **SelectionWindowWellFormed**: every resolved selection window has `start <= end`.
15. **SelectionPrecisionAgrees**: today/tomorrow/date -> `day`, thisWeek/nextWeek -> `week`, month all -> `month`, month portion -> `monthPortion`, written as a second formula beside the action's helper.
16. **SelectionWeekLengthSeven**: a week selection spans exactly 7 days.
17. **SelectionWeekStartNormalised**: the week begins on `firstWeekday`, today falls inside it, and nextWeek is exactly 7 days later.
18. **SelectionSingleDayAnchored**: today and tomorrow resolve to that single day.
19. **SelectionMonthPortionBoundaries**: early = 1-10, mid = 11-20, late = 21..month end, all = 1..month end, date = the chosen day.
20. **SelectionMonthLengthRange**: a month selection uses a real month length (28..31).
23. **SelectionNoPastWindow**: a create, a window edit or a late drain is accepted only when its window ends on or after the day the server checks it (Q-01, SR-074; Q-08, SR-073). The window is always resolved against the day the user chose the selection, so a late-drained week keeps the chosen week's preview window (17 catches a week recomputed from the drain day).
24. **SelectionRefusalOnlyWhenPast**: such a create is refused only when its window ends before that day; a window that ends on it is accepted.
25. **GuideAddSkipsEnded**: adding a Guide makes exactly the items that do not end before today (Q-11, SR-029). Items: ended yesterday (not made), ends today (made), started before today and ends later (made), all future (made).
26. **GuideAddCountMatches**: the saved count the screen shows equals the number of Todos made. The action computes the two in two places, as `TodoRepositoryGuides.swift` and `GuideDetailView.swift` do.

The selection pass now also covers today 15 and 25 (so this month's early portion and a chosen day can be past) and drain lags 0, 1, 2 and 8 days. Like 14 to 20, 23 to 26 have no trace: the replays do not drive create, edit, drain or Guide add.

### What the old model got wrong (fixed 2026-11-22)

- The chain tie-break was inverted: it included a same-start Todo with a lower `sort_order`. The code excludes it.
- A solo relative shift replaced the offset. Since d0cd4a28 the code adds to it.
- `ChainScopeExact`, `ChainIntentRule`, `SoloScopeExact` and the three interval-status implications restated the action's own formula, so a wrong action could not fail them. `ResolveProducesProject` and `AnchorContained` checked `Project` against itself.
- There was no today, no refusal and no custom Todo. Anchors were one constant.

The interval-status predicate (`IntervalStatus.swift`) and anchor resolution (`ScheduleResolver*.swift`, `ScheduleRule.swift`) are no longer modelled, so they left `coverage.txt`. Their old invariants were definitional, so no real check was lost. `ScheduleResolver` and `ScheduleRule` have their own Swift tests (`ScheduleResolverInvariantTests`, `ScheduleRuleTests`); `IntervalStatus.swift` has none beyond one use in `HomeViewIdentityTests`. `ViolatedNotBlocked` is subsumed by **RefusalOnlyWhenPast**: the past floor is the only reason a shift is refused.

## How to Run

```bash
.agents/skills/formal-date-scheduler/check.sh            # both passes, about 80 s on an idle M4
.agents/skills/formal-date-scheduler/mutations.sh        # 42 mutants
.agents/skills/formal-date-scheduler/export-traces.sh    # rewrites FormalTraces/tlc/, about 20 s
.agents/skills/formal-date-scheduler/check-traces-current.sh  # exit 0 when the committed traces match a fresh export, about 20 s
.agents/skills/formal-date-scheduler/export-state-graph.sh    # rewrites Fixtures/FormalStateGraph/, about 2 min
.agents/skills/formal-date-scheduler/check-state-graph-current.sh  # exit 0 when the committed graph matches a fresh export, about 2.5 min
.agents/skills/formal-date-scheduler/mutations-state-graph.sh node   # 3 Node mutants against the graph replay, about 5 min
```

check-traces-current.sh exports to a temp dir and runs `diff -r` against the committed `FormalTraces/tlc/`, so a missing, extra or changed file counts. Exit 0: same. Exit 1: they differ (the first diff lines follow), or the export itself failed. Exit 2: the toolchain is missing, or `tla2tools.jar` is not the pinned 2.19, because another jar may pick other behaviours and a diff would prove nothing. `scripts/verify/check-formal-model.js` (`checks.d/43-formal-model.sh`) runs it in the commit and push hooks when a change touches a covered file, this folder or the trace fixtures, and on every tree in the full merge gate (`--gate`), which also runs check.sh.

`TLC_WORKERS` caps the TLC workers of check.sh (so of mutations.sh too) and export-state-graph.sh; the default is `auto`. Set it on a Mac other lanes share. Each TLC run gets its own `java.io.tmpdir`, so a concurrent run cannot delete the standard modules another one extracted (a caught mutant once aborted with "Naturals.tla has apparently been deleted").

Toolchain: Java (`$JAVA`, else `java` on PATH, else the old Homebrew openjdk@17 path), and `tla2tools.jar` (`$TLA2TOOLS`, else `~/.local/share/tla/tla2tools.jar`, else the TLA+ Toolbox copy). The export pins tla2tools 2.19 (sha256 `936a2620…0e88`, from https://github.com/tlaplus/tlaplus/releases) and Node for the converter.

check.sh exit codes:

- **Exit 0**: every invariant holds in both passes.
- **Exit 1**: an invariant is violated. `/tmp/formal-date-scheduler-out/report.md` names the failing pass and carries the shortest counterexample trace.
- **Exit 2**: the toolchain is missing. Report the check as blocked, and do not claim verification.

State counts with the solo done refusal (2026-11-23): core 2,553,456 distinct (12,468,089 generated, depth 5), selection 8,578 distinct (depth 2). With the 2026-11-22 owner decisions alone (lane formal-md): core 2,347,232 distinct (10,946,777 generated). Round 3 (564283f9): core 1,838,906, selection 1,667.

## Proving the Check Can Fail

Never edit the checked-in spec to make it fail. `mutations.sh` reads `mutations.txt`. For each block it copies this folder to a temp dir under /tmp and applies one mutation to the behaviour (never to the invariant). It keeps only the named invariant in that pass's cfg and runs the copy's `check.sh`. It requires exit 1, and it requires TLC to name that invariant as violated. A parse error or the wrong invariant fails the proof. So does an invariant with no mutant. Result with the 2026-11-22 owner decisions and the solo done refusal (42 mutants), every row exit 1 and named:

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
| RefusalOnlyWhenPast | the past floor also checks Todos after the target that the chain does not move (round 2) |
| ChainMovesExactSuffix | tie-break inverted: a same-start Todo with a lower sort_order joins the chain (the old model's mistake) |
| ChainMovesExactSuffix | id tie-break inverted |
| ChainMovesExactSuffix | chain ignores the subscription: another subscription's Todo and custom Todos join the chain (round 2) |
| ChainMovesExactSuffix | chain moves done Todos, the round-1 contract wording (round 2) |
| SoloMovesOnlyTarget | solo also moves same-start siblings |
| ChainIntentRule | chain relativeOffset replaces instead of adds |
| SoloIntentRule | solo relative offset replaces instead of adds (the bug fixed in d0cd4a28) |
| SoloIntentRule | a custom solo shift in relative mode keeps a relativeOffset instead of pinning (round 2) |
| IntentExplainsWindow | chain leaves a pinned intent end behind |
| IntentExplainsWindow | solo relative offset replaces instead of adds |
| LostBaseOnlyOnPinDrop | every accepted solo shift marks `lostBase`, so 12 stops checking that Todo; the round-2 model, all invariants on, exits 0 on this mutant (round 3) |
| SelectionWindowWellFormed | tomorrow ends on today |
| SelectionPrecisionAgrees | a week selection reports day precision |
| SelectionWeekLengthSeven | thisWeek ends one day early |
| SelectionWeekStartNormalised | week start ignores the 1-based firstWeekday |
| SelectionSingleDayAnchored | today resolves to tomorrow |
| SelectionMonthPortionBoundaries | early portion ends on day 9 |
| SelectionMonthLengthRange | a 27-day month enters the input domain (SelectionResolver.cfg) |
| ShiftRefusalReason | a chain shift of a done target moves its pending successors (Swift before `002c140b`; decision: refuse, SR-045) |
| ShiftRefusalReason | a solo shift of a done target moves it (Swift `shiftSolo` today; decision: refuse as the server, `not_pending`) |
| ShiftRefusalReason | the server accepts a pinned chain request and moves the target alone (server before `c2c2f0a0`, #105; decision: refuse, Q-05, SR-065) |
| ShiftRefusalReason | the floor uses the server date instead of the client today (server before fix/server-q03-shift-today, 2026-11-25; Q-03) |
| ShiftRefusalReason | the server takes a client today of any distance (Q-03) |
| ChainMovesExactSuffix | a chain shift of a custom target moves nothing (Swift before `002c140b` returned `[]`; SR-067) |
| ChainIntentRule | a chain shift of a custom target writes a relativeOffset instead of pinning (SR-067, SR-070) |
| StatusWriteKeepsSchedule | complete refuses an occurredOn of today (`>=` for `>`; Q-06) |
| OccurrenceNotInFuture | complete records an occurredOn after today (firestore.rules today; Q-06) |
| SelectionNoPastWindow | create does not check the window end (resolveCustomWindow and the form today; Q-01) |
| SelectionRefusalOnlyWhenPast | create refuses a window that ends on the day it is checked (`<=` for `<`) |
| SelectionWeekStartNormalised | a late drain recomputes the week from the drain day (Q-08, rejected option 3) |
| GuideAddSkipsEnded | Guide add makes every item, ended ones too (`TodoRepositoryGuides.swift:211` today; Q-11) |
| GuideAddSkipsEnded | Guide add skips by window_start < today (Q-11, rejected option 3) |
| GuideAddCountMatches | the saved count uses window_start < today (`GuideDetailView.swift:90` today; Q-11) |

## Trace Export

`export-traces.sh` runs TLC `-simulate` over `TraceExport.cfg`: 300 behaviours, seed 20310106, one worker, `MaxSteps = 4`. Every core invariant is checked on every simulated state. At depth 4 the `ExportTrace` operator prints the trace as one JSON line in the contract shape; the JSON is built in TLA+ (`TraceJson`), so no TLA value parser is involved. TLC evaluates the operator on every successor of the last state, so the converter groups lines that share the first three steps and keeps the one with the smallest sha256. It then checks the shape (version 1, an integer `serverToday`, contract actions only, a full Todo state after every accepted step, a known reason on every refusal, and `invalid_chain_intent` on every pinned chain step and only there). It requires at least 200 traces and at least one refusal. It names each file `tlc-` plus the first 16 hex digits of its sha256, writes one compact line per file, and replaces the earlier exported files. A rerun with the same jar writes the same bytes.

Trace conventions: `epoch` 2031-01-06 (a Monday), day N = epoch + N. `today` is the client's civil today; `serverToday` (added 2026-11-22, Q-03) is the server date, and a replay without it uses `today`. A pinned chain step carries `"mode": "pinned"`; a relative chain step has no mode. Windows are inclusive. `intent` null is "no intent". Every Todo, in `todos` and in each `expect.todos`, carries `"subscription": "s1" | "s2"` for a Guide Todo and `null` for a custom Todo; the converter rejects any other value. A refused step's `expect` is `{"ok": false, "error": <reason>}`. Reasons: `past_window` (Node `window_end_before_today`), `not_pending` (Node `target_not_pending`), `invalid_chain_intent` (Node `invalid_chain_intent`), `today_out_of_range` (no server code yet), `future_occurrence` (Complete; no server path, firestore.rules). A solo shift of a done target is refused with `not_pending`. Current export (2026-11-23, solo done refusal): 300 traces, 494 refused steps (225 past_window, 118 today_out_of_range, 90 future_occurrence, 36 not_pending, 25 invalid_chain_intent); 70 of the 300 files changed from the 2026-11-22 export.

## State Graph Replay

The traces are a sample. The state graph is every edge the core pass has: every state FuzzyDateScheduler reaches within `FuzzyDateScheduler.cfg`'s bounds and every action it enables there, with the model's successor or refusal. `StateGraph.tla` extends the model without changing it. `StateGraph.cfg` has the core CONSTANTS (`export-state-graph.sh` refuses to run when they differ) and a VIEW of `<<pre, last, todo, today, serverToday, subscriptions, steps>>`, so each distinct view is one edge and the ghosts the code never sees (`lostBase`, `preLostBase`) drop out. `ExportEdge` prints each edge as one line and a header with the Todos' id, kind and sort_order. `export-state-graph.js` drops the duplicates that `steps` causes, checks that every state holds an edge for each action `CoreNext` enables there and that a refused edge changes nothing, and writes `graph.json` (counts and the sha256 of both tables), `states.txt.deflate` and `edges.txt.deflate` (raw DEFLATE, line format in the converter's header), both tables sorted by text.

Size with the solo done refusal (2026-11-23): 358,253 states, 38,876 source states (reached within 3 steps), 2,322,992 edges. By outcome: ok 1,486,366, past_window 374,508, future_occurrence 131,282, not_pending 288,840, invalid_chain_intent 38,876, today_out_of_range 3,120. The solo done refusal added exactly 8 edges (4 deltas, 2 modes) per done Todo per source state, 193,776 in all (192,560 not_pending, 1,216 today_out_of_range); every earlier edge is unchanged. The 2026-11-22 model had 2,129,216 edges. About 9.9 MB compressed.

Replays, each edge from its own model state:

- Node, `functions/test/formal-state-graph-replay.test.js`: every shift edge (1,904,924) through `commitChainShift` with the in-memory Firestore of `formal-replay-harness.js`, about 100 s. Complete and Revert edges (418,068) have no server path and are counted, not run. No `KNOWN_DIFFERENCES` rule is open: the SR-065 and SR-006 rules were deleted when the server took the decisions (2026-11-25), and every shift edge matches the model, `today_out_of_range` included (sent as an unreadable time zone, see Today range). A new rule's differences must be an outcome or error difference, and the edges of each signature must be the pinned set (count and sha256 of the edge numbers).
- Swift, `FormalStateGraphReplayTests` (with `FormalStateGraph`, `FormalGraphSwiftPlan`, `FormalGraphSwiftDriver`): `ScheduleEditViewModel` -> `FamilyDataStore` -> `ScheduleShiftService` for a shift and `toggleTodo` for Complete and Revert, in 256 shards of equal driven-edge count. Swift has no server date, so edges with the same client input run once (1,920,216 driven; 360,780 share an input with an in-range edge that expects the same). A pinned chain request has no iOS form (38,876, SR-065) and a today_out_of_range refusal is the server's (3,120, SR-006); neither is driven. An edge a rule (SR-045 solo, SR-090) matches must differ in one of the rule's signatures; every other driven edge must match. Each shard also pins how many of its rule edges fall in each signature (`Fixtures/FormalStateGraphRuleCensus.json`, rebuilt from the `STATE-GRAPH-SWIFT-RULES` lines of a run), so an edge that turns from a refusal into an applied move fails its shard. Totals at 2026-11-23: SR-045 solo applied 119,008, past_window 42,608; SR-090 applied 110,506. The SR-045 chain and SR-067 rules were deleted when fix/ios-chain-target (`002c140b`) merged in (round 7): their 192,140 edges now match the model in Swift.
- Swift trace replay, `FormalTraceReplayTests`: a step the model refuses with `today_out_of_range` is skipped with the state kept (SR-006 is a server check; Swift has no server date), as the plan above does. Each other trace that iOS does not match yet is listed in `Fixtures/FormalTraces/known-failures.json` with its exact first mismatch; the label comes from the failing step and the state before it, in the model's refusal order (pinned chain, then done target), not from the message text. Since `002c140b` iOS refuses a done chain target (`targetNotPending`, mapped to `not_pending`) and moves a custom chain target alone, so the `doneTargetChain` and `customTargetChain` labels are gone; a trace that used to stop there now runs on to its next difference (round 7 relabelled 7 such traces and one pinned chain whose iOS refusal is now `not_pending`).

`mutations-state-graph.sh` breaks a copy of the real code (never the model or the fixtures): chain suffix off by one, tie-break inverted, past floor off by one, for Node and for Swift. A mutant counts as caught only when an edge outside every known-difference rule fails.

## Modelling Boundaries (do not over-claim)

- Days are integers, and offsets are day counts. Month and year components, calendar clamping, inclusive-end shifting across month ends (`shiftInclusiveEnd`), time zones, and the server's UTC-12 "earliest civil today" are not modelled. The trace replays with real calendars, and step 4 of the plan (random calendar and time-zone comparison), cover those.
- Two subscriptions and one subject member; the subject member filter is not modelled. Skipped, archived and deleted Todos, a Guide Todo with no subscription (`target_not_in_scope`), `selectShiftScope`'s legacy full-list request, stale `updated_at` conflicts, anchor conflicts (`guide_anchor_conflict` for a subscription with `anchor_backfill: "conflict"`), persistence, LWW merge and offline queue replay are not modelled.
- Stored data is well formed. A stored window with start after end (Node `invalid_existing_civil_date`, Swift `validateWindowOrder` before the shift) and a non-canonical date are refusals the model has no state for. A custom Todo that exists only as a queued create (`requireCommittedCustomTodo`, "still saving") refuses Complete, Revert and shifts; the model starts from committed Todos only.
- Anchors are abstract: `base` is the created window. The anchor replay (`replaysStoredWindow`, `shiftWindowFromAnchor`, the pinned bridge) is not modelled. The traces carry no anchors, so the replays run the no-anchor path, which shifts from the stored window.
- `today` and `serverToday` are fixed within a behaviour. A day passing between steps is not modelled.
- Not modelled from the 2026-11-22 decisions: Q-07 (restore recomputes from the current anchor; the model has no archived status and no anchor, and the decision leaves open a restore to done and a recomputed window that is past), Q-12 (a dialog), Q-04 and Q-10 (calendar months; the parity vectors cover them), and the iOS message of Q-09.
- Selection dates are abstract: the month is `[monthStart, monthStart + monthLength - 1]` and `day % 7` is the weekday. Validation (`isStrictCivilDate`, the `now ± 2 days` guard, input ranges) and `resolveCustomWindow`'s pinned path are not modelled; `functions/test/lifecycle-selection.test.js` and `functions/test/lifecycle-selection-invariants.test.js` check them.

## Verified Code & Commit Sync

- Covered files: `coverage.txt`.
- Re-run against those files at `77aa302c` (origin/dev/build, 2026-11-22) in rounds 1 and 2, and at `564283f9` in round 3. The covered files are the same at both commits.
- Re-sync audit at `31c4091f` (lane formal/resync, 2026-11-22): every one of the 44 commits after `5421f22` that `driftCommits` lists for the covered files was read and classified against this model; none changes what the model describes. Each was either absorbed by the 2026-11-22 rewrite, outside a boundary named below, or had no effect on modelled behaviour. The table is in `/Volumes/Build/Work/lanes/formal-resync.md`. The covered files at `31c4091f` equal those at `77aa302c` and `564283f9`. check.sh, mutations.sh, check-traces-current.sh and the Node replay passed there with the same state counts.
- Round 2 of the re-sync (lane formal/resync, 2026-11-22) merged dev/build `f0e38921` into the branch as `7752f8ab`. No covered file changed between `31c4091f` and `f0e38921`. At `7752f8ab` check.sh (same state counts), mutations.sh (27 of 27), check-traces-current.sh (300 traces), the Node replay (322 tests) and the Swift replay in the iOS unit phase (318 traces: every `tlc/` trace and the seeds) passed.
- Lane fix/ios-chain-target round 3 (2026-11-23) merged dev/build `a4d0ef25` into the lane as `2a7951d8`. The one covered-file commit after `7752f8ab` that `driftCommits` lists is `a90bb6cb` (`ScheduleShiftService.swift`): `shiftWithChain` refuses a non-pending target and moves a Custom target alone, pinned (both what Node does; outside the model on that lane's side, and modelled on formal/state-graph as SR-045 and SR-067, so the merge of `002c140b` into formal/state-graph in its round 7 deleted the matching Swift replay entries and rules), and the solo pinned path moved into `pinnedMove` with the same behavior. At `2a7951d8` check.sh (same state counts), mutations.sh (27 of 27), check-traces-current.sh (300 traces), the Node replay (322 tests) and the Swift replay in the iOS unit phase (318 traces) passed.
- Lane fix/server-custom-month (2026-11-23): `4c542a04` changed `planChainShiftCommit` (`functions/src/lifecycle-shift.js`) so a Custom Todo keeps its window length in days on a month or year shift, with the whole-month exception (Q-10, OD-2). Month arithmetic is outside the model (integer days, see "Known code-vs-decision differences"), so no state, action or invariant changed. The FORMAL_SYNC commit hook requires the sync line to move in the commit that changes a covered file, so `4c542a04` moved it to its parent `9cb171c6`. At `b4ab8294` check.sh (same state counts), mutations.sh (27 of 27), check-traces-current.sh (300 traces), the Node replay and parity vectors (323 tests) and the iOS unit phase (every trace replay and ShiftParityVectorTests) passed. `11e14d23` moved the sync line to `b4ab8294` in its own non-merge commit.
- Lane fix/restore-recompute round 2 (2026-11-23) changed two covered files. (1) `DataModelSchedulePolicy.swift`: the private `shiftWindowFromAnchor` now calls `ScheduleShiftReplay.window`, which was a line-for-line copy of it, so the shift result is the same. It is the anchor replay, which this model does not describe (see Modelling Boundaries: anchors are abstract, the traces carry no anchors). (2) `TodoStatusTransitionServiceTransitionFactory.swift`: `restore` and `undoDelete` to pending recompute a Guide Todo's window from its current anchor (Q-07, SR-095). Restore, archive and undo delete are not actions of this model, archived Todos are outside it, and complete and revert (`StatusWriteKeepsSchedule`) are untouched. Neither change alters a modelled behaviour, so the model is unchanged. At `f6103cc8` check.sh (same state counts), mutations.sh (27 of 27), check-traces-current.sh (300 traces), the Node replay (323 tests) and the Swift replay in the iOS unit phase (318 traces) passed, and the sync line moved there.
- Lane fix/restore-recompute round 3 (2026-11-23) merged dev/build `f85f8871` into the lane as `dbbcee10`. No covered file was edited in the merge. At `dbbcee10` check.sh (same state counts), mutations.sh (27 of 27), check-traces-current.sh (300 traces), functions npm test (763 tests, with the Node replay and parity vectors) and the iOS unit phase (1683 executed, with every trace replay and ShiftParityVectorTests) passed.
- Lane fix/restore-recompute round 4 (2026-11-24) merged dev/build `596ecc73` (formal/state-graph) into the lane as `12d0a1eb`. The only conflict was this section. No covered file was edited in the merge. At `12d0a1eb` check.sh (core 2,553,456 distinct / 12,468,089 generated, selection 8,578), mutations.sh (42 of 42), check-traces-current.sh (300 traces), check-state-graph-current.sh (2,322,992 edges from 38,876 states), mutations-state-graph.sh node (3 of 3), functions npm test (765 tests, with the Node trace and state-graph replays) and the iOS unit phase (1685 executed, with the Swift state-graph replay) passed. The Swift state-graph mutants were not re-run: the merge changed no shift code they mutate.
- The `sync` line reads `12d0a1eb`, set in its own non-merge commit after the merge of dev/build `596ecc73` into fix/restore-recompute (2026-11-24). Before that it read `dbbcee10`, then `b4ab8294` (set in `11e14d23`) and `2a7951d8`. Both sides re-synced their own covered-file commits (fix/ios-chain-target `2a7951d8`, fix/server-custom-month `4c542a04` and `11e14d23`, fix/restore-recompute `cd19cb6d`, `5e8200b2` and `247cd65d`), so the merge is not drift. Each earlier move was set in its own non-merge commit, as review formal-fm-r1 (Q3) required. The `7752f8ab` move deleted the `formal-date-scheduler` entry from `scripts/verify/formal-sync-baseline.json`. The `formal-scheduler` entry stays. The "real history" test pins `5421f22` as a literal (a2cd4401), so it does not read the sync line.
- Since 2026-11-29 (lane fix/formal-sync-silent-greens) `coverage.txt` holds a `fingerprint` line instead of the `sync` line: the hash of the covered files and the model when the model was last checked (FORMAL_SYNC). Its value is that of `138c2281`, and the model lags since (`scripts/verify/formal-sync-baseline.json`).

## Maintenance and Updates

If the shift or selection behaviour changes:

1. Update `FuzzyDateScheduler.tla` and the cfgs to the new rule.
2. Run `check.sh`, then `mutations.sh`. Add a mutant for every new invariant.
3. Run `export-traces.sh` and `export-state-graph.sh` and commit the regenerated traces and graph with the model. `check-traces-current.sh` and `check-state-graph-current.sh` must then exit 0, and the pinned counts in both state-graph replays must be updated from their failure messages. Rebuild `known-failures.json` (Swift trace replay), `KNOWN_DIFFERENCES` (Node trace replay) and `FormalStateGraphRuleCensus.json` (Swift shard pins) from a run, and check that every entry of an unchanged trace comes back the same.
4. Update the state counts above, `git add`, and write the value of `node scripts/verify/check-formal-sync.js --fingerprint formal-date-scheduler` into the fingerprint line of `coverage.txt`.
