---
name: formal-anchor-replay
description: "Formally model anchor replay, recalculation and reactivation of Guide Todos (member birth edits, the recalculation op, restore and revert, create re-resolve) with TLA+, against a clean-room AnchorTable from the calendar oracle. Invariants A1-A13, 44 mutants."
---

# Formal Anchor Replay

Status 2026-11-23: build plan steps 6, 7, 10 and 14 of the M-ANCHOR design (`/Volumes/Build/Work/lanes/design-manchor-v2.md`). The model has the invariants A1-A12 of design section 4, A13 for owner decision Q-07 (a member or Todo restore recomputes, 2026-11-24), and a mutant for each check. The full state graphs of shift.cfg, recalc.cfg and shapes.cfg are exported and committed (step 10). Two replays run every edge of the three graphs through the real code (steps 11-12, "Graph replays" below). codetoday.cfg fails, as it must until the fixes S1-S5 land; step 8 lists its findings.

## Files

- `AnchorReplay.tla`: the model. It extends `ShiftCore.tla` (chain order and scope, shared with FuzzyDateScheduler, in `.agents/skills/formal-date-scheduler/`) and `AnchorTable.tla`.
- `AnchorTable.tla`: GENERATED. `Table(anchor, rule, [m, d])` for the 5 anchor/rule pairs of the model over months -6..6 and days -200..200 (26,065 rows). Do not edit it by hand.
- `gen-anchor-table.py`: writes `AnchorTable.tla` from the calendar oracle (folder tools/calendar-oracle in the scripts folder of branch `formal/calendar-oracle`; it is not on this branch). It imports the oracle's `guide_rules.guide_baseline` and `rules.anchored_window` and does no date arithmetic of its own. `--check` exits 1 when the committed table differs from the oracle.
- `shift.cfg`, `recalc.cfg`, `shapes.cfg`, `liveness.cfg`: the four decided cfgs (fix flags TRUE). Each must pass.
- `codetoday.cfg`: `recalc.cfg` with every fix flag FALSE, the code as it is. It must fail.
- `check.sh [out-dir] [cfg ...]`: runs the cfgs (default: all five) with 4 workers (`TLC_WORKERS`). Exit 0: the four decided cfgs PASS and codetoday.cfg is VIOLATED (XFAIL). A clean pass of codetoday.cfg fails the script: then every fix has landed and the cfg must become a must-pass.
- `mutations.txt`, `mutations.sh [out-dir] [n ...]`: 44 mutants. Each copies the folder, applies its from/to pairs to an action, keeps only its named check in its named cfg, and must exit 1 with that check named. A check of the four decided cfgs with no mutant fails the script.
- `coverage.txt`: for now only the two recalculation files, and the fingerprint of those files and the model when the model was last checked (FORMAL_SYNC; `node scripts/verify/check-formal-sync.js --fingerprint formal-anchor-replay` prints it after `git add`). Step 15 widens it.
- `AnchorGraph.tla`, `AnchorGraph-{shift,recalc,shapes}.cfg`: the edge export (see "Anchor graph export" below). AnchorGraph extends AnchorReplay and does not change it.
- `export-anchor-graph.sh [out-dir] [cfg ...]`, `export-anchor-graph.js`: write the graphs to `parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/{shift,recalc,shapes}/`.
- `check-anchor-graph-current.sh`: compares the three graph folders only (`swift-known-differences.txt` beside them is not export output). Exit 0 when the committed graphs equal a fresh export, 1 when they differ or the export fails, 2 when Java, node or the pinned tla2tools.jar 2.19 is missing.

## How to run

```bash
.agents/skills/formal-anchor-replay/check.sh                      # five cfgs, about 7 minutes on the M4
.agents/skills/formal-anchor-replay/check.sh /tmp/ar shift.cfg    # one cfg
.agents/skills/formal-anchor-replay/mutations.sh                  # 44 mutants, about 9 minutes
.agents/skills/formal-anchor-replay/export-anchor-graph.sh        # three graphs into the fixtures, about 8-10 minutes
.agents/skills/formal-anchor-replay/check-anchor-graph-current.sh # the committed graphs are current
# Regenerate the table (needs a checkout of formal/calendar-oracle):
git worktree add /tmp/oracle origin/formal/calendar-oracle
python3 -I .agents/skills/formal-anchor-replay/gen-anchor-table.py --oracle /tmp/oracle/scripts/tools/calendar-oracle
```

## The Table and the goldens (step 6)

The Table comes from the calendar oracle (clean room, design-calendar v2), not from the lane-local fallback. The oracle gives every Guide row the model needs. The header of `AnchorTable.tla` names the oracle commit (7435bedf).

Two ASSUMEs run at parse time:

- `ActionMatchesTable`: the action formula `Resolve` equals the Table on every row inside 2030-2031 (24,908 rows). A wrong transcription stops TLC before the first state: with the code's end formula put back, TLC stops with "Assumption ... is false".
- `Goldens`: 12 rows written by hand as civil dates, for the owner to read (anchors B1 2031-01-20, B2 2031-02-03, school 2031-03-01):
  - G-1 B1, R1 (30 days after, 7 days): 02-19..02-25
  - G-2 B2, R1: 03-05..03-11
  - G-3 B1, R2 (1 month after, aligned to the 31st, 1 month): 03-01..03-31. February has no 31st, so the target goes to 03-01.
  - G-4 B2, R2: 03-31..04-29
  - G-5 school, R3 (14 days after, 10 days): 03-15..03-24
  - G-6 B2, R2, -1 month: 02-28..03-27 (February clamp)
  - G-7 B2, R2, +1 month: 04-30..05-29
  - G-8 B2, R2, +1 month +1 month = one +2 month offset: 05-31..06-29, not 05-30 (no drift)
  - G-9 B2, R2, +1 month then -1 month: back to 03-31..04-29
  - G-10 B1, R2, -1 day: 02-28..03-30. A day move keeps the day count (owner decision 2026-11-25), as the code writes.
  - G-11 B1, R1, +1 month: 03-19..03-25 (7 days kept)
  - G-12 B1, R1, +37 days (a pinned-bridge offset): 03-28..04-03

**The model's `Resolve` follows the contract, not the code, for the window end.** Owner decision G36 (SR-023): for the month part of the offset, the end is the rule's duration from the shifted start. Owner decision 2026-11-25: the day part moves both ends by the same days. The code's `resolveWindow` moves the offset-zero end by the whole offset. They differ only for a month offset of a month duration (R2): 11 of the 205 rows with |m| + |d| <= 4 (34 before the 2026-11-25 decision). The oracle's Node ledger already pins the code value (calendar-oracle-known.json in the functions test folder, CR-022/CR-043, on branch `formal/calendar-oracle`). codetoday.cfg does not carry this difference: no fix flag models it.

## What the model checks (step 7)

The invariants read the Table, the pre-state and the step record, never an action helper. `ContractAnchor` is written apart from the action's `Anchor`, `InvScope` uses ShiftCore's `KeyLess` (not `ChainScopeOf`), and `ContractShift` gives the contract window and intent of a shift from the Table. Step checks are action properties `[][P]_vars`.

| # | Check | Kind | Rules |
|---|-------|------|-------|
| A1 | AnchorFromCivilOnly | action | AR-01 |
| A2 | NonAnchorWritesKeepSchedule | action | AR-02 |
| A3 | ReplayGate | action | AR-03, AR-13 |
| A4 | BridgeOffset (every intent a shift writes; scope outside unchanged) | action | AR-04, Q-07c |
| A5 | QuiescentAnchorConsistency (+ SubscriptionAnchorFollowsCivil in every state) | state | AR-05..AR-10 |
| A5b | CompletionAgrees | action | AR-05 |
| A6 | RecalcKeepsUserOffset | action | AR-05, AR-09 |
| A7 | GateExact | action | AR-07, AR-08 |
| A8 | ConflictFreezes | action | AR-11 |
| A9 | NoPastWindowAfterShift, RefusalOnlyWhenPastOrConflict | action | AR-12, Q-02 |
| A10 | OnGridWritesEarned | action | guards A5 |
| A11 | DoneRestoreKeepsWindow | action | Q-07a |
| A12 | EventuallyConsistent (liveness.cfg) | temporal | AR-07..AR-10 |
| A13 | PendingRestoreRecomputes | action | Q-07 |
| - | WindowWellFormed, StatusWriteKeepsSchedule, RefusedStepKeepsState, ShiftKeepsStatus | inherited | - |

PendingHasNoOccurrence is not inherited: this model has no occurred_on.

## State counts and time (2026-11-24 with Q-07, at 217f6a7b, M4, tla2tools 2.19, 4 workers, load average 3-30)

| cfg | result | distinct | generated | depth | seconds |
|-----|--------|----------|-----------|-------|---------|
| shift.cfg | PASS | 204,173 | 997,072 | 5 | 32 |
| recalc.cfg | PASS | 1,661,741 | 5,675,729 | 7 | 164 (before Q-07, at 1ef9854b: 107 at load average 5-6, 252 at 16-19) |
| shapes.cfg | PASS | 82,507 | 224,748 | 6 | 10 |
| liveness.cfg | PASS | 23,138 | 76,573 | 11 | 202 |
| codetoday.cfg | XFAIL | first violation at depth 3 | | | 3 |

Q-07 grew shapes.cfg (ArchiveMember and RestoreMember added, so a pinned and a bridged Todo are restored) from 55,220 to 82,507 distinct states, and recalc.cfg from 1,658,630 to 1,661,741 (the restore now sets onGrid).

Other lanes share the M4. Earlier the same day, one simulator app used about 950% CPU, and the skeleton shapes.cfg took 212 s against 4 s at an idle time. So the seconds are upper bounds. One mutant run of the full recalc.cfg took 80 s.

Cut applied (design section 5, cut 1): `VIEW StateView` drops the step record `last`, and the ghosts `pre`, `preMember` and `preOps` are gone because the step checks are action properties. No action reads `last`, so the VIEW loses no behaviour. TLC checks action properties on every transition, also into a state it has already seen: mutants 29 and 30 prove it. Each mislabels the conflict refusal of one solo mode only. Both modes reach the same next state, so one of the two always enters a state that the other mode reached first, in whichever order TLC tries them. Both are caught. recalc.cfg went from 5,663,824 to 1,658,630 distinct states. Cuts 2 and 3 were not applied: they cut what recalc.cfg checks.

recalc.cfg is under 3 minutes only on a quiet M4: at 1ef9854b it took 107 s at load average 5-6 and 252 s at 16-19, both with the same 1,658,630 distinct and 5,668,878 generated states. The time follows the other lanes' load, not the model. Nothing was cut. liveness.cfg is under (140-156 s).

## Liveness (step 14)

A12 EventuallyConsistent holds in liveness.cfg with every fix flag on (PASS, 23,138 distinct states, 140 s). It fails with SuccessorOnSupersede off: mutant 34 (the supersede branch never adds the successor) is caught as "Temporal properties were violated", and so is liveness.cfg with the constant SuccessorOnSupersede = FALSE and its invariants removed (QuiescentAnchorConsistency would fire first otherwise).

## Anchor graph export (step 10)

The shape is the state-graph lane's (formal-date-scheduler, export-state-graph.sh), with two differences that the model forces:

- **The export is an action property, not a VIEW with a pre-state.** Step 7 removed the ghosts pre, preMember and preOps. `ExportEdge == [][PrintT(EdgeTuple)]_vars` prints every transition TLC generates, with the unprimed variables as the state before and the primed ones as the state after. AnchorGraph-<cfg>.cfg is <cfg>.cfg plus ExportEdge (same CONSTANTS, VIEW StateView, invariants and properties; the export refuses to run when anything else differs), so the exported graph is the checked state space, and every check holds on it. The converter requires one printed tuple per generated transition (TLC's "states generated" minus the initial states).
- **ExportEdge prints integer tuples, never a built string.** TLC interns every string value for the rest of the run, so a text per edge ran recalc.cfg out of a 3.6 GB heap. The tuple layout is at the top of AnchorGraph.tla; export-anchor-graph.js turns each tuple into the text format of the tables.

The converter drops the duplicates (one state is reached at several depths, and onGrid is not exported: the code never sees it), checks that one step from one state has one outcome, that every source state has an edge for each action instance Next enables there (`enabledActions` mirrors the guards, reading Actions, offsets, modes, births and RecalcOnRestore from the header), that refused edges keep the state, that the month lengths are the real ones of 2030 and 2031, and that every day is in 2030-2031. A recalculation step's op is the one op it removed or rewrote (an Assert in AnchorGraph).

| graph | transitions | edges | source states | states | edges.txt.deflate | states.txt.deflate | TLC + export |
|-------|-------------|-------|---------------|--------|-------------------|--------------------|--------------|
| shift | 997,065 | 899,517 | 25,431 | 174,748 | 3,812,849 B | 717,192 B | 53 s TLC |
| recalc | 5,675,723 | 3,594,106 | 211,755 | 964,214 | 16,481,722 B | 3,506,672 B | 258 s TLC (1,338 s at load average 80-137) |
| shapes | 224,745 | 183,931 | 14,123 | 64,347 | 839,608 B | 269,055 B | 17 s TLC |

recalc is over the design's GUESS (under 2M edges and 15 MB per cfg): 3.59M edges, 20.0 MB. Nothing was cut to meet it. The whole export takes about 8-10 minutes; check-anchor-graph-current.sh is one export plus a compare.

## Graph replays (steps 11-12)

Each edge of the three graphs goes through the real code once, in Node or in Swift, or is counted as having no code yet.

- **Node** (`functions/test/formal-anchor-graph-replay.test.js`, shared code in `formal-anchor-graph.js`). It seeds each edge's source state into the in-memory Firestore of `formal-replay-harness.js` and runs the server code: shifts through `commitChainShift`, member writes through the member triggers, the recalculation steps through `resumeAnchorRecalculation`, RestoreTodo through the `restoreTodo` callable (todo-lifecycle.js, whose field set the iOS client restore writes). The other client steps (Complete, Revert, ArchiveTodo, SubscribeStale) are NOT_RUN there. Reanchor has no handler yet (AR-09, AR-10): it is counted as noHandler, never as run. Its edge must change nothing in the model (unchanged) or differ only as AR-09/AR-10 say. It runs in `npm test` with up to 8 worker threads, about 100 s on the M4.
- **Swift** (`parentodo-ios/ParentodoTests/FormalAnchorGraphReplayTests.swift`, driver `FormalAnchorGraphDriver.swift`). It drives the client edges through the app code: shifts through ScheduleEditViewModel and FamilyDataStore, Complete and Revert through `toggleTodo`, archive and restore through `TodoRepository.clientLifecycleFields` (a restore with the anchor Member and subscription documents that `TodoRestoreWindow.anchorDocumentIds` names, as the restore transaction reads them, so the Q-07 recompute runs and the written window is compared), EditBirth through `FamilyRepository.memberBirthDateUpdate`, SubscribeStale through `FamilyDataStore.createFromGuide` and `TodoRepository.guideCreatePayload`. The model's SubscribeStale always creates the target, so the SR-029 drop of an item whose window has ended has no edge; the replay does not check it. The created Todo's prev, byCascade and due are the driver's literals, so their compare checks the driver only. It counts the server edges and leaves them to Node. Edges with the same Swift input run once and are compared one by one. Every step compares status, due, start, end and intent of every Todo; EditBirth also compares the member fields; archive, restore and create also compare prev and byCascade.
- **due is partly tautological** in both: the drivers compute it from the status change by the model's own rule. Its compare proves only that the status changes agree.

**Shard tiers.** The Swift graphs are cut into shards (`shardCounts`: shift 128, shapes 16, recalc 128). The unit pass runs every 16th shard (17 shards). The full merge gate (`scripts/local-build.sh --gate`) adds the replay row `FormalAnchorGraphReplayRest` of `scripts/build/replay-suites.txt` (`merge-gate=only`, so a lane build leaves it out). It runs the other 255 shards in a test process of its own (`TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest`) with the row's limit (13500 s on Apple silicon, 30000 s on Intel). It runs beside the unit pass on another free simulator when the build slot grants one, else after the integration pass on the run's own simulator. The merge gate takes no replay cache hit: it runs the row each time and records the pass for lane builds (`scripts/build/lib/replay-cache.sh`). So the gate runs each shard once, and the unit pass keeps its limit. Since 2026-11-26 the row is off in the merge gate by owner order (v1 ships without Guides): `GATE_ANCHOR_REPLAY_PASS=on` in `scripts/build/local-build.sh` turns it back on, and while it is off every `--gate` run prints `ANCHOR REPLAY PASS OFF ...`. The unit pass's every-16th shards still run. The nightly replays (`scripts/verify/nightly-replays.sh`) run both tiers with the cache off. Within one run the shards do not run in parallel: the suite runs on the main actor (FamilyDataStore).

**Known differences.** Each difference must be owned by a decided rule. A code lane that implements a rule deletes it from both lists and re-pins.

- G36 (SR-023, owner decision): the end of a month-duration (R2) window. Only `t2.end` and the ok/past_window outcome flips that read it. It also owns `t2.end` on a RestoreMember edge: Q-07's recompute (`restore-window.js`) calls `resolveWindow`, so a restored R2 Todo with an offset has the code's end. Node and Swift allow the same set, except that only Node runs RestoreMember (the G36 `t2.end` of a restored R2 Todo with a non-zero offset). A flip is owned only when t2's end decides it. For ok>past_window, the same shift is run again with the clock early enough that no floor can refuse it; that run must differ from the model in `t2.end` alone, with that end before today. For past_window>ok, the code must have moved t2, and every Todo it moved must end on or after today. Else the flip gets an extra field no rule owns, so a past-floor defect fails even after a re-pin.
- AR-07..AR-11 (Node only): the server rules of the lead and owner decisions in `/Volumes/Build/Work/formal-plan-2026-11-22/owner-decisions.txt`.
- LC-ROW (lead call): a birth-date edit stops writing the dead `anchors[]` row; iOS still writes it.

**Pins.** Node pins each rule's edges (count and sha256) in `KNOWN_DIFFERENCES` of the replay test. Each difference of an edge belongs to the first matching rule that explains it, so one edge can carry two rules: a RestoreMember edge that differs in `ops` (AR-08) and `t2.end` (G36) is pinned as `G36+AR-08 t2.end,ops`. Swift pins them per shard in `parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/swift-known-differences.txt`, and the rule's members per graph in `expectedRuleEdges`. To refresh the Swift pins after a fix or a change of `shardCounts`: run both tiers (the unit pass and the gate's anchor row, or the suite twice with and without `TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest`), then copy every `ANCHOR-GRAPH-SWIFT pin <shard>\t<entries>` line of the logs into the file, one line per shard.

**Time limit.** The Swift suite has `.timeLimit(.minutes(5))` for each test, in place of the test plan's 60 s default. On an Intel gate Mac (opti, i7-4790, review r3 on 2026-11-24) the recalc plan case took 74.9 s with 56.6 s to load it at a clean time, and 145.3 s with 125.9 s to load under another lane's build: about half the limit. A shard after a test-process restart loads the graph again. The recalc graph has grown by about 4.5% since (the Q-07 restoreTodo recompute), so expect a few seconds more.

**Times (M4).** Swift (2026-11-24): the unit tier's 17 shards take about 75 s plus about 80 s to load the three graphs; the anchor row's 255 shards take 811 s, 878 s for the suite. The shards take 3-7 s each. Node: about 100 s with 8 workers.

## Where the model differs from design section 3, and why

- No `cache` variable. SubscribeStale takes the device's cached civil date as a parameter.
- `due` in {none, reactivate, create}, not a BOOLEAN, so Reanchor knows which fix flag applies.
- An op has no `done` set: effect and finalizer are one step.
- `byCascade` per Todo: RestoreMember restores only the Todos the member cascade archived.
- `hasRule` per Todo and the scenario `conflictNoRule` (t3 pinned, no schedule_rule, in the conflict subscription) in shift.cfg. This makes F7 reachable (mutant 25).
- Scenario `past`: today = 2031-03-01 and t2's end one day off its replay. This kills "the gate compares the end" (mutant 5) and "the floor checks the stored window" (F5, mutant 27).
- shapes.cfg has Complete and Revert, so Reanchor fires there. It also has ArchiveMember and RestoreMember, so a pinned Todo and a Todo whose pin a solo relative shift dropped are restored (A13, mutant 42).
- RestoreMember recomputes the Todos it brings back to pending (Q-07, `restore-window.js`, the code today, so no fix flag). It keeps `due` = reactivate and the AR-08 op, which recompute the same row again unless the anchor moved in between. RestoreTodo recomputes the same way in its own step (Q-07: TodoRestoreWindow.fields in the iOS restore transaction, `restoreTodo` in todo-lifecycle.js), and A13 checks both restores (mutants 43 and 44). Its Reanchor trigger (AR-09) then writes the same row unless the anchor moved in between.
- liveness.cfg bounds the client writes too (`MaxClientWrites = 2`: shifts, status writes, creates). Without a bound, a Complete/Revert loop forever keeps A12 from holding.
- `onGrid` starts from the Table, not from `Resolve`.

## Open questions and limits

- **A5 is checked only while the member is live (scope cut).** Counterexample (recalc.cfg, depth 5): archive the member, restore one Todo alone, then edit the birth date of the archived member. AR-08 starts no op for a terminal member, so that pending Todo keeps the B1 window until the member is restored. Then AR-08's op moves it: with RecalcOnRestore off, A5 fails on exactly this path (checked). A decision is open: either the app never restores a Todo of an archived member, or the edit on a terminal member also re-resolves its pending Todos.
- **The N1 fix paths do not reach quiescence inside MaxSteps 6.** Archive, edit, restore, seal, apply and up to three Reanchor steps need 7-8 steps. CompletionAgrees (A5b) checks those paths at the apply step. liveness.cfg with `MaxMemberWrites = 3` (archive, edit, restore) passed once: 210,876 distinct states, 3,059 s. The committed cfg keeps 2.
- **Table rectangle.** The pinned bridge writes day offsets of 150 and more in shapes.cfg. A lookup outside the rectangle is a TLC domain error; a row outside 2030-2031 is NoRow and fails with an Assert. Neither passes silently.
- codetoday.cfg stops at its first violation, and with 4 workers that can be a different check in each run (GateExact or QuiescentAnchorConsistency so far). Step 8 must run each finding on its own.
