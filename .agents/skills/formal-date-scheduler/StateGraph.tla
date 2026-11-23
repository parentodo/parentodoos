------------------------- MODULE StateGraph -------------------------
\* Edge export for the full state-graph replay (export-state-graph.sh).
\*
\* StateGraph.cfg model-checks FuzzyDateScheduler's core pass with a VIEW that
\* drops the ghost variables the code never sees (lostBase, preLostBase) but
\* keeps pre, last and steps. So every distinct view is one edge: the state
\* before the step (pre plus the fixed today, server date and subscriptions),
\* the step with its parameters and outcome (last), and the state after it
\* (todo). steps stays in the view so the search keeps every depth, whatever
\* order the workers visit states in; the converter drops the duplicates.
\* ExportEdge prints the header line and each edge once as one line:
\*   "<context>|<state before>|<step>|<outcome>|<state after>"
\* context: today server subscription of t1..t4 ("-" for none);
\* a state: t1..t4 as start,end,status,occurredOn,intent with status p or d,
\*   occurredOn a day or "-", intent "-", r<offset> or p<start>:<end>;
\* step: action target delta mode occurredOn; outcome: ok or the refusal reason.
EXTENDS FuzzyDateScheduler

GraphView == <<pre, last, todo, civilToday, serverToday, sub, steps>>

N(i) == ToString(i)
RECURSIVE Words(_)
Words(s) == IF Len(s) = 1 THEN s[1] ELSE s[1] \o " " \o Words(Tail(s))
OccText(o) == IF o.has THEN N(o.day) ELSE "-"
IntentText(i) ==
    CASE i.kind = "relative" -> "r" \o N(i.offset)
      [] i.kind = "pinned"   -> "p" \o N(i.start) \o ":" \o N(i.end)
      [] OTHER               -> "-"
TodoText(st, t) ==
    N(st[t].window.start) \o "," \o N(st[t].window.end) \o ","
        \o (IF st[t].status = "pending" THEN "p" ELSE "d") \o ","
        \o OccText(st[t].occ) \o "," \o IntentText(st[t].intent)
StateText(st) == Words([i \in 1..Len(IdOrder) |-> TodoText(st, IdOrder[i])])
SubText(t) == IF sub[t] = NoSub THEN "-" ELSE sub[t]
ContextText == Words(<<N(civilToday), N(serverToday)>> \o [i \in 1..Len(IdOrder) |-> SubText(IdOrder[i])])
StepText(s) ==
    Words(<<s.action, s.target,
            IF s.action \in {"ShiftSolo", "ShiftChain"} THEN N(s.delta) ELSE "-",
            IF s.action \in {"ShiftSolo", "ShiftChain"} THEN s.mode ELSE "-",
            IF s.action = "Complete" THEN OccText(s.occ) ELSE "-">>)
EdgeText ==
    ContextText \o "|" \o StateText(pre) \o "|" \o StepText(last) \o "|"
        \o (IF last.ok THEN "ok" ELSE last.error) \o "|" \o StateText(todo)

\* The fixed facts the replays build Todos from: id, kind and sort_order of each Todo, and the civil date of day 0.
HeaderText ==
    "#header " \o Epoch \o " "
        \o Words([i \in 1..Len(IdOrder) |-> IdOrder[i] \o "," \o Kind[IdOrder[i]] \o "," \o N(SortOrder[IdOrder[i]])])

\* Not a property: prints the header in each initial state and, in every other state, the edge that led to it.
\* Listed last in StateGraph.cfg.
ExportEdge == PrintT(IF last.action = "Init" THEN HeaderText ELSE EdgeText)
=============================================================================
