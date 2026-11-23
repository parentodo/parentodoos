---
name: formal-guide-generation
description: "M-GUIDE pass L: a TLA+ model of Guide schedule generation (tap, drain, create trigger, user writes, purge, unsubscribe, upgrade call, interrupt, resume and race) with one flag per decided fix, an oracle-generated window table, invariants G2-G18, 29 model mutants, codetoday.cfg showing findings F3, F4, F4b, F5, F9 and F10, and the full state graph of the three decided cfgs exported for the Node and Swift replays. Use it to check a change to Guide creation, the create trigger or the Guide upgrade against the decided rules."
---

# Formal Guide Generation (M-GUIDE pass L)

Real code on each edge today: **none, on either platform.** The graphs are exported and committed (step 13), but no replay runs them yet (Node step 14, Swift step 15).

Status: **plan steps 9-13 of the M-GUIDE design v2** (2026-11-23). The window table is generated from the calendar oracle (step 10). The three decided cfgs hold invariants G2-G18, and every invariant has at least one mutant that it catches (step 11). `codetoday.cfg` fails, and each of F3, F4, F4b, F5, F9 and F10 shows up as its own counterexample (step 12). The full state graph of create, resub and upgrade is exported to `parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph/`, and every code path the design names has an edge or a stated reason (step 13). So the model checks the decided rules, names where the code differs from them, and hands the replays every reachable edge. It does not yet run any production code.

## Files

- `GuideGeneration.tla`: the model, its invariants, the ASSUMEs on the table, and the findings F3-F10.
- `GuideTable.tla`: **generated** by `gen-guide-table.py`. Do not edit by hand.
- `AnchorShared.tla`: **generated**. The rows this model shares with M-ANCHOR's AnchorTable (see Table below).
- `gen-guide-table.py`: writes both tables from the calendar oracle. `--check` compares them with the oracle. `--anchor-table` compares the shared rows with a committed AnchorTable.tla.
- `create.cfg`, `resub.cfg`, `upgrade.cfg`: the decided rules (every flag TRUE). All 15 invariants are on, and each cfg must PASS.
- `codetoday.cfg`: every scenario with every flag FALSE, so each action does what the code does. It must FAIL (XFAIL).
- `check.sh`: runs the four cfgs and prints PASS, XFAIL or FAIL with the violated invariant and the sizes. `--edges` also counts edges.
- `mutations.txt`, `mutations.sh`: the model mutants, plus the guard that every invariant of the decided cfgs has one.
- `findings.sh`: runs each finding on codetoday narrowed to its family. The finding must be violated by name, its trace must end in the finding's step, and it must hold on the decided cfg.
- `coverage.txt`: the FORMAL_SYNC list.
- `GuideGraph.tla`, `GuideGraph-{create,resub,upgrade}.cfg`: the edge export (step 13). Each graph cfg is its checked cfg plus the action property `ExportEdge`.
- `export-guide-graph.sh`, `export-guide-graph.js`: run TLC on the graph cfgs, check the edges and write the fixtures. Tests: `scripts/tools/export-guide-graph.test.js`.
- `check-guide-graph-current.sh`: exports to a temp dir and compares with the committed fixtures.

## Table (plan step 10)

`gen-guide-table.py --oracle <dir>` imports the oracle by path (the calendar-oracle folder under scripts/tools on branch `formal/calendar-oracle`; never merge or copy it). It uses `guide_rules.guide_baseline` for the offset-zero window and `rules.anchored_window` for a relative offset ⟨⟨months, days⟩⟩. The script does no date arithmetic of its own: it only converts the oracle's dates to day numbers with `primitives.to_days`. The committed tables come from oracle ee2607f6.

- Rows: 3 anchors (B, S0, S1) × 5 rules × 28 offsets (months, days ≥ 0 and months + days ≤ 6), which is 420 rows. The bound 6 is the largest of MaxCreate, MaxResub and MaxUpgrade, read from the cfgs. A shift adds one month or one day per step, and no step lowers an offset, so these are all the offsets a cfg can reach.
- Loud lookups. The skeleton's InTable guard is gone. `Win` asserts when a key is missing, so a shift beyond the table stops TLC instead of being disabled without notice. Raise a step bound in a cfg without generating again, and both `--check` and TLC fail. Both were tried with MaxUpgrade = 7: `--check` exits 1, and TLC stops on `<<"GuideTable has no row", "B", "RA", <<1, 6>>>>`.
- The 315 placeholder rows of step 9 all equal the oracle rows. The placeholder had no errors.
- Rows are nested by anchor, rule and month. One flat `@@` chain of 420 rows overflows the TLC parser stack (StackOverflowError at the default -Xss).
- `ASSUME TableGoldens`: 12 rows worked by hand from the rule text (the comments give each step).
- Graph header facts (step 13). `GuideTable.tla` also carries `TableAnchorDate`, `TableAnchorDay` and `TableRuleText` (each rule's schedule_rule JSON in a quote-free form), written by `gen-guide-table.py` from its own ANCHORS and RULES. GuideGraph.tla prints them into the graph header, so the replays read the anchors and rules from the same source as the Table. No date or rule is typed a second time in JS.
- `ASSUME SharedWithAnchor`: `AnchorShared.tla` holds M-ANCHOR's pairs B1/R2 (= this model's B/RA) and S/R3 (= S0/RC). They are generated from **M-ANCHOR's own anchor and rule definitions**, copied in the script under M-ANCHOR's names, with the same oracle functions. AnchorTable.tla is not on this branch: it is on `formal/anchor-model-tla`. So the shared part is generated the same way, and the ASSUME checks that this model's anchors and rules still equal M-ANCHOR's. `--anchor-table` compared the 56 shared rows with the committed AnchorTable.tla of `formal/anchor-model-tla` (1ef9854b, built from oracle 22827811): 0 differ.

## Invariants (plan step 11, design section 5)

Each invariant reads only the state, the ghosts and the Table. None of them calls an action helper (PlanEntry, Finalize, ResumeCode, Stage, NewTodo, UserApply). Step invariants compare the state with `pre`.

| Design | Invariant | Rules | Mutants |
|---|---|---|---|
| G2 | WindowWellFormed | SR-011 | 1 |
| G5 | GridAtQuiescence | GR-01, GR-02, GR-06a, GR-08 | 2 |
| G5b | UpgradeWritesTable | GR-06a, LC-G2 | 2 |
| G6 (drain) | DrainCreatesExactlyUnended | GR-03, DC-Q11TODAY | 4 |
| G6 (upgrade) | UpgradeAddsExactlyUnended | GR-06c | 2 |
| G7 | CountMatchesCreated | GR-04, LC-G3 | 2 |
| G8 | TriggerWritesEarned | GR-08, GR-09 | 3 |
| G9 | UpgradeSparesTerminalAndPinned | GR-06b | 3 |
| G10 | GenerationKeepsIntent | GR-06a, GR-08c | 1 |
| G11 | AnchorMismatchRefused | GR-05, LC-G6 | 3 |
| G12 | OneTodoPerItem | GR-11 | 1 |
| G14 | GhostWritesEarned | guards G7, G8, G5b, G9 | 2 |
| G16 | InactiveNeverStaged | GR-07 | 1 |
| G17 | RefusalAlerted | GR-05, GR-10 | 1 |
| G18 | DrainOnce | GR-12 | 1 |

All 15 invariants are on in all four cfgs. G6 is split in two, so that the violated name tells a drain finding (F5) from an upgrade finding (F9).

Ghosts added for the invariants. `last.fin` holds the Todos as the finalizer found them. That is the state before the step, except in UpgradeRacing, where the user write lands between the call's read and the finalizer page. G5b and G9 read `fin`, so a G9 written against `pre` cannot miss F4. `op.seen` holds the device's cache at the tap, which G7 needs to tell a drain on the tap's inputs from a later one. `pre.shown` is there for G14. G14 checks that `fin` differs from `pre.todo` only in UpgradeRacing, and only on its item.

Mutants (`mutations.txt`, 29). Six of them set one fix flag to FALSE in a decided cfg (the code: F3, F4 twice, F5, F9, F10). The rest edit an action, a guard or the plan. None edits an invariant, the Table or AnchorShared. Each run keeps only the named invariant, and that invariant must be the one violated. The design's 9.1 list maps as follows:

- "Drain writes the Table row for anchor + 1 day" becomes an upgrade add one day late. In create.cfg the decided create trigger (GR-08b) puts a one-day-late drain window back on the grid, so G5 cannot see a late drain there. A staged upgrade add is skipped by the trigger, so G5 does see a late add.
- "Tap rewrites shown of the other device" and "a user write starts a create event" are the two G14 mutants.
- **Not killable (equivalent): "the trigger writes a hidden staged document" (G8).** A staged add is created from Table(anchor, v2 rule, offset zero) and cannot be shifted while hidden, so re-resolving it writes the same window. The trigger's hidden skip (GR-09) is therefore not proved by a mutant in this model. Replay of the trigger in step 14 has to cover it.

## codetoday (plan step 12)

`check.sh` reports codetoday.cfg as XFAIL. TLC stops at its first violation, and which invariant fails first depends on the worker timing: CountMatchesCreated and DrainCreatesExactlyUnended were each seen. `findings.sh` runs each finding alone. Each finding is one invariant restricted to the step that shows it (F3..F10 in the model):

| Finding | Invariant restricted to | Last step | Counterexample (scenario) |
|---|---|---|---|
| F3 | AnchorMismatchRefused on a drain that creates a Todo | Drain | resub-school: Tap(d1, S0), Tap(d2, S1), Drain(d1), archive, Purge, Drain(d2) writes i1 from S1 (486..516) while sub keeps S0 |
| F4 | G9 and G5b on UpgradeRacing | UpgradeRacing | upgrade-birth-fresh-donePinned: complete i1 during the call; the done Todo gets the v2 rule RA2 and window 59..65 |
| F4b | G5b on UpgradeResume | UpgradeResume | Interrupted, a relative shift, Resume: the staged offset-zero window comes back under the new offset |
| F5 | G6 (drain) and G7 on a drain | Drain | create-birth-endsToday-current: Tap, Drain; the count leaves out i3 (start 33 < today 42), and the drain writes it |
| F9 | G6 (upgrade) on a finalize step | UpgradeCall | upgrade-birth-straddle: the upgrade adds i4 (RD, ends day 23) on day 50 |
| F10 | G16 on an upgrade step | UpgradeCall | Unsubscribe, then UpgradeCall stages the unsubscribed subscription (gen staged) |

F5's drain half is true of `dev/build`. The SR-029 drain filter (9f6ca84e) is only on `origin/fix/decided-uncovered`, and `TodoRepositoryGuidesOperation+Feature.swift` on `dev/build` still writes every absent item. When that branch lands, F5's drain half becomes a decided behaviour, and Q11Filter splits into a drain flag (fixed) and a count flag (still open).

Agreement with the pins:

- Node pins (guide-findings.test.js in the functions tests of `formal/guide-node-pins`, run read-only from a detached worktree: 4 of 4 pass on today's code). F9 pins that an upgrade stages an added item whose window ended (2020-02-29), and the oracle gives that item the same window, 2020-02-01..2020-02-29. The model's F9 trace has the same shape (an ended v2 item added). F10 pins that the trigger stages an unsubscribed subscription and its Todo, which is the model's F10 trace. F11 (weekOfMonth) is outside pass L: no model rule has a weekOfMonth target. The oracle gives GG03 = 2027-05-05 and GG06 = 2027-05-02, where the pins record Node's 2027-06-07 and 2027-06-01.
- F1 Swift pin (`GuideFirstWindowClampPinTests.swift`, not run here: no iOS build in this lane). It is outside pass L too, because the Table is the oracle's single clamp. The oracle gives GG01 = 2025-04-29..2025-05-28, equal to the pin's baseline value. The pin's ScheduleResolver.resolve value (2025-04-28..05-27) is the double clamp.

## Graph export (plan step 13)

The shape is the anchor and state-graph lanes' (`formal/anchor-model-tla` export-anchor-graph, `formal/state-graph` State Graph Replay), applied to the three decided cfgs (design 7.1).

- **No VIEW.** `GuideGraph-<cfg>.cfg` is `<cfg>.cfg` plus `PROPERTIES ExportEdge`. The script refuses to run when anything else differs, or when a graph cfg has a VIEW. So TLC explores exactly the checked state space, and every invariant holds on the exported graph: the export runs report the same generated and distinct counts as check.sh. The design's VIEW list leaves out `scen`, which would merge the current and legacy scenarios, so it is not used.
- **What an edge prints.** `ExportEdge` prints one integer tuple per generated transition: the scenario, the state before, the step (`last'`), its outcome, the item mask the screen counted on an ok Tap, and the state after. The layout is at the top of GuideGraph.tla. It prints only integers and model constants, because TLC interns every string it builds. The ghosts `pre`, `last`, `steps`, `shown`, `op.seen` and `op.tapToday` are not printed, since no action reads them. The converter drops the duplicates they cause.
- **Checks in export-guide-graph.js** (each has a failing test): one printed tuple per generated transition; one outcome and one successor per step from one state; every source state holds an edge for each action instance Next enables there (`enabledActions` mirrors the guards); a refused step changes nothing but its op and alerts; every field inside its code; every day inside 2031-2033. With all three cfgs, `--coverage` then requires an edge for every code path below.
- **Fixtures** (`parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph/<cfg>/`, inside the test bundle's Fixtures folder reference): `graph.json` holds the header facts (items, anchors, rules as schedule_rule JSON, scenarios, families, flags, the 420 Table rows and their sha256), TLC's counts, counts per action, outcome and code path, and the sha256 of both tables. `states.txt.deflate` and `edges.txt.deflate` are raw DEFLATE of the sorted tables. The formats are at the top of export-guide-graph.js.
- **Same bytes.** Two exports, one with TLC_WORKERS=8 and one with 1 worker (create, resub) and 4 workers (upgrade), gave byte-identical files. `check-guide-graph-current.sh` exits 0 on the committed fixtures.

Model changes in step 13, both made so that a code path the design names has an edge:

- `UpgradeCall` and `UpgradeResume` on an unsubscribed subscription are **refused** with `subscription_inactive` under InactiveSkip (GS7), where before they were disabled. Design 7.2 and 7.3 expect upgrade-on-inactive edges (KNOWN_DIFFERENCES for GR-07 and an emulator pick), and a disabled action has no edge. The refusal writes nothing. With InactiveSkip FALSE the actions are as before.
- `revert` joins the upgrade family's user writes (design 7.2: toggleTodo revert is real Swift code). Adding it to the create family instead makes create.cfg fail G5. That is finding F15 (below), so it is not done.

Model change in the review fixes (review of a44e7508, B1). UpgradeResume finalized a stage after an Unsubscribe and a re-add, and on an unsubscribed subscription it set `sub.gen = "staged"` again. The code does neither (Resume above): it refuses with guide_upgrade_superseded and writes nothing. The resume now finalizes only when the subscription is active and still carries the stage; every other unrefused resume is guide_upgrade_superseded with no write, and guide_target_missing comes first on either subscription state. No state field was added: `sub.gen` is the subscription's pending_generation. Probes (one temporary invariant each, scratch copy): before the change the reviewer's (a) `Tap > UpgradeInterrupted > Unsubscribe > Drain > UpgradeResume` ends ok in upgrade.cfg and in codetoday, and (b) `... > Unsubscribe > UpgradeResume` stages the unsubscribed subscription in codetoday. After it both hold. Also after it, in both cfgs: a superseded resume on an active subscription is reached at depth 5; a stage whose subscription lost the marker arises only from an Unsubscribe; a superseded resume never writes; and in codetoday no UpgradeResume violates G16, so findings.sh no longer accepts UpgradeResume as an F10 end step. The converter treats guide_upgrade_superseded on UpgradeResume as a refusal (nothing may change) and requires the `upgrade.resumeSuperseded` path.

| cfg | distinct | generated | depth | TLC seconds (export) | states | source states | edges | fixture bytes |
|---|---|---|---|---|---|---|---|---|
| create | 87,390 | 202,004 | 7 | 27 | 19,029 | 4,894 | 61,772 | 379,953 |
| resub | 26,567 | 64,860 | 7 | 11 | 5,030 | 1,407 | 16,670 | 111,156 |
| upgrade | 948,011 | 2,316,743 | 6 | 333 | 313,024 | 57,846 | 844,445 | 5,271,389 |

imac, TLC_WORKERS=8. The whole export, conversions included, took 668 s (412 s in a later check-guide-graph-current.sh run). Printing the tuples makes TLC about 10 times slower than check.sh. Every cfg is under the design's 2M-edge cut.

Code paths (design 4.3 and 7.2) and the edges that reach them. Counts are per cfg (create / resub / upgrade):

| Path | Code | Edges |
|---|---|---|
| tap.firstAdd | GuideDetailView.saveGuide :206-221, OnboardingFlowViewModel :219-229, guideCreatePayload TodoRepositoryGuides.swift:194-249 | Tap ok, no cached subscription: 3,242 / 2,316 / 0 |
| tap.reAdd | GuideDetailView save on an unsubscribed child | Tap ok, cached subscription unsubscribed: 98 / 60 / 0 |
| tap.count | GuideDetailView preview and count :85-97, :210 | Tap ok that counts a strict subset: 1,980 / 439 / 88,160 |
| tap.bundleV2 | guideCreatePayload from an updated bundle | Tap v2: 0 / 0 / 44,080 |
| tap.refuse | GR-05 pre-check (GS1) | Tap anchor_mismatch: 0 / 365 / 0 |
| drain.notQueued | applyGuideOperationTransaction context :80-89 | Drain not_queued: 4,036 / 1,070 / 2,393 |
| drain.createSubscription | TodoRepositoryGuidesOperation+Feature.swift:119-139, :188-203, ack :72 | Drain ok, no subscription: 16 / 14 / 0 |
| drain.reactivate | TodoRepositoryGuidesOperation+Feature.swift:119-139 | Drain ok on unsubscribed: 114 / 64 / 1,558 |
| drain.onActive | TodoRepositoryGuidesOperation+Feature.swift:119-139 | Drain ok on active: 712 / 296 / 12,208 |
| drain.versionFromSubscription | TodoRepositoryGuidesOperation+Feature.swift:55-56 | Drain ok on a version-2 subscription: 0 / 0 / 9,014 |
| drain.writesTodos | TodoRepositoryGuidesOperation+Feature.swift:188-203 | Drain ok that creates a Todo: 16 / 29 / 1,317 |
| drain.skipsEnded | GR-03 filter | Drain ok that leaves out an ended item: 320 / 0 / 2,232 |
| drain.legacyClient | legacy payload (exclusive end) | 8 / 0 / 0 |
| drain.refuse | GR-05 drain refusal | Drain anchor_mismatch: 0 / 296 / 0 |
| sync.listener | listener into the cache | Sync: 4,044 / 2,240 / 0 |
| trigger.hiddenSnapshot | normalizeCreatedGuideTodo guide-window-end.js:53-66, GR-09 | CreateTrigger hidden: 0 / 0 / 30,487 |
| trigger.legacyShorten | guide-window-end.js:53-66, GR-08a | 1,765 / 0 / 0 |
| trigger.legacyChanged | guide-window-end.js:56-60 lastUpdateTime | 2,699 / 0 / 0 |
| trigger.legacyPortion | classifier, month portion | 2,169 / 0 / 0 |
| trigger.moves | create re-resolve, GR-08b (M-ANCHOR S4) | 1,765 / 0 / 0 |
| trigger.keeps | trigger that leaves the Todo | 8,860 / 3,300 / 948 |
| user.complete, user.revert | toggleTodo FamilyDataStore+TodoToggle.swift:15 | complete 10,779 / 0 / 110,944; revert 0 / 0 / 38,935 |
| user.archive | client archive | 0 / 3,300 / 149,879 |
| user.shift1d, user.shift1m, user.pin1d | commitChainShift chain-shift.js:111-216 solo modes | shift1d 8,747 / 0 / 93,263; shift1m 0 / 0 / 93,263; pin1d 10,779 / 0 / 0 |
| purge | maintenance.js:16, lifecycle-retention.js:57 | 0 / 759 / 50,094 |
| unsubscribe | unsubscribeGuide subscriptions.js:49-120 | 3,938 / 1,066 / 50,074 |
| upgrade.update, .remove, .add | planCriticalGuideUpgrade lifecycle.js:94-184, add loop guide-upgrade-apply.js:142-183, finalizer :277-350 | UpgradeCall ok: 5,242 / 4,767 / 4,619 (upgrade) |
| upgrade.skipsEnded | GR-06c (GS5) | 3,404 (upgrade) |
| upgrade.sparesDoneOrPinned | activeTodoForGuideUpgrade lifecycle.js:90-92 | 4,177 (upgrade) |
| upgrade.callInactive, upgrade.resumeInactive | query guide-upgrade-apply.js:29-38, guide-upgrade.js:105-120 (GS7) | UpgradeCall 1,911, UpgradeResume 854 on unsubscribed (upgrade) |
| upgrade.resumeAfterShift | resume over a staged upd whose Todo has a relative intent (F4b, GS6; an emulator pick) | 4,024 (upgrade) |
| trigger.stillHidden | the trigger on a document that is still a hidden staged add (GR-09; an emulator pick) | 4,202 (upgrade) |
| tap.onActiveCache | a Tap with an active cached subscription (onboarding or a stale second device) | 712 / 379 / 88,160 |
| drain.besideExisting | TodoRepositoryGuidesOperation+Feature.swift:188-203 writes items beside an existing one (F14 index pairing) | 0 / 15 / 1,317 |
| drain.endsToday, drain.endedYesterday | GR-03 boundaries GG12 and GG13 | 2 and 24 (create) |
| upgrade.interrupted | staging guide-upgrade-apply.js:252-275 | 8,323 (upgrade) |
| upgrade.resume | staged overlay :98-117, restore :118-141 | 6,863 (upgrade) |
| upgrade.resumeSuperseded | the same-id resume after an Unsubscribe and a re-add: claim lifecycle-operations-store.js:53-57, :94; finalizer guide-upgrade-apply.js:306-310 (F17) | 6 (upgrade) |
| upgrade.resumeTargetMissing | :197-201 guide_target_missing | 42 (upgrade) |
| upgrade.resumeReaddsPurged | add loop :147-148 | 74 (upgrade) |
| upgrade.racing.complete, .shift1m, .pin1d | guideFinalizerPage hook :289-295 | 15,552 / 14,739 / 15,552 (upgrade) |

Not in the graph, with the reason (printed by `--coverage` too):

- The iOS projection that hides a document with pending_generation (TodoRepositoryMapping+Feature.swift:116-169). The upgrade family has no Sync (design section 6), and Sync runs no code on either platform (design 7.2).
- date_out_of_range (GR-10). Every model anchor is in range. It is covered by an oracle column and the planner unit test GG14 (design section 5).
- GuideDetailView.resolvedAnchorDate and baseEntryYear (GR-01, GS9). Anchors are model constants. It is covered by the GS1 planner unit test (design section 5).
- Window string to screen text: in no model (design 7.2).
- The GR-06c boundary, an upgrade add whose window ends on the call's day (the 9.2 mutant "<=" for "<" after GS5). No upgrade scenario has a v2 item ending on its start day. Adding one makes upgrade.cfg fail G6: finding F16.
- weekOfMonth targets and the year+month double clamp (GS3, GS4, F1, F11). No model rule has them; they are oracle rows (design section 3).
- member_anchor_missing and incomplete_guide_anchor (LC-G4). Every model member has a civil date.

The Table in the header is compared with the oracle only when `CALENDAR_ORACLE` is set. `export-guide-graph.sh` then runs `gen-guide-table.py --check`, and `check-guide-graph-current.sh` passes the variable through. Without it, the header Table is GuideTable.tla as committed.

**F15 (found in step 13, open for the lead).** A legacy-client Todo that is completed before its create trigger runs keeps its exclusive end. The trigger leaves a done Todo alone (GR-08c), and the legacy fix's "unchanged since create" precondition fails. A revert then leaves a pending Todo off the Table, which G5 forbids. Trace in create-school-straddle-legacy with revert added to the create family:

1. Tap(d1, S0).
2. Drain writes i1 = RA at 120..151, with the exclusive end.
3. CreateTrigger(i2).
4. complete i1.
5. CreateTrigger(i1) changes nothing (done; rev 2 ≠ crev 1).
6. revert i1 leaves it pending at 120..151, where the Table has 120..150.

The decided flags violate G5 at MaxCreate 6. The code flags violate it too at MaxCreate 7 (the code also creates the ended i3, so the trace needs one more trigger). So this is a gap in the decided rules, not a missing fix. Possible rules: the trigger also fixes a done legacy Todo, a revert re-resolves, or G5 exempts a legacy end. The migration `scripts/tools/migrate-inclusive-window-end.js` may already cover stored data; that was not checked here.

**F16 (found in step 13, open for the lead).** A resume on a later day adds a staged v2 item whose window ended in between. Probe: a fourth upgrade scenario, birth with today 23 (RD = i4 ends on day 23), every flag TRUE, and upgrade.cfg fails UpgradeAddsExactlyUnended (G6b) at depth 5:

1. Tap.
2. UpgradeInterrupted on day 23 stages i4 as an add (end 23 >= 23).
3. DayPasses.
4. UpgradeResume on day 24 finalizes the add, although i4 ended yesterday.

Under FinalizerRereads an add entry stays an add (Finalize), so GR-06c's "the server today of the call" is not checked again on a resume. The lead has to decide whether the resume re-checks the end and what happens to the staged hidden document if it does. Until then the scenario is not in upgrade.cfg, so the GS5 boundary mutant has no edge (see "Not in the graph"). This was the blind spot named below; it now has a trace.

**F17 (found in the review fixes, a product defect, not decided).** An upgrade that is interrupted after staging, then an Unsubscribe and a re-add of the Guide, leave the Todos hidden on iOS with no way back through the same call. Trace (TLC probe with one temporary invariant; the same depth-5 path in upgrade.cfg and in codetoday narrowed to the upgrade family), upgrade-birth-fresh-donePinned (i2 done, i3 pinned):

1. Tap(d1, B) queues a re-add on the device.
2. UpgradeInterrupted stages i1 as upd (pending_generation on the Todo) and i4 as a hidden add; i2 and i3 are spared; the subscription carries the stage.
3. Unsubscribe nulls the subscription's pending_generation and marks the operation superseded (subscriptions.js:92-111). The Todos keep theirs.
4. Drain (the re-add) reactivates the subscription with `unsubscribed_at: null, active: true` only (TodoRepositoryGuidesOperation+Feature.swift:131-138). It writes no Todo: every item of the bundle already has a document.
5. UpgradeResume (same operation id) is refused with guide_upgrade_superseded and writes nothing (see Resume above).

After step 4 the subscription is active with no active_generation, so iOS drops every Todo that has a pending_generation (TodoRepositoryMapping+Feature.swift:126-127): the pending Todo i1 disappears from the list, and the hidden add i4 stays hidden. In upgrade-birth-fresh the same path hides i1, i2 (staged for removal) and i3. The re-add brings none of them back. Ways out, read at file:line and not executed (none is modelled):
- The Guide-update trigger (guide-upgrade-trigger.js:17) passes no scope, so clientOperationId is null and the operation id is the same on every run for that version (guide-upgrade-apply.js:82-97). A trigger-driven upgrade meets the same superseded operation each time.
- A callable upgrade with a new client operation id is a new operation. It re-plans the staged pending Todos (status pending, lifecycle.js:90-92, :118), so i1 comes back. The hidden add has no status, so the planner skips it (:91, :118), and the add loop skips it because the item already has a document (guide-upgrade-apply.js:146-148). So i4 stays hidden even then.

The code side was read at file:line, not executed.

Pin-test proposal (no app code changed here). A functions test under the Firestore emulator, because memoryDb in functions/test supports equality queries only and the upgrade needs `guide_version <` and the collectionGroup query (guide-upgrade-apply.js:29-35): seed a v1 subscription with three Todos and a v2 Guide; make applyCriticalGuideUpgrade stop after staging (the anchorHooks.guideFinalizerPage hook throwing); call unsubscribeGuide; write the drain's reactivation fields; call upgradeGuide again with the same client operation id and the re-read updated_at. Pin today's behaviour: the call rejects with guide_upgrade_superseded, the operation is `finalizing`, the subscription has pending_generation null, and every Todo still has its pending_generation. When the lead decides the rule (for example: Unsubscribe clears the Todos' stage, or the re-add restores or re-plans it), the pin flips to the decided assertion. The model edge is `upgrade.resumeSuperseded` in the upgrade graph, so the step-14 replay runs the same path.

## Size (plan steps 10-12, 2026-11-23)

Machine: imac (x86_64, 16 cores, macOS 26.7.3), TLC 2.19 (pinned jar sha256 936a2620...), Temurin Java 25.0.5, 8 workers (`TLC_WORKERS=8`). Edges: one worker, `VIEW EdgeView`.

| cfg | result | distinct | generated | depth | seconds | edges | edge seconds |
|---|---|---|---|---|---|---|---|
| create | PASS | 87,390 | 202,004 | 7 | 4 | 71,494 | 9 |
| resub | PASS | 26,567 | 64,860 | 7 | 3 | 21,589 | 4 |
| upgrade | PASS | 752,574 | 1,850,371 | 6 | 17 | 691,727 | 91 |
| codetoday | XFAIL | 88 | 105 | 3 | 2 | - | - |

The generated counts equal round 2's (202,004 / 64,860 / 1,850,371), so the new table and ghosts changed no behaviour. Step 13 changed upgrade (revert, the subscription_inactive refusal): it is now 948,011 distinct, 2,316,743 generated, 25 s, and codetoday 89 / 106 (see Graph export). Distinct states grew by 8 (create) and 5 (resub), from `op.seen`. Edges grew in create and resub for the same reason. mutations.sh takes about 45 s and findings.sh about 95 s.

## Model

Days count from 2031-01-01 (day 0). Items: version 1 has i1 (RA), i2 (RB), i3 (RC). Version 2 has i1 (RA2), i3 (RC), i4 (RD): i2 is removed and i4 is new. Anchors: B (birth, 2031-01-20), S0 (school, 2031-03-01), S1 (school, 2032-03-01).

Windows at offset zero (from the oracle Table; the placeholder rows were equal):

| Anchor | i1 RA | i2 RB | i3 RC | RA2 (v2 i1) | RD (v2 i4) |
|---|---|---|---|---|---|
| B | 59..89 | 79..89 | 33..42 | 59..65 | 22..23 |
| S0 | 120..150 | 140..150 | 73..82 | 120..126 | 62..63 |

Scenarios (one family per cfg):

- create (MaxCreate = 6), device d1, the scenario's client (current or legacy): birth fresh (today 19), birth straddle (today 50: i3 and RD have ended, i1 and i2 have not), birth endsToday (today 42 = i3's end, so a DayPasses makes it end yesterday), school straddle (today 100: i3 and RD have ended).
- resub (MaxResub = 6): school, today 59. d1 taps S0. d2 taps S0 or S1 (a second device with another anchor).
- upgrade (MaxUpgrade = 5): a subscribed version-1 Guide with three Todos on B. Today 19 (fresh) or 50 (straddle). A third scenario has i2 done and i3 pinned.

The design's straddle wording ("after i1's end, inside i2's window, before i3") does not fit these windows (the oracle gives the same windows as the placeholder). The scenarios above keep its purpose: some items have ended and some have not, and under S0 RD ends before today.

Actions: Tap(d, a, b), Drain(d), Sync(d), CreateTrigger(i), UserWrite(i, k), Purge(i), Unsubscribe, UpgradeCall, UpgradeInterrupted, UpgradeResume, UpgradeRacing(i, k), DayPasses (at most once). Each cfg family enables only the actions in the design's section 6 table. UserWrite kinds: create {complete, shift1d, pin1d}, resub {archive}, upgrade {complete, revert, shift1d, shift1m, archive} (revert since step 13). UpgradeCall and UpgradeResume on an unsubscribed subscription are refused with subscription_inactive when InactiveSkip is TRUE (step 13). The design's "shiftRel ±" in upgrade is +1 day and +1 month here. UpgradeRacing kinds: {complete, shift1m, pin1d}. Purge has no archived Todo to act on in create, because create has no archive write.

Todo record: window (s, e), status, prev, intent, rule (schedule_rule), ver (guide_version), hidden (a staged upgrade add with no Todo fields), ch (the create snapshot was hidden), pg (the document carries the upgrade's pending_generation), by, trig, rev, crev.

Round 2 decisions, each from the code (line numbers at the round 2 head):

- Bundle. Tap plans from the Guide JSON in the app bundle (KoreanTemplates.swift:202; guideCreatePayload TodoRepositoryGuides.swift:211). In the upgrade family Tap takes b ∈ {1, 2}: an old build has v1, an updated build has v2. create and resub use v1 only. The op carries b; Drain writes the items and rules of b; the count uses b.
- Drain version. Drain stamps the subscription's guide_version when the subscription exists, else the payload's 1 (TodoRepositoryGuidesOperation+Feature.swift:55-56, :69, :198; TodoRepositoryGuides+Feature.swift:109; payload 1 at TodoRepositoryGuides.swift:214, :237). So rule and version are separate fields: a v1-bundle Todo can carry version 2 (reached: i2 with RB and version 2), and a v2-bundle Todo version 1 (reached: i4 with RD and version 1). Round 1's "iOS stamps guide_version 1" was wrong.
- Count (shown). Code today counts every bundle item whose start is not before today and does not exclude existing Todos (GuideDetailView.swift:85-97 futureItemCount, saved at :210). With Q11Filter the decided GR-04 set stays (end >= today, minus the cached ids).
- Finalize. An upd entry merges the planner payload only: title, task_type, schedule_rule, sort_order, window, precision, guide_version, guide_hash (lifecycle.js:155-163, written at guide-upgrade-apply.js:326-333). Status and shift_intent are not in it, so a racing write keeps them: a completed Todo stays done and gets the v2 window; rel(1,0) keeps its intent with the offset-zero window; a pin keeps its intent with a moved window. A rem entry archives with previous_status = the Todo the plan read (:336-345).
- Resume. A resume is the same call retried with the same client operation id (guide-upgrade.js:97-100). The operation is already finalizing, so nothing is staged again (lifecycle-operations-store.js claimLifecycleOperationChunk). The call re-plans each Todo overlaid with its staged payload (:98-117), which has no status or intent. Per persisted target (:222-224): upd on a Todo still pending and unpinned gets the staged payload back (:118-141): the staged window with the current intent (F4b). upd on a done, archived or pinned Todo: the planner drops it (lifecycle.js:90-92) and :203 skips it, so nothing is written and its pending_generation stays (pg). upd on a purged document: the add loop (:147-148) re-adds the item under the same id, created whole (ch FALSE). rem: archived with previous_status = the current status (an archived Todo gets "archived"). A rem target whose document was purged makes the call throw guide_target_missing (:197-201) before any write, so the stage stays forever (ResumeBlocked). This throw is the code's in every cfg, on an active or an unsubscribed subscription alike; the decided rules do not change it. A resume finalizes only while the subscription still carries the stage (sub.gen = "staged", its pending_generation with this operation id). An Unsubscribe during the stage nulls that marker and marks the operation superseded (subscriptions.js:92-111), and a reactivating drain does not restore it (TodoRepositoryGuidesOperation+Feature.swift:131-138). The same-id resume then claims nothing (the cursor is at the end, lifecycle-operations-store.js:53-57), flips the operation to finalizing (:94), and the finalizer throws guide_upgrade_superseded on the subscription entry before any write (guide-upgrade-apply.js:306-310). The model's resume writes nothing there and the stage stays (finding F17). The edge stands for a retry that re-read the subscription timestamp; a verbatim retry fails earlier with stale_subscription_updated_at (guide-upgrade.js:97-101) and writes nothing either.
- iOS projection. A document with pending_generation is hidden while the subscription has no active_generation, and after finalize an upd payload has no status, so it stays hidden (TodoRepositoryMapping+Feature.swift:116-169; active operation from active_generation, TodoRepositoryTodoFetching.swift:116-124). ScreenVisible = Visible and not pg. So a Todo that a resume skipped (done during the interruption) disappears from the iOS list.
- Create trigger. It classifies the create snapshot (guide-window-end.js:54). An upgrade add is always created by staging, as a hidden document with no schedule_rule (:262-272), so the trigger sees notComponent even after the finalize merge (ch TRUE). Only a resume's re-add of a purged item is created whole.

Fix flags (TRUE = the decided rule, FALSE = the code today): Q11Filter (GR-03, GR-04), ResubRefuse (GR-05), UpgradeSkipsEnded (GR-06c), FinalizerRereads (GR-06a/b, LC-G2), InactiveSkip (GR-07), ReanchorOnCreate (GR-08b).

Ghosts: `pre` (the state before the last step), `last` (the step and its outcome), `steps`, `shown` (the item set of the last tap).

Deviations from the design text (rounds 1 and 2):

- Item version: decided by the code (see Drain version above), not by the design.

Modelling limits (round 2):

- UserWrite acts on any existing, not hidden document, also one that iOS hides (pg, or an unsubscribed subscription). That stands for a device whose listener has not delivered the staging write (offline). The interrupted-then-completed path (P2) needs it.
- A retry with a new client operation id is not modelled: it fails stale_subscription_updated_at unless the client re-read the subscription (guide-upgrade.js:97-101). With a re-read timestamp it is a new operation that plans again over the Todos and the stale pending_generation of the superseded stage. It brings back F17's staged pending Todos but not a hidden staged add (see F17), and it is not in the graph: UpgradeCall needs no stage (`~staged.on`).
- ServerView still hides nothing for an unsubscribed subscription (iOS drops its Todos through inactiveSubscriptionIds); only the decided GR-04 count reads it.

Not modelled yet: GR-10 (out of range; every anchor here is in range), GR-01 (anchors are constants), and the alerts that need M-SYNC's Q-H.

## Size (round 2, 2026-11-23, before the invariants)

Machine: M4 (arm64, 10 cores, macOS 27.2.1), TLC 2.19 (pinned jar sha256 936a2620...), Homebrew OpenJDK 21.0.9. Same method as below.

| cfg | distinct states | generated | seconds | depth | edges | edge-run seconds |
|---|---|---|---|---|---|---|
| create | 87,382 | 202,004 | 6 | 7 | 69,894 | 14 |
| resub | 26,562 | 64,860 | 3 | 7 | 20,782 | 6 |
| upgrade | 752,574 | 1,850,371 | 33 | 6 | 691,727 | 178 |
| codetoday | 1,235,959 | 2,900,400 | 52 | 7 | 1,130,029 | 125 |

create and resub are unchanged, as they must be: no round 2 change reaches them with new values. upgrade grew by 178,651 states: the v2 bundle on Tap alone gives 581,683 (+7,760; measured with TapBundles = {1} in a scratch copy); the rest comes from the finalize and resume writes that keep status and intent, the pg marker, and the guide_target_missing branch. codetoday grew for the same reasons plus the count without the cache exclusion. Every cfg is under the cut thresholds (3 minutes on the M4 and 2M edges), so no section 6 cut is applied.

Round 2 reachability probes (temporary invariants in a scratch copy, upgrade scenarios with every flag FALSE; each violated, so the state is reached): racing complete leaves a done Todo with the v2 rule and version; racing shift1m leaves rel(1,0) with the offset-zero window; racing pin1d leaves a pin with a moved window; a resume leaves a pending rel Todo off its Table window (F4b); a resume leaves pg on a Todo done during the interruption; a resume archives a done rem Todo with prev done; guide_target_missing; a resume re-adds a purged upd item created whole; a drain Todo with version 2; a v1 rule (RB) with version 2; a v2 rule (RD) with version 1; a create trigger that saw a hidden snapshot on a now-visible Todo. These hold (no violation): after racing complete the Todo is not pending; a resume never makes a done or archived Todo pending; racing shift1m keeps intent rel; UpgradeCall and UpgradeResume never change a visible Todo's intent, and change its status only to archived.

## Size (plan step 9 measurement, 2026-11-22)

Machine: imac (x86_64, 16 cores, macOS 26.7), TLC 2.19 (pinned jar sha256 936a2620...), Temurin Java 25. Seconds are wall time from `check.sh`, JVM start included. Edges: a second run with `VIEW EdgeView` (`<<scen, pre, last, sub, todo, op, cache, staged, today, alerts>>`, without `steps` and `shown`) and one worker, so breadth first keeps the shallowest copy of each edge; edges = distinct views minus initial states. This is the count the state-graph export writes after it drops the duplicates that `steps` causes.

| cfg | distinct states | generated | seconds | depth | edges | edge-run seconds |
|---|---|---|---|---|---|---|
| create | 87,382 | 202,004 | 7 | 7 | 69,894 | 16 |
| resub | 26,562 | 64,860 | 4 | 7 | 20,782 | 4 |
| upgrade | 573,923 | 1,355,581 | 13 | 6 | 523,183 | 63 |
| codetoday | 784,491 | 1,875,116 | 18 | 7 | 711,479 | 77 |

Every cfg is under the design's cut thresholds (3 minutes on the M4 and 2M edges per cfg) on the imac, which is the slower machine. So no section 6 cut is applied: MaxSteps stay 6, 6 and 5, and UserWrite in upgrade keeps all four kinds. A reachability probe (temporary invariants, not committed) confirmed these paths are reached: an ok drain, a straddle drain that skips an ended item, a legacy end shortened by the create trigger, DayPasses, anchor_mismatch in resub, purge, a racing upgrade, a resume, a create trigger on a hidden staged document, and under codetoday the F3 shape (a Todo written from S1 while the subscription keeps S0) and the F10 superseded call.

## How to run

```bash
D=.agents/skills/formal-guide-generation
TLC_WORKERS=8 CALENDAR_ORACLE=<calendar-oracle dir> $D/check.sh   # PASS x3 and codetoday XFAIL, plus the table check
$D/check.sh --edges                                                 # also counts edges
TLC_WORKERS=8 $D/mutations.sh                                       # every mutant caught by its named invariant
TLC_WORKERS=8 $D/findings.sh                                        # F3, F4, F4b, F5, F9, F10 in codetoday
TLC_WORKERS=8 CALENDAR_ORACLE=<calendar-oracle dir> $D/export-guide-graph.sh   # writes the three graphs (7 to 11 min)
TLC_WORKERS=8 $D/check-guide-graph-current.sh                       # the committed graphs equal a fresh export
node --test scripts/tools/export-guide-graph.test.js                # the converter's checks
python3 -I $D/gen-guide-table.py --oracle <calendar-oracle dir> [--check] [--anchor-table <AnchorTable.tla>]
```

For `<calendar-oracle dir>`, use the calendar-oracle folder under scripts/tools in a detached worktree of `origin/formal/calendar-oracle`. Exit 2 from any script means the toolchain or the oracle is missing, or the jar is not the pinned 2.19. Report that as blocked, never as green. Keep TLC_WORKERS at 8 or fewer.

## Deliberate blind spots (design section 6)

More than one Guide or member; multi-page staging and finalize; the family-wide trigger path beyond one family; the guideCreate queue's retries and order (M-SYNC); an anchor change (M-ANCHOR); a client that ignores GR-03 (an old build). Also: F1 and F11 (they live in the oracle and the real-code tests, not in pass L); GR-10 and GR-01 (anchors are constants and in range); a resume after DayPasses whose staged add ended in between (no upgrade scenario has an item ending on its start day, so G6's "the step's today" is not exercised on that path; step 13 showed that adding one fails G6, finding F16).

Planned mutants with no killing run (review S2), each with its reason, owner and step:

- **"The trigger writes a hidden staged document" (design 9.1, G8, GR-09).** Equivalent in this model: a staged add is created from Table(anchor, v2 rule, offset zero) and cannot be shifted while hidden, so a trigger that re-resolves it writes the same window. No model mutant can fail G8 here, and a scenario that makes it observable would need a hidden document with a window off its Table row, which no code path creates. Owner: the Node graph replay (plan step 14). It runs normalizeCreatedGuideTodo (guide-window-end.js:53-66) on the `trigger.stillHidden` and `trigger.hiddenSnapshot` edges of the upgrade graph, and design 9.2's real-code mutant that drops the GR-09 skip must fail that replay. Step 14 does not close until it does.
- **The GR-06c boundary, "<=" for "<" after GS5 (design 9.2).** A real-code mutant, and no graph edge has a v2 item ending on the call's day, because the scenario that has one (today 23, RD ends 23) fails G6b by finding F16. Owner: the lead's F16 decision first. After it, the M-GUIDE lane adds that scenario to upgrade.cfg (with the decided resume rule), re-exports, and step 14 must kill the 9.2 mutant on the new `upgrade.addEndsToday` edge. Until then `--coverage` prints the gap under "Not in the graph".
