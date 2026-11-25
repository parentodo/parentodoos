---------------------------- MODULE AnchorGraph ----------------------------
\* Edge export of AnchorReplay for the anchor graph replays (export-anchor-graph.sh).
\* AnchorReplay is not changed. AnchorGraph-<cfg>.cfg is the checked <cfg>.cfg
\* (same CONSTANTS, VIEW StateView, every invariant and property) plus the action
\* property ExportEdge. TLC evaluates an action property on every transition it
\* generates, also into a state it has already seen, so each tuple it prints is
\* one edge: the context, the state before (unprimed), the step (last'), the
\* outcome and the state after (primed). export-anchor-graph.js turns the tuples
\* into text, drops duplicates and requires one tuple per generated transition.
\*
\* ExportEdge prints tuples of integers and model constants, never a string it
\* builds: TLC interns every string value for the rest of the run, so a built
\* text per edge exhausts the heap on recalc.cfg.
\*
\* Tuple layout (EdgeTuple), integers unless named; mixed-radix codes keep it short, because TLC
\* prints each element of a long tuple on its own line:
\*   context (2): today, flags = backfill s1 conflict + 2 * backfill s2 conflict + 4 * hasRule t1
\*     + 8 * hasRule t2 + 16 * hasRule t3;
\*   state before (27), step (action, target, offset m, offset d, mode, op id or 0; action, target and
\*   mode are the step record's strings), outcome (a string), state after (27).
\*   A state: t1, t2, t3 (7 each), member (1), subscription anchors s1, s2 (2), op slots 1..3 (1 each):
\*     Todo: code, start, end, offset m, offset d, pinned start, pinned end, with
\*       code = status (0 pending, 1 done, 2 archived, 3 absent) + 4 * prev (0 none, 1 pending, 2 done)
\*              + 12 * byCascade + 24 * intent kind (0 none, 1 relative, 2 pinned)
\*              + 72 * due (0 none, 1 reactivate, 2 create);
\*     member = civil (0 none, 1 B1, 2 B2) + 3 * ts (1 T1, 2 T2, 3 T3) + 12 * row (1 R1, 2 R2) + 36 * archived;
\*     anchor: a day, or NoDay (-100000);
\*     op slot = 0 when no op has that id, else 1 + 2 * phase (0 gen0, 1 gen1, 2 running) + 6 * fp civil
\*       + 18 * fp ts + 72 * (t1 in manifest) + 144 * (t2 in manifest) + 288 * (t3 in manifest).
\* Days count from 2031-01-01 (day 0). The header line (ASSUME, printed once) carries
\* the static facts and the cfg's constants.
EXTENDS AnchorReplay

ASSUME Ghosts

N(i) == ToString(i)
RECURSIVE Join(_, _)
Join(s, sep) == IF s = <<>> THEN "" ELSE IF Len(s) = 1 THEN s[1] ELSE s[1] \o sep \o Join(Tail(s), sep)
Map(s, F(_)) == [k \in 1..Len(s) |-> F(s[k])]
InOrder(universe, set) == LET Keep(x) == x \in set IN SelectSeq(universe, Keep)
Bit(b) == IF b THEN 1 ELSE 0
TodoIds == <<"t1", "t2", "t3">>

StatusN(s) == CASE s = "pending" -> 0 [] s = "done" -> 1 [] s = "archived" -> 2 [] OTHER -> 3
PrevN(p) == CASE p = "pending" -> 1 [] p = "done" -> 2 [] OTHER -> 0
DueN(d) == CASE d = "reactivate" -> 1 [] d = "create" -> 2 [] OTHER -> 0
KindN(k) == CASE k = "relative" -> 1 [] k = "pinned" -> 2 [] OTHER -> 0
CivilN(c) == CASE c = "B1" -> 1 [] c = "B2" -> 2 [] OTHER -> 0
TsN(t) == CASE t = "T1" -> 1 [] t = "T2" -> 2 [] OTHER -> 3
PhaseN(p) == CASE p = "gen0" -> 0 [] p = "gen1" -> 1 [] OTHER -> 2
TodoTuple(x) ==
    <<StatusN(x.status) + 4 * PrevN(x.prev) + 12 * Bit(x.byCascade) + 24 * KindN(x.intent.kind) + 72 * DueN(x.due),
      x.window.start, x.window.end, x.intent.off.m, x.intent.off.d, x.intent.s, x.intent.e>>
MemberCode(m) == CivilN(m.civil) + 3 * TsN(m.ts) + 12 * (IF m.row = "R1" THEN 1 ELSE 2) + 36 * Bit(m.archived)
OpSlot(os, i) ==
    IF \E o \in os : o.id = i
    THEN LET o == CHOOSE o \in os : o.id = i
         IN  1 + 2 * PhaseN(o.phase) + 6 * CivilN(o.fp[1]) + 18 * TsN(o.fp[2])
               + 72 * Bit("t1" \in o.manifest) + 144 * Bit("t2" \in o.manifest) + 288 * Bit("t3" \in o.manifest)
    ELSE 0
StateTuple(st, m, sa, os) ==
    TodoTuple(st["t1"]) \o TodoTuple(st["t2"]) \o TodoTuple(st["t3"])
        \o <<MemberCode(m), sa["s1"], sa["s2"], OpSlot(os, 1), OpSlot(os, 2), OpSlot(os, 3)>>
ContextTuple ==
    <<today, Bit(backfill["s1"] = "conflict") + 2 * Bit(backfill["s2"] = "conflict") + 4 * Bit(hasRule["t1"])
               + 8 * Bit(hasRule["t2"]) + 16 * Bit(hasRule["t3"])>>

RecalcActions == {"RecalcGenerate", "RecalcSeal", "RecalcApplyFinalize"}
\* The op a recalculation step ran on: the one op the step removed or rewrote.
StepOp ==
    IF last'.action \in RecalcActions
    THEN Assert(Cardinality(ops \ ops') = 1, "a recalculation step must touch exactly one op")
    ELSE TRUE
OpId == IF last'.action \in RecalcActions THEN (CHOOSE o \in ops \ ops' : TRUE).id ELSE 0
Outcome == IF ~last'.ok THEN last'.err ELSE IF last'.err = "none" THEN "ok" ELSE last'.err
EdgeTuple ==
    ContextTuple \o StateTuple(todo, member, subAnchor, ops)
        \o <<last'.action, last'.target, last'.off.m, last'.off.d, last'.mode, OpId, Outcome>>
        \o StateTuple(todo', member', subAnchor', ops')

\* Not a check: prints each transition as one edge tuple. Listed last in AnchorGraph-<cfg>.cfg.
ExportEdge == [][StepOp /\ PrintT(EdgeTuple)]_vars

\* The header: the static facts the replays build documents from, and the cfg's constants.
\* Built once, so its strings cost nothing.
OffText(o) == N(o.m) \o ":" \o N(o.d)
RuleText(r) == Join(<<r.name, N(r.dm), N(r.dd), N(r.tday), N(r.um), N(r.ud)>>, ",")
TodoFact(t) == Join(<<t, Sub[t], RuleOf[t].name, AnchorKind[t], N(SortOrderOf[t]), N(IdRankOf[t])>>, ",")
Set(universe, set) == Join(InOrder(universe, set), ",")
AllActions == <<"ShiftSolo", "ShiftChain", "Complete", "Revert", "ArchiveTodo", "RestoreTodo", "Reanchor",
                "EditBirth", "EditBirthInterrupted", "WriteTimestampOnly", "WriteAnchorsRow", "BackfillCivil",
                "ArchiveMember", "RestoreMember", "SubscribeStale", "Recalc">>
AllOffsets == <<"+1d", "-1d", "+1m", "-1m">>
HeaderText ==
    Join(<<"#header",
           "epoch=2031-01-01",
           "days=" \o N(FirstDay(0)) \o ":" \o N(FirstDay(24) - 1),
           "noDay=" \o N(NoDay),
           "months=" \o Join(Map(MonthLen, N), ","),
           "todos=" \o Join(Map(TodoIds, TodoFact), ";"),
           "rules=" \o Join(<<RuleText(R1), RuleText(R2), RuleText(R3)>>, ";"),
           "births=B1:" \o N(CivilDay("B1")) \o ":" \o Tag("B1") \o ",B2:" \o N(CivilDay("B2")) \o ":" \o Tag("B2"),
           "school=" \o N(SchoolAnchor),
           "offsets=" \o Join(Map(AllOffsets, LAMBDA n : n \o "=" \o OffText(OffsetNamed(n))), ","),
           "actions=" \o Set(AllActions, Actions),
           "shiftOffsets=" \o Set(AllOffsets, ShiftOffsets),
           "soloModes=" \o Set(<<"relative", "pinned">>, SoloModes),
           "cfgBirths=" \o Set(<<"B1", "B2">>, Births),
           "maxSteps=" \o N(MaxSteps),
           "flags=" \o Join(<<"SuccessorOnSupersede:" \o N(Bit(SuccessorOnSupersede)), "RecalcOnRestore:" \o N(Bit(RecalcOnRestore)),
                              "ReanchorOnReactivate:" \o N(Bit(ReanchorOnReactivate)), "ReanchorOnCreate:" \o N(Bit(ReanchorOnCreate)),
                              "ConflictScopeAll:" \o N(Bit(ConflictScopeAll))>>, ",")>>, " ")
ASSUME PrintT(HeaderText)
=============================================================================
