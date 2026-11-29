--------------------------- MODULE LifecycleChunk ---------------------------
\* The end of the lifecycle chunk loop (issue #111). AccountDeletion.tla keeps step 1b (StepCascadeWrite) and the
\* trigger's writes (TriggerWrite) as single actions; this module checks what that rests on: the loops behind them
\* return. Transcribed from:
\*   functions/src/lifecycle-operations-store.js  createLifecycleOperation (the rows batch, then the create
\*                                                transaction), claimLifecycleOperationChunk, finalizeLifecycleOperation
\*   functions/src/member-cascade.js              cascadeMemberArchive, driveMemberArchiveCascade, and
\*                                                ensureMemberArchiveCascade (successors #1..#3, then "stuck")
\*   functions/src/member-triggers.js             the archived_at branch of memberUpdatedHandler: cascadeMemberArchive
\*                                                with retry 0
\*   functions/src/family-purge.js                purgeFamily: deletes the Todos, target rows and operations in any
\*                                                order (a deadline can stop it between collections); the markers
\*                                                and the family document go only in PurgeEnd. In the code the
\*                                                markers are one more collection of the listCollections loop.
\*
\* The store is modelled AS FIXED by 7e773efc and #115. 7e773efc is in dev/build at 560306d7. #115 is the uncommitted
\* diff on fix/chunk-gap-115 at ae0e9e75 (sha256 of git diff HEAD -- functions/src: 2da30f91...c666). With both, a
\* chunk that reads fewer targets than it asked for, or rows that are not the ordinals cursor, cursor + 1, ... with
\* none missing, marks the operation failedPermanent (targets_missing).
\* TargetsMissingCheck = "contiguous" is that code and every decided cfg uses it. "count" is 7e773efc alone, the code
\* in dev/build at 560306d7: a gap before the last row read is filled by the next row (#115). "none" is the code
\* before 7e773efc: a chunk that reads too few returns "running" with the cursor where it was. "zero" fails only when no target is read (a
\* mutant that the test suite does not catch, from the N2 attack).
\*
\* One family, one Member with K pending Todos, two drivers of the Member's archive cascade: "ensure" (step 1b of
\* account deletion) and "trigger" (the archive trigger). The guide upgrade's driver is not transcribed; only its stop
\* condition is (guide-upgrade-apply.js, the do-while that also stops on superseded), as the DriveStops constant.
EXTENDS Naturals, FiniteSets

CONSTANTS K,                    \* the Member's Todos 1..K, all pending at the start
          Cap,                  \* chunk capacity, floor((MAX_WRITES - 2) / 3) = 132 in the code
          MaxRetry,             \* MAX_ARCHIVE_CASCADE_RETRIES = 3: operations #0..#3
          TargetsMissingCheck,  \* "contiguous" (#115) | "count" (7e773efc) | "zero" (mutant) | "none" (before 7e773efc)
          Supersedable,         \* a writer can supersede the operation (subscriptions.js does it for guide upgrades)
          DriveStops,           \* the chunk states the drive loop stops on; member-cascade.js: completed, failedPermanent
          MaxRowLoss            \* bound on RowLost: a target row gone while the family stays. No code path does
                                \* this; ATTACK-T1 of the N2 attack did it by hand. 0 turns it off.

Drivers == {"ensure", "trigger"}
Todos == 1..K
Ords == 0..(K - 1)
Ops == 0..MaxRetry
Terminal == {"completed", "failedPermanent", "superseded"}
States == {"prepared", "running", "finalizing"} \cup Terminal

ASSUME /\ K \in Nat \ {0} /\ Cap \in Nat \ {0} /\ MaxRetry \in Nat /\ MaxRowLoss \in Nat
       /\ TargetsMissingCheck \in {"contiguous", "count", "zero", "none"}
       /\ Supersedable \in BOOLEAN
       /\ DriveStops \subseteq Terminal

VARIABLES famSt,    \* "live" | "due" (scheduled_hard_delete_at passed, the purge may run) | "gone"
          todo,     \* [Todos -> "pending" | "archived" | "none"]
          op,       \* [Ops -> lifecycleOperations/{id} of successor #i: exists, state, targetCount, cursor, targets]
          rows,     \* [Ops -> SUBSET Ords]: lifecycleOperationTargets/{id}/items, by ordinal
          marker,   \* [Ops -> SUBSET Todos]: lifecycleMarkers of the targets the operation finished
          drv,      \* [Drivers -> the call: pc, retry (the successor it is on), cand (its query), res (what it returned)]
          stalled,  \* ghost: a chunk returned "running" and did not move the cursor
          rowLoss

vars == <<famSt, todo, op, rows, marker, drv, stalled, rowLoss>>

NoOp == [ex |-> FALSE, st |-> "none", count |-> 0, cursor |-> 0, tgts |-> {}]

Init ==
    /\ famSt = "live"
    /\ todo = [t \in Todos |-> "pending"]
    /\ op = [i \in Ops |-> NoOp]
    /\ rows = [i \in Ops |-> {}]
    /\ marker = [i \in Ops |-> {}]
    /\ drv = [d \in Drivers |-> [pc |-> IF d = "ensure" THEN "guard" ELSE "cGuard", retry |-> 0, cand |-> {}, res |-> "none"]]
    /\ stalled = FALSE
    /\ rowLoss = 0

Min(a, b) == IF a < b THEN a ELSE b
\* targetRows sorts the target ids, so a target's ordinal is its rank among the operation's targets.
Rank(S, t) == Cardinality({x \in S : x < t})
\* items.orderBy("__name__").startAt(cursor).limit(n): the n lowest ordinals at or after the cursor.
Lowest(S, n) == {r \in S : Cardinality({x \in S : x < r}) < n}
\* familyPurgeDue, the S0 guard.
PurgeDue == famSt # "live"

Done(d, r) == [drv[d] EXCEPT !.pc = "done", !.res = r]
At(d, pc) == [drv[d] EXCEPT !.pc = pc]
\* ensureMemberArchiveCascade's for loop: the next successor, or "stuck" past the cap.
NextRetry(d) == IF drv[d].retry < MaxRetry THEN [drv[d] EXCEPT !.pc = "readOp", !.retry = @ + 1]
                ELSE Done(d, "stuck")
\* What the caller does with a result: ensure moves to the next successor on failedPermanent and returns anything
\* else; the trigger returns whatever it got.
Returned(d, r) == IF d = "ensure" /\ r = "failedPermanent" THEN NextRetry(d) ELSE Done(d, r)
\* ensure on an operation that exists: failedPermanent, the next successor; completed, return; else drive it.
OnExisting(d, st) == CASE st = "failedPermanent" -> NextRetry(d)
                       [] st = "completed"       -> Done(d, "completed")
                       [] OTHER                  -> At(d, "drive")
\* operation_identity_mismatch: the trigger throws; ensure catches it and re-reads the operation.
Mismatch(d) == IF d = "trigger" THEN Done(d, "threw") ELSE At(d, "reread")

Move(d, rec) == drv' = [drv EXCEPT ![d] = rec]

-----------------------------------------------------------------------------
\* The drivers.

\* ensureMemberArchiveCascade: the S0 guard and the Member read (the Member is archived here).
EnsureGuard(d) ==
    /\ d = "ensure" /\ drv[d].pc = "guard"
    /\ Move(d, IF PurgeDue THEN Done(d, "skipped") ELSE [drv[d] EXCEPT !.pc = "readOp", !.retry = 0])
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* The read of successor #retry.
ReadOp(d) ==
    /\ drv[d].pc = "readOp"
    /\ Move(d, IF op[drv[d].retry].ex THEN OnExisting(d, op[drv[d].retry].st) ELSE At(d, "cGuard"))
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* cascadeMemberArchive: its own S0 guard read.
CascadeGuard(d) ==
    /\ drv[d].pc = "cGuard"
    /\ Move(d, IF PurgeDue THEN Returned(d, "skipped") ELSE At(d, "query"))
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* queryFamilyTodos: the candidates are the Member's pending Todos.
Query(d) ==
    /\ drv[d].pc = "query"
    /\ Move(d, [drv[d] EXCEPT !.pc = "c1", !.cand = {t \in Todos : todo[t] = "pending"}])
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* createLifecycleOperation, 1: the existing operation's identity check (targetCount, manifestDigest).
CreateCheck(d) ==
    LET i == drv[d].retry IN
    /\ drv[d].pc = "c1"
    /\ Move(d, IF op[i].ex /\ op[i].tgts # drv[d].cand THEN Mismatch(d) ELSE At(d, "c2"))
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* 2: the target rows, one batch (K is far below MAX_WRITES). Under a family that is gone they are left over.
CreateRows(d) ==
    LET i == drv[d].retry IN
    /\ drv[d].pc = "c2"
    /\ rows' = [rows EXCEPT ![i] = @ \cup {r \in Ords : r < Cardinality(drv[d].cand)}]
    /\ Move(d, At(d, "c3"))
    /\ UNCHANGED <<famSt, todo, op, marker, stalled, rowLoss>>

\* 3: the create transaction. A purge between 2 and 3 leaves an operation whose targets are gone (N2).
CreateOp(d) ==
    LET i == drv[d].retry
        c == drv[d].cand
    IN  /\ drv[d].pc = "c3"
        /\ IF op[i].ex
           THEN /\ Move(d, IF op[i].tgts # c THEN Mismatch(d) ELSE At(d, "drive"))
                /\ UNCHANGED op
           ELSE /\ op' = [op EXCEPT ![i] = [ex |-> TRUE, st |-> "prepared", count |-> Cardinality(c), cursor |-> 0, tgts |-> c]]
                /\ Move(d, At(d, "drive"))
        /\ UNCHANGED <<famSt, todo, rows, marker, stalled, rowLoss>>

\* ensure's catch of operation_identity_mismatch: the operation is read again and handled as one that exists.
\* If the purge deleted it, data() is undefined and the drive throws operation_not_found.
Reread(d) ==
    LET i == drv[d].retry IN
    /\ drv[d].pc = "reread"
    /\ Move(d, IF op[i].ex THEN OnExisting(d, op[i].st) ELSE At(d, "drive"))
    /\ UNCHANGED <<famSt, todo, op, rows, marker, stalled, rowLoss>>

\* One claimLifecycleOperationChunk transaction and the drive loop's test of its result. A result the loop does not
\* stop on, from a chunk that wrote nothing, is a step that changes nothing: the loop spins.
Drive(d) ==
    LET i == drv[d].retry
        o == op[i]
        req == Min(Cap, o.count - o.cursor)
        read == Lowest({r \in rows[i] : r >= o.cursor}, req)
        n == Cardinality(read)
        missing == CASE TargetsMissingCheck = "contiguous" -> read # {r \in Ords : o.cursor <= r /\ r < o.cursor + req}
                     [] TargetsMissingCheck = "count" -> n < req
                     [] TargetsMissingCheck = "zero"  -> n = 0 /\ req > 0
                     [] OTHER                         -> FALSE
        targets == {t \in o.tgts : Rank(o.tgts, t) \in read}
        fresh == targets \ marker[i]
        next == o.cursor + n
        st == IF next >= o.count THEN "finalizing" ELSE "running"
        after(r) == IF r = "finalizing" THEN At(d, "finalize")
                    ELSE IF r \in DriveStops THEN Returned(d, r)
                    ELSE drv[d]
    IN  /\ drv[d].pc = "drive"
        /\ IF ~o.ex THEN                                   \* operation_not_found: the call throws
                  /\ Move(d, Done(d, "threw"))
                  /\ UNCHANGED <<todo, op, marker, stalled>>
           ELSE IF o.st \in Terminal THEN                  \* returned as it is, no write
                  /\ Move(d, after(o.st))
                  /\ UNCHANGED <<todo, op, marker, stalled>>
           ELSE IF missing THEN                            \* 7e773efc and #115: failedPermanent, targets_missing
                  /\ op' = [op EXCEPT ![i].st = "failedPermanent"]
                  /\ Move(d, after("failedPermanent"))
                  /\ UNCHANGED <<todo, marker, stalled>>
           ELSE
                  /\ todo' = [t \in Todos |-> IF t \in fresh /\ todo[t] = "pending" THEN "archived" ELSE todo[t]]
                  /\ marker' = [marker EXCEPT ![i] = @ \cup targets]
                  /\ op' = [op EXCEPT ![i].cursor = next, ![i].st = st]
                  /\ stalled' = (stalled \/ (st = "running" /\ n = 0))
                  /\ Move(d, after(st))
        /\ UNCHANGED <<famSt, rows, rowLoss>>

\* finalizeLifecycleOperation (the archive finalizer writes nothing more).
Finalize(d) ==
    LET i == drv[d].retry
        o == op[i]
    IN  /\ drv[d].pc = "finalize"
        /\ IF ~o.ex THEN /\ Move(d, Done(d, "threw")) /\ UNCHANGED op                  \* operation_not_found
           ELSE IF o.st = "completed" THEN /\ Move(d, Returned(d, "completed")) /\ UNCHANGED op
           ELSE IF o.st # "finalizing" \/ o.cursor # o.count THEN /\ Move(d, Done(d, "threw")) /\ UNCHANGED op   \* not_finalizable
           ELSE /\ op' = [op EXCEPT ![i].st = "completed"]
                /\ Move(d, Returned(d, "completed"))
        /\ UNCHANGED <<famSt, todo, rows, marker, stalled, rowLoss>>

Step(d) ==
    \/ EnsureGuard(d) \/ ReadOp(d) \/ CascadeGuard(d) \/ Query(d)
    \/ CreateCheck(d) \/ CreateRows(d) \/ CreateOp(d) \/ Reread(d) \/ Drive(d) \/ Finalize(d)

-----------------------------------------------------------------------------
\* Everyone else.

\* The family becomes due: the last parent's detach in account deletion, or the end of the 30-day wait.
BecomeDue ==
    /\ famSt = "live" /\ famSt' = "due"
    /\ UNCHANGED <<todo, op, rows, marker, drv, stalled, rowLoss>>

\* purgeFamily, one document at a time. lifecycleOperationTargets sorts before lifecycleOperations, and a deadline can
\* end a run between them, so an operation can outlive some or all of its rows. The model allows any order.
PurgeTodo(t) ==
    /\ famSt = "due" /\ todo[t] # "none"
    /\ todo' = [todo EXCEPT ![t] = "none"]
    /\ UNCHANGED <<famSt, op, rows, marker, drv, stalled, rowLoss>>

PurgeRow(i, r) ==
    /\ famSt = "due" /\ r \in rows[i]
    /\ rows' = [rows EXCEPT ![i] = @ \ {r}]
    /\ UNCHANGED <<famSt, todo, op, marker, drv, stalled, rowLoss>>

PurgeOp(i) ==
    /\ famSt = "due" /\ op[i].ex
    /\ op' = [op EXCEPT ![i] = NoOp]
    /\ UNCHANGED <<famSt, todo, rows, marker, drv, stalled, rowLoss>>

\* The rest, then the family document. Anything written after this is left over under a gone family.
PurgeEnd ==
    /\ famSt = "due" /\ famSt' = "gone"
    /\ todo' = [t \in Todos |-> "none"]
    /\ op' = [i \in Ops |-> NoOp]
    /\ rows' = [i \in Ops |-> {}]
    /\ marker' = [i \in Ops |-> {}]
    /\ UNCHANGED <<drv, stalled, rowLoss>>

\* ATTACK-T1: a target row removed while the family stays. No code path does this.
RowLost(i, r) ==
    /\ rowLoss < MaxRowLoss /\ famSt = "live" /\ r \in rows[i]
    /\ rows' = [rows EXCEPT ![i] = @ \ {r}]
    /\ rowLoss' = rowLoss + 1
    /\ UNCHANGED <<famSt, todo, op, marker, drv, stalled>>

\* subscriptions.js: unsubscribing supersedes the subscription's pending operation.
Supersede(i) ==
    /\ Supersedable /\ op[i].ex /\ op[i].st \notin Terminal
    /\ op' = [op EXCEPT ![i].st = "superseded"]
    /\ UNCHANGED <<famSt, todo, rows, marker, drv, stalled, rowLoss>>

Next ==
    \/ \E d \in Drivers : Step(d)
    \/ BecomeDue \/ PurgeEnd
    \/ \E t \in Todos : PurgeTodo(t)
    \/ \E i \in Ops : PurgeOp(i) \/ Supersede(i) \/ \E r \in Ords : PurgeRow(i, r) \/ RowLost(i, r)

Spec == Init /\ [][Next]_vars

\* Each driver keeps taking steps. The purge, the row loss and the supersede are not fair.
FairSpec == Spec /\ \A d \in Drivers : WF_vars(Step(d))

-----------------------------------------------------------------------------
\* Checks.

\* No chunk returns "running" without moving the cursor (the first step of the N2 spin, in a purged family or not).
ChunkNeverStalls == ~stalled

\* ATTACK-T1, S0b: when ensure returns in a family that stays, none of the Member's Todos is pending. Step 1b does
\* not read the returned state; only a throw (the step fails and is retried) and "stuck" (logged
\* archive_cascade_stuck) are exempt.
EnsureArchivesAll ==
    (drv["ensure"].pc = "done" /\ drv["ensure"].res \notin {"stuck", "threw"} /\ famSt = "live")
        => \A t \in Todos : todo[t] # "pending"

\* The other side of the targets_missing check: with no row lost in a family that stays, nothing makes a chunk fail,
\* so ensure ends "completed" with no Todo pending, never "stuck". A check that fails healthy chunks breaks this.
EnsureCompletes ==
    (drv["ensure"].pc = "done" /\ famSt = "live" /\ rowLoss = 0)
        => drv["ensure"].res = "completed" /\ \A t \in Todos : todo[t] # "pending"

\* Liveness: every drive returns (step 1b and the trigger end).
EveryDriveReturns == \A d \in Drivers : <>(drv[d].pc = "done")

\* Liveness: every lifecycle operation reaches an end state, or is deleted with its family.
EveryOperationEnds ==
    \A i \in Ops : (op[i].ex /\ op[i].st \notin Terminal) ~> (~op[i].ex \/ op[i].st \in Terminal)

=============================================================================
