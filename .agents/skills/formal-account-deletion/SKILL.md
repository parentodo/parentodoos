---
name: formal-account-deletion
description: "Formally model in-app account deletion (the deleteAccount callable, the sweeper, steps 0-7 with 1b and 2b, the Member cascades and their S0 guard, the daily purge) with TLA+. 6 invariants, 1 action property, 1 liveness property, 13 mutants. TLC has not run on it yet."
---

# Formal Account Deletion

Status 2026-11-26: written against the server code at 74d00ae2 (branch `fix/account-deletion-server`), design v3.1 section 7 ("Formal model first"). **TLC has not run on this model.** The owner's order is that TLC runs on opti, which this lane could not reach. What ran here: SANY (the parser) on the model and on every mutant (13 of 13 apply and parse), and the replay test on the emulator (4 of 4 pass). Every "must pass" and "must be violated" below is an expectation until `check.sh` and `mutations.sh` run on opti.

## Files

- `AccountDeletion.tla`: the model.
- `single.cfg`, `race.cfg`, `twodb.cfg`, `liveness.cfg`: the four decided cfgs. Each must pass.
- `codetoday.cfg`: the code as written (`WaitBeforeFlag = FALSE`). It must be violated; see "Finding" below.
- `reach-race.cfg`, `reach-resume.cfg`, `reach-stray.cfg`: each lists one `Never...` invariant that must be violated. They show that the states the replay seeds end in are states of the model.
- `check.sh [out-dir] [cfg ...]`: runs TLC on the cfgs (default: all eight) with 4 workers (`TLC_WORKERS`). Exit 0: the four decided cfgs PASS and the other four are VIOLATED on their one invariant (XFAIL).
- `mutations.txt`, `mutations.sh [out-dir] [n ...]`: 13 mutants. Each copies the folder, applies its from/to pairs, keeps only its named check in its named cfg, and must exit 1 with that check named. A check of the four decided cfgs with no mutant fails the script. `MUTATIONS_PARSE_ONLY=1` stops before TLC and runs SANY on each mutant.
- `coverage.txt`: the server files the model describes and the sync commit (FORMAL_SYNC).
- Replay: `functions/test/formal-account-deletion-replay.integration.test.js`.

## How to run

```bash
.agents/skills/formal-account-deletion/check.sh                          # eight cfgs (TLC; on opti)
.agents/skills/formal-account-deletion/check.sh /tmp/ad single.cfg       # one cfg
.agents/skills/formal-account-deletion/mutations.sh                      # 13 mutants (TLC; on opti)
MUTATIONS_PARSE_ONLY=1 .agents/skills/formal-account-deletion/mutations.sh   # anchors and syntax only, no TLC
scripts/verify/run-functions-emulator-suite.sh --port-offset 300 test/formal-account-deletion-replay.integration.test.js
```

No run time or state count is known yet. `race.cfg` (two runners) is the largest. If a cfg does not finish on opti, lower `MaxFaults` or `MaxDeviceWrites` in it first, and write the measured numbers here.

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
| `TriggerGuard`, `TriggerWrite`, `TriggerFail` | MemberArchivedCascade and MemberDeletedCascade: the S0 guard read, the later writes, a trigger run that fails (no retry) |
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

Mutants 3 and 12 remove two guards each. The code guards those two properties twice, so removing one guard alone gives no violation. "No successor cap" has no mutant: the model does not have the `failedPermanent` successors.

## Finding: step 5 can let the final pass skip its wait

This comes from reading the code while transcribing it. TLC has not confirmed it; the replay test shows it on the real code.

`purgeLastParentFamilies` (account-deletion-steps.js) writes `families[fid].purged = true` in the fence, then `final_pass_after` in the record. They are two separate writes. If the run fails between them (the record update throws), the catch in `runAccountDeletion` sets the backoff, which is 1 minute after the run's start on the first failure. The next run skips the purge (the fence says `purged`), reads `final_pass_after: null` in step 7 and does the final pass at once. A cascade that read its S0 guard before the purge and writes after that final pass leaves a document under the purged family for good: the map is cleared, and the deletion wrote no `purgedFamilies` marker.

The model's trace (`codetoday.cfg`, expected): `OtherParentLeave(b)`, `TriggerGuard` (passes), `Request(a)`, `Claim`, `StepFence`, `StepDetach` (lastParent), steps 1b-3, `StepPurge`, `StepPurgeFlag`, `Yield`, `Claim`, steps 0-6, `StepFinal` (no wait), `StepDeleteAuth`, `StepComplete`, `TriggerWrite`: `NoOrphanAfterCompletion` is violated.

The decided cfgs set `WaitBeforeFlag = TRUE`: `final_pass_after` is written before `purged`. That order is this lane's proposal, not a decision. The code is not changed here. When the code changes, delete the flag, `codetoday.cfg`, mutant 7 and the "code today" test of the replay.

## Differences between the code and the design

1. **Step 2b `scrubArchivedBy`** is in the code and not in design 3.3. The model has it (`StepScrub`).
2. **Where the final-pass wait starts.** The design says the final pass runs one sweeper interval after the purge. The code sets `final_pass_after` to the run's start plus 5 minutes. A sweeper run may purge for up to 8 minutes, so the wait after the purge's end can be shorter than 5 minutes. The model has no clock and cannot show this.
3. **The order of the two writes in step 5** (the finding above). The design names both writes and no order.
4. **N2 is wider in the code.** The design counts NOT_FOUND in a family with `deleted_at` as done. `tolerateGoneFamily` swallows any error from steps 1b, 2, 2b and 3 when the family is gone or has `deleted_at`.
5. **The checks before the record lookup.** The design sends a repeat call straight to the run. The code checks `databaseId` and `appleRevocation` first, so a repeat call with a bad value is refused.
6. **Completion does not assert the fences** (design section 13, V3-1). The code relies on the loop: `runDatabaseSteps` returns null only after step 7. `CompletedFencesCleared` checks the same thing.
7. **Step 7's wait applies to every database.** `final_pass_after` is one field of the record, so a database with no purged family also waits for it.

## Limits

- **No clock.** The S0 window is closed by an assumption, `WaitCoversCascades`: when `final_pass_after` (or the daily `recheck_after`) arrives, every cascade that read its guard before the purge has finished writing. The code does not enforce it. Step 1b has no deadline check, and the platform timeout (540 s) is longer than the 5-minute wait. Mutant 6 shows the invariant rests on it.
- **One runner per uid.** A runner that outlives its lease is not modelled: both entry points have `timeoutSeconds: 540`, below the 10-minute lease. If a run could go on after its lease, two hazards exist that the model does not check: the blind `families[fid].purged` update would put an entry back into a cleared map, and the late `next_attempt_at` update would overwrite the completed sentinel.
- **Each step is one atomic action**, except where the code has a window that another actor can use: the 1b guard read and writes, the three writes of step 5, the trigger's guard read and writes. `purgeFamily`'s chunks and its deadline are one action; the family document goes last in the code, so a cascade sees "due" or "gone" all the way through.
- **Step 1's discovery is live in the model**, a snapshot in the code. No family can start to name the uid after step 0, because the fence stops the join and the Rules stop a family create.
- **Not modelled:** the re-auth gate, `apple_revocation`, `revokeRefreshTokens`, the copy of the cases to the record, the attempt counter and the stuck log, the 30-day audit purge of the record and the fences, the operation identity of the archive cascade (epoch, `failedPermanent` successors and their cap), `restoreMember`, the family bootstrap by the second device (only the join brings in a new family), step 4, the Member id of the creator (Q3: the model's Members have no id that equals a uid).
- **`user_ids` is `active` plus `archived`.** One Member per parent and family.
- **The Rules are not in coverage.txt.** The model assumes the fence rules of `parentodo-ios/firestore.rules`; `scripts/verify/rules-test-account-deletion.js` tests them.

## Replay

`functions/test/formal-account-deletion-replay.integration.test.js` runs four seed traces through the real callable body, runner, sweeper and store on the emulator, and compares a projection of the Firestore and Auth state with the model's state at every step the `deletionHooks.afterStep` seam reaches. The seeds are written by hand from the model's actions. They are not TLC output. `reach-*.cfg` let opti confirm that their states are model states.

- **race**: two parents delete at once; the second deletion runs inside the first one's step 1.
- **resume**: killed after step 1, resumed by the sweeper.
- **stray**: the S0 window. The code has no seam between the guard read and the cascade's first write, so the late write is `createLifecycleOperation` called directly (the first write of `cascadeMemberArchive` after its guard).
- **code today**: the finding. A failed `final_pass_after` write, a repeat call one minute later, completion with no wait, and a late write that stays. The test asserts this difference from the decided model, so a fix makes it fail.

## Left for opti

1. `check.sh`: the four decided cfgs pass; `codetoday.cfg` and the three `reach-*.cfg` are violated on their named invariant. Write the states, depth and seconds here.
2. `mutations.sh`: 13 of 13 caught by the named check.
3. If a decided cfg fails, read the trace before touching the model: it is either a transcription error here or a defect in the code. Report a defect with its trace; do not weaken the invariant.
4. Replace the hand-written seeds with exported TLC traces if the lead wants the replay tied to TLC output.
