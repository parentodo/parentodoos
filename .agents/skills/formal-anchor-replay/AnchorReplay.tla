---------------------------- MODULE AnchorReplay ----------------------------
\* M-ANCHOR: anchor replay, recalculation and reactivation (design-manchor-v2,
\* /Volumes/Build/Work/lanes/design-manchor-v2.md, sections 3 and 5).
\*
\* SKELETON (build plan step 5): the state, the actions and the five cfgs, with
\* no invariant. It exists to measure the state space before invariants are
\* written. The action formulas are operational, transcribed from
\*   functions/src/lifecycle-dates.js (resolveWindow, alignTarget .nextTime,
\*     addCalendarComponents single clamp, shiftInclusiveEnd, the member gate)
\*   functions/src/lifecycle-shift.js (planChainShiftCommit: intents, the
\*     pinned bridge, replaysStoredWindow, the today floor)
\*   functions/src/chain-shift.js (scope, guide_anchor_conflict)
\*   functions/src/anchor-recalculation.js and anchor-recalculation-writes.js
\*     (op phases, supersede on a stale fingerprint or a terminal member)
\* The clean-room AnchorTable (step 6) and the invariants A1-A12 (step 7) come
\* later; until then onGrid is set from the operational Resolve.
\*
\* The chain order and scope are ShiftCore's (formal-date-scheduler folder,
\* loaded with -DTLA-Library, see check.sh).
EXTENDS Integers, FiniteSets, Sequences, TLC, ShiftCore

CONSTANTS Scenarios,        \* initial states, names from the Init block
          Actions,          \* action names this cfg enables
          ShiftOffsets,     \* offset names: "+1d", "-1d", "+1m", "-1m"
          SoloModes,        \* {"relative", "pinned"}
          Births,           \* civil birth dates EditBirth/BackfillCivil/SubscribeStale may write
          MaxSteps,
          Ghosts,           \* FALSE: pre/preMember/preOps/last/steps stay fixed (liveness.cfg)
          MaxMemberWrites,  \* bound on member writes when Ghosts = FALSE
          MaxShifts,        \* bound on shifts when Ghosts = FALSE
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
R1 == [dm |-> 0, dd |-> 30, tday |-> 0, um |-> 0, ud |-> 7]
R2 == [dm |-> 1, dd |-> 0, tday |-> 31, um |-> 1, ud |-> 0]
R3 == [dm |-> 0, dd |-> 14, tday |-> 0, um |-> 0, ud |-> 10]

\* resolveWindow, the non-portion branch: align the target after the distance,
\* add the duration for the past end, move both by the offset, end = pastEnd - 1.
Resolve(anchor, r, off) ==
    LET b0 == AddMonths(anchor, r.dm) + r.dd
        base == IF r.tday > 0 THEN NextMatchingDay(b0, r.tday) ELSE b0
        pastEnd0 == AddMonths(base, r.um) + r.ud
        start == AddOffset(base, off)
        pastEnd == AddOffset(pastEnd0, off)
    IN  W(start, IF pastEnd > start THEN pastEnd - 1 ELSE start)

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
CivilDay(c) == CASE c = "B1" -> 19      \* 2031-01-20
                 [] c = "B2" -> 33      \* 2031-02-03
                 [] OTHER    -> NoDay
\* The Timestamp a client writes with each civil date (birth_date); T3 is a
\* local-midnight Timestamp on another UTC day.
Tag(c) == IF c = "B1" THEN "T1" ELSE "T2"
SchoolAnchor == 59                      \* 2031-03-01

OffsetNamed(n) == CASE n = "+1d" -> [m |-> 0, d |-> 1]
                    [] n = "-1d" -> [m |-> 0, d |-> -1]
                    [] n = "+1m" -> [m |-> 1, d |-> 0]
                    [] OTHER     -> [m |-> -1, d |-> 0]

ASSUME Scenarios \subseteq {"fresh", "legacy", "pinned", "unknown", "conflict", "archivedTodo",
                            "archivedDone", "past", "subscribe"} /\ Scenarios # {}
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
          ops,         \* live recalculation ops: [id, phase (gen0, gen1, running), fp, manifest]
          today,       \* civil today; fixed for a behaviour
          onGrid,      \* ghost: [Todos -> BOOLEAN] (design 3.3)
          memberWrites, shifts, \* liveness bounds; 0 when Ghosts
          pre, preMember, preOps, last, steps \* ghosts

vars == <<todo, member, subAnchor, backfill, ops, today, onGrid, memberWrites, shifts,
          pre, preMember, preOps, last, steps>>

Fp(mem) == <<mem.civil, mem.ts>>        \* ANCHOR_FIELDS = birth_date, birth_civil_date

\* AR-01: a birth kind Todo reads the member's civil date only; a school kind
\* Todo reads its subscription's anchor unless the backfill is a conflict.
Anchor(t, mem, sa) ==
    IF AnchorKind[t] = "birth" THEN CivilDay(mem.civil)
    ELSE IF backfill[Sub[t]] = "conflict" THEN NoDay
    ELSE sa[Sub[t]]

NoAnchors == [t \in Todos |-> NoDay]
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

InitTodos(sc) ==
    LET base == [t \in Todos |-> PresentTodo(Fresh(t, "B1"), NoIntent)]
    IN  CASE sc = "legacy"   -> [base EXCEPT !["t2"].window = Plus(@, 1)]
          [] sc = "pinned"   -> [base EXCEPT !["t1"].window = Plus(@, 9),
                                             !["t1"].intent = Pinned(Plus(Fresh("t1", "B1"), 9).start,
                                                                     Plus(Fresh("t1", "B1"), 9).end)]
          [] sc = "conflict" -> [base EXCEPT !["t3"].window = Plus(@, 1)]
          [] sc = "archivedTodo" -> [base EXCEPT !["t1"].status = "archived", !["t1"].prev = "pending"]
          [] sc = "archivedDone" -> [base EXCEPT !["t1"].status = "archived", !["t1"].prev = "done"]
          [] sc = "subscribe" -> [base EXCEPT !["t2"] = AbsentTodo]
          [] OTHER -> base

InitMember(sc) ==
    [civil |-> IF sc = "unknown" THEN "none" ELSE "B1", ts |-> "T1", row |-> "R1", archived |-> FALSE]
InitSubAnchor(sc) == ("s1" :> (IF sc = "unknown" THEN NoDay ELSE CivilDay("B1")) @@ "s2" :> SchoolAnchor)
InitBackfill(sc) == ("s1" :> "ok" @@ "s2" :> (IF sc = "conflict" THEN "conflict" ELSE "ok"))
\* past: today is the day after t1's end, so a shift of t1 back is refused.
InitToday(sc) == IF sc = "past" THEN Fresh("t1", "B1").end + 1 ELSE 0

\* onGrid starts TRUE where the stored window is the replay of its anchor.
GridOf(st, mem, sa, t) ==
    LET a == Anchor(t, mem, sa)
    IN  /\ st[t].status # "absent"
        /\ st[t].intent.kind # "pinned"
        /\ a # NoDay
        /\ st[t].window = Resolve(a, RuleOf[t], OffsetOf(st[t].intent))

Init ==
    \E sc \in Scenarios :
        /\ todo = InitTodos(sc)
        /\ member = InitMember(sc)
        /\ subAnchor = InitSubAnchor(sc)
        /\ backfill = InitBackfill(sc)
        /\ today = InitToday(sc)
        /\ ops = {}
        /\ onGrid = [t \in Todos |-> GridOf(todo, member, subAnchor, t)]
        /\ memberWrites = 0
        /\ shifts = 0
        /\ pre = todo
        /\ preMember = member
        /\ preOps = ops
        /\ last = NoStep
        /\ steps = 0

\* ---------------------------------------------------------------------------
\* STEP PLUMBING

Commit(step, nTodo, nMember, nSub, nOps, nGrid, mw, sh) ==
    /\ todo' = nTodo
    /\ member' = nMember
    /\ subAnchor' = nSub
    /\ ops' = nOps
    /\ onGrid' = nGrid
    /\ UNCHANGED <<today, backfill>>
    /\ IF Ghosts
       THEN /\ pre' = todo /\ preMember' = member /\ preOps' = ops
            /\ last' = step /\ steps' = steps + 1
            /\ UNCHANGED <<memberWrites, shifts>>
       ELSE /\ UNCHANGED <<pre, preMember, preOps, last, steps>>
            /\ memberWrites' = memberWrites + mw
            /\ shifts' = shifts + sh

Refuse(step, err, sh) ==
    Commit([step EXCEPT !.ok = FALSE, !.err = err], todo, member, subAnchor, ops, onGrid, 0, sh)

MemberWriteAllowed == Ghosts \/ memberWrites < MaxMemberWrites
ShiftAllowed == Ghosts \/ shifts < MaxShifts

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
                    !.anchorUsed = [c \in Todos |-> IF c \in scope THEN Anchor(c, member, subAnchor) ELSE NoDay]]
        \* AR-11: any scope Todo of a conflict subscription. Every Todo here is
        \* rule-based, so Node's rule-based-only check (ConflictScopeAll FALSE)
        \* refuses the same steps; F7 needs a Todo without schedule_rule (step 7).
        conflict == \E c \in scope : backfill[Sub[c]] = "conflict"
        past == \E c \in scope : res[c].window.end < today
        nTodo == [c \in Todos |-> IF c \in scope
                                  THEN [todo[c] EXCEPT !.window = res[c].window, !.intent = res[c].intent]
                                  ELSE todo[c]]
        nGrid == [c \in Todos |-> IF c \in scope /\ res[c].intent.kind = "relative"
                                  THEN res[c].replayed ELSE onGrid[c]]
    IN  /\ ShiftAllowed
        /\ IF conflict THEN Refuse(step, "guide_anchor_conflict", 1)
           ELSE IF past THEN Refuse(step, "past_window", 1)
           ELSE Commit(step, nTodo, member, subAnchor, ops, nGrid, 0, 1)

ShiftSolo(t, off, mode) ==
    /\ todo[t].status = "pending"
    /\ ShiftScope(t, off, mode, {t}, "ShiftSolo")

ShiftChain(t, off) ==
    /\ todo[t].status = "pending"
    /\ ShiftScope(t, off, "chain", ChainScopeOf(todo, Sub, SortOrderOf, IdRankOf, t), "ShiftChain")

\* ---------------------------------------------------------------------------
\* MEMBER WRITES

\* EditBirth: civil and Timestamp together (current iOS). A live member runs
\* the gate; a terminal member is ignored today, and with AR-08 still moves the
\* subscription anchors (no op).
EditBirthWith(b, phase, action) ==
    LET after == [member EXCEPT !.civil = b, !.ts = Tag(b)]
        runs == ~member.archived /\ GateRuns(member, after)
        nSub == IF runs \/ (member.archived /\ RecalcOnRestore)
                THEN SubAnchorsAfter(subAnchor, b) ELSE subAnchor
        nOps == IF runs THEN ops \cup {NewOp(ops, phase, after, todo)} ELSE ops
    IN  /\ MemberWriteAllowed
        /\ b # member.civil
        /\ runs => Cardinality(ops) < 2
        /\ Commit(Step(action, "t1", Off0, b), todo, after, nSub, nOps, onGrid, 1, 0)

EditBirth(b) == EditBirthWith(b, "gen1", "EditBirth")
EditBirthInterrupted(b) == EditBirthWith(b, "gen0", "EditBirthInterrupted")

\* A Timestamp-only write (pre-civil iOS): the gate skips it (F1).
WriteTimestampOnly ==
    /\ MemberWriteAllowed
    /\ member.ts # "T3"
    /\ Commit(Step("WriteTimestampOnly", "t1", Off0, "none"), todo, [member EXCEPT !.ts = "T3"],
              subAnchor, ops, onGrid, 1, 0)

\* The dead anchors[] row: not in the fingerprint, the gate ignores it (LC-ROW).
WriteAnchorsRow ==
    /\ MemberWriteAllowed
    /\ Commit(Step("WriteAnchorsRow", "t1", Off0, "none"), todo,
              [member EXCEPT !.row = IF @ = "R1" THEN "R2" ELSE "R1"], subAnchor, ops, onGrid, 1, 0)

\* The ADR 0002 civil backfill: civil none -> b, Timestamp unchanged; gate ignored.
BackfillCivil(b) ==
    LET after == [member EXCEPT !.civil = b]
    IN  /\ MemberWriteAllowed
        /\ member.civil = "none"
        /\ Commit(Step("BackfillCivil", "t1", Off0, b), todo, after, subAnchor, ops,
                  [t \in Todos |-> onGrid[t] \/ (AnchorKind[t] = "birth" /\ GridOf(todo, after, subAnchor, t))],
                  1, 0)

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
RestoreMember ==
    LET nTodo == [t \in Todos |-> IF todo[t].status = "archived" /\ todo[t].byCascade
                                  THEN [todo[t] EXCEPT !.status = todo[t].prev, !.prev = "none", !.byCascade = FALSE,
                                                       !.due = IF todo[t].prev = "pending" /\ @ # "create"
                                                               THEN "reactivate" ELSE @]
                                  ELSE todo[t]]
        after == [member EXCEPT !.archived = FALSE]
        runs == RecalcOnRestore /\ member.civil # "none"
        nOps == IF runs THEN ops \cup {NewOp(ops, "gen1", after, nTodo)} ELSE ops
    IN  /\ MemberWriteAllowed
        /\ member.archived
        /\ runs => Cardinality(ops) < 2
        /\ Commit(Step("RestoreMember", "t1", Off0, "none"), nTodo, after, subAnchor, nOps, onGrid, 1, 0)

\* A device whose cached member civil date is c adds the Guide that holds t2
\* (TodoRepositoryGuides guideCreatePayload). The cache is the action's
\* parameter, so a stale second device needs no cache variable. AR-10 queues
\* the server's re-resolve.
SubscribeStale(c) ==
    /\ todo["t2"].status = "absent"
    /\ Commit(Step("SubscribeStale", "t2", Off0, c),
              [todo EXCEPT !["t2"] = [PresentTodo(Resolve(CivilDay(c), R2, Off0), NoIntent) EXCEPT !.due = "create"]],
              member, subAnchor, ops, [onGrid EXCEPT !["t2"] = TRUE], 0, 0)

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

RecalcGenerate(o) ==
    /\ o.phase = "gen0"
    /\ Commit(Step("RecalcGenerate", "t1", Off0, "none"), todo, member, subAnchor,
              IF Stale(o) THEN Supersede(o)
              ELSE (ops \ {o}) \cup {[o EXCEPT !.phase = "gen1", !.manifest = Present(todo)]},
              onGrid, 0, 0)

RecalcSeal(o) ==
    /\ o.phase = "gen1"
    /\ Commit(Step("RecalcSeal", "t1", Off0, "none"), todo, member, subAnchor,
              IF Stale(o) THEN Supersede(o) ELSE (ops \ {o}) \cup {[o EXCEPT !.phase = "running"]},
              onGrid, 0, 0)

\* Effect and finalizer: AR-05 on every manifest Todo at apply time (writes.js
\* re-reads each Todo in the transaction), then completed (the op leaves).
RecalcApplyFinalize(o) ==
    LET hit(t) == t \in o.manifest /\ Eligible(todo, member, subAnchor, t)
    IN  /\ o.phase = "running"
        /\ IF Stale(o)
           THEN Commit(Step("RecalcApplyFinalize", "t1", Off0, "none"), todo, member, subAnchor,
                       Supersede(o), onGrid, 0, 0)
           ELSE Commit([Step("RecalcApplyFinalize", "t1", Off0, "none") EXCEPT
                           !.anchorUsed = [t \in Todos |-> IF hit(t) THEN Anchor(t, member, subAnchor) ELSE NoDay]],
                       [t \in Todos |-> IF hit(t)
                                        THEN [todo[t] EXCEPT !.window = Recomputed(todo, member, subAnchor, t)]
                                        ELSE todo[t]],
                       member, subAnchor, ops \ {o},
                       [t \in Todos |-> onGrid[t] \/ hit(t)], 0, 0)

\* ---------------------------------------------------------------------------
\* TODO STATUS WRITES (client) AND THE SERVER REACTION (AR-09, AR-10)

Complete(t) ==
    /\ todo[t].status = "pending"
    /\ Commit(Step("Complete", t, Off0, "none"), [todo EXCEPT ![t].status = "done"],
              member, subAnchor, ops, onGrid, 0, 0)

Revert(t) ==
    /\ todo[t].status = "done"
    /\ Commit(Step("Revert", t, Off0, "none"),
              [todo EXCEPT ![t].status = "pending", ![t].due = IF @ = "create" THEN @ ELSE "reactivate"],
              member, subAnchor, ops, onGrid, 0, 0)

ArchiveTodo(t) ==
    /\ todo[t].status \in {"pending", "done"}
    /\ Commit(Step("ArchiveTodo", t, Off0, "none"),
              [todo EXCEPT ![t].status = "archived", ![t].prev = todo[t].status, ![t].byCascade = FALSE],
              member, subAnchor, ops, onGrid, 0, 0)

RestoreTodo(t) ==
    /\ todo[t].status = "archived"
    /\ Commit(Step("RestoreTodo", t, Off0, "none"),
              [todo EXCEPT ![t].status = todo[t].prev, ![t].prev = "none", ![t].byCascade = FALSE,
                           ![t].due = IF todo[t].prev = "pending" /\ @ # "create" THEN "reactivate" ELSE @],
              member, subAnchor, ops, onGrid, 0, 0)

\* The trigger queued by a reactivation or a create. With its fix flag on, a
\* pending, unpinned Todo with a known anchor is recomputed; otherwise the
\* trigger runs and changes nothing (the code today has no such trigger).
Reanchor(t) ==
    LET on == IF todo[t].due = "create" THEN ReanchorOnCreate ELSE ReanchorOnReactivate
        hit == on /\ Eligible(todo, member, subAnchor, t)
    IN  /\ todo[t].due # "none"
        /\ Commit([Step("Reanchor", t, Off0, "none") EXCEPT
                      !.anchorUsed = [c \in Todos |-> IF hit /\ c = t THEN Anchor(t, member, subAnchor) ELSE NoDay]],
                  [todo EXCEPT ![t].due = "none",
                               ![t].window = IF hit THEN Recomputed(todo, member, subAnchor, t) ELSE @],
                  member, subAnchor, ops, [onGrid EXCEPT ![t] = @ \/ hit], 0, 0)

\* ---------------------------------------------------------------------------

On(a) == a \in Actions

Next ==
    /\ ~Ghosts \/ steps < MaxSteps
    /\ \/ On("ShiftSolo") /\ \E t \in Todos, n \in ShiftOffsets, m \in SoloModes : ShiftSolo(t, OffsetNamed(n), m)
       \/ On("ShiftChain") /\ \E t \in Todos, n \in ShiftOffsets : ShiftChain(t, OffsetNamed(n))
       \/ On("Complete") /\ \E t \in Todos : Complete(t)
       \/ On("Revert") /\ \E t \in Todos : Revert(t)
       \/ On("ArchiveTodo") /\ \E t \in Todos : ArchiveTodo(t)
       \/ On("RestoreTodo") /\ \E t \in Todos : RestoreTodo(t)
       \/ On("Reanchor") /\ \E t \in Todos : Reanchor(t)
       \/ On("EditBirth") /\ \E b \in Births : EditBirth(b)
       \/ On("EditBirthInterrupted") /\ \E b \in Births : EditBirthInterrupted(b)
       \/ On("WriteTimestampOnly") /\ WriteTimestampOnly
       \/ On("WriteAnchorsRow") /\ WriteAnchorsRow
       \/ On("BackfillCivil") /\ \E b \in Births : BackfillCivil(b)
       \/ On("ArchiveMember") /\ ArchiveMember
       \/ On("RestoreMember") /\ RestoreMember
       \/ On("SubscribeStale") /\ \E c \in Births : SubscribeStale(c)
       \/ On("Recalc") /\ \E o \in ops : RecalcGenerate(o) \/ RecalcSeal(o) \/ RecalcApplyFinalize(o)

Spec == Init /\ [][Next]_vars
\* liveness.cfg (step 14) adds weak fairness of Recalc and Reanchor.
FairSpec == Spec /\ WF_vars(On("Recalc") /\ \E o \in ops : RecalcGenerate(o) \/ RecalcSeal(o) \/ RecalcApplyFinalize(o))
                 /\ WF_vars(On("Reanchor") /\ \E t \in Todos : Reanchor(t))

=============================================================================
