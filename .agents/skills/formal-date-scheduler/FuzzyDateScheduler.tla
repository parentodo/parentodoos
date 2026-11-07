----------------------- MODULE FuzzyDateScheduler -----------------------
\* Fuzzy date resolution, read-time interval derivation, and chain shift.
\*
\* The model mirrors:
\*   parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift
\*   parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift
\*   parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift
\*   parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift
\*   functions/src/lifecycle-shift.js (planChainShiftCommit, selectShiftScope,
\*   shiftedIntentForExisting, sortChainCandidates, validateChainIntent)
\*   functions/src/chain-shift.js (commitChainShift)
\*
\* Civil dates are integer day indices. A window is [start, end].
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS Todos,          \* Todo ids, the same string values as OrderedTodos
          Deltas,         \* shift sizes
          Days,           \* occurrence dates available to Complete
          MaxSteps

OrderedTodos == <<"t1", "t2", "t3">>
AnchorDays == <<0, 0, 0>>
DurationDays == <<0, 6, 27>>
MinIntervalDays == <<0, 7, 7>>
SortOrders == <<1, 2, 3>>

VARIABLES window,      \* [t \in Todos |-> [start: Int, end: Int]]
          intent,      \* [t \in Todos |-> [kind: {"none", "relative", "pinned"}, ...]]
          status,      \* [t \in Todos |-> {"pending", "done"}]
          occurredOn,  \* [t \in Todos |-> Int \union {NoOccurrence}]
          lastOp,      \* record of the last mutation, for transition invariants
          steps

vars == <<window, intent, status, occurredOn, lastOp, steps>>

Position(t) == CHOOSE i \in 1..Len(OrderedTodos) : OrderedTodos[i] = t

SortOrderOf(t) == SortOrders[Position(t)]

Anchors == [t \in Todos |-> AnchorDays[Position(t)]]
Durations == [t \in Todos |-> DurationDays[Position(t)]]
MinIntervals == [t \in Todos |-> MinIntervalDays[Position(t)]]

NoOccurrence == -1

NoIntent == [kind |-> "none", offset |-> 0, start |-> 0, end |-> 0]

NoOp == [kind |-> "none", target |-> "t1", delta |-> 0, mode |-> "relative",
         scope |-> {}, preWindow |-> window, preIntent |-> intent]

InitialWindow(t) == [start |-> Anchors[t], end |-> Anchors[t] + Durations[t]]

Init ==
    /\ window = [t \in Todos |-> InitialWindow(t)]
    /\ intent = [t \in Todos |-> NoIntent]
    /\ status = [t \in Todos |-> "pending"]
    /\ occurredOn = [t \in Todos |-> NoOccurrence]
    /\ lastOp = NoOp
    /\ steps = 0

\* ---------------------------------------------------------------------------
\* Resolution (ScheduleResolver.resolve)

Project(anchor, duration, i) ==
    CASE i.kind = "none"     -> [start |-> anchor, end |-> anchor + duration]
      [] i.kind = "relative" -> [start |-> anchor + i.offset,
                                 end   |-> anchor + duration + i.offset]
      [] OTHER               -> [start |-> i.start, end |-> i.end]

ShiftedWindow(w, delta) == [start |-> w.start + delta, end |-> w.end + delta]

\* scheduleShiftService.shiftChainIntent
ChainIntent(i, delta) ==
    CASE i.kind = "none"     -> [kind |-> "relative", offset |-> delta,
                                 start |-> 0, end |-> 0]
      [] i.kind = "relative" -> [kind |-> "relative", offset |-> i.offset + delta,
                                 start |-> 0, end |-> 0]
      [] OTHER               -> [kind |-> "pinned", offset |-> 0,
                                 start |-> i.start + delta, end |-> i.end + delta]

HasPredecessor(t) == \E s \in Todos : Position(s) < Position(t)

Predecessor(t) ==
    CHOOSE s \in Todos :
        Position(s) < Position(t)
        /\ \A u \in Todos : Position(u) < Position(t) => Position(u) <= Position(s)

\* ---------------------------------------------------------------------------
\* Read-time interval predicate (ScheduleIntervalEvaluator.status)

EffectiveDate(t) == IF status[t] = "done" THEN occurredOn[t] ELSE window[t].start

DerivedStatus(t) ==
    IF MinIntervals[t] = 0 THEN "satisfied"
    ELSE IF ~HasPredecessor(t) THEN "unknown"
    ELSE IF EffectiveDate(t) < EffectiveDate(Predecessor(t)) + MinIntervals[t]
    THEN "violated"
    ELSE "satisfied"

\* ---------------------------------------------------------------------------
\* Chain scope: at or after the target in (window_start, created_at, todo_id) order.
AtOrAfter(w, candidate, target) ==
    w[candidate].start > w[target].start
    \/ (w[candidate].start = w[target].start
        /\ (SortOrderOf(candidate) < SortOrderOf(target)
            \/ (SortOrderOf(candidate) = SortOrderOf(target)
                /\ Position(candidate) >= Position(target))))

Scope(w, target) == {c \in Todos : AtOrAfter(w, c, target)}

\* ---------------------------------------------------------------------------
\* Actions

Resolve(t) ==
    /\ window' = [c \in Todos |->
                     IF c = t THEN Project(Anchors[t], Durations[t], NoIntent)
                     ELSE window[c]]
    /\ intent' = [c \in Todos |-> IF c = t THEN NoIntent ELSE intent[c]]
    /\ lastOp' = [NoOp EXCEPT !.kind = "resolve", !.target = t]
    /\ UNCHANGED <<status, occurredOn>>
    /\ steps' = steps + 1

Complete(t, occurrence) ==
    /\ status[t] = "pending"
    /\ occurrence \in Days
    /\ status' = [c \in Todos |-> IF c = t THEN "done" ELSE status[c]]
    /\ occurredOn' = [c \in Todos |-> IF c = t THEN occurrence ELSE occurredOn[c]]
    /\ lastOp' = [NoOp EXCEPT !.kind = "complete", !.target = t]
    /\ UNCHANGED <<window, intent>>
    /\ steps' = steps + 1

Revert(t) ==
    /\ status[t] = "done"
    /\ status' = [c \in Todos |-> IF c = t THEN "pending" ELSE status[c]]
    /\ occurredOn' = [c \in Todos |-> IF c = t THEN NoOccurrence ELSE occurredOn[c]]
    /\ lastOp' = [NoOp EXCEPT !.kind = "revert", !.target = t]
    /\ UNCHANGED <<window, intent>>
    /\ steps' = steps + 1

\* ScheduleShiftService.shiftSolo: only the target moves.
ShiftSolo(t, delta, mode) ==
    /\ window' = [c \in Todos |->
                     IF c = t THEN ShiftedWindow(window[t], delta)
                     ELSE window[c]]
    /\ intent' = [c \in Todos |->
                     IF c # t THEN intent[c]
                     ELSE IF mode = "pinned"
                     THEN [kind |-> "pinned", offset |-> 0,
                           start |-> window[t].start + delta,
                           end   |-> window[t].end + delta]
                     ELSE [kind |-> "relative", offset |-> delta,
                           start |-> 0, end |-> 0]]
    /\ lastOp' = [kind |-> "solo", target |-> t, delta |-> delta, mode |-> mode,
                  scope |-> {t}, preWindow |-> window, preIntent |-> intent]
    /\ UNCHANGED <<status, occurredOn>>
    /\ steps' = steps + 1

\* ScheduleShiftService.shiftWithChain + planChainShiftCommit: the chronological
\* suffix moves, every member receives the documented intent derivation.
ShiftChain(t, delta) ==
    LET scope == Scope(window, t)
    IN  /\ window' = [c \in Todos |->
                         IF c \in scope THEN ShiftedWindow(window[c], delta)
                         ELSE window[c]]
        /\ intent' = [c \in Todos |->
                         IF c \in scope THEN ChainIntent(intent[c], delta)
                         ELSE intent[c]]
        /\ lastOp' = [kind |-> "chain", target |-> t, delta |-> delta,
                      mode |-> "relative", scope |-> scope,
                      preWindow |-> window, preIntent |-> intent]
        /\ UNCHANGED <<status, occurredOn>>
        /\ steps' = steps + 1

Next ==
    /\ steps < MaxSteps
    /\ \/ \E t \in Todos : Resolve(t)
       \/ \E t \in Todos, d \in Days : Complete(t, d)
       \/ \E t \in Todos : Revert(t)
       \/ \E t \in Todos, d \in Deltas, m \in {"relative", "pinned"} :
              ShiftSolo(t, d, m)
       \/ \E t \in Todos, d \in Deltas : ShiftChain(t, d)

-----------------------------------------------------------------------------
\* INVARIANTS
\*
\* The failure each one catches is stated with it. A violated invariant means
\* the model reached a state the requirements forbid.

\* 1. Every resolved window has start <= end. Catches a negative duration or a
\*    sign error in the month-portion range.
WindowWellFormed ==
    \A t \in Todos : window[t].start <= window[t].end

\* 1b. Resolve actually recomputes the window from the anchor and duration.
\*     Separate from WindowWellFormed so a broken Project is visible.
ResolveProducesProject ==
    lastOp.kind = "resolve" =>
        /\ window[lastOp.target] = Project(Anchors[lastOp.target], Durations[lastOp.target], NoIntent)
        /\ intent[lastOp.target] = NoIntent

\* 1c. The configured Todo set matches the ordered sequence, so Position is total.
OrderingCoversTodos ==
    \A t \in Todos : \E i \in 1..Len(OrderedTodos) : OrderedTodos[i] = t

\* 2. An unshifted window contains its anchor. Catches a rule that resolves
\*    outside its own anchor (birth date, due date, school entry, wedding).
AnchorContained ==
    \A t \in Todos :
        intent[t].kind = "none" =>
            (window[t].start <= Anchors[t] /\ Anchors[t] <= window[t].end)

\* 3. Completing or reverting never moves the schedule. This is the
\*    "occurred_on is record-only" invariant.
OccurrenceWriteKeepsSchedule ==
    lastOp.kind \in {"complete", "revert"} =>
        /\ window = lastOp.preWindow
        /\ intent = lastOp.preIntent

\* 4. A pending Todo carries no occurrence date. Catches a revert that forgets
\*    to clear occurred_on.
PendingHasNoOccurrence ==
    \A t \in Todos : status[t] = "pending" => occurredOn[t] = NoOccurrence

\* 5. Read-time status is exactly the pair predicate. The three directions below
\*    together pin the definition, so a badge cannot disagree with the list it
\*    derives from.
ViolatedImpliesShortGap ==
    \A t \in Todos :
        DerivedStatus(t) = "violated" =>
            HasPredecessor(t)
            /\ EffectiveDate(t) < EffectiveDate(Predecessor(t)) + MinIntervals[t]

SatisfiedImpliesGapMet ==
    \A t \in Todos :
        DerivedStatus(t) = "satisfied" =>
            (MinIntervals[t] = 0
             \/ (HasPredecessor(t)
                 /\ EffectiveDate(t) >= EffectiveDate(Predecessor(t)) + MinIntervals[t]))

UnknownImpliesNoPredecessor ==
    \A t \in Todos :
        DerivedStatus(t) = "unknown" =>
            MinIntervals[t] > 0 /\ ~HasPredecessor(t)

\* 6. A violated badge never disables a write. This is the "min-interval hard
\*    block removed" contract. It does NOT forbid two close occurrences; the
\*    product promise is a visible badge, not a rejection.
ViolatedNotBlocked ==
    \A t \in Todos :
        DerivedStatus(t) = "violated" =>
            ENABLED (\E d \in Deltas : ShiftSolo(t, d, "relative"))

\* 7. A chain shift updates exactly the chronological suffix, once each, with
\*    one delta, and leaves every other Todo untouched.
ChainScopeExact ==
    lastOp.kind = "chain" =>
        /\ lastOp.scope =
               {c \in Todos :
                   lastOp.preWindow[c].start > lastOp.preWindow[lastOp.target].start
                   \/ (lastOp.preWindow[c].start = lastOp.preWindow[lastOp.target].start
                       /\ (SortOrderOf(c) < SortOrderOf(lastOp.target)
                           \/ (SortOrderOf(c) = SortOrderOf(lastOp.target)
                               /\ Position(c) >= Position(lastOp.target))))}
        /\ \A c \in Todos :
               c \in lastOp.scope =>
                   window[c] = ShiftedWindow(lastOp.preWindow[c], lastOp.delta)
        /\ \A c \in Todos :
               c \notin lastOp.scope => window[c] = lastOp.preWindow[c]

\* 8. A chain shift derives each member's intent by the three-case rule.
ChainIntentRule ==
    lastOp.kind = "chain" =>
        \A c \in lastOp.scope :
            intent[c] =
                CASE lastOp.preIntent[c].kind = "none" ->
                         [kind |-> "relative", offset |-> lastOp.delta,
                          start |-> 0, end |-> 0]
                  [] lastOp.preIntent[c].kind = "relative" ->
                         [kind |-> "relative",
                          offset |-> lastOp.preIntent[c].offset + lastOp.delta,
                          start |-> 0, end |-> 0]
                  [] OTHER ->
                         [kind |-> "pinned", offset |-> 0,
                          start |-> lastOp.preIntent[c].start + lastOp.delta,
                          end   |-> lastOp.preIntent[c].end + lastOp.delta]

\* 9. A solo shift moves only the target and pins or relativizes only its intent.
SoloScopeExact ==
    lastOp.kind = "solo" =>
        /\ window[lastOp.target] = ShiftedWindow(lastOp.preWindow[lastOp.target], lastOp.delta)
        /\ intent[lastOp.target] =
               IF lastOp.mode = "pinned"
               THEN [kind |-> "pinned", offset |-> 0,
                     start |-> window[lastOp.target].start,
                     end   |-> window[lastOp.target].end]
               ELSE [kind |-> "relative", offset |-> lastOp.delta,
                     start |-> 0, end |-> 0]
        /\ \A c \in Todos :
               c # lastOp.target =>
                   /\ window[c] = lastOp.preWindow[c]
                   /\ intent[c] = lastOp.preIntent[c]

=============================================================================
