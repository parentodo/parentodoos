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
\*   functions/src/lifecycle-selection.js (resolveCustomSelection)
\*
\* Civil dates are integer day indices. A window is [start, end].
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS Todos,          \* Todo ids, the same string values as OrderedTodos
          Deltas,         \* shift sizes
          Days,           \* occurrence dates available to Complete
          MaxSteps,
          Mode,           \* "core" runs the Todo model, "selection" the resolver
          SelTodays,      \* client today anchors; day % 7 is the weekday (0=Sunday)
          SelFirstWeekdays, \* Calendar.firstWeekday, 1=Sunday..7=Saturday
          SelMonthStarts, \* first day index of the selected month
          SelMonthLengths, \* real month lengths, 28..31
          SelDays         \* day-of-month candidates for portion "date"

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
          steps,
          selInputs,   \* the client selection plus calendar inputs
          selWindow,   \* [start, end] the resolver returned
          selPrecision,\* {"day", "week", "month", "monthPortion"}
          selLast      \* [kind |-> {"none", "select"}]

vars == <<window, intent, status, occurredOn, lastOp, steps,
          selInputs, selWindow, selPrecision, selLast>>
coreVars == <<window, intent, status, occurredOn, lastOp>>
selVars == <<selInputs, selWindow, selPrecision, selLast>>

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

NoSelection == [kind |-> "today", portion |-> "all", firstWeekday |-> 1,
                today |-> 0, monthStart |-> 0, monthLength |-> 31, day |-> 1]

Init ==
    /\ window = [t \in Todos |-> InitialWindow(t)]
    /\ intent = [t \in Todos |-> NoIntent]
    /\ status = [t \in Todos |-> "pending"]
    /\ occurredOn = [t \in Todos |-> NoOccurrence]
    /\ lastOp = NoOp
    /\ steps = 0
    /\ selInputs = NoSelection
    /\ selWindow = [start |-> 0, end |-> 0]
    /\ selPrecision = "day"
    /\ selLast = [kind |-> "none"]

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
    /\ UNCHANGED selVars
    /\ steps' = steps + 1

Complete(t, occurrence) ==
    /\ status[t] = "pending"
    /\ occurrence \in Days
    /\ status' = [c \in Todos |-> IF c = t THEN "done" ELSE status[c]]
    /\ occurredOn' = [c \in Todos |-> IF c = t THEN occurrence ELSE occurredOn[c]]
    /\ lastOp' = [NoOp EXCEPT !.kind = "complete", !.target = t]
    /\ UNCHANGED <<window, intent>>
    /\ UNCHANGED selVars
    /\ steps' = steps + 1

Revert(t) ==
    /\ status[t] = "done"
    /\ status' = [c \in Todos |-> IF c = t THEN "pending" ELSE status[c]]
    /\ occurredOn' = [c \in Todos |-> IF c = t THEN NoOccurrence ELSE occurredOn[c]]
    /\ lastOp' = [NoOp EXCEPT !.kind = "revert", !.target = t]
    /\ UNCHANGED <<window, intent>>
    /\ UNCHANGED selVars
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
    /\ UNCHANGED selVars
    /\ steps' = steps + 1

\* ScheduleShiftService.shiftWithChain + planChainShiftCommit: the chronological
\* suffix moves, every member receives the documented intent derivation. Both
\* refuse a target that is not pending (target_not_pending).
ShiftChain(t, delta) ==
    LET scope == Scope(window, t)
    IN  /\ status[t] = "pending"
        /\ window' = [c \in Todos |->
                         IF c \in scope THEN ShiftedWindow(window[c], delta)
                         ELSE window[c]]
        /\ intent' = [c \in Todos |->
                         IF c \in scope THEN ChainIntent(intent[c], delta)
                         ELSE intent[c]]
        /\ lastOp' = [kind |-> "chain", target |-> t, delta |-> delta,
                      mode |-> "relative", scope |-> scope,
                      preWindow |-> window, preIntent |-> intent]
        /\ UNCHANGED <<status, occurredOn>>
        /\ UNCHANGED selVars
        /\ steps' = steps + 1

CoreNext ==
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

Select(kind, portion, firstWeekday, today, monthStart, monthLength, day) ==
    /\ selInputs' = [kind |-> kind, portion |-> portion,
                     firstWeekday |-> firstWeekday, today |-> today,
                     monthStart |-> monthStart, monthLength |-> monthLength,
                     day |-> day]
    /\ selWindow' = SelectionWindow(kind, portion, firstWeekday, today,
                                    monthStart, monthLength, day)
    /\ selPrecision' = SelectionPrecisionOf(kind, portion)
    /\ selLast' = [kind |-> "select"]
    /\ UNCHANGED coreVars
    /\ steps' = steps + 1

SelectionNext ==
    /\ steps < MaxSteps
    /\ \/ \E today \in SelTodays, fw \in SelFirstWeekdays :
              Select("today", "all", fw, today, 0, 31, 1)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays :
              Select("tomorrow", "all", fw, today, 0, 31, 1)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays :
              Select("thisWeek", "all", fw, today, 0, 31, 1)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays :
              Select("nextWeek", "all", fw, today, 0, 31, 1)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays,
              ms \in SelMonthStarts, ml \in SelMonthLengths,
              p \in MonthPortions :
              Select("month", p, fw, today, ms, ml, 1)
       \/ \E today \in SelTodays, fw \in SelFirstWeekdays,
              ms \in SelMonthStarts, ml \in SelMonthLengths, d \in SelDays :
              /\ d <= ml
              /\ Select("month", "date", fw, today, ms, ml, d)

Next == IF Mode = "selection" THEN SelectionNext ELSE CoreNext

\* ---------------------------------------------------------------------------
\* SELECTION INVARIANTS
\*
\* Each one is stated from the requirement, never through the action's own
\* helper, so a wrong action branch is visible as a violated property.

\* 12. Every resolved selection window has start <= end.
SelectionWindowWellFormed ==
    selLast.kind = "select" => selWindow.start <= selWindow.end

\* 13. Precision-kind agreement, written independently from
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

\* 14. A week selection spans exactly 7 days. Catches an off-by-one end day.
SelectionWeekLengthSeven ==
    selLast.kind = "select" /\ selInputs.kind \in {"thisWeek", "nextWeek"} =>
        selWindow.end - selWindow.start = 6

\* 15. Week normalisation: the window's week starts on firstWeekday (1..7),
\*     today falls inside it, and nextWeek is exactly 7 days later.
SelectionWeekBase ==
    IF selInputs.kind = "nextWeek" THEN selWindow.start - 7
    ELSE selWindow.start

SelectionWeekStartNormalised ==
    selLast.kind = "select" /\ selInputs.kind \in {"thisWeek", "nextWeek"} =>
        /\ 0 <= selInputs.today - SelectionWeekBase
        /\ selInputs.today - SelectionWeekBase < 7
        /\ SelectionWeekBase % 7 = (selInputs.firstWeekday - 1) % 7

\* 16. today and tomorrow resolve to that single day.
SelectionSingleDayAnchored ==
    selLast.kind = "select" =>
        CASE selInputs.kind = "today" ->
                 /\ selWindow.start = selInputs.today
                 /\ selWindow.end = selInputs.today
             [] selInputs.kind = "tomorrow" ->
                 /\ selWindow.start = selInputs.today + 1
                 /\ selWindow.end = selInputs.today + 1
             [] OTHER -> TRUE

\* 17. Month portions are day offsets from the month start: 1-10, 11-20,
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

\* 18. A month selection is expressed against a real month length.
SelectionMonthLengthRange ==
    selLast.kind = "select" /\ selInputs.kind = "month" =>
        28 <= selInputs.monthLength /\ selInputs.monthLength <= 31

=============================================================================
