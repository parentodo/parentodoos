---
name: formal-scheduler
description: "Formally verify RescheduleCoordinator notification rescheduling with TLA+: interleaved passes, the reconciliation chain, permission refusals, session activation, relaunch, the day change and the background refresh. Pins the open defect H2 as an expected failure; F1 and H1 are fixed (S6) and F2 (S7)."
---

# Formal Scheduler Verification

Use this skill when you change `RescheduleCoordinator` (its `+Scheduling` and `+Reconciliation` files), `BackgroundTaskRegistrar`, `NotificationScheduling`, `SlotAllocator` or `PromotedTodoScheduler`, or anything that starts, orders or cancels a notification pass. `coverage.txt` lists the covered files. `scripts/verify/check-formal-sync.js` fails when one of them changes without moving its `sync` line.

## What the model is

`RescheduleCoordinator.tla` is a code-level model of `performReschedule`. Passes interleave only where the code awaits: the permission query, each OS add, the `reconciliationTail` chain and the denied path's tail await. Each action comments the code lines it stands for, at origin/dev/build 0075bc54. The covered files are unchanged at the sync commit.

- **Environment steps:** ActivateSession (signed out to loading), SessionReady (loading to ready: snapshot copied, debounce armed), Change, Reset (sign-out or nil session), FlipPerm, Midnight (one-shots fire), Relaunch (the statics reset, the OS queue survives), EnterForeground, RefreshFire.
- **Pass steps:** Start (debounce or foreground), PermReturn, ReconcileStart, AddReturn, PostPerm, and the denied path (LinkedDrop since S7; Drop before it).
- **Switches:** `FIX` ⊆ {"ctxInTail", "dropInTail"} turns on fix S6 (plan inside the chain) and fix S7 (always link the denied drop). `REFRESH` is "none" (today: the refresh is never registered) or "gated" (S8). `PRIO = TRUE` runs a ready internal continuation before any external step. Only the replay graphs use it.

### Invariants

| # | Invariant | Holds |
|---|---|---|
| I1 | NoDuplicateChannel | every state: no Todo is in a live briefing body and in its own live request |
| I2 | QuiescentClaimsMatchOS | at rest, in a session, day seen: claims = OS ids |
| I3 | QuiescentSessionIsolation | at rest: only the current generation is queued, or (no session) only what the launch found |
| I4 | QuiescentExactMatch | at rest, fresh, allowed, last commit clean, not loading: OS = desired |
| I5 | QuiescentDeniedEmpty | at rest after a refusal a pass saw: nothing claimed or queued |
| I6 | LaunchCleanupOnce | the launch wipe runs at most once per process |
| I7 | NoLostChange | at rest: no change or readiness went without a pass after it |
| I8 | NoLostDay | at rest in a ready session with the day unseen: a refresh is armed and none ran without a pass |
| I9 | NoBlindWipe | a background launch with no session keeps the queue it found |

## How to run

```bash
.agents/skills/formal-scheduler/check.sh            # fast set (the default; local-build.sh runs this)
.agents/skills/formal-scheduler/check.sh --deep     # deep set
.agents/skills/formal-scheduler/check.sh --all      # both
.agents/skills/formal-scheduler/check.sh --cfg K_Core --cfg CodeTodayDrop
.agents/skills/formal-scheduler/mutations.sh        # every block of mutations.txt, 4 at a time
```

- **check.sh** runs each selected cfg of `expected.txt` and compares TLC's verdict with the row. A row expects "pass", or the invariant TLC must name.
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
| CodeTodayRace (+OnlyReadyStarts) | fast | both, none, F | pass (before S6: I4, **F1**, 13-state trace) | 10,110 | 2 s |
| CodeTodayActivation | fast | both, none, F | pass (before S6: I4, **H1**, 12) | 3,109 | 1 s |
| CodeTodayDrop (+OnlyReadyStarts) | fast | both, none, F | pass (before S7: I4, **F2**, 17) | 33,951 | 2 s |
| CodeTodayDay | fast | both, none, F | I8: **H2**, 8 | 949 | 1 s |
| CodeTodayWide | fast | both, none, F | pass (before S6: I4, H1 shape, 12) | 3,736,459 | 21 s |
| DropRaceCtxFixOnly | fast | ctx, none, F | I4 (F2 with S6 alone), 17 | 301,037 | 9 s |
| ActivationCtxFix | fast | ctx, none, F | pass | 3,109 | 1 s |
| DayRefresh | fast | both, gated, F | pass | 2,086 | 1 s |
| DropRaceBothFixes | fast | both, none, F | pass | 366,867 | 5 s |
| K_Core / K_Perm / K_Fail / K_L4 | fast | both, gated (K_L4: none), F | pass | 761,360 / 74,492 / 15,659 / 52,115 | 2-7 s |
| GraphRace / GraphSession / GraphPermission | fast | both, none, T | pass (all nine) | 317,887 / 308,159 / 355,451 | 6-7 s |
| GraphRefreshLanded / GraphRefresh | fast | both none / both gated, T | pass | 5,202 / 10,732 | 2 s |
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
| H2 | the background refresh is never registered | none (step 12) | S8 | CodeTodayDay moves to pass |

## Mutants

`mutations.txt` has 25 blocks: 21 must be killed by the invariant they name, and 4 controls must survive (2026-11-24, S7 landed: 21 killed, 4 survived as required, 143 s with four in parallel, beside the trace export).

- **Tail guard with S6:** M5 and M5u remove the generation guard at the head of the chain. Since S6 the plan is read there and the add guard aborts a stale pass, so no invariant sees the guard: TLC finds no violation on GraphSession, GraphPermission, K_Core, K_CoreFg, K_Perm, K_Fail, Decided and DecidedLife. Both are controls that must survive. Before S6, I2 killed them.
- **I4 alone:** M15 (S6 undone) is killed by I4. M15x is the same mutant on K_Core_noI4, and it survives, so I4 alone kills M15.
- **Both denied sites:** M12 (S7 undone at both denied sites) is killed on K_M12. M12x is the same mutant without a Todo change, and it survives because there is no stable claim to lose.
- **Triggers:** M13 (a change does not arm the debounce) and M14 (readiness does not arm it) are killed by NoLostChange.
- **Refresh:** R1 (no readiness gate) is killed by NoBlindWipe. R2 (no next submit) and R3 (no pass) are killed by NoLostDay.
- **Every invariant is needed:** each of I1-I9 kills at least one block, and mutations.sh fails when one does not.

## Trace export and Swift replay

- **Export:** `export-traces.sh` runs TLC `-simulate` over `TraceExport.cfg` (Decided bounds, today's code: FIX = {"ctxInTail", "dropInTail"}, REFRESH = "none", PRIO = TRUE; every invariant but NoLostDay, which waits for S8), 300 behaviours, seed 20310106, one worker. `export-traces.js` classifies every step from its state diff, so a step that matches no action, or two, fails the export. It writes one JSON per trace to `parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces/`, with sorted keys and sha-based names. A rerun with the pinned jar writes the same bytes.
- **Dropped traces, counted:** a trace where two internal steps are enabled at once ("ambiguous": Swift may take either order, probe P-a), and one where a denied check leaves its pass waiting while the coordinator already records a refusal ("silent": nothing observable shows the pass ran). At the current bounds the export drops none of the 300; F2's counterexample is ambiguous by this rule, so the F2 seed covers that order with both branches.
- **Replay:** `FormalReconcilerTraceReplayTests` drives each trace through the real coordinator with `FormalReconcilerDriver` (seams S1-S5) and requires the model state after every step: queue, claims, parked gates, debounce, finished passes, last refusal seen, links into the chain. `FormalReconcilerSeedReplayTests` replays the F1, H1 and F2 seeds. They come from the model with the fixes (S6; S6 and S7 for F2) and end in OS = Desired. A link into the chain counts in the export and the driver alike: a pass queued for its reconcile, or (S7) a denied check's drop.
- **When the model, a cfg or the bounds change:** run `export-traces.sh` and commit the regenerated fixtures with the model.

## State-graph export and Swift replay

- **Export:** `export-graph.sh` model-checks GraphRace, GraphSession, GraphPermission and GraphRefreshLanded (today's code, PRIO = TRUE) with `VIEW GraphView` and `-dump dot,actionlabels`. `export-graph.js` turns each dot into driver edges: an external step from a settled state, with its internal closure, the set of settled states its internal steps can reach.
- **Checks in the export:**
  - every edge's action is classified from its state diff, and the name must equal TLC's label;
  - no edge may park two new gates of one kind whose passes are not interchangeable (same-kind check; the export fails on one);
  - closure results are sorted by state content, because TLC's fingerprint seed changes between runs.
- **Walk cover:** walks start in an initial state and use only single-result edges until the last step. An edge with several results (ambiguous: internal steps in either order) may only end a walk, and Swift must reach one of its results. Every driver edge reachable that way is driven at least once.
- **Counts (2026-11-24, S6 and S7 landed):**

  | Graph | Settled states | Driver edges | Ambiguous | Uncovered | Walks | Steps |
  |---|---|---|---|---|---|---|
  | GraphRace | 218,666 | 485,480 | 0 | 0 | 143,632 | 1,659,826 |
  | GraphSession | 235,334 | 509,366 | 0 | 0 | 169,110 | 1,913,555 |
  | GraphPermission | 171,886 | 413,799 | 0 | 0 | 133,830 | 1,692,133 |
  | GraphRefreshLanded | 4,485 | 6,204 | 0 | 0 | 1,962 | 14,377 |

  5,279,891 steps in all (2,970,536 before S6, 5,643,487 with S6 alone). With S7 the chain orders the denied drop, so no edge is ambiguous and every edge is covered.
- **Replay:** `FormalReconcilerGraphReplayTests` runs the walks in 256 shards. `FSCHED_GRAPH_SHARDS=all` runs every shard; otherwise the 16 shards whose index is `FSCHED_GRAPH_ROTATION` (default 0) modulo 16. Where the replay runs (unit pass or --gate) is decided by owner rule Q-F3 from the time on the M4.
- **Driver:** besides the trace steps it drives Midnight (the day advances and every one-shot leaves the queue) and Relaunch (a new coordinator over the same queue, after every pass of the old process ended). The gated center's two awaited calls are MainActor-isolated, so one `Task.yield` after a release lets the released pass run to its next await.
- **When the model, a Graph cfg or the bounds change:** run `export-graph.sh` and commit the regenerated fixtures with the model.
- **Real-code mutants:** `swift-mutations.txt` holds mutants 1-9 of design section 3.2, each a change to the real coordinator. `mutations-replay.sh` (DESTINATION and DERIVED_DATA set) applies each, builds, runs the graph replay on the default shards and then on every shard if none failed, and restores the source. A mutant is caught when a walk fails. 2026-11-24 on the imac, S7 landed: all 9 caught on the default shards, 46 minutes. SM8 (S6 reverted: the plan is read before the pass waits on the chain) fails 1 of the 16 shards and SM9 (S7 reverted: the drop awaits the tail without linking) fails 4. Mutant 10 (S8 reverted) joins with S8.

## Gate wiring

- **Commit and push hook** (step 43-formal-model of the git hooks: `scripts/verify/check-formal-model.js --staged` / `--all`): the `MODELS` table entry `FORMAL_RECONCILER` runs `check-traces-current.sh` (about 5 s) when a change touches a file in `coverage.txt`, this folder, or `Fixtures/FormalReconcilerTraces/` or `Fixtures/FormalReconcilerGraph/`. Otherwise it prints why it skipped.
- **Full merge gate** (`check-formal-model.js --gate`): on every tree, `check.sh` (fast set), `check-traces-current.sh` and `check-state-graph-current.sh` (about 7 minutes on the imac), and one line `FORMAL_RECONCILER: PASS ...` or the refusal.
- **Graph replay placement (owner rule Q-F3):** the full replay takes 1697 s on the imac since S7 (1079 s before S6, 2001 s with S6 alone), over the 3-minute bar, so:
  - **Unit pass:** runs one shard in 16, the residue the first hex digit of HEAD picks (`test-passes.sh` forwards `TEST_RUNNER_FSCHED_GRAPH_ROTATION`).
  - **Full gate:** its local-build step sets `FSCHED_GRAPH_SHARDS=all`, and `unit-timeout.sh` adds 2400 s to the unit limit for that run.
- **By hand when the model, cfgs or mutants change, and at lane end:** `check.sh --deep`, `mutations.sh` and `mutations-replay.sh`.

## Boundaries (do not over-claim)

- **Executor order:** the replay graphs (PRIO = TRUE) do not contain an OS reply that was enqueued before its task ended and runs before that task's waiter. Only TLC with PRIO = FALSE covers that order, and every check cfg uses PRIO = FALSE.
- **notDetermined:** it counts as authorized (requests queued before the first prompt answer are never shown).
- **Provisional and ephemeral:** they count as authorized. Time-sensitive delivery and Focus are not modelled.
- **Notification categories:** not modelled. They are registered once and do not change delivery.
- **The 64-slot cap and OS-side drops:** `SlotAllocator` is a pure function, and its unit tests keep it.
- **The OS's order of remove and add:** the model assumes that removePendingNotificationRequests applies before a later add.
- **Delivered notifications:** cleared only at sign-out or reset (owner decision Q-F2).
- **Process suspension:** suspension between activation and the first ready pass is not modelled (N1, measured in plan step 12).
- **The day or time zone changes while the app is open:** no pass runs for it (Q-F4).
- **Refresh timing:** the OS decides when the refresh runs. The model lets it run in any state.

## Maintenance

1. **Edit the spec:** change `RescheduleCoordinator.tla` together with the code. Cite the new code lines in the action comments.
2. **Rerun everything:** run `check.sh --all` and `mutations.sh`. When a fix lands, move its defect rows to pass in `expected.txt` in the fix commit.
3. **Mutants:** a new invariant needs a mutant in `mutations.txt`. Mutate behaviour, never the invariant.
4. **Sync:** in the commit that changes a covered file, set the `sync` line of `coverage.txt` to the commit you re-ran against, and update the counts above.
