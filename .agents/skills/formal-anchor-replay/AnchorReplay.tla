---------------------------- MODULE AnchorReplay ----------------------------
\* M-ANCHOR: anchor replay, recalculation and reactivation (design-manchor-v2,
\* /Volumes/Build/Work/lanes/design-manchor-v2.md, sections 3 and 5).
\*
\* The action formulas are operational, transcribed from
\*   functions/src/lifecycle-dates.js (resolveWindow, alignTarget .nextTime,
\*     addCalendarComponents single clamp, shiftInclusiveEnd, the member gate)
\*   functions/src/lifecycle-shift.js (planChainShiftCommit: intents, the
\*     pinned bridge, replaysStoredWindow, the today floor)
\*   functions/src/chain-shift.js (scope, guide_anchor_conflict)
\*   functions/src/anchor-recalculation.js and anchor-recalculation-writes.js
\*     (op phases, supersede on a stale fingerprint or a terminal member)
\* with one deliberate difference: for the month part of the offset, Resolve
\* takes the end from the rule's duration at the shifted start (owner decision
\* G36, SR-023), where the code's resolveWindow moves the offset-zero end by
\* the offset. The day part moves both ends by the same days, as the code does
\* (owner decision 2026-11-25). The two differ only for a month offset of a
\* month duration (R2 here); the calendar oracle's Node ledger pins the code's
\* value (functions/test/calendar-oracle-known.json, CR-022/CR-043 on
\* formal/calendar-oracle). codetoday.cfg does not carry this difference.
\*
\* The invariants (design section 4) compare against Table, the clean-room
\* AnchorTable.tla that gen-anchor-table.py writes from the calendar oracle,
\* never against Resolve. ActionMatchesTable (an ASSUME) checks Resolve
\* against every Table row at parse time.
\*
\* The chain order and scope are ShiftCore's (formal-date-scheduler folder,
\* loaded with -DTLA-Library, see check.sh).
EXTENDS Integers, FiniteSets, Sequences, TLC, ShiftCore, AnchorTable

CONSTANTS Scenarios,        \* initial states, names from the Init block
          Actions,          \* action names this cfg enables
          ShiftOffsets,     \* offset names: "+1d", "-1d", "+1m", "-1m"
          SoloModes,        \* {"relative", "pinned"}
          Births,           \* civil birth dates EditBirth/BackfillCivil/SubscribeStale may write
          MaxSteps,
          Ghosts,           \* FALSE: last and steps stay fixed (liveness.cfg)
          MaxMemberWrites,  \* bound on member writes when Ghosts = FALSE
          MaxClientWrites,  \* bound on shifts, status writes and creates when Ghosts = FALSE
          \* Fix flags (AR-07..AR-11): TRUE in the decided cfgs, FALSE in codetoday.cfg.
          SuccessorOnSupersede, RecalcOnRestore, ReanchorOnReactivate, ReanchorOnCreate,
          ConflictScopeAll

-----------------------------------------------------------------------------
\* CALENDAR. Day 0 = 2031-01-01. Month index k: 0 = 2030-01, 12 = 2031-01.
\* The fragment spans 2030-01-01..2032-12-31 with the non-leap month table;
\* every reachable window stays inside 2030-2031 (a window outside Days is a
\* TLC evaluation error, not a silent wrap).

MonthLen == <<31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31>>
MonthStartInYear == <<0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334>>
MonthIndexes == 0..35
FirstDay(k) == (k \div 12) * 365 + MonthStartInYear[(k % 12) + 1] - 365
LenOf(k) == MonthLen[(k % 12) + 1]
Days == FirstDay(0)..(FirstDay(35) + LenOf(35) - 1)
DateOf == [n \in Days |->
             LET k == CHOOSE k \in MonthIndexes : FirstDay(k) <= n /\ n < FirstDay(k) + LenOf(k)
             IN  [mi |-> k, d |-> n - FirstDay(k) + 1]]
Min(a, b) == IF a < b THEN a ELSE b

\* addCalendarComponents: months first with one clamp (DC-CLAMP), then days.
AddMonths(n, k) == LET dt == DateOf[n] IN FirstDay(dt.mi + k) + Min(dt.d, LenOf(dt.mi + k)) - 1
Off0 == [m |-> 0, d |-> 0]
AddOff(a, b) == [m |-> a.m + b.m, d |-> a.d + b.d]
AddOffset(n, off) == AddMonths(n, off.m) + off.d
\* shiftInclusiveEnd: move the day after the end, step back one, never before the start.
ShiftInclusiveEnd(e, off, s) == LET x == AddOffset(e + 1, off) - 1 IN IF x < s THEN s ELSE x
\* nextMatchingDay (Foundation .nextTime): a target day the month lacks is the next month's 1st.
NextMatchingDay(base, day) ==
    LET mi == DateOf[base].mi
        Cand(o) == IF day <= LenOf(mi + o) THEN FirstDay(mi + o) + day - 1 ELSE FirstDay(mi + o + 1)
        o0 == CHOOSE o \in -1..2 : Cand(o) >= base /\ \A p \in -1..(o - 1) : Cand(p) < base
    IN  Cand(o0)

W(s, e) == [start |-> s, end |-> e]

\* Guide rules (design 3.1): R1 linear control, R2 non-linear (month distance,
\* target day 31, month duration), R3 on a school_entry_date subscription.
R1 == [name |-> "R1", dm |-> 0, dd |-> 30, tday |-> 0, um |-> 0, ud |-> 7]
R2 == [name |-> "R2", dm |-> 1, dd |-> 0, tday |-> 31, um |-> 1, ud |-> 0]
R3 == [name |-> "R3", dm |-> 0, dd |-> 14, tday |-> 0, um |-> 0, ud |-> 10]
RuleNamed(n) == CASE n = "R1" -> R1 [] n = "R2" -> R2 [] OTHER -> R3



\* resolveWindow, the non-portion branch: align the target after the distance,
\* move the start by the offset's months, end = the rule's duration from that
\* start - 1 (G36; the code moves the offset-zero past end by the offset
\* instead), then move both ends by the offset's days (owner 2026-11-25: a day
\* move keeps the day count). The start is still AddOffset(base, off).
InclusiveEnd(start, r) == LET past == AddMonths(start, r.um) + r.ud IN IF past > start THEN past - 1 ELSE start
Resolve(anchor, r, off) ==
    LET b0 == AddMonths(anchor, r.dm) + r.dd
        base == IF r.tday > 0 THEN NextMatchingDay(b0, r.tday) ELSE b0
        sm == AddMonths(base, off.m)
    IN  W(sm + off.d, InclusiveEnd(sm, r) + off.d)

\* A civil date as a day number, for the goldens below.
Day(y, mo, d) == FirstDay((y - 2030) * 12 + mo - 1) + d - 1
Wd(y1, m1, d1, y2, m2, d2) == W(Day(y1, m1, d1), Day(y2, m2, d2))

\* Step 6: the action formula agrees with the oracle's Table on every row.
ASSUME ActionMatchesTable ==
    \A p \in 1..Len(TablePairs), m \in TableMonths, d \in TableDays :
        LET row == TableRow(TablePairs[p][1], TablePairs[p][2], [m |-> m, d |-> d])
        IN  row[1] # NoRow =>
                Resolve(TablePairs[p][1], RuleNamed(TablePairs[p][2]), [m |-> m, d |-> d]) = W(row[1], row[2])

\* Twelve goldens for the owner to read (anchors: B1 2031-01-20, B2 2031-02-03,
\* school 2031-03-01; R1 = 30 days after, 7 days; R2 = 1 month after, aligned
\* to the 31st, 1 month; R3 = 14 days after, 10 days).
ASSUME Goldens ==
    LET B1d == Day(2031, 1, 20)  B2d == Day(2031, 2, 3)  Sd == Day(2031, 3, 1)
        M(m, d) == [m |-> m, d |-> d]
    IN  \* G-1..G-5: the five offset-zero windows.
        /\ Table(B1d, "R1", M(0, 0)) = Wd(2031, 2, 19, 2031, 2, 25)
        /\ Table(B2d, "R1", M(0, 0)) = Wd(2031, 3, 5, 2031, 3, 11)
        \* G-3: 01-20 + 1 month = 02-20; February has no 31st, so .nextTime gives 03-01.
        /\ Table(B1d, "R2", M(0, 0)) = Wd(2031, 3, 1, 2031, 3, 31)
        /\ Table(B2d, "R2", M(0, 0)) = Wd(2031, 3, 31, 2031, 4, 29)
        /\ Table(Sd, "R3", M(0, 0)) = Wd(2031, 3, 15, 2031, 3, 24)
        \* G-6: February clamp: 03-31 - 1 month = 02-28; end = 02-28 + 1 month - 1 day.
        /\ Table(B2d, "R2", M(-1, 0)) = Wd(2031, 2, 28, 2031, 3, 27)
        \* G-7: 03-31 + 1 month = 04-30 (clamp).
        /\ Table(B2d, "R2", M(1, 0)) = Wd(2031, 4, 30, 2031, 5, 29)
        \* G-8: +1 month twice is one +2 month offset: 05-31, not 05-30 (SR-041, no drift).
        /\ Table(B2d, "R2", M(1, 0)) # Table(B2d, "R2", M(2, 0))
        /\ Table(B2d, "R2", M(2, 0)) = Wd(2031, 5, 31, 2031, 6, 29)
        \* G-9: cancel-back: +1 month then -1 month sums to zero and returns to the baseline.
        /\ Table(B2d, "R2", AddOff(M(1, 0), M(-1, 0))) = Wd(2031, 3, 31, 2031, 4, 29)
        \* G-10: a day move of a month-duration item keeps the day count (owner
        \* 2026-11-25): 03-01..03-31 - 1 day = 02-28..03-30, as the code writes.
        /\ Table(B1d, "R2", M(0, -1)) = Wd(2031, 2, 28, 2031, 3, 30)
        \* G-11: a 7-day item + 1 month keeps 7 days.
        /\ Table(B1d, "R1", M(1, 0)) = Wd(2031, 3, 19, 2031, 3, 25)
        \* G-12: the pinned bridge's day offset (02-19 + 37 days): 03-28..04-03.
        /\ Table(B1d, "R1", M(0, 37)) = Wd(2031, 3, 28, 2031, 4, 3)

-----------------------------------------------------------------------------
\* DOMAIN CONSTANTS (design 3.2)

Todos == {"t1", "t2", "t3"}
IdRankOf == ("t1" :> 1 @@ "t2" :> 2 @@ "t3" :> 3)
SortOrderOf == ("t1" :> 1 @@ "t2" :> 2 @@ "t3" :> 1)
Subs == {"s1", "s2"}
Sub == ("t1" :> "s1" @@ "t2" :> "s1" @@ "t3" :> "s2")
RuleOf == ("t1" :> R1 @@ "t2" :> R2 @@ "t3" :> R3)
\* t1, t2: birth_date kind, anchored on the member's civil date; t3: school_entry_date, on s2's anchor.
AnchorKind == ("t1" :> "birth" @@ "t2" :> "birth" @@ "t3" :> "school")

NoDay == -100000
Unread == -200000                       \* last.anchorUsed[t] when the step read no anchor for t
CivilDay(c) == CASE c = "B1" -> Day(2031, 1, 20)
                 [] c = "B2" -> Day(2031, 2, 3)
                 [] OTHER    -> NoDay
\* The Timestamp a client writes with each civil date (birth_date); T3 is a
\* local-midnight Timestamp on another UTC day.
Tag(c) == IF c = "B1" THEN "T1" ELSE "T2"
SchoolAnchor == Day(2031, 3, 1)

OffsetNamed(n) == CASE n = "+1d" -> [m |-> 0, d |-> 1]
                    [] n = "-1d" -> [m |-> 0, d |-> -1]
                    [] n = "+1m" -> [m |-> 1, d |-> 0]
                    [] OTHER     -> [m |-> -1, d |-> 0]

ASSUME Scenarios \subseteq {"fresh", "legacy", "pinned", "unknown", "conflict", "conflictNoRule",
                            "archivedTodo", "archivedDone", "past", "subscribe"} /\ Scenarios # {}
ASSUME ShiftOffsets \subseteq {"+1d", "-1d", "+1m", "-1m"}
ASSUME SoloModes \subseteq {"relative", "pinned"}
ASSUME Births \subseteq {"B1", "B2"}
ASSUME Actions \subseteq {"ShiftSolo", "ShiftChain", "Complete", "Revert", "Reanchor",
                          "EditBirth", "EditBirthInterrupted", "WriteTimestampOnly",
                          "WriteAnchorsRow", "BackfillCivil", "ArchiveMember", "RestoreMember",
                          "SubscribeStale", "Recalc", "ArchiveTodo", "RestoreTodo"}

NoIntent == [kind |-> "none", off |-> Off0, s |-> 0, e |-> 0]
Relative(o) == [kind |-> "relative", off |-> o, s |-> 0, e |-> 0]
Pinned(s, e) == [kind |-> "pinned", off |-> Off0, s |-> s, e |-> e]
OffsetOf(i) == IF i.kind = "relative" THEN i.off ELSE Off0

-----------------------------------------------------------------------------
VARIABLES todo,        \* [Todos -> [status, window, prev, byCascade, intent, due]]
          member,      \* [civil, ts, row, archived]
          subAnchor,   \* [Subs -> anchor.date day, or NoDay]
          backfill,    \* [Subs -> "ok" | "conflict"]; fixed for a behaviour
          hasRule,     \* [Todos -> BOOLEAN]: the Todo has a schedule_rule; fixed for a behaviour
          ops,         \* live recalculation ops: [id, phase (gen0, gen1, running), fp, manifest]
          today,       \* civil today; fixed for a behaviour
          onGrid,      \* ghost: [Todos -> BOOLEAN] (design 3.3)
          memberWrites, clientWrites, \* liveness bounds; 0 when Ghosts
          last, steps  \* the step record and the step count (write-only for actions)

vars == <<todo, member, subAnchor, backfill, hasRule, ops, today, onGrid, memberWrites, clientWrites,
          last, steps>>
\* TLC VIEW: every variable but the step record. No action reads last, so two
\* states that differ only in last have the same successors; the step checks
\* below are action properties, which TLC evaluates on every transition.
StateView == <<todo, member, subAnchor, backfill, hasRule, ops, today, onGrid, memberWrites,
               clientWrites, steps>>

Fp(mem) == <<mem.civil, mem.ts>>        \* ANCHOR_FIELDS = birth_date, birth_civil_date

\* AR-01 (action side): a birth kind Todo reads the member's civil date only; a
\* school kind Todo reads its subscription's anchor unless the backfill is a
\* conflict. A Todo without a schedule_rule has no anchor.
Anchor(t, mem, sa) ==
    IF ~hasRule[t] THEN NoDay
    ELSE IF AnchorKind[t] = "birth" THEN CivilDay(mem.civil)
    ELSE IF backfill[Sub[t]] = "conflict" THEN NoDay
    ELSE sa[Sub[t]]

NoAnchors == [t \in Todos |-> Unread]
Step(action, t, off, mode) ==
    [action |-> action, target |-> t, off |-> off, mode |-> mode, ok |-> TRUE, err |-> "none",
     anchorUsed |-> NoAnchors]
NoStep == Step("Init", "t1", Off0, "none")

\* ---------------------------------------------------------------------------
\* INIT (design 3.2)

PresentTodo(w, i) == [status |-> "pending", window |-> w, prev |-> "none", byCascade |-> FALSE,
                      intent |-> i, due |-> "none"]
AbsentTodo == [status |-> "absent", window |-> W(0, 0), prev |-> "none", byCascade |-> FALSE,
               intent |-> NoIntent, due |-> "none"]
Fresh(t, b) == Resolve(IF AnchorKind[t] = "birth" THEN CivilDay(b) ELSE SchoolAnchor, RuleOf[t], Off0)
Plus(w, n) == W(w.start + n, w.end + n)

\* legacy: t2's start one day off its replay. past: t2's end one day off (an
\* on-grid start with an off-grid end replays, AR-03), and today = 03-01, after
\* t1's end. conflictNoRule: t3 is a pinned Guide Todo without schedule_rule in
\* the conflict subscription (F7).
InitTodos(sc) ==
    LET base == [t \in Todos |-> PresentTodo(Fresh(t, "B1"), NoIntent)]
    IN  CASE sc = "legacy"   -> [base EXCEPT !["t2"].window = Plus(@, 1)]
          [] sc = "pinned"   -> [base EXCEPT !["t1"].window = Plus(@, 9),
                                             !["t1"].intent = Pinned(Plus(Fresh("t1", "B1"), 9).start,
                                                                     Plus(Fresh("t1", "B1"), 9).end)]
          [] sc = "conflict" -> [base EXCEPT !["t3"].window = Plus(@, 1)]
          [] sc = "conflictNoRule" -> [base EXCEPT !["t3"].intent = Pinned(base["t3"].window.start,
                                                                           base["t3"].window.end)]
          [] sc = "archivedTodo" -> [base EXCEPT !["t1"].status = "archived", !["t1"].prev = "pending"]
          [] sc = "archivedDone" -> [base EXCEPT !["t1"].status = "archived", !["t1"].prev = "done"]
          [] sc = "subscribe" -> [base EXCEPT !["t2"] = AbsentTodo]
          [] sc = "past" -> [base EXCEPT !["t2"].window.end = @ + 1]
          [] OTHER -> base

InitMember(sc) ==
    [civil |-> IF sc = "unknown" THEN "none" ELSE "B1", ts |-> "T1", row |-> "R1", archived |-> FALSE]
InitSubAnchor(sc) == ("s1" :> (IF sc = "unknown" THEN NoDay ELSE CivilDay("B1")) @@ "s2" :> SchoolAnchor)
InitBackfill(sc) == ("s1" :> "ok" @@ "s2" :> (IF sc \in {"conflict", "conflictNoRule"} THEN "conflict" ELSE "ok"))
InitHasRule(sc) == [t \in Todos |-> ~(sc = "conflictNoRule" /\ t = "t3")]
InitToday(sc) == IF sc = "past" THEN Day(2031, 3, 1) ELSE 0

\* onGrid starts TRUE where the stored window is the Table row of its anchor.
\* (Written against the Table and the contract anchor below, as the invariants are.)
ContractAnchorIn(hr, bf, t, mem, sa) ==
    IF ~hr[t] THEN NoDay
    ELSE CASE AnchorKind[t] = "birth" /\ mem.civil = "none" -> NoDay
           [] AnchorKind[t] = "birth"                        -> CivilDay(mem.civil)
           [] bf[Sub[t]] = "conflict"                        -> NoDay
           [] OTHER                                          -> sa[Sub[t]]

Init ==
    \E sc \in Scenarios :
        /\ todo = InitTodos(sc)
        /\ member = InitMember(sc)
        /\ subAnchor = InitSubAnchor(sc)
        /\ backfill = InitBackfill(sc)
        /\ hasRule = InitHasRule(sc)
        /\ today = InitToday(sc)
        /\ ops = {}
        /\ onGrid = [t \in Todos |->
                        LET a == ContractAnchorIn(hasRule, backfill, t, member, subAnchor)
                        IN  /\ todo[t].status # "absent"
                            /\ todo[t].intent.kind # "pinned"
                            /\ a # NoDay
                            /\ todo[t].window = Table(a, RuleOf[t].name, OffsetOf(todo[t].intent))]
        /\ memberWrites = 0
        /\ clientWrites = 0
        /\ last = NoStep
        /\ steps = 0

\* ---------------------------------------------------------------------------
\* STEP PLUMBING

Commit(step, nTodo, nMember, nSub, nOps, nGrid, mw, cw) ==
    /\ todo' = nTodo
    /\ member' = nMember
    /\ subAnchor' = nSub
    /\ ops' = nOps
    /\ onGrid' = nGrid
    /\ UNCHANGED <<today, backfill, hasRule>>
    /\ IF Ghosts
       THEN /\ last' = step /\ steps' = steps + 1
            /\ UNCHANGED <<memberWrites, clientWrites>>
       ELSE /\ UNCHANGED <<last, steps>>
            /\ memberWrites' = memberWrites + mw
            /\ clientWrites' = clientWrites + cw

Refuse(step, err) ==
    Commit([step EXCEPT !.ok = FALSE, !.err = err], todo, member, subAnchor, ops, onGrid, 0, 1)

MemberWriteAllowed == Ghosts \/ memberWrites < MaxMemberWrites
ClientWriteAllowed == Ghosts \/ clientWrites < MaxClientWrites

Present(st) == {t \in Todos : st[t].status # "absent"}
NewOpId(os) == CHOOSE i \in 1..3 : i \notin {o.id : o \in os}
\* recalculateMemberAnchors creates the op and runs the generation call at once:
\* one page holds every Todo (PAGE_SIZE 100 > 3), so phase gen1 with the
\* manifest; gen0 when that call failed (EditBirthInterrupted) or for a successor.
NewOp(os, phase, mem, st) ==
    [id |-> NewOpId(os), phase |-> phase, fp |-> Fp(mem),
     manifest |-> IF phase = "gen1" THEN Present(st) ELSE {}]

\* AR-05 / AR-09 / AR-10: recompute one Todo from its anchor, offset kept.
\* Pending, unpinned, known anchor; done, archived and pinned Todos stay put.
Eligible(st, mem, sa, t) ==
    /\ st[t].status = "pending"
    /\ st[t].intent.kind # "pinned"
    /\ Anchor(t, mem, sa) # NoDay
Recomputed(st, mem, sa, t) == Resolve(Anchor(t, mem, sa), RuleOf[t], OffsetOf(st[t].intent))

\* memberAnchorRecalculationGate (lifecycle-dates.js), for a live member.
GateRuns(before, after) ==
    /\ before.civil # after.civil
    /\ after.civil # "none"
    /\ ~(before.civil = "none" /\ before.ts = after.ts)

\* recalculatedSubscriptionAnchor: a birth kind anchor follows the civil date;
\* the school anchor moves only across a year (births are same-year here).
SubAnchorsAfter(sa, civil) ==
    [s \in Subs |-> IF s = "s1" /\ sa[s] # NoDay /\ backfill[s] # "conflict" THEN CivilDay(civil) ELSE sa[s]]

\* ---------------------------------------------------------------------------
\* SHIFTS (AR-03, AR-04, AR-11, AR-12)

\* One Todo's update under planChainShiftCommit. mode: "relative" | "pinned"
\* (solo) or "chain".
ShiftOne(c, off, mode) ==
    LET i == todo[c].intent
        w == todo[c].window
        a == Anchor(c, member, subAnchor)
        r == RuleOf[c]
        s == AddOffset(w.start, off)
        e == ShiftInclusiveEnd(w.end, off, s)
    IN  IF mode = "pinned" THEN [window |-> W(s, e), intent |-> Pinned(s, e), replayed |-> FALSE]
        ELSE IF mode = "chain" /\ i.kind = "pinned" THEN
            LET ps == AddOffset(i.s, off)
            IN  [window |-> W(s, e), intent |-> Pinned(ps, ShiftInclusiveEnd(i.e, off, ps)), replayed |-> FALSE]
        ELSE
            LET acc == IF mode = "relative"
                       THEN (IF i.kind = "relative" THEN AddOff(i.off, off) ELSE off)
                       ELSE AddOff(OffsetOf(i), off)
                \* AR-04 pinned bridge: a solo relative shift over a pin re-measures from the baseline.
                bridge == mode = "relative" /\ i.kind = "pinned" /\ a # NoDay
                nextOff == IF bridge THEN [m |-> 0, d |-> s - Resolve(a, r, Off0).start] ELSE acc
                \* AR-03 replaysStoredWindow: pinned, or the stored start is the replay start.
                replays == a # NoDay /\ (i.kind = "pinned" \/ Resolve(a, r, OffsetOf(i)).start = w.start)
            IN  [window |-> IF replays THEN Resolve(a, r, nextOff) ELSE W(s, e),
                 intent |-> Relative(nextOff), replayed |-> replays]

ShiftScope(t, off, mode, scope, action) ==
    LET res == [c \in scope |-> ShiftOne(c, off, mode)]
        step == [Step(action, t, off, mode) EXCEPT
                    !.anchorUsed = [c \in Todos |-> IF c \in scope THEN Anchor(c, member, subAnchor) ELSE Unread]]
        \* AR-11: any scope Todo of a conflict subscription (Swift). Node today
        \* checks the rule-based scope Todos only (ConflictScopeAll FALSE, F7).
        conflict == \E c \in scope : backfill[Sub[c]] = "conflict" /\ (ConflictScopeAll \/ hasRule[c])
        past == \E c \in scope : res[c].window.end < today
        nTodo == [c \in Todos |-> IF c \in scope
                                  THEN [todo[c] EXCEPT !.window = res[c].window, !.intent = res[c].intent]
                                  ELSE todo[c]]
        nGrid == [c \in Todos |-> IF c \in scope /\ res[c].intent.kind = "relative"
                                  THEN res[c].replayed ELSE onGrid[c]]
    IN  /\ ClientWriteAllowed
        /\ IF conflict THEN Refuse(step, "guide_anchor_conflict")
           ELSE IF past THEN Refuse(step, "past_window")
           ELSE Commit(step, nTodo, member, subAnchor, ops, nGrid, 0, 1)

ShiftSolo(t, off, mode) ==
    /\ todo[t].status = "pending"
    /\ ShiftScope(t, off, mode, {t}, "ShiftSolo")

ShiftChain(t, off) ==
    /\ todo[t].status = "pending"
    /\ ShiftScope(t, off, "chain", ChainScopeOf(todo, Sub, SortOrderOf, IdRankOf, t), "ShiftChain")

\* ---------------------------------------------------------------------------
\* MEMBER WRITES

\* One member document write and the onMemberUpdated trigger. A live member runs
\* the gate: subscription anchors updated, op created with its generation page
\* (gen1), or gen0 when the generation call failed. A terminal member is ignored
\* today; with AR-08 a civil change still moves the subscription anchors (no op).
MemberWrite(after, phase, step, nGrid) ==
    LET runs == ~member.archived /\ GateRuns(member, after)
        nSub == IF runs \/ (member.archived /\ RecalcOnRestore /\ GateRuns(member, after))
                THEN SubAnchorsAfter(subAnchor, after.civil) ELSE subAnchor
        nOps == IF runs THEN ops \cup {NewOp(ops, phase, after, todo)} ELSE ops
    IN  /\ MemberWriteAllowed
        /\ runs => Cardinality(ops) < 2
        /\ Commit(step, todo, after, nSub, nOps, nGrid, 1, 0)

\* EditBirth: civil and Timestamp together (current iOS).
EditBirthWith(b, phase, action) ==
    /\ b # member.civil
    /\ MemberWrite([member EXCEPT !.civil = b, !.ts = Tag(b)], phase, Step(action, "t1", Off0, b), onGrid)

EditBirth(b) == EditBirthWith(b, "gen1", "EditBirth")
EditBirthInterrupted(b) == EditBirthWith(b, "gen0", "EditBirthInterrupted")

\* A Timestamp-only write (pre-civil iOS): the gate skips it (F1).
WriteTimestampOnly ==
    /\ member.ts # "T3"
    /\ MemberWrite([member EXCEPT !.ts = "T3"], "gen1", Step("WriteTimestampOnly", "t1", Off0, "none"), onGrid)

\* The dead anchors[] row: not in the fingerprint, the gate ignores it (LC-ROW).
WriteAnchorsRow ==
    MemberWrite([member EXCEPT !.row = IF @ = "R1" THEN "R2" ELSE "R1"], "gen1",
                Step("WriteAnchorsRow", "t1", Off0, "none"), onGrid)

\* The ADR 0002 civil backfill: civil none -> b, Timestamp unchanged; gate
\* ignored. A Todo whose window is already the Table row of b is on the grid.
BackfillCivil(b) ==
    LET after == [member EXCEPT !.civil = b]
    IN  /\ member.civil = "none"
        /\ MemberWrite(after, "gen1", Step("BackfillCivil", "t1", Off0, b),
                       [t \in Todos |-> onGrid[t] \/
                                        (/\ AnchorKind[t] = "birth" /\ hasRule[t]
                                         /\ todo[t].status # "absent" /\ todo[t].intent.kind # "pinned"
                                         /\ todo[t].window = Resolve(CivilDay(b), RuleOf[t], OffsetOf(todo[t].intent)))])

\* Archive cascade (index-notifications.js): pending Todos of the member are archived.
ArchiveMember ==
    /\ MemberWriteAllowed
    /\ ~member.archived
    /\ Commit(Step("ArchiveMember", "t1", Off0, "none"),
              [t \in Todos |-> IF todo[t].status = "pending"
                               THEN [todo[t] EXCEPT !.status = "archived", !.prev = "pending", !.byCascade = TRUE]
                               ELSE todo[t]],
              [member EXCEPT !.archived = TRUE], subAnchor, ops, onGrid, 1, 0)

\* restoreMember(restoreTodos: true): the cascade's Todos go back first, then
\* archived_at clears; the trigger's gate ignores it today. AR-08: an op runs
\* without the civil gate when the member has a civil date.
\* Q-07 (restore-window.js, the code today, so no fix flag): a Todo that goes
\* back to pending is recomputed from the current anchor with its user offset;
\* a pinned Todo or an unknown anchor keeps the stored window. No today check:
\* a recomputed window that has ended is written as is (overdue, SR-015).
RestoreMember ==
    LET back(t) == todo[t].status = "archived" /\ todo[t].byCascade
        restored == [t \in Todos |-> IF back(t)
                                     THEN [todo[t] EXCEPT !.status = todo[t].prev, !.prev = "none", !.byCascade = FALSE,
                                                          !.due = IF todo[t].prev = "pending" /\ @ # "create"
                                                                  THEN "reactivate" ELSE @]
                                     ELSE todo[t]]
        reads(t) == back(t) /\ restored[t].status = "pending" /\ restored[t].intent.kind # "pinned"
        hit(t) == back(t) /\ Eligible(restored, member, subAnchor, t)
        nTodo == [t \in Todos |-> IF hit(t)
                                  THEN [restored[t] EXCEPT !.window = Recomputed(restored, member, subAnchor, t)]
                                  ELSE restored[t]]
        after == [member EXCEPT !.archived = FALSE]
        runs == RecalcOnRestore /\ member.civil # "none"
        nOps == IF runs THEN ops \cup {NewOp(ops, "gen1", after, nTodo)} ELSE ops
    IN  /\ MemberWriteAllowed
        /\ member.archived
        /\ runs => Cardinality(ops) < 2
        /\ Commit([Step("RestoreMember", "t1", Off0, "none") EXCEPT
                      !.anchorUsed = [t \in Todos |-> IF reads(t) THEN Anchor(t, member, subAnchor) ELSE Unread]],
                  nTodo, after, subAnchor, nOps, [t \in Todos |-> onGrid[t] \/ hit(t)], 1, 0)

\* A device whose cached member civil date is c adds the Guide that holds t2
\* (TodoRepositoryGuides guideCreatePayload). The cache is the action's
\* parameter, so a stale second device needs no cache variable. AR-10 queues
\* the server's re-resolve.
SubscribeStale(c) ==
    /\ ClientWriteAllowed
    /\ todo["t2"].status = "absent"
    /\ Commit(Step("SubscribeStale", "t2", Off0, c),
              [todo EXCEPT !["t2"] = [PresentTodo(Resolve(CivilDay(c), R2, Off0), NoIntent) EXCEPT !.due = "create"]],
              member, subAnchor, ops, [onGrid EXCEPT !["t2"] = TRUE], 0, 1)

\* ---------------------------------------------------------------------------
\* RECALCULATION (resumeAnchorRecalculation, one call per step)

Stale(o) == member.archived \/ Fp(member) # o.fp

\* supersedeAnchorRecalculation; AR-07 adds a successor op for the current
\* fingerprint when the member is live. It takes the freed slot.
Supersede(o) ==
    LET rest == ops \ {o}
    IN  IF SuccessorOnSupersede /\ ~member.archived
        THEN rest \cup {NewOp(rest, "gen0", member, todo)}
        ELSE rest

RecalcStep(name, outcome) == [Step(name, "t1", Off0, "none") EXCEPT !.err = outcome]

RecalcGenerate(o) ==
    /\ o.phase = "gen0"
    /\ IF Stale(o)
       THEN Commit(RecalcStep("RecalcGenerate", "superseded"), todo, member, subAnchor, Supersede(o), onGrid, 0, 0)
       ELSE Commit(RecalcStep("RecalcGenerate", "advanced"), todo, member, subAnchor,
                   (ops \ {o}) \cup {[o EXCEPT !.phase = "gen1", !.manifest = Present(todo)]}, onGrid, 0, 0)

RecalcSeal(o) ==
    /\ o.phase = "gen1"
    /\ IF Stale(o)
       THEN Commit(RecalcStep("RecalcSeal", "superseded"), todo, member, subAnchor, Supersede(o), onGrid, 0, 0)
       ELSE Commit(RecalcStep("RecalcSeal", "advanced"), todo, member, subAnchor,
                   (ops \ {o}) \cup {[o EXCEPT !.phase = "running"]}, onGrid, 0, 0)

\* Effect and finalizer: AR-05 on every manifest Todo at apply time (writes.js
\* re-reads each Todo in the transaction), then completed (the op leaves).
RecalcApplyFinalize(o) ==
    LET hit(t) == t \in o.manifest /\ Eligible(todo, member, subAnchor, t)
    IN  /\ o.phase = "running"
        /\ IF Stale(o)
           THEN Commit(RecalcStep("RecalcApplyFinalize", "superseded"), todo, member, subAnchor,
                       Supersede(o), onGrid, 0, 0)
           ELSE Commit([RecalcStep("RecalcApplyFinalize", "completed") EXCEPT
                           !.anchorUsed = [t \in Todos |-> IF t \in o.manifest /\ todo[t].status = "pending"
                                                              /\ todo[t].intent.kind # "pinned"
                                                           THEN Anchor(t, member, subAnchor) ELSE Unread]],
                       [t \in Todos |-> IF hit(t)
                                        THEN [todo[t] EXCEPT !.window = Recomputed(todo, member, subAnchor, t)]
                                        ELSE todo[t]],
                       member, subAnchor, ops \ {o},
                       [t \in Todos |-> onGrid[t] \/ hit(t)], 0, 0)

\* ---------------------------------------------------------------------------
\* TODO STATUS WRITES (client) AND THE SERVER REACTION (AR-09, AR-10)

Complete(t) ==
    /\ ClientWriteAllowed
    /\ todo[t].status = "pending"
    /\ Commit(Step("Complete", t, Off0, "none"), [todo EXCEPT ![t].status = "done"],
              member, subAnchor, ops, onGrid, 0, 1)

Revert(t) ==
    /\ ClientWriteAllowed
    /\ todo[t].status = "done"
    /\ Commit(Step("Revert", t, Off0, "none"),
              [todo EXCEPT ![t].status = "pending", ![t].due = IF @ = "create" THEN @ ELSE "reactivate"],
              member, subAnchor, ops, onGrid, 0, 1)

ArchiveTodo(t) ==
    /\ ClientWriteAllowed
    /\ todo[t].status \in {"pending", "done"}
    /\ Commit(Step("ArchiveTodo", t, Off0, "none"),
              [todo EXCEPT ![t].status = "archived", ![t].prev = todo[t].status, ![t].byCascade = FALSE],
              member, subAnchor, ops, onGrid, 0, 1)

\* Q-07 (TodoRestoreWindow.fields on iOS, todo-lifecycle.js restoreTodo on the
\* server): the restore transaction reads the anchor and recomputes a Todo that
\* goes back to pending, as RestoreMember does. The Reanchor trigger it queues
\* (AR-09) then writes the same row unless the anchor moved in between.
RestoreTodo(t) ==
    LET restored == [todo EXCEPT ![t].status = todo[t].prev, ![t].prev = "none", ![t].byCascade = FALSE,
                                 ![t].due = IF todo[t].prev = "pending" /\ @ # "create" THEN "reactivate" ELSE @]
        reads == restored[t].status = "pending" /\ restored[t].intent.kind # "pinned"
        hit == Eligible(restored, member, subAnchor, t)
    IN  /\ ClientWriteAllowed
        /\ todo[t].status = "archived"
        /\ Commit([Step("RestoreTodo", t, Off0, "none") EXCEPT
                      !.anchorUsed = [c \in Todos |-> IF reads /\ c = t THEN Anchor(t, member, subAnchor) ELSE Unread]],
                  IF hit THEN [restored EXCEPT ![t].window = Recomputed(restored, member, subAnchor, t)] ELSE restored,
                  member, subAnchor, ops, [onGrid EXCEPT ![t] = @ \/ hit], 0, 1)

\* The trigger queued by a reactivation or a create. With its fix flag on, a
\* pending, unpinned Todo with a known anchor is recomputed; otherwise the
\* trigger runs and changes nothing (the code today has no such trigger).
Reanchor(t) ==
    LET on == IF todo[t].due = "create" THEN ReanchorOnCreate ELSE ReanchorOnReactivate
        hit == on /\ Eligible(todo, member, subAnchor, t)
    IN  /\ todo[t].due # "none"
        /\ Commit([Step("Reanchor", t, Off0, "none") EXCEPT
                      !.anchorUsed = [c \in Todos |-> IF on /\ c = t THEN Anchor(t, member, subAnchor) ELSE Unread]],
                  [todo EXCEPT ![t].due = "none",
                               ![t].window = IF hit THEN Recomputed(todo, member, subAnchor, t) ELSE @],
                  member, subAnchor, ops, [onGrid EXCEPT ![t] = @ \/ hit], 0, 0)

\* ---------------------------------------------------------------------------

On(a) == a \in Actions

RecalcNext == On("Recalc") /\ \E o \in ops : RecalcGenerate(o) \/ RecalcSeal(o) \/ RecalcApplyFinalize(o)
ReanchorNext == On("Reanchor") /\ \E t \in Todos : Reanchor(t)

Next ==
    /\ ~Ghosts \/ steps < MaxSteps
    /\ \/ On("ShiftSolo") /\ \E t \in Todos, n \in ShiftOffsets, m \in SoloModes : ShiftSolo(t, OffsetNamed(n), m)
       \/ On("ShiftChain") /\ \E t \in Todos, n \in ShiftOffsets : ShiftChain(t, OffsetNamed(n))
       \/ On("Complete") /\ \E t \in Todos : Complete(t)
       \/ On("Revert") /\ \E t \in Todos : Revert(t)
       \/ On("ArchiveTodo") /\ \E t \in Todos : ArchiveTodo(t)
       \/ On("RestoreTodo") /\ \E t \in Todos : RestoreTodo(t)
       \/ ReanchorNext
       \/ On("EditBirth") /\ \E b \in Births : EditBirth(b)
       \/ On("EditBirthInterrupted") /\ \E b \in Births : EditBirthInterrupted(b)
       \/ On("WriteTimestampOnly") /\ WriteTimestampOnly
       \/ On("WriteAnchorsRow") /\ WriteAnchorsRow
       \/ On("BackfillCivil") /\ \E b \in Births : BackfillCivil(b)
       \/ On("ArchiveMember") /\ ArchiveMember
       \/ On("RestoreMember") /\ RestoreMember
       \/ On("SubscribeStale") /\ \E c \in Births : SubscribeStale(c)
       \/ RecalcNext

Spec == Init /\ [][Next]_vars
\* liveness.cfg: weak fairness of the server steps (recalculation and the trigger).
FairSpec == Spec /\ WF_vars(RecalcNext) /\ WF_vars(ReanchorNext)


\* ===========================================================================
\* INVARIANTS (design section 4). They read the Table, the pre-state and the
\* step record, never an action helper (ShiftOne, ChainScopeOf, Anchor,
\* Eligible, Resolve). The step checks are action properties [][P]_vars, which
\* TLC evaluates on every transition, also into a state it has already seen
\* (the cfgs use VIEW StateView). The calendar primitives AddOffset and
\* ShiftInclusiveEnd are shared: no mutant edits them (ActionMatchesTable would
\* catch it first).

RuleName(t) == RuleOf[t].name
\* AR-01, written from the rule text: a birth/due kind reads birth_civil_date
\* only (never the Timestamp or anchors[]); a school kind reads the
\* subscription's anchor.date unless anchor_backfill is conflict.
ContractAnchor(t, mem, sa) == ContractAnchorIn(hasRule, backfill, t, mem, sa)
OnTable(st, mem, sa, t) == st[t].window = Table(ContractAnchor(t, mem, sa), RuleName(t), OffsetOf(st[t].intent))
\* A pending, rule-based, unpinned Todo whose anchor is known.
Anchored(st, mem, sa, t) ==
    /\ st[t].status = "pending"
    /\ st[t].intent.kind # "pinned"
    /\ ContractAnchor(t, mem, sa) # NoDay

IsShift(s) == s.action \in {"ShiftSolo", "ShiftChain"}
StatusActions == {"Complete", "Revert", "ArchiveTodo", "RestoreTodo"}
MemberActions == {"EditBirth", "EditBirthInterrupted", "WriteTimestampOnly", "WriteAnchorsRow",
                  "BackfillCivil", "ArchiveMember", "RestoreMember"}
ServerWrites == {"RecalcApplyFinalize", "Reanchor"}

\* The contract scope of a shift in the pre-state: the target alone, or the
\* pending Todos of its subscription whose <<start, sort_order, id>> key is not
\* below the target's (SR-060..SR-062, ShiftCore's KeyLess).
InvScope(s) ==
    IF s.action = "ShiftSolo" THEN {s.target}
    ELSE {c \in Todos : /\ todo[c].status = "pending"
                        /\ Sub[c] = Sub[s.target]
                        /\ ~KeyLess(ChainKey(todo, SortOrderOf, IdRankOf, c),
                                    ChainKey(todo, SortOrderOf, IdRankOf, s.target))}

\* The contract result of a shift for one scope Todo c (SR-022/023/041/042/
\* 051/052/063/064 and AR-03/AR-04), from the pre-state and the Table.
ContractReplays(c) ==
    LET a == ContractAnchor(c, member, subAnchor)
        i == todo[c].intent
    IN  a # NoDay /\ (i.kind = "pinned" \/ Table(a, RuleName(c), OffsetOf(i)).start = todo[c].window.start)
RelativePath(c, mode) == mode = "relative" \/ (mode = "chain" /\ todo[c].intent.kind # "pinned")
ContractShift(c, off, mode) ==
    LET a == ContractAnchor(c, member, subAnchor)
        i == todo[c].intent
        w == todo[c].window
        s == AddOffset(w.start, off)
        e == ShiftInclusiveEnd(w.end, off, s)
    IN  IF mode = "pinned" THEN [window |-> W(s, e), intent |-> Pinned(s, e)]
        ELSE IF mode = "chain" /\ i.kind = "pinned" THEN
            LET ps == AddOffset(i.s, off)
                pe == ShiftInclusiveEnd(i.e, off, ps)
            IN  [window |-> W(ps, pe), intent |-> Pinned(ps, pe)]
        ELSE
            LET nOff == IF mode = "relative" /\ i.kind = "pinned"
                        THEN (IF a # NoDay THEN [m |-> 0, d |-> s - Table(a, RuleName(c), Off0).start] ELSE off)
                        ELSE AddOff(OffsetOf(i), off)
            IN  [window |-> IF ContractReplays(c) THEN Table(a, RuleName(c), nOff) ELSE W(s, e),
                 intent |-> Relative(nOff)]

ConflictInScope(s) == \E c \in InvScope(s) : backfill[Sub[c]] = "conflict"

\* --- A1 AnchorFromCivilOnly (AR-01): every anchor a step read is the contract anchor.
AnchorFromCivilOnlyStep ==
    \A t \in Todos : last'.anchorUsed[t] # Unread => last'.anchorUsed[t] = ContractAnchor(t, member, subAnchor)
AnchorFromCivilOnly == [][AnchorFromCivilOnlyStep]_vars

\* --- A2 NonAnchorWritesKeepSchedule (AR-02).
NonAnchorWritesKeepScheduleStep ==
    last'.action \in {"WriteTimestampOnly", "WriteAnchorsRow", "BackfillCivil"} =>
        /\ \A t \in Todos : todo'[t].window = todo[t].window /\ todo'[t].intent = todo[t].intent
        /\ subAnchor' = subAnchor
NonAnchorWritesKeepSchedule == [][NonAnchorWritesKeepScheduleStep]_vars

\* --- A3 ReplayGate (AR-03, AR-13): an accepted relative-path shift writes the
\* Table row of the summed offset when the gate replays, else the stored move.
ReplayGateStep ==
    IsShift(last') /\ last'.ok =>
        \A c \in InvScope(last') :
            RelativePath(c, last'.mode) => todo'[c].window = ContractShift(c, last'.off, last'.mode).window
ReplayGate == [][ReplayGateStep]_vars

\* --- A4 BridgeOffset (AR-04, Q-07c): the intent each accepted shift writes,
\* the pinned bridge included; Todos outside the scope keep window and intent.
BridgeOffsetStep ==
    IsShift(last') /\ last'.ok =>
        \A c \in Todos :
            IF c \in InvScope(last')
            THEN todo'[c].intent = ContractShift(c, last'.off, last'.mode).intent
            ELSE todo'[c].window = todo[c].window /\ todo'[c].intent = todo[c].intent
BridgeOffset == [][BridgeOffsetStep]_vars

\* --- A5 QuiescentAnchorConsistency (AR-05..AR-10), a state invariant: when no
\* op is live and no trigger is queued, every anchored on-grid Todo is on its
\* Table row; and the birth subscription's anchor.date is the civil date (S2 b).
\* Scope cut: only while the member is live. A Todo restored alone while its
\* member is archived, then a birth edit on that archived member, keeps the old
\* window until the member is restored (AR-08 starts no op for a terminal
\* member); see SKILL.md "Open questions".
Quiescent == ops = {} /\ \A t \in Todos : todo[t].due = "none"
Consistent == \A t \in Todos : Anchored(todo, member, subAnchor, t) /\ onGrid[t] => OnTable(todo, member, subAnchor, t)
\* The birth subscription's anchor.date moves with the civil date in the edit
\* itself, for a terminal member too (AR-08, lead choice), so this part holds
\* in every state, not only when quiescent.
SubscriptionAnchorFollowsCivil == subAnchor["s1"] # NoDay => subAnchor["s1"] = CivilDay(member.civil)
QuiescentAnchorConsistency == (Quiescent /\ ~member.archived => Consistent) /\ SubscriptionAnchorFollowsCivil

\* --- A5b CompletionAgrees (AR-05, challenge change 6): on the step that
\* completes an op, every manifest Todo that is anchored and on the grid agrees
\* with the Table.
CompletedOp == CHOOSE o \in ops : o \notin ops'
CompletionAgreesStep ==
    last'.action = "RecalcApplyFinalize" /\ last'.err = "completed" =>
        \A t \in CompletedOp.manifest :
            Anchored(todo', member', subAnchor', t) /\ onGrid'[t] => OnTable(todo', member', subAnchor', t)
CompletionAgrees == [][CompletionAgreesStep]_vars

\* --- A6 RecalcKeepsUserOffset (AR-05, AR-09): a server write keeps every
\* intent and status, moves only anchored Todos, and writes their Table row of
\* the offset at apply time.
RecalcKeepsUserOffsetStep ==
    last'.action \in ServerWrites =>
        \A t \in Todos :
            /\ todo'[t].intent = todo[t].intent
            /\ todo'[t].status = todo[t].status
            /\ todo'[t].window # todo[t].window =>
                   Anchored(todo, member, subAnchor, t) /\ OnTable(todo', member, subAnchor, t)
RecalcKeepsUserOffset == [][RecalcKeepsUserOffsetStep]_vars

\* --- A7 GateExact (AR-07, AR-08): a member step creates an op iff the gate
\* (transcribed) runs for a live member, or a member with a civil date is restored.
OpCreated == \E o \in ops' : o.id \notin {x.id : x \in ops}
GateExactStep ==
    last'.action \in MemberActions =>
        (OpCreated <=> \/ /\ ~member.archived
                          /\ member'.civil # member.civil
                          /\ member'.civil # "none"
                          /\ ~(member.civil = "none" /\ member'.ts = member.ts)
                       \/ last'.action = "RestoreMember" /\ member.civil # "none")
GateExact == [][GateExactStep]_vars

\* --- A8 ConflictFreezes (AR-11): a shift whose scope holds a Todo of a
\* conflict subscription is refused with guide_anchor_conflict; no server write
\* moves such a Todo; a conflict subscription's anchor never changes.
ConflictFreezesStep ==
    /\ IsShift(last') /\ ConflictInScope(last') => ~last'.ok /\ last'.err = "guide_anchor_conflict"
    /\ last'.action \in ServerWrites =>
           \A t \in Todos : backfill[Sub[t]] = "conflict" => todo'[t].window = todo[t].window
    /\ \A s \in Subs : backfill[s] = "conflict" => subAnchor'[s] = subAnchor[s]
ConflictFreezes == [][ConflictFreezesStep]_vars

\* --- A9 (AR-12, Q-02): an accepted shift writes no window that ends before
\* today; a refusal is a conflict or a written window that would end before today.
NoPastWindowAfterShiftStep ==
    IsShift(last') /\ last'.ok => \A c \in InvScope(last') : todo'[c].window.end >= today
NoPastWindowAfterShift == [][NoPastWindowAfterShiftStep]_vars
RefusalOnlyWhenPastOrConflictStep ==
    IsShift(last') /\ ~last'.ok =>
        \/ last'.err = "guide_anchor_conflict" /\ ConflictInScope(last')
        \/ /\ last'.err = "past_window"
           /\ \E c \in InvScope(last') : ContractShift(c, last'.off, last'.mode).window.end < today
RefusalOnlyWhenPastOrConflict == [][RefusalOnlyWhenPastOrConflictStep]_vars

\* --- A10 OnGridWritesEarned (guards A5): onGrid turns TRUE only on a
\* replay-path shift, a server write, a matching backfill or a create; FALSE
\* only on a stored-path relative shift.
OnGridWritesEarnedStep ==
    \A t \in Todos :
        /\ onGrid'[t] /\ ~onGrid[t] =>
               \/ IsShift(last') /\ last'.ok /\ t \in InvScope(last') /\ RelativePath(t, last'.mode)
                  /\ ContractReplays(t)
               \/ last'.action \in ServerWrites /\ todo'[t].window # todo[t].window
               \/ last'.action \in ServerWrites /\ Anchored(todo, member, subAnchor, t)
                  /\ OnTable(todo, member, subAnchor, t)
               \/ last'.action = "BackfillCivil" /\ todo[t].status # "absent" /\ todo[t].intent.kind # "pinned"
                  /\ ContractAnchor(t, member', subAnchor') # NoDay /\ OnTable(todo, member', subAnchor', t)
               \/ last'.action = "SubscribeStale" /\ t = "t2"
               \/ last'.action \in {"RestoreTodo", "RestoreMember"} /\ todo[t].status = "archived"
                  /\ Anchored(todo', member, subAnchor, t) /\ OnTable(todo', member, subAnchor, t)
        /\ onGrid[t] /\ ~onGrid'[t] =>
               IsShift(last') /\ last'.ok /\ t \in InvScope(last') /\ RelativePath(t, last'.mode)
               /\ ~ContractReplays(t)
OnGridWritesEarned == [][OnGridWritesEarnedStep]_vars

\* --- A11 DoneRestoreKeepsWindow (Q-07a): a restore to done keeps the window and queues no trigger.
DoneRestoreKeepsWindowStep ==
    last'.action \in {"RestoreTodo", "RestoreMember"} =>
        \A t \in Todos :
            todo[t].status = "archived" /\ todo'[t].status = "done" =>
                todo'[t].window = todo[t].window /\ todo'[t].due = todo[t].due
DoneRestoreKeepsWindow == [][DoneRestoreKeepsWindowStep]_vars

\* --- A13 PendingRestoreRecomputes (Q-07): a Todo or member restore that brings a Todo
\* back to pending keeps its intent and writes the Table row of the current
\* contract anchor and its user offset, even when that row has ended (SR-015);
\* a pinned Todo or an unknown anchor keeps the stored window.
PendingRestoreRecomputesStep ==
    last'.action \in {"RestoreTodo", "RestoreMember"} =>
        \A t \in Todos :
            todo[t].status = "archived" /\ todo'[t].status = "pending" =>
                /\ todo'[t].intent = todo[t].intent
                /\ IF Anchored(todo', member, subAnchor, t)
                   THEN OnTable(todo', member, subAnchor, t)
                   ELSE todo'[t].window = todo[t].window
PendingRestoreRecomputes == [][PendingRestoreRecomputesStep]_vars

\* --- A12 EventuallyConsistent (liveness.cfg): under weak fairness of the
\* server steps and bounded user writes, the family settles with every anchored
\* on-grid Todo on its Table row.
EventuallyConsistent == <>[](Quiescent /\ (~member.archived => Consistent))

\* --- Inherited from FuzzyDateScheduler.
WindowWellFormed == \A t \in Todos : todo[t].status # "absent" => todo[t].window.start <= todo[t].window.end
\* A restore to pending recomputes the window (A13 checks it).
StatusWriteKeepsScheduleStep ==
    last'.action \in StatusActions =>
        \A t \in Todos : /\ todo'[t].intent = todo[t].intent
                        /\ \/ todo'[t].window = todo[t].window
                           \/ last'.action = "RestoreTodo" /\ todo[t].status = "archived" /\ todo'[t].status = "pending"
StatusWriteKeepsSchedule == [][StatusWriteKeepsScheduleStep]_vars
RefusedStepKeepsStateStep ==
    ~last'.ok => UNCHANGED <<todo, member, subAnchor, ops, onGrid>>
RefusedStepKeepsState == [][RefusedStepKeepsStateStep]_vars
ShiftKeepsStatusStep ==
    IsShift(last') => \A t \in Todos : todo'[t].status = todo[t].status /\ todo'[t].due = todo[t].due
ShiftKeepsStatus == [][ShiftKeepsStatusStep]_vars

=============================================================================
