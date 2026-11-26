---
name: formal-scheduler
description: "Formally verify RescheduleCoordinator notification rescheduling with TLA+: interleaved passes, the reconciliation chain, permission refusals, session activation, relaunch, the day change and the background refresh. Pins every defect it found (F1, H1, F2, H2) as fixed: S6, S7 and S8 have landed."
---

# Formal Scheduler Verification

Use this skill when you change `RescheduleCoordinator` (its `+Scheduling` and `+Reconciliation` files), `BackgroundTaskRegistrar`, `NotificationScheduling`, `SlotAllocator` or `PromotedTodoScheduler`, or anything that starts, orders or cancels a notification pass. `coverage.txt` lists the covered files. `scripts/verify/check-formal-sync.js` fails when one of them changes without moving its `sync` line.


## Known limits (after review round 9, 2026-11-26)

The review rounds stop here (lead's stopping line). What the checks above still let through:

- **A deliberate weakening in one reviewed commit.** An edit to the policy files (cfgs.txt, gen-cfgs.js's schema, expected.txt, mutations.txt) and the spec that keeps every mutant killed by its invariant, every count at or above 90% of DISTINCT and every coverage rule passes. The independent reviewer judges it; the POLICY lines, printed on every pass against the merge base with dev/build, list what changed and mark what got weaker.
- **Vacuity is per mutant.** Each pass cfg proves only that its MUTANTS pairs still fail on their invariants. CodeTodayRace and CodeTodayDrop carry their whole measured fingerprint, and K_Core five pairs. The other cfgs carry one pair each, so a cut that keeps that one path passes, unless the distinct floor or the mutation set notices.
- **The distinct floor is one-sided.** More states pass. A trade that removes interleavings and adds states elsewhere passes when no mutant notices. Example: PRIO TRUE with MaxFlips 4 on CodeTodayDrop, 449,812 states. Checked on 2026-11-26: every fingerprint mutant, the F2 seed M22 included, still dies on its own invariant there, and the PRIO change prints a POLICY line.
- **The mutation set runs each block on its kill cfg only.** check.sh's set runs (the gate's fast set included) run all of mutations.sh. An invariant narrowed so that every block still dies passes.
- **Which invariant is named first.** Main rows run TLC with the workers expected.txt gives (auto). Vacuity rows run one worker, because with several the first violated invariant can vary.
- **Still open from earlier rounds:** D (the trace decoder's signedOut ?? false), r4 N1 (a transient auth error at launch clears the queue: owner question), and Q-F6 (one device check of the real BGTaskScheduler path).

## What the model is

`RescheduleCoordinator.tla` is a code-level model of `performReschedule`. Passes interleave only where the code awaits: the permission query, each OS add, the `reconciliationTail` chain and the denied path's tail await. Each action comments the code lines it stands for, at origin/dev/build 0075bc54. The covered files are unchanged at the sync commit.

- **Environment steps:** ActivateSession (signed out to loading), SessionReady (loading to ready: snapshot copied, debounce armed), Change, Reset (sign-out or nil session), FlipPerm, Midnight (one-shots fire), Relaunch (the statics reset, the OS queue survives), EnterForeground, RefreshFire.
- **Pass steps:** Start (debounce or foreground), PermReturn, ReconcileStart, AddReturn, PostPerm, and the denied path (LinkedDrop since S7; Drop before it).
- **Switches:** `FIX` ⊆ {"ctxInTail", "dropInTail", "keepAtLaunch", "dayArm"} turns on fix S6 (plan inside the chain), fix S7 (always link the denied drop), Q-F4 (dayArm: Midnight arms the debounce in a ready session) and fix S8b (before this process had a session, activation and a reset that is not a sign-out keep the queue; the variable `seen` records a session in this process, and Relaunch clears it). A keep also keeps the delivered notifications (owner Q9, 2026-11-25). `Reset(TRUE)` is a sign-out and also a launch whose session check finds no valid session, which clears the queue and keeps the tray (owner Q2/Q10, 2026-11-25; `RescheduleCoordinator.launchSessionChecked`). The screen shown decides nothing: a valid-session launch may pass through start (review r3 finding 1). `REFRESH` is "gated" (S8: the refresh is registered and waits for a ready session) or "none" (the code before S8, which never registered it). `PRIO = TRUE` runs a ready internal continuation before any external step. Only the replay graphs use it.

### Invariants

| # | Invariant | Holds |
|---|---|---|
| I1 | NoDuplicateChannel | every state: no Todo is in a live briefing body and in its own live request |
| I2 | QuiescentClaimsMatchOS | at rest, in a ready session, day seen: claims = OS ids |
| I3 | QuiescentSessionIsolation | at rest: only the current generation is queued, or (no session or loading) only what the launch found |
| I4 | QuiescentExactMatch | at rest, fresh, allowed, last commit clean, not loading: OS = desired |
| I5 | QuiescentDeniedEmpty | at rest after a refusal a pass saw: nothing claimed or queued |
| I6 | LaunchCleanupOnce | the launch wipe runs at most once per process |
| I7 | NoLostChange | at rest: no change or readiness went without a pass after it |
| I8 | NoLostDay | at rest in a ready session with the day unseen: a refresh is armed and none ran without a pass |
| I9 | NoBlindWipe | a background launch keeps the queue it found until its session is ready (out or loading) |
| I10 | NoStaleDayWhileReady | at rest in a ready session: the day was planned for (Q-F4) |

## How to run

```bash
.agents/skills/formal-scheduler/check.sh            # fast set (the default; local-build.sh runs this)
.agents/skills/formal-scheduler/check.sh --deep     # deep set
.agents/skills/formal-scheduler/check.sh --all      # both
.agents/skills/formal-scheduler/check.sh --cfg K_Core --cfg CodeTodayDrop
.agents/skills/formal-scheduler/check.sh --manifest # only regenerate the cfgs and compare, no Java needed
node .agents/skills/formal-scheduler/gen-cfgs.js     # write every cfg from cfgs.txt (never edit a cfg by hand)
.agents/skills/formal-scheduler/mutations.sh        # every block of mutations.txt, 4 at a time
```

- **check.sh** runs each selected cfg of `expected.txt` and compares TLC's verdict with the row. After a pass cfg passes, check.sh runs each of its vacuity mutants (gen-cfgs.js `MUTANTS`, by cfg name: block id and the invariant that block names) on a copy of the spec and requires TLC to name exactly that invariant, not by the initial state (reviews r5, r6). Every invariant is the target of some fast pass cfg's mutant (K_Core carries five), the fast set is fixed by name (`FAST`), and every integer bound has a per-cfg floor (`FLOORS`). gen-cfgs.js --check also prints one `POLICY:` line per change against the merge base with dev/build (`FORMAL_POLICY_BASE` names another base) to cfgs.txt, the schema (OMITS, CONSTRAINTS with their operands, MUTANTS, FAST, FLOORS, DISTINCT), expected.txt or any mutations.txt block's text, marked weaker or stronger. run-checks.sh prints those lines even when every check passes, so they show in the commit hook, the push and the gate notes (reviews r6, r7). A mutant may not rewrite an invariant's definition. Every row has a distinct-state count from a real run in `DISTINCT`, and check.sh fails a run that explores fewer than 90% of it, or none, however the cut was made; more states are fine, and an intended change updates the number, which prints a POLICY line. A row expects "pass", or the invariant TLC must name. A pass needs TLC's exit 0 as well as its "No error" line.
- **Generated cfgs** (`cfgs.txt`, `gen-cfgs.js`). Every cfg is generated from `cfgs.txt`: the invariant list, the constants each cfg sets, its omit set and any CONSTRAINT, each with a reason. gen-cfgs.js holds the fixed schema: the constants by name with their value shapes (integer, boolean, string, set of strings), `note`, and `constraint` with a plain identifier the spec defines. Anything else, a substitution included, and any `<-`, `(*`, `*)` or `\*` in a value, note or operand, is refused (review r3 finding 2). cfgs.txt must be UTF-8 with no control byte but tab and LF, a repeated invariants or omitset line is refused, and notes never reach a cfg: a cfg carries only `\* notes: in cfgs.txt, sha256 <hash>` (review r4 finding 1, a CR in a note ended TLC's comment). check.sh also checks the output: a cfg may hold only printable bytes, no `<-`, `(*` or `*)`, and no TLC keyword but INIT, NEXT, CONSTANTS, INVARIANTS, CHECK_DEADLOCK and CONSTRAINT. check.sh runs `gen-cfgs.js --check` before TLC on every set, so the gate also runs it. That run refuses a cfg that differs from what cfgs.txt generates (a commented-out INVARIANTS block, a `<-` substitution, a cut bound), a cfg file cfgs.txt does not describe, a cfg with no `expected.txt` row (unless marked export), a listed invariant the spec does not define or no fast cfg checks, an invariant `mutations.txt` kills with that is not listed, and a defect row outside the fast set. To change a cfg, edit `cfgs.txt` and run `node gen-cfgs.js`. `scripts/verify/formal-scheduler-manifest.test.js` tests each refusal.
  - **Exit 0:** every verdict is as expected.
  - **Exit 1:** a verdict differs: a defect cfg passed or named another invariant, a pass cfg failed, or TLC stopped on an error or the timeout (`FSCHED_TLC_TIMEOUT`, 900 s per cfg).
  - **Exit 2:** the toolchain is missing, or the jar is not the pinned build. Report this as blocked, and do not claim verification.
  - **Output:** `/tmp/formal-scheduler-out/report.md` has one line per cfg, and "expected failure seen: <invariant>" on each defect row. Each cfg's TLC log is next to it.
- **mutations.sh** patches a copy of the spec per block and runs the block's cfg with `-workers 1`. Each block must be killed by the invariant it names; a "NONE" control must survive. A patch that does not apply, a parse error, another invariant, or an invariant that no block names fails the run. Exit codes are as for check.sh. The table is in `/tmp/formal-scheduler-mutations/mutations.md`.
- **Toolchain:**
  - **Jar:** `$TLA2TOOLS`, else `~/.local/share/tla/tla2tools.jar`, else the TLA+ Toolbox copy.
  - **Java:** `$JAVA`, else `java` on PATH, else `~/.local/bin/java`, else Homebrew openjdk@17.
  - **Pin:** check.sh refuses any jar whose sha256 is not `PINNED_JAR_SHA256`. The pin and the Java and jar lookup live in `scripts/verify/lib/tla-toolchain.sh`, which every formal skill script sources. A script run from a copied folder (mutations.sh) finds it through `TLA_TOOLCHAIN`.
  - **Temp dirs:** each TLC run gets its own metadir and `java.io.tmpdir`. Parallel runs that shared one failed to parse the spec once.

## Results (2026-11-24, imac, S6 landed)

Bounds are Passes, Changes, Resets, Flips, AddFail, Days, Relaunch, with 2 Todos. The wall times are from one `check.sh --all` run on 2026-11-23 (600 s in all, load average 2-5); the rows of the cfgs whose FIX changed with S6 and S7 have the distinct counts of the 2026-11-24 runs (653 s in all for the S7 run, under load). "ctx" is FIX = {"ctxInTail"}; "both" adds S7 and is the code since S7. GraphRaceFixed, GraphSessionFixed, GraphPermissionFixed and GraphPermissionI2 were deleted with S7: GraphRace, GraphSession and GraphPermission took their bounds and invariants.

| cfg | Set | FIX, REFRESH, PRIO | Expected | Distinct | Wall |
|---|---|---|---|---|---|
| CodeTodayRace (+OnlyReadyStarts) | fast | both, gated, F | pass (before S6: I4, **F1**, 13-state trace) | 63,468 | 3 s |
| CodeTodayActivation | fast | both, gated, F | pass (before S6: I4, **H1**, 12) | 9,005 | 1 s |
| CodeTodayDrop (+OnlyReadyStarts) | fast | both, gated, F | pass (before S7: I4, **F2**, 17) | 401,697 | 5 s |
| CodeTodayDay | fast | both, gated, F | pass (before S8: I8, **H2**, 8) | 2,086 | 1 s |
| CodeTodayWide | fast | both, gated, F | pass (before S6: I4, H1 shape, 12) | 9,200,495 | 47 s |
| DropRaceCtxFixOnly | fast | ctx, none, F | I4 (F2 with S6 alone), 17 | 301,037 | 9 s |
| ActivationCtxFix | fast | ctx, none, F | pass | 3,109 | 1 s |
| DayRefresh | fast | both, gated, F | pass | 2,086 | 1 s |
| DropRaceBothFixes | fast | both, none, F | pass | 366,867 | 5 s |
| K_Core / K_Perm / K_Fail / K_L4 | fast | both, gated (K_L4: none), F | pass | 761,360 / 74,492 / 15,659 / 52,115 | 2-7 s |
| GraphRace / GraphSession / GraphPermission | fast | both, none, T | pass (all nine) | 317,887 / 308,159 / 355,451 | 6-7 s |
| GraphRefresh (+1 reset since S8b) | fast | both, gated, T | pass | 65,914 | 2 s |
| LaunchWipeNoKeep (K_Core bounds) | fast | both without keepAtLaunch, gated, F | I9: **N1**, 2-state trace | 26 | 1 s |
| DayOpenNoArm (DayRefresh bounds) | fast | fixes without dayArm, gated, F | I10: the open app rests on the old day, 8-state trace | 1,714 | 1 s |
| DayRefreshSuspended (DayRefresh bounds) | fast | fixes without dayArm, gated, F | pass: a suspended process, whose day observer does not run; the refresh carries the day (kill cfg of R2, R3) | 2,086 | 1 s |
| GraphRaceNoPrio / GraphSessionNoPrio / GraphPermissionNoPrio | deep | both, none, F | pass (I1-I7) | 354,857 / 318,509 / 732,451 | 5-9 s |
| K_Core_noI4 / K_CoreFg | deep | both, gated / none, F | pass (mutant baselines) | 761,360 / 318,509 | 4-7 s |
| K_M12 | deep | both, none, F | pass | 5,636,839 | 38 s |
| Decided | deep | both, gated, F | pass | 14,504,677 | 75 s |
| Decided3 | deep | both, gated, F | pass | 32,278,011 | 220 s |
| DecidedLife | deep | both, gated, F | pass | 26,914,589 | 156 s |

The four defects and where each stands:

| Id | Defect | Swift pin | Fixed by | When the fix lands |
|---|---|---|---|---|
| F1 | a pass plans from Todos captured before its permission await | ReconcilerDefectPinTests F1 (asserts the fix) | S6, **landed** | CodeTodayRace and CodeTodayWide pass |
| H1 | a pass started while the session loads empties the queue after the real pass | ReconcilerDefectPinTests H1 (asserts the fix) | S6, **landed** | CodeTodayActivation passes |
| F2 | the denied drop is not linked into the chain | ReconcilerDefectPinTests F2 and S7 (assert the fix) | S7, **landed** | CodeTodayDrop passes; GraphPermission checks I2 and I4; DropRaceCtxFixOnly (S6 alone) still fails, as it must |
| H2 | the background refresh is never registered | ReconcilerDefectPinTests S8 (four pins) | S8, **landed** | CodeTodayDay passes; GraphRefresh replaces GraphRefreshLanded |

## Mutants

`mutations.txt` has 28 blocks: 24 must be killed by the invariant they name, and 4 controls must survive (2026-11-25, Q-F4 landed: 24 killed, 4 survived as required).

- **Q-F4:** M20 (the day change does not arm) is killed by I10 on DayRefresh. R2 and R3 now use DayRefreshSuspended: with dayArm every running process re-plans on the day, so only a suspended one shows that the refresh is still needed.

- **S8b keeps:** M18 (the first activation clears) and M19 (a nil-session reset before any session clears) are killed by NoBlindWipe in 2 states. M21 (a sign-out reset before any session keeps the queue, owner Q2/Q10 undone) is killed by QuiescentSessionIsolation on K_Core in 2 states. M9 (resetSession never clears the queue) is now killed first by QuiescentSessionIsolation.

- **Tail guard with S6:** M5 and M5u remove the generation guard at the head of the chain. Since S6 the plan is read there and the add guard aborts a stale pass, so no invariant sees the guard: TLC finds no violation on GraphSession, GraphPermission, K_Core, K_CoreFg, K_Perm, K_Fail, Decided and DecidedLife. Both are controls that must survive. Before S6, I2 killed them.
- **I4 alone:** M15 (S6 undone) is killed by I4. M15x is the same mutant on K_Core_noI4, and it survives, so I4 alone kills M15.
- **Both denied sites:** M12 (S7 undone at both denied sites) is killed on K_M12. M12x is the same mutant without a Todo change, and it survives because there is no stable claim to lose.
- **Triggers:** M13 (a change does not arm the debounce) and M14 (readiness does not arm it) are killed by NoLostChange.
- **Refresh:** R1 (no readiness gate) is killed by NoBlindWipe. R2 (no next submit) and R3 (no pass) are killed by NoLostDay.
- **Every invariant is needed:** each of I1-I9 kills at least one block, and mutations.sh fails when one does not.

## Trace export and Swift replay

- **Export:** `export-traces.sh` runs TLC `-simulate` over `TraceExport.cfg` (Decided bounds, today's code: FIX = {"ctxInTail", "dropInTail"}, REFRESH = "gated", PRIO = TRUE; all nine invariants; 147 of the 300 start in a background launch and 275 run the refresh handler), 300 behaviours, seed 20310106, one worker. `export-traces.js` classifies every step from its state diff, so a step that matches no action, or two, fails the export. It writes one JSON per trace to `parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces/`, with sorted keys and sha-based names. A rerun with the pinned jar writes the same bytes.
- **Dropped traces, counted:** a trace where two internal steps are enabled at once ("ambiguous": Swift may take either order, probe P-a), and one where a denied check leaves its pass waiting while the coordinator already records a refusal ("silent": nothing observable shows the pass ran). At the current bounds the export drops none of the 300; F2's counterexample is ambiguous by this rule, so the F2 seed covers that order with both branches.
- **Replay:** `FormalReconcilerTraceReplayTests` drives each trace through the real coordinator with `FormalReconcilerDriver` (seams S1-S5) and requires the model state after every step: queue, claims, parked gates, debounce, finished passes, last refusal seen, links into the chain. `FormalReconcilerSeedReplayTests` replays the F1, H1 and F2 seeds. They come from the model with the fixes (S6; S6 and S7 for F2) and end in OS = Desired. A link into the chain counts in the export and the driver alike: a pass queued for its reconcile, or (S7) a denied check's drop.
- **When the model, a cfg or the bounds change:** run `export-traces.sh` and commit the regenerated fixtures with the model.

## State-graph export and Swift replay

- **Export:** `export-graph.sh` model-checks GraphRace, GraphSession, GraphPermission and GraphRefresh (today's code, PRIO = TRUE) with `VIEW GraphView` and `-dump dot,actionlabels`. `export-graph.js` turns each dot into driver edges: an external step from a settled state, with its internal closure, the set of settled states its internal steps can reach.
- **Checks in the export:**
  - every edge's action is classified from its state diff, and the name must equal TLC's label;
  - no edge may park two new gates of one kind whose passes are not interchangeable (same-kind check; the export fails on one);
  - closure results are sorted by state content, because TLC's fingerprint seed changes between runs.
- **Refresh steps:** a started pass of kind refresh is RefreshFire; RefreshFire outside a ready session changes no variable (a self-loop in the graph: 3,905 in GraphRefresh), and the driver runs the real handler with a zero readiness deadline and requires it to submit the next request and to complete its task once: true after its pass, false at once outside a ready session. A walk or trace whose initial state is a background launch first schedules the previous process's queue.
- **Scope limit, refresh in the race graphs:** GraphRace, GraphSession and GraphPermission keep REFRESH = "none". With "gated" they grow from 317,887 / 308,159 / 355,451 to 1,752,802 / 736,146 / 1,710,809 distinct states (5.5, 2.4 and 4.8 times), which would multiply the replay time. Refresh interleavings are replayed in GraphRefresh (one pass, a day change and a relaunch) and in the 300 traces (Decided bounds), and model-checked with all invariants in Decided, Decided3, DecidedLife, K_Core, K_Perm and K_Fail.
- **Walk cover:** walks start in an initial state and use only single-result edges until the last step. An edge with several results (ambiguous: internal steps in either order) may only end a walk, and Swift must reach one of its results. Every driver edge reachable that way is driven at least once.
- **Counts (2026-11-24, S6 and S7 landed):**

  | Graph | Settled states | Driver edges | Ambiguous | Uncovered | Walks | Steps |
  |---|---|---|---|---|---|---|
  | GraphRace | 218,666 | 485,480 | 0 | 0 | 143,632 | 1,659,826 |
  | GraphSession | 235,334 | 509,366 | 0 | 0 | 169,110 | 1,913,555 |
  | GraphPermission | 171,886 | 413,799 | 0 | 0 | 133,830 | 1,692,133 |
  | GraphRefresh | 59,142 | 158,108 | 0 | 0 | 57,438 | 564,698 |

  5,279,891 steps in all (2,970,536 before S6, 5,643,487 with S6 alone). With S7 the chain orders the denied drop, so no edge is ambiguous and every edge is covered.
- **Replay:** `FormalReconcilerGraphReplayTests` runs the walks in 256 shards. `FSCHED_GRAPH_SHARDS=all` runs every shard; otherwise the 16 shards whose index is `FSCHED_GRAPH_ROTATION` (default 0) modulo 16. Where the replay runs (unit pass or --gate) is decided by owner rule Q-F3 from the time on the M4.
- **Driver:** besides the trace steps it drives Midnight (the day advances and every one-shot leaves the queue) and Relaunch (a new coordinator over the same queue, after every pass of the old process ended). The gated center's two awaited calls are MainActor-isolated, so one `Task.yield` after a release lets the released pass run to its next await.
- **When the model, a Graph cfg or the bounds change:** run `export-graph.sh` and commit the regenerated fixtures with the model.
- **Real-code mutants:** `swift-mutations.txt` holds mutants 1-10 of design section 3.2 (10 as SM10a and SM10b), each a change to the real coordinator. `mutations-replay.sh` (DESTINATION and DERIVED_DATA set) applies each, builds, runs the graph replay on the default shards and then on every shard if none failed, and restores the source. A mutant is caught when a walk fails. 2026-11-24 on the imac, S7 landed: all 9 caught on the default shards, 46 minutes. SM8 (S6 reverted: the plan is read before the pass waits on the chain) fails 1 of the 16 shards and SM9 (S7 reverted: the drop awaits the tail without linking) fails 4. SM10a (S8 without the readiness gate) and SM10b (without the next submit) each fail 5 shards on the full run, all in GraphRefresh: the default shards hold no GraphRefresh walk, so both reach the all-shard run. SM10a first passed every shard, because the driver awaited the refresh work and hung at the 5-minute shard limit, which the runner does not count; the driver now fails a not-ready refresh that does not complete at once. SM11a (S8b without the keep at activation) and SM11b (without the keep at a nil-session reset) are each caught on 1 default shard, in GraphRefresh walk 26134. SM12 (Q-F4 undone) is caught on 1 default shard, at the Midnight step of GraphRefresh walk 25978.

## Gate wiring

- **Commit and push hook** (step 43-formal-model of the git hooks: `scripts/verify/check-formal-model.js --staged` / `--all`): the `MODELS` table entry `FORMAL_RECONCILER` runs `check-traces-current.sh` (about 5 s) when a change touches a file in `coverage.txt`, this folder, or `Fixtures/FormalReconcilerTraces/` or `Fixtures/FormalReconcilerGraph/`. Otherwise it prints why it skipped.
- **Full merge gate** (`check-formal-model.js --gate`): on every tree, `check.sh` (fast set), `check-traces-current.sh` and `check-state-graph-current.sh` (about 7 minutes on the imac), and one line `FORMAL_RECONCILER: PASS ...` or the refusal.
- **Graph replay placement (owner rule Q-F3):** the full replay takes 2318 s on the imac since Q-F4 (1079 s before S6, 2001 s with S6 alone, 1697 s with S7, 1655 s with S8, 2003 s with S8b), over the 3-minute bar, so:
  - **Unit pass:** runs one shard in 16, the residue the first hex digit of HEAD picks (`test-passes.sh` forwards `TEST_RUNNER_FSCHED_GRAPH_ROTATION`).
  - **Full gate:** its local-build step sets `FSCHED_GRAPH_SHARDS=all`, and `unit-timeout.sh` adds 2400 s to the unit limit for that run.
- **By hand when the model, cfgs or mutants change, and at lane end:** `check.sh --deep`, `mutations.sh` and `mutations-replay.sh`.

## Simulator check of S8 (2026-11-24, imac, iPhone 12 simulator, emulators)

- **Submit:** the simulator answers `BGTaskScheduler.submit` with `BGTaskSchedulerErrorDomain Code=1` (unavailable) at every launch, so the real scheduler cannot be checked here. LLDB's private `_simulateLaunchForTaskWithIdentifier` hung on the stopped main thread for an hour and was killed. The real-scheduler path (submit, OS launch, handler) needs one device check (design Q-F6).
- **Handler, ready session, through the DEBUG trigger:** a temporary UI test signed in and onboarded on the emulators and stayed on Home; the host ran `notifyutil -p com.parentodo.debug.reminderRefill`. The app ran exactly one pass, completed the task with success true after the pass, and the OS pending queue (12 identifiers) equaled that pass's claims and the claims of the pass before it.
- **Cold launch with a signed-in session (N1):** `resetSession` clears the queue three times before the session is ready: ParentodoApp.swift:304 (no session yet, +0.33 s), :210 (the user id arrives, +0.56 s) and RescheduleCoordinator.swift:116 (activateSession, +1.30 s). The session is ready at +1.32 s; the debounce pass runs the launch wipe at +3.32 s and refills the same 12 requests at +3.55 s. Signed out, one clear (:304).
- **The same launch after S8b (2026-11-25):** the three resets log `clears: false` (ParentodoApp.swift:304 and :210, then activateSession), the session is ready at +1.32 s, and the only clear is the first pass's launch wipe at +3.32 s, which refills the same 12 requests 0.24 s later. The refresh probe again ran one pass and left a queue equal to its claims.
- **Not covered:** a cold background launch cannot be produced on the simulator from the command line (submit is unavailable and Xcode's "Launch due to a background fetch event" is a GUI option), so whether a background launch's scene task reaches ready is unmeasured.

## Boundaries (do not over-claim)

- **Executor order:** the replay graphs (PRIO = TRUE) do not contain an OS reply that was enqueued before its task ended and runs before that task's waiter. Only TLC with PRIO = FALSE covers that order, and every check cfg uses PRIO = FALSE.
- **notDetermined:** it counts as authorized (requests queued before the first prompt answer are never shown).
- **Provisional and ephemeral:** they count as authorized. Time-sensitive delivery and Focus are not modelled.
- **Notification categories:** not modelled. They are registered once and do not change delivery.
- **The 64-slot cap and OS-side drops:** `SlotAllocator` is a pure function, and its unit tests keep it.
- **The OS's order of remove and add:** the model assumes that removePendingNotificationRequests applies before a later add.
- **Delivered notifications:** cleared only at sign-out or reset (owner decision Q-F2).
- **Day change while suspended (Q-F4):** a suspended app gets NSCalendarDayChanged and NSSystemTimeZoneDidChange when it resumes. The model has no suspended state; DayRefreshSuspended stands for it (no dayArm), and there the refresh carries the day. The time-zone change is outside the model and pinned in Swift.
- **Process suspension:** suspension between activation and the first ready pass is not modelled. S8b keeps the last process's queue through it: NoBlindWipe holds while the session is loading.
- **The day or time zone changes while the app is open:** no pass runs for it (Q-F4).
- **Refresh timing:** the OS decides when the refresh runs. The model lets it run in any state.

## Maintenance

1. **Edit the spec:** change `RescheduleCoordinator.tla` together with the code. Cite the new code lines in the action comments.
2. **Rerun everything:** run `check.sh --all` and `mutations.sh`. When a fix lands, move its defect rows to pass in `expected.txt` in the fix commit.
3. **Mutants:** a new invariant needs a mutant in `mutations.txt`. Mutate behaviour, never the invariant.
4. **Sync:** in the commit that changes a covered file, set the `sync` line of `coverage.txt` to the commit you re-ran against, and update the counts above.
