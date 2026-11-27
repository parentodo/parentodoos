---------------------------- MODULE SyncScheduler ----------------------------
\* M-SYNC: Todo persistence and sync between devices and the server.
\* Design: lane design-msync-v2 (2026-11-23). FIX = {"Q09"} is the protocol the code runs today
\* (codetoday; Q09 landed in SR-083, 12a82b16 and d2f05fd5); each FIX element switches on one decided rule
\* (design section 1). The decided cfgs set FIX = FixNames.
\*
\* Code this model describes (cites at a32a7e2c, TodoRepositoryClientLifecycle.swift with its staged line
\* wrap; the M-SYNC seams S1 to S4 moved code, not behavior):
\*   functions/src/chain-shift.js commitChainShift (:114-222); the past floor is the server's civil today at
\*     evaluation in the request's time zone (client-civil-today.js shiftCivilToday, Q-03): the one global today
\*   functions/src/lifecycle-shift.js selectShiftScope (:108-131), planChainShiftCommit (:161-305)
\*   functions/src/todo-lifecycle.js hardDeleteExpiredTodo: the PurgeOnly scenario's callable
\*   TodoRepositoryLifecycle.swift enqueueAndReplay (:78-94): enqueue, then replay directly
\*   TodoMutationQueueRepository.swift drainOperations (:137-163), replay (:172-179), ack (:242-283)
\*   TodoRepositoryOperationTransactions.swift ack transaction and operationAcknowledgementDecision
\*     (:266-305): a missing doc is a no-op
\*   TodoMutationOperationFailure.swift FailTxn and operationFailureDecision (:5-95): drain only,
\*     same missing-doc no-op
\*   TodoOperationDrainState.swift begin/finish/retry (:5-44)
\*   TodoRepository.swift toggleTodoStatus (:132-159): enqueue, then scheduleDrain (:39-47) spawns a drain
\*   TodoRepositoryClientLifecycle.swift transitionFields (:224-259): status gate only
\*   FirestoreTodoSyncStorage.swift (TodoSyncStorage.swift): op doc write, the cached queue the drain
\*     loads, the transaction runner, the Todo and ops listeners
\*   TodoMutationOperationCodec.swift operationPrecedes (:104-109): the drain's (createdAt, id) order
\*   FamilyDataStoreMutationOwnership.swift lineage (:39-123), FamilyDataStore.swift didSet (:95-96)
\*   FamilyDataStoreScheduleShift.swift persistChainShift / applyCommitted (:190-251)
\*   FamilyDataStore+TodoToggle.swift (:15-115): the toggle lineage finishes at enqueue
\*   FamilyDataStore+Listeners.swift (:52-145): two listeners, a silent first ops snapshot
\*
\* Abstractions (design section 3.1): one subscription and subject, Todos t1..t3 (t1, t2 in the
\* smaller split cfgs); a window is its start day (end = start); a revision is a fresh label from a
\* global counter, one label per server write; one global today. Op ids are 1, 2, ... in creation
\* order, so (createdAt, id) order is id order.
EXTENDS Integers, FiniteSets, Sequences, TLC

CONSTANTS Scenario,      \* names a row of the scenario table below
          FIX,           \* subset of FixNames switched on: {"Q09"} = the code today
          MaxLoss,       \* responses lost after the server step
          MaxAckFail,    \* ack transactions that fail
          MaxRestart,    \* app kills (process dies and relaunches)
          MaxDay,        \* times today advances
          MaxRewrite,    \* other server writers moving a window (anchor recalculation, guide upgrade)
          MaxDeactivate, \* times a parent becomes inactive
          MaxRejoin,     \* times a parent who left joins the same family again, as a new Member
          MaxOtherDenial, \* times an ACTIVE parent's shift callable or status write is refused permission-denied for another
                         \* reason (actor_member_mismatch, or a Rules denial; reviews r1 of sync-d-d7, sync-d7 r2 F1)
          MaxOffline     \* GoOffline steps in total (a StartOffline device needs none)

\* The decided rules this model switches (design 1.2). Not modelled in this round: QB (SY-04, the
\* status_changed_at token) and the base-op half of QF (LC-S4). No script here reaches them: each has
\* one status writer and at most one shift.
\*   QA  SY-02/SY-03  shift receipts for every terminal outcome; the status transaction acks its op doc
\*   LC2 SY-03        a missing op doc is retryable (status, ack and fail transactions)
\*   QC  SY-05        a chain scope mismatch is scope_changed ("changed elsewhere")
\*   QD  SY-01        every send goes through the drain; the store awaits its op's result
\*   QE  SY-06        no legacy full-scope acceptance
\*   QF  SY-07        a retryable outcome keeps the optimistic rows, with no alert
\*   QG  SY-08        missed_shift_days on done successors, applied when they return to pending
\*   QH  SY-09        one report per op: store and listener share the seen ledger, which persists
\*   Q09 SY-10        a late shift refused by the past floor says "not moved, schedule in the past"
\*   LC5 SY-11        an inactive parent's refusal is permission-denied (terminal)
\*   LC5e SY-11       the device ends an op itself only when its parent can no longer write the op doc (review
\*                    sync-d-d7, r1): on the direct path when a callable's refusal is a membership reason
\*                    ("permission": not_family_member, not_active_parent), and on the drain when the Rules deny
\*                    the rejection write. It records the op in a local ledger (cacheOps "ended"), alerts once and
\*                    the drain moves on. Any other permission-denied ("permissionOther") stays on the drain path.
\*   LC6 LC-S6        mergedTodos shows this device's queued status ops over the snapshot
\*   LC5s LC5         when a parent leaves, a server trigger ends that parent's queued op docs: acknowledged when
\*                    the receipt says ok, else rejected (functions/src/departed-operations.js)
\*   LC5g LC5         a parent who left may get, not list, the op docs it wrote (firestore.rules isOwnOperation)
\*   OT  D7 r1        commitChainShift refuses a shift whose op doc is already rejected (operation_terminal), read in
\*                    the transaction that would write it; the device takes it as final, with no retry and no alert
FixNames == {"QA", "LC2", "QC", "QD", "QE", "QF", "QG", "QH", "Q09", "LC5", "LC5e", "LC6", "OT", "LC5s", "LC5g"}
\* Q03STAMP is a variant, never a fix (mutations.txt): the server judges the past on the day the client stamped
\* when it built the call, as server-q03 did at 448967ff. The decided rule (Q-03, SR-006, 2026-11-25) judges on the
\* server's own civil today at evaluation, from the device's time zone.
Variants == {"Q03STAMP"}
ASSUME FIX \subseteq FixNames \cup Variants
Fixed(x) == x \in FIX

\* TwoParents is the full scenario of design 5.1. The split scenarios each keep the part of its
\* script, the devices and the Todos that their target needs (SKILL.md, "Split cfgs"); the faults are
\* set in each cfg.
\*   ShiftOnly   d1: chain t1 +1                         (loss, ack fault, day)
\*   ToggleOnly  d2: complete t2, revert t2              (loss, ack fault)
\*   ScopeChange d1: chain t1 +1; d2: complete t2        (no faults)
\*   MissedShift t2 starts done; d1: chain t1 +1; d2: revert t2 (no faults)
\*   Reorder     t1, t2 start on one day; d1: chain t1 +1; d2: chain t2 -1, which puts t2 first, so
\*               d1's request can name every pending Todo while t1 is not first on the server (D1)
\*   CreateDenied d1: create (a Guide), complete t1; another parent may archive the create's child first (#108)
\*   PurgeOnly   t1 starts archived; d1: permanently delete t1 (the Rejoin cfgs: the parent leaves and joins again)
Todos == IF Scenario = "TwoParents" THEN {"t1", "t2", "t3"} ELSE {"t1", "t2"}
Rank == [t \in Todos |-> CASE t = "t1" -> 1 [] t = "t2" -> 2 [] OTHER -> 3]
None == "none"
EmptyFn == [c \in {} |-> 0]
NoReceipt == [out |-> None, rows |-> EmptyFn]
NoOp == [dev |-> None, kind |-> None, todo |-> None, delta |-> 0, ids |-> {}, exp |-> EmptyFn, cur |-> None]

\* ---------------------------------------------------------------------------
\* Scenarios (design section 5.1). A script entry is <<kind, todo, delta>>.
Act(k, t, dl) == [kind |-> k, todo |-> t, delta |-> dl]
Devices == CASE Scenario \in {"ShiftOnly", "CreateDenied", "PurgeOnly"} -> {"d1"}
           []   Scenario = "ToggleOnly" -> {"d2"}
           []   OTHER -> {"d1", "d2"}
Uid == CASE Scenario = "OneParentTwoDevices" -> [d \in Devices |-> "u1"]
       []   OTHER -> [d \in Devices |-> IF d = "d1" THEN "u1" ELSE "u2"]
D1Shift == << Act("chain", "t1", 1) >>
D2Toggles == << Act("complete", "t2", 0), Act("revert", "t2", 0) >>
Script == CASE Scenario = "ScopeChange" ->
                 [d \in Devices |-> IF d = "d1" THEN D1Shift ELSE << Act("complete", "t2", 0) >>]
          []   Scenario = "MissedShift" ->
                 [d \in Devices |-> IF d = "d1" THEN D1Shift ELSE << Act("revert", "t2", 0) >>]
          []   Scenario = "Reorder" ->
                 [d \in Devices |-> IF d = "d1" THEN D1Shift ELSE << Act("chain", "t2", -1) >>]
          []   Scenario = "CreateDenied" -> [d \in Devices |-> << Act("create", None, 0), Act("complete", "t1", 0) >>]
          []   Scenario \in {"TwoParents", "ShiftOnly", "ToggleOnly"} ->
                 [d \in Devices |-> IF d = "d1" THEN D1Shift ELSE D2Toggles]
          []   Scenario = "PurgeOnly" -> [d \in Devices |-> << Act("purge", "t1", 0) >>]
          []   OTHER -> [d \in Devices |-> << >>]
StartOffline == {}
\* t1 starts yesterday, so a +1 shift lands on today and is refused once a day passes.
\* Reorder: t1 starts on t2's day, and Rank puts it first.
InitStart == [t \in Todos |-> CASE t = "t1" -> IF Scenario = "Reorder" THEN 5 ELSE -1 [] t = "t2" -> 5 [] OTHER -> 10]
Today0 == 0
InitStatus == [t \in Todos |-> CASE Scenario = "MissedShift" /\ t = "t2" -> "done"
                               []   Scenario = "PurgeOnly" /\ t = "t1" -> "archived"
                               []   OTHER -> "pending"]
\* After a re-join the model is true to the code for a purge only. A shift of the old Member is refused while its op
\* doc exists (assertChainShiftRegistration, chain-shift.js) and a status write by Rules (activeParentMemberWriter);
\* ShiftEval and StatusEval do not say so.
ASSUME MaxRejoin > 0 => Scenario = "PurgeOnly"

Uids == {Uid[d] : d \in Devices}
SumLen[S \in SUBSET Devices] ==
  IF S = {} THEN 0 ELSE LET d == CHOOSE x \in S : TRUE IN Len(Script[d]) + SumLen[S \ {d}]
NOps == SumLen[Devices]
OpIds == 1..NOps
ShiftKinds == {"chain", "solo"}
StatusKinds == {"complete", "revert"}
\* A Todo create: a guideCreate op and its drain (drainGuideCreate, TodoMutationQueueRepository.swift:225-240). The
\* created Todos are not in Todos (nor is the store's projection of them): the op moves no modelled row, so its ids
\* are {} and its todo is None.
CreateKinds == {"create"}
HasCreates == \E d \in Devices : \E k \in DOMAIN Script[d] : Script[d][k].kind \in CreateKinds

VARIABLES
  srv,        \* todos/{id}: [start, status, rev, tok, missed]
  rev,        \* the revision clock: last label handed out
  today,
  active,     \* the active parent Members: a uid for the Member it starts with, Rejoined[uid] for a re-join's
  srvOps,     \* operations/{id} on the server: [st, code], st in absent/queued/acknowledged/rejected
  receipt,    \* operationReceipts/{id} (QA): NoReceipt or the first terminal result [out, rows]
  ops,        \* op records, built at the user step and never changed (NoOp before)
  nextOp,
  online, pc,
  auth,       \* FamilyDataStore.authoritativeTodos = the device's last todos snapshot (its cache)
  view,       \* FamilyDataStore.todos
  lin,        \* todoMutationOwners: per Todo a sequence of steps [prev, opt, failed, op]
  own,        \* todoMutationResultOwners: per Todo the op of the last optimistic step, or 0
  pend,       \* op-doc creates not yet on the server, FIFO (setData with no completion)
  cacheOps,   \* the device's cached op states (last snapshot plus its own acknowledged writes)
  base,       \* the next ops snapshot is the session baseline (no alerts)
  reported,   \* reportedTerminalOperationIDs (memory); with QH the persistent seen ledger
  direct,     \* the store's slot: enqueueAndReplay's direct call, or with QD the waiter on the drain
  drain,      \* [run, again, conf, loaded, list, slot]
  sched,      \* drain launches not yet started: drainLauncher starts one drain per scheduleDrain call
  retry,      \* a drain retry timer is armed
  used,       \* fault counters
  applied,    \* ghost: times the server applied op i
  appliedIds, \* ghost: the Todos the accepted step of op i moved
  told,       \* ghost: what the acting device told the user about op i, in order (a sequence)
  sent,       \* ghost: the ops that reached a send step (online or not)
  cause,      \* ghost: the true reason of op i's last refusal
  belief,     \* ghost: what a send path counted for op i: none / confirmed / rejected
  ideal,      \* ghost: where each Todo's start belongs if every accepted chain shift reached it
  subj,       \* the create's subject child is active on the server (CreateDenied only; TRUE elsewhere)
  stamp       \* ghost: per device and path, the day the client built its call (read only by Q03STAMP)

vars == <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
          own, pend, cacheOps, base, reported, direct, drain, sched, retry, used, applied,
          appliedIds, told, sent, cause, belief, ideal, subj, stamp>>

\* ---------------------------------------------------------------------------
\* Rows and chain order
VRow(r) == [start |-> r.start, status |-> r.status, rev |-> r.rev]
SrvRows == [t \in Todos |-> VRow(srv[t])]
\* sortChainCandidates: (start, sort_order) ascending.
Before(rows, a, b) == \/ rows[a].start < rows[b].start
                      \/ (rows[a].start = rows[b].start /\ Rank[a] < Rank[b])
PendingOf(rows) == {c \in Todos : rows[c].status = "pending"}
SuffixOf(rows, t) == {c \in PendingOf(rows) : c = t \/ Before(rows, t, c)}

Range(s) == {s[k] : k \in DOMAIN s}
CacheOp(d, i) == IF i \in Range(pend[d]) THEN "queued" ELSE cacheOps[d][i]
Terminal == {"acknowledged", "rejected"}
\* An op is settled when its doc is terminal, or when its device ended it (LC5e: no one may write the doc).
EndedOn(i) == ops[i].kind # None /\ cacheOps[ops[i].dev][i] = "ended"
\* An ended op counts as settled only when its actor cannot write its doc: an active actor's queued doc would stay
\* queued forever (contract: queued ops are never purged; review r1 of sync-d-d7).
Settled(i) == srvOps[i].st \in Terminal \/ (EndedOn(i) /\ Uid[ops[i].dev] \notin active)

\* A re-join by the same uid creates a new Member (acceptJoinFamily, invites.js); the Member that left stays
\* archived. Every op in the model names the Member its uid starts with (Rejoin waits for the script's end), so
\* "u \notin active" reads "the Member that wrote u's ops has left", before and after a re-join.
Rejoined == [u \in Uids |-> u \o "+"]
HasMember(u) == u \in active \/ Rejoined[u] \in active
\* A device whose parent left the family (Deactivate) and has not joined again. Rules then deny it every read under
\* the family (isFamilyMember); the server finds no family for its uid.
Gone(d) == ~HasMember(Uid[d])
\* The ack and failure transactions read the op doc first and write it only when it is queued
\* (TodoRepositoryOperationTransactions.swift:266-305, TodoMutationOperationFailure.swift:32-58). Once the op's Member
\* has left, Rules deny the write (isActiveOperationActor), so the transaction throws on a queued doc, re-joined or
\* not. For a gone device the read throws too; with LC5g the read of its own doc passes when the doc exists. On a
\* terminal doc it can read, the transaction writes nothing and returns.
OpTxnDenied(d, i) == /\ Uid[d] \notin active
                     /\ CASE srvOps[i].st = "queued" -> TRUE
                        []   srvOps[i].st \in Terminal -> Gone(d) /\ ~Fixed("LC5g")
                        []   OTHER -> Gone(d)

\* What iOS shows for a client outcome. Every other FAILED_PRECONDITION is .stale
\* (TodoLifecycleAPIErrorMapping.swift:61-68). Q09 (SR-083): the server's window_end_before_today
\* (lifecycle-shift.js:293-295) is .scheduleInPast (TodoLifecycleAPIErrorMapping.swift:16-22); the drain stores it
\* as last_error_code schedule_in_past (TodoMutationOperationFailure.swift:88, TodoMutationOperation.swift:27), and
\* the direct path and the listener both show ErrorText.lifecycleScheduleInPast (TodoLifecycleAPIClientRepository.swift:95-96,
\* FamilyDataStoreActor.swift:251-258). The model calls that outcome and op code "past".
\* QueuedForRetry has its own text. "scope" (QC) and "past" (Q09) are the decided codes; "notSynced" (LC2) is retryable.
OutMsg(o) == CASE o \in {"stale", "scope"} -> "changed" [] o = "invalid" -> "generic"
             []   o \in {"permission", "permissionOther"} -> "notAllowed" [] o = "past" -> "past"
             []   OTHER -> "retry"
OutCode(o) == CASE o = "internal" -> "server" [] o = "permissionOther" -> "permission" [] OTHER -> o
Retryable(o) == o \in {"network", "internal", "notSynced"}
\* SY-12: the message each true cause should get.
CauseMsg == [concurrentEdit |-> "changed", scopeChanged |-> "changed", notPending |-> "changed",
             token |-> "changed", pastFloor |-> "past", inactive |-> "notAllowed", memberMismatch |-> "notAllowed"]

\* ---------------------------------------------------------------------------
\* The store's lineage, written as functions over one device's [view, lin, own].
St(d) == [view |-> view[d], lin |-> lin[d], own |-> own[d]]

ApplyOpt(S, t, row, i) ==
  [S EXCEPT !.lin[t] = Append(@, [prev |-> S.view[t], opt |-> row, failed |-> FALSE, op |-> i]),
            !.view[t] = row, !.own[t] = i]

StepIdx(L, i) == {k \in DOMAIN L : L[k].op = i}

\* finishTodoMutation: a finished step is the rollback boundary for every older step.
Finish(S, t, i) ==
  LET L == S.lin[t] IN
  [S EXCEPT !.lin[t] = IF StepIdx(L, i) = {} THEN L
                       ELSE SubSeq(L, (CHOOSE k \in StepIdx(L, i) : TRUE) + 1, Len(L)),
            !.own[t] = IF @ = i THEN 0 ELSE @]

\* Trailing failed steps are popped; the row returns to the previous of the last one popped.
RECURSIVE PopFailed(_, _)
PopFailed(L, prev) == IF Len(L) > 0 /\ L[Len(L)].failed
                      THEN PopFailed(SubSeq(L, 1, Len(L) - 1), L[Len(L)].prev)
                      ELSE [lin |-> L, prev |-> prev]

\* rollbackTodoMutation: only while the row still shows the newest optimistic step.
Rollback(S, t, i) ==
  LET L == S.lin[t] IN
  IF StepIdx(L, i) = {} \/ S.view[t] # L[Len(L)].opt THEN S
  ELSE LET k == CHOOSE x \in StepIdx(L, i) : TRUE
           P == PopFailed([L EXCEPT ![k].failed = TRUE], S.view[t])
       IN [S EXCEPT !.lin[t] = P.lin, !.view[t] = P.prev]

\* failTodoMutation: roll back, and alert only when this op still owns the result.
FailOne(S, t, i) ==
  LET S1 == Rollback(S, t, i) IN [S1 EXCEPT !.own[t] = IF @ = i THEN 0 ELSE @]
OwnsAny(S, ts, i) == \E t \in ts : S.own[t] = i
RECURSIVE FailAll(_, _, _)
FailAll(S, ts, i) == IF ts = {} THEN S
                     ELSE LET t == CHOOSE x \in ts : TRUE IN FailAll(FailOne(S, t, i), ts \ {t}, i)

\* refreshTodos = mergedTodos (no queued status ops today) + reapply, then todos.didSet drops
\* the lineage of every row that changed.
Reapplied(S, a) ==
  [t \in Todos |-> LET L == S.lin[t]
                       nf == {k \in DOMAIN L : ~L[k].failed}
                   IN IF nf = {} THEN a[t]
                      ELSE LET s == L[CHOOSE k \in nf : \A m \in nf : m <= k]
                           IN IF a[t] = s.prev THEN s.opt ELSE a[t]]
Refresh(S, a) ==
  LET m == Reapplied(S, a) IN
  [view |-> m, own |-> S.own,
   lin |-> [t \in Todos |-> IF m[t] # S.view[t] THEN << >> ELSE S.lin[t]]]

\* applyCommitted (FamilyDataStoreScheduleShift.swift:236-251): rows for exactly the requested
\* ids, else lastError and rollback. A row is replaced only while it shows the token's
\* optimistic or previous row.
RECURSIVE Commit(_, _, _, _)
Commit(S, ts, i, slot) ==
  IF ts = {} THEN S
  ELSE LET t == CHOOSE x \in ts : TRUE
           L == S.lin[t]
           owns == S.own[t] = i
           last == Len(L) > 0 /\ L[Len(L)].op = i
           ok == owns /\ ((last /\ S.view[t] = slot.tok[t].opt) \/ S.view[t] = slot.tok[t].prev)
           S1 == Finish(S, t, i)
           S2 == IF ok THEN [S1 EXCEPT !.view[t] = slot.rows[t],
                                       !.lin[t] = IF slot.rows[t] # S.view[t] THEN << >> ELSE @]
                 ELSE S
       IN Commit(S2, ts \ {t}, i, slot)
RECURSIVE FinishAll(_, _, _)
FinishAll(S, ts, i) == IF ts = {} THEN S
                       ELSE LET t == CHOOSE x \in ts : TRUE IN FinishAll(Finish(S, t, i), ts \ {t}, i)

SetSt(d, S) == /\ view' = [view EXCEPT ![d] = S.view]
               /\ lin' = [lin EXCEPT ![d] = S.lin]
               /\ own' = [own EXCEPT ![d] = S.own]
Tell(i, m) == [told EXCEPT ![i] = Append(@, m)]

\* ---------------------------------------------------------------------------
NoSlot == [op |-> 0, ph |-> None, out |-> None, rows |-> EmptyFn, ack |-> None, tok |-> EmptyFn]
Has(s) == s.ph # None
\* conf, loaded and list mean nothing while the drain is not running; they are reset then, so that
\* equal drains are one state.
Idle == [run |-> FALSE, again |-> FALSE, conf |-> {}, loaded |-> FALSE, list |-> {}, slot |-> NoSlot]

Init ==
  /\ srv = [t \in Todos |-> [start |-> InitStart[t], status |-> InitStatus[t], rev |-> 0,
                             tok |-> 0, missed |-> 0]]
  /\ rev = 0
  /\ today = Today0
  /\ active = Uids
  /\ srvOps = [i \in OpIds |-> [st |-> "absent", code |-> ""]]
  /\ receipt = [i \in OpIds |-> NoReceipt]
  /\ ops = [i \in OpIds |-> NoOp]
  /\ nextOp = 1
  /\ online = [d \in Devices |-> d \notin StartOffline]
  /\ pc = [d \in Devices |-> 1]
  /\ auth = [d \in Devices |-> SrvRows]
  /\ view = [d \in Devices |-> SrvRows]
  /\ lin = [d \in Devices |-> [t \in Todos |-> << >>]]
  /\ own = [d \in Devices |-> [t \in Todos |-> 0]]
  /\ pend = [d \in Devices |-> << >>]
  /\ cacheOps = [d \in Devices |-> [i \in OpIds |-> "absent"]]
  /\ base = [d \in Devices |-> FALSE]
  /\ reported = [d \in Devices |-> {}]
  /\ direct = [d \in Devices |-> NoSlot]
  /\ drain = [d \in Devices |-> Idle]
  \* The launch drain (ParentodoApp.swift:313) and the first ops snapshot ran before the script, on an
  \* empty queue; a Restart schedules both again.
  /\ sched = [d \in Devices |-> 0]
  /\ retry = [d \in Devices |-> FALSE]
  /\ used = [loss |-> 0, ackFail |-> 0, restart |-> 0, day |-> 0, rewrite |-> 0, deact |-> 0, offline |-> 0, deny |-> 0]
  /\ applied = [i \in OpIds |-> 0]
  /\ appliedIds = [i \in OpIds |-> {}]
  /\ told = [i \in OpIds |-> << >>]
  /\ sent = {}
  /\ cause = [i \in OpIds |-> None]
  /\ belief = [i \in OpIds |-> None]
  /\ ideal = InitStart
  /\ subj = TRUE
  /\ stamp = [d \in Devices |-> [p \in {"direct", "drain"} |-> Today0]]

Ghosts == <<applied, appliedIds, told, sent, cause, belief, ideal, stamp>>

\* ---------------------------------------------------------------------------
\* User actions
Cur(d) == Script[d][pc[d]]
HasStep(d) == pc[d] <= Len(Script[d])

\* applyShiftWithChain / applyShiftSolo: scope from the view; the client past check refuses
\* in the UI with no op (ScheduleEditViewModel+Feasibility.swift:31-38). Code today: enqueueAndReplay
\* sends at once on the direct path. QD: enqueue, schedule the drain, and await the op's result.
UserShift(d) ==
  /\ HasStep(d) /\ Cur(d).kind \in ShiftKinds
  /\ LET a == Cur(d)
         t == a.todo
         ids == IF a.kind = "chain" THEN SuffixOf(view[d], t) ELSE {t}
         i == nextOp
     IN IF view[d][t].status # "pending" \/ \E c \in ids : view[d][c].start + a.delta < today
        THEN /\ pc' = [pc EXCEPT ![d] = @ + 1]
             /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, auth,
                            view, lin, own, pend, cacheOps, base, reported, direct, drain, sched,
                            retry, used, Ghosts>>
        ELSE LET op == [dev |-> d, kind |-> a.kind, todo |-> t, delta |-> a.delta, ids |-> ids,
                        exp |-> [c \in ids |-> view[d][c].rev], cur |-> "pending"]
                 RECURSIVE Opt(_, _)
                 Opt(S, ts) == IF ts = {} THEN S
                               ELSE LET c == CHOOSE x \in ts : TRUE
                                    IN Opt(ApplyOpt(S, c, [S.view[c] EXCEPT !.start = @ + a.delta], i), ts \ {c})
                 S1 == Opt(St(d), ids)
             IN /\ ops' = [ops EXCEPT ![i] = op]
                /\ nextOp' = nextOp + 1
                /\ pc' = [pc EXCEPT ![d] = @ + 1]
                /\ pend' = [pend EXCEPT ![d] = Append(@, i)]
                /\ SetSt(d, S1)
                /\ direct' = [direct EXCEPT ![d] = [op |-> i, ph |-> IF Fixed("QD") THEN "wait" ELSE "call",
                                                   out |-> None, rows |-> EmptyFn, ack |-> None,
                                                   tok |-> [c \in ids |-> [prev |-> view[d][c], opt |-> S1.view[c]]]]]
                /\ sched' = IF Fixed("QD") THEN [sched EXCEPT ![d] = @ + 1] ELSE sched
                /\ stamp' = IF Fixed("Q03STAMP") /\ ~Fixed("QD") THEN [stamp EXCEPT ![d].direct = today] ELSE stamp
                /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, online, auth, cacheOps, base,
                               reported, drain, retry, used, applied, appliedIds, told, sent, cause, belief,
                               ideal>>

\* toggleTodo: optimistic step, enqueue, spawn a drain; the lineage finishes when the enqueue
\* returns, and the user saw no error.
UserToggle(d) ==
  /\ HasStep(d) /\ Cur(d).kind \in StatusKinds
  /\ LET a == Cur(d)
         t == a.todo
         from == IF a.kind = "complete" THEN "pending" ELSE "done"
         to == IF a.kind = "complete" THEN "done" ELSE "pending"
         i == nextOp
     IN IF view[d][t].status # from
        THEN /\ pc' = [pc EXCEPT ![d] = @ + 1]
             /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, auth,
                            view, lin, own, pend, cacheOps, base, reported, direct, drain, sched,
                            retry, used, Ghosts>>
        ELSE /\ ops' = [ops EXCEPT ![i] = [dev |-> d, kind |-> a.kind, todo |-> t, delta |-> 0,
                                          ids |-> {t}, exp |-> [c \in {t} |-> auth[d][t].rev], cur |-> from]]
             /\ nextOp' = nextOp + 1
             /\ pc' = [pc EXCEPT ![d] = @ + 1]
             /\ pend' = [pend EXCEPT ![d] = Append(@, i)]
             /\ SetSt(d, Finish(ApplyOpt(St(d), t, [view[d][t] EXCEPT !.status = to], i), t, i))
             /\ told' = Tell(i, "ok")
             /\ sched' = [sched EXCEPT ![d] = @ + 1]
             /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, online, auth, cacheOps, base,
                            reported, direct, drain, retry, used, applied, appliedIds, sent, cause,
                            belief, ideal, stamp>>

\* queueGuideCreate: write the op doc, then scheduleDrain (TodoMutationQueueRepository.swift:121-122); the store
\* awaits only that, so the user saw no error (createCustomTodos the same: TodoRepositoryCustomTodoCreation.swift:42-43).
UserCreate(d) ==
  /\ HasStep(d) /\ Cur(d).kind \in CreateKinds
  /\ LET i == nextOp IN
     /\ ops' = [ops EXCEPT ![i] = [dev |-> d, kind |-> Cur(d).kind, todo |-> None, delta |-> 0, ids |-> {},
                                   exp |-> EmptyFn, cur |-> None]]
     /\ nextOp' = nextOp + 1
     /\ pc' = [pc EXCEPT ![d] = @ + 1]
     /\ pend' = [pend EXCEPT ![d] = Append(@, i)]
     /\ told' = Tell(i, "ok")
     /\ sched' = [sched EXCEPT ![d] = @ + 1]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, online, auth, view, lin, own, cacheOps, base,
                 reported, direct, drain, retry, used, applied, appliedIds, sent, cause, belief, ideal, stamp>>

\* permanentlyDeleteTodo (TodoRepositoryLifecycle.swift, submitTodoLifecycleOperation): the Todo lifecycle op the app
\* still sends to a callable, hardDeleteExpiredTodo. Archive, restore and delete run as client transactions
\* (TodoRepositoryClientLifecycle.swift, clientLifecycleRequest). It goes out like a shift: enqueueAndReplay sends at
\* once on the direct path (QD: through the drain), with the cached revision. The store's side is the shift's
\* (StoreResult), which is an approximation: no cfg checks what the device reports for a purge.
UserPurge(d) ==
  /\ HasStep(d) /\ Cur(d).kind = "purge"
  /\ LET t == Cur(d).todo
         i == nextOp
         first == IF Fixed("QD") THEN "wait" ELSE "call"
     IN IF view[d][t].status # "archived"
        THEN /\ pc' = [pc EXCEPT ![d] = @ + 1]
             /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, auth,
                            view, lin, own, pend, cacheOps, base, reported, direct, drain, sched,
                            retry, used, Ghosts>>
        ELSE LET S1 == ApplyOpt(St(d), t, [view[d][t] EXCEPT !.status = "purged"], i)
             IN /\ ops' = [ops EXCEPT ![i] = [dev |-> d, kind |-> "purge", todo |-> t, delta |-> 0, ids |-> {t},
                                             exp |-> [c \in {t} |-> auth[d][t].rev], cur |-> "archived"]]
                /\ nextOp' = nextOp + 1
                /\ pc' = [pc EXCEPT ![d] = @ + 1]
                /\ pend' = [pend EXCEPT ![d] = Append(@, i)]
                /\ SetSt(d, S1)
                /\ direct' = [direct EXCEPT ![d] = [op |-> i, ph |-> first, out |-> None, rows |-> EmptyFn, ack |-> None,
                                                   tok |-> [c \in {t} |-> [prev |-> view[d][c], opt |-> S1.view[c]]]]]
                /\ sched' = IF Fixed("QD") THEN [sched EXCEPT ![d] = @ + 1] ELSE sched
                /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, online, auth, cacheOps, base,
                               reported, drain, retry, used, Ghosts>>

\* ---------------------------------------------------------------------------
\* Op-doc write pipeline (assumption A1: in order, one device). Rules refuse the create once the op's Member has left
\* (validOperationCreate): the pending write is dropped, and no doc exists on the server or in the cache.
SyncOpWrite(d) ==
  /\ online[d] /\ pend[d] # << >>
  /\ LET i == Head(pend[d]) IN
     /\ srvOps' = [srvOps EXCEPT ![i] = IF @.st = "absent" /\ Uid[d] \in active THEN [st |-> "queued", code |-> ""] ELSE @]
     /\ cacheOps' = [cacheOps EXCEPT ![d][i] = IF @ = "absent" /\ Uid[d] \in active THEN "queued" ELSE @]
     /\ pend' = [pend EXCEPT ![d] = Tail(@)]
  /\ UNCHANGED <<subj, srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 base, reported, direct, drain, sched, retry, used, Ghosts>>

\* ---------------------------------------------------------------------------
\* Drain control (TodoOperationDrainState.swift, drainOperations)
BeginDrain(dr) == IF dr.run THEN [dr EXCEPT !.again = TRUE]
                  ELSE [dr EXCEPT !.run = TRUE, !.conf = {}, !.loaded = FALSE, !.list = {}]

\* One launched drainOperations call starts: a second one while a pass runs only sets the pending key.
DrainStart(d) ==
  /\ sched[d] > 0
  /\ sched' = [sched EXCEPT ![d] = @ - 1]
  /\ retry' = [retry EXCEPT ![d] = FALSE]   \* beginOperationDrain cancels an armed retry
  /\ drain' = [drain EXCEPT ![d] = BeginDrain(@)]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, used, Ghosts>>

RetryFires(d) ==
  /\ retry[d]
  /\ retry' = [retry EXCEPT ![d] = FALSE]
  /\ drain' = [drain EXCEPT ![d] = BeginDrain(@)]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, sched, used, Ghosts>>

\* loadOperations: the queued ops of this uid in the cache, read once per pass of the repeat loop. LC5e: the loop's
\* where clause skips an op in the ledger in the same run as the load, also while its op doc is a pending write.
DrainCandidates(d) ==
  {i \in OpIds : ops[i].kind # None /\ CacheOp(d, i) = "queued" /\ Uid[ops[i].dev] = Uid[d]
                 /\ i \notin drain[d].conf /\ ~EndedOn(i)}

\* The end of a pass, in the same step as the code reaches it with no suspension: after the last
\* listed op returns, or after a load that lists nothing. Another pass when a drain was asked for
\* meanwhile (consumePendingOperationDrain), else finish (finishOperationDrain).
PassDone(dr) == dr.loaded /\ dr.list \ dr.conf = {}
EndPass(dr) == IF dr.again THEN [dr EXCEPT !.again = FALSE, !.loaded = FALSE, !.list = {}] ELSE Idle
AfterStep(dr) == IF PassDone(dr) THEN EndPass(dr) ELSE dr

\* One step of the loop: load the list once per pass, then send each listed op in (createdAt, id)
\* order, skipping the ids confirmed in this drain. A listed op is sent even if its state changed after
\* the load (the loop filters on the loaded state).
DrainPick(d) ==
  /\ drain[d].run /\ ~Has(drain[d].slot)
  /\ LET dr == drain[d]
         L == dr.list \ dr.conf
     IN drain' = [drain EXCEPT ![d] =
          CASE ~dr.loaded -> AfterStep([dr EXCEPT !.loaded = TRUE, !.list = DrainCandidates(d)])
          []   L # {} -> LET m == CHOOSE i \in L : \A j \in L : i <= j
                         IN [dr EXCEPT !.list = @ \ {m}, !.slot = [NoSlot EXCEPT !.op = m, !.ph = "call"]]
          []   OTHER -> EndPass(dr)]
  /\ stamp' = IF Fixed("Q03STAMP") /\ drain[d].loaded /\ drain[d].list \ drain[d].conf # {}
              THEN [stamp EXCEPT ![d].drain = today] ELSE stamp
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, sched, retry, used, applied, appliedIds, told,
                 sent, cause, belief, ideal>>

\* QD: the store's waiter on the drain (design plan step 18).
Waiting(d) == Fixed("QD") /\ direct[d].ph = "wait"

\* The drain stops at an op that did not finish: the pending key stays and finish arms a retry.
\* QD: a waiting store gets QueuedForRetry.
DrainStop(d) ==
  /\ drain' = [drain EXCEPT ![d] = [Idle EXCEPT !.again = TRUE]]
  /\ retry' = [retry EXCEPT ![d] = TRUE]
  /\ direct' = IF Waiting(d) THEN [direct EXCEPT ![d].ph = "store", ![d].out = "network"] ELSE direct
\* LC5e: the code reads the ledger for the next listed op as the previous one returns, so an op the direct path ended
\* while this one was in flight is skipped; one already picked is sent (review: Swift Deactivate replay).
DrainNext(d, i, s) ==
  /\ drain' = [drain EXCEPT ![d] = AfterStep([@ EXCEPT !.conf = @ \cup {i}, !.slot = NoSlot,
                                                     !.list = {j \in @ : ~EndedOn(j)}])]
  /\ UNCHANGED retry
  /\ direct' = IF Waiting(d) /\ direct[d].op = i
               THEN [direct EXCEPT ![d].ph = "store", ![d].out = s.out, ![d].rows = s.rows] ELSE direct

\* ---------------------------------------------------------------------------
\* The server step and the client transaction, on either slot.
Slot(d, p) == IF p = "direct" THEN direct[d] ELSE drain[d].slot
SetSlot(d, p, s) ==
  IF p = "direct" THEN /\ direct' = [direct EXCEPT ![d] = s] /\ UNCHANGED drain
  ELSE /\ drain' = [drain EXCEPT ![d].slot = s] /\ UNCHANGED direct

\* commitChainShift + selectShiftScope + planChainShiftCommit (scopedRevisions).
\* The day the server judges the past on: its own civil today when it evaluates the request, which it derives
\* from the device's time zone (Q-03, SR-006; functions/src/client-civil-today.js shiftCivilToday).
JudgeDay(d, p) == IF Fixed("Q03STAMP") THEN stamp[d][p] ELSE today

ShiftEval(i, day) ==
  LET o == ops[i]
      t == o.todo
      cand == PendingOf(SrvRows)
      suffix == SuffixOf(SrvRows, t)
      scope == IF o.kind = "chain" THEN suffix ELSE {t}
      \* Code today: legacyFullScope also accepts the ids of every pending candidate (QE removes it).
      scopeOk == IF o.kind = "chain" THEN o.ids = suffix \/ (~Fixed("QE") /\ o.ids = cand) ELSE o.ids = {t}
      staleCause == IF applied[i] > 0 THEN "ownCommit" ELSE "concurrentEdit"
  IN CASE Uid[o.dev] \notin active ->
            [out |-> IF Fixed("LC5") THEN "permission" ELSE "internal", cause |-> "inactive", scope |-> {}]
     []   srv[t].status # "pending" ->
            [out |-> "stale", cause |-> IF applied[i] > 0 THEN "ownCommit" ELSE "notPending", scope |-> {}]
     []   ~scopeOk -> [out |-> IF Fixed("QC") THEN "scope" ELSE "invalid", cause |-> "scopeChanged", scope |-> {}]
     []   \E c \in scope : srv[c].rev # o.exp[c] -> [out |-> "stale", cause |-> staleCause, scope |-> {}]
     []   \E c \in scope : srv[c].start + o.delta < day ->
            [out |-> IF Fixed("Q09") THEN "past" ELSE "stale", cause |-> "pastFloor", scope |-> {}]
     []   OTHER -> [out |-> "ok", cause |-> None, scope |-> scope]

\* clientLifecycleMutation: a status gate only (transitionFields). Rules refuse an inactive parent.
StatusEval(i) ==
  LET o == ops[i] IN
  CASE Uid[o.dev] \notin active -> [out |-> "permission", cause |-> "inactive", scope |-> {}]
  []   srv[o.todo].status # o.cur ->
         [out |-> "stale", cause |-> IF applied[i] > 0 THEN "ownCommit" ELSE "notPending", scope |-> {}]
  []   OTHER -> [out |-> "ok", cause |-> None, scope |-> {o.todo}]

\* The guideCreate transaction on a queued op doc (applyGuideOperationTransaction,
\* TodoRepositoryGuidesOperation+Feature.swift:35): it writes the Guide's Todos and acks the doc. Rules refuse the
\* Todo writes once the subject child is not active (validGuideTodoCreate, activeChildMember: firestore.rules:611).
\* The transaction throws the raw Firestore error and operationErrorCode maps every error that is not a
\* TodoLifecycleAPIError to .network (TodoMutationOperationFailure.swift:81-82), so the op stays queued and every drain
\* retries it (#108). The owner keeps this on 2026-11-26 (a terminal refusal would lose the Todo): no FIX switch, so
\* the decided cfgs keep it too, and N1 there excuses it (QueueDrainsBut108).
CreateEval(i) == IF subj THEN [out |-> "ok", cause |-> None, scope |-> {}]
                 ELSE [out |-> "network", cause |-> "rulesDenied", scope |-> {}]

\* hardDeleteExpiredTodo (todo-lifecycle.js): lifecycleHandler resolves the caller's current Member (resolveAuthContext,
\* index-shared.js), so a re-joined uid passes; then the Todo must be the archived one the device saw. It never reads
\* operations/{id}. A not_family_member refusal is unmapped (lifecycleError), so it is internal as the shift's is.
PurgeEval(i) ==
  LET o == ops[i]
      t == o.todo
  IN CASE Gone(o.dev) ->
            [out |-> IF Fixed("LC5") THEN "permission" ELSE "internal", cause |-> "inactive", scope |-> {}]
     []   srv[t].status # "archived" \/ srv[t].rev # o.exp[t] -> [out |-> "stale", cause |-> "concurrentEdit", scope |-> {}]
     []   OTHER -> [out |-> "ok", cause |-> None, scope |-> {t}]

\* Done Todos after the target in the all-status chain order owe an accepted chain shift (SY-08).
Owing(i) == LET o == ops[i] IN
  IF o.kind # "chain" THEN {}
  ELSE {c \in Todos : srv[c].status # "pending" /\ Before(SrvRows, o.todo, c)}

\* One send. QA: a shift with a receipt returns the stored result and evaluates nothing; a terminal
\* outcome writes the receipt in the same transaction. A status transaction reads its op doc first:
\* terminal returns that state, missing is op_not_synced (LC2), queued evaluates and acks in the same
\* transaction. A purge answers its success receipt without evaluating (code today, after the membership check);
\* with QA it reads its op doc as well and answers a terminal one's state, as LC-S1 asks of every lifecycle callable.
\* A permission-denied to an ACTIVE parent for a reason that is not membership, sent online. The reply is a terminal
\* refusal that is not .membershipEnded (TodoRepositoryClientLifecycleError.swift:57-60 maps Firestore code 7 to
\* .permissionDenied; only a callable's membership reason makes .membershipEnded, TodoLifecycleAPIErrorMapping.swift:65), so
\* the device does not end the op (LC5e); the drain rejects it. Two shapes:
\*  - a shift (the callable) with no stored receipt (chain-shift.js:140): actor_member_mismatch;
\*  - a status op (client transaction, TodoRepositoryClientLifecycle.swift:99-115) whose write the Rules deny (r1 shape:
\*    the clock band of an archive; review sync-d7 r2, F1). The block reads the Todo and throws on a state-gate miss BEFORE
\*    it writes (TodoRepositoryClientLifecycleError.swift:57-58), so a denial needs srv[todo].status = cur (StatusEval
\*    would answer ok). Code today the block never reads the op doc, so nothing else guards it. With QA it reads the op
\*    doc first and returns on a terminal one (stDone), and on a missing one with LC2 (stMissing), without a write: no
\*    write, no Rules denial. Hence the "no terminal op doc" guard. The denied write is the Todo update and the op-doc
\*    ack together (one transaction), so srv, rev, srvOps and receipt stay as they were.
\* Creates and purges are not widened.
StatusWrites(i) ==
  /\ srv[ops[i].todo].status = ops[i].cur
  /\ ~(Fixed("QA") /\ (srvOps[i].st \in Terminal \/ (Fixed("LC2") /\ srvOps[i].st = "absent")))
DenyChoice(d, p) ==
  LET i == Slot(d, p).op
      kind == ops[i].kind
  IN IF online[d] /\ Uid[d] \in active /\ used.deny < MaxOtherDenial
        /\ \/ kind \in ShiftKinds /\ ~(Fixed("QA") /\ receipt[i] # NoReceipt)
           \/ kind \in StatusKinds /\ StatusWrites(i)
     THEN BOOLEAN ELSE {FALSE}
OtherDenial == [out |-> "permissionOther", cause |-> "memberMismatch", scope |-> {}]

Send(d, p) ==
  /\ Has(Slot(d, p)) /\ Slot(d, p).ph = "call"
  /\ sent' = sent \cup {Slot(d, p).op}
  /\ \E deny \in DenyChoice(d, p) :
     LET s == Slot(d, p)
         i == s.op
         o == ops[i]
         isShift == o.kind \in ShiftKinds
         isStatus == o.kind \in StatusKinds
         isCreate == o.kind \in CreateKinds
         isPurge == o.kind = "purge"
         doc == srvOps[i].st
         \* Code today has no shift receipt and refuses a gone actor first (chain-shift.js:128-145). QA as decided reads
         \* the receipt first (design-qa-receipts-v2 P-S step 1; the receipt get is open to its actor, departed or not), so a
         \* departed actor's re-send of a decided shift replays the stored result. The QA lane must find the family without
         \* users.family_id for that read (#110: commitChainShift takes the family id from the request).
         replay == isShift /\ Fixed("QA") /\ receipt[i] # NoReceipt
         stored == isPurge /\ ~Gone(o.dev) /\ (receipt[i].out = "ok" \/ (Fixed("QA") /\ doc \in Terminal))
         stDone == isStatus /\ Fixed("QA") /\ doc \in Terminal
         stMissing == isStatus /\ Fixed("QA") /\ Fixed("LC2") /\ doc = "absent"
         \* A create transaction reads its op doc and, unless it is queued, writes nothing and returns (code
         \* today, also on a missing doc: guideOperationTransactionContext). LC2 (decided): a missing doc is retryable.
         crMissing == isCreate /\ Fixed("LC2") /\ doc = "absent"
         crSkip == isCreate /\ doc # "queued" /\ ~crMissing
         e == IF deny THEN OtherDenial
              ELSE CASE isShift -> ShiftEval(i, JudgeDay(d, p)) [] isCreate -> CreateEval(i) [] isPurge -> PurgeEval(i)
                   []   OTHER -> StatusEval(i)
         r == IF isCreate THEN rev ELSE rev + 1
         newSrv == IF isCreate THEN srv ELSE IF isShift
                   THEN [c \in Todos |->
                           IF c \in e.scope THEN [srv[c] EXCEPT !.start = @ + o.delta, !.rev = r]
                           ELSE IF Fixed("QG") /\ c \in Owing(i) THEN [srv[c] EXCEPT !.missed = @ + o.delta, !.rev = r]
                           ELSE srv[c]]
                   ELSE [srv EXCEPT ![o.todo].status = CASE o.kind = "complete" -> "done" [] isPurge -> "purged"
                                                           []   OTHER -> "pending",
                                    ![o.todo].rev = r]
         \* OT: the membership and actor checks come first (chain-shift.js:135-141), then the op doc read; the read and
         \* the shift write are one transaction, which this one Send step models (a rejection cannot fall between).
         shTerm == isShift /\ Fixed("OT") /\ ~replay /\ doc = "rejected" /\ Uid[o.dev] \in active /\ ~deny
         evals == ~replay /\ ~stored /\ ~stDone /\ ~stMissing /\ ~crSkip /\ ~crMissing /\ ~shTerm
         res == CASE replay -> [out |-> receipt[i].out, rows |-> receipt[i].rows]
                []   stored -> [out |-> IF receipt[i].out = "ok" THEN "ok" ELSE srvOps[i].code, rows |-> receipt[i].rows]
                []   crSkip -> [out |-> "ok", rows |-> EmptyFn]
                []   crMissing -> [out |-> "notSynced", rows |-> EmptyFn]
                []   stDone -> [out |-> IF doc = "acknowledged" THEN "ok" ELSE "stale", rows |-> EmptyFn]
                []   stMissing -> [out |-> "notSynced", rows |-> EmptyFn]
                []   shTerm -> [out |-> "terminal", rows |-> EmptyFn]
                []   OTHER -> [out |-> e.out,
                               rows |-> IF e.out = "ok" THEN [c \in e.scope |-> VRow(newSrv[c])] ELSE EmptyFn]
         \* The status transaction acked the op doc itself (QA), a create transaction always does, and with QA a shift's
         \* ok (evaluated or replayed) sets its op doc in the same transaction (design-qa-receipts-v2 P-S step 5), so no ack
         \* transaction follows.
         inTxn == res.out = "ok" /\ ((isStatus /\ Fixed("QA") /\ (stDone \/ doc = "queued")) \/ isCreate
                                     \/ (isShift /\ Fixed("QA") /\ doc \in {"queued", "acknowledged"}))
     IN IF ~online[d]
        THEN /\ SetSlot(d, p, [s EXCEPT !.ph = IF p = "direct" THEN "store" ELSE "replied", !.out = "network"])
             /\ UNCHANGED <<subj, srv, rev, srvOps, receipt, used, applied, appliedIds, cause, ideal>>
        \* A denial's reply is not also lost, so each graph step has one outcome (the "deny" label of SyncGraph).
        ELSE \E lose \in IF used.loss < MaxLoss /\ ~deny THEN BOOLEAN ELSE {FALSE} :
             /\ used' = [used EXCEPT !.loss = IF lose THEN @ + 1 ELSE @, !.deny = IF deny THEN @ + 1 ELSE @]
             /\ IF evals /\ e.out = "ok"
                THEN /\ srv' = newSrv
                     /\ rev' = r
                     /\ applied' = [applied EXCEPT ![i] = @ + 1]
                     /\ appliedIds' = [appliedIds EXCEPT ![i] = e.scope]
                     /\ ideal' = [c \in Todos |-> IF c \in e.scope \cup Owing(i) THEN ideal[c] + o.delta
                                                  ELSE ideal[c]]
                     /\ UNCHANGED cause
                \* The first terminal result decides the op (QA); a gone actor's later refusal is not its cause, except when LC5e is
                \* on, the reply is not lost and the device has told the user no refusal of this op yet: the reply reaches the
                \* device, which ends the op on it, and the first thing the user hears is why (notAllowed), not the stored
                \* result the lost first reply carried. Once the device has told the stored result (it can, through the store,
                \* while a drain pass still holds the op), that told result stays the cause.
                ELSE /\ cause' = IF evals /\ ~(Gone(o.dev) /\ receipt[i] # NoReceipt
                                            /\ ~(Fixed("LC5e") /\ ~lose
                                                  /\ \A k \in DOMAIN told[i] : told[i][k] \in {"ok", "retry"}))
                                 THEN [cause EXCEPT ![i] = e.cause] ELSE cause
                     /\ UNCHANGED <<subj, srv, rev, applied, appliedIds, ideal>>
             \* QA as decided: a receipt for every terminal outcome, a refusal before the registration read included.
             /\ receipt' = IF \/ isShift /\ Fixed("QA") /\ evals /\ ~Retryable(e.out) /\ ~Gone(o.dev)
                              \/ isPurge /\ evals /\ e.out = "ok"
                           THEN [receipt EXCEPT ![i] = [out |-> e.out, rows |-> res.rows]] ELSE receipt
             /\ srvOps' = IF \/ (isCreate \/ (isStatus /\ Fixed("QA"))) /\ evals /\ e.out = "ok" /\ doc = "queued"
                             \/ isShift /\ Fixed("QA") /\ res.out = "ok" /\ doc = "queued"
                          THEN [srvOps EXCEPT ![i] = [st |-> "acknowledged", code |-> ""]] ELSE srvOps
             /\ SetSlot(d, p, [s EXCEPT !.ph = IF p = "direct" /\ (lose \/ res.out # "ok") THEN "store" ELSE "replied",
                                        !.out = IF lose THEN "network" ELSE res.out,
                                        !.rows = IF lose THEN EmptyFn ELSE res.rows,
                                        !.ack = IF inTxn /\ ~lose THEN "inTxn" ELSE None])
             \* LC5e: enqueueAndReplay's catch ends an op on the device as the reply returns, only on a membership
             \* refusal (.membershipEnded, TodoRepositoryLifecycle.swift; review r1 of sync-d-d7), before the store's
             \* continuation (review: Swift Deactivate replay, A). "permissionOther" stays queued for the drain.
             /\ cacheOps' = IF Fixed("LC5e") /\ p = "direct" /\ ~lose /\ res.out = "permission"
                            THEN [cacheOps EXCEPT ![d][i] = "ended"] ELSE cacheOps
  /\ (~online[d] => UNCHANGED cacheOps)
  /\ UNCHANGED <<subj, today, active, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 base, reported, sched, retry, told, belief, stamp>>

\* Ack transaction after a server success (both paths). Offline, or an injected failure: deferred.
\* Code today: a missing op doc (setData not yet on the server) or a terminal one is a no-op counted
\* confirmed. LC2: a missing op doc is retryable. A gone device's transaction throws (OpTxnDenied): deferred.
Ack(d, p) ==
  /\ Has(Slot(d, p)) /\ Slot(d, p).ph = "replied" /\ Slot(d, p).out = "ok"
  /\ LET s == Slot(d, p)
         i == s.op
         inTxn == s.ack = "inTxn"
     IN \E fail \in IF ~inTxn /\ used.ackFail < MaxAckFail /\ online[d] THEN BOOLEAN ELSE {FALSE} :
        LET missing == Fixed("LC2") /\ srvOps[i].st = "absent"
            deferred == ~inTxn /\ (fail \/ ~online[d] \/ missing \/ OpTxnDenied(d, i))
        IN
        /\ used' = IF fail THEN [used EXCEPT !.ackFail = @ + 1] ELSE used
        /\ srvOps' = IF ~inTxn /\ ~deferred /\ srvOps[i].st = "queued"
                     THEN [srvOps EXCEPT ![i] = [st |-> "acknowledged", code |-> ""]] ELSE srvOps
        /\ belief' = IF deferred THEN belief ELSE [belief EXCEPT ![i] = "confirmed"]
        /\ IF p = "drain"
           THEN IF deferred THEN DrainStop(d) ELSE DrainNext(d, i, s)
           ELSE \* replay(): deferred inserts the pending key and arms a retry
                /\ direct' = [direct EXCEPT ![d] = [s EXCEPT !.ph = "store", !.ack = IF deferred THEN "deferred" ELSE "confirmed"]]
                /\ drain' = IF deferred THEN [drain EXCEPT ![d].again = TRUE] ELSE drain
                /\ retry' = IF deferred THEN [retry EXCEPT ![d] = TRUE] ELSE retry
  /\ UNCHANGED <<subj, srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, sched, applied, appliedIds, told, sent, cause, ideal, stamp>>

\* FailTxn: the drain only. network and server stay queued (attempt + 1), the rest are rejected.
\* Code today the transaction is a no-op on a missing or terminal doc (LC2: missing is retryable);
\* offline it throws and the drain stops. A gone device's transaction throws too (OpTxnDenied).
\* The Rules let only an active parent update its op doc (firestore.rules isActiveOperationActor), so an inactive
\* actor's failure write is denied (OpTxnDenied): persistDrainFailure catches it and the drain stops, and the retry re-sends the
\* op forever (review sync-d-d7). LC5e: a permission-denied result whose write is denied ends the op on the device.
DrainFail(d) ==
  /\ Has(drain[d].slot) /\ drain[d].slot.ph = "replied" /\ drain[d].slot.out # "ok"
  /\ LET s == drain[d].slot
         i == s.op
         keep == Retryable(s.out)
         missing == Fixed("LC2") /\ srvOps[i].st = "absent"
         \* isPermissionDenied (TodoMutationOperationFailure.swift) takes the Rules' denial of the read or the write alike.
         denied == OpTxnDenied(d, i)
         \* LC5e: a terminal result (permission-denied, or a stored refusal the receipt replays) whose rejection
         \* write is denied ends here: ledger, rollback of the kept lineage, and one alert with that result's text.
         endHere == Fixed("LC5e") /\ denied /\ ~keep
         storeTells == Waiting(d) /\ direct[d].op = i
     IN IF ~online[d] \/ missing \/ (denied /\ ~endHere)
        THEN /\ DrainStop(d) /\ UNCHANGED <<subj, srvOps, belief, cacheOps, told, view, lin, own>>
        ELSE IF endHere
        THEN /\ DrainNext(d, i, s) /\ belief' = [belief EXCEPT ![i] = "rejected"]
             /\ cacheOps' = [cacheOps EXCEPT ![d][i] = "ended"]
             /\ told' = IF storeTells THEN told ELSE [told EXCEPT ![i] = Append(@, OutMsg(s.out))]
             \* A store waiting on this op (QD) rolls back and reports itself (StoreResult).
             \* Only a device that keeps its optimistic rows on a retryable outcome (QF) has a lineage to undo here;
             \* the code today keeps none (review: Swift Deactivate replay, B). A store waiting on the op (QD) rolls
             \* back and reports itself (StoreResult).
             /\ IF storeTells \/ ~Fixed("QF") THEN UNCHANGED <<view, lin, own>>
                ELSE SetSt(d, FailAll(St(d), ops[i].ids, i))
             /\ UNCHANGED <<subj, srvOps>>
        ELSE /\ srvOps' = IF srvOps[i].st = "queued"
                          THEN [srvOps EXCEPT ![i] = [st |-> IF keep THEN "queued" ELSE "rejected",
                                                      code |-> OutCode(s.out)]]
                          ELSE srvOps
             /\ IF keep THEN /\ DrainStop(d) /\ UNCHANGED belief
                ELSE /\ DrainNext(d, i, s) /\ belief' = [belief EXCEPT ![i] = "rejected"]
             /\ UNCHANGED <<cacheOps, told, view, lin, own>>
  /\ UNCHANGED <<subj, srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, pend,
                 base, reported, sched, used, applied, appliedIds, sent, cause, ideal, stamp>>

\* The direct path has no FailTxn: an error goes straight back to the store (Send sets ph = store).

\* The store's continuation of a shift (persistChainShift): after the direct call today, after the
\* drain's result with QD. QF: QueuedForRetry keeps the optimistic rows and the lineage and shows no
\* error. QH: an alert is recorded in the seen ledger, and an op the listener already alerted is not
\* alerted again.
StoreResult(d) ==
  /\ Has(direct[d]) /\ direct[d].ph = "store"
  /\ LET s == direct[d]
         i == s.op
         ids == ops[i].ids
         S == St(d)
         canTell == OwnsAny(S, ids, i) /\ ~(Fixed("QH") /\ i \in reported[d])
     IN CASE s.out = "ok" ->
             LET whole == DOMAIN s.rows = ids
                 S1 == IF whole THEN Commit(S, ids, i, s) ELSE FailAll(S, ids, i)
             IN /\ SetSt(d, FinishAll(S1, ids, i))
                /\ told' = Tell(i, IF whole THEN "ok" ELSE "generic")
                /\ UNCHANGED reported
        []   Retryable(s.out) /\ Fixed("QF") ->
             \* The user sees the edit taken, unless a report (the listener's alert) came first.
             /\ told' = IF told[i] = << >> THEN Tell(i, "ok") ELSE told
             /\ UNCHANGED <<subj, view, lin, own, reported>>
        \* OT: the op was already rejected and its rejection is (or will be) shown by its own report: roll back, no alert.
        []   s.out = "terminal" ->
             /\ SetSt(d, FailAll(S, ids, i))
             /\ UNCHANGED <<subj, told, reported>>
        \* QueuedForRetry (retryable) or the rethrown terminal error: rollback and alert.
        []   OTHER ->
             /\ SetSt(d, FailAll(S, ids, i))
             /\ told' = IF canTell THEN Tell(i, OutMsg(s.out)) ELSE told
             /\ reported' = IF Fixed("QH") /\ ~Retryable(s.out) THEN [reported EXCEPT ![d] = @ \cup {i}]
                            ELSE reported
  /\ direct' = [direct EXCEPT ![d] = NoSlot]
  \* (LC5e: a permission-denied direct result was already ended on the device at Send.)
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 cacheOps, base, drain, sched, retry, used, applied, appliedIds, sent, cause,
                 belief, ideal, stamp>>

\* ---------------------------------------------------------------------------
\* Listeners (two queries, each its own consistent cut, assumption A2)
StatusTarget(k) == IF k = "complete" THEN "done" ELSE "pending"
\* LC6: mergedTodos lays this device's queued status ops (by its own cache) over the snapshot, newest last.
Projected(d, a, cache) ==
  [t \in Todos |->
     LET Q == {j \in OpIds : ops[j].dev = d /\ ops[j].kind \in StatusKinds /\ ops[j].todo = t
                             /\ (j \in Range(pend[d]) \/ cache[j] = "queued")}
     IN IF Fixed("LC6") /\ Q # {}
        THEN [a[t] EXCEPT !.status = StatusTarget(ops[CHOOSE j \in Q : \A k \in Q : k <= j].kind)]
        ELSE a[t]]

\* Both listeners are queries under the family, which Rules deny a gone device (LC5g allows a get only).
DeliverTodos(d) ==
  /\ online[d] /\ ~Gone(d) /\ auth[d] # SrvRows
  /\ auth' = [auth EXCEPT ![d] = SrvRows]
  /\ SetSt(d, Refresh(St(d), Projected(d, SrvRows, cacheOps[d])))
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, pend, cacheOps,
                 base, reported, direct, drain, sched, retry, used, Ghosts>>

SrvOpStates == [i \in OpIds |-> srvOps[i].st]
CodeMsg(c) == OutMsg(IF c = "server" THEN "internal" ELSE c)

\* replaceMutationOperations: each rejected op not yet reported is recorded; it is alerted
\* unless this is the session's first snapshot (QH: the first snapshot alerts what the ledger has not
\* seen). QF: a rejected op of this device rolls back the lineage it kept. Then refreshTodos.
DeliverOps(d) ==
  /\ online[d] /\ ~Gone(d) /\ (base[d] \/ \E i \in OpIds : cacheOps[d][i] \notin {srvOps[i].st, "ended"})
  /\ LET newRej == {i \in OpIds : srvOps[i].st = "rejected" /\ i \notin reported[d]}
         mine == {i \in newRej : ops[i].dev = d}
         alert == IF base[d] /\ ~Fixed("QH") THEN {} ELSE mine
         RECURSIVE Undo(_, _)
         Undo(X, R) == IF R = {} THEN X
                       ELSE LET j == CHOOSE x \in R : TRUE IN Undo(FailAll(X, ops[j].ids, j), R \ {j})
         S1 == IF Fixed("QF") THEN Undo(St(d), mine) ELSE St(d)
     IN /\ reported' = [reported EXCEPT ![d] = @ \cup newRej]
        /\ told' = [i \in OpIds |-> IF i \in alert THEN Append(told[i], CodeMsg(srvOps[i].code)) ELSE told[i]]
        /\ SetSt(d, Refresh(S1, Projected(d, auth[d], SrvOpStates)))
  \* An op the device ended (LC5e) stays ended: the local ledger outlives every snapshot.
  /\ cacheOps' = [cacheOps EXCEPT ![d] = [i \in OpIds |-> IF @[i] = "ended" THEN "ended" ELSE srvOps[i].st]]
  /\ base' = [base EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 direct, drain, sched, retry, used, applied, appliedIds, sent, cause, belief, ideal, stamp>>

\* ---------------------------------------------------------------------------
\* Environment
GoOffline(d) ==
  /\ online[d] /\ used.offline < MaxOffline
  /\ online' = [online EXCEPT ![d] = FALSE]
  /\ used' = [used EXCEPT !.offline = @ + 1]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

\* Coming back schedules a drain (scenePhase, ParentodoApp.swift:232-236).
GoOnline(d) ==
  /\ ~online[d]
  /\ online' = [online EXCEPT ![d] = TRUE]
  /\ sched' = [sched EXCEPT ![d] = @ + 1]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, retry, used, Ghosts>>

\* The process dies and relaunches: memory is gone, the persistent cache and pending writes stay
\* (with QH the seen ledger too).
Restart(d) ==
  /\ used.restart < MaxRestart
  /\ used' = [used EXCEPT !.restart = @ + 1]
  /\ view' = [view EXCEPT ![d] = auth[d]]
  /\ lin' = [lin EXCEPT ![d] = [t \in Todos |-> << >>]]
  /\ own' = [own EXCEPT ![d] = [t \in Todos |-> 0]]
  /\ direct' = [direct EXCEPT ![d] = NoSlot]
  /\ drain' = [drain EXCEPT ![d] = Idle]
  /\ sched' = [sched EXCEPT ![d] = 1]
  /\ retry' = [retry EXCEPT ![d] = FALSE]
  /\ reported' = IF Fixed("QH") THEN reported ELSE [reported EXCEPT ![d] = {}]
  /\ base' = [base EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<subj, srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 cacheOps, Ghosts>>

DayPasses ==
  /\ used.day < MaxDay
  /\ used' = [used EXCEPT !.day = @ + 1]
  /\ today' = today + 1
  /\ UNCHANGED <<subj, srv, rev, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

\* Another server writer moves a pending window by one day with a fresh revision.
ServerRewrite(t) ==
  /\ used.rewrite < MaxRewrite /\ srv[t].status = "pending"
  /\ used' = [used EXCEPT !.rewrite = @ + 1]
  /\ srv' = [srv EXCEPT ![t].start = @ + 1, ![t].rev = rev + 1]
  /\ rev' = rev + 1
  /\ ideal' = [ideal EXCEPT ![t] = @ + 1]
  /\ UNCHANGED <<subj, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, direct, drain, sched, retry, applied, appliedIds, told,
                 sent, cause, belief, stamp>>

\* QG: the reactivation trigger (M-ANCHOR S3) moves a Todo back in pending by the shifts it missed.
Reactivate(t) ==
  /\ Fixed("QG") /\ srv[t].status = "pending" /\ srv[t].missed # 0
  /\ srv' = [srv EXCEPT ![t].start = @ + srv[t].missed, ![t].missed = 0, ![t].rev = rev + 1]
  /\ rev' = rev + 1
  /\ UNCHANGED <<subj, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, direct, drain, sched, retry, used, Ghosts>>

\* A parent leaves the family (departParent, FamilyDeletionLifecycle+Feature.swift:91-137). Its devices keep
\* running on their caches until the session ends.
Deactivate(u) ==
  /\ used.deact < MaxDeactivate /\ u \in active
  /\ used' = [used EXCEPT !.deact = @ + 1]
  /\ active' = active \ {u}
  /\ UNCHANGED <<subj, srv, rev, today, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

\* Another parent archives the child the create is for (CreateDenied only). Not fair: it may never happen.
ArchiveSubject ==
  /\ HasCreates /\ subj
  /\ subj' = FALSE
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, direct, drain, sched, retry, used, Ghosts>>

\* LC5s: the member-update trigger ends every queued op doc of a parent who left (endDepartedParentOperations).
\* No client can write those docs any more, so one pass ends them all and a second pass finds none.
SweepIds(u) == {i \in OpIds : ops[i].kind # None /\ Uid[ops[i].dev] = u /\ srvOps[i].st = "queued"}
Swept(i) == [st |-> IF receipt[i].out = "ok" THEN "acknowledged" ELSE "rejected",
             code |-> IF receipt[i].out = "ok" THEN "" ELSE "permission"]
Sweep(u) ==
  /\ Fixed("LC5s") /\ u \notin active /\ SweepIds(u) # {}
  /\ srvOps' = [i \in OpIds |-> IF i \in SweepIds(u) THEN Swept(i) ELSE srvOps[i]]
  /\ UNCHANGED <<subj, srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, used, Ghosts>>

\* The parent who left joins the same family again by invite: a new Member, active again. The Member that left stays
\* archived, so its op docs stay closed to the device's writes and the sweep still ends them. The device keeps its
\* cache, and its listeners run again (Gone is false). Only after the script's end: see Rejoined.
Rejoin(u) ==
  /\ Cardinality({x \in Uids : Rejoined[x] \in active}) < MaxRejoin
  /\ u \notin active /\ Rejoined[u] \notin active
  /\ \A d \in Devices : Uid[d] = u => ~HasStep(d)
  /\ active' = active \cup {Rejoined[u]}
  /\ UNCHANGED <<subj, srv, rev, today, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, used, Ghosts>>

DeviceNext(d) ==
  \/ UserShift(d) \/ UserToggle(d) \/ UserCreate(d) \/ UserPurge(d) \/ SyncOpWrite(d)
  \/ DrainStart(d) \/ RetryFires(d) \/ DrainPick(d)
  \/ Send(d, "direct") \/ Send(d, "drain") \/ Ack(d, "direct") \/ Ack(d, "drain")
  \/ DrainFail(d) \/ StoreResult(d)
  \/ DeliverTodos(d) \/ DeliverOps(d)

Next ==
  \/ \E d \in Devices : DeviceNext(d) \/ GoOffline(d) \/ GoOnline(d) \/ Restart(d)
  \/ DayPasses
  \/ \E t \in Todos : ServerRewrite(t) \/ Reactivate(t)
  \/ \E u \in Uids : Deactivate(u) \/ Sweep(u) \/ Rejoin(u)
  \/ ArchiveSubject

Spec == Init /\ [][Next]_vars

\* Liveness pass: each device step, GoOnline, the reactivation trigger and the departure sweep are weakly
\* fair, one by one; fault actions are not.
Fairness ==
  /\ \A d \in Devices :
       /\ WF_vars(UserShift(d)) /\ WF_vars(UserToggle(d)) /\ WF_vars(UserCreate(d)) /\ WF_vars(UserPurge(d))
       /\ WF_vars(SyncOpWrite(d))
       /\ WF_vars(DrainStart(d)) /\ WF_vars(RetryFires(d)) /\ WF_vars(DrainPick(d))
       /\ WF_vars(Send(d, "direct")) /\ WF_vars(Send(d, "drain"))
       /\ WF_vars(Ack(d, "direct")) /\ WF_vars(Ack(d, "drain"))
       /\ WF_vars(DrainFail(d)) /\ WF_vars(StoreResult(d))
       /\ WF_vars(DeliverTodos(d)) /\ WF_vars(DeliverOps(d)) /\ WF_vars(GoOnline(d))
  /\ \A t \in Todos : WF_vars(Reactivate(t))
  /\ \A u \in Uids : WF_vars(Sweep(u))
LiveSpec == Spec /\ Fairness

\* ---------------------------------------------------------------------------
\* Invariants (design section 4). Each reads variables and ghosts, never an action helper.
Created == {i \in OpIds : ops[i].kind # None}
\* The calls in flight: a slot about to send or awaiting its ack. A direct slot in "store" has returned
\* to the store, and a QD waiter sends nothing.
InFlight(s) == s.ph \in {"call", "replied"}
Slots(d) == {s \in {direct[d], drain[d].slot} : InFlight(s)}
Quiet ==
  /\ \A d \in Devices :
       /\ online[d] /\ ~HasStep(d) /\ pend[d] = << >> /\ ~Has(direct[d])
       /\ ~drain[d].run /\ sched[d] = 0 /\ ~retry[d]
       /\ auth[d] = SrvRows /\ (\A i \in OpIds : cacheOps[d][i] \in {srvOps[i].st, "ended"}) /\ ~base[d]
  /\ \A i \in Created : Settled(i)
  /\ \A t \in Todos : srv[t].status = "pending" => srv[t].missed = 0

\* A failure report: any report but "ok". Alerts: the failure reports that are not QueuedForRetry.
FailReports(i) == {k \in DOMAIN told[i] : told[i][k] # "ok"}
Alerts(i) == {k \in DOMAIN told[i] : told[i][k] \notin {"ok", "retry"}}
Fails(i) == FailReports(i) # {}
LastTold(i) == told[i][Len(told[i])]

\* I1 ApplyAtMostOnce
ApplyAtMostOnce == \A i \in OpIds : applied[i] <= 1
\* LC5e (review r1 of sync-d-d7): the device ends an op only when its parent can no longer write its doc. An ended op
\* of an active parent is a doc that stays queued forever while every other check reads it as settled.
EndedImpliesCannotWrite == \A i \in OpIds : EndedOn(i) => Uid[ops[i].dev] \notin active
\* I5 OpStateMonotone (action property, under PROPERTIES)
OpStateMonotoneStep == [][\A i \in OpIds : srvOps[i].st \in Terminal => srvOps'[i].st = srvOps[i].st]_vars
\* I6 AcknowledgedImpliesApplied
AcknowledgedImpliesApplied == \A i \in OpIds : srvOps[i].st = "acknowledged" => applied[i] = 1
\* N2 NoApplyAfterFailureReport (action property, under PROPERTIES)
NoApplyAfterFailureReport == [][\A i \in OpIds : Fails(i) => applied'[i] = applied[i]]_vars
\* N9 NoApplyAfterRejection (action property, under PROPERTIES): the server never applies an op whose doc is rejected
\* once the Member that wrote it has left. While that parent stays out, this rests on the membership refusal alone,
\* with or without a receipt (QA). After a re-join the uid passes that check, and only the callable's read of its op
\* doc (QA) refuses the re-send. A rejected op of a Member still in the family is N2's and N3's subject, not this one's.
NoApplyAfterRejection ==
  [][\A i \in OpIds : (srvOps[i].st = "rejected" /\ Uid[ops[i].dev] \notin active) => applied'[i] = applied[i]]_vars
\* OT (D7 r1): a shift whose op doc is rejected is never applied: a stale cache re-sending it gets operation_terminal.
NoApplyOnRejectedDoc == [][\A i \in OpIds : srvOps[i].st = "rejected" => applied'[i] = applied[i]]_vars
\* N3 ReportedOutcomeMatchesServer at quiescence: each user action has a report, at most one of them a
\* failure, and the last one is the truth: "ok" iff applied once with the scope the user saw, a
\* failure iff not applied.
ReportedOutcomeMatchesServer ==
  Quiet => \A i \in Created :
             /\ Len(told[i]) >= 1
             /\ Cardinality(FailReports(i)) <= 1
             /\ IF LastTold(i) = "ok" THEN applied[i] = 1 /\ appliedIds[i] = ops[i].ids
                ELSE applied[i] = 0
\* N6 AppliedScopeEqualsRequested
AppliedScopeEqualsRequested ==
  \A i \in Created : (ops[i].kind = "chain" /\ applied[i] > 0) => appliedIds[i] = ops[i].ids
\* N7 ClientBeliefMatchesOpState at quiescence
ClientBeliefMatchesOpState ==
  Quiet => \A i \in Created :
             /\ belief[i] = "confirmed" => srvOps[i].st = "acknowledged"
             /\ belief[i] = "rejected" => (srvOps[i].st = "rejected" \/ EndedOn(i))
\* I8 FifoPerDevice (SY-01): an op about to be sent has no older op of the same device that is still
\* queued and undecided there: never sent, or sent with no final outcome counted (head of line).
FifoPerDevice ==
  \A d \in Devices : \A s \in Slots(d) : s.ph = "call" =>
    \A j \in Created : (j < s.op /\ ops[j].dev = d) =>
       \/ srvOps[j].st \in Terminal
       \/ (j \in sent /\ belief[j] # None)
\* I9 QuiescentConvergence
QuiescentConvergence ==
  Quiet => \A d \in Devices : view[d] = SrvRows /\ \A t \in Todos : lin[d][t] = << >>
\* I12 RefusalReportedByCause
RefusalReportedByCause ==
  \A i \in Created : cause[i] \in DOMAIN CauseMsg =>
     \A k \in Alerts(i) : told[i][k] = CauseMsg[cause[i]]
\* I15 RevertTakesMissedShift at quiescence
RevertTakesMissedShift ==
  Quiet => \A t \in Todos : srv[t].status = "pending" => srv[t].start = ideal[t]
\* I16 RejectionShownOnce: each op is alerted at most once; at quiescence a rejected op was alerted.
RejectionShownOnce ==
  \A i \in Created :
     /\ Cardinality(Alerts(i)) <= 1
     /\ (Quiet /\ (srvOps[i].st = "rejected" \/ EndedOn(i))) => Alerts(i) # {}
\* N4 QueuedIntentVisible (status ops; LC-S6): while a status op of d is not terminal and d has
\* reported no failure for it, d's view shows its target status (the newest such op per Todo).
QueuedIntentVisible ==
  \A d \in Devices : \A t \in Todos :
    LET Q == {i \in Created : ops[i].dev = d /\ ops[i].kind \in StatusKinds /\ ops[i].todo = t
                              /\ srvOps[i].st \notin Terminal /\ ~Fails(i)}
    IN Q # {} => view[d][t].status = StatusTarget(ops[CHOOSE i \in Q : \A k \in Q : k <= i].kind)
\* DeadEndIsQuiet: a state with no step left is quiet, so the quiescence invariants above cannot hold
\* because a run stops short of quiet (a stranded op, a drain that never resumes).
DeadEndIsQuiet == ~(ENABLED Next) => Quiet
\* I17 NoDoubleSendInFlight
NoDoubleSendInFlight ==
  \A d \in Devices : ~(InFlight(direct[d]) /\ InFlight(drain[d].slot) /\ direct[d].op = drain[d].slot.op)

\* An op whose doc Rules refused to create: its parent left before the setData reached the server (SyncOpWrite).
\* No doc exists, so there is none to end.
Refused(i) == /\ ops[i].kind # None /\ srvOps[i].st = "absent"
              /\ Gone(ops[i].dev) /\ i \notin Range(pend[ops[i].dev])
\* N1 QueueDrains (liveness, under LiveSpec): every op a user created reaches acknowledged or rejected (or ended on
\* a device whose parent can no longer write its doc, Settled), or its doc was refused at create.
QueueDrains == \A i \in OpIds : [](ops[i].kind # None => <>(Settled(i) \/ Refused(i)))
\* N1 with the #108 excuse: a create that Rules refuse stays queued, and the drain stops at it, so the ops after it
\* on its device never drain either. Once it holds it holds for good (the child stays archived, the op queued).
Blocked108(i) == \E j \in Created : /\ j <= i /\ ops[j].dev = ops[i].dev /\ ops[j].kind \in CreateKinds
                                   /\ srvOps[j].st = "queued" /\ ~subj
QueueDrainsBut108 == \A i \in OpIds : [](ops[i].kind # None => <>(Settled(i) \/ Refused(i) \/ Blocked108(i)))
\* N8 RetriesSettle (liveness, under LiveSpec): every device stops arming drain retries. A queued doc that only
\* the server can end, or a terminal doc the device cannot read, would re-send the op about every 16 s.
RetriesSettle == \A d \in Devices : <>[](~retry[d])

\* Probes: each must be violated, or the invariants above could hold vacuously.
\* ProbeQuietAfterAll: some run ends quiet with every script step taken and an op applied.
ProbeQuietAfterAll == ~(Quiet /\ (\A d \in Devices : ~HasStep(d)) /\ \E i \in OpIds : applied[i] = 1)
ProbeNeverApplied == \A i \in OpIds : applied[i] = 0
\* CreateEval does not look at the actor. The code also refuses a create whose actor is no longer an active parent
\* (guideOperationTransactionContext throws NSError 16, TodoRepositoryGuidesOperation+Feature.swift:160-169, mapped to
\* network; validGuideTodoCreate needs isActiveParent, firestore.rules:604-605), so a cfg with creates may not deactivate
\* a parent until the model covers that path.
ASSUME HasCreates => MaxDeactivate = 0

\* Owner rule (no past schedules, SR-006): a server write never moves a Todo's window to start before today.
NoPastWrite == [][\A c \in Todos : srv'[c].start # srv[c].start => srv'[c].start >= today]_vars
=============================================================================
