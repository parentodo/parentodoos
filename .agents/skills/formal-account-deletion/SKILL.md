---
name: formal-account-deletion
description: "Formally model in-app account deletion (the deleteAccount callable, the sweeper, steps 0-7 with 1b and 2b, the Member cascades and their S0 guard, the daily purge) with TLA+. 8 invariants, 2 action properties, 1 liveness property, 20 mutants. TLC-checked on opti."
---

# Formal Account Deletion

Status 2026-11-26: written against the server code at 74d00ae2 (branch `fix/account-deletion-server`), design v3.1 section 7 ("Formal model first"). **TLC ran on opti at 60bbf465** (r1): the four decided cfgs pass, the three reach cfgs are violated as expected, and 14 of 14 mutants are caught (see "TLC results"). r2 adds `RecheckOnlyPurged` and mutant 15; its TLC run is in the lane report. r3 (2026-11-28, sync be471b7b): `restoreMember` now refuses a parent's Member (e7e28d14, merged in b7a92e4a); the model has no `restoreMember` and is unchanged, and `check.sh` on the M4 gives the same seven results and state counts as at 60bbf465. r4 (2026-11-28, sync 75bd37f9): the merge of dev/build 70570070 keeps that refusal after the `member_account_deleted` check on both paths, beside the archived-revision operation name (#123); the model is unchanged, and `check.sh` on the M4 again gives the same seven results; the four decided cfgs have the same state counts, and the three `reach-*` cfgs fail on their named invariant as expected (their counts differ from run to run with 4 workers). The family ID reuse fix (2026-11-27, see the section of that name) adds `tomb`, `ForgedRecreate`, `ResidueOnlyWhileGone`, `liveness-forged.cfg` and mutants 16-20. TLC ran it on opti on 2026-11-29 at 86291acb, one TLC process at a time: `check.sh <out> <cfg>` once per cfg and `mutations.sh <out> <n>` once per mutant, each exit 0. The five decided cfgs pass every property (distinct states: single 67442, race 1205687, twodb 1192517, liveness 18360, liveness-forged 20948), and the three reach cfgs are violated on their named invariant (XFAIL). All 20 mutants are caught by their named check: 16, 19 and 20 by `ActiveParentFamilyNeverPurged`, 17 by `ResidueOnlyWhileGone`, 18 by `EveryRequestCompletes` in `liveness-forged.cfg`. The decided cfgs never enable `ForgedRecreate`: the tombstone is set whenever a family is purged, so they reach the same states as at 60bbf465, and the evidence for the tombstone is mutants 16-20. Mutant 18's TLC trace reaches the endless `family_purge_not_eligible` through the daily purge (a `DailyMarkOnly` fault, then `DailyPurge`, then `ForgedRecreate`), not through a run that dies inside step 5. r5 (2026-11-29, sync fea2e647): the merge of dev/build 86291acb brings in that family ID reuse model; it does not change `functions/src/members.js`, so the refusal stays after the `member_account_deleted` check on both paths. The model has no `restoreMember`, so the lane adds no model change. r3 and r4 ran `check.sh` on the model before the family ID reuse fix; TLC was not rerun for r5.

## Files

- `AccountDeletion.tla`: the model.
- `single.cfg`, `race.cfg`, `twodb.cfg`, `liveness.cfg`, `liveness-forged.cfg`: the five decided cfgs. Each must pass.
- `reach-race.cfg`, `reach-resume.cfg`, `reach-stray.cfg`: each lists one `Never...` invariant that must be violated. They show that the states the replay seeds end in are states of the model.
- `check.sh [out-dir] [cfg ...]`: runs TLC on the cfgs (default: all eight) with 4 workers (`TLC_WORKERS`). Exit 0: the five decided cfgs PASS and the three `reach-*.cfg` are VIOLATED on their one invariant (XFAIL).
- `mutations.txt`, `mutations.sh [out-dir] [n ...]`: 20 mutants. Each copies the folder, applies its from/to pairs, keeps only its named check in its named cfg, and must exit 1 with that check named. A check of the five decided cfgs with no mutant fails the script. `MUTATIONS_PARSE_ONLY=1` stops before TLC and runs SANY on each mutant.
- `coverage.txt`: the server files the model describes and the sync commit (FORMAL_SYNC).
- Replay: `functions/test/formal-account-deletion-replay.integration.test.js`.

## How to run

```bash
.agents/skills/formal-account-deletion/check.sh                          # eight cfgs (TLC; on opti)
.agents/skills/formal-account-deletion/check.sh /tmp/ad single.cfg       # one cfg
.agents/skills/formal-account-deletion/mutations.sh                      # 20 mutants (TLC; on opti)
MUTATIONS_PARSE_ONLY=1 .agents/skills/formal-account-deletion/mutations.sh   # anchors and syntax only, no TLC
scripts/verify/run-functions-emulator-suite.sh --port-offset 300 test/formal-account-deletion-replay.integration.test.js
```

No run time or state count is known yet. `race.cfg` (two runners) is the largest. If a cfg does not finish on opti, lower `MaxFaults` or `MaxDeviceWrites` in it first, and write the measured numbers here.

## What the model has

State: per family the document (`exists`, `active`, `archived`, `deletedAt`, `due`, `createdBy`), each parent's Member (`linked`, `left`, `anon`) and its own Todos, the documents whose fields hold a uid (`refs`: operations, invites, `archived_by`), and `residue` (documents under the family path while the family document is gone). Per database and uid: the users documents and the fence (`exists`, the `fams` map with the case or `purged`, `done`). Per family, `tomb`: the tombstone `purgedFamilies/{f}`, written by every purge of an existing family and never deleted. Per uid: the record in prod (`state` for `next_attempt_at`, `fpa` for `final_pass_after`), the runner, the Auth user.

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
| `DailyPurge`, `DailyRecheck` | `purgeExpiredDeletedFamilies` with `writeTombstone`, and `recheckPurgedFamilies` (it clears `recheck_after` and keeps the tombstone) |
| `ForgedRecreate` | a client commits the bootstrap batch at a purged family ID through the Rules' `validFamilyCreate` (`!exists(purgedFamilies/$(familyId))`) |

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
| `ResidueOnlyWhileGone` | documents left under a purged path are never under a live family (a reborn family could read them) |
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
| 14 | ResidueHasCleaner | the old order of the daily purge (`MarkBeforeDailyPurge = FALSE`) |
| 15 | RecheckOnlyPurged | the re-check without its family-gone guard |
| 16 (M16a) | ActiveParentFamilyNeverPurged | `validFamilyCreate` does not read the tombstone |
| 17 (M16b) | ResidueOnlyWhileGone | the same, caught by the residue under the reborn family |
| 18 (M16c) | EveryRequestCompletes (`liveness-forged.cfg`) | the same, caught by step 5 throwing `family_purge_not_eligible` forever |
| 19 (M17) | ActiveParentFamilyNeverPurged | step 5's `purgeFamily` writes no tombstone |
| 20 (M18) | ActiveParentFamilyNeverPurged | the daily re-check deletes the tombstone |

Mutants 3 and 12 remove two guards each. The code guards those two properties twice, so removing one guard alone gives no violation. "No successor cap" has no mutant: the model does not have the `failedPermanent` successors.

## Finding (fixed): step 5 could let the final pass skip its wait

The model found this before TLC ran, while the code was being transcribed. At 74d00ae2, `purgeLastParentFamilies` wrote `families[fid].purged = true` to the fence first and `final_pass_after` to the record second, as two separate writes. If the record write threw, the next run, 1 minute later, skipped the purge, read `final_pass_after: null` and did the final pass at once. A cascade that had read its S0 guard before the purge could then write after completion and leave a document under the purged family for good. The old order is mutant 7 (`WaitBeforeFlag = FALSE`), and the trace is: `OtherParentLeave(b)`, `TriggerGuard`, `Request(a)`, `Claim`, `StepFence`, `StepDetach` (lastParent), steps 1b-3, `StepPurge`, `StepPurgeFlag`, `Yield`, `Claim`, steps 0-6, `StepFinal` (no wait), `StepDeleteAuth`, `StepComplete`, `TriggerWrite`.

The code now writes `final_pass_after` first. A run that dies between the two writes purges again on the next run (the family is gone, so `purgeFamily` returns `purged` at once), rewrites the wait, and then sets the flag. Every cfg sets `WaitBeforeFlag = TRUE`, the code's order. The replay test "step 5 order" pins it on the real code: it failed on the old order and passes on the new one.

## Review r1 (2026-11-26): two model/code mismatches, fixed in the code

- **B1, the S0 guard's clock in step 1b.** The model's guard (`EnsureTargets`, `~PurgeDue(f)`) reads the family when the step runs. The code passed the run's start time (`ctx.now`), so a family that became due during the run (the other parent's detach) still looked "not due" and step 1b wrote a cascade into it. Step 1b now passes `ctx.clock()`. Pin: "step 1b reads the S0 guard at the step, not at the run's start (r1 B1)" in account-deletion.integration.test.js, red on the old code.
- **B2, the daily purge's marker order.** The code purged and then wrote the `purgedFamilies` marker. A run that died between the two left a purged family that no later daily query finds, so its re-check never ran. `purgeFamily(..., { markRecheck: true })` now writes the marker after the eligibility check and before the first delete. The model splits the daily purge: `DailyPurge` (re-mark and purge) and `DailyMarkOnly` (died after the marker). `MarkBeforeDailyPurge = FALSE` is the old order, in which `DailyPurge` can die after the purge without a marker. The new invariant `ResidueHasCleaner` (a write under a purged family has a pending marker or an unfinished deletion that purged it) catches it: mutant 14. Pin: "D6 order (r1 B2)" in family-purge.integration.test.js, red on the old code. `DailyRecheck` now needs the family gone: the same daily run purges and re-marks a family that still exists before it runs the re-checks.

## Review r2 (2026-11-26): B3, the re-check's guard, fixed in the code

The model's `DailyRecheck` requires the family to be gone. `recheckPurgedFamilies` had no such guard: it swept every due marker's family path. Since r1 a marker can precede a purge that died, so a daily run whose own re-mark failed could sweep a family that was never purged and leave its user links and short codes behind. The code now skips a marker whose family document still exists and keeps the marker; the next daily purge purges and re-marks it. The action property `RecheckOnlyPurged` states the guard, and mutant 15 (the guard removed) must violate it. Pins: `family-purge-recheck.test.js` (fake Firestore, no emulator) and "r2 B3" in family-purge.integration.test.js, both red on the old code.

## Family ID reuse (2026-11-27): the tombstone

A client could re-create a purged family ID during step 7's final-pass wait or before the daily re-check, because `validFamilyCreate` never checked the ID. The final pass or the re-check then swept the new live family, and documents left under the path became readable to it. `ForgedRecreate` is that create. The fix: `purgeFamily` writes `purgedFamilies/{f}` (merge `purged_at`, plus `recheck_after` on the daily path) before its first delete while `family/{f}` exists, `recheckPurgedFamilies` clears `recheck_after` instead of deleting it, and `validFamilyCreate` adds `!exists(purgedFamilies/$(familyId))`.

- `StepFinal` now also empties `fam`, `mem`, `todo` and `refs` of each swept family, as `recursiveDelete(family/{f})` does. Before `ForgedRecreate` this changes nothing, because the family is always gone there.
- `tomb` is written in the callers (`StepPurge`, `DailyPurge`, `DailyMarkOnly`), not in `PurgeFamily`, so that mutant 19 can remove step 5's write alone. `tomb[f] \/ fam[f].exists` is the code's "only in the exists branch". The ordering inside `purgeFamily` (tombstone before the first delete) is one step here; the fake-db unit test in family-purge-recheck.test.js pins it.
- Without the guard, single.cfg violates `ActiveParentFamilyNeverPurged`: `Request(a)` on `sole`, steps 0-5 (lastParent, purge, `final_pass_after`, the flag), steps 6-7 (waiting), `ForgedRecreate(b, f1)`, `WaitElapses`, `Claim`, steps 0-6 again (nothing named), `StepFinal` deletes `f1` with `b` active.
- Mutant 20 (the re-check deletes the tombstone) is reachable in single.cfg without a new cfg: `StepDetach` of a sole parent sets `due`, so `DailyPurge` can purge `f1` before step 5, `DailyRecheck` clears the tombstone, step 5 takes the absent branch, `ForgedRecreate(b, f1)` follows, and step 7 deletes it.
- `liveness-forged.cfg` separates the tombstone from a sweep-side check: without the guard a run that dies between the purge and `final_pass_after`, followed by a rebirth, makes step 5 throw on every retry (mutant 18).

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
- **Each step is one atomic action**, except where the code has a window that another actor can use: the 1b guard read and writes, the three writes of step 5, the trigger's guard read and writes. `purgeFamily`'s chunks and its deadline are one action; the family document goes last in the code, so a cascade sees "due" or "gone" all the way through.
- **Step 1's discovery is live in the model**, a snapshot in the code. No family can start to name the uid after step 0, because the fence stops the join and the Rules stop a family create.
- **Not modelled:** the re-auth gate, `apple_revocation`, `revokeRefreshTokens`, the copy of the cases to the record, the attempt counter and the stuck log, the 30-day audit purge of the record and the fences, the operation identity of the archive cascade (epoch, `failedPermanent` successors and their cap), `restoreMember` (it refuses a parent's Member with `member_not_restorable` and an account-deleted one with `member_account_deleted`, so it cannot reach the parents' Members the model has), a family bootstrap at a fresh ID (`ForgedRecreate` covers only a bootstrap at a purged ID), step 4, the Member id of the creator (Q3: the model's Members have no id that equals a uid).
- **`user_ids` is `active` plus `archived`.** One Member per parent and family.
- **`purgeExpiredInvites` is not modelled** (L69, `purgeExpiredInvitesInDb` in `functions/src/maintenance.js`). The daily job only deletes: an expired invite with its `inviteShortCodes` entry, or a code whose invite is gone. In the model it could only shrink `refs[f]` (the `"invite"` kind) or clear `residue[f]`. No action's guard reads `refs` or `residue`, and every invariant forbids their presence (`CompletedLeavesNoUid`, `NoOrphanAfterCompletion`, `DailyRecheckLeavesNothing`, `ResidueHasCleaner`), so such an action reaches no state that violates one and disables no step. The code tolerates the deletes racing each other. Step 3's blind invite deletes rely on a Firestore batch delete of a missing document succeeding. The purge deletes each code and invite with a `lastUpdateTime` precondition from its read, so when one of them is deleted, re-created for a live invite (a freed code reused by `createFamilyInvite`) or edited (`expires_at` moved, or `reusable_after` written) before the commit, that page's batch fails whole with `FAILED_PRECONDITION` and is left for the next daily run. Step 3 `deleteInvites` (`functions/src/account-deletion-steps.js`) queries the invites and blind-deletes them in a batch. Before that, it and `purgeFamily` call `quarantineInviteShortCodes` (`functions/src/family-purge.js`), which reads each chunk of codes in a transaction, keeps the ones that still exist and point at the family, and marks those with `reusable_after` (server time plus 30 days, #140). A racing purge or create makes Firestore retry the transaction, not fail it, so that race cannot turn into an error that `tolerateGoneFamily` swallows (an exhausted retry or another transient error still can, as before #140). The code documents are top-level and hold no uid, so they are not `refs` or `residue`, and `recheckPurgedFamilies` (`recursiveDelete` of the family path) never touches them. The purge deletes a code whose invite is gone only once its `reusable_after`, if any, has passed.
- **The Rules are not in coverage.txt.** The model assumes the fence rules of `parentodo-ios/firestore.rules`; `scripts/verify/rules-test-account-deletion.js` tests them.

## Replay

`functions/test/formal-account-deletion-replay.integration.test.js` runs four seed traces through the real callable body, runner, sweeper and store on the emulator, and compares a projection of the Firestore and Auth state with the model's state at every step the `deletionHooks.afterStep` seam reaches. The seeds are written by hand from the model's actions. They are not TLC output. `reach-*.cfg` let opti confirm that their states are model states.

- **race**: two parents delete at once; the second deletion runs inside the first one's step 1.
- **resume**: killed after step 1, resumed by the sweeper.
- **stray**: the S0 window. The code has no seam between the guard read and the cascade's first write, so the late write is `createLifecycleOperation` called directly (the first write of `cascadeMemberArchive` after its guard).
- **step 5 order**: the finding, fixed. A failed `final_pass_after` write, a repeat call one minute later that purges again and waits, a late cascade write during the wait, and a final pass that removes it.

## TLC results (opti, f9b80d6e, 2026-11-28)

Run for L69 (`purgeExpiredInvites`, see "Limits"). The model is unchanged. Jobs `ad-invite-check` and `ad-invite-mutations` (opti-job, Java 21, 4 workers). `check.sh` exit 0: single PASS (67442 distinct, depth 35, 13 s), race PASS (1205687, 59, 84 s), twodb PASS (1192517, 53, 71 s), liveness PASS (18360, 33, 11 s); reach-race XFAIL NeverRaceEnd (158071, 35), reach-resume XFAIL NeverResumeEnd (8255, 18), reach-stray XFAIL NeverStrayWriteDuringWait (3550, 20). `mutations.sh` exit 0: 15 of 15 mutants caught by their named check.

## TLC results (opti, 60bbf465)

`check.sh` exit 0: single PASS (67442 distinct, depth 35, 5 s), race PASS (1205687, 59, 28 s), twodb PASS (1192517, 53, 32 s), liveness PASS (18360, 33, 7 s); reach-race, reach-resume, reach-stray XFAIL on their named invariant. `mutations.sh` exit 0: 14 of 14 mutants caught by their named check.

Next steps: if a decided cfg fails after a change, read the trace before touching the model (a transcription error or a defect in the code; report a defect with its trace, do not weaken the invariant). Replace the hand-written replay seeds with exported TLC traces if the lead wants the replay tied to TLC output.
