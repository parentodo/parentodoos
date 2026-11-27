---------------------------- MODULE SyncScheduler ----------------------------
\* M-SYNC: Todo persistence and sync between devices and the server.
\* Design: lane design-msync-v2 (2026-11-23). FIX = {"Q09"} is the protocol the code runs today
\* (codetoday; Q09 landed in SR-083, 12a82b16 and d2f05fd5); each FIX element switches on one decided rule
\* (design section 1). The decided cfgs set FIX = FixNames.
\*
\* Code this model describes (cites at a32a7e2c, TodoRepositoryClientLifecycle.swift with its staged line
\* wrap; the M-SYNC seams S1 to S4 moved code, not behavior):
\*   functions/src/chain-shift.js commitChainShift (:111-217)
\*   functions/src/lifecycle-shift.js selectShiftScope (:108-131), planChainShiftCommit (:161-305)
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
          MaxOtherDenial, \* times a callable refuses an ACTIVE parent permission-denied for another reason
                         \* (actor_member_mismatch; review r1 of sync-d-d7): no sign the parent left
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
\*   OT  D7 r1        commitChainShift refuses a shift whose op doc is already rejected (operation_terminal), read in
\*                    the transaction that would write it; the device takes it as final, with no retry and no alert
FixNames == {"QA", "LC2", "QC", "QD", "QE", "QF", "QG", "QH", "Q09", "LC5", "LC5e", "LC6", "OT"}
ASSUME FIX \subseteq FixNames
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
Todos == IF Scenario = "TwoParents" THEN {"t1", "t2", "t3"} ELSE {"t1", "t2"}
Rank == [t \in Todos |-> CASE t = "t1" -> 1 [] t = "t2" -> 2 [] OTHER -> 3]
None == "none"
EmptyFn == [c \in {} |-> 0]
NoReceipt == [out |-> None, rows |-> EmptyFn]
NoOp == [dev |-> None, kind |-> None, todo |-> None, delta |-> 0, ids |-> {}, exp |-> EmptyFn, cur |-> None]

\* ---------------------------------------------------------------------------
\* Scenarios (design section 5.1). A script entry is <<kind, todo, delta>>.
Act(k, t, dl) == [kind |-> k, todo |-> t, delta |-> dl]
Devices == CASE Scenario = "ShiftOnly" -> {"d1"}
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
          []   Scenario \in {"TwoParents", "ShiftOnly", "ToggleOnly"} ->
                 [d \in Devices |-> IF d = "d1" THEN D1Shift ELSE D2Toggles]
          []   OTHER -> [d \in Devices |-> << >>]
StartOffline == {}
\* t1 starts yesterday, so a +1 shift lands on today and is refused once a day passes.
\* Reorder: t1 starts on t2's day, and Rank puts it first.
InitStart == [t \in Todos |-> CASE t = "t1" -> IF Scenario = "Reorder" THEN 5 ELSE -1 [] t = "t2" -> 5 [] OTHER -> 10]
Today0 == 0
InitStatus == [t \in Todos |-> IF Scenario = "MissedShift" /\ t = "t2" THEN "done" ELSE "pending"]

Uids == {Uid[d] : d \in Devices}
SumLen[S \in SUBSET Devices] ==
  IF S = {} THEN 0 ELSE LET d == CHOOSE x \in S : TRUE IN Len(Script[d]) + SumLen[S \ {d}]
NOps == SumLen[Devices]
OpIds == 1..NOps
ShiftKinds == {"chain", "solo"}
StatusKinds == {"complete", "revert"}

VARIABLES
  srv,        \* todos/{id}: [start, status, rev, tok, missed]
  rev,        \* the revision clock: last label handed out
  today,
  active,     \* uids in family.active_parent_user_ids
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
  sched,      \* a drain Task is scheduled
  retry,      \* a drain retry timer is armed
  used,       \* fault counters
  applied,    \* ghost: times the server applied op i
  appliedIds, \* ghost: the Todos the accepted step of op i moved
  told,       \* ghost: what the acting device told the user about op i, in order (a sequence)
  sent,       \* ghost: the ops that reached a send step (online or not)
  cause,      \* ghost: the true reason of op i's last refusal
  belief,     \* ghost: what a send path counted for op i: none / confirmed / rejected
  ideal       \* ghost: where each Todo's start belongs if every accepted chain shift reached it

vars == <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
          own, pend, cacheOps, base, reported, direct, drain, sched, retry, used, applied,
          appliedIds, told, sent, cause, belief, ideal>>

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
  /\ sched = [d \in Devices |-> FALSE]
  /\ retry = [d \in Devices |-> FALSE]
  /\ used = [loss |-> 0, ackFail |-> 0, restart |-> 0, day |-> 0, rewrite |-> 0, deact |-> 0, offline |-> 0, deny |-> 0]
  /\ applied = [i \in OpIds |-> 0]
  /\ appliedIds = [i \in OpIds |-> {}]
  /\ told = [i \in OpIds |-> << >>]
  /\ sent = {}
  /\ cause = [i \in OpIds |-> None]
  /\ belief = [i \in OpIds |-> None]
  /\ ideal = InitStart

Ghosts == <<applied, appliedIds, told, sent, cause, belief, ideal>>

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
             /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, auth,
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
                /\ sched' = IF Fixed("QD") THEN [sched EXCEPT ![d] = TRUE] ELSE sched
                /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, online, auth, cacheOps, base,
                               reported, drain, retry, used, Ghosts>>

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
             /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, auth,
                            view, lin, own, pend, cacheOps, base, reported, direct, drain, sched,
                            retry, used, Ghosts>>
        ELSE /\ ops' = [ops EXCEPT ![i] = [dev |-> d, kind |-> a.kind, todo |-> t, delta |-> 0,
                                          ids |-> {t}, exp |-> [c \in {t} |-> auth[d][t].rev], cur |-> from]]
             /\ nextOp' = nextOp + 1
             /\ pc' = [pc EXCEPT ![d] = @ + 1]
             /\ pend' = [pend EXCEPT ![d] = Append(@, i)]
             /\ SetSt(d, Finish(ApplyOpt(St(d), t, [view[d][t] EXCEPT !.status = to], i), t, i))
             /\ told' = Tell(i, "ok")
             /\ sched' = [sched EXCEPT ![d] = TRUE]
             /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, online, auth, cacheOps, base,
                            reported, direct, drain, retry, used, applied, appliedIds, sent, cause,
                            belief, ideal>>

\* ---------------------------------------------------------------------------
\* Op-doc write pipeline (assumption A1: in order, one device)
SyncOpWrite(d) ==
  /\ online[d] /\ pend[d] # << >>
  /\ LET i == Head(pend[d]) IN
     /\ srvOps' = [srvOps EXCEPT ![i] = IF @.st = "absent" THEN [st |-> "queued", code |-> ""] ELSE @]
     /\ cacheOps' = [cacheOps EXCEPT ![d][i] = IF @ = "absent" THEN "queued" ELSE @]
     /\ pend' = [pend EXCEPT ![d] = Tail(@)]
  /\ UNCHANGED <<srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 base, reported, direct, drain, sched, retry, used, Ghosts>>

\* ---------------------------------------------------------------------------
\* Drain control (TodoOperationDrainState.swift, drainOperations)
BeginDrain(dr) == IF dr.run THEN [dr EXCEPT !.again = TRUE]
                  ELSE [dr EXCEPT !.run = TRUE, !.conf = {}, !.loaded = FALSE, !.list = {}]

DrainStart(d) ==
  /\ sched[d]
  /\ sched' = [sched EXCEPT ![d] = FALSE]
  /\ retry' = [retry EXCEPT ![d] = FALSE]   \* beginOperationDrain cancels an armed retry
  /\ drain' = [drain EXCEPT ![d] = BeginDrain(@)]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, used, Ghosts>>

RetryFires(d) ==
  /\ retry[d]
  /\ retry' = [retry EXCEPT ![d] = FALSE]
  /\ drain' = [drain EXCEPT ![d] = BeginDrain(@)]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, sched, used, Ghosts>>

\* loadOperations: the queued ops of this uid in the cache, read once per pass of the repeat loop. LC5e: the loop's
\* where clause skips an op in the ledger in the same run as the load, also while its op doc is a pending write.
DrainCandidates(d) ==
  {i \in OpIds : ops[i].kind # None /\ CacheOp(d, i) = "queued" /\ Uid[ops[i].dev] = Uid[d]
                 /\ i \notin drain[d].conf /\ ~EndedOn(i)}

\* One step of the loop: load the list once per pass, then send each listed op in (createdAt, id)
\* order, skipping the ids confirmed in this drain. A listed op is sent even if its state changed after
\* the load (the loop filters on the loaded state). With the list done: another pass when a drain
\* was asked for meanwhile (consumePendingOperationDrain), else finish.
DrainPick(d) ==
  /\ drain[d].run /\ ~Has(drain[d].slot)
  /\ LET dr == drain[d]
         L == dr.list \ dr.conf
     IN drain' = [drain EXCEPT ![d] =
          CASE ~dr.loaded -> [dr EXCEPT !.loaded = TRUE, !.list = DrainCandidates(d)]
          []   L # {} -> LET m == CHOOSE i \in L : \A j \in L : i <= j
                         IN [dr EXCEPT !.list = @ \ {m}, !.slot = [NoSlot EXCEPT !.op = m, !.ph = "call"]]
          []   dr.again -> [dr EXCEPT !.again = FALSE, !.loaded = FALSE, !.list = {}]
          []   OTHER -> Idle]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin,
                 own, pend, cacheOps, base, reported, direct, sched, retry, used, Ghosts>>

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
  /\ drain' = [drain EXCEPT ![d].conf = @ \cup {i}, ![d].slot = NoSlot, ![d].list = {j \in @ : ~EndedOn(j)}]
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
ShiftEval(i) ==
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
     []   \E c \in scope : srv[c].start + o.delta < today ->
            [out |-> IF Fixed("Q09") THEN "past" ELSE "stale", cause |-> "pastFloor", scope |-> {}]
     []   OTHER -> [out |-> "ok", cause |-> None, scope |-> scope]

\* clientLifecycleMutation: a status gate only (transitionFields). Rules refuse an inactive parent.
StatusEval(i) ==
  LET o == ops[i] IN
  CASE Uid[o.dev] \notin active -> [out |-> "permission", cause |-> "inactive", scope |-> {}]
  []   srv[o.todo].status # o.cur ->
         [out |-> "stale", cause |-> IF applied[i] > 0 THEN "ownCommit" ELSE "notPending", scope |-> {}]
  []   OTHER -> [out |-> "ok", cause |-> None, scope |-> {o.todo}]

\* Done Todos after the target in the all-status chain order owe an accepted chain shift (SY-08).
Owing(i) == LET o == ops[i] IN
  IF o.kind # "chain" THEN {}
  ELSE {c \in Todos : srv[c].status # "pending" /\ Before(SrvRows, o.todo, c)}

\* One send. QA: a shift with a receipt returns the stored result and evaluates nothing; a terminal
\* outcome writes the receipt in the same transaction. A status transaction reads its op doc first:
\* terminal returns that state, missing is op_not_synced (LC2), queued evaluates and acks in the same
\* transaction.
\* A callable's permission-denied to an active parent for a reason that is not membership (actor_member_mismatch):
\* only a shift (the callable) sent online by an active parent that has no stored receipt (chain-shift.js:140).
DenyChoice(d, p) ==
  LET i == Slot(d, p).op IN
  IF online[d] /\ ops[i].kind \in ShiftKinds /\ ~(Fixed("QA") /\ receipt[i] # NoReceipt)
     /\ Uid[d] \in active /\ used.deny < MaxOtherDenial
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
         doc == srvOps[i].st
         replay == isShift /\ Fixed("QA") /\ receipt[i] # NoReceipt
         stDone == ~isShift /\ Fixed("QA") /\ doc \in Terminal
         stMissing == ~isShift /\ Fixed("QA") /\ Fixed("LC2") /\ doc = "absent"
         e == IF deny THEN OtherDenial ELSE IF isShift THEN ShiftEval(i) ELSE StatusEval(i)
         r == rev + 1
         newSrv == IF isShift
                   THEN [c \in Todos |->
                           IF c \in e.scope THEN [srv[c] EXCEPT !.start = @ + o.delta, !.rev = r]
                           ELSE IF Fixed("QG") /\ c \in Owing(i) THEN [srv[c] EXCEPT !.missed = @ + o.delta, !.rev = r]
                           ELSE srv[c]]
                   ELSE [srv EXCEPT ![o.todo].status = IF o.kind = "complete" THEN "done" ELSE "pending",
                                    ![o.todo].rev = r]
         \* OT: the membership and actor checks come first (chain-shift.js:135-141), then the op doc read; the read and
         \* the shift write are one transaction, which this one Send step models (a rejection cannot fall between).
         shTerm == isShift /\ Fixed("OT") /\ ~replay /\ doc = "rejected" /\ Uid[o.dev] \in active /\ ~deny
         evals == ~replay /\ ~stDone /\ ~stMissing /\ ~shTerm
         res == CASE replay -> [out |-> receipt[i].out, rows |-> receipt[i].rows]
                []   stDone -> [out |-> IF doc = "acknowledged" THEN "ok" ELSE "stale", rows |-> EmptyFn]
                []   stMissing -> [out |-> "notSynced", rows |-> EmptyFn]
                []   shTerm -> [out |-> "terminal", rows |-> EmptyFn]
                []   OTHER -> [out |-> e.out,
                               rows |-> IF e.out = "ok" THEN [c \in e.scope |-> VRow(newSrv[c])] ELSE EmptyFn]
         \* The status transaction acked the op doc itself (QA), so no ack transaction follows.
         inTxn == ~isShift /\ Fixed("QA") /\ res.out = "ok" /\ (stDone \/ doc = "queued")
     IN IF ~online[d]
        THEN /\ SetSlot(d, p, [s EXCEPT !.ph = IF p = "direct" THEN "store" ELSE "replied", !.out = "network"])
             /\ UNCHANGED <<srv, rev, srvOps, receipt, used, applied, appliedIds, cause, ideal>>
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
                ELSE /\ cause' = IF evals THEN [cause EXCEPT ![i] = e.cause] ELSE cause
                     /\ UNCHANGED <<srv, rev, applied, appliedIds, ideal>>
             \* QA as decided: a receipt for every terminal outcome, a refusal before the registration read included.
             /\ receipt' = IF isShift /\ Fixed("QA") /\ evals /\ ~Retryable(e.out)
                           THEN [receipt EXCEPT ![i] = [out |-> e.out, rows |-> res.rows]] ELSE receipt
             /\ srvOps' = IF ~isShift /\ Fixed("QA") /\ evals /\ e.out = "ok" /\ doc = "queued"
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
  /\ UNCHANGED <<today, active, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 base, reported, sched, retry, told, belief>>

\* Ack transaction after a server success (both paths). Offline, or an injected failure: deferred.
\* Code today: a missing op doc (setData not yet on the server) or a terminal one is a no-op counted
\* confirmed. LC2: a missing op doc is retryable.
Ack(d, p) ==
  /\ Has(Slot(d, p)) /\ Slot(d, p).ph = "replied" /\ Slot(d, p).out = "ok"
  /\ LET s == Slot(d, p)
         i == s.op
         inTxn == s.ack = "inTxn"
     IN \E fail \in IF ~inTxn /\ used.ackFail < MaxAckFail /\ online[d] THEN BOOLEAN ELSE {FALSE} :
        LET missing == Fixed("LC2") /\ srvOps[i].st = "absent"
            deferred == ~inTxn /\ (fail \/ ~online[d] \/ missing)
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
  /\ UNCHANGED <<srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, sched, applied, appliedIds, told, sent, cause, ideal>>

\* FailTxn: the drain only. network and server stay queued (attempt + 1), the rest are rejected.
\* Code today the transaction is a no-op on a missing or terminal doc (LC2: missing is retryable);
\* offline it throws and the drain stops.
\* The Rules let only an active parent update its op doc (firestore.rules isActiveOperationActor), so an inactive
\* actor's failure write is denied: persistDrainFailure catches it and the drain stops, and the retry re-sends the
\* op forever (review sync-d-d7). LC5e: a permission-denied result whose write is denied ends the op on the device.
DrainFail(d) ==
  /\ Has(drain[d].slot) /\ drain[d].slot.ph = "replied" /\ drain[d].slot.out # "ok"
  /\ LET s == drain[d].slot
         i == s.op
         keep == Retryable(s.out)
         missing == Fixed("LC2") /\ srvOps[i].st = "absent"
         \* Only a write is denied: on a terminal doc the transaction writes nothing.
         denied == Uid[d] \notin active /\ srvOps[i].st = "queued"
         \* LC5e: a terminal result (permission-denied, or a stored refusal the receipt replays) whose rejection
         \* write is denied ends here: ledger, rollback of the kept lineage, and one alert with that result's text.
         endHere == Fixed("LC5e") /\ denied /\ ~keep
         storeTells == Waiting(d) /\ direct[d].op = i
     IN IF ~online[d] \/ missing \/ (denied /\ ~endHere)
        THEN /\ DrainStop(d) /\ UNCHANGED <<srvOps, belief, cacheOps, told, view, lin, own>>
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
             /\ UNCHANGED srvOps
        ELSE /\ srvOps' = IF srvOps[i].st = "queued"
                          THEN [srvOps EXCEPT ![i] = [st |-> IF keep THEN "queued" ELSE "rejected",
                                                      code |-> OutCode(s.out)]]
                          ELSE srvOps
             /\ IF keep THEN /\ DrainStop(d) /\ UNCHANGED belief
                ELSE /\ DrainNext(d, i, s) /\ belief' = [belief EXCEPT ![i] = "rejected"]
             /\ UNCHANGED <<cacheOps, told, view, lin, own>>
  /\ UNCHANGED <<srv, rev, today, active, receipt, ops, nextOp, online, pc, auth, pend,
                 base, reported, sched, used, applied, appliedIds, sent, cause, ideal>>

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
             /\ UNCHANGED <<view, lin, own, reported>>
        \* OT: the op was already rejected and its rejection is (or will be) shown by its own report: roll back, no alert.
        []   s.out = "terminal" ->
             /\ SetSt(d, FailAll(S, ids, i))
             /\ UNCHANGED <<told, reported>>
        \* QueuedForRetry (retryable) or the rethrown terminal error: rollback and alert.
        []   OTHER ->
             /\ SetSt(d, FailAll(S, ids, i))
             /\ told' = IF canTell THEN Tell(i, OutMsg(s.out)) ELSE told
             /\ reported' = IF Fixed("QH") /\ ~Retryable(s.out) THEN [reported EXCEPT ![d] = @ \cup {i}]
                            ELSE reported
  /\ direct' = [direct EXCEPT ![d] = NoSlot]
  \* (LC5e: a permission-denied direct result was already ended on the device at Send.)
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 cacheOps, base, drain, sched, retry, used, applied, appliedIds, sent, cause,
                 belief, ideal>>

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

DeliverTodos(d) ==
  /\ online[d] /\ auth[d] # SrvRows
  /\ auth' = [auth EXCEPT ![d] = SrvRows]
  /\ SetSt(d, Refresh(St(d), Projected(d, SrvRows, cacheOps[d])))
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, pend, cacheOps,
                 base, reported, direct, drain, sched, retry, used, Ghosts>>

SrvOpStates == [i \in OpIds |-> srvOps[i].st]
CodeMsg(c) == OutMsg(IF c = "server" THEN "internal" ELSE c)

\* replaceMutationOperations: each rejected op not yet reported is recorded; it is alerted
\* unless this is the session's first snapshot (QH: the first snapshot alerts what the ledger has not
\* seen). QF: a rejected op of this device rolls back the lineage it kept. Then refreshTodos.
DeliverOps(d) ==
  /\ online[d] /\ (base[d] \/ \E i \in OpIds : cacheOps[d][i] \notin {srvOps[i].st, "ended"})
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
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 direct, drain, sched, retry, used, applied, appliedIds, sent, cause, belief, ideal>>

\* ---------------------------------------------------------------------------
\* Environment
GoOffline(d) ==
  /\ online[d] /\ used.offline < MaxOffline
  /\ online' = [online EXCEPT ![d] = FALSE]
  /\ used' = [used EXCEPT !.offline = @ + 1]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

\* Coming back schedules a drain (scenePhase, ParentodoApp.swift:232-236).
GoOnline(d) ==
  /\ ~online[d]
  /\ online' = [online EXCEPT ![d] = TRUE]
  /\ sched' = [sched EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, pc, auth, view, lin, own,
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
  /\ sched' = [sched EXCEPT ![d] = TRUE]
  /\ retry' = [retry EXCEPT ![d] = FALSE]
  /\ reported' = IF Fixed("QH") THEN reported ELSE [reported EXCEPT ![d] = {}]
  /\ base' = [base EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<srv, rev, today, active, srvOps, receipt, ops, nextOp, online, pc, auth, pend,
                 cacheOps, Ghosts>>

DayPasses ==
  /\ used.day < MaxDay
  /\ used' = [used EXCEPT !.day = @ + 1]
  /\ today' = today + 1
  /\ UNCHANGED <<srv, rev, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

\* Another server writer moves a pending window by one day with a fresh revision.
ServerRewrite(t) ==
  /\ used.rewrite < MaxRewrite /\ srv[t].status = "pending"
  /\ used' = [used EXCEPT !.rewrite = @ + 1]
  /\ srv' = [srv EXCEPT ![t].start = @ + 1, ![t].rev = rev + 1]
  /\ rev' = rev + 1
  /\ ideal' = [ideal EXCEPT ![t] = @ + 1]
  /\ UNCHANGED <<today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, direct, drain, sched, retry, applied, appliedIds, told,
                 sent, cause, belief>>

\* QG: the reactivation trigger (M-ANCHOR S3) moves a Todo back in pending by the shifts it missed.
Reactivate(t) ==
  /\ Fixed("QG") /\ srv[t].status = "pending" /\ srv[t].missed # 0
  /\ srv' = [srv EXCEPT ![t].start = @ + srv[t].missed, ![t].missed = 0, ![t].rev = rev + 1]
  /\ rev' = rev + 1
  /\ UNCHANGED <<today, active, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own, pend,
                 cacheOps, base, reported, direct, drain, sched, retry, used, Ghosts>>

Deactivate(u) ==
  /\ used.deact < MaxDeactivate /\ u \in active
  /\ used' = [used EXCEPT !.deact = @ + 1]
  /\ active' = active \ {u}
  /\ UNCHANGED <<srv, rev, today, srvOps, receipt, ops, nextOp, online, pc, auth, view, lin, own,
                 pend, cacheOps, base, reported, direct, drain, sched, retry, Ghosts>>

DeviceNext(d) ==
  \/ UserShift(d) \/ UserToggle(d) \/ SyncOpWrite(d)
  \/ DrainStart(d) \/ RetryFires(d) \/ DrainPick(d)
  \/ Send(d, "direct") \/ Send(d, "drain") \/ Ack(d, "direct") \/ Ack(d, "drain")
  \/ DrainFail(d) \/ StoreResult(d)
  \/ DeliverTodos(d) \/ DeliverOps(d)

Next ==
  \/ \E d \in Devices : DeviceNext(d) \/ GoOffline(d) \/ GoOnline(d) \/ Restart(d)
  \/ DayPasses
  \/ \E t \in Todos : ServerRewrite(t) \/ Reactivate(t)
  \/ \E u \in Uids : Deactivate(u)

Spec == Init /\ [][Next]_vars

\* Liveness pass: each device step, GoOnline and the reactivation trigger are weakly fair, one by
\* one; fault actions are not.
Fairness ==
  /\ \A d \in Devices :
       /\ WF_vars(UserShift(d)) /\ WF_vars(UserToggle(d)) /\ WF_vars(SyncOpWrite(d))
       /\ WF_vars(DrainStart(d)) /\ WF_vars(RetryFires(d)) /\ WF_vars(DrainPick(d))
       /\ WF_vars(Send(d, "direct")) /\ WF_vars(Send(d, "drain"))
       /\ WF_vars(Ack(d, "direct")) /\ WF_vars(Ack(d, "drain"))
       /\ WF_vars(DrainFail(d)) /\ WF_vars(StoreResult(d))
       /\ WF_vars(DeliverTodos(d)) /\ WF_vars(DeliverOps(d)) /\ WF_vars(GoOnline(d))
  /\ \A t \in Todos : WF_vars(Reactivate(t))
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
       /\ ~drain[d].run /\ ~sched[d] /\ ~retry[d]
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

\* N1 QueueDrains (liveness, under LiveSpec): every op a user created reaches acknowledged or rejected.
QueueDrains == \A i \in OpIds : [](ops[i].kind # None => <>Settled(i))

\* Probes: each must be violated, or the invariants above could hold vacuously.
\* ProbeQuietAfterAll: some run ends quiet with every script step taken and an op applied.
ProbeQuietAfterAll == ~(Quiet /\ (\A d \in Devices : ~HasStep(d)) /\ \E i \in OpIds : applied[i] = 1)
ProbeNeverApplied == \A i \in OpIds : applied[i] = 0
=============================================================================
