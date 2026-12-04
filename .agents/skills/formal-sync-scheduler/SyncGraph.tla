----------------------------- MODULE SyncGraph -----------------------------
\* Edge export of SyncScheduler for the full state-graph replays (export-sync-graph.sh, design plan
\* steps 6 and 7). SyncScheduler is used unchanged: GraphNext is Next with each disjunct followed by
\* PrintT of the edge it took, and GraphInit is Init followed by PrintT of the initial state.
\*
\* VIEW View drops the eight ghosts (applied, appliedIds, told, sent, cause, belief, ideal, stamp). No guard
\* and no non-ghost update reads a ghost (only the Q03STAMP variant reads stamp, and FIX here excludes it), so states that differ only in ghosts have the same edges, and
\* TLC explores each distinct view once. Nothing printed reads a ghost, so the printed edges do not
\* depend on which state of a view TLC kept, nor on the worker count. The model has no step bound, so
\* unlike StateGraph.tla the view holds no step counter: a state is the same state at any depth.
\*
\* Printed lines (each one TLC string, so the converter reads it with JSON.parse):
\*   "H ## <header>"                       once, at ASSUME time: scenario, FIX, Todos, devices, scripts, budgets
\*   "I ## <state>"                        the initial state
\*   "E ## <state> ## <step> ## <outcome> ## <state after>"   one per edge TLC generates
\* A state is ToString(View): a record of every variable except the ghosts and subj (TRUE in every exported scenario).
\* step: "<action> <arg> <path> <choice>", "-" for an unused field. arg is the device, Todo or uid.
\*   Send: choice keep or lose when online (lose = the reply is lost after the server step), "-" offline.
\*   Ack: choice ok, or fail for an injected ack-transaction failure.
\* outcome: "-" except for Send, where it is the server's reply, lost or not:
\*   a shift (callable commitChainShift):  "200 ok <id>,<start>,<status>,<rev> ..." (rows of the moved Todos,
\*                                         in Rank order) or "<HTTP status> <callable status> <message>"
\*   a status op (client transaction):     "txn ok", "txn stale" or "txn permission"
\*   offline (no request left the device): "network"
EXTENDS SyncScheduler

\* The wire reply below is the code today's (FIX = {"Q09", "LC5", "LC5e", "OT", "LC5s", "LC5g"}). LC5e changes no reply, only
\* what the device does when the Rules deny its rejection write. LC5s enables the server sweep (GraphNext's Sweep step) and
\* LC5g changes no reply, only which op-doc reads a gone device's transaction may make; landed/Deactivate.cfg sets LC5g, no
\* landed cfg sets LC5s yet.
\* A fix step that adds a switch to FIX in the landed cfgs (QA, LC2, QC change replies) extends ShiftWire and StatusWire in
\* the same commit. LC5 maps an inactive parent's not_active_parent to permission-denied (index-todos.js commitChainShift
\* mapping). Q09 changes no wire text: the server still says window_end_before_today (lifecycle-shift.js:293-295,
\* index-todos.js:84); the client now classes it as past (TodoLifecycleAPIErrorMapping.swift:16-22).
ASSUME FIX \subseteq {"Q09", "LC5", "LC5e", "OT", "LC5s", "LC5g"}
\* No exported scenario holds a create (CreateDenied is checked, not exported): GraphNext has no UserCreate or
\* ArchiveSubject, Wire has no create reply, and subj, which only ArchiveSubject changes, stays TRUE, so View leaves it out.
ASSUME ~HasCreates
\* No landed scenario has a purge or a re-join: GraphNext, Wire, the Header budgets and the converter's enabledActions
\* leave out UserPurge and Rejoin. Add them there with the first such graph.
ASSUME MaxRejoin = 0 /\ Scenario # "PurgeOnly"

View == [srv |-> srv, rev |-> rev, today |-> today, active |-> active, srvOps |-> srvOps,
         receipt |-> receipt, ops |-> ops, nextOp |-> nextOp, online |-> online, pc |-> pc,
         auth |-> auth, view |-> view, lin |-> lin, own |-> own, pend |-> pend, cacheOps |-> cacheOps,
         base |-> base, reported |-> reported, direct |-> direct, drain |-> drain, sched |-> sched,
         retry |-> retry, used |-> used]

Sep == " ## "
N(i) == ToString(i)
RECURSIVE Words(_)
Words(s) == IF s = << >> THEN "" ELSE IF Len(s) = 1 THEN s[1] ELSE s[1] \o " " \o Words(Tail(s))
ByRank(S) == [k \in 1..Cardinality(S) |-> CHOOSE t \in S : Cardinality({c \in S : Rank[c] <= Rank[t]}) = k]

Header == [scenario |-> Scenario, fix |-> FIX, todos |-> [t \in Todos |-> Rank[t]],
           devices |-> [d \in Devices |-> Uid[d]], script |-> Script,
           initStart |-> InitStart, initStatus |-> InitStatus, today0 |-> Today0,
           budgets |-> [loss |-> MaxLoss, ackFail |-> MaxAckFail, restart |-> MaxRestart, day |-> MaxDay,
                        rewrite |-> MaxRewrite, deact |-> MaxDeactivate, offline |-> MaxOffline,
                        otherDenial |-> MaxOtherDenial]]
ASSUME PrintT("H" \o Sep \o ToString(Header))

\* commitChainShift's reply, by the first ShiftEval branch that holds (no ghost is read). Callable
\* statuses as HTTP: failed-precondition and invalid-argument 400, internal 500 (callableError,
\* index-shared.js:15-27: an unmapped reason becomes internal; with LC5, not_active_parent is permission-denied, 403).
RowText(c) == c \o "," \o N(srv'[c].start) \o "," \o srv'[c].status \o "," \o N(srv'[c].rev)
ShiftWire(i) ==
  LET o == ops[i]
      t == o.todo
      suffix == SuffixOf(SrvRows, t)
      scopeOk == IF o.kind = "chain" THEN o.ids = suffix \/ o.ids = PendingOf(SrvRows) ELSE o.ids = {t}
      scope == IF o.kind = "chain" THEN suffix ELSE {t}
      w == CASE Uid[o.dev] \notin active ->
                  IF Fixed("LC5") THEN [out |-> "permission", text |-> "403 permission-denied not_active_parent"]
                  ELSE [out |-> "internal", text |-> "500 internal The operation could not be completed."]
           []   srv[t].status # "pending" -> [out |-> "stale", text |-> "400 failed-precondition target_not_pending"]
           []   ~scopeOk -> [out |-> "invalid", text |-> "400 invalid-argument incomplete_chain_scope"]
           []   \E c \in scope : srv[c].rev # o.exp[c] -> [out |-> "stale", text |-> "400 failed-precondition stale_updated_at"]
           []   \E c \in scope : srv[c].start + o.delta < today ->
                  [out |-> IF Fixed("Q09") THEN "past" ELSE "stale",
                   text |-> "400 failed-precondition window_end_before_today"]
           []   OTHER -> LET rs == ByRank(scope) IN
                  [out |-> "ok", text |-> "200 ok " \o Words([k \in DOMAIN rs |-> RowText(rs[k])])]
  \* Send's DenyChoice, read back from used: an active parent refused for a reason that is not membership.
  IN IF used'.deny > used.deny THEN "403 permission-denied actor_member_mismatch"
     \* OT: after the membership checks, a rejected op doc refuses the shift (chain-shift.js).
     ELSE IF Fixed("OT") /\ srvOps[i].st = "rejected" /\ Uid[o.dev] \in active
          /\ ~(Fixed("QA") /\ receipt[i] # NoReceipt)
     THEN "400 failed-precondition operation_terminal"
     ELSE IF Assert(w.out = ShiftEval(i, today).out, <<"SyncGraph ShiftWire disagrees with ShiftEval", i, w.out>>) THEN w.text ELSE ""
\* clientLifecycleMutation: Rules refuse an inactive parent; transitionFields refuses a status change.
StatusWire(i) ==
  LET o == ops[i]
      out == CASE Uid[o.dev] \notin active -> "permission" [] srv[o.todo].status # o.cur -> "stale" [] OTHER -> "ok"
  \* Send's DenyChoice widened to status ops (a Rules denial of an active parent's write). No landed cfg can reach it
  \* (landed/ has MaxOtherDenial > 0 only in Deactivate.cfg, a ShiftOnly script), so there is no wire text: a cfg that did
  \* would fail here instead of exporting a "txn ok/stale/permission" that the replays would misread.
  IN IF Assert(used'.deny = used.deny, <<"SyncGraph StatusWire: a status denial has no wire text, no landed cfg reaches it", i>>)
        /\ Assert(out = StatusEval(i).out, <<"SyncGraph StatusWire disagrees with StatusEval", i, out>>)
     THEN "txn " \o out ELSE ""

Wire(d, p) ==
  LET i == Slot(d, p).op IN
  IF ~online[d] THEN "network" ELSE IF ops[i].kind \in ShiftKinds THEN ShiftWire(i) ELSE StatusWire(i)

Step(a, x, p, c) == a \o " " \o x \o " " \o p \o " " \o c
\* The variables the step changed, with their new values (an empty function, << >>, for none).
Changed == LET a == View b == View' IN [k \in {x \in DOMAIN a : a[x] # b[x]} |-> b[k]]
Emit(step, out) == PrintT("E" \o Sep \o step \o Sep \o out \o Sep \o ToString(Changed))
Dev(a, d) == Emit(Step(a, d, "-", "-"), "-")
SendChoice(d) == IF ~online[d] THEN "-" ELSE IF used'.loss > used.loss THEN "lose"
                 ELSE IF used'.deny > used.deny THEN "deny" ELSE "keep"
AckChoice == IF used'.ackFail > used.ackFail THEN "fail" ELSE "ok"

GraphInit == Init /\ PrintT("I" \o Sep \o ToString(View))

\* Next, disjunct by disjunct, with each step printed after its successor is fixed. Send and Ack keep
\* their own \E over the fault choice; the choice is read back from used.
GraphNext ==
  /\ PrintT("S" \o Sep \o ToString(View))
  /\ \/ \E d \in Devices :
          \/ UserShift(d) /\ Dev("UserShift", d)
          \/ UserToggle(d) /\ Dev("UserToggle", d)
          \/ SyncOpWrite(d) /\ Dev("SyncOpWrite", d)
          \/ DrainStart(d) /\ Dev("DrainStart", d)
          \/ RetryFires(d) /\ Dev("RetryFires", d)
          \/ DrainPick(d) /\ Dev("DrainPick", d)
          \/ \E p \in {"direct", "drain"} : Send(d, p) /\ Emit(Step("Send", d, p, SendChoice(d)), Wire(d, p))
          \/ \E p \in {"direct", "drain"} : Ack(d, p) /\ Emit(Step("Ack", d, p, AckChoice), "-")
          \/ DrainFail(d) /\ Dev("DrainFail", d)
          \/ StoreResult(d) /\ Dev("StoreResult", d)
          \/ DeliverTodos(d) /\ Dev("DeliverTodos", d)
          \/ DeliverOps(d) /\ Dev("DeliverOps", d)
          \/ GoOffline(d) /\ Dev("GoOffline", d)
          \/ GoOnline(d) /\ Dev("GoOnline", d)
          \/ Restart(d) /\ Dev("Restart", d)
     \/ DayPasses /\ Emit(Step("DayPasses", "-", "-", "-"), "-")
     \/ \E t \in Todos : \/ ServerRewrite(t) /\ Emit(Step("ServerRewrite", t, "-", "-"), "-")
                         \/ Reactivate(t) /\ Emit(Step("Reactivate", t, "-", "-"), "-")
     \/ \E u \in Uids : \/ Deactivate(u) /\ Emit(Step("Deactivate", u, "-", "-"), "-")
                        \/ Sweep(u) /\ Emit(Step("Sweep", u, "-", "-"), "-")
=============================================================================
