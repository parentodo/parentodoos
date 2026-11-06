----------------------- MODULE RescheduleCoordinator -----------------------
EXTENDS Naturals, FiniteSets, Sequences

CONSTANTS Todos, MaxSlots

VARIABLE todoState,      \* [t \in Todos |-> [status: {"pending", "done", "deleted"}, track: {"track1", "track2"}, promoted: BOOLEAN]]
         scheduledNotifs,\* Set of notification records: [todoId: Todos, track: {"track1", "track2"}, alertType: {"individual", "briefing"}]
         rescheduleNeeded \* BOOLEAN: indicates whether reconcile has caught up with state changes

vars == <<todoState, scheduledNotifs, rescheduleNeeded>>

Init ==
    /\ todoState = [t \in Todos |-> [status |-> "pending", track |-> "track2", promoted |-> FALSE]]
    /\ scheduledNotifs = {}
    /\ rescheduleNeeded = TRUE

\* Notification set implied by the current todo state.
\* Mirrors notificationDescriptors(for:) + SlotAllocator.allocate within MaxSlots.
DesiredNotifs ==
    LET activeTodos == {t \in Todos : todoState[t].status = "pending"}
        indivEligible == {t \in activeTodos : todoState[t].track = "track1" \/ todoState[t].promoted}
        briefEligible == {t \in activeTodos : todoState[t].track = "track2" /\ ~todoState[t].promoted}
        indivNotifs == {[todoId |-> t, track |-> "track1", alertType |-> "individual"] : t \in indivEligible}
        briefNotifs == {[todoId |-> t, track |-> "track2", alertType |-> "briefing"] : t \in briefEligible}
    IN  indivNotifs \union briefNotifs

Promote(t) ==
    /\ todoState[t].status = "pending"
    /\ todoState[t].track = "track2"
    /\ ~todoState[t].promoted
    /\ todoState' = [todoState EXCEPT ![t].promoted = TRUE]
    /\ rescheduleNeeded' = TRUE
    /\ UNCHANGED scheduledNotifs

\* A completed reconcile: removals and additions both finish, state settles.
Reschedule ==
    /\ scheduledNotifs' = DesiredNotifs
    /\ rescheduleNeeded' = FALSE
    /\ UNCHANGED todoState

\* Reconcile that observes a session-generation change and aborts
\* (RescheduleCoordinator+Reconciliation.swift, reconcileSerially).
\*
\* Contract modelled here, in the order the code performs it:
\*   1. ALL removals complete before any addition starts
\*      (removePendingNotifications(with: plan.identifiersToRemove) precedes the add loop).
\*      => after removals, scheduledNotifs is narrowed to the desired set.
\*   2. The add loop may stop after ANY subset of additions.
\*      => additions are applied as an arbitrary subset, never all-or-nothing.
\*   3. An aborted reconcile never settles: rescheduleNeeded stays TRUE,
\*      so a later Reschedule must repair the partial state.
PartialReconcile ==
    LET desired      == DesiredNotifs
        afterRemovals == scheduledNotifs \cap desired
        pendingAdds  == desired \ scheduledNotifs
    IN  \E applied \in SUBSET pendingAdds :
        /\ scheduledNotifs' = afterRemovals \union applied
        /\ rescheduleNeeded' = TRUE
        /\ UNCHANGED todoState

CompleteTodo(t) ==
    /\ todoState[t].status = "pending"
    /\ todoState' = [todoState EXCEPT ![t].status = "done"]
    /\ rescheduleNeeded' = TRUE
    /\ UNCHANGED scheduledNotifs

DeleteTodo(t) ==
    /\ todoState[t].status \in {"pending", "done"}
    /\ todoState' = [todoState EXCEPT ![t].status = "deleted"]
    /\ rescheduleNeeded' = TRUE
    /\ UNCHANGED scheduledNotifs

DoneStep ==
    /\ \A t \in Todos : todoState[t].status \in {"done", "deleted"}
    /\ scheduledNotifs = {}
    /\ ~rescheduleNeeded
    /\ UNCHANGED vars

Next ==
    \/ \E t \in Todos : Promote(t)
    \/ \E t \in Todos : CompleteTodo(t)
    \/ \E t \in Todos : DeleteTodo(t)
    \/ Reschedule
    \/ PartialReconcile
    \/ DoneStep

-----------------------------------------------------------------------------
\* INVARIANTS

\* 1. Quiescent consistency: When reschedule has settled, no inactive todo has scheduled notifications
QuiescentInactiveConsistency ==
    (~rescheduleNeeded) =>
        (\A n \in scheduledNotifs : todoState[n.todoId].status = "pending")

\* 2. Quiescent promotion consistency: When reschedule has settled, promoted todo must have individual notification
QuiescentPromotedHasIndividual ==
    (~rescheduleNeeded) =>
        (\A t \in Todos :
            (todoState[t].status = "pending" /\ todoState[t].promoted) =>
                [todoId |-> t, track |-> "track1", alertType |-> "individual"] \in scheduledNotifs)

\* 3. Safety: Promoted Todo must NEVER have both individual and briefing notifications at any time.
\*    Checked in every reachable state, which now includes partially applied reconciles,
\*    so it pins down the "removals strictly precede additions" ordering contract.
NoDuplicatePromotedNotifications ==
    \A t \in Todos :
        ~ ( [todoId |-> t, track |-> "track1", alertType |-> "individual"] \in scheduledNotifs /\
            [todoId |-> t, track |-> "track2", alertType |-> "briefing"] \in scheduledNotifs )

\* 4. Max slots budget
MaxSlotsInvariant ==
    Cardinality(scheduledNotifs) <= MaxSlots

\* 5. Quiescent exact match: when settle is declared, the live set is exactly the desired set.
\*    An aborted reconcile deliberately leaves rescheduleNeeded TRUE with a possibly strict
\*    subset applied; that is legal ONLY while unsettled, and the next Reschedule must repair it.
\*    In this model it subsumes invariants 1 and 2; both are kept as explicit, readable claims.
QuiescentExactMatch ==
    (~rescheduleNeeded) => (scheduledNotifs = DesiredNotifs)

=============================================================================
