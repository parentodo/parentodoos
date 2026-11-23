----------------------- MODULE FuzzyDateScheduler -----------------------
\* Schedule shift integrity: complete, revert, solo shift, chain shift, and the
\* "no past schedules" refusal, plus custom selection resolution.
\*
\* The model is the shared formal-trace contract
\* (parentodo-ios/ParentodoTests/Fixtures/FormalTraces, lane brief 2026-11-22)
\* checked against these files:
\*   parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift
\*   parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift
\*     (shiftSoloIntent, applyShiftWindow)
\*   functions/src/lifecycle-shift.js (planChainShiftCommit, selectShiftScope,
\*     shiftedIntentForExisting, sortChainCandidates, the today floor)
\*   functions/src/chain-shift.js (commitChainShift: pending candidates of the
\*     target's subscription_id only)
\*   functions/src/lifecycle-selection.js (resolveCustomSelection)
\*   parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift
\*     and ScheduleEditViewModel+Execution.swift (the Swift no-past floor: the
\*     shift service takes today but never reads it)
\*   parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift
\*     (Complete and Revert; Node has no server path for them)
\*
\* Civil dates are integer day numbers. A window is [start, end], both ends
\* inclusive. Calendars are not modelled. The chain order and scope live in
\* ShiftCore.tla, which AnchorReplay (formal-anchor-replay) extends too.
\*
\* Mode "core" model-checks the Todo actions, "selection" the resolver, and
\* "export" runs the Todo actions under -simulate and prints each behaviour as
\* one contract-shaped JSON trace (export-traces.sh).
EXTENDS Integers, FiniteSets, Sequences, TLC, ShiftCore

CONSTANTS Scenarios,      \* initial Todo sets, names from ScenarioWindows
          Deltas,         \* shift sizes in days, never 0
          OccurrenceDays, \* occurred_on values Complete may record (null is always offered)
          MaxSteps,
          Mode,           \* "core", "selection" or "export"
          SelTodays,      \* client today anchors; day % 7 is the weekday (0=Sunday)
          SelFirstWeekdays, \* Calendar.firstWeekday, 1=Sunday..7=Saturday
          SelMonthStarts, \* first day index of the selected month
          SelMonthLengths, \* real month lengths, 28..31
          SelDays,        \* day-of-month candidates for portion "date"
          SelDrainLags    \* days between choosing a selection and the server seeing it

IdOrder == <<"t1", "t2", "t3", "t4">>     \* ids in codepoint order
Todos == {IdOrder[i] : i \in 1..Len(IdOrder)}
IdRank(t) == CHOOSE i \in 1..Len(IdOrder) : IdOrder[i] = t
IdRankOf == [t \in Todos |-> IdRank(t)]
Kind == [t \in Todos |-> IF t = "t4" THEN "custom" ELSE "guide"]
\* t1 sorts after t2 and t3 on a shared start; t2 and t3 tie on sort_order,
\* so the id decides between them.
SortOrder == [t \in Todos |-> IF t = "t1" THEN 2 ELSE 1]
Epoch == "2031-01-06"   \* civil date of day 0, a Monday

W(s, e) == [start |-> s, end |-> e]

\* Guide subscriptions. A custom Todo has none (NoSub, null in the traces).
Subscriptions == {"s1", "s2"}
NoSub == "none"

\* tie:    one start for t1..t3, so the chain order is decided by sort_order, then id;
\*         t4 starts first, so no Guide chain reaches it.
\* split:  the tie windows with t1 in subscription s2, so a chain from t2 or t3
\*         leaves t1 behind, and a chain from t3 by -7 is accepted although t1
\*         would end before today (in tie the same step is refused).
\* spread: a past Guide Todo (t1) and a past custom Todo (t4), today = 2; t2 is
\*         in s2, so a chain from t1 skips it.
\* edge:   windows that end on today, so a 1-day shift lands on the floor or one day past it.
\* Every scenario has t1..t3 in a subscription and t4 in none.
\* serverAhead, serverBehind, serverFar: the edge windows with a server date one
\*         day after, one day before, and two days after the client's civil
\*         today (Q-03). The past floor uses the client today; serverFar is
\*         outside the accepted +-1 day, so every shift there is refused.
EdgeLike == {"edge", "serverAhead", "serverBehind", "serverFar"}
AllScenarios == {"tie", "split", "spread"} \union EdgeLike
ScenarioToday(sc) == CASE sc = "spread" -> 2 [] sc = "serverBehind" -> 1 [] OTHER -> 0
ScenarioServerToday(sc) ==
    CASE sc = "serverAhead" -> 1 [] sc = "serverBehind" -> 0 [] sc = "serverFar" -> 2 [] OTHER -> ScenarioToday(sc)
ScenarioSubs(sc) ==
    LET s1 == ("t1" :> "s1" @@ "t2" :> "s1" @@ "t3" :> "s1" @@ "t4" :> NoSub)
    IN  CASE sc = "split"  -> [s1 EXCEPT !["t1"] = "s2"]
          [] sc = "spread" -> [s1 EXCEPT !["t2"] = "s2"]
          [] OTHER         -> s1
ScenarioWindows(sc) ==
    IF sc \in {"tie", "split"} THEN
        ("t1" :> W(0, 6) @@ "t2" :> W(0, 6) @@ "t3" :> W(0, 13) @@ "t4" :> W(-1, 0))
    ELSE IF sc = "spread" THEN
        ("t1" :> W(-10, -4) @@ "t2" :> W(3, 9) @@ "t3" :> W(10, 16) @@ "t4" :> W(-3, -1))
    ELSE
        ("t1" :> W(-6, 0) @@ "t2" :> W(0, 0) @@ "t3" :> W(1, 1) @@ "t4" :> W(0, 3))

\* The cfg file grammar has no negative numbers, so the cfgs bind Deltas to this.
ShiftDeltas == {-7, -1, 1, 7}

ASSUME Scenarios \subseteq AllScenarios /\ Scenarios # {}
\* SR-060: a Guide Todo always has a subscription, a custom Todo never has one.
ASSUME \A sc \in AllScenarios, t \in Todos :
           IF Kind[t] = "guide" THEN ScenarioSubs(sc)[t] \in Subscriptions
           ELSE ScenarioSubs(sc)[t] = NoSub
ASSUME 0 \notin Deltas

NoOcc == [has |-> FALSE, day |-> 0]
Occ(d) == [has |-> TRUE, day |-> d]
OccurrenceChoices == {NoOcc} \union {Occ(d) : d \in OccurrenceDays}

NoIntent == [kind |-> "none", offset |-> 0, start |-> 0, end |-> 0]
Relative(x) == [kind |-> "relative", offset |-> x, start |-> 0, end |-> 0]
Pinned(w) == [kind |-> "pinned", offset |-> 0, start |-> w.start, end |-> w.end]

VARIABLES todo,      \* [Todos -> [window, status, occ, intent]]
          civilToday, \* the client's civil today; fixed for a behaviour
          serverToday, \* the server's date (UTC); fixed for a behaviour
          sub,       \* [Todos -> Subscriptions \cup {NoSub}]; fixed for a behaviour
          base,      \* ghost: the window each Todo was created with (anchor resolution)
          lostBase,  \* ghost: a solo relative shift dropped a pinned intent without an anchor
          preLostBase, \* ghost: lostBase before the last step
          pre,       \* ghost: todo before the last step
          last,      \* ghost: the last step and whether it was accepted
          steps,
          hist,      \* export only: the steps with their after-state
          selInputs, selWindow, selPrecision, selLast,
          selAccepted, \* the create (or the late drain) was accepted
          guideCreated, \* Guide add: the item indices made into Todos
          guideSaved     \* Guide add: the saved count the screen shows

vars == <<todo, civilToday, serverToday, sub, base, lostBase, preLostBase, pre, last, steps, hist,
          selInputs, selWindow, selPrecision, selLast, selAccepted, guideCreated, guideSaved>>
coreVars == <<todo, civilToday, serverToday, sub, base, lostBase, preLostBase, pre, last, hist>>
selVars == <<selInputs, selWindow, selPrecision, selLast, selAccepted, guideCreated, guideSaved>>

Step(action, t, d, mode, occ) ==
    [action |-> action, target |-> t, delta |-> d, mode |-> mode, occ |-> occ, ok |-> TRUE, error |-> "none"]
NoStep == Step("Init", "t1", 0, "none", NoOcc)

NoSelection == [kind |-> "today", portion |-> "all", firstWeekday |-> 1,
                today |-> 0, monthStart |-> 0, monthLength |-> 31, day |-> 1, drain |-> 0]

Init ==
    /\ \E sc \in Scenarios :
           /\ civilToday = ScenarioToday(sc)
           /\ serverToday = ScenarioServerToday(sc)
           /\ sub = ScenarioSubs(sc)
           /\ base = ScenarioWindows(sc)
    /\ todo = [t \in Todos |-> [window |-> base[t], status |-> "pending",
                                occ |-> NoOcc, intent |-> NoIntent]]
    /\ lostBase = [t \in Todos |-> FALSE]
    /\ preLostBase = lostBase
    /\ pre = todo
    /\ last = NoStep
    /\ steps = 0
    /\ hist = <<>>
    /\ selInputs = NoSelection
    /\ selWindow = [start |-> 0, end |-> 0]
    /\ selPrecision = "day"
    /\ selLast = [kind |-> "none"]
    /\ selAccepted = TRUE
    /\ guideCreated = {}
    /\ guideSaved = 0

\* ---------------------------------------------------------------------------
\* Actions. Owner decisions 2026-11-22 (catalog docs/policies/domain/
\* schedule-shift-rules.md) the model states:
\*   a chain shift of a done target is refused (not_pending), and nothing
\*     moves (SR-045);
\*   a chain shift of a custom target moves that one Todo and pins it (SR-067);
\*   a pinned chain request is refused (invalid_chain_intent, SR-065, Q-05);
\*   a shift carries the client's civil today, the server refuses it outside
\*     its own date +-1 day (today_out_of_range) and checks the floor with the
\*     client today (SR-006, Q-03);
\*   Complete refuses an occurred_on after today (future_occurrence, SR-090, Q-06).
\* Refusal order, derived from the server's order (request checks, then the
\* target's status, then the floor; not an owner decision): invalid_chain_intent,
\* today_out_of_range, not_pending, past_window.
\* Still out of the model: a solo shift of a done target (the decision names
\* the chain only; Node refuses it, Swift shiftSolo moves it).
\* Actions. Shifts take a pending target, and a chain shift a Guide target.
\* The contract is silent on the other targets and the codes disagree, so they
\* are left out of the model and the traces (a known code divergence):
\*   a done target: Node refuses it (target_not_pending, solo and chain);
\*     Swift shiftWithChain refuses it too (targetNotPending), but Swift
\*     shiftSolo still moves it.
\*   a chain shift of a custom target: Node and Swift shiftWithChain both
\*     pin it alone.

Moved(w, d) == [start |-> w.start + d, end |-> w.end + d]
EndsBeforeToday(w) == w.end < civilToday
TodayInRange == civilToday - serverToday \in {-1, 0, 1}

Commit(step, next, nextLost) ==
    /\ pre' = todo
    /\ todo' = next
    /\ lostBase' = nextLost
    /\ preLostBase' = lostBase
    /\ last' = step
    /\ steps' = steps + 1
    /\ hist' = IF Mode = "export" THEN Append(hist, [step |-> step, after |-> next]) ELSE hist
    /\ UNCHANGED <<civilToday, serverToday, sub, base>>
    /\ UNCHANGED selVars

\* A refused step is recorded with its reason and changes nothing
\* (planChainShiftCommit throws window_end_before_today before any write).
Refuse(step, why) == Commit([step EXCEPT !.ok = FALSE, !.error = why], todo, lostBase)

Complete(t, occ) ==
    LET step == Step("Complete", t, 0, "none", occ)
    IN  /\ todo[t].status = "pending"
        /\ IF occ.has /\ occ.day > civilToday THEN Refuse(step, "future_occurrence")
           ELSE Commit(step, [todo EXCEPT ![t].status = "done", ![t].occ = occ], lostBase)

Revert(t) ==
    /\ todo[t].status = "done"
    /\ Commit(Step("Revert", t, 0, "none", NoOcc),
              [todo EXCEPT ![t].status = "pending", ![t].occ = NoOcc], lostBase)

\* Solo: a custom Todo is always pinned (Node: a single custom row pins;
\* Swift: shiftCustomTodo). A Guide Todo pins in pinned mode; in relative mode
\* it adds to an existing relativeOffset and otherwise starts one at delta
\* (a pinned intent is dropped: shiftSoloIntent / soloRelative, no anchor).
SoloIntent(t, d, mode, w) ==
    IF Kind[t] = "custom" \/ mode = "pinned" THEN Pinned(w)
    ELSE IF todo[t].intent.kind = "relative" THEN Relative(todo[t].intent.offset + d)
    ELSE Relative(d)

ShiftSolo(t, d, mode) ==
    LET w == Moved(todo[t].window, d)
        step == Step("ShiftSolo", t, d, mode, NoOcc)
        dropsPin == Kind[t] = "guide" /\ mode = "relative" /\ todo[t].intent.kind = "pinned"
    IN  /\ todo[t].status = "pending"
        /\ IF ~TodayInRange THEN Refuse(step, "today_out_of_range")
           ELSE IF EndsBeforeToday(w) THEN Refuse(step, "past_window")
           ELSE Commit(step,
                       [todo EXCEPT ![t].window = w, ![t].intent = SoloIntent(t, d, mode, w)],
                       [lostBase EXCEPT ![t] = @ \/ dropsPin])

\* Candidates: the pending Todos of the target's subscription (Node
\* commitChainShift queries subscription_id and keeps status "pending"; Swift
\* shiftWithChain keeps status.isActive with the target's guideId and
\* subscriptionId). Done Todos and custom Todos never move with a chain.
\* sortChainCandidates: (window_start, sort_order, id); the scope is the slice
\* from the target's index in the sorted list.
\* The order and the slice are ShiftCore's (shared with AnchorReplay).
SortsBefore(a, b) == ChainSortsBefore(todo, SortOrder, IdRankOf, a, b)
ChainScope(t) == ChainScopeOf(todo, sub, SortOrder, IdRankOf, t)

\* shiftedIntentForExisting / shiftChainIntent
ChainIntent(i, d) ==
    CASE i.kind = "none"     -> Relative(d)
      [] i.kind = "relative" -> Relative(i.offset + d)
      [] OTHER               -> [i EXCEPT !.start = @ + d, !.end = @ + d]

\* A custom target has no subscription: the scope is the target alone, pinned
\* to its new window (Node: a single row with no guide_id and no
\* subscription_id pins).
ShiftChain(t, d) ==
    LET scope == IF Kind[t] = "custom" THEN {t} ELSE ChainScope(t)
        step == Step("ShiftChain", t, d, "relative", NoOcc)
    IN  IF ~TodayInRange THEN Refuse(step, "today_out_of_range")
        ELSE IF todo[t].status # "pending" THEN Refuse(step, "not_pending")
        ELSE IF \E c \in scope : EndsBeforeToday(Moved(todo[c].window, d))
        THEN Refuse(step, "past_window")
        ELSE Commit(step,
                    [c \in Todos |->
                        IF c \in scope
                        THEN [todo[c] EXCEPT !.window = Moved(@, d),
                                             !.intent = IF Kind[c] = "custom" THEN Pinned(Moved(todo[c].window, d)) ELSE ChainIntent(@, d)]
                        ELSE todo[c]],
                    lostBase)

\* "This one pinned + move the later ones too" is not a request (Q-05): the
\* server refuses mode chain with a pinned chainIntent before it reads a Todo.
\* The refusal does not depend on the target or the delta, so one instance
\* stands for all (more would only crowd the exported traces).
ShiftChainPinned(t, d) ==
    Refuse(Step("ShiftChain", t, d, "pinned", NoOcc), "invalid_chain_intent")

CoreNext ==
    /\ steps < MaxSteps
    /\ \/ \E t \in Todos, o \in OccurrenceChoices : Complete(t, o)
       \/ \E t \in Todos : Revert(t)
       \/ \E t \in Todos, d \in Deltas, m \in {"relative", "pinned"} : ShiftSolo(t, d, m)
       \/ \E t \in Todos, d \in Deltas : ShiftChain(t, d)
       \/ ShiftChainPinned("t2", 7)

-----------------------------------------------------------------------------
\* INVARIANTS
\*
\* None of them calls an action helper (Moved, SortsBefore, ChainScope,
\* ChainIntent, SoloIntent): each one compares the state with the ghost
\* pre-state and a definition written from the contract. The values the action
\* writes besides the Todos are the step record `last` and the lostBase flag
\* that 12 reads; 13 checks every lostBase write against the pre-state and the
\* recorded step. mutations.sh breaks the action under each one in turn.

\* The contract's chain order, as a lexicographic comparison of keys
\* (ShiftCore's KeyLess).
Key(st, c) == ChainKey(st, SortOrder, IdRankOf, c)

\* "Chain suffix = pending Todos of the same Guide subscription after the
\* target in (window.start, sortOrder, id) order; done and custom Todos stay
\* put" (contract, corrected 2026-11-22 round 2). The target is in its own
\* suffix. A Todo with no subscription (custom) has an empty suffix and is in
\* no other Todo's suffix.
ContractSuffix(st, subs, t) ==
    {c \in Todos : /\ subs[c] \in Subscriptions
                  /\ subs[c] = subs[t]
                  /\ st[c].status = "pending"
                  /\ ~KeyLess(Key(st, c), Key(st, t))}

\* The contract text, pinned as literal examples so a second wrong formula
\* cannot agree with a wrong action. "A same-start Todo with a LOWER
\* sort_order is not in the suffix" is the historical tie-break mistake; the
\* split, spread, custom and done examples pin the round-2 scope.
StateOf(sc) == [t \in Todos |-> [window |-> ScenarioWindows(sc)[t], status |-> "pending",
                                 occ |-> NoOcc, intent |-> NoIntent]]
ASSUME /\ KeyLess(<<0, 1, 9>>, <<0, 2, 1>>)
       /\ ~KeyLess(<<0, 2, 1>>, <<0, 1, 9>>)
       /\ KeyLess(<<0, 1, 2>>, <<0, 1, 3>>)
       /\ KeyLess(<<-1, 9, 9>>, <<0, 0, 0>>)
       /\ ~KeyLess(<<0, 1, 2>>, <<0, 1, 2>>)
Suffix(sc, t) == ContractSuffix(StateOf(sc), ScenarioSubs(sc), t)
ASSUME /\ Suffix("tie", "t1") = {"t1"}
       /\ Suffix("tie", "t3") = {"t3", "t1"}
       /\ Suffix("tie", "t2") = {"t1", "t2", "t3"}
       /\ Suffix("split", "t2") = {"t2", "t3"}
       /\ Suffix("split", "t3") = {"t3"}
       /\ Suffix("split", "t1") = {"t1"}
       /\ Suffix("spread", "t1") = {"t1", "t3"}
       /\ Suffix("spread", "t2") = {"t2"}
       /\ Suffix("edge", "t2") = {"t2", "t3"}
       /\ Suffix("edge", "t4") = {}
       /\ ContractSuffix([StateOf("edge") EXCEPT !["t3"].status = "done"],
                         ScenarioSubs("edge"), "t2") = {"t2"}
       /\ ContractSuffix([StateOf("tie") EXCEPT !["t1"].status = "done"],
                         ScenarioSubs("tie"), "t2") = {"t2", "t3"}

\* What an accepted chain shift moves: a Guide target's suffix, or a custom
\* target alone (owner decision 2026-11-22, SR-067).
ChainMoves(st, subs, t) == IF subs[t] = NoSub THEN {t} ELSE ContractSuffix(st, subs, t)
ASSUME /\ ChainMoves(StateOf("edge"), ScenarioSubs("edge"), "t4") = {"t4"}
       /\ ChainMoves(StateOf("tie"), ScenarioSubs("tie"), "t3") = {"t3", "t1"}

Shifted == last.action \in {"ShiftSolo", "ShiftChain"}
Accepted(a) == last.action = a /\ last.ok
ExpectedMoved ==
    IF last.action = "ShiftSolo" THEN {last.target} ELSE ChainMoves(pre, sub, last.target)
OffsetOf(i) == IF i.kind = "relative" THEN i.offset ELSE 0
MovedBy(c, d) ==
    /\ todo[c].window.start - pre[c].window.start = d
    /\ todo[c].window.end - pre[c].window.end = d

\* 1. Every window has start <= end.
WindowWellFormed ==
    \A t \in Todos : todo[t].window.start <= todo[t].window.end

\* 2. A pending Todo carries no occurred_on (revert clears it).
PendingHasNoOccurrence ==
    \A t \in Todos : todo[t].status = "pending" => ~todo[t].occ.has

\* 3. Complete and revert write only the target's status and occurred_on, and
\*    never move a window or an intent (occurred_on is record-only). The one
\*    refusal is a Complete whose occurred_on is after today (Q-06); a past or
\*    today occurred_on and every revert are accepted.
StatusWriteKeepsSchedule ==
    last.action \in {"Complete", "Revert"} =>
        IF ~last.ok
        THEN /\ last.action = "Complete"
             /\ last.occ.has /\ civilToday < last.occ.day
             /\ last.error = "future_occurrence"
        ELSE /\ \A c \in Todos \ {last.target} : todo[c] = pre[c]
             /\ todo[last.target].window = pre[last.target].window
             /\ todo[last.target].intent = pre[last.target].intent
             /\ todo[last.target].status = IF last.action = "Complete" THEN "done" ELSE "pending"
             /\ last.action = "Complete" => todo[last.target].occ = last.occ

\* 4. A refused step changes nothing.
RefusedStepKeepsState ==
    ~last.ok => todo = pre

\* 5. A shift never writes status or occurred_on.
ShiftKeepsStatus ==
    Shifted => \A c \in Todos : todo[c].status = pre[c].status /\ todo[c].occ = pre[c].occ

\* 6. No past schedules: after an accepted shift no window that moved ends
\*    before today, chain successors included. An untouched past Todo is legal.
NoPastWindowAfterShift ==
    Shifted /\ last.ok =>
        \A c \in Todos : todo[c].window # pre[c].window => civilToday <= todo[c].window.end

\* 7. A past_window refusal happens only when a Todo it would move would end before today
\*    (a done, custom or other-subscription Todo after the target never refuses a chain).
\*    With 6 this pins the rule in both directions; "refuse everything" and
\*    "refuse at end = today" both fail here.
RefusalOnlyWhenPast ==
    Shifted /\ ~last.ok /\ last.error = "past_window" =>
        \E c \in ExpectedMoved : pre[c].window.end + last.delta < civilToday

\* 8. An accepted chain shift moves exactly the contract suffix (pending Todos
\*    of the target's subscription from the target on), each member once by
\*    delta, and leaves every other Todo untouched: done Todos, custom Todos
\*    and other subscriptions included. A custom target moves alone.
ChainMovesExactSuffix ==
    Accepted("ShiftChain") =>
        \A c \in Todos :
            IF c \in ChainMoves(pre, sub, last.target)
            THEN MovedBy(c, last.delta)
            ELSE todo[c] = pre[c]

\* 9. An accepted solo shift moves the target by delta and nothing else.
SoloMovesOnlyTarget ==
    Accepted("ShiftSolo") =>
        /\ MovedBy(last.target, last.delta)
        /\ \A c \in Todos \ {last.target} : todo[c] = pre[c]

\* 10. Chain intent: none -> relativeOffset(delta), relativeOffset(x) ->
\*     relativeOffset(x + delta), pinned(s, e) -> pinned(s + delta, e + delta),
\*     stated as differences against the pre-state. A custom Todo pins its new
\*     window (SR-067, SR-070).
ChainIntentRule ==
    Accepted("ShiftChain") =>
        \A c \in ChainMoves(pre, sub, last.target) :
            IF sub[c] = NoSub
            THEN /\ todo[c].intent.kind = "pinned"
                 /\ todo[c].intent.start = todo[c].window.start
                 /\ todo[c].intent.end = todo[c].window.end
            ELSE IF pre[c].intent.kind = "pinned"
            THEN /\ todo[c].intent.kind = "pinned"
                 /\ todo[c].intent.start - pre[c].intent.start = last.delta
                 /\ todo[c].intent.end - pre[c].intent.end = last.delta
            ELSE /\ todo[c].intent.kind = "relative"
                 /\ todo[c].intent.offset - OffsetOf(pre[c].intent) = last.delta

\* 11. Solo intent: pinned mode and every custom Todo pin the new window;
\*     relative mode on a Guide Todo ADDS delta to an existing relativeOffset
\*     (d0cd4a28) and otherwise starts at delta.
SoloIntentRule ==
    Accepted("ShiftSolo") =>
        LET t == last.target IN
        IF Kind[t] = "custom" \/ last.mode = "pinned"
        THEN /\ todo[t].intent.kind = "pinned"
             /\ todo[t].intent.start = todo[t].window.start
             /\ todo[t].intent.end = todo[t].window.end
        ELSE /\ todo[t].intent.kind = "relative"
             /\ todo[t].intent.offset - OffsetOf(pre[t].intent) = last.delta

\* 12. The stored intent explains the window in every state, independent of any
\*     action: a pinned intent is the window; a relativeOffset(x) is the
\*     created window moved by x; no intent is the created window. Catches an
\*     offset that replaces instead of adds, and a pinned end left behind.
\*     After a solo relative shift drops a pinned intent without an anchor the
\*     offset no longer measures from the created window (lostBase); with an
\*     anchor the bridge re-measures it, which the Swift and Node tests check.
\*     lostBase exempts only the relativeOffset case, and 13 pins when it is set.
IntentExplainsWindow ==
    \A t \in Todos :
        LET i == todo[t].intent
            w == todo[t].window
        IN  CASE i.kind = "pinned" -> w.start = i.start /\ w.end = i.end
              [] i.kind = "relative" ->
                     lostBase[t] \/ (w.start = base[t].start + i.offset /\ w.end = base[t].end + i.offset)
              [] OTHER -> w = base[t]

\* 13. The exemption in 12 is earned, not granted by the action: lostBase is
\*     never cleared, and it is set only by an accepted relative solo shift of
\*     a Guide Todo whose intent was pinned before the step (the pin dropped
\*     with no anchor), read from the pre-state and the recorded step.
LostBaseOnlyOnPinDrop ==
    \A t \in Todos :
        /\ preLostBase[t] => lostBase[t]
        /\ (lostBase[t] /\ ~preLostBase[t]) =>
               /\ last.action = "ShiftSolo" /\ last.ok /\ last.target = t
               /\ last.mode = "relative" /\ Kind[t] = "guide"
               /\ pre[t].intent.kind = "pinned"

\* 21. Every shift outcome has exactly one reason, in the derived order:
\*     a pinned chain request -> invalid_chain_intent (Q-05); a client today
\*     more than one day from the server date -> today_out_of_range (Q-03);
\*     a target that is not pending -> not_pending (SR-045); a moved Todo
\*     that would end before the client today -> past_window (Q-02, SR-080);
\*     otherwise accepted. Each condition is read from the pre-state and the
\*     recorded request, so "accept anyway" and "refuse anyway" both fail.
ShiftRefusalReason ==
    Shifted =>
        LET reason ==
                CASE last.action = "ShiftChain" /\ last.mode = "pinned" -> "invalid_chain_intent"
                  [] civilToday > serverToday + 1 \/ civilToday < serverToday - 1 -> "today_out_of_range"
                  [] pre[last.target].status # "pending" -> "not_pending"
                  [] \E c \in ExpectedMoved : pre[c].window.end + last.delta < civilToday -> "past_window"
                  [] OTHER -> "none"
        IN  IF reason = "none" THEN last.ok ELSE ~last.ok /\ last.error = reason

\* 22. No done Todo records an occurred_on after today (Q-06; past days are
\*     allowed).
OccurrenceNotInFuture ==
    \A t \in Todos : todo[t].occ.has => todo[t].occ.day <= civilToday

-----------------------------------------------------------------------------
\* TRACE EXPORT (Mode = "export")
\*
\* Each behaviour of MaxSteps steps prints one JSON line in the shared
\* formal-trace shape. export-traces.sh turns the lines into files.

Q(s) == "\"" \o s \o "\""
Num(i) == ToString(i)
RECURSIVE Join(_)
Join(s) == IF Len(s) = 0 THEN "" ELSE IF Len(s) = 1 THEN s[1] ELSE s[1] \o "," \o Join(Tail(s))
Obj(kvs) == "{" \o Join(kvs) \o "}"
Arr(items) == "[" \o Join(items) \o "]"
KV(k, v) == Q(k) \o ":" \o v

WindowJson(w) == Obj(<<KV("start", Num(w.start)), KV("end", Num(w.end))>>)
OccJson(o) == IF o.has THEN Num(o.day) ELSE "null"
IntentJson(i) ==
    CASE i.kind = "relative" -> Obj(<<KV("kind", Q("relativeOffset")), KV("days", Num(i.offset))>>)
      [] i.kind = "pinned"   -> Obj(<<KV("kind", Q("pinned")), KV("start", Num(i.start)), KV("end", Num(i.end))>>)
      [] OTHER               -> "null"
TodoJson(st, t) ==
    Obj(<<KV("id", Q(t)), KV("sortOrder", Num(SortOrder[t])), KV("kind", Q(Kind[t])),
          KV("subscription", IF sub[t] = NoSub THEN "null" ELSE Q(sub[t])),
          KV("window", WindowJson(st[t].window)), KV("status", Q(st[t].status)),
          KV("occurredOn", OccJson(st[t].occ)), KV("intent", IntentJson(st[t].intent))>>)
StateJson(st) == Arr([i \in 1..Len(IdOrder) |-> TodoJson(st, IdOrder[i])])
InitialState == [t \in Todos |-> [window |-> base[t], status |-> "pending", occ |-> NoOcc, intent |-> NoIntent]]

StepJson(h) ==
    LET s == h.step
        extra == CASE s.action = "Complete"   -> <<KV("occurredOn", OccJson(s.occ))>>
                   [] s.action = "ShiftSolo"  -> <<KV("delta", Num(s.delta)), KV("mode", Q(s.mode))>>
                   [] s.action = "ShiftChain" /\ s.mode = "pinned" -> <<KV("delta", Num(s.delta)), KV("mode", Q("pinned"))>>
                   [] s.action = "ShiftChain" -> <<KV("delta", Num(s.delta))>>
                   [] OTHER                   -> <<>>
        expect == IF s.ok
                  THEN Obj(<<KV("ok", "true"), KV("todos", StateJson(h.after))>>)
                  ELSE Obj(<<KV("ok", "false"), KV("error", Q(s.error))>>)
    IN  Obj(<<KV("action", Q(s.action)), KV("target", Q(s.target))>> \o extra \o <<KV("expect", expect)>>)

TraceJson ==
    Obj(<<KV("version", "1"), KV("model", Q("FuzzyDateScheduler")), KV("source", Q("tlc")),
          KV("epoch", Q(Epoch)), KV("today", Num(civilToday)), KV("serverToday", Num(serverToday)),
          KV("todos", StateJson(InitialState)),
          KV("steps", Arr([i \in 1..Len(hist) |-> StepJson(hist[i])]))>>)

\* Not a property: prints the finished behaviour. Listed last in TraceExport.cfg.
ExportTrace == (Mode = "export" /\ steps = MaxSteps) => PrintT(TraceJson)

-----------------------------------------------------------------------------
\* SELECTION RESOLUTION (functions/src/lifecycle-selection.js)
\*
\* A client selection resolves from a today anchor, the calendar's
\* firstWeekday (1=Sunday..7=Saturday), and, for month selections, an abstract
\* month [monthStart, monthStart + monthLength - 1]. Civil dates are integer
\* day indices, so a day index modulo 7 is its weekday. The resolver's real
\* epoch is a constant shift away; every formula below is translation
\* invariant, which is why the model needs no calendar.
\*
\* Selection resolution is a pure function of its inputs and does not touch
\* Todo state, so Mode splits the two behaviour families instead of
\* interleaving them. Each family keeps its own bounded state space.

MonthPortions == {"all", "early", "mid", "late"}

WeekStartFor(today, firstWeekday) ==
    today - ((today - (firstWeekday - 1) + 7) % 7)

SelectionWindow(kind, portion, firstWeekday, today, monthStart, monthLength, day) ==
    CASE kind = "today"    -> [start |-> today, end |-> today]
      [] kind = "tomorrow" -> [start |-> today + 1, end |-> today + 1]
      [] kind = "thisWeek" ->
             LET ws == WeekStartFor(today, firstWeekday)
             IN  [start |-> ws, end |-> ws + 6]
      [] kind = "nextWeek" ->
             LET ws == WeekStartFor(today, firstWeekday)
             IN  [start |-> ws + 7, end |-> ws + 13]
      [] portion = "all"   ->
             [start |-> monthStart, end |-> monthStart + monthLength - 1]
      [] portion = "early" ->
             [start |-> monthStart, end |-> monthStart + 9]
      [] portion = "mid"   ->
             [start |-> monthStart + 10, end |-> monthStart + 19]
      [] portion = "late"  ->
             [start |-> monthStart + 20, end |-> monthStart + monthLength - 1]
      [] OTHER             ->
             [start |-> monthStart + day - 1, end |-> monthStart + day - 1]

SelectionPrecisionOf(kind, portion) ==
    CASE kind \in {"today", "tomorrow"} -> "day"
      [] kind \in {"thisWeek", "nextWeek"} -> "week"
      [] portion = "all" -> "month"
      [] portion = "date" -> "day"
      [] OTHER -> "monthPortion"

\* A create or a window edit resolves the selection against the day the user
\* chose it (today) and is checked on the day it reaches the server (drain;
\* drain = today when it is not queued). Q-01 (SR-074): a window that ends
\* before that day is refused. Q-08 (SR-073): a late-drained week selection
\* keeps the chosen week's preview window, pinned; the other kinds already
\* keep their stored day or month (SR-073). So the window never depends on
\* the drain day; only the refusal does.
Select(kind, portion, firstWeekday, today, monthStart, monthLength, day, drain) ==
    LET w == SelectionWindow(kind, portion, firstWeekday, today, monthStart, monthLength, day)
    IN
    /\ selInputs' = [kind |-> kind, portion |-> portion,
                     firstWeekday |-> firstWeekday, today |-> today,
                     monthStart |-> monthStart, monthLength |-> monthLength,
                     day |-> day, drain |-> drain]
    /\ selWindow' = w
    /\ selAccepted' = ~(w.end < drain)
    /\ selPrecision' = SelectionPrecisionOf(kind, portion)
    /\ selLast' = [kind |-> "select"]
    /\ UNCHANGED <<guideCreated, guideSaved>>
    /\ UNCHANGED coreVars
    /\ steps' = steps + 1

\* Guide add (Q-11, SR-029): the Guide's items, as windows around the day it
\* is added: ended yesterday, ends today, started before today and ends
\* later, all future. An item that ends before today is not made into a Todo
\* (TodoRepositoryGuides.swift), and the saved count the screen shows
\* (GuideDetailView.swift) counts the same items. The two are computed in two
\* places, as in the code.
GuideItems(today) ==
    <<W(today - 5, today - 1), W(today - 3, today), W(today - 2, today + 4), W(today + 1, today + 7)>>
AddGuide(today) ==
    LET items == GuideItems(today)
    IN  /\ guideCreated' = {i \in 1..Len(items) : today <= items[i].end}
        /\ guideSaved' = Cardinality({i \in 1..Len(items) : ~(items[i].end < today)})
        /\ selInputs' = [NoSelection EXCEPT !.today = today]
        /\ selLast' = [kind |-> "guide"]
        /\ UNCHANGED <<selWindow, selPrecision, selAccepted>>
        /\ UNCHANGED coreVars
        /\ steps' = steps + 1

SelectionNext ==
    /\ steps < MaxSteps
    /\ \/ \E today \in SelTodays : AddGuide(today)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays, lag \in SelDrainLags :
              Select("today", "all", fw, today, 0, 31, 1, today + lag)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays, lag \in SelDrainLags :
              Select("tomorrow", "all", fw, today, 0, 31, 1, today + lag)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays, lag \in SelDrainLags :
              Select("thisWeek", "all", fw, today, 0, 31, 1, today + lag)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays, lag \in SelDrainLags :
              Select("nextWeek", "all", fw, today, 0, 31, 1, today + lag)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays,
              ms \in SelMonthStarts, ml \in SelMonthLengths,
              p \in MonthPortions, lag \in SelDrainLags :
              Select("month", p, fw, today, ms, ml, 1, today + lag)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays,
              ms \in SelMonthStarts, ml \in SelMonthLengths, d \in SelDays, lag \in SelDrainLags :
              /\ d <= ml
              /\ Select("month", "date", fw, today, ms, ml, d, today + lag)


Next == IF Mode = "selection" THEN SelectionNext ELSE CoreNext

\* ---------------------------------------------------------------------------
\* SELECTION INVARIANTS
\*
\* Each one is stated from the requirement, never through the action's own
\* helper, so a wrong action branch is visible as a violated property.

\* 14. Every resolved selection window has start <= end.
SelectionWindowWellFormed ==
    selLast.kind = "select" => selWindow.start <= selWindow.end

\* 15. Precision-kind agreement, written independently from
\*     SelectionPrecisionOf. Catches a branch that returns the wrong unit.
ExpectedSelectionPrecision(kind, portion) ==
    IF kind \in {"today", "tomorrow"} THEN "day"
    ELSE IF kind \in {"thisWeek", "nextWeek"} THEN "week"
    ELSE IF portion = "date" THEN "day"
    ELSE IF portion = "all" THEN "month"
    ELSE "monthPortion"

SelectionPrecisionAgrees ==
    selLast.kind = "select" =>
        selPrecision = ExpectedSelectionPrecision(selInputs.kind, selInputs.portion)

\* 16. A week selection spans exactly 7 days. Catches an off-by-one end day.
SelectionWeekLengthSeven ==
    selLast.kind = "select" /\ selInputs.kind \in {"thisWeek", "nextWeek"} =>
        selWindow.end - selWindow.start = 6

\* 17. Week normalisation: the window's week starts on firstWeekday (1..7),
\*     today falls inside it, and nextWeek is exactly 7 days later.
SelectionWeekBase ==
    IF selInputs.kind = "nextWeek" THEN selWindow.start - 7
    ELSE selWindow.start

SelectionWeekStartNormalised ==
    selLast.kind = "select" /\ selInputs.kind \in {"thisWeek", "nextWeek"} =>
        /\ 0 <= selInputs.today - SelectionWeekBase
        /\ selInputs.today - SelectionWeekBase < 7
        /\ SelectionWeekBase % 7 = (selInputs.firstWeekday - 1) % 7

\* 18. today and tomorrow resolve to that single day.
SelectionSingleDayAnchored ==
    selLast.kind = "select" =>
        CASE selInputs.kind = "today" ->
                 /\ selWindow.start = selInputs.today
                 /\ selWindow.end = selInputs.today
             [] selInputs.kind = "tomorrow" ->
                 /\ selWindow.start = selInputs.today + 1
                 /\ selWindow.end = selInputs.today + 1
             [] OTHER -> TRUE

\* 19. Month portions are day offsets from the month start: 1-10, 11-20,
\*     21..last. Catches a shifted boundary or an end that ignores the month.
SelectionMonthPortionBoundaries ==
    selLast.kind = "select" /\ selInputs.kind = "month" =>
        CASE selInputs.portion = "all" ->
                 /\ selWindow.start = selInputs.monthStart
                 /\ selWindow.end = selInputs.monthStart + selInputs.monthLength - 1
             [] selInputs.portion = "early" ->
                 /\ selWindow.start = selInputs.monthStart
                 /\ selWindow.end = selInputs.monthStart + 9
             [] selInputs.portion = "mid" ->
                 /\ selWindow.start = selInputs.monthStart + 10
                 /\ selWindow.end = selInputs.monthStart + 19
             [] selInputs.portion = "late" ->
                 /\ selWindow.start = selInputs.monthStart + 20
                 /\ selWindow.end = selInputs.monthStart + selInputs.monthLength - 1
             [] selInputs.portion = "date" ->
                 /\ selWindow.start = selInputs.monthStart + selInputs.day - 1
                 /\ selWindow.end = selInputs.monthStart + selInputs.day - 1
                 /\ 1 <= selInputs.day
                 /\ selInputs.day <= selInputs.monthLength
             [] OTHER -> FALSE

\* 23. No past schedules on create, edit or a late drain (Q-01, Q-08): an
\*     accepted window ends on or after the day the server checks it.
SelectionNoPastWindow ==
    selLast.kind = "select" /\ selAccepted => selInputs.drain <= selWindow.end

\* 24. A create is refused only when its window ends before that day; a
\*     window ending on it is accepted.
SelectionRefusalOnlyWhenPast ==
    selLast.kind = "select" /\ ~selAccepted => selWindow.end < selInputs.drain

\* 25. Guide add makes exactly the items that do not end before today: an
\*     item ending today is made, one that ended yesterday is not, and one
\*     that started before today but ends later is made (Q-11 rejected the
\*     window_start rule).
GuideAddSkipsEnded ==
    selLast.kind = "guide" =>
        \A i \in 1..4 :
            LET w == GuideItems(selInputs.today)[i]
            IN  (i \in guideCreated) <=> ~(w.end < selInputs.today)

\* 26. The saved count shown equals the number of Todos made.
GuideAddCountMatches ==
    selLast.kind = "guide" => guideSaved = Cardinality(guideCreated)

\* 20. A month selection is expressed against a real month length.
SelectionMonthLengthRange ==
    selLast.kind = "select" /\ selInputs.kind = "month" =>
        28 <= selInputs.monthLength /\ selInputs.monthLength <= 31

=====================================================================================================================================================
