----------------------------- MODULE GuideGraph -----------------------------
\* Edge export of GuideGeneration for the M-GUIDE graph replays (export-guide-graph.sh, design-mguide-v2 7.1).
\* GuideGeneration is not changed. GuideGraph-<cfg>.cfg is the checked <cfg>.cfg (same INIT, NEXT, CONSTANTS and
\* invariants, no VIEW) plus the action property ExportEdge. TLC evaluates an action property on every transition
\* it generates, also into a state it has already seen, so each tuple it prints is one transition: the scenario,
\* the state before (unprimed), the step (last'), its outcome, the shown set of a Tap, and the state after
\* (primed). export-guide-graph.js drops the ghosts and the duplicates they cause, and requires one tuple per
\* generated transition.
\*
\* ExportEdge prints only integers and strings that are already model constants: TLC interns every string it
\* builds for the rest of the run. Sets print as bit masks over the item or code order below.
\*
\* What a state prints (StateTuple, 32 integers). The ghosts pre, last, steps, shown and op.seen are left out, and
\* so is op.tapToday: no action reads them, only the invariants do.
\*   4 per Todo i1, i2, i3, i4 (TodoTuple):
\*     flags = status + 4 * prev + 16 * intent kind + 48 * hidden + 96 * ch + 192 * pg + 384 * trig
\*             + 768 * by + 3072 * exists,
\*       status and prev: 0 none, 1 pending, 2 done, 3 archived; intent kind: 0 none, 1 rel, 2 pin;
\*       by: 0 none, 1 current, 2 legacy, 3 server;
\*     window = start + 1024 * end;
\*     rest = months + 8 * days + 64 * (rule + 6 * version + 18 * rev + 1152 * crev), months and days of a rel
\*       intent, rule: 0 none, 1 RA, 2 RB, 3 RC, 4 RA2, 5 RD;
\*     pin = pinned start + 1024 * pinned end.
\*   1 subscription: state (0 none, 1 active, 2 unsubscribed) + 3 * anchor (0 none, 1 B, 2 S0, 3 S1)
\*     + 12 * version + 36 * staged generation.
\*   2 ops d1, d2: state (0 none, 1 queued, 2 acknowledged, 3 rejected) + 4 * anchor + 16 * client
\*     (0 none, 1 current, 2 legacy) + 48 * bundle + 144 * code (0 none, 1 anchor_mismatch).
\*   2 caches d1, d2: subscription state + 3 * anchor + 12 * Todo id mask (i1 1, i2 2, i3 4, i4 8).
\*   9 stage: on, then per item entry = kind (0 none, 1 upd, 2 rem, 3 add) + 4 * rule + 24 * prev and
\*     window = start + 1024 * end.
\*   1 today; 1 alerts: d1 mask + 4 * d2 mask (anchor_mismatch 1, date_out_of_range 2).
\* Edge tuple: scenario, state before (32), act, dev, item, kind, anchor, outcome, shown, state after (32).
\* shown is the item mask the screen counted (shown'[dev]) on an ok Tap and -1 on every other step: on an ok Tap
\* it is a function of the state before, elsewhere it is a ghost.
\* Days count from 2031-01-01 (day 0). The header line (ASSUME, printed once) carries the static facts and the cfg's
\* constants.
EXTENDS GuideGeneration, Sequences

N(i) == ToString(i)
Bit(b) == IF b THEN 1 ELSE 0
\* A field outside its code stops TLC, so a new value cannot print as a wrong number.
Code(x, names) ==
    IF \E k \in 1..Len(names) : names[k] = x
    THEN CHOOSE k \in 0..(Len(names) - 1) : names[k + 1] = x
    ELSE Assert(FALSE, <<"GuideGraph: no code for", x, names>>)
Fits(x, lo, hi) == IF x \in lo..hi THEN x ELSE Assert(FALSE, <<"GuideGraph: out of range", x, lo, hi>>)
ItemOrder == <<"i1", "i2", "i3", "i4">>
Mask(set) == Bit("i1" \in set) + 2 * Bit("i2" \in set) + 4 * Bit("i3" \in set) + 8 * Bit("i4" \in set)
StatusN(s) == Code(s, <<"none", "pending", "done", "archived">>)
AnchorN(a) == Code(a, <<"none", "B", "S0", "S1">>)
RuleN(r) == Code(r, <<"none", "RA", "RB", "RC", "RA2", "RD">>)
Day(x) == Fits(x, 0, 1023)

TodoTuple(t) ==
    << StatusN(t.status) + 4 * StatusN(t.prev) + 16 * Code(t.intent.k, <<"none", "rel", "pin">>)
         + 48 * Bit(t.hidden) + 96 * Bit(t.ch) + 192 * Bit(t.pg) + 384 * Bit(t.trig)
         + 768 * Code(t.by, <<"none", "current", "legacy", "server">>) + 3072 * Bit(t.ex),
       Day(t.s) + 1024 * Day(t.e),
       Fits(t.intent.m, 0, 7) + 8 * Fits(t.intent.d, 0, 7)
         + 64 * (RuleN(t.rule) + 6 * Fits(t.ver, 0, 2) + 18 * Fits(t.rev, 0, 63) + 1152 * Fits(t.crev, 0, 63)),
       Day(t.intent.ps) + 1024 * Day(t.intent.pe) >>
SubCode(s) ==
    Code(s.state, <<"none", "active", "unsubscribed">>) + 3 * AnchorN(s.anchor) + 12 * Fits(s.version, 0, 2)
      + 36 * Code(s.gen, <<"none", "staged">>)
OpCode(o) ==
    Code(o.state, <<"none", "queued", "acknowledged", "rejected">>) + 4 * AnchorN(o.anchor)
      + 16 * Code(o.client, <<"none", "current", "legacy">>) + 48 * Fits(o.bundle, 0, 2)
      + 144 * Code(o.code, <<"none", "anchor_mismatch">>)
CacheCode(c) ==
    Code(c.sub.state, <<"none", "active", "unsubscribed">>) + 3 * AnchorN(c.sub.anchor) + 12 * Mask(c.ids)
EntryTuple(e) ==
    << Code(e.k, <<"none", "upd", "rem", "add">>) + 4 * RuleN(e.r) + 24 * StatusN(e.prev), Day(e.s) + 1024 * Day(e.e) >>
AlertMask(set) == Bit("anchor_mismatch" \in set) + 2 * Bit("date_out_of_range" \in set)

StateTuple(su, ts, os, cs, st, td, al) ==
    TodoTuple(ts["i1"]) \o TodoTuple(ts["i2"]) \o TodoTuple(ts["i3"]) \o TodoTuple(ts["i4"])
      \o << SubCode(su), OpCode(os["d1"]), OpCode(os["d2"]), CacheCode(cs["d1"]), CacheCode(cs["d2"]), Bit(st.on) >>
      \o EntryTuple(st.plan["i1"]) \o EntryTuple(st.plan["i2"]) \o EntryTuple(st.plan["i3"]) \o EntryTuple(st.plan["i4"])
      \o << Fits(td, 0, 1023), AlertMask(al["d1"]) + 4 * AlertMask(al["d2"]) >>

ShownCode == IF last'.act = "Tap" /\ last'.outcome = "ok" THEN Mask(shown'[last'.dev]) ELSE -1
EdgeTuple ==
    << scen >> \o StateTuple(sub, todo, op, cache, staged, today, alerts)
      \o << last'.act, last'.dev, last'.item, last'.kind, last'.anchor, last'.outcome, ShownCode >>
      \o StateTuple(sub', todo', op', cache', staged', today', alerts')

\* Not a check: prints each transition as one edge tuple. Listed last in GuideGraph-<cfg>.cfg.
ExportEdge == [][PrintT(EdgeTuple)]_vars

\* ---------------------------------------------------------------- header
\* Built once, so its strings cost nothing. Sets print in CHOOSE order; the converter sorts them.
RECURSIVE Join(_, _)
Join(s, sep) == IF s = <<>> THEN "" ELSE IF Len(s) = 1 THEN s[1] ELSE s[1] \o sep \o Join(Tail(s), sep)
RECURSIVE SeqOf(_)
SeqOf(set) == IF set = {} THEN <<>> ELSE LET x == CHOOSE x \in set : TRUE IN <<x>> \o SeqOf(set \ {x})
Map(s, F(_)) == [k \in 1..Len(s) |-> F(s[k])]
List(set) == Join(SeqOf(set), "+")
ItemsText(v) == Join(Map(SeqOf(ItemsOf(v)), LAMBDA i : i \o ":" \o RuleOf(v, i)), ",")
AnchorText(a) == a \o ":" \o TableAnchorDate[a] \o ":" \o N(TableAnchorDay[a])
RuleLine(r) == r \o "/" \o TableRuleText[r]
ScenText(sc) ==
    Join(<<sc, ScenDef[sc].family, ScenDef[sc].anchor, N(ScenDef[sc].today), ScenDef[sc].client,
           Join(Map(<<"d1", "d2">>, LAMBDA d : IF d \in DevicesOf(ScenDef[sc].family) THEN d \o "=" \o List(TapAnchors(sc, d)) ELSE d \o "=-"), "/")>>, ":")
Families == <<"create", "resub", "upgrade">>
FamilyText(f) ==
    Join(<<f, List(ActionsOf(f)), List(UserKindsOf(f)), List(DevicesOf(f)),
           Join(Map(SeqOf(TapBundles(f)), N), "+"), N(MaxStepsOf(f))>>, ":")
RowText(a, r, o) == Join(<<a, r, N(o[1]), N(o[2]), N(Table[<<a, r, o[1], o[2]>>][1]), N(Table[<<a, r, o[1], o[2]>>][2])>>, "/")
\* Grouped by anchor and rule: one Join over all 420 rows recurses past the default Java stack.
RowsOf(a, r) == Join(Map(SeqOf(TableOffsets), LAMBDA o : RowText(a, r, o)), ",")
Pairs == UNION {{<<a, r>> : r \in TableRules} : a \in TableAnchors}
HeaderText ==
    Join(<<"#header",
           "epoch=2031-01-01",
           "items1=" \o ItemsText(1),
           "items2=" \o ItemsText(2),
           "anchors=" \o Join(Map(<<"B", "S0", "S1">>, AnchorText), ","),
           "rules=" \o Join(Map(<<"RA", "RB", "RC", "RA2", "RD">>, RuleLine), ";"),
           "portion=" \o List(PortionRules),
           "scenarios=" \o Join(Map(SeqOf(Scenarios), ScenText), ";"),
           "families=" \o Join(Map(Families, FamilyText), ";"),
           "racing=" \o List(RacingKinds),
           "flags=" \o Join(<<"Q11Filter:" \o N(Bit(Q11Filter)), "ResubRefuse:" \o N(Bit(ResubRefuse)),
                              "UpgradeSkipsEnded:" \o N(Bit(UpgradeSkipsEnded)), "FinalizerRereads:" \o N(Bit(FinalizerRereads)),
                              "InactiveSkip:" \o N(Bit(InactiveSkip)), "ReanchorOnCreate:" \o N(Bit(ReanchorOnCreate)),
                              "LegacyTrimOnWindow:" \o N(Bit(LegacyTrimOnWindow)), "ResumeSkipsEnded:" \o N(Bit(ResumeSkipsEnded))>>, ","),
           "table=" \o Join(Map(SeqOf(Pairs), LAMBDA p : RowsOf(p[1], p[2])), ",")>>, " ")
ASSUME PrintT(HeaderText)
=============================================================================
