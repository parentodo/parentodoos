---
name: formal-sync-scheduler
description: "Model-check Todo sync between devices and the server (M-SYNC) with TLA+: the drain and the direct send path, op docs, acks, receipts, the two listeners, lost replies, ack faults and a day change. Codetoday cfgs must show today's defects (D2 to D6, F2, F3, F6, Q-G, #108; F5 is fixed by Q09); decided cfgs (every FIX switch) must pass every invariant exhaustively, and every invariant has a mutant that breaks it."
---

# Formal Sync Scheduler Verification

Use this skill when a change touches Todo sync: the op queue and its drain (`TodoMutationQueueRepository.swift`, `TodoOperationDrainState.swift`), the ack and fail transactions (`TodoRepositoryOperationTransactions.swift`, `TodoMutationOperationFailure.swift`), the sync storage seam that writes op docs, loads the cached queue, runs the transactions and holds the listeners (`TodoSyncStorage.swift`, `FirestoreTodoSyncStorage.swift`), the status toggle and its drain launcher (`TodoRepository.swift`), the direct send path (`TodoRepositoryLifecycle.swift`), the store's lineage and listeners (`FamilyDataStoreMutationOwnership.swift`, `FamilyDataStore+Listeners.swift`, `FamilyDataStoreScheduleShift.swift`), or the chain shift server (`functions/src/chain-shift.js`, `functions/src/lifecycle-shift.js`). `coverage.txt` lists the files.

The design is lane design-msync-v2 (2026-11-23), kept outside the repo. The model is hand-written. No replay checks it against the code yet (design plan steps 8 and 10), so a pass shows that the rules agree with each other, not that the code follows them.

## Commands

```bash
.agents/skills/formal-sync-scheduler/check.sh [out-dir]             # every decided, liveness and codetoday run; exit 0 all passed
.agents/skills/formal-sync-scheduler/mutations.sh [out-dir]        # every mutant caught by its invariant; exit 0
MUTATIONS_PARSE_ONLY=1 .agents/skills/formal-sync-scheduler/mutations.sh [out-dir]   # anchors, cfg names and syntax only (SANY), no TLC
.agents/skills/formal-sync-scheduler/export-sync-graph.sh [out-dir] [scenario...]   # write the landed state graphs
.agents/skills/formal-sync-scheduler/check-sync-graph-current.sh    # exit 0 when the committed graphs match a fresh export
```

Exit 2 means the toolchain is missing: Java, or `tla2tools.jar` with sha256 `936a2620...e88` (TLC 2.19, set `TLA2TOOLS` to use another path). Both scripts use `-workers 4 -Xmx6g` (`TLC_WORKERS`, `TLC_XMX` override). Measured on the 8-core 16 GB Mac (Java 21), 2026-11-23: `check.sh` 41 runs in about 630 s, `mutations.sh` 18 mutants in 40 s. Another session's TLC run shared the machine at times, which can triple a run's time (MissedShiftFaults took 732 s once and 223 s alone).

## FIX switches

`FIX = {"Q09"}` is the code today (codetoday): Q09 landed in SR-083 (12a82b16, d2f05fd5). The decided cfgs set `FIX` to all of `FixNames`:

| Switch | Rule | In the model |
|---|---|---|
| QA | SY-02, SY-03 | A shift with a receipt returns the stored result and evaluates nothing; every terminal outcome writes the receipt. The status transaction reads its op doc first: terminal returns that state, queued evaluates and acks in the same transaction. A purge (`hardDeleteExpiredTodo`) reads its op doc as well and answers a terminal one's state without evaluating. |
| LC2 | SY-03 | A missing op doc is retryable in the status, ack and fail transactions. |
| QC | SY-05 | A chain scope mismatch is `scope_changed`, shown as "changed elsewhere". |
| QD | SY-01 | Every send goes through the drain. The store waits for its op's result from the drain. |
| QE | SY-06 | No legacy full-scope acceptance. |
| QF | SY-07 | A retryable outcome keeps the optimistic rows and the lineage, with no alert. |
| QG | SY-08 | A chain shift adds `missed_shift_days` to the done Todos after the target. The reactivation trigger applies it when the Todo is pending again. |
| QH | SY-09 | The store and the ops listener share one seen ledger, which survives a restart. |
| Q09 | SY-10 | A refusal by the past floor is its own outcome, not stale: "past" in the model, shown as "not moved, schedule in the past". The design's contract name is `past_window`; the wire value is the server's `failed-precondition window_end_before_today` (`lifecycle-shift.js:293-295`, `index-todos.js:84`; the same pair in `docs/policies/domain/schedule-shift-rules.md:691`). iOS classes it `.scheduleInPast` (`TodoLifecycleAPIErrorMapping.swift:16-22`), the drain stores op code `schedule_in_past` (`TodoMutationOperationFailure.swift:88`, `Models/TodoMutationOperation.swift:27`), and the direct path and the ops listener both show `ErrorText.lifecycleScheduleInPast` (`TodoLifecycleAPIClientRepository.swift:95-96`, `FamilyDataStoreActor.swift:251-258`). In code since SR-083. |
| LC5 | SY-11 | An inactive parent's refusal is permission-denied (terminal). |
| LC5e | SY-11 | The device ends an op itself only when its parent can no longer write the op doc (review sync-d-d7 r1): on the direct path when a callable refuses with a membership reason ("permission": `details.reason` not_family_member or not_active_parent, `.membershipEnded` in code), and on the drain when the Rules deny the rejection write (DrainFail). It keeps a local ledger (`cacheOps` "ended", `LocallyEndedOperationLog` in code), rolls back the kept lineage, alerts once, and the drain moves on. Any other permission-denied ("permissionOther", e.g. actor_member_mismatch to an active parent, `MaxOtherDenial`) stays queued for the drain, which writes the rejection. `EndedImpliesCannotWrite` pins it; `Settled` counts an ended op only when its actor is inactive. |
| OT | D7 r1 | commitChainShift refuses a shift whose op doc is already rejected (failed-precondition operation_terminal), read in the transaction that would write it, after the membership checks. The device takes it as final: no retry, no alert (the rejection had its own report). `NoApplyOnRejectedDoc` pins it. Status toggles have no such check yet: the ToggleOnly-codetoday line in expected.txt (pre-existing; QA reads the op doc). |
| LC6 | LC-S6 | mergedTodos shows the device's queued status ops (by its own cache) over each snapshot. |
| LC5s | LC5 | When a parent leaves the family, a server trigger ends that parent's queued op docs: acknowledged when the receipt says ok, else rejected with `permission` (`functions/src/departed-operations.js`, called from `member-triggers.js`). |
| LC5g | LC5 | A parent who left may get, not list, the op docs it wrote (`isOwnOperation` in `firestore.rules`), so its ack and failure transactions read a terminal doc and write nothing. |

**Variant Q03STAMP** is not a fix and is in no decided cfg: the server judges the past on the day the client stamped when it built the call (ghost `stamp`, set at the direct call and at DrainPick), as lane server-q03 did at 448967ff. Its mutant adds it to ShiftOnly-decided and must break NoPastWrite: a drain request built on day 0 and sent after DayPasses writes a window that starts before today.

Not modelled: QB (SY-04, the `status_changed_at` token) and the base-op half of QF (LC-S4). Every script here has one status writer and at most one shift, so none of them can reach these rules.

**A parent who left (Deactivate).** With no switch, the model gives such a device the Rules as they are: its op-doc create is refused and dropped, both listeners stop, and its ack and failure transactions throw on the op-doc read. LC5s and LC5g are in the code (the trigger and the Rules get) but not in the landed cfgs or the five split codetoday cfgs, because no landed scenario has a Deactivate step; add them there with the first exported Deactivate graph. Limits of this part of the model:

- LC5 (the callable's permission-denied for a membership refusal) is in every landed cfg and every decided cfg. Without it a shipped build gets a retryable server error and keeps retrying after the sweep; mutants 27 and 36 show that.
- Only shift ops are run (ShiftOnly's script). A status, archive or restore op of a parent who left fails in a client transaction with a Firestore error, which the app classes as network (`TodoMutationOperationFailure.swift:82`), so its device retries until the app ends whatever the server writes. `StatusEval` still says `permission` there and no Deactivate cfg reaches it.
- The device's cached op doc stays queued, because a transaction read does not refresh the cache and the listener is denied. Each later drain (a scene activation) sends the op once more and is refused once; no retry timer is armed. `RetriesSettle` states exactly that.
- A family pending deletion (`deleted_at` set, members untouched) also makes every parent inactive, with reads still allowed. No Member is archived, so the trigger does not run and the model has no step for it.
- The receipt the sweep reads exists in code only for `permanentlyDeleteTodo`. A shift applied just before the parent left, whose ack was denied, ends as rejected until QA lands shift receipts.

**A parent who joins again (Rejoin).** `MaxRejoin` bounds how often a parent who left joins the same family again. Only the `Rejoin-*.cfg` files set it above 0. A re-join by the same uid creates a new Member (`acceptJoinFamily`, `invites.js:135`, `:162`), and the Member that left stays archived. The model adds no variable for this: `active` holds the uid for the Member it starts with and `Rejoined[uid]` for the new one, and Rejoin waits for the script's end, so every op is the old Member's. After a re-join Rules still deny the device's writes to those op docs, the sweep still ends them, and the device's listeners run again.

The scenario is PurgeOnly: t1 starts archived and d1 permanently deletes it. `permanentlyDeleteTodo` is the Todo lifecycle op the app still sends to a callable, `hardDeleteExpiredTodo` (`todo-lifecycle.js`). That callable resolves the caller's current Member and checks the Todo's revision, answers its own success receipt, and never reads `operations/{id}`. Archive, restore and delete run as client transactions under Rules since 2aa70b7a (`clientLifecycleRequest`), and Rules refuse a write that names the old Member (`activeParentMemberWriter` on `updated_by`). So the app does not reach the `archiveTodo` and `restoreTodo` callables; they have the same gap for a caller that does.

- `Rejoin-codetoday.cfg` (`FIX = {"Q09", "LC5s", "LC5g"}`, the code once lane fix/lc5-deactivation lands) must fail N9. The parent queues the delete offline with its op doc on the server, leaves, and the sweep rejects the doc. The same uid joins again. Back online, the drain loads the op from the device's cache, where it is still queued, before the ops listener refreshes it, and the callable deletes the Todo. The defect is older than the sweep: without LC5s the same re-send applies and the doc stays queued.
- Two controls change one constant of that cfg and must hold: `Rejoin-codetoday-stay-out.cfg` (`MaxRejoin = 0`) and `Rejoin-codetoday-qa.cfg` (QA added). So the failure needs the re-join, and QA alone ends it.
- `Rejoin-decided.cfg` (every switch) checks I1, I6, I5 and N9. Mutant 30 drops QA from it and must break N9. Opti ran check.sh at 85369870: Rejoin-decided failed (error, 13 distinct, 1 s) and Rejoin-probe failed (not reached, 14 distinct, 1 s); Rejoin-codetoday NoApplyAfterRejection was violated as expected (885 distinct, 1 s); Rejoin-codetoday-stay-out (10,095 distinct, 3 s) and Rejoin-codetoday-qa (22,925 distinct, 3 s) had no error. Both Rejoin-decided failures came from one merge defect (lc5's UserPurge armed the drain count as TRUE), fixed in 4ffb0e93. At d679f73e (opti) Rejoin-decided has no error (17,936 distinct, 3 s) and Rejoin-probe is reached (1,010 distinct).
- **What QA means for a purge is this model's reading.** The design asks for a receipt for every terminal outcome (LC-S1). The sweep writes no receipt, so here a purge with QA reads its op doc and answers a terminal one's state. The success receipt is in the code today and needs no switch.
- Limits. After a re-join only a purge is true to the code: a shift of the old Member is refused while its op doc exists (`assertChainShiftRegistration`, `chain-shift.js:89-96`) and a status write by Rules, and `ShiftEval` and `StatusEval` do not say so, so the model asserts `MaxRejoin > 0 => Scenario = "PurgeOnly"`. The store's side of a purge is the shift's, so no cfg checks what the device reports for one. `SyncGraph.tla` asserts no purge and no re-join.

The decided protocol needed six choices that the design leaves open. Each is a lead call to review:

1. **QD waiter.** When the drain confirms or rejects op i, it resolves the store's waiter for i. A drain stop resolves every waiter of the device as QueuedForRetry.
2. **QF and the listener.** When the ops listener sees a rejected op of its own device, it rolls back the lineage that QF kept (`FailAll`). SY-07 does not say this. Without it, the kept optimistic row stays on screen after a rejection, and mutant 6 shows I9 failing.
3. **QH.** The store records its alert in the ledger. It does not alert an op the listener already alerted, and the listener does not alert an op the store already did. This is SY-09's "a live alert records too".
4. **QA for status ops.** On an acknowledged doc the transaction returns ok without applying anything. On a rejected doc it returns the refusal and writes nothing.
5. **QG.** Writing `missed_shift_days` gives the Todo a new revision.
6. **Ghost.** A QueuedForRetry under QF counts as the report "ok" (no error shown) only when nothing has been reported for the op yet.

## Split cfgs

The full TwoParents scenario (design 5.1: d1 chain t1 +1; d2 complete t2, revert t2; t1..t3; loss, ack fault, day) has more than 49.2M distinct states in codetoday. Plan step 1 measured that, and the codetoday space was still growing. Each split keeps only the devices, script steps and Todos its target needs, and it is checked exhaustively. All splits use Todos t1 and t2. t1 starts yesterday, so a +1 shift lands on today and is refused after a day passes. Reorder is the exception: t1 and t2 both start on day 5, so d2's chain t2 -1 puts t2 first while d1 still shows t1 first.

| Scenario | Script | Faults (decided and codetoday) | Decided: distinct, s | Codetoday must fail (expected.txt) |
|---|---|---|---|---|
| ShiftOnly | d1: chain t1 +1 | offline 1, loss 1, ack 1, day 1 | 5,535, 2 | N3, N7, I16, I17, N2, dead end (I12 holds since Q09 landed) |
| Deactivate (decided and liveness only) | as ShiftOnly, plus one Deactivate | as ShiftOnly; deact 1 | 16,794 (decided; opti, d679f73e, 2 s), 16,794 (liveness, opti, d679f73e; the halves without LC5e and without LC5s: 16,010 and 15,142, all no error) | - (without LC5e the liveness run fails N1: the drain re-sends forever) |
| ToggleOnly | d2: complete t2, revert t2 | offline 1, loss 1, ack 1 | 14,571, 2 | I1, I6, N3, N7, N4, N2, dead end |
| ToggleDeny (decided only) | as ToggleOnly | no other fault; one Rules denial of an active parent's status write (`MaxOtherDenial` 1, outcome "permissionOther": the device does not end the op, the drain rejects it). TLC passed it on opti at 85369870: decided no error (1,521 distinct, 1 s), probe reached (478 distinct, 1 s) | 1,521 | - |
| ScopeChange | d1: chain t1 +1; d2: complete t2 | loss 1 | 559,216, 47 | N3, I12, N4, dead end |
| MissedShift | t2 starts done; d1: chain t1 +1; d2: revert t2 | ack 1 | 528,519, 30 | N3, I12, I15, N4, dead end |
| Reorder | t1, t2 start on day 5; d1: chain t1 +1; d2: chain t2 -1 | none | 333,993, 49 | N3, N6, dead end |
| ScopeChangeFaults (decided only) | as ScopeChange | loss 1, ack 1, day 1 | 1,981,928, 175 | - |
| MissedShiftFaults (decided only) | as MissedShift | loss 1, ack 1, day 1 | 3,989,384, 223 | - |
| CreateDenied | d1: create (a Guide), complete t1; another parent may archive the create's child | none | 1,008, 11 (opti) | N1 (liveness, #108) |

"Dead end" is `DeadEndIsQuiet`: today an op doc can stay queued with nothing left to drain it (D2 and D4 shapes) until some later launch or reconnect schedules a drain.

The liveness pass (N1 `QueueDrains` under `LiveSpec`, weak fairness on each device step) runs on ShiftOnly (26 s) and ToggleOnly (8 s) and holds. On CreateDenied it checks `QueueDrainsBut108` and holds (1,008 distinct, 10 s on opti, 2026-11-26); see "Todo create (#108)". On ScopeChange it reached 31,821 distinct states in 15 minutes, so the two-device liveness pass is outside the budget and is not run.

Each codetoday run stops at the first violation. `check.sh` runs each expected invariant alone, because BFS stops at the shallowest violation and would hide the deeper ones. It then runs the cfg's other invariants together and requires them to hold. Each decided cfg also gets a probe run, which must reach a quiet state after the whole script with an op applied. `DeadEndIsQuiet` covers the other side: no run may stop short of quiet. Together they keep the quiescence invariants from holding only because no run gets there.

### What only the full TwoParents run adds

`TwoParents.cfg` (codetoday, the plan step 1 gate) and `TwoParents-decided.cfg` are in no gate. The codetoday run stops on I12 at 432 distinct states (depth 6, 4 s). The decided run was stopped after 20 minutes: 12,410,439 distinct states, depth 25, 3.8M states on the queue, and no violation found. That run predates LC6, N4 and `DeadEndIsQuiet`. The splits do not check:

- d1's chain interleaved with both of d2's toggles. Each split has at most one d2 op next to d1, and ToggleOnly has no d1.
- A third Todo, so no chain suffix has a done Todo in its middle.
- An op that is refused and later becomes acceptable. One mutant survives every split: receipts written for successes only (LC-S1 dropped). In TwoParents, d1's chain is refused while t2 is done and is acceptable after d2's revert, which is the path that would catch it.
- Offline on a two-device script.

The other design scenarios are not written: OneParentTwoDevices, OfflineBurst (N4 for shifts, I8 with two shifts, LC-S4), StaleToggle (QB, I11, N5), OrderChange (QE; Reorder covers the legacy branch: its codetoday cfg fails N6, and its decided cfg kills the scope mutants), ClosedApp (QH at launch; MaxRestart is 0 everywhere), and ArchiveRewrite (archive and restore are not modelled). The anchor invariants I2 to I4 and I10, I11, I14, N5 are not written either.

## Todo create (#108)

The model has one create kind, `create`: a guideCreate op. `queueGuideCreate` writes the op doc and schedules a drain (`TodoMutationQueueRepository.swift:121-122`), and the user sees no error. The created Todos are not in `Todos`, so the op moves no modelled row (`ids = {}`). Its drain transaction reads the op doc first and writes nothing unless the doc is queued (`guideOperationTransactionContext`), the same in code today for a missing doc; with LC2 a missing doc is `notSynced`, like the other transactions. That LC2 extension is a lead call. On a queued doc it writes the Todos and acks the doc in the same transaction.

The denial is the CreateDenied scenario's `ArchiveSubject` step: another parent archives the create's child, and Rules refuse the Todo writes (`validGuideTodoCreate`, `activeChildMember`, `firestore.rules:611`), while the parent stays active, so the op doc writes are still allowed. The transaction throws the raw Firestore error, `operationErrorCode` maps it to `.network` (`TodoMutationOperationFailure.swift:81-82`), FailTxn keeps the op queued, and the drain stops at it and retries forever. The ops behind it on the device never drain. That is issue #108. The owner keeps it (2026-11-26: a terminal refusal would lose the Todo), so it is no FIX switch, and the decided cfgs keep it.

- `CreateDenied-codetoday.cfg` (FIX = {"Q09"}) fails N1 `QueueDrains` with the #108 loop as its counterexample (`expected.txt`).
- `CreateDenied-decided.cfg` holds every invariant and property, and its probe reaches quiet.
- `CreateDenied-live.cfg` holds `QueueDrainsBut108`: N1, except an op with a queued create of its device at or before it whose child Rules refuse (`Blocked108`). The excuse holds for good once it holds.
- `CreateDenied-strict.cfg` is the decided protocol with N1 as written, and it must fail (`expected.txt`). With the live cfg it shows that #108 is the only way the decided protocol fails N1 here.

A customTodoCreate reaches the same loop only when its window comes from a receipt made before the archive. Otherwise the resolver callable runs first and refuses with a terminal error (`custom-todos.js:103-111`, `index-todos.js:108`). The model has no custom create.


## Invariants

Each decided cfg checks all of these:

- **I1 ApplyAtMostOnce**, **I6 AcknowledgedImpliesApplied**, **N6 AppliedScopeEqualsRequested**.
- **N3 ReportedOutcomeMatchesServer** (at quiescence). Each user action has a report, at most one of them a failure, and the last report is the truth: "ok" if and only if the op was applied once with the scope the user saw, a failure if and only if it was not applied. `told` is a sequence, so a duplicate report counts.
- **N7 ClientBeliefMatchesOpState** (at quiescence).
- **I8 FifoPerDevice**: an op about to be sent has no older op of the same device that is still queued and undecided: never sent, or sent with no outcome counted (head of line).
- **I9 QuiescentConvergence**, **I12 RefusalReportedByCause**, **I15 RevertTakesMissedShift** (at quiescence; quiet includes "the reactivation trigger has run").
- **I16 RejectionShownOnce**: at most one alert per op, and at quiescence a rejected op has been alerted at least once. The launch half needs a restart, which no cfg has.
- **I17 NoDoubleSendInFlight**: an op is not in flight (about to be sent, or awaiting its ack) on both the direct path and the drain.
- **N4 QueuedIntentVisible**, for status ops only: while a status op of the device is not terminal and no failure was reported for it, the device's view shows its target status. Shifts are covered by I9 and N3 only.
- **DeadEndIsQuiet**: a state with no step left is quiet.
- Properties: **I5 OpStateMonotoneStep**, **N2 NoApplyAfterFailureReport** and **NoPastWrite** (the owner rule, SR-006 and SR-080: a server write never moves a Todo to start before today). The codetoday cfgs check NoPastWrite too, and it must hold there: the server judges the past on its own civil today when it evaluates the request (Q-03, 2026-11-25, from the device's time zone), which is the model's one global today. That covers the ShiftOnly graph edges 107, 108, 1672, 1673 and 4525, where a drain request built on day 0 is sent after DayPasses: in the landed graph each is refused and writes nothing, and none of the graph's 80 Todo start writes lands before today.

Liveness cfgs check **N1 QueueDrains** (ShiftOnly, ToggleOnly, Deactivate) or **QueueDrainsBut108** (CreateDenied), under `LiveSpec`.

`Deactivate-decided.cfg` (ShiftOnly's script and faults, `MaxDeactivate = 1`) lists 17 names: ApplyAtMostOnce, EndedImpliesCannotWrite, AcknowledgedImpliesApplied, ReportedOutcomeMatchesServer, AppliedScopeEqualsRequested, ClientBeliefMatchesOpState, FifoPerDevice, QuiescentConvergence, RefusalReportedByCause, RevertTakesMissedShift, RejectionShownOnce, NoDoubleSendInFlight, QueuedIntentVisible, OpStateMonotoneStep, NoApplyOnRejectedDoc, NoApplyAfterFailureReport and NoApplyAfterRejection (N9). N9 is the server never applying an op whose doc is rejected once the Member that wrote it has left; while that parent stays out this rests on the membership refusal, not on a receipt, and after a re-join on QA. Only `DeadEndIsQuiet` is left out of the decided list: a device whose parent left has no listener, so its dead end is not quiet. The listed invariants that read `Quiet` speak only of runs that reach it. `Deactivate-live.cfg` checks N1 and **N8 RetriesSettle**: every device stops arming drain retries. LC5s (the sweep) and LC5e (the device ends a denied op) each rescue N1, so with both on, a mutant that undoes one is masked by the other. Two halves with the same properties turn one rescue off each: `Deactivate-noLC5e-live.cfg` (the sweep alone) and `Deactivate-noLC5s-live.cfg` (LC5e alone). N1 is never weakened; each half must hold it alone and kill its own mutants. N1 counts an op whose doc Rules refused to create as settled, because no doc exists to end. TLC first ran these cfgs and the four `Rejoin-*.cfg` files at 890c46de on opti (lane lc5-deactivation), and the sync join runs them again on its head. With QA a departed parent's re-send of a shift replays its receipt, as design-qa-receipts-v2 P-S step 1 reads the receipt before the membership checks, and a shift's ok sets its op doc in the same transaction (P-S step 5). lc5 had kept the code-today refusal (`~Gone` on the replay); joined with D7's LC5e end, that told "notAllowed" for an applied shift whose ack had failed (N3) and moved the cause of a refusal the store was about to tell (I12). The code needs the family id in the request for that read (#110).

`mutations.txt` holds 36 mutants, at least one for each of these, for N1, N8 and N9, each run on the cfg it names. Mutants 25 and 26 drop LC5s and LC5g from `Deactivate-noLC5e-live.cfg`, and mutant 27 drops LC5 from `Deactivate-live.cfg`; mutant 28 makes the sweep acknowledge an op with no ok receipt; mutant 29 drops the server's membership check, so a re-send applies after the sweep's rejection; mutant 30 drops QA from `Rejoin-decided.cfg`; mutants 31 to 33 (D7) undo LC5e on `Deactivate-noLC5s-live.cfg`, widen LC5e's direct-path end to any permission-denied, and undo OT; mutant 34 widens the drain's LC5e end to "permissionOther" on `ToggleDeny-decided.cfg`; mutant 35 arms no retry at a drain stop on `Deactivate-live.cfg` (the same behaviour change as mutant 22 on `ShiftOnly-live.cfg`, kept so that Deactivate-live's N1 has a mutant; it proves nothing about a departure), and mutant 36 drops LC5 from `Deactivate-noLC5s-live.cfg`. `mutations.sh` fails if an invariant or property of a decided or liveness cfg has no mutant. One more mutant was tried and survives every split: receipts for successes only (see above). It is not in the file.

## State graph export

The Node replay (design plan step 8, `functions/test/formal-sync-graph-replay.test.js`) runs every server edge, and the Swift replay (step 10, `parentodo-ios/ParentodoTests/FormalSyncGraphReplayTests.swift`) runs every edge of the model's state graph against the real store and repository. `export-sync-graph.sh` writes those graphs to `parentodo-ios/ParentodoTests/Fixtures/FormalSyncGraph/<scenario>/`, one per `landed/<scenario>.cfg`.

- **Landed cfgs.** `landed/<scenario>.cfg` sets `FIX` to the fixes in the code at this commit, so the replay compares the code with a model of the same code. Every landed cfg has `FIX = {"Q09", "LC5", "LC5e", "OT"}`, the same as the codetoday cfgs. LC5 and LC5e (D7, 2026-11-25) change the reply to an inactive parent's shift and what the device does when the Rules deny its rejection write; `landed/Deactivate.cfg` reaches that path. LC5s (the server sweep) and LC5g (a gone parent's get of its own op doc) are in the code too, but in no landed or codetoday cfg yet: the replays have no member trigger and no read rule for a gone device (sync join, 2026-11-27). Its other constants must equal `<scenario>-codetoday.cfg`, or the export stops. A fix step adds its switch to `FIX` in the landed cfgs, extends `ShiftWire` or `StatusWire` in `SyncGraph.tla` when the switch changes a reply (`SyncGraph.tla` assumes `FIX \subseteq {"Q09", "LC5", "LC5e", "OT", "LC5s", "LC5g"}` until then; Q09 keeps the wire text and changes only the outcome class), and re-exports. The Swift replay maps the op code `schedule_in_past` to the model's "past" (`FormalSyncGraphDriver+Compare.swift`, `modelCode`).
- **SyncGraph.tla** uses SyncScheduler unchanged. It assumes that no script holds a create, so CreateDenied is checked but not exported, and `View` leaves out `subj`, which stays TRUE in every exported scenario. `GraphNext` is `Next` with each step printed: TLC prints the source state once, then each edge as its step, the server's wire reply and the variables the step changed. `VIEW View` leaves out the eight ghosts (`stamp` included; only Q03STAMP reads it, and no landed cfg sets it). No guard reads a ghost and no printed text reads one, so the edges do not depend on which state of a view TLC keeps. TLC runs with one worker, because an edge line belongs to the source line before it. No invariant is checked, so the codetoday violations do not cut the graph short.
- **export-sync-graph.js** checks that every state was explored, is reachable, and has exactly one edge for each action instance that the model's guards enable there (`enabledActions` mirrors them, including the loss and ack-fault choices). It also checks that one step from one state has one outcome, and that a refused or offline `Send` changes only its slot and the loss counter. It then writes `graph.json` (constants, counts, sha256 of each table), `states.txt.deflate` (canonical JSON, one state per line), `edges.txt.deflate` (`src|step|outcome|dst`) and `witness.txt.deflate` (per state: depth, parent, step of its shortest path from the initial state; ties go to the smallest parent, then step). Each table is sorted by code unit. `scripts/tools/export-sync-graph.test.js` tests it on a hand-made 5-state graph.
- **Outcome** of a `Send` edge is the server's reply, lost or not: `200 ok <id>,<start>,<status>,<rev> ...` or `<HTTP> <callable status> <message>` for a shift (commitChainShift through callableError), `txn ok|stale|permission` for a status op (the client transaction), `network` when the device is offline.

Measured on the 8-core 16 GB Mac, 2026-11-23, TLC with one worker and no other TLC run on the machine (an iOS lane shared it, load average about 5): the whole export (TLC and converter, four scenarios) took 427 s. Four exports gave the same bytes. Reorder, added later, exports in 35 to 44 s (TLC 17 to 22 s), and two exports gave the same bytes. The table is the S2b export (2026-11-25, the M4 with other lanes building, one export): the model now ends a drain pass when its last op returns and counts launches, which removed 499,161 of the 1,819,577 edges across the five graphs.

| Scenario | States | Edges | Depth | TLC s | Fixture bytes |
|---|---|---|---|---|---|
| ShiftOnly | 5,957 | 19,186 | 25 | 3 | 174,745 |
| ToggleOnly | 244,121 | 702,052 | 57 | 180 | 6,384,185 |
| ScopeChange | 53,509 | 214,009 | 23 | 20 | 2,066,626 |
| MissedShift | 74,851 | 319,616 | 23 | 94 | 2,869,059 |
| Reorder | 16,763 | 65,708 | 15 | 9 | 653,196 |
| Deactivate | 35,133 | 107,079 | 31 | not measured | 982,726 |

With no VIEW, TLC finds the state counts of SyncScheduler itself (7,579 for ShiftOnly, 53,805 for ScopeChange, TLC with the VIEW line removed, 2026-11-26), and the converter writes the same tables. That shows GraphNext is Next and that leaving out the ghosts loses no edge. TwoParents has no graph: its codetoday space is over 49.2M states.

## Swift graph replay

`FormalSyncGraphReplayTests` drives one stack per model device: the real `FamilyDataStore`, `TodoRepository` and lifecycle API client over one shared `FakeSyncServer`. The only fakes are the S1 storage fake (`FormalSyncGatedStorage` over `FakeTodoSyncStorage`, with `commitsReachCache = false` so the cache follows only DeliverTodos and DeliverOps), a URLProtocol stub for the lifecycle API, the drain launcher, the retry wait and the clocks. A state can hold a suspended call that no loader can rebuild, so each edge replays a path to its source from the initial state, then the edge, and compares every step: server Todos and op docs, and per device the view, authoritative rows, lineage, result owners, FIFO, cached op states, reported ops, scheduled drains, retry, drain flags and the holds every live task waits at. Ghosts are not in the states, so the alerts are not compared. Each edge builds a fresh driver; a canary test proves a second driver sees nothing of a first one left mid-run.

- **Holds.** The code waits for the model's next step at a hold: a held request (shift Send), a held transaction (status Send, Ack, DrainFail), the drain's load (`cachedOperations`), the store's result (`FormalSyncStoreRepository` holds `shiftTodosWithChainCommitted` before it returns), and the retry wait. A step releases one hold, then the driver waits until the holds equal what the successor names.
- **Fed server step.** A shift Send writes the successor's Todos the way `planChainShiftCommit` does and answers with the callable's reply shape. The Node replay asserts that shape on every accepted shift, so the two cannot drift apart.
- **Shift requests.** Every shift Send compares the request the real client sent (target, chainIntent, mode, and the revision it expects for each Todo) and the op doc it registered (target, affected ids, offset, mode, expected revisions, actor) with the model op, then with the op's entry in `Fixtures/FormalSyncGraph/shift-requests.json`. The Node replay sends that entry to the real callable, so the server half runs what the iOS client sent. The request carries no `today` and carries `time_zone`, the zone of the device calendar at the Send (SR-006), from which the server derives today when it evaluates. In the replay that zone is the replay calendar's (`FormalSyncClock.calendar`, UTC, whose identifier Foundation reports as `GMT`), so the file holds no time_zone: the Swift replay checks it and leaves it out of the fixture entry. The Node replay sends the entry as it is, plus an operationId and `time_zone` `GMT` (the replay calendar's zone), with the callable's clock at noon UTC of the model day; a test there fails if it adds any other field. `FormalSyncGraphReplayTests.requestsMatchFixture` drives the shallowest Send of each entry's op in the unit pass. The Node replay fails on a server edge whose op has no entry and on an entry no server edge sends. After a re-export, rewrite the file: run `FormalSyncGraphReplayTests` with `TEST_RUNNER_FORMAL_SYNC_RECORD_DIR` set to the absolute path of `Fixtures/FormalSyncGraph`.
- **Not replayed.** The guideSubscriptions listener and `TodoGenerationListenerState` (they stay on Firestore), Rules, and the app's scenePhase drain (GoOnline calls `scheduleDrain`).
- **Plan** (`FormalSyncGraphPlan`). Every edge is compared in full: no model abstraction is excused. Two were, until S2b (2026-11-25) changed the model to match the code. A drain pass now ends in the step where its last listed op returns, or in the load that lists nothing (`PassDone`, `EndPass`), as `drainOperations` does with no suspension (was DRAIN-END). `sched` counts the launches not yet started, because `drainLauncher` starts one drain per `scheduleDrain` call; a second `DrainStart` while a pass runs sets the pending key (was SCHED-MERGE). The rule machinery stays for a future abstraction: a rule edge would be driven and may differ only in its rule's fields, only on the device that takes the step, and `Fixtures/FormalSyncGraph/rule-census.json` (empty now) would pin per shard how many rule edges match the model and how many differ. Each edge is reached by the shortest path from the initial state; edges from states no path reaches exist only in the model and are counted (none today).
- **Tiers.** `FORMAL_SYNC_GRAPH_REPLAY` in the test runner's environment (xcodebuild: `TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY`): unset runs every 256th shard (the unit pass); `sample` runs every 64th shard and every 4th of ShiftOnly at the offset `FORMAL_SYNC_REPLAY_SEED` picks (FNV-1a of the seed and the graph, modulo the stride; offset 0 with no seed, and a seed without `sample` fails). It is the gate's replay row (`scripts/build/replay-suites.txt`, lead call 2026-11-24, seeded 2026-11-26): the row passes the run's input digest as the seed, so a tree with other inputs samples other shards, and `SYNC-GRAPH-SWIFT-SAMPLE` prints the seed, the offsets and the shards it ran. The unit pass skips the type. `1` runs every shard; `scripts/verify/sync-replay-full.sh` splits it into parts over the simulators of one Mac, one log per part headed by its command, head and exit, and resumes at the parts without a pass (a night on the iMac). Any other value, a malformed `FORMAL_SYNC_REPLAY_PART`, a part without `1`, or a `FORMAL_SYNC_REPLAY_ONLY` that selects no shard fails every shard. A shard that drives no edge fails. `local-build.sh` does not forward these variables, so set the `TEST_RUNNER_` form when you call `xcodebuild-test.sh`.
- **Full run across machines.** `FORMAL_SYNC_GRAPH_REPLAY=1` with `FORMAL_SYNC_REPLAY_PART=k/n` runs the shards whose place in the shard list is k-1 modulo n, so n machines (or n simulators) each run one part. For example, on two machines: `TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=1 TEST_RUNNER_FORMAL_SYNC_REPLAY_PART=1/2 scripts/build/xcodebuild-test.sh test ... -only-testing:ParentodoTests/FormalSyncGraphReplayTests` on one and `PART=2/2` on the other. Each shard prints `SYNC-GRAPH-SWIFT <shard> edges steps failing seconds`.

Measured on the M4 (16 GB, arm64 simulator), 2026-11-25, after S2b, one test process, other lanes building beside it and a merge gate running for part of the time. The 8-core Mac figures (2026-11-23, before S2b) were about twice these.

| Tier | Shards | Edges | Steps | Suite s on the M4 |
|---|---|---|---|---|
| unit (every 256th) | 29 | 6,083 | 135,777 | 149 |
| sample (every 64th, every 4th ShiftOnly) | 120 | 25,787 | 567,089 | 476 |
| full | 6,564 | 1,320,416 | about 31.5M (extrapolated) | about 22,200 (6.2 h, extrapolated) |

One run per tier, so no spread is known. The full row is extrapolated from the per-shard seconds of the sample run: ShiftOnly 5.3, ToggleOnly 3.7, ScopeChange 4.1, MissedShift 2.5, Reorder 6.2; its steps from the sample's steps per edge. Every shard of ShiftOnly ran (403 s), and ToggleOnly shards 641, 1300, 1950 and 2600 of 2600 ran. Every edge that ran in any tier matched the model: failing 0.

## Model notes

- `DrainPick` follows `drainOperations`: it loads the queued ops once per pass of the repeat loop and sends each listed op in id order, even one whose state changed after the load. That path is a codetoday N7 failure in ToggleOnly. The pass ends in the step where the last listed op returns (the Ack or DrainFail that confirms it) or where a load lists nothing; with the pending key set (`again`) that step starts the next pass.
- `sched` counts drain launches: `UserToggle`, `GoOnline` and a QD `UserShift` add one, `DrainStart` takes one, a `Restart` leaves one (the app's launch drain).
- One window per Todo is its start day; one revision label per server write; one global today.
- The model changes nothing in the code. Q-S1 and Q-S2 (design section 15) take their defaults.
