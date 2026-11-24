--------------------------- MODULE GuideGeneration ---------------------------
\* M-GUIDE pass L: the lifecycle of Guide schedule generation (design-mguide-v2.md section 4).
\* Plan steps 9-12: state and actions with the six fix flags (step 9), the oracle Table (step 10), the invariants
\* G2-G18 (step 11) and the findings F3-F10 that codetoday.cfg must show (step 12).
\*
\* Windows come only from GuideTable.tla, generated from the calendar oracle by gen-guide-table.py. No action or
\* invariant computes a date. A lookup outside the table fails loudly (Win).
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
\*   LegacyTrimOnWindow F15 (owner 2026-11-23)  the create trigger trims a legacy one-day-late end whenever the window
\*                                  is unchanged since create, whatever the status; code: only an unchanged document
\*   ResumeSkipsEnded  F16 (owner 2026-11-23)  a resume uses its own day: it drops staged adds whose window ended and
\*                                  deletes their hidden staged documents; code: it adds them
\*
\* Scenarios: one family per cfg (create, resub, upgrade); codetoday.cfg takes all three families with every flag
\* FALSE, so it is each decided cfg run against the code. Days count from 2031-01-01 (GuideTable.tla).
EXTENDS Naturals, Integers, FiniteSets, TLC, GuideTable, AnchorShared

CONSTANTS Scenarios,
          Q11Filter, ResubRefuse, UpgradeSkipsEnded, FinalizerRereads, InactiveSkip, ReanchorOnCreate,
          LegacyTrimOnWindow, ResumeSkipsEnded,
          MaxCreate, MaxResub, MaxUpgrade

Items   == {"i1", "i2", "i3", "i4"}
Devices == {"d1", "d2"}
ItemsOf(v) == IF v = 1 THEN {"i1", "i2", "i3"} ELSE {"i1", "i3", "i4"}
RuleOf(v, i) ==
    IF v = 1 THEN CASE i = "i1" -> "RA" [] i = "i2" -> "RB" [] OTHER -> "RC"
             ELSE CASE i = "i1" -> "RA2" [] i = "i3" -> "RC" [] OTHER -> "RD"

Zero == <<0, 0>>
\* A lookup outside the generated rows stops TLC (no silent guard): gen-guide-table.py covers every offset the cfgs
\* reach, and a larger step bound makes its --check fail until the table is generated again.
Win(a, r, o) ==
    IF <<a, r, o[1], o[2]>> \in DOMAIN Table THEN Table[<<a, r, o[1], o[2]>>]
    ELSE Assert(FALSE, <<"GuideTable has no row", a, r, o>>)
TableEnd(a, v, i) == Win(a, RuleOf(v, i), Zero)[2]
TableStart(a, v, i) == Win(a, RuleOf(v, i), Zero)[1]
\* The Guide bundle a Tap plans from: the app's bundled JSON (KoreanTemplates.swift:202, guideCreatePayload
\* TodoRepositoryGuides.swift:211). In the upgrade family an old build (v1) and an updated build (v2) both exist.
TapBundles(f) == IF f = "upgrade" THEN {1, 2} ELSE {1}

\* Step 10: the rows this model shares with M-ANCHOR (AnchorShared.tla, generated from M-ANCHOR's own anchor and
\* rule definitions) are the rows of this Table. Checked at parse time in every cfg.
ASSUME SharedWithAnchor ==
    \A k \in DOMAIN AnchorSharedRows :
        LET p == SharedPairs[<<k[1], k[2]>>]
        IN  /\ <<p[1], p[2], k[3], k[4]>> \in DOMAIN Table
            /\ Table[<<p[1], p[2], k[3], k[4]>>] = AnchorSharedRows[k]

\* Step 10: rows worked by hand from the rule text (2031 is not a leap year; day 0 = 2031-01-01, 03-01 = 59,
\* 04-01 = 90, 05-01 = 120, 2032-03-01 = 425). The generated Table must agree.
ASSUME TableGoldens ==
    \* B RA: 01-20 + 1 month = 02-20; February has no 31st, so the start is 03-01; end 03-01 + 1 month - 1 day.
    /\ Table[<<"B", "RA", 0, 0>>] = <<59, 89>>
    \* B RA + 1 month: 04-01 .. 04-30 (the duration is measured again from the moved start, G36).
    /\ Table[<<"B", "RA", 1, 0>>] = <<90, 119>>
    \* B RA + 1 day: 03-02 .. 04-01.
    /\ Table[<<"B", "RA", 0, 1>>] = <<60, 90>>
    \* B RB: 01-20 + 2 months = 03-20, late = 03-21 .. 03-31; + 1 month = April late 04-21 .. 04-30 (SR-043).
    /\ Table[<<"B", "RB", 0, 0>>] = <<79, 89>>
    /\ Table[<<"B", "RB", 1, 0>>] = <<110, 119>>
    \* B RB + 1 day: both ends move one day (SR-043): 03-22 .. 04-01.
    /\ Table[<<"B", "RB", 0, 1>>] = <<80, 90>>
    \* B RC: 01-20 + 14 days = 02-03, 10 days inclusive = 02-03 .. 02-12.
    /\ Table[<<"B", "RC", 0, 0>>] = <<33, 42>>
    \* B RA2: 03-01 .. 03-07; B RD: 01-23 .. 01-24.
    /\ Table[<<"B", "RA2", 0, 0>>] = <<59, 65>>
    /\ Table[<<"B", "RD", 0, 0>>] = <<22, 23>>
    \* S0 RA: 03-01 + 1 month = 04-01; April has no 31st, so 05-01 .. 05-31. S0 RD: 03-04 .. 03-05.
    /\ Table[<<"S0", "RA", 0, 0>>] = <<120, 150>>
    /\ Table[<<"S0", "RD", 0, 0>>] = <<62, 63>>
    \* S1 RC: 2032-03-01 + 14 days = 03-15 .. 03-24 (2032 is a leap year: 2032-03-15 = day 439).
    /\ Table[<<"S1", "RC", 0, 0>>] = <<439, 448>>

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
    \* F16: i4 (RD) ends on day 23, the start day, so a DayPasses between staging and resume ends it.
    @@ ("upgrade-birth-endsDay23"         :> [family |-> "upgrade", anchor |-> "B", today |-> 23,  client |-> "current"])

ASSUME Scenarios \subseteq DOMAIN ScenDef

ActionsOf(f) ==
    CASE f = "create"  -> {"Tap", "Drain", "Sync", "CreateTrigger", "UserWrite", "Unsubscribe", "Purge", "DayPasses"}
      [] f = "resub"   -> {"Tap", "Drain", "Sync", "Unsubscribe", "Purge", "UserWrite", "CreateTrigger", "DayPasses"}
      [] f = "upgrade" -> {"UpgradeCall", "UpgradeInterrupted", "UpgradeResume", "UpgradeRacing", "UserWrite",
                           "Purge", "Unsubscribe", "Tap", "Drain", "CreateTrigger", "DayPasses"}
UserKindsOf(f) ==
    CASE f = "create"  -> {"complete", "revert", "shift1d", "pin1d"}
      [] f = "resub"   -> {"archive"}
      [] f = "upgrade" -> {"complete", "revert", "shift1d", "shift1m", "archive"}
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

\* seen (ghost): the device's cache at the tap (subscription and Todo ids), so G7 can tell a drain on the tap's
\* inputs from a later one. The code sends none of it.
NoSeen == [sub |-> [state |-> "none", anchor |-> "none"], ids |-> {}]
NoOp == [state |-> "none", anchor |-> "none", client |-> "none", bundle |-> 0, tapToday |-> 0, code |-> "none",
         seen |-> NoSeen]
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

\* fin (ghost): the Todos as the finalizer found them, which is the state before the step except in UpgradeRacing,
\* where the user write lands between the call's read and the finalizer page (G5b, G9 read it).
StepFin(rec, fin) ==
    /\ pre' = [sub |-> sub, todo |-> todo, op |-> op, cache |-> cache, staged |-> staged, today |-> today,
               alerts |-> alerts, shown |-> shown]
    /\ last' = ("fin" :> fin) @@ rec
    /\ steps' = steps + 1
    /\ scen' = scen
Step(rec) == StepFin(rec, todo)

Rec(act, dev, item, kind, anchor, outcome) ==
    [act |-> act, dev |-> dev, item |-> item, kind |-> kind, anchor |-> anchor, outcome |-> outcome]

Can(a) == /\ a \in ActionsOf(Family)
          /\ steps < MaxStepsOf(Family)

\* A legacy client's window as it created it: the Table start and the end one day late (pre ADR 0001).
LegacyWindowAtCreate(t, a) ==
    a # "none" /\ <<t.s, t.e>> = <<Win(a, t.rule, Zero)[1], Win(a, t.rule, Zero)[2] + 1>>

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
\* A stage whose subscription lost its pending_generation (an Unsubscribe since) is never finalized: see UpgradeResume.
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
                                            state |-> "queued", code |-> "none", seen |-> cache[d]]]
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
           \* Code: the update's lastUpdateTime precondition (any later write fails it). F15 decided: the window
           \* equals the one the legacy client created, whatever else changed (status, rev).
           legacy == /\ t.by = "legacy" /\ r \notin PortionRules
                     /\ IF LegacyTrimOnWindow THEN LegacyWindowAtCreate(t, sub.anchor) ELSE t.rev = t.crev
           t1 == IF legacy THEN [t EXCEPT !.e = @ - 1] ELSE t
           re == ReanchorOnCreate /\ t1.status = "pending" /\ t1.intent.k # "pin" /\ sub.anchor # "none"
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

\* One whole call. On an unsubscribed subscription the code stages, then throws (F10); with InactiveSkip (GS7) the
\* call is refused with subscription_inactive before it reads a Todo, and nothing is written. The refusal is a step,
\* not a disabled action, so the graph export has the upgrade-on-inactive edges the replay pins (design 7.2, 7.3).
UpgradeCall ==
    /\ Can("UpgradeCall")
    /\ ~staged.on
    /\ sub.version = 1
    /\ sub.state \in {"active", "unsubscribed"}
    /\ IF sub.state = "unsubscribed" /\ InactiveSkip
       THEN /\ UNCHANGED <<sub, todo, staged>>
            /\ Step(Rec("UpgradeCall", "-", "-", "-", "-", "subscription_inactive"))
       ELSE LET p == PlanOf(todo)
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

\* The resume (the same call, same client operation id) finalizes only while the subscription still carries the stage:
\* sub.gen = "staged" is the subscription's pending_generation with this operation id. Unsubscribe nulls it and marks
\* the operation superseded (subscriptions.js:92-111), and a reactivating drain does not restore it
\* (TodoRepositoryGuidesOperation+Feature.swift:131-138). The claim then finds the cursor at the end, stages nothing
\* and flips the operation to finalizing (lifecycle-operations-store.js:53-57, :94), and the finalizer throws
\* guide_upgrade_superseded on the subscription entry before any write lands (guide-upgrade-apply.js:306-310). So the
\* stage stays: the Todos keep pg and a staged add stays hidden (finding F17). The edge stands for a retry with a
\* re-read subscription timestamp; a verbatim retry fails earlier with stale_subscription_updated_at
\* (guide-upgrade.js:97-101) and writes nothing either. A purged rem target throws guide_target_missing first (:197-201),
\* whatever the subscription state. With InactiveSkip a resume on an unsubscribed subscription is refused first.
UpgradeResume ==
    /\ Can("UpgradeResume")
    /\ staged.on
    /\ sub.version = 1
    /\ sub.state \in {"active", "unsubscribed"}
    /\ IF sub.state = "unsubscribed" /\ InactiveSkip
       THEN /\ UNCHANGED <<sub, todo, staged>>
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "subscription_inactive"))
       ELSE IF ResumeBlocked
       THEN /\ UNCHANGED <<sub, todo, staged>>
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "guide_target_missing"))
       ELSE IF sub.state = "active" /\ sub.gen = "staged"
       THEN /\ LET \* F16 decided (ResumeSkipsEnded): the resume's own day drops a staged add whose window ended,
                   \* and its hidden staged document is deleted. Code: the staged add is finalized.
                   ended == {i \in Items : ResumeSkipsEnded /\ staged.plan[i].k = "add" /\ TableEnd(sub.anchor, 2, i) < today}
                   p == [i \in Items |-> IF i \in ended THEN NoEntry ELSE staged.plan[i]]
                   ts == [i \in Items |-> IF i \in ended /\ todo[i] # NoTodo /\ todo[i].hidden THEN NoTodo ELSE todo[i]]
               IN todo' = IF FinalizerRereads THEN Finalize(p, ts, FALSE) ELSE ResumeCode(p, ts)
            /\ sub' = [sub EXCEPT !.version = 2, !.gen = "none"]
            /\ staged' = NoStage
            /\ Step(Rec("UpgradeResume", "-", "-", "-", "-", "ok"))
       ELSE /\ UNCHANGED <<sub, todo, staged>>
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
       IN /\ todo' = Finalize(p, mid, TRUE)
          /\ StepFin(Rec("UpgradeRacing", "-", i, k, "-", "ok"), mid)
    /\ sub' = [sub EXCEPT !.version = 2, !.gen = "none"]
    /\ UNCHANGED <<op, cache, staged, today, alerts, shown>>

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
              alerts |-> alerts, shown |-> shown]
    /\ last = ("fin" :> todo) @@ Rec("Init", "-", "-", "-", "-", "ok")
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

\* ---------------------------------------------------------------- invariants (plan step 11, design section 5)
\* Each invariant reads only the state, the ghosts pre, last (with last.fin) and op.seen, the Guide content
\* (ItemsOf, RuleOf) and the Table. None calls an action helper (PlanEntry, Finalize, ResumeCode, Stage, NewTodo,
\* UserApply). Step invariants compare the state with pre; on the initial state pre is the state itself.
Act == last.act
Dev == last.dev
Exists(t) == t # NoTodo
Shown(t) == Exists(t) /\ ~t.hidden
TblEnd(a, r) == Win(a, r, Zero)[2]
TblStart(a, r) == Win(a, r, Zero)[1]
OffsetOf(t) == IF t.intent.k = "rel" THEN <<t.intent.m, t.intent.d>> ELSE Zero
Unpinned(t) == t.intent.k # "pin"
WindowOf(t) == <<t.s, t.e>>
\* F15 (owner): a legacy component window still as its client created it (Table start, end one day late).
LegacyAtCreate(t) ==
    /\ t.by = "legacy" /\ t.rule \notin PortionRules /\ sub.anchor # "none"
    /\ WindowOf(t) = <<TblStart(sub.anchor, t.rule), TblEnd(sub.anchor, t.rule) + 1>>
Created(i) == ~Exists(pre.todo[i]) /\ Exists(todo[i])
FinalizeStep == Act \in {"UpgradeCall", "UpgradeRacing", "UpgradeResume"} /\ last.outcome = "ok"
\* An upgrade step's add: a v2 item that had no document, or only a staged hidden one, is now a visible Todo.
UpgradeAdded(i) == (~Exists(last.fin[i]) \/ last.fin[i].hidden) /\ Shown(todo[i])
Written(i) == todo[i] # last.fin[i]

\* G2 WindowWellFormed (SR-011): every window has start <= end.
WindowWellFormed == \A i \in Items : Exists(todo[i]) => todo[i].s <= todo[i].e

\* G5 GridAtQuiescence (GR-01, GR-02, GR-06a, GR-08): with no op queued, no create event pending, no stage and no
\* generation marker, every pending unpinned Todo with a known anchor is on Table(anchor, its rule, its offset),
\* for intent none and relative alike.
Quiescent ==
    /\ \A d \in Devices : op[d].state # "queued"
    /\ \A i \in Items : ~todo[i].trig
    /\ ~staged.on
    /\ sub.gen = "none"
GridAtQuiescence ==
    Quiescent =>
        \A i \in Items :
            (Shown(todo[i]) /\ todo[i].status = "pending" /\ Unpinned(todo[i]) /\ sub.anchor # "none")
                => WindowOf(todo[i]) = Win(sub.anchor, todo[i].rule, OffsetOf(todo[i]))

\* G5b UpgradeWritesTable (GR-06a, LC-G2): every Todo a finalize step writes as pending and unpinned gets
\* Table(anchor, its v2 rule, its offset as the finalizer found it), with that v2 rule.
UpgradeWritesTable ==
    FinalizeStep =>
        \A i \in Items :
            (Written(i) /\ Shown(todo[i]) /\ todo[i].status = "pending" /\ Unpinned(todo[i]) /\ i \in ItemsOf(2))
                => /\ todo[i].rule = RuleOf(2, i)
                   /\ WindowOf(todo[i]) =
                        Win(sub.anchor, RuleOf(2, i), IF Exists(last.fin[i]) THEN OffsetOf(last.fin[i]) ELSE Zero)

\* G6a DrainCreatesExactlyUnended (GR-03, DC-Q11TODAY): a drain creates exactly the absent items of its bundle
\* whose Table end is today or later (today = the drain's day; an item ending today is created).
DrainCreatesExactlyUnended ==
    (Act = "Drain" /\ last.outcome = "ok") =>
        LET o == pre.op[Dev]
        IN  {i \in Items : Created(i)} =
            {i \in ItemsOf(o.bundle) : ~Exists(pre.todo[i]) /\ TblEnd(o.anchor, RuleOf(o.bundle, i)) >= today}

\* G6b UpgradeAddsExactlyUnended (GR-06c, DC-UPGRADE): a finalize step adds exactly the v2 items with no visible
\* document whose Table end is the step's today or later.
UpgradeAddsExactlyUnended ==
    FinalizeStep =>
        {i \in Items : UpgradeAdded(i)} =
        {i \in ItemsOf(2) : (~Exists(last.fin[i]) \/ last.fin[i].hidden) /\ TblEnd(sub.anchor, RuleOf(2, i)) >= today}

\* G7 CountMatchesCreated (GR-04, LC-G3): a drain on the tap's inputs (same day, same subscription, same Todo ids)
\* creates exactly the items the screen counted. Any other drain leaves out of the count only items that ended
\* before the drain day or already existed.
CountMatchesCreated ==
    (Act = "Drain" /\ last.outcome = "ok") =>
        LET o == pre.op[Dev]
            made == {i \in Items : Created(i)}
            same == /\ today = o.tapToday
                    /\ o.seen.sub = [state |-> pre.sub.state, anchor |-> pre.sub.anchor]
                    /\ o.seen.ids = {i \in Items : Exists(pre.todo[i])}
        IN  /\ same => made = pre.shown[Dev]
            /\ \A i \in pre.shown[Dev] \ made :
                   TblEnd(o.anchor, RuleOf(o.bundle, i)) < today \/ Exists(pre.todo[i])

\* G8 TriggerWritesEarned (GR-08, GR-09): the create trigger never changes intent or status, never moves a done,
\* pinned or hidden document, and otherwise writes only the legacy end - 1 (a legacy document unchanged since its
\* create, component duration) or the Table window of the Todo's current offset.
TriggerWritesEarned ==
    Act = "CreateTrigger" =>
        LET i == last.item
            t == pre.todo[i]
            u == todo[i]
            legacy == LegacyAtCreate(t)
            trim == IF legacy THEN {<<t.s, t.e - 1>>} ELSE {}
            earned == {WindowOf(t)} \cup trim
                      \cup (IF sub.anchor # "none" THEN {Win(sub.anchor, t.rule, OffsetOf(t))} ELSE {})
        IN  /\ u.intent = t.intent /\ u.status = t.status /\ u.rule = t.rule
            /\ (t.status # "pending" \/ ~Unpinned(t) \/ t.hidden \/ t.ch) => WindowOf(u) \in {WindowOf(t)} \cup trim
            /\ WindowOf(u) \in earned

\* G8b LegacyEndTrimmed (F15, owner 2026-11-23): the create trigger trims a legacy one-day-late end whenever the
\* window is still the one its client created, whatever the status.
LegacyEndTrimmed ==
    (Act = "CreateTrigger" /\ LegacyAtCreate(pre.todo[last.item]) /\ ~pre.todo[last.item].ch)
        => todo[last.item].e = pre.todo[last.item].e - 1

\* G6c FinalizeLeavesNoHidden (GR-06c on a resume, F16 owner 2026-11-23): after a finalize step no hidden staged
\* document is left: every staged add is either a Todo or, when it ended before the step's day, deleted.
FinalizeLeavesNoHidden ==
    FinalizeStep => \A i \in Items : ~(Exists(todo[i]) /\ todo[i].hidden)

\* G9 UpgradeSparesTerminalAndPinned (GR-06b): a finalize step leaves window, rule and intent of a Todo that was
\* done, archived or pinned when the finalizer found it; it archives only a Todo that was pending then, with
\* previous_status = that status.
UpgradeSparesTerminalAndPinned ==
    FinalizeStep =>
        \A i \in Items :
            LET f == last.fin[i]  u == todo[i]
            IN  Shown(f) =>
                    /\ (f.status \in {"done", "archived"} \/ ~Unpinned(f))
                          => (Exists(u) /\ WindowOf(u) = WindowOf(f) /\ u.rule = f.rule /\ u.intent = f.intent)
                    /\ (Exists(u) /\ u.status = "archived" /\ f.status # "archived")
                          => (f.status = "pending" /\ Unpinned(f) /\ u.prev = f.status)

\* G10 GenerationKeepsIntent (GR-06a, GR-08c): generation steps never change an existing Todo's intent.
GenerationKeepsIntent ==
    Act \in {"Drain", "Sync", "CreateTrigger", "UpgradeCall", "UpgradeInterrupted", "UpgradeResume", "UpgradeRacing"} =>
        \A i \in Items : (Exists(last.fin[i]) /\ Exists(todo[i])) => todo[i].intent = last.fin[i].intent

\* G11 AnchorMismatchRefused (GR-05, LC-G6): a tap against a cached subscription with another anchor, or a drain
\* against a stored subscription with another anchor, is refused with anchor_mismatch and writes nothing; a
\* same-anchor tap or drain is never refused for the anchor; no step changes sub.anchor once it is set.
AnchorMismatchRefused ==
    /\ (pre.sub.anchor # "none") => sub.anchor = pre.sub.anchor
    /\ Act = "Tap" =>
          LET cs == pre.cache[Dev].sub
          IN  IF cs.state # "none" /\ cs.anchor # last.anchor
              THEN last.outcome = "anchor_mismatch" /\ op = pre.op
              ELSE last.outcome # "anchor_mismatch"
    /\ (Act = "Drain" /\ last.outcome # "not_queued") =>
          IF pre.sub.state # "none" /\ pre.sub.anchor # pre.op[Dev].anchor
          THEN last.outcome = "anchor_mismatch" /\ todo = pre.todo /\ sub = pre.sub
          ELSE last.outcome # "anchor_mismatch"

\* G12 OneTodoPerItem (GR-11): a drain (create, reactivation, re-add) never changes an existing document's window,
\* rule, intent or status.
OneTodoPerItem ==
    Act = "Drain" =>
        \A i \in Items :
            Exists(pre.todo[i]) =>
                /\ Exists(todo[i])
                /\ WindowOf(todo[i]) = WindowOf(pre.todo[i]) /\ todo[i].rule = pre.todo[i].rule
                /\ todo[i].intent = pre.todo[i].intent /\ todo[i].status = pre.todo[i].status

\* G14 GhostWritesEarned: shown changes only on a Tap and only for its device; a create event (trig) starts only
\* with a new document and ends only on CreateTrigger; crev changes only with a new document; fin differs from the
\* state before the step only in UpgradeRacing and only on its item.
GhostWritesEarned ==
    /\ \A d \in Devices : shown[d] # pre.shown[d] => (Act = "Tap" /\ d = Dev)
    /\ \A i \in Items :
          /\ (todo[i].trig /\ ~(Exists(pre.todo[i]) /\ pre.todo[i].trig)) => ~Exists(pre.todo[i])
          /\ (Exists(pre.todo[i]) /\ pre.todo[i].trig /\ Exists(todo[i]) /\ ~todo[i].trig)
                => (Act = "CreateTrigger" /\ last.item = i)
          /\ (Exists(pre.todo[i]) /\ Exists(todo[i])) => todo[i].crev = pre.todo[i].crev
          /\ (last.fin[i] # pre.todo[i]) => (Act = "UpgradeRacing" /\ last.item = i)

\* G16 InactiveNeverStaged (GR-07): while the subscription is not active, no step stages it, marks a Todo with
\* the upgrade's pending_generation, or creates a hidden staged document.
InactiveNeverStaged ==
    pre.sub.state # "active" =>
        /\ ~(sub.gen = "staged" /\ pre.sub.gen # "staged")
        /\ \A i \in Items :
              /\ (Exists(todo[i]) /\ todo[i].pg) => (Exists(pre.todo[i]) /\ pre.todo[i].pg)
              /\ (Exists(todo[i]) /\ todo[i].hidden) => (Exists(pre.todo[i]) /\ pre.todo[i].hidden)

\* G17 RefusalAlerted (GR-05, GR-10): every refusal shows its code on the device that made the request.
RefusalAlerted ==
    last.outcome \in {"anchor_mismatch", "date_out_of_range"} => last.outcome \in alerts[Dev]

\* G18 DrainOnce (GR-12): a drain of an op that is not queued changes nothing; a drain that writes acknowledges
\* its op in the same step.
DrainOnce ==
    Act = "Drain" =>
        /\ pre.op[Dev].state # "queued" => (sub = pre.sub /\ todo = pre.todo /\ op = pre.op)
        /\ last.outcome = "ok" => op[Dev].state = "acknowledged"

\* ---------------------------------------------------------------- findings (plan step 12, design section 2)
\* Each finding is one invariant restricted to the step that shows it, so a violation in codetoday.cfg names the
\* finding and its trace ends in that step. The decided cfgs hold them (each follows from the full invariant).
\* F3: a drain with another anchor writes the missing Todos while the subscription keeps its anchor.
F3 == (Act = "Drain" /\ \E i \in Items : Created(i)) => AnchorMismatchRefused
\* F4: a user write during one upgrade call is overwritten, or a removal is archived with the plan-time status.
F4 == Act = "UpgradeRacing" => (UpgradeSparesTerminalAndPinned /\ UpgradeWritesTable)
\* F4b: a resume after a relative shift puts the staged window back under the new offset.
F4b == Act = "UpgradeResume" => UpgradeWritesTable
\* F5: the drain writes ended items (no filter), and the count uses start < today.
F5 == Act = "Drain" => (DrainCreatesExactlyUnended /\ CountMatchesCreated)
\* F9: an upgrade adds an item whose window ended.
F9 == Act \in {"UpgradeCall", "UpgradeRacing", "UpgradeResume"} => UpgradeAddsExactlyUnended
\* F10: an upgrade of an unsubscribed subscription stages it and its Todos.
F10 == Act \in {"UpgradeCall", "UpgradeInterrupted", "UpgradeResume"} => InactiveNeverStaged
\* F15: a legacy Todo changed (for example completed) before its create trigger keeps the one-day-late end.
F15 == LegacyEndTrimmed
\* F16: a resume on a later day finalizes a staged add whose window ended in between, or leaves its hidden document.
F16 == Act = "UpgradeResume" => (UpgradeAddsExactlyUnended /\ FinalizeLeavesNoHidden)
\* F17 (issue #100, no decided rule yet): an interrupted upgrade, an Unsubscribe and a re-add leave an active
\* subscription with a stage it can never finalize (its Todos keep pending_generation, a staged add stays hidden).
\* Not in any cfg's INVARIANTS: findings.sh shows it in codetoday and expects the decided cfg to show it too until
\* the owner decides the fix.
F17 == ~(staged.on /\ sub.state = "active" /\ sub.gen = "none")

\* Measurement only: one view per edge (state before, step, state after), without steps and the shown ghost.
\* Run with -workers 1 (breadth first), so the shallowest copy of each edge is the one kept; distinct views minus
\* the initial states = the edges the state-graph export would write after it drops the duplicates steps causes.
EdgeView == <<scen, pre, last, sub, todo, op, cache, staged, today, alerts>>
=============================================================================
