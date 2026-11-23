--------------------------- MODULE GuideGeneration ---------------------------
\* M-GUIDE pass L: the lifecycle of Guide schedule generation (design-mguide-v2.md section 4).
\* SKELETON (plan step 9): state and actions with the six fix flags and the four cfgs. NO INVARIANTS YET (step 11).
\* It exists to measure the state space (distinct, generated, seconds, edges) before any invariant is written.
\*
\* Windows come only from GuideTable.tla (a literal table). No action computes a date.
\* Round 2 (2026-11-23): finalize writes only window, rule and version (lifecycle.js:155-163); resume re-plans as the
\* code does (guide-upgrade-apply.js:98-141, :190-219, :324-346); drain stamps the subscription version; Tap plans
\* from the app bundle (v1 or v2 in the upgrade family); the create trigger reads the create snapshot.
\* Every action follows the decided rule when its flag is TRUE and the code as read (design 4.3) when it is FALSE.
\*   Q11Filter         GR-03/GR-04  drain creates only items whose end >= drain today; the count uses end, not start
\*   ResubRefuse       GR-05        a different anchor is refused with anchor_mismatch on tap and on drain
\*   UpgradeSkipsEnded GR-06c       an upgrade adds only v2 items whose end >= the server today
\*   FinalizerRereads  GR-06a/b     the finalizer plans against each Todo as it is at finalize (LC-G2)
\*   InactiveSkip      GR-07        no upgrade of an unsubscribed subscription
\*   ReanchorOnCreate  GR-08b       the create trigger puts a pending unpinned Todo on Table(anchor, rule, offset)
\*
\* Scenarios: one family per cfg (create, resub, upgrade); codetoday.cfg takes all three families with every flag
\* FALSE, so it is each decided cfg run against the code. Days count from 2031-01-01 (GuideTable.tla).
EXTENDS Naturals, Integers, FiniteSets, TLC, GuideTable

CONSTANTS Scenarios,
          Q11Filter, ResubRefuse, UpgradeSkipsEnded, FinalizerRereads, InactiveSkip, ReanchorOnCreate,
          MaxCreate, MaxResub, MaxUpgrade

Items   == {"i1", "i2", "i3", "i4"}
Devices == {"d1", "d2"}
ItemsOf(v) == IF v = 1 THEN {"i1", "i2", "i3"} ELSE {"i1", "i3", "i4"}
RuleOf(v, i) ==
    IF v = 1 THEN CASE i = "i1" -> "RA" [] i = "i2" -> "RB" [] OTHER -> "RC"
             ELSE CASE i = "i1" -> "RA2" [] i = "i3" -> "RC" [] OTHER -> "RD"

Zero == <<0, 0>>
InTable(a, r, o) == <<a, r, o[1], o[2]>> \in DOMAIN Table
Win(a, r, o) == Table[<<a, r, o[1], o[2]>>]
TableEnd(a, v, i) == Win(a, RuleOf(v, i), Zero)[2]
TableStart(a, v, i) == Win(a, RuleOf(v, i), Zero)[1]
\* The Guide bundle a Tap plans from: the app's bundled JSON (KoreanTemplates.swift:202, guideCreatePayload
\* TodoRepositoryGuides.swift:211). In the upgrade family an old build (v1) and an updated build (v2) both exist.
TapBundles(f) == IF f = "upgrade" THEN {1, 2} ELSE {1}

\* ---------------------------------------------------------------- scenarios
\* anchor: the anchor of the Guide (B birth, S0 school); today: the start day; client: the client that taps.
ScenDef ==
       ("create-birth-fresh-current"      :> [family |-> "create", anchor |-> "B",  today |-> 19,  client |-> "current"])
    @@ ("create-birth-fresh-legacy"       :> [family |-> "create", anchor |-> "B",  today |-> 19,  client |-> "legacy"])
    @@ ("create-birth-straddle-current"   :> [family |-> "create", anchor |-> "B",  today |-> 50,  client |-> "current"])
    @@ ("create-birth-straddle-legacy"    :> [family |-> "create", anchor |-> "B",  today |-> 50,  client |-> "legacy"])
    @@ ("create-birth-endsToday-current"  :> [family |-> "create", anchor |-> "B",  today |-> 42,  client |-> "current"])
    @@ ("create-birth-endsToday-legacy"   :> [family |-> "create", anchor |-> "B",  today |-> 42,  client |-> "legacy"])
    @@ ("create-school-straddle-current"  :> [family |-> "create", anchor |-> "S0", today |-> 100, client |-> "current"])
    @@ ("create-school-straddle-legacy"   :> [family |-> "create", anchor |-> "S0", today |-> 100, client |-> "legacy"])
    @@ ("resub-school"                    :> [family |-> "resub",  anchor |-> "S0", today |-> 59,  client |-> "current"])
    @@ ("upgrade-birth-fresh"             :> [family |-> "upgrade", anchor |-> "B", today |-> 19,  client |-> "current"])
    @@ ("upgrade-birth-straddle"          :> [family |-> "upgrade", anchor |-> "B", today |-> 50,  client |-> "current"])
    @@ ("upgrade-birth-fresh-donePinned"  :> [family |-> "upgrade", anchor |-> "B", today |-> 19,  client |-> "current"])

ASSUME Scenarios \subseteq DOMAIN ScenDef

ActionsOf(f) ==
    CASE f = "create"  -> {"Tap", "Drain", "Sync", "CreateTrigger", "UserWrite", "Unsubscribe", "Purge", "DayPasses"}
      [] f = "resub"   -> {"Tap", "Drain", "Sync", "Unsubscribe", "Purge", "UserWrite", "CreateTrigger", "DayPasses"}
      [] f = "upgrade" -> {"UpgradeCall", "UpgradeInterrupted", "UpgradeResume", "UpgradeRacing", "UserWrite",
                           "Purge", "Unsubscribe", "Tap", "Drain", "CreateTrigger", "DayPasses"}
UserKindsOf(f) ==
    CASE f = "create"  -> {"complete", "shift1d", "pin1d"}
      [] f = "resub"   -> {"archive"}
      [] f = "upgrade" -> {"complete", "shift1d", "shift1m", "archive"}
RacingKinds == {"complete", "shift1m", "pin1d"}
MaxStepsOf(f) == CASE f = "create" -> MaxCreate [] f = "resub" -> MaxResub [] f = "upgrade" -> MaxUpgrade
DevicesOf(f) == IF f = "resub" THEN {"d1", "d2"} ELSE {"d1"}
\* resub: d1 taps S0, d2 taps S0 or S1 (a second device with another anchor). Others: the scenario anchor.
TapAnchors(sc, d) ==
    IF ScenDef[sc].family = "resub"
    THEN (IF d = "d1" THEN {"S0"} ELSE {"S0", "S1"})
    ELSE {ScenDef[sc].anchor}

\* ---------------------------------------------------------------- state
VARIABLES scen,     \* the scenario (constant after Init)
          sub,      \* guideSubscriptions/{guide}__{member}
          todo,     \* todos/{sub}__{item}: a Todo record, ex = FALSE when there is no document
          op,       \* the guideCreate operation of each device
          cache,    \* each device's last copy of sub and of the visible Todo ids
          staged,   \* on: an upgrade call stopped after staging; plan: what it staged
          today,
          alerts,   \* refusal codes shown on each device
          shown,    \* ghost: the item set the screen showed at the last tap (GR-04)
          pre,      \* ghost: the state before the last step
          last,     \* ghost: the last step and its outcome
          steps     \* ghost: steps taken

vars == <<scen, sub, todo, op, cache, staged, today, alerts, shown, pre, last, steps>>

NoOp == [state |-> "none", anchor |-> "none", client |-> "none", bundle |-> 0, tapToday |-> 0, code |-> "none"]
NoIntent == [k |-> "none", m |-> 0, d |-> 0, ps |-> 0, pe |-> 0]
NoSub == [state |-> "none", anchor |-> "none", version |-> 0, gen |-> "none"]
Family == ScenDef[scen].family
\* Same shape as a Todo, so TLC can compare them.
\* rule: schedule_rule; ver: guide_version (independent: a v1-bundle Todo can carry version 2, Feature.swift:55-56).
\* hidden: no Todo fields yet (a staged upgrade add). ch: the create snapshot was hidden (the trigger reads the
\* snapshot, guide-window-end.js:54). pg: the document carries the upgrade's pending_generation (staged at
\* guide-upgrade-apply.js:262-272, cleared only by a finalize write, :331, :342).
NoTodo == [ex |-> FALSE, s |-> 0, e |-> 0, status |-> "none", prev |-> "none", intent |-> NoIntent, rule |-> "none",
           ver |-> 0, hidden |-> FALSE, ch |-> FALSE, pg |-> FALSE, by |-> "none", trig |-> FALSE, rev |-> 0, crev |-> 0]
NoEntry == [k |-> "none", s |-> 0, e |-> 0, r |-> "none", prev |-> "none"]
NoStage == [on |-> FALSE, plan |-> [i \in Items |-> NoEntry]]


Offset(t) == IF t.intent.k = "rel" THEN <<t.intent.m, t.intent.d>> ELSE Zero
Visible(i) == todo[i] # NoTodo /\ ~todo[i].hidden
\* The iOS projection (TodoRepositoryMapping+Feature.swift:116-169): a document with a pending_generation is shown
\* only when its payload has status (an add); an upd payload has none and a removal is dropped, so pg hides it.
ScreenVisible(i) == Visible(i) /\ ~todo[i].pg
ServerView == [sub |-> [state |-> sub.state, anchor |-> sub.anchor], ids |-> {i \in Items : ScreenVisible(i)}]

\* A created Todo. A legacy client writes the exclusive end of a component duration (pre ADR 0001).
\* r: the rule; v: the guide_version stamp; ch: the create snapshot is hidden.
NewTodo(a, r, v, by, hidden, ch) ==
    LET w == Win(a, r, Zero)
    IN [ex |-> TRUE, s |-> w[1],
        e |-> IF by = "legacy" /\ r \notin PortionRules THEN w[2] + 1 ELSE w[2],
        status |-> "pending", prev |-> "none", intent |-> NoIntent, rule |-> r, ver |-> v, hidden |-> hidden,
        ch |-> ch, pg |-> hidden, by |-> by, trig |-> TRUE, rev |-> 1, crev |-> 1]

Step(rec) ==
    /\ pre' = [sub |-> sub, todo |-> todo, op |-> op, cache |-> cache, staged |-> staged, today |-> today,
               alerts |-> alerts]
    /\ last' = rec
    /\ steps' = steps + 1
    /\ scen' = scen

Rec(act, dev, item, kind, anchor, outcome) ==
    [act |-> act, dev |-> dev, item |-> item, kind |-> kind, anchor |-> anchor, outcome |-> outcome]

Can(a) == /\ a \in ActionsOf(Family)
          /\ steps < MaxStepsOf(Family)

\* ---------------------------------------------------------------- user writes (shared with UpgradeRacing)
UserEnabled(i, t, k) ==
    /\ t # NoTodo
    /\ ~t.hidden
    /\ CASE k = "complete" -> t.status = "pending"
         [] k = "revert"   -> t.status = "done"
         [] k = "archive"  -> t.status \in {"pending", "done"}
         [] k \in {"shift1d", "shift1m"} ->
                LET o == Offset(t)
                    o2 == IF k = "shift1d" THEN <<o[1], o[2] + 1>> ELSE <<o[1] + 1, o[2]>>
                IN /\ t.status = "pending" /\ t.intent.k # "pin" /\ sub.anchor # "none"
                   /\ InTable(sub.anchor, t.rule, o2)
         [] k = "pin1d"    -> t.status = "pending"

UserApply(i, t, k) ==
    LET o == Offset(t)
        o2 == IF k = "shift1d" THEN <<o[1], o[2] + 1>> ELSE <<o[1] + 1, o[2]>>
        w == IF k \in {"shift1d", "shift1m"} THEN Win(sub.anchor, t.rule, o2) ELSE <<0, 0>>
    IN CASE k = "complete" -> [t EXCEPT !.status = "done", !.rev = @ + 1]
         [] k = "revert"   -> [t EXCEPT !.status = "pending", !.rev = @ + 1]
         [] k = "archive"  -> [t EXCEPT !.prev = t.status, !.status = "archived", !.rev = @ + 1]
         [] k \in {"shift1d", "shift1m"} ->
                [t EXCEPT !.s = w[1], !.e = w[2], !.intent = [NoIntent EXCEPT !.k = "rel", !.m = o2[1], !.d = o2[2]],
                          !.rev = @ + 1]
         [] k = "pin1d"    ->
                [t EXCEPT !.s = @ + 1, !.e = @ + 1,
                          !.intent = [NoIntent EXCEPT !.k = "pin", !.ps = t.s + 1, !.pe = t.e + 1], !.rev = @ + 1]

\* ---------------------------------------------------------------- upgrade plan (GR-06)
\* One entry per item: k = none, upd (window from the v2 rule at the Todo's offset), rem (archive) or add.
\* add: the add loop (guide-upgrade-apply.js:142-183, every v2 item with no document); upd and rem: the planner
\* (lifecycle.js:116-183), which skips a Todo that is not pending or is pinned (activeTodoForGuideUpgrade :90-92).
\* upd carries the planner payload: the v2 rule and its window at the Todo's offset (:154-163).
Active(t) == t.status = "pending" /\ t.intent.k # "pin"
PlanEntry(i, t) ==
    IF t = NoTodo
    THEN IF i \in ItemsOf(2) /\ (UpgradeSkipsEnded => TableEnd(sub.anchor, 2, i) >= today)
         THEN [NoEntry EXCEPT !.k = "add"] ELSE NoEntry
    ELSE IF t.hidden \/ ~Active(t) THEN NoEntry
    ELSE IF i \in ItemsOf(2)
         THEN LET w == Win(sub.anchor, RuleOf(2, i), Offset(t))
              IN [NoEntry EXCEPT !.k = "upd", !.s = w[1], !.e = w[2], !.r = RuleOf(2, i)]
         ELSE [NoEntry EXCEPT !.k = "rem", !.prev = t.status]
PlanOf(ts) == [i \in Items |-> PlanEntry(i, ts[i])]

\* The finalize write of one entry e on the Todo t as it is at finalize.
\*   upd: merge the payload: window, rule, version only (:326-333). Status and shift_intent are not in it.
\*   rem: archive with previous_status = update.before.status (:336-345); before is the Todo the plan read.
\*   add: merge the canonical payload over the staged hidden document (:328-333).
\* staging: the call staged in this run, so an add document was created hidden (ch). A resume does not stage again
\* (claimLifecycleOperationChunk finds the operation finalizing), so a document it adds is created whole.
WriteUpd(t, e) == [t EXCEPT !.s = e.s, !.e = e.e, !.rule = e.r, !.ver = 2, !.pg = FALSE, !.rev = @ + 1]
WriteRem(t, prev) == [t EXCEPT !.status = "archived", !.prev = prev, !.pg = FALSE, !.rev = @ + 1]
WriteAdd(i, t, staging) ==
    IF t = NoTodo
    THEN NewTodo(sub.anchor, RuleOf(2, i), 2, "server", FALSE, staging)
    ELSE [t EXCEPT !.hidden = FALSE, !.pg = FALSE, !.rule = RuleOf(2, i), !.ver = 2, !.rev = @ + 1]

\* Finalize the plan p0 (made when the call read the Todos) over the Todos ts as they are at finalize, in one call.
\* Code today: each entry's write lands whatever ts[i] is now (a racing write is overwritten field by field).
\* FinalizerRereads (LC-G2): plan again from ts; an add stays an add.
Finalize(p0, ts, staging) ==
    LET p == IF FinalizerRereads THEN [i \in Items |-> IF p0[i].k = "add" THEN p0[i] ELSE PlanEntry(i, ts[i])]
             ELSE p0
    IN [i \in Items |->
          CASE p[i].k = "upd" /\ ts[i] # NoTodo -> WriteUpd(ts[i], p[i])
            [] p[i].k = "rem" /\ ts[i] # NoTodo -> WriteRem(ts[i], p[i].prev)
            [] p[i].k = "add" /\ (ts[i] = NoTodo \/ ts[i].hidden) -> WriteAdd(i, ts[i], staging)
            [] OTHER -> ts[i]]

\* The resume (the same call retried with the same client operation id, guide-upgrade.js:97-100) under the code
\* today. The call re-plans on each Todo overlaid with its staged payload (:98-117); the payload has no status or
\* shift_intent, so the planner sees the current ones. The finalizer walks the persisted targets (:222-224):
\*   upd, Todo still Active: the planner keeps it and :118-141 restores the staged payload: the staged window,
\*        the current intent (F4b).
\*   upd, Todo done, archived or pinned: the planner drops it; :203 skips it because its item is still in the Guide;
\*        the finalizer has no update (:325). Nothing is written and the staged pending_generation stays (pg).
\*   upd, document purged: the add loop (:147-148) re-adds the item under the same id, created whole.
\*   rem: archived with previous_status = the current status (planner before = the current Todo, or :202-216).
\*   add: the staged hidden document gets the canonical payload.
\* A rem target whose document was purged makes the whole call throw guide_target_missing (:201): see ResumeBlocked.
ResumeCode(p, ts) ==
    [i \in Items |->
        CASE p[i].k = "upd" /\ ts[i] # NoTodo /\ Active(ts[i]) -> WriteUpd(ts[i], p[i])
          [] p[i].k = "upd" /\ ts[i] = NoTodo -> WriteAdd(i, NoTodo, FALSE)
          [] p[i].k = "rem" /\ ts[i] # NoTodo -> WriteRem(ts[i], ts[i].status)
          [] p[i].k = "add" /\ ts[i] # NoTodo -> WriteAdd(i, ts[i], FALSE)
          [] OTHER -> ts[i]]
ResumeBlocked == \E i \in Items : staged.plan[i].k = "rem" /\ todo[i] = NoTodo

\* Staging (:252-275) writes pending_generation on every target: an absent add item becomes a hidden document.
Stage(p) == [i \in Items |->
               CASE p[i].k = "add" /\ todo[i] = NoTodo -> NewTodo(sub.anchor, RuleOf(2, i), 2, "server", TRUE, TRUE)
                 [] p[i].k \in {"upd", "rem"} -> [todo[i] EXCEPT !.pg = TRUE]
                 [] OTHER -> todo[i]]

UpgradeGuard ==
    /\ ~staged.on
    /\ sub.version = 1
    /\ \/ sub.state = "active"
       \/ sub.state = "unsubscribed" /\ ~InactiveSkip

\* ---------------------------------------------------------------- actions
Tap(d, a, b) ==
    /\ Can("Tap")
    /\ d \in DevicesOf(Family) /\ a \in TapAnchors(scen, d) /\ b \in TapBundles(Family)
    /\ op[d] = NoOp \/ op[d].state # "queued"
    /\ LET cs == cache[d].sub
           mismatch == cs.state # "none" /\ cs.anchor # a
           c == ScenDef[scen].client
       IN IF ResubRefuse /\ mismatch
          THEN /\ alerts' = [alerts EXCEPT ![d] = @ \cup {"anchor_mismatch"}]
               /\ UNCHANGED <<sub, todo, op, cache, staged, today, shown>>
               /\ Step(Rec("Tap", d, IF b = 1 THEN "v1" ELSE "v2", c, a, "anchor_mismatch"))
          ELSE /\ op' = [op EXCEPT ![d] = [anchor |-> a, client |-> c, bundle |-> b, tapToday |-> today,
                                            state |-> "queued", code |-> "none"]]
               \* Code today: the count is every bundle item whose start is not before today
               \* (GuideDetailView.swift:85-97 futureItemCount, saved at :210); existing Todos are not excluded.
               /\ shown' = [shown EXCEPT ![d] =
                     IF Q11Filter THEN {i \in ItemsOf(b) \ cache[d].ids : TableEnd(a, b, i) >= today}
                     ELSE {i \in ItemsOf(b) : TableStart(a, b, i) >= today}]
               /\ UNCHANGED <<sub, todo, cache, staged, today, alerts>>
               /\ Step(Rec("Tap", d, IF b = 1 THEN "v1" ELSE "v2", c, a, "ok"))

Drain(d) ==
    /\ Can("Drain")
    /\ d \in DevicesOf(Family)
    /\ op[d] # NoOp
    /\ IF op[d].state # "queued"
       THEN /\ UNCHANGED <<sub, todo, op, cache, staged, today, alerts, shown>>
            /\ Step(Rec("Drain", d, "-", "-", op[d].anchor, "not_queued"))
       ELSE LET o == op[d]
                mismatch == sub.state # "none" /\ sub.anchor # o.anchor
                created == {i \in ItemsOf(o.bundle) :
                               todo[i] = NoTodo /\ (Q11Filter => TableEnd(o.anchor, o.bundle, i) >= today)}
                \* guide_version: the subscription's when it exists, else the payload's 1
                \* (TodoRepositoryGuidesOperation+Feature.swift:55-56, :69, :198; TodoRepositoryGuides.swift:214)
                ver == IF sub.state = "none" THEN 1 ELSE sub.version
            IN IF ResubRefuse /\ mismatch
               THEN /\ op' = [op EXCEPT ![d].state = "rejected", ![d].code = "anchor_mismatch"]
                    /\ alerts' = [alerts EXCEPT ![d] = @ \cup {"anchor_mismatch"}]
                    /\ UNCHANGED <<sub, todo, cache, staged, today, shown>>
                    /\ Step(Rec("Drain", d, "-", "-", o.anchor, "anchor_mismatch"))
               ELSE /\ sub' = IF sub.state = "none"
                              THEN [state |-> "active", anchor |-> o.anchor, version |-> 1, gen |-> "none"]
                              ELSE [sub EXCEPT !.state = "active"]
                    /\ todo' = [i \in Items |-> IF i \in created
                                                THEN NewTodo(o.anchor, RuleOf(o.bundle, i), ver, o.client, FALSE, FALSE)
                                                ELSE todo[i]]
                    /\ op' = [op EXCEPT ![d].state = "acknowledged"]
                    /\ UNCHANGED <<cache, staged, today, alerts, shown>>
                    /\ Step(Rec("Drain", d, "-", "-", o.anchor, "ok"))

Sync(d) ==
    /\ Can("Sync")
    /\ d \in DevicesOf(Family)
    /\ cache[d] # ServerView
    /\ cache' = [cache EXCEPT ![d] = ServerView]
    /\ UNCHANGED <<sub, todo, op, staged, today, alerts, shown>>
    /\ Step(Rec("Sync", d, "-", "-", "-", "ok"))

\* GR-08a: a legacy exclusive end is shortened only on a document unchanged since its create (lastUpdateTime).
\* GR-08b (ReanchorOnCreate): then a pending unpinned Todo gets Table(anchor, rule, offset). GR-09: hidden is skipped.
\* The trigger classifies the create snapshot (guide-window-end.js:54): a document created hidden (staged, no
\* schedule_rule) is notComponent even if a finalize has filled it since. Any later write fails the legacy update's
\* lastUpdateTime precondition (:56-60), modelled as rev = crev.
CreateTrigger(i) ==
    /\ Can("CreateTrigger")
    /\ todo[i] # NoTodo /\ todo[i].trig
    /\ LET t == todo[i]
           r == t.rule
           t1 == IF t.by = "legacy" /\ t.rev = t.crev /\ r \notin PortionRules THEN [t EXCEPT !.e = @ - 1] ELSE t
           re == ReanchorOnCreate /\ t1.status = "pending" /\ t1.intent.k # "pin" /\ sub.anchor # "none"
                 /\ InTable(sub.anchor, r, Offset(t1))
           w == IF re THEN Win(sub.anchor, r, Offset(t1)) ELSE <<t1.s, t1.e>>
           t2 == [t1 EXCEPT !.s = w[1], !.e = w[2], !.trig = FALSE]
       IN IF t.ch
          THEN /\ todo' = [todo EXCEPT ![i].trig = FALSE]
               /\ Step(Rec("CreateTrigger", "-", i, "-", "-", "hidden"))
          ELSE /\ todo' = [todo EXCEPT ![i] = IF <<t2.s, t2.e>> # <<t.s, t.e>> THEN [t2 EXCEPT !.rev = @ + 1] ELSE t2]
               /\ Step(Rec("CreateTrigger", "-", i, "-", "-", "ok"))
    /\ UNCHANGED <<sub, op, cache, staged, today, alerts, shown>>

UserWrite(i, k) ==
    /\ Can("UserWrite")
    /\ k \in UserKindsOf(Family)
    /\ UserEnabled(i, todo[i], k)
    /\ todo' = [todo EXCEPT ![i] = UserApply(i, todo[i], k)]
    /\ UNCHANGED <<sub, op, cache, staged, today, alerts, shown>>
    /\ Step(Rec("UserWrite", "-", i, k, "-", "ok"))

Purge(i) ==
    /\ Can("Purge")
    /\ todo[i] # NoTodo /\ todo[i].status = "archived"
    /\ todo' = [todo EXCEPT ![i] = NoTodo]
    /\ UNCHANGED <<sub, op, cache, staged, today, alerts, shown>>
    /\ Step(Rec("Purge", "-", i, "-", "-", "ok"))

Unsubscribe ==
    /\ Can("Unsubscribe")
    /\ sub.state = "active"
    /\ sub' = [sub EXCEPT !.state = "unsubscribed", !.gen = "none"]
    /\ UNCHANGED <<todo, op, cache, staged, today, alerts, shown>>
    /\ Step(Rec("Unsubscribe", "-", "-", "-", "-", "ok"))

\* One whole call. On an unsubscribed subscription (InactiveSkip FALSE) the code stages, then throws (F10).
UpgradeCall ==
    /\ Can("UpgradeCall")
    /\ UpgradeGuard
    /\ LET p == PlanOf(todo)
       IN IF sub.state = "active"
          THEN /\ todo' = Finalize(p, todo, TRUE)
               /\ sub' = [sub EXCEPT !.version = 2, !.gen = "none"]
               /\ UNCHANGED staged
               /\ Step(Rec("UpgradeCall", "-", "-", "-", "-", "ok"))
          ELSE /\ todo' = Stage(p)
               /\ sub' = [sub EXCEPT !.gen = "staged"]
               /\ staged' = [on |-> TRUE, plan |-> p]
               /\ Step(Rec("UpgradeCall", "-", "-", "-", "-", "guide_upgrade_superseded"))
    /\ UNCHANGED <<op, cache, today, alerts, shown>>

UpgradeInterrupted ==
    /\ Can("UpgradeInterrupted")
    /\ UpgradeGuard
    /\ LET p == PlanOf(todo)
       IN /\ staged' = [on |-> TRUE, plan |-> p]
          /\ todo' = Stage(p)
          /\ sub' = [sub EXCEPT !.gen = "staged"]
    /\ UNCHANGED <<op, cache, today, alerts, shown>>
    /\ Step(Rec("UpgradeInterrupted", "-", "-", "-", "-", "ok"))

UpgradeResume ==
    /\ Can("UpgradeResume")
    /\ staged.on
    /\ sub.version = 1
    /\ \/ sub.state = "active"
       \/ sub.state = "unsubscribed" /\ ~InactiveSkip
    /\ IF sub.state = "active" /\ ResumeBlocked
       THEN /\ UNCHANGED <<sub, todo, staged>>
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "guide_target_missing"))
       ELSE IF sub.state = "active"
       THEN /\ todo' = IF FinalizerRereads THEN Finalize(staged.plan, todo, FALSE) ELSE ResumeCode(staged.plan, todo)
            /\ sub' = [sub EXCEPT !.version = 2, !.gen = "none"]
            /\ staged' = NoStage
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "ok"))
       ELSE /\ sub' = [sub EXCEPT !.gen = "staged"]
            /\ UNCHANGED <<todo, staged>>
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "guide_upgrade_superseded"))
    /\ UNCHANGED <<op, cache, today, alerts, shown>>

\* A user write lands after the call read the Todos and before the finalizer page (the guideFinalizerPage hook).
UpgradeRacing(i, k) ==
    /\ Can("UpgradeRacing")
    /\ UpgradeGuard
    /\ sub.state = "active"
    /\ k \in RacingKinds
    /\ UserEnabled(i, todo[i], k)
    /\ LET p == PlanOf(todo)
           mid == [todo EXCEPT ![i] = UserApply(i, todo[i], k)]
       IN todo' = Finalize(p, mid, TRUE)
    /\ sub' = [sub EXCEPT !.version = 2, !.gen = "none"]
    /\ UNCHANGED <<op, cache, staged, today, alerts, shown>>
    /\ Step(Rec("UpgradeRacing", "-", i, k, "-", "ok"))

DayPasses ==
    /\ Can("DayPasses")
    /\ today = ScenDef[scen].today
    /\ today' = today + 1
    /\ UNCHANGED <<sub, todo, op, cache, staged, alerts, shown>>
    /\ Step(Rec("DayPasses", "-", "-", "-", "-", "ok"))

\* ---------------------------------------------------------------- init and next
InitTodo(sc, i) ==
    IF ScenDef[sc].family # "upgrade" \/ i \notin ItemsOf(1) THEN NoTodo
    ELSE LET t == [NewTodo(ScenDef[sc].anchor, RuleOf(1, i), 1, "current", FALSE, FALSE) EXCEPT !.trig = FALSE]
         IN CASE sc = "upgrade-birth-fresh-donePinned" /\ i = "i2" -> [t EXCEPT !.status = "done"]
              [] sc = "upgrade-birth-fresh-donePinned" /\ i = "i3" ->
                     [t EXCEPT !.s = @ + 1, !.e = @ + 1,
                               !.intent = [NoIntent EXCEPT !.k = "pin", !.ps = t.s + 1, !.pe = t.e + 1]]
              [] OTHER -> t

Init ==
    /\ scen \in Scenarios
    /\ sub = IF ScenDef[scen].family = "upgrade"
             THEN [state |-> "active", anchor |-> ScenDef[scen].anchor, version |-> 1, gen |-> "none"]
             ELSE NoSub
    /\ todo = [i \in Items |-> InitTodo(scen, i)]
    /\ op = [d \in Devices |-> NoOp]
    /\ cache = [d \in Devices |-> [sub |-> [state |-> sub.state, anchor |-> sub.anchor],
                                    ids |-> {i \in Items : todo[i] # NoTodo}]]
    /\ staged = NoStage
    /\ today = ScenDef[scen].today
    /\ alerts = [d \in Devices |-> {}]
    /\ shown = [d \in Devices |-> {}]
    /\ pre = [sub |-> sub, todo |-> todo, op |-> op, cache |-> cache, staged |-> staged, today |-> today,
              alerts |-> alerts]
    /\ last = Rec("Init", "-", "-", "-", "-", "ok")
    /\ steps = 0

Next ==
    \/ \E d \in Devices, a \in {"B", "S0", "S1"}, b \in {1, 2} : Tap(d, a, b)
    \/ \E d \in Devices : Drain(d) \/ Sync(d)
    \/ \E i \in Items : CreateTrigger(i) \/ Purge(i)
    \/ \E i \in Items, k \in {"complete", "revert", "archive", "shift1d", "shift1m", "pin1d"} : UserWrite(i, k)
    \/ Unsubscribe
    \/ UpgradeCall \/ UpgradeInterrupted \/ UpgradeResume
    \/ \E i \in Items, k \in RacingKinds : UpgradeRacing(i, k)
    \/ DayPasses

Spec == Init /\ [][Next]_vars

\* Measurement only: one view per edge (state before, step, state after), without steps and the shown ghost.
\* Run with -workers 1 (breadth first), so the shallowest copy of each edge is the one kept; distinct views minus
\* the initial states = the edges the state-graph export would write after it drops the duplicates steps causes.
EdgeView == <<scen, pre, last, sub, todo, op, cache, staged, today, alerts>>
=============================================================================
