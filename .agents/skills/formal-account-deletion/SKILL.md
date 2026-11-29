---
name: formal-account-deletion
description: "Formally model in-app account deletion (the deleteAccount callable, the sweeper, steps 0-7 with 1b and 2b, the Member cascades and their S0 guard, the daily purge) and the end of the lifecycle chunk loop behind the cascades with TLA+. Two modules: 10 invariants, 2 action properties, 3 liveness properties, 23 mutants. TLC-checked on opti."
---

# Formal Account Deletion

Status 2026-11-26: written against the server code at 74d00ae2 (branch `fix/account-deletion-server`), design v3.1 section 7 ("Formal model first"). **TLC ran on opti at 60bbf465** (r1): the four decided cfgs pass, the three reach cfgs are violated as expected, and 14 of 14 mutants are caught (see "TLC results"). r2 adds `RecheckOnlyPurged` and mutant 15; its TLC run is in the lane report.

Status 2026-11-27 (issue #111): `LifecycleChunk.tla` adds the end of the chunk loop (completed, failedPermanent with `targets_missing`, superseded, the successors and their cap). It describes `lifecycle-operations-store.js` **as fixed by 7e773efc and #115**. 7e773efc (`fix/acctdel-n2-hang`) is in dev/build at 560306d7. #115 is the uncommitted diff on `fix/chunk-gap-115` at ae0e9e75, and `"contiguous"` matches that diff (sha256 of `git diff HEAD -- functions/src`: 2da30f91525f1f833c5a23ee029a89318adf129f5e9d50457aa6e326b768c666). The decided cfgs set `TargetsMissingCheck = "contiguous"`. 7e773efc alone, the code in dev/build at 560306d7, is mutant 21 (`"count"`). The code before 7e773efc is mutants 16 and 17 (`"none"`). TLC ran on opti at 4cbd05ce (see "TLC results").

## Files

- `AccountDeletion.tla`: the model.
- `LifecycleChunk.tla`: the chunk loop behind step 1b and the archive trigger (see "The chunk loop").
- `single.cfg`, `race.cfg`, `twodb.cfg`, `liveness.cfg`: the four decided cfgs of `AccountDeletion.tla`. Each must pass.
- `chunk.cfg`, `chunk-live.cfg`, `chunk-superseded.cfg`, `chunk-gap.cfg`: the four decided cfgs of `LifecycleChunk.tla`. Each must pass. `chunk-gap.cfg` (Cap < K, one row loss) is the #115 gap, closed by the contiguity check (below).
- `reach-race.cfg`, `reach-resume.cfg`, `reach-stray.cfg`: each lists one `Never...` invariant that must be violated. They show that the states the replay seeds end in are states of the model.
- `check.sh [out-dir] [cfg ...]`: runs TLC on the cfgs (default: all eleven) with 4 workers (`TLC_WORKERS`). A `chunk*.cfg` checks `LifecycleChunk.tla`, any other cfg `AccountDeletion.tla`. Exit 0: the eight decided cfgs PASS, and the three `reach-*.cfg` are VIOLATED on their one invariant (XFAIL).
- `mutations.txt`, `mutations.sh [out-dir] [n ...]`: 23 mutants. Each copies the folder, applies its from/to pairs, keeps only its named check in its named cfg, and must exit 1 with that check named. A check of the eight decided cfgs with no mutant fails the script. `MUTATIONS_PARSE_ONLY=1` stops before TLC and runs SANY on the mutated module of each mutant's cfg.
- `coverage.txt`: the server files the model describes and the sync commit (FORMAL_SYNC).
- Replay: `functions/test/formal-account-deletion-replay.integration.test.js`.

## How to run

```bash
.agents/skills/formal-account-deletion/check.sh                          # eleven cfgs (TLC; on opti)
.agents/skills/formal-account-deletion/check.sh /tmp/ad single.cfg       # one cfg
.agents/skills/formal-account-deletion/check.sh /tmp/ac chunk.cfg chunk-live.cfg chunk-superseded.cfg chunk-gap.cfg   # the chunk loop
.agents/skills/formal-account-deletion/mutations.sh                      # 23 mutants (TLC; on opti)
.agents/skills/formal-account-deletion/mutations.sh /tmp/am 16 17 18 19 20 21 22 23   # the chunk loop's mutants
MUTATIONS_PARSE_ONLY=1 .agents/skills/formal-account-deletion/mutations.sh   # anchors and syntax only, no TLC
scripts/verify/run-functions-emulator-suite.sh --port-offset 300 test/formal-account-deletion-replay.integration.test.js
```

The state counts are in "TLC results". `chunk.cfg` (4,042,144 distinct states) is the largest, then `race.cfg` and `twodb.cfg` (about 1.2 million each), `chunk-live.cfg` and `chunk-gap.cfg` (128,371 each) and `chunk-superseded.cfg` (44,371). If a cfg does not finish on opti, lower `MaxFaults` or `MaxDeviceWrites` in it first, and write the measured numbers here.

## What the model has

State: per family the document (`exists`, `active`, `archived`, `deletedAt`, `due`, `createdBy`), each parent's Member (`linked`, `left`, `anon`) and its own Todos, the documents whose fields hold a uid (`refs`: operations, invites, `archived_by`), and `residue` (documents under the family path while the family document is gone). Per database and uid: the users documents and the fence (`exists`, the `fams` map with the case or `purged`, `done`). Per uid: the record in prod (`state` for `next_attempt_at`, `fpa` for `final_pass_after`), the runner, the Auth user.

Actions, with the code they transcribe:

| Action | Code |
|---|---|
| `Request` | `requestAccountDeletion`: the record, then any prefix of the fences (the call may die between them, D2) |
| `Claim` | `claimRecord`; the callable's inline run and the sweeper are the same action |
| `StepFence` | step 0 `ensureFence` and the `database_done` read |
| `StepDetach` | step 1: one transaction per family, `planFamilyDetach`, `families[fid]` into the fence |
| `StepCascadeGuard`, `StepCascadeWrite` | step 1b `ensureMemberArchiveCascade`: the S0 guard read, then the writes, with a window between |
| `StepOps`, `StepScrub`, `StepInvites` | steps 2, 2b, 3 |
| `StepPurge`, `StepPurgeFlag`, `StepPurgeWait` | step 5: `purgeFamily`, then the two blind writes `families[fid].purged` and `final_pass_after` |
| `StepUserDocs` | step 6 |
| `StepFinal` | step 7 FinalPass: the wait, the rediscovery, `recursiveDelete` of the purged paths, `families: {}` and `database_done` |
| `StepDeleteAuth`, `StepComplete` | `deleteUser` last, then the completion update |
| `Yield` | the deadline between steps, or a step that throws (backoff) |
| `Crash`, `LeaseExpire` | the process dies holding the lease; the lease runs out; `Claim` is the Resume |
| `WaitElapses` | `final_pass_after` arrives |
| `TriggerGuard`, `TriggerWrite`, `TriggerFail` | the `archived_at` branch of `memberUpdatedHandler`, and `memberDeletedHandler`: the S0 guard read, the later writes, a trigger run that fails (no retry) |
| `Join` | `acceptJoinFamily` (the fence read, `family_deleted`); the deleting uid's second device, or the other parent |
| `DeviceRef`, `DeviceUserDoc` | SecondDeviceWrite while the token lives: an operation, an invite, `archiveMember`; `users/{uid}` through the Rules |
| `OtherParentLeave`, `ThirtyDaysPass` | the other parent leaves; the 30-day wait ends |
| `DailyPurge`, `DailyRecheck` | `purgeExpiredDeletedFamilies` with `markPurgedFamily`, and `recheckPurgedFamilies` |

OtherParentDelete is `Request` by the second uid: `race.cfg` puts both parents in `Deleters`.

Checks:

| Check | Says |
|---|---|
| `CompletedLeavesNoUid` | completed: no family array, `created_by`, Member `user_id`, operation, invite, `archived_by` or users document holds the uid. The record and the fences are the exceptions |
| `NoOrphanAfterCompletion` | completed: nothing exists under a family path this deletion purged |
| `CompletedFencesCleared` | completed: every fence is done and its map is empty (V3-1) |
| `AuthDeletedOnlyWhenDone` | the Auth user is gone only when every database is done |
| `OwnTodosArchived` | completed: the deleted parent's own Todos are archived in every family that stays (S0b) |
| `DailyRecheckLeavesNothing` | after the daily purge's re-check nothing is left under the family path (D6) |
| `ActiveParentFamilyNeverPurged` | action property: a family document is deleted only with no active parent |
| `EveryRequestCompletes` | liveness, `liveness.cfg`: with a fair sweeper every request completes |

## Mutants

| # | Check | Mutation |
|---|---|---|
| 1 | CompletedLeavesNoUid | the Rules do not read the fence for `users/{uid}` |
| 2 | CompletedLeavesNoUid | no step 2b |
| 3 | CompletedLeavesNoUid | `acceptJoinFamily` does not read the fence, and step 7 does not rediscover |
| 4 | NoOrphanAfterCompletion | no S0 guard (must find the orphans) |
| 5 | NoOrphanAfterCompletion | the final pass does not wait |
| 6 | NoOrphanAfterCompletion | the wait is shorter than a cascade (`WaitCoversCascades = FALSE`) |
| 7 | NoOrphanAfterCompletion | the code's order in step 5 (`WaitBeforeFlag = FALSE`) |
| 8 | CompletedFencesCleared | `database_done` before the final pass (V3-1) |
| 9 | AuthDeletedOnlyWhenDone | `deleteUser` after the first database |
| 10 | OwnTodosArchived | no step 1b (unarchived Todos after a failed trigger) |
| 11 | DailyRecheckLeavesNothing | the daily re-check deletes only its marker |
| 12 | ActiveParentFamilyNeverPurged | `acceptJoinFamily` lets a parent into a deleted family, and `purgeFamily` does not re-read the eligibility |
| 13 | EveryRequestCompletes | a dead run's lease never runs out |
| 14 | ResidueHasCleaner | the old order of the daily purge (`MarkBeforeDailyPurge = FALSE`, r1 B2) |
| 15 | RecheckOnlyPurged | the re-check without its guard (r2 B3) |
| 16 | ChunkNeverStalls | the code before 7e773efc (`TargetsMissingCheck = "none"`), chunk.cfg |
| 17 | EveryOperationEnds | the code before 7e773efc (`"none"`), chunk-live.cfg: the N2 hang |
| 18 | EnsureArchivesAll | M-zero-only: fail only when no target is read (`"zero"`), chunk.cfg |
| 19 | EveryDriveReturns | M-superseded-spin: the loop does not stop on superseded, chunk-superseded.cfg |
| 20 | EnsureArchivesAll | no successor: ensure returns a failedPermanent operation, chunk.cfg |
| 21 | EnsureArchivesAll | 7e773efc without the #115 contiguity check (`"count"`, dev/build at 560306d7), chunk-gap.cfg: a gap before the last row read |
| 22 | EnsureCompletes | over-fire: the `targets_missing` check fails every chunk with targets (`"contiguous" -> req > 0`), chunk.cfg: ensure walks successors #0 to #3 and returns "stuck" |
| 23 | EnsureCompletes | the same over-fire, chunk-gap.cfg (Cap 1) |

Mutants 3 and 12 remove two guards each. The code guards those two properties twice, so removing one guard alone gives no violation. The successor cap has no mutant: a loop with no cap needs unbounded operation numbers. Mutants 22 and 23 reach the "stuck" return past the cap: their traces end with ensure on successor #3 and `res = "stuck"`.

## Finding (fixed): step 5 could let the final pass skip its wait

The model found this before TLC ran, while the code was being transcribed. At 74d00ae2, `purgeLastParentFamilies` wrote `families[fid].purged = true` to the fence first and `final_pass_after` to the record second, as two separate writes. If the record write threw, the next run, 1 minute later, skipped the purge, read `final_pass_after: null` and did the final pass at once. A cascade that had read its S0 guard before the purge could then write after completion and leave a document under the purged family for good. The old order is mutant 7 (`WaitBeforeFlag = FALSE`), and the trace is: `OtherParentLeave(b)`, `TriggerGuard`, `Request(a)`, `Claim`, `StepFence`, `StepDetach` (lastParent), steps 1b-3, `StepPurge`, `StepPurgeFlag`, `Yield`, `Claim`, steps 0-6, `StepFinal` (no wait), `StepDeleteAuth`, `StepComplete`, `TriggerWrite`.

The code now writes `final_pass_after` first. A run that dies between the two writes purges again on the next run (the family is gone, so `purgeFamily` returns `purged` at once), rewrites the wait, and then sets the flag. Every cfg sets `WaitBeforeFlag = TRUE`, the code's order. The replay test "step 5 order" pins it on the real code: it failed on the old order and passes on the new one.

## Review r1 (2026-11-26): two model/code mismatches, fixed in the code

- **B1, the S0 guard's clock in step 1b.** The model's guard (`EnsureTargets`, `~PurgeDue(f)`) reads the family when the step runs. The code passed the run's start time (`ctx.now`), so a family that became due during the run (the other parent's detach) still looked "not due" and step 1b wrote a cascade into it. Step 1b now passes `ctx.clock()`. Pin: "step 1b reads the S0 guard at the step, not at the run's start (r1 B1)" in account-deletion.integration.test.js, red on the old code.
- **B2, the daily purge's marker order.** The code purged and then wrote the `purgedFamilies` marker. A run that died between the two left a purged family that no later daily query finds, so its re-check never ran. `purgeFamily(..., { markRecheck: true })` now writes the marker after the eligibility check and before the first delete. The model splits the daily purge: `DailyPurge` (re-mark and purge) and `DailyMarkOnly` (died after the marker). `MarkBeforeDailyPurge = FALSE` is the old order, in which `DailyPurge` can die after the purge without a marker. The new invariant `ResidueHasCleaner` (a write under a purged family has a pending marker or an unfinished deletion that purged it) catches it: mutant 14. Pin: "D6 order (r1 B2)" in family-purge.integration.test.js, red on the old code. `DailyRecheck` now needs the family gone: the same daily run purges and re-marks a family that still exists before it runs the re-checks.

## Review r2 (2026-11-26): B3, the re-check's guard, fixed in the code

The model's `DailyRecheck` requires the family to be gone. `recheckPurgedFamilies` had no such guard: it swept every due marker's family path. Since r1 a marker can precede a purge that died, so a daily run whose own re-mark failed could sweep a family that was never purged and leave its user links and short codes behind. The code now skips a marker whose family document still exists and keeps the marker; the next daily purge purges and re-marks it. The action property `RecheckOnlyPurged` states the guard, and mutant 15 (the guard removed) must violate it. Pins: `family-purge-recheck.test.js` (fake Firestore, no emulator) and "r2 B3" in family-purge.integration.test.js, both red on the old code.

## Differences between the code and the design

1. **Step 2b `scrubArchivedBy`** is in the code and not in design 3.3. The model has it (`StepScrub`).
2. **Where the final-pass wait starts.** The design says the final pass runs one sweeper interval after the purge. The code sets `final_pass_after` to the run's start plus 5 minutes. A sweeper run may purge for up to 8 minutes, so the wait after the purge's end can be shorter than 5 minutes. The model has no clock and cannot show this.
3. **The order of the two writes in step 5.** The design names both writes and no order. The code now writes `final_pass_after` first (the finding above).
4. **N2 is wider in the code.** The design counts NOT_FOUND in a family with `deleted_at` as done. `tolerateGoneFamily` swallows any error from steps 1b, 2, 2b and 3 when the family is gone or has `deleted_at`.
5. **The checks before the record lookup.** The design sends a repeat call straight to the run. The code checks `databaseId` and `appleRevocation` first, so a repeat call with a bad value is refused.
6. **Completion does not assert the fences** (design section 13, V3-1). The code relies on the loop: `runDatabaseSteps` returns null only after step 7. `CompletedFencesCleared` checks the same thing.
7. **Step 7's wait applies to every database.** `final_pass_after` is one field of the record, so a database with no purged family also waits for it.

## Limits

- **No clock.** The S0 window is closed by an assumption, `WaitCoversCascades`: when `final_pass_after` (or the daily `recheck_after`) arrives, every cascade that read its guard before the purge has finished writing. The code does not enforce it. Step 1b has no deadline check, and the platform timeout (540 s) is longer than the 5-minute wait. Mutant 6 shows the invariant rests on it.
- **One runner per uid.** A runner that outlives its lease is not modelled: both entry points have `timeoutSeconds: 540`, below the 10-minute lease. If a run could go on after its lease, two hazards exist that the model does not check: the blind `families[fid].purged` update would put an entry back into a cleared map, and the late `next_attempt_at` update would overwrite the completed sentinel.
- **Each step is one atomic action**, except where the code has a window that another actor can use: the 1b guard read and writes (the chunk loop behind the writes is `LifecycleChunk.tla`, which checks that it returns), the three writes of step 5, the trigger's guard read and writes. `purgeFamily`'s chunks and its deadline are one action; the family document goes last in the code, so a cascade sees "due" or "gone" all the way through.
- **Step 1's discovery is live in the model**, a snapshot in the code. No family can start to name the uid after step 0, because the fence stops the join and the Rules stop a family create.
- **Not modelled:** the re-auth gate, `apple_revocation`, `revokeRefreshTokens`, the copy of the cases to the record, the attempt counter and the stuck log, the 30-day audit purge of the record and the fences, the epoch of the archive cascade's operation id (`LifecycleChunk.tla` has the successors and their cap), `restoreMember`, the family bootstrap by the second device (only the join brings in a new family), step 4, the Member id of the creator (Q3: the model's Members have no id that equals a uid).
- **`user_ids` is `active` plus `archived`.** One Member per parent and family.
- **The Rules are not in coverage.txt.** The model assumes the fence rules of `parentodo-ios/firestore.rules`; `scripts/verify/rules-test-account-deletion.js` tests them.
- **`functions/src/adapter-core.js` is not in coverage.txt.** `LifecycleChunk.tla`'s `Query` assumes that `queryFamilyTodos` returns the Member's pending Todos. FORMAL_SYNC does not watch the file, because listing it would force a re-sync on every adapter change.

## The chunk loop (LifecycleChunk.tla, issue #111)

The 2026-11-27 N2 hang was in this loop. A purge between `createLifecycleOperation`'s target rows and its create transaction left an operation with no rows. Every `claimLifecycleOperationChunk` read none, kept the cursor and returned `running`, so the archive trigger spun and step 1b never returned. `AccountDeletion.tla` has step 1b and `TriggerWrite` as single actions, which assumes that the loop returns. This module checks that assumption.

One family and one Member with K pending Todos. Two drivers share the Member's archive cascade: `ensure` (step 1b, `ensureMemberArchiveCascade`) and `trigger` (the `archived_at` branch of `memberUpdatedHandler`, `cascadeMemberArchive` with retry 0).

| Action | Code |
|---|---|
| `EnsureGuard`, `CascadeGuard` | the S0 guard (`familyPurgeDue`) in `ensureMemberArchiveCascade` and in `cascadeMemberArchive` |
| `ReadOp`, `Reread` | ensure's read of successor #retry; the re-read after `operation_identity_mismatch` |
| `Query` | `queryFamilyTodos`: the candidates |
| `CreateCheck`, `CreateRows`, `CreateOp` | `createLifecycleOperation`: the identity read, the rows batch, the create transaction |
| `Drive` | one `claimLifecycleOperationChunk` and the drive loop's test of its result |
| `Finalize` | `finalizeLifecycleOperation` |
| `BecomeDue`, `PurgeTodo`, `PurgeRow`, `PurgeOp`, `PurgeEnd` | the family becomes due; `purgeFamily`'s deletes of Todos, rows and operations in any order; the markers and the family document only in `PurgeEnd` |
| `RowLost` | a row removed while the family stays (ATTACK-T1). No code path does this; `MaxRowLoss` bounds it |
| `Supersede` | `subscriptions.js` supersedes a guide upgrade's pending operation |

`TargetsMissingCheck` is the FIX switch. `"contiguous"` is 7e773efc plus #115: a chunk that reads fewer rows than it asked for, or rows that are not the ordinals cursor, cursor + 1, ... with none missing, marks the operation failedPermanent (`targets_missing`). `"count"` is 7e773efc alone, the code in dev/build at 560306d7. `"none"` is the code before 7e773efc. `"zero"` fails only on an empty read. `DriveStops` is the set of states the drive loop stops on. The member drivers stop on completed and failedPermanent. The guide upgrade's loop also stops on superseded.

| Check | Says |
|---|---|
| `ChunkNeverStalls` | no chunk returns `running` without moving the cursor |
| `EnsureArchivesAll` | when ensure returns in a family that stays, none of the Member's Todos is pending (a throw and "stuck" are exempt) |
| `EnsureCompletes` | when ensure returns in a family that stays and no row was lost, it returned "completed" and none of the Member's Todos is pending. It bounds `targets_missing` from the other side: a check that fails a healthy chunk ends ensure "stuck" |
| `EveryDriveReturns` | liveness: both drivers return |
| `EveryOperationEnds` | liveness: every operation ends completed, failedPermanent or superseded, or is deleted with its family |

Two findings, read from the code. TLC at 4cbd05ce confirms both through their mutants (21 and 19):

- **A gap in 7e773efc's count check (#115, fixed by the uncommitted diff on `fix/chunk-gap-115`).** The chunk reads the `requested` lowest rows at or after the cursor and moves the cursor by the number it read. When more targets remain than one chunk takes (capacity 132), a missing row before the last one goes unseen. The next row fills the chunk, the cursor counts it, and the missing target is never applied. The operation completes with a Todo still pending. It needs an operation with more than 132 targets and a row lost in a family that stays, and no code path loses a row there today. In a purged family the gap does no harm. The fix checks that the row ids read are `targetOrdinal(cursor + i)` and fails the operation with `targets_missing` otherwise, so the successor rebuilds the rows. `chunk-gap.cfg` (Cap 1, K 2) must pass with it, and mutant 21 (`"count"`) must violate `EnsureArchivesAll` there. Pin: the unit test that fix/chunk-gap-115 adds (140 targets, row 5 deleted), red on 7e773efc.
- **The member drivers do not stop on superseded.** `driveMemberArchiveCascade`, `cascadeMemberHardDelete` and `restoreMember` loop until completed or failedPermanent. On a superseded operation each chunk returns `superseded` with no write, so they would spin. Nothing supersedes a member operation today (`subscriptions.js` supersedes guide upgrades, and the anchor recalculation its own operations), so the spin cannot happen. Mutant 19's stop set is the member drivers' stop set.

**Separate review r1 (2026-11-28): the over-fire side of `targets_missing`.** Before this round every chunk check bounded the check from one side only. `EnsureArchivesAll` exempts "stuck", and mutants 16 to 21 all make the check fire too little. A store whose check fails every healthy chunk passed `chunk.cfg` and `chunk-gap.cfg`: each operation went failedPermanent, ensure walked successors #0 to #3, returned "stuck", and the Todos stayed pending. `EnsureCompletes` closes that side. It is an invariant on ensure's end state, not a liveness property: `EveryDriveReturns` already says ensure ends, so the open question is only what it returns, and an invariant runs in the exhaustive safety cfgs. It holds only with `rowLoss = 0`, because a lost row is the case the check must fail. Mutants 22 and 23 are the over-fire. The trigger's own failedPermanent return has no separate check; `EnsureCompletes` covers it through ensure, which drives the same operation #0.

Limits of this module:

- The rows are one batch (K is below MAX_WRITES).
- These drivers never set a lease, so `operation_leased` is not modelled.
- Each driver runs once. A driver that dies mid-loop, and a redelivery of the archive trigger, are not modelled.
- A row is an ordinal with no content. So ATTACK-T2 (a second creator's rows overwriting the first's) and the `target_rows_id` parent of fix/op-identity-mismatch (97b9ff61) cannot be seen in the model.
- No Todo writer outside the cascade and the purge is modelled. Each driver's `Query` reads the live Todo states when it runs, so the two drivers can get different candidates for the same operation, for example when the other driver's cascade archived some Todos in between. Then `CreateCheck` or `CreateOp` takes the mismatch path: the trigger throws and ensure re-reads (`Reread`). Rows with different contents are ATTACK-T2 (above).
- `purgeFamily` deletes `lifecycleMarkers` as one collection of its `listCollections` loop, so the code can delete markers before or after rows and operations. The model deletes the markers only in `PurgeEnd`. A marker that the model keeps after the code would have deleted it only makes a chunk skip a Todo of a due family, so no check depends on this (read from the module, not run).
- `cascadeMemberHardDelete` and `restoreMember` have the same loop and are not instantiated.
- A successor's `last_error_code` update and `retryLifecycleOperation` (not on these paths) are not modelled.
- Follow-up: https://github.com/parentodo/parentodoos/issues/134 adds the #112 mode (the member loop throws `member_operation_superseded`) and the op-identity modes (the trigger adopts and drives the existing epoch operation; rows under `target_rows_id`). Until then, mutant 19, `chunk-superseded.cfg` and the second finding above describe the code before #112.

## Replay

`functions/test/formal-account-deletion-replay.integration.test.js` runs four seed traces through the real callable body, runner, sweeper and store on the emulator, and compares a projection of the Firestore and Auth state with the model's state at every step the `deletionHooks.afterStep` seam reaches. The seeds are written by hand from the model's actions. They are not TLC output. `reach-*.cfg` let opti confirm that their states are model states.

- **race**: two parents delete at once; the second deletion runs inside the first one's step 1.
- **resume**: killed after step 1, resumed by the sweeper.
- **stray**: the S0 window. The code has no seam between the guard read and the cascade's first write, so the late write is `createLifecycleOperation` called directly (the first write of `cascadeMemberArchive` after its guard).
- **step 5 order**: the finding, fixed. A failed `final_pass_after` write, a repeat call one minute later that purges again and waits, a late cascade write during the wait, and a final pass that removes it.

## TLC results

At the separate review r1 fix (`EnsureCompletes`, mutants 22 and 23): the lane's opti run is pending. The separate reviewer's scratch runs at 18ea4813 (tla2tools, JDK 21, 4 workers) measured `EnsureCompletes` passing on `chunk.cfg` (4,042,144 distinct states) and `chunk-gap.cfg` (128,371), and violated on `chunk.cfg` with the over-fire.

At 4cbd05ce (opti, 2026-11-27/28, #111):

- `check.sh ... chunk.cfg chunk-live.cfg chunk-superseded.cfg chunk-gap.cfg` exit 0: the four chunk cfgs PASS.
- `check.sh` (all eleven cfgs) exit 0: race, twodb, liveness, chunk, chunk-live, chunk-superseded and chunk-gap PASS; reach-race, reach-resume and reach-stray XFAIL. `chunk.cfg`: 4,042,144 distinct states; `chunk-live.cfg` 128,371, `chunk-superseded.cfg` 44,371 and `chunk-gap.cfg` 128,371 (opti logs of the same run).
- `mutations.sh` exit 0: mutants 1 to 21 are all caught by their named check.

At 60bbf465 (opti, r1): `check.sh` exit 0: single PASS (67442 distinct, depth 35, 5 s), race PASS (1205687, 59, 28 s), twodb PASS (1192517, 53, 32 s), liveness PASS (18360, 33, 7 s); reach-race, reach-resume, reach-stray XFAIL on their named invariant. `mutations.sh` exit 0: 14 of 14 mutants caught by their named check.

Next steps: if a decided cfg fails after a change, read the trace before touching the model (a transcription error or a defect in the code; report a defect with its trace, do not weaken the invariant). Replace the hand-written replay seeds with exported TLC traces if the lead wants the replay tied to TLC output.
