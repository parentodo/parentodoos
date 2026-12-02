------------------------- MODULE RescheduleCoordinator -------------------------
\* Code-level model of RescheduleCoordinator notification rescheduling. Code lines cite origin/dev/build at
\* 0075bc54; the covered files are unchanged at the sync commit in coverage.txt. A pass is performReschedule;
\* passes interleave only where the code awaits (permission query, each OS add, the reconciliationTail chain,
\* the denied-path tail await). Activation is split into loading and ready (H1), PRIO switches the replay-graph
\* executor order (D2), the unseen ghost carries NoLostChange (D3), S7 always links its drop (D5), and the
\* process relaunch with a persisted OS queue, the day change and the background refresh (H2) are modelled.
\* FIX and REFRESH select the code's fixes: S6 (ctxInTail), S7 (dropInTail), S8 (REFRESH = "gated"), S8b
\* (keepAtLaunch) and Q-F4 (dayArm) have landed; FIX = {} and REFRESH = "none" are the code before them. SKILL.md has the map.
EXTENDS Naturals, FiniteSets, Sequences

CONSTANTS NTodos,         \* number of Todos (1..3)
          MaxPasses,      \* performReschedule calls started (debounce, foreground or refresh)
          MaxChanges,     \* Todo changes the store publishes
          MaxResets,      \* resetSession with no new session (sign-out, family left, nil-session task)
          MaxFlips,       \* OS permission flips
          MaxAddFail,     \* addNotification throws
          MaxDays,        \* day changes (one-shots fire, every request's trigger moves)
          MaxRelaunch,    \* process deaths followed by a cold launch (the OS queue survives)
          FIX,            \* subset of {"ctxInTail", "dropInTail", "keepAtLaunch", "dayArm"}: S6, S7, S8b, Q-F4
          REFRESH,        \* "none" (code today: never registered) or "gated" (lane: S8)
          PRIO            \* TRUE: a ready internal continuation runs before any external step (replay graphs)

TodoSeq == SubSeq(<<"t1", "t2", "t3">>, 1, NTodos)
Todos == {TodoSeq[i] : i \in 1..Len(TodoSeq)}
IdOrder == <<"B">> \o TodoSeq            \* allocated order: fixed pool (briefing) before dynamic (promoted)
Vals == {"brief", "promo", "off"}
Off == [t \in Todos |-> "off"]
Running == {"perm", "deniedWait", "queued", "adding", "post", "postDeniedWait", "dropQueued", "postDropQueued"}

VARIABLES world, snap, sess, gen, debounce, perm, live, claimed, ident, cleanupDone, cleanups,
          pass, tail, started, changes, resets, flips, addFails, fresh, lastCommitClean, unseen,
          day, dayUnseen, refreshArmed, refreshSinceDay, bg, left, relaunches, seen

vars == <<world, snap, sess, gen, debounce, perm, live, claimed, ident, cleanupDone, cleanups,
          pass, tail, started, changes, resets, flips, addFails, fresh, lastCommitClean, unseen,
          day, dayUnseen, refreshArmed, refreshSinceDay, bg, left, relaunches, seen>>
ghosts == <<fresh, lastCommitClean, unseen, dayUnseen, refreshSinceDay, left>>

\* Requests the code derives from (open Todos, now): one briefing request whose body lists its Todos, one
\* request per promoted Todo. The day is part of every request's identity (trigger date, promoted id).
Desired(s, d) ==
    LET br == {t \in Todos : s[t] = "brief"}
    IN  (IF br = {} THEN {} ELSE {[id |-> "B", body |-> br, day |-> d]})
        \cup {[id |-> t, body |-> {}, day |-> d] : t \in {u \in Todos : s[u] = "promo"}}
IdsOf(S) == {r.id : r \in S}
Strip(S) == {[id |-> r.id, body |-> r.body, day |-> r.day] : r \in S}
Tag(S, g) == {[id |-> r.id, body |-> r.body, day |-> r.day, sess |-> g] : r \in S}
LastOrZero(q) == IF q = <<>> THEN 0 ELSE q[Len(q)]

NoPass == [pc |-> "idle", kind |-> "none", csess |-> "out", ctx |-> Off, cday |-> 0, cgen |-> 0, adds |-> <<>>,
           committed |-> {}, req |-> {}, waitFor |-> 0, clean |-> TRUE]

\* A cold launch. A background launch (only possible once the refresh is registered) finds the previous
\* process's queue still in the OS.
Init ==
    /\ world \in [Todos -> Vals]
    /\ snap = Off /\ sess = "out" /\ gen = 1 /\ debounce = FALSE
    /\ perm = "auth"
    /\ bg \in (IF REFRESH = "none" THEN {FALSE} ELSE BOOLEAN)
    /\ live = (IF bg THEN Tag(Desired(world, 0), 0) ELSE {})
    /\ left = live
    /\ claimed = {} /\ ident = {}
    /\ cleanupDone = FALSE /\ cleanups = 0
    /\ pass = [p \in 1..MaxPasses |-> NoPass]
    /\ tail = <<>> /\ started = 0
    /\ changes = 0 /\ resets = 0 /\ flips = 0 /\ addFails = 0 /\ relaunches = 0
    /\ fresh = FALSE /\ lastCommitClean = TRUE /\ unseen = FALSE
    /\ day = 0 /\ dayUnseen = FALSE
    /\ refreshArmed = (REFRESH # "none") /\ refreshSinceDay = FALSE
    /\ seen = FALSE

TailDone(q) == IF q = 0 THEN TRUE ELSE pass[q].pc \in {"post", "postDeniedWait", "postDropQueued", "done", "dead"}

\* Internal steps: continuations made ready by a link ending. PRIO = TRUE runs them before any external
\* step (the order the Swift driver can produce, because it settles before every release). PRIO = FALSE lets
\* any step run first (probe P-c: an OS reply enqueued before the task ended runs before its waiter).
InternalReady ==
    \E p \in 1..MaxPasses :
        \/ pass[p].pc \in {"deniedWait", "postDeniedWait"} /\ TailDone(pass[p].waitFor)
        \/ tail # <<>> /\ Head(tail) = p /\ pass[p].pc \in {"queued", "dropQueued", "postDropQueued"}
Ext == PRIO => ~InternalReady

\* ---- environment ----
\* resetSession's queue (RescheduleCoordinator.resetSession). S8b (keepAtLaunch): before any session existed in
\* this process, a reset that is not a sign-out keeps the queue the last process left; the first ready pass's
\* launch wipe clears it before it adds; the delivered notifications stay too (owner Q9, 2026-11-25: keep the tray).
\* Otherwise the queue and the delivered notifications are cleared. left
\* tracks the queue a background launch found until this process had a session or a sign-out.
KeepsQueue(signedOut) == "keepAtLaunch" \in FIX /\ ~seen /\ ~signedOut
ResetQueue(signedOut) ==
    IF KeepsQueue(signedOut) THEN UNCHANGED <<live, left>>
    ELSE live' = {} /\ left' = (IF seen \/ signedOut THEN {} ELSE left)

\* activateSession runs clearSession: new generation, claims cleared, debounce cancelled; the OS queue is
\* cleared unless this is the process's first session (S8b, ResetQueue). The session is set but not ready: isReady needs
\* briefingConfigReady (:127-129), which loadBriefingConfig sets after its await (:139-152).
\* ParentodoApp.swift:306-309: activate, await requestPermissionIfNeeded, await loadBriefingConfig.
ActivateSession ==
    /\ Ext
    /\ sess = "out"
    /\ sess' = "loading" /\ gen' = gen + 1 /\ snap' = Off /\ debounce' = FALSE
    /\ claimed' = {} /\ fresh' = FALSE /\ unseen' = FALSE /\ seen' = TRUE
    /\ ResetQueue(FALSE)
    /\ UNCHANGED <<world, perm, ident, cleanupDone, cleanups, pass, tail, started, changes, resets, flips,
                   addFails, lastCommitClean, day, dayUnseen, refreshArmed, refreshSinceDay, bg, relaunches>>

\* ParentodoApp.swift:311 updateNotificationSnapshot -> updateSnapshot (RescheduleCoordinator.swift:131-136):
\* ready now, the store's Todos copied, the debounce armed. The generation does not change.
SessionReady ==
    /\ Ext
    /\ sess = "loading"
    /\ sess' = "ready" /\ snap' = world /\ debounce' = TRUE /\ unseen' = TRUE /\ fresh' = FALSE
    /\ UNCHANGED <<world, gen, perm, live, claimed, ident, cleanupDone, cleanups, pass, tail, started, changes,
                   resets, flips, addFails, lastCommitClean, day, dayUnseen, refreshArmed, refreshSinceDay, bg,
                   left, relaunches, seen>>

\* FamilyDataStore publishes a change (todosRevision, ParentodoApp.swift:219-221); updateSnapshot copies it
\* only when ready and re-arms the debounce (:132-135).
Change(t, v) ==
    /\ Ext
    /\ changes < MaxChanges /\ world[t] # v
    /\ world' = [world EXCEPT ![t] = v] /\ changes' = changes + 1 /\ fresh' = FALSE
    /\ IF sess = "ready" THEN snap' = world' /\ debounce' = TRUE /\ unseen' = TRUE
                         ELSE UNCHANGED <<snap, debounce, unseen>>
    /\ UNCHANGED <<sess, gen, perm, live, claimed, ident, cleanupDone, cleanups, pass, tail, started,
                   resets, flips, addFails, lastCommitClean, day, dayUnseen, refreshArmed, refreshSinceDay, bg,
                   left, relaunches, seen>>

\* resetSession with no new session: a sign-out (signedOut: the user id changing from a user, or the main flow
\* leaving for login or onboarding; owner Q2/Q10, 2026-11-25: also the launch's session check finding no valid
\* session, launchSessionChecked, which clears the queue and keeps the tray) or a nil session
\* (configureNotificationSession, and the user id arriving at launch), which also runs at every launch before the
\* store loads. A screen alone (start shown before the session check returns) is not a Reset.
Reset(signedOut) ==
    /\ Ext
    /\ resets < MaxResets
    /\ resets' = resets + 1 /\ gen' = gen + 1 /\ sess' = "out" /\ snap' = Off /\ debounce' = FALSE
    /\ claimed' = {} /\ fresh' = FALSE /\ unseen' = FALSE
    /\ ResetQueue(signedOut)
    /\ UNCHANGED <<world, perm, ident, cleanupDone, cleanups, pass, tail, started, changes, flips, addFails,
                   lastCommitClean, day, dayUnseen, refreshArmed, refreshSinceDay, bg, relaunches, seen>>

FlipPerm ==
    /\ Ext
    /\ flips < MaxFlips
    /\ perm' = (IF perm = "auth" THEN "denied" ELSE "auth")
    \* A refusal that lands while a pass runs must be honoured by that pass (RescheduleCoordinator+Scheduling.swift:53-54).
    /\ flips' = flips + 1
    /\ fresh' = (perm' = "denied" /\ \E p \in 1..MaxPasses : pass[p].pc \in Running)
    /\ UNCHANGED <<world, snap, sess, gen, debounce, live, claimed, ident, cleanupDone, cleanups, pass, tail,
                   started, changes, resets, addFails, lastCommitClean, unseen, day, dayUnseen, refreshArmed,
                   refreshSinceDay, bg, left, relaunches, seen>>

\* Midnight: every one-shot of the day has fired and left the OS queue; claims are not re-read (L5). Nothing
\* in the code starts a pass for it (FamilyDataStore.swift:211-226 recomputes, todosRevision does not move).
Midnight ==
    /\ Ext
    /\ day < MaxDays
    /\ day' = day + 1 /\ live' = {} /\ left' = {} /\ dayUnseen' = TRUE /\ refreshSinceDay' = FALSE /\ fresh' = FALSE
    \* Q-F4 (dayArm): the coordinator observes the day change and arms the debounce in a ready session. A running
    \* process, background-launched or not, gets the notification; a suspended one gets it only when it resumes,
    \* which the model does not have: DayRefreshSuspended (no dayArm) checks that the refresh carries the day then.
    /\ debounce' = (debounce \/ ("dayArm" \in FIX /\ sess = "ready"))
    /\ UNCHANGED <<world, snap, sess, gen, perm, claimed, ident, cleanupDone, cleanups, pass, tail,
                   started, changes, resets, flips, addFails, lastCommitClean, unseen, refreshArmed, bg, relaunches, seen>>

\* The process dies; a cold launch follows. Statics reset (claims, identity cache, launch-wipe flag, the
\* tail), passes die, the OS queue and the submitted refresh request survive. With the refresh registered,
\* the launch may be a background launch, and S8 submits the next refresh at launch.
Relaunch ==
    /\ Ext
    /\ relaunches < MaxRelaunch
    /\ relaunches' = relaunches + 1
    /\ bg' \in (IF REFRESH = "none" THEN {FALSE} ELSE BOOLEAN)
    /\ left' = live
    /\ pass' = [p \in 1..MaxPasses |-> IF pass[p].pc \in Running THEN [pass[p] EXCEPT !.pc = "dead"] ELSE pass[p]]
    /\ tail' = <<>> /\ claimed' = {} /\ ident' = {} /\ cleanupDone' = FALSE /\ cleanups' = 0
    /\ sess' = "out" /\ snap' = Off /\ debounce' = FALSE /\ gen' = gen + 1
    /\ fresh' = FALSE /\ unseen' = FALSE /\ lastCommitClean' = TRUE
    /\ refreshArmed' = (refreshArmed \/ REFRESH # "none") /\ seen' = FALSE
    /\ UNCHANGED <<world, perm, live, started, changes, resets, flips, addFails, day, dayUnseen, refreshSinceDay>>

\* The user opens the app (scenePhase .active).
EnterForeground ==
    /\ Ext
    /\ bg /\ bg' = FALSE
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, live, claimed, ident, cleanupDone, cleanups, pass, tail,
                   started, changes, resets, flips, addFails, fresh, lastCommitClean, unseen, day, dayUnseen,
                   refreshArmed, refreshSinceDay, left, relaunches, seen>>

\* ---- a pass: performReschedule ----
\* Debounce fire (RescheduleCoordinator.swift:156-165), rescheduleOnForeground (:169-175, MainTabView.swift:77-80)
\* or the refresh handler. Context captured first (RescheduleCoordinator+Scheduling.swift:43), then the one-time launch wipe
\* (:44, :57-61), then the permission await (:45).
StartPass(kind) ==
    /\ started < MaxPasses
    /\ LET p == started + 1 IN
       pass' = [pass EXCEPT ![p] = [NoPass EXCEPT !.pc = "perm", !.kind = kind, !.csess = sess, !.ctx = snap, !.cday = day, !.cgen = gen]]
    /\ started' = started + 1 /\ debounce' = FALSE /\ fresh' = TRUE /\ unseen' = FALSE /\ dayUnseen' = FALSE
    /\ IF ~cleanupDone THEN live' = {} /\ cleanupDone' = TRUE /\ cleanups' = cleanups + 1
                       ELSE UNCHANGED <<live, cleanupDone, cleanups>>
    /\ UNCHANGED <<world, snap, sess, gen, perm, claimed, ident, tail, changes, resets, flips, addFails,
                   lastCommitClean, day, bg, left, relaunches, seen>>

Start(kind) ==
    /\ Ext
    /\ kind = "debounce" => debounce
    /\ kind = "foreground" => ~bg
    /\ StartPass(kind)
    /\ UNCHANGED <<refreshSinceDay, refreshArmed, seen>>

\* S8 (landed): BackgroundTaskRegistrar.start in ParentodoApp.init registers the handler and submits a request;
\* the handler submits the next request first (BackgroundTaskRegistrar.handleRefresh), waits for the session to be
\* ready (bounded, RescheduleCoordinator.rescheduleWhenReady), runs one pass and completes the BG task only after the
\* pass ends. Not ready by the deadline: no pass, no launch wipe. The model's RefreshFire takes the ready check at once.
RefreshFire ==
    /\ Ext
    /\ refreshArmed
    /\ refreshArmed' = TRUE
    /\ refreshSinceDay' = (refreshSinceDay \/ sess = "ready")
    /\ IF sess = "ready"
       THEN StartPass("refresh")
       ELSE UNCHANGED <<pass, started, debounce, fresh, unseen, dayUnseen, live, cleanupDone, cleanups>>
    /\ UNCHANGED <<world, snap, sess, gen, perm, claimed, ident, tail, changes, resets, flips, addFails,
                   lastCommitClean, day, bg, left, relaunches, seen>>

DropNow == live' = {r \in live : r.id \notin claimed} /\ claimed' = {}


\* The denied branch of permissionAllowsScheduling (RescheduleCoordinator.swift:210-222).
\* Before S7: await Self.reconciliationTail?.value, then drop. tail = <<>> means the tail is nil or has
\* finished; awaiting a finished Task does not yield (probe P-b), so the drop runs in this step.
\* S7 (dropInTail, always link, landed): append a Task that awaits the previous tail and then drops; the drop
\* is always a later internal step, even on an idle chain.
DeniedPath(p, waitPc, linkPc) ==
    IF "dropInTail" \in FIX
    THEN pass' = [pass EXCEPT ![p].pc = linkPc] /\ tail' = Append(tail, p) /\ UNCHANGED <<live, claimed>>
    ELSE IF tail = <<>>
    THEN pass' = [pass EXCEPT ![p].pc = "done"] /\ DropNow /\ UNCHANGED tail
    ELSE pass' = [pass EXCEPT ![p].pc = waitPc, ![p].waitFor = LastOrZero(tail)] /\ UNCHANGED <<tail, live, claimed>>

\* The first permissionAllowsScheduling returns (RescheduleCoordinator+Scheduling.swift:45). Allowed: reconcile() links into the
\* tail (RescheduleCoordinator+Reconciliation.swift:44-50).
PermReturn(p) ==
    /\ Ext
    /\ pass[p].pc = "perm"
    /\ IF perm = "denied"
       THEN DeniedPath(p, "deniedWait", "dropQueued")
       ELSE pass' = [pass EXCEPT ![p].pc = "queued"] /\ tail' = Append(tail, p) /\ UNCHANGED <<live, claimed>>
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, ident, cleanupDone, cleanups, started, changes, resets,
                   flips, addFails, fresh, lastCommitClean, unseen, day, dayUnseen, refreshArmed, refreshSinceDay,
                   bg, left, relaunches, seen>>

\* Before S7: dropScheduledClaims once the awaited tail finished.
Drop(p) ==
    /\ pass[p].pc \in {"deniedWait", "postDeniedWait"} /\ TailDone(pass[p].waitFor)
    /\ DropNow
    /\ pass' = [pass EXCEPT ![p].pc = "done"]
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, ident, cleanupDone, cleanups, tail, started, changes,
                   resets, flips, addFails, fresh, lastCommitClean, unseen, day, dayUnseen, refreshArmed,
                   refreshSinceDay, bg, left, relaunches, seen>>

\* S7: the drop link reaches the head of the chain (RescheduleCoordinator.swift:216-219).
LinkedDrop(p) ==
    /\ tail # <<>> /\ Head(tail) = p /\ pass[p].pc \in {"dropQueued", "postDropQueued"}
    /\ DropNow /\ tail' = Tail(tail) /\ pass' = [pass EXCEPT ![p].pc = "done"]
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, ident, cleanupDone, cleanups, started, changes, resets,
                   flips, addFails, fresh, lastCommitClean, unseen, day, dayUnseen, refreshArmed, refreshSinceDay,
                   bg, left, relaunches, seen>>

\* The claim commit runs in the same MainActor job as the last add's guard (RescheduleCoordinator+Reconciliation.swift:64-78).
CommitNow(committed, req, clean) ==
    /\ claimed' = committed
    /\ ident' = {x \in req : x.id \in committed}
    /\ lastCommitClean' = clean
    /\ tail' = Tail(tail)

\* The serialized task starts once the previous link ended (RescheduleCoordinator+Reconciliation.swift:50-56): generation guard
\* (:54), plan (:55, :66), removals (:67). Without S6 the plan comes from the context captured at Start.
\* S6 (ctxInTail, landed): the Todos and now are read here; the generation stays the one captured at Start
\* (RescheduleCoordinator+Scheduling.swift:43).
ReconcileStart(p) ==
    /\ tail # <<>> /\ Head(tail) = p /\ pass[p].pc = "queued"
    /\ IF pass[p].cgen # gen
       THEN pass' = [pass EXCEPT ![p].pc = "post"] /\ tail' = Tail(tail)
            /\ UNCHANGED <<live, ident, claimed, lastCommitClean>>
       ELSE LET req    == IF "ctxInTail" \in FIX THEN Desired(snap, day) ELSE Desired(pass[p].ctx, pass[p].cday)
                ident0 == IF claimed = {} THEN {} ELSE ident
                stable == {r \in req : r.id \in claimed /\ r \in ident0}
                toRem  == (claimed \ IdsOf(req)) \cup ((claimed \cap IdsOf(req)) \ IdsOf(stable))
                addIds == IdsOf(req \ stable)
                order  == SelectSeq(IdOrder, LAMBDA i : i \in addIds)
                adds   == [k \in 1..Len(order) |-> CHOOSE r \in req : r.id = order[k]]
            IN  /\ live' = {r \in live : r.id \notin toRem}
                /\ IF adds = <<>>
                   THEN /\ pass' = [pass EXCEPT ![p].pc = "post", ![p].committed = IdsOf(stable), ![p].req = req]
                        /\ CommitNow(IdsOf(stable), req, TRUE)
                   ELSE /\ ident' = ident0
                        /\ pass' = [pass EXCEPT ![p].pc = "adding", ![p].adds = adds, ![p].committed = IdsOf(stable),
                                                ![p].req = req]
                        /\ UNCHANGED <<tail, claimed, lastCommitClean>>
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, cleanupDone, cleanups, started, changes, resets, flips,
                   addFails, fresh, unseen, day, dayUnseen, refreshArmed, refreshSinceDay, bg, left, relaunches, seen>>

\* One addNotification returns or throws (RescheduleCoordinator+Reconciliation.swift:63, :147-158), then the generation guard
\* (:64-69: remove the in-flight identifier and return). The OS replaces a request with the same identifier.
AddReturn(p, ok) ==
    /\ Ext
    /\ pass[p].pc = "adding" /\ pass[p].adds # <<>>
    /\ ~ok => addFails < MaxAddFail
    /\ LET r     == Head(pass[p].adds)
           rec   == [id |-> r.id, body |-> r.body, day |-> r.day, sess |-> pass[p].cgen]
           after == IF ok THEN {x \in live : x.id # r.id} \cup {rec} ELSE live
       IN  IF pass[p].cgen # gen
           THEN /\ live' = {x \in after : x.id # r.id}
                /\ pass' = [pass EXCEPT ![p].pc = "post", ![p].adds = <<>>]
                /\ tail' = Tail(tail)
                /\ UNCHANGED <<claimed, ident, lastCommitClean>>
           ELSE LET com == IF ok THEN pass[p].committed \cup {r.id} ELSE pass[p].committed
                    cl  == pass[p].clean /\ ok
                IN  /\ live' = after
                    /\ IF Tail(pass[p].adds) = <<>>
                       THEN /\ pass' = [pass EXCEPT ![p].pc = "post", ![p].adds = <<>>, ![p].committed = com, ![p].clean = cl]
                            /\ CommitNow(com, pass[p].req, cl)
                       ELSE /\ pass' = [pass EXCEPT ![p].adds = Tail(pass[p].adds), ![p].committed = com, ![p].clean = cl]
                            /\ UNCHANGED <<tail, claimed, ident, lastCommitClean>>
    /\ addFails' = IF ok THEN addFails ELSE addFails + 1
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, cleanupDone, cleanups, started, changes, resets, flips,
                   fresh, unseen, day, dayUnseen, refreshArmed, refreshSinceDay, bg, left, relaunches, seen>>

\* The trailing permissionAllowsScheduling (RescheduleCoordinator+Scheduling.swift:54).
PostPerm(p) ==
    /\ Ext
    /\ pass[p].pc = "post"
    /\ IF perm = "denied"
       THEN DeniedPath(p, "postDeniedWait", "postDropQueued")
       ELSE pass' = [pass EXCEPT ![p].pc = "done"] /\ UNCHANGED <<live, claimed, tail>>
    /\ UNCHANGED <<world, snap, sess, gen, debounce, perm, ident, cleanupDone, cleanups, started, changes, resets,
                   flips, addFails, fresh, lastCommitClean, unseen, day, dayUnseen, refreshArmed, refreshSinceDay,
                   bg, left, relaunches, seen>>

Internal == \E p \in 1..MaxPasses : Drop(p) \/ ReconcileStart(p) \/ LinkedDrop(p)
\* Every external action starts with Ext, so TLC names each step in a trace.
External ==
    \/ ActivateSession \/ SessionReady \/ (\E so \in BOOLEAN : Reset(so)) \/ FlipPerm \/ Midnight \/ Relaunch \/ EnterForeground
    \/ \E t \in Todos, v \in Vals : Change(t, v)
    \/ \E k \in {"debounce", "foreground"} : Start(k)
    \/ RefreshFire
    \/ \E p \in 1..MaxPasses : PermReturn(p) \/ PostPerm(p) \/ \E ok \in BOOLEAN : AddReturn(p, ok)
Next == Internal \/ External

-----------------------------------------------------------------------------
\* No pass in flight and no debounce armed.
Quiescent == ~debounce /\ \A p \in 1..MaxPasses : pass[p].pc \notin Running
LiveNow == {r \in live : r.sess = gen}

\* I1 every state: a Todo is never in a live briefing body and in its own live request at once.
NoDuplicateChannel ==
    \A t \in Todos : ~( (\E r \in live : r.id = t) /\ (\E r \in live : r.id = "B" /\ t \in r.body) )
\* I2 at rest in a session, once the day is seen: the claims are exactly the OS queue. Before a session
\* exists after a launch, the OS still holds the previous process's queue and the claims are empty.
QuiescentClaimsMatchOS == (Quiescent /\ sess = "ready" /\ ~dayUnseen) => claimed = IdsOf(live)
\* I3 at rest: nothing of an earlier session is queued. Without a session only the queue the previous process
\* left may remain (a launch); a reset (sign-out) leaves nothing.
QuiescentSessionIsolation == Quiescent => (live = LiveNow \/ (sess \in {"out", "loading"} /\ live = left))
\* I4 at rest after a pass that saw the last change, allowed, no failed add: OS queue = desired.
QuiescentExactMatch ==
    (Quiescent /\ fresh /\ perm = "auth" /\ lastCommitClean /\ sess # "loading")
        => Strip(live) = Desired(IF sess = "ready" THEN world ELSE Off, day)
\* I5 at rest after a pass that saw a refusal: nothing claimed, nothing queued.
QuiescentDeniedEmpty == (Quiescent /\ fresh /\ perm = "denied") => (claimed = {} /\ live = {})
\* I6 the launch wipe runs at most once per process.
LaunchCleanupOnce == cleanups <= 1
\* I7 at rest, no store change or readiness went without a pass after it (D3).
NoLostChange == Quiescent => ~unseen
\* I8 at rest in a ready session, a day change no pass has seen still has a refresh coming, and no refresh
\* has run in this state of the session without starting a pass (H2).
NoLostDay == (Quiescent /\ sess = "ready" /\ dayUnseen) => (refreshArmed /\ ~refreshSinceDay)
\* I9 while a background launch has no ready session, the queue is exactly what is left of the last process's
\* queue: no pass adds to it or removes from it blind (H2, N1). A sign-out, or a reset after this process had a
\* session, may still clear it; left records that clear, so the invariant allows it (review fsched-pins finding 3).
NoBlindWipe == (bg /\ sess \in {"out", "loading"}) => live = left
\* I10 a ready session in a running process never rests on a day it has not planned for (Q-F4).
NoStaleDayWhileReady == (Quiescent /\ sess = "ready") => ~dayUnseen

\* VIEW for the state-graph export: the state without ghosts.
GraphView == <<world, snap, sess, gen, debounce, perm, live, claimed, ident, cleanupDone, cleanups, pass, tail,
               started, changes, resets, flips, addFails, day, refreshArmed, bg, relaunches, seen>>

\* cfg CONSTRAINT for CodeTodayRace: only passes started in a ready session, so F1 shows apart from H1.
OnlyReadyStarts == \A p \in 1..MaxPasses : pass[p].pc = "idle" \/ pass[p].csess = "ready"
=============================================================================