--------------------------- MODULE AccountDeletion ---------------------------
\* In-app account deletion (design v3.1, /Users/jpark/design-account-deletion.md, sections 2-4 and 7),
\* transcribed from the server code at the sync commit of coverage.txt:
\*   functions/src/account-deletion.js        requestAccountDeletion, claimRecord, runClaimed, the sweeper
\*   functions/src/account-deletion-steps.js  steps 0-7 with 1b (archiveCascade) and 2b (scrubArchivedBy)
\*   functions/src/account-deletion-plan.js   planFamilyDetach
\*   functions/src/family-purge.js            purgeFamily (writeTombstone), recheckPurgedFamilies
\*   functions/src/member-cascade.js          familyPurgeDue (the S0 guard), ensureMemberArchiveCascade
\*   functions/src/member-triggers.js         the two Member triggers that start a cascade
\*   functions/src/maintenance.js             purgeExpiredDeletedFamilies (the daily purge and its re-check)
\*   functions/src/invites.js, members.js     acceptJoinFamily (the fence read), assertTransactionAuthority callers
\*   parentodo-ios/firestore.rules            validFamilyCreate's tombstone read (ForgedRecreate), the fence rules
\*
\* The model has no clock. Three things stand in for time, and SKILL.md lists them under "Limits":
\*   rec.state  "due" | "held" | "waiting" is next_attempt_at against now (the queue key and the lease);
\*   rec.fpa    "null" | "pending" | "elapsed" is final_pass_after against now;
\*   WaitCoversCascades: when final_pass_after (or the daily recheck_after) passes, every cascade that read
\*     its S0 guard before the purge has finished writing. Nothing in the code enforces this; it is the
\*     design's reason for the wait (4.1 "The window").
\* One runner per uid: a claimed record is not claimed again while its runner lives (the 540 s platform
\* timeout of both entry points is below the 10 min lease). A live runner past its lease is not modelled.
EXTENDS Naturals, FiniteSets

CONSTANTS Scenarios,            \* initial families, names from InitFam
          Deleters,             \* the uids that may call deleteAccount
          NumDbs,               \* 1 or 2 databases; the runner visits 1..NumDbs in order
          MaxFaults,            \* bound on Yield and Crash together
          MaxDeviceWrites,      \* bound on Join, DeviceRef and DeviceUserDoc together
          WaitCoversCascades,   \* the timing assumption above; TRUE in every decided cfg
          WaitBeforeFlag,       \* step 5 writes final_pass_after before families[fid].purged.
                                \* TRUE is the code's order; FALSE is the old order (mutant 7).
          MarkBeforeDailyPurge  \* the daily purge writes its re-check marker once the family is eligible,
                                \* before the first delete (TRUE, the code); FALSE is the old order (mutant 14).

Uids == {"a", "b"}
Fams == {"f1", "f2"}
Dbs == 1..NumDbs
Kinds == {"op", "archivedBy", "invite"}     \* operations.actor_uid, members.archived_by, invites.created_by/used_by
Subjects == Uids \cup {"child"}
AllTriggers == Fams \X Subjects \X {"archive", "delete"}
ScenarioNames == {"sole", "shared", "former", "leftSole", "twoFams"}

ASSUME /\ Scenarios \subseteq ScenarioNames /\ Scenarios # {}
       /\ Deleters \subseteq Uids
       /\ NumDbs \in {1, 2}
       /\ MaxFaults \in Nat /\ MaxDeviceWrites \in Nat
       /\ WaitCoversCascades \in BOOLEAN /\ WaitBeforeFlag \in BOOLEAN /\ MarkBeforeDailyPurge \in BOOLEAN

\* f1 lives in the first database, f2 in the last one.
FamDb(f) == IF f = "f1" THEN 1 ELSE NumDbs

VARIABLES fam,        \* [Fams -> the family document]
          mem,        \* [Fams -> [Uids -> "none" | "linked" | "left" | "anon"]]: the uid's Member (user_id set, archived by a leave, accountDeleted)
          todo,       \* [Fams -> [Uids -> "none" | "pending" | "archived"]]: that Member's own Todos
          refs,       \* [Fams -> SUBSET (Uids \X Kinds)]: documents under the family whose fields hold a uid
          residue,    \* [Fams -> BOOLEAN]: documents under family/{f} while the family document is gone
          marker,     \* [Fams -> "none" | "pending" | "done"]: recheck_after on purgedFamilies/{f} (the daily purge's re-check)
          userDoc,    \* [Dbs -> [Uids -> BOOLEAN]]: users/{uid} and inviteLookupRateLimits/{uid}
          fence,      \* [Dbs -> [Uids -> accountDeletions/{uid}]]
          rec,        \* [Uids -> accountDeletionRequests/{uid}]
          run,        \* [Uids -> the runner holding the record's lease]
          auth,       \* [Uids -> BOOLEAN]: the Auth user exists
          trig,       \* SUBSET AllTriggers: Member triggers delivered and not yet at their S0 guard
          flight,     \* SUBSET AllTriggers: cascades that passed the guard and have not written yet
          purgedBy,   \* [Uids -> SUBSET Fams]: ghost, the families this uid's step 5 purged
          tomb,       \* [Fams -> BOOLEAN]: purgedFamilies/{f} exists (the tombstone). Never deleted.
          faults, devWrites

vars == <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, run, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

NoFam == [exists |-> FALSE, active |-> {}, archived |-> {}, deletedAt |-> FALSE, due |-> FALSE, createdBy |-> "none"]
\* A family whose last active parent left is in its 30-day wait: deleted_at set, not yet due.
Family(active, archived) ==
    [exists |-> TRUE, active |-> active, archived |-> archived, deletedAt |-> active = {}, due |-> FALSE, createdBy |-> "a"]

InitFam(s) ==
    [f \in Fams |->
        IF f = "f1" THEN
            CASE s = "sole"     -> Family({"a"}, {})
              [] s = "shared"   -> Family({"a", "b"}, {})
              [] s = "former"   -> Family({"b"}, {"a"})
              [] s = "leftSole" -> Family({}, {"a"})
              [] s = "twoFams"  -> Family({"a", "b"}, {})
        ELSE IF s = "twoFams" THEN Family({}, {"a"}) ELSE NoFam]

NoFence == [exists |-> FALSE, done |-> FALSE, fams |-> [f \in Fams |-> "none"]]
Idle == [pc |-> "idle", db |-> 1, pend |-> {}, cur |-> "none"]

Init ==
    /\ \E s \in Scenarios : fam = InitFam(s)
    /\ mem = [f \in Fams |-> [u \in Uids |->
                IF u \in fam[f].active THEN "linked" ELSE IF u \in fam[f].archived THEN "left" ELSE "none"]]
    /\ todo = [f \in Fams |-> [u \in Uids |-> IF u \in fam[f].active \cup fam[f].archived THEN "pending" ELSE "none"]]
    /\ refs = [f \in Fams |-> (fam[f].active \cup fam[f].archived) \X Kinds]
    /\ residue = [f \in Fams |-> FALSE]
    /\ marker = [f \in Fams |-> "none"]
    /\ userDoc = [d \in Dbs |-> [u \in Uids |-> TRUE]]
    /\ fence = [d \in Dbs |-> [u \in Uids |-> NoFence]]
    /\ rec = [u \in Uids |-> [state |-> "none", fpa |-> "null"]]
    /\ run = [u \in Uids |-> Idle]
    /\ auth = [u \in Uids |-> TRUE]
    /\ trig = {}
    /\ flight = {}
    /\ purgedBy = [u \in Uids |-> {}]
    /\ tomb = [f \in Fams |-> FALSE]
    /\ faults = 0
    /\ devWrites = 0

\* user_ids is modelled as active \cup archived.
Named(f, u) == fam[f].exists /\ u \in fam[f].active \cup fam[f].archived
\* familyHardDeleteEligibility (lifecycle-retention.js).
Eligible(f) == fam[f].active = {} /\ fam[f].due /\ fam[f].deletedAt
\* familyPurgeDue (member-cascade.js): the S0 guard. Missing, or scheduled_hard_delete_at <= now.
PurgeDue(f) == ~fam[f].exists \/ fam[f].due
InFlight(f) == (\E t \in flight : t[1] = f) \/ (\E u \in Uids : f \in run[u].pend)

\* purgeFamily to its end (the chunks and the deadline between them are one step here). Deleting the
\* Member documents fires onDocumentDeleted; one "delete" trigger stands for all of them.
PurgeFamily(f) ==
    /\ fam' = [fam EXCEPT ![f] = NoFam]
    /\ mem' = [mem EXCEPT ![f] = [u \in Uids |-> "none"]]
    /\ todo' = [todo EXCEPT ![f] = [u \in Uids |-> "none"]]
    /\ refs' = [refs EXCEPT ![f] = {}]
    /\ residue' = [residue EXCEPT ![f] = FALSE]
    /\ trig' = IF fam[f].exists THEN trig \cup {<<f, "child", "delete">>} ELSE trig

-----------------------------------------------------------------------------
\* The callable and the runner.

\* requestAccountDeletion: create() the record, then the fences in database order. The call may die after
\* the record and any prefix of the fences (D2); n is the number of fences it wrote. The re-auth gate, the
\* apple_revocation check and revokeRefreshTokens are not modelled (an ID token lives on for an hour anyway).
Request(u) ==
    /\ u \in Deleters
    /\ rec[u].state = "none"
    /\ rec' = [rec EXCEPT ![u] = [state |-> "due", fpa |-> "null"]]
    /\ \E n \in 0..NumDbs :
         fence' = [d \in Dbs |-> [v \in Uids |->
                     IF v = u /\ d <= n THEN [exists |-> TRUE, done |-> fence[d][v].done, fams |-> fence[d][v].fams] ELSE fence[d][v]]]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, run, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* claimRecord: one transaction, next_attempt_at <= now moves to now + LEASE_MS. The inline run of the
\* callable and a sweeper run are the same action.
Claim(u) ==
    /\ rec[u].state = "due"
    /\ run[u].pc = "idle"
    /\ rec' = [rec EXCEPT ![u].state = "held"]
    /\ run' = [run EXCEPT ![u] = [pc |-> "fence", db |-> 1, pend |-> {}, cur |-> "none"]]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* runClaimed's loop: the next database, or deleteUser after the last one.
AfterDb(u) ==
    IF run[u].db < NumDbs
    THEN [pc |-> "fence", db |-> run[u].db + 1, pend |-> {}, cur |-> "none"]
    ELSE [pc |-> "deleteAuth", db |-> run[u].db, pend |-> {}, cur |-> "none"]

\* Step 0, ensureFence, then the database_done read of runDatabaseSteps.
StepFence(u) ==
    /\ run[u].pc = "fence"
    /\ fence' = [fence EXCEPT ![run[u].db][u].exists = TRUE]
    /\ run' = [run EXCEPT ![u] = IF fence[run[u].db][u].done THEN AfterDb(u)
                                 ELSE [pc |-> "detach", db |-> run[u].db, pend |-> {}, cur |-> "none"]]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 1, detachFamilies: one transaction per family that names the uid (planFamilyDetach decides the
\* case from who remains, and the same transaction writes families[fid] into this database's fence).
\* archived_at going from null to a value fires the archive trigger. The copy of the cases to the record
\* is audit data and is not modelled.
StepDetach(u) ==
    LET d == run[u].db
        named == {f \in Fams : FamDb(f) = d /\ Named(f, u)}
    IN  /\ run[u].pc = "detach"
        /\ \/ /\ named = {}
              /\ run' = [run EXCEPT ![u].pc = "cascadeGuard"]
              /\ UNCHANGED <<fam, mem, trig, fence>>
           \/ \E f \in named :
                LET remaining == fam[f].active \ {u}
                    kase == IF remaining = {} THEN "lastParent"
                            ELSE IF u \in fam[f].active THEN "shared" ELSE "formerMember"
                IN  /\ fam' = [fam EXCEPT ![f] =
                                 IF kase = "lastParent"
                                 THEN [exists |-> TRUE, active |-> {}, archived |-> fam[f].archived \ {u},
                                       deletedAt |-> TRUE, due |-> TRUE, createdBy |-> fam[f].createdBy]
                                 ELSE [exists |-> TRUE, active |-> remaining, archived |-> fam[f].archived \ {u},
                                       deletedAt |-> fam[f].deletedAt, due |-> fam[f].due,
                                       createdBy |-> IF fam[f].createdBy = u THEN "none" ELSE fam[f].createdBy]]
                    /\ mem' = IF kase = "lastParent" \/ mem[f][u] = "none" THEN mem ELSE [mem EXCEPT ![f][u] = "anon"]
                    /\ trig' = IF kase # "lastParent" /\ mem[f][u] = "linked" THEN trig \cup {<<f, u, "archive">>} ELSE trig
                    /\ fence' = [fence EXCEPT ![d][u].fams[f] = kase]
                    /\ UNCHANGED run
        /\ UNCHANGED <<todo, refs, residue, marker, userDoc, rec, auth, flight, purgedBy, faults, devWrites, tomb>>

\* Step 1b, archiveCascade. ensureMemberArchiveCascade reads the S0 guard and the Member, then writes
\* (createLifecycleOperation, the chunks). The read and the writes are not one transaction: another
\* deletion can purge the family between them. The operation identity (epoch, failedPermanent successors
\* and their cap) is not modelled.
EnsureTargets(u) ==
    {f \in Fams : /\ FamDb(f) = run[u].db
                  /\ fence[run[u].db][u].fams[f] \in {"shared", "formerMember"}
                  /\ ~PurgeDue(f)
                  /\ mem[f][u] = "anon"}

StepCascadeGuard(u) ==
    /\ run[u].pc = "cascadeGuard"
    /\ run' = [run EXCEPT ![u].pc = "cascadeWrite", ![u].pend = EnsureTargets(u)]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* A write under a family that is gone leaves a lifecycleOperations document with no parent.
StepCascadeWrite(u) ==
    /\ run[u].pc = "cascadeWrite"
    /\ todo' = [f \in Fams |-> IF f \in run[u].pend /\ fam[f].exists /\ todo[f][u] = "pending"
                               THEN [todo[f] EXCEPT ![u] = "archived"] ELSE todo[f]]
    /\ residue' = [f \in Fams |-> residue[f] \/ (f \in run[u].pend /\ ~fam[f].exists)]
    /\ run' = [run EXCEPT ![u].pc = "ops", ![u].pend = {}]
    /\ UNCHANGED <<fam, mem, refs, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

DropRefs(u, k, cases) ==
    [f \in Fams |-> IF FamDb(f) = run[u].db /\ fence[run[u].db][u].fams[f] \in cases THEN refs[f] \ {<<u, k>>} ELSE refs[f]]

\* Step 2, deleteOperations.
StepOps(u) ==
    /\ run[u].pc = "ops"
    /\ refs' = DropRefs(u, "op", {"shared", "formerMember"})
    /\ run' = [run EXCEPT ![u].pc = "scrub"]
    /\ UNCHANGED <<fam, mem, todo, residue, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 2b, scrubArchivedBy (in the code, not in design 3.3).
StepScrub(u) ==
    /\ run[u].pc = "scrub"
    /\ refs' = DropRefs(u, "archivedBy", {"shared", "formerMember"})
    /\ run' = [run EXCEPT ![u].pc = "invites"]
    /\ UNCHANGED <<fam, mem, todo, residue, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 3, deleteInvites, in every family of the fence. Step 4 (sharedContent, "keep") writes nothing.
StepInvites(u) ==
    /\ run[u].pc = "invites"
    /\ refs' = DropRefs(u, "invite", {"shared", "formerMember", "lastParent", "purged"})
    /\ run' = [run EXCEPT ![u].pc = "purge"]
    /\ UNCHANGED <<fam, mem, todo, residue, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 5, purgeLastParentFamilies: purgeFamily, then two separate blind writes, families[fid].purged in
\* the fence and final_pass_after in the record (StepPurgeFlag, StepPurgeWait). A family that exists and
\* is not eligible makes the step throw (family_purge_not_eligible): the record is due again after the backoff.
StepPurge(u) ==
    LET d == run[u].db
        pending == {f \in Fams : FamDb(f) = d /\ fence[d][u].fams[f] = "lastParent"}
    IN  /\ run[u].pc = "purge"
        /\ \/ /\ pending = {}
              /\ run' = [run EXCEPT ![u].pc = "userDocs"]
              /\ UNCHANGED <<fam, mem, todo, refs, residue, trig, purgedBy, rec, tomb>>
           \/ \E f \in pending :
                \/ /\ fam[f].exists /\ ~Eligible(f)
                   /\ run' = [run EXCEPT ![u] = Idle]
                   /\ rec' = [rec EXCEPT ![u].state = "due"]
                   /\ UNCHANGED <<fam, mem, todo, refs, residue, trig, purgedBy, tomb>>
                \/ /\ ~fam[f].exists \/ Eligible(f)      \* purgeFamily: the fresh eligibility read
                   /\ PurgeFamily(f)
                   /\ tomb' = [tomb EXCEPT ![f] = tomb[f] \/ fam[f].exists]   \* step 5: purgeFamily writes purgedFamilies/{f} before its first delete
                   /\ purgedBy' = [purgedBy EXCEPT ![u] = @ \cup {f}]
                   /\ run' = [run EXCEPT ![u].pc = IF WaitBeforeFlag THEN "purgeWait" ELSE "purgeFlag", ![u].cur = f]
                   /\ UNCHANGED rec
        /\ UNCHANGED <<marker, userDoc, fence, auth, flight, faults, devWrites>>

StepPurgeFlag(u) ==
    /\ run[u].pc = "purgeFlag"
    /\ fence' = [fence EXCEPT ![run[u].db][u].fams[run[u].cur] = "purged"]
    /\ run' = [run EXCEPT ![u].pc = IF WaitBeforeFlag THEN "purge" ELSE "purgeWait",
                          ![u].cur = IF WaitBeforeFlag THEN "none" ELSE run[u].cur]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

StepPurgeWait(u) ==
    /\ run[u].pc = "purgeWait"
    /\ rec' = [rec EXCEPT ![u].fpa = "pending"]
    /\ run' = [run EXCEPT ![u].pc = IF WaitBeforeFlag THEN "purgeFlag" ELSE "purge",
                          ![u].cur = IF WaitBeforeFlag THEN run[u].cur ELSE "none"]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 6, deleteUserDocuments.
StepUserDocs(u) ==
    /\ run[u].pc = "userDocs"
    /\ userDoc' = [userDoc EXCEPT ![run[u].db][u] = FALSE]
    /\ fence' = fence                                    \* V3-1: database_done is step 7's write, not step 6's
    /\ run' = [run EXCEPT ![u].pc = "final"]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, rec, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* Step 7, finalPass. While final_pass_after is in the future the runner returns inProgress and the record
\* is due at final_pass_after. A rediscovered family sends the runner back to step 1. Otherwise it runs
\* recursiveDelete on every purged path of this fence, then clears the map and sets database_done.
StepFinal(u) ==
    LET d == run[u].db
        waiting == rec[u].fpa = "pending"
        rediscovered == \E f \in Fams : FamDb(f) = d /\ Named(f, u)
        finish == ~waiting /\ ~rediscovered
        \* recursiveDelete(family/{f}) removes whatever is at the path, a family document included.
        Swept(f) == finish /\ FamDb(f) = d /\ fence[d][u].fams[f] = "purged"
    IN  /\ run[u].pc = "final"
        /\ rec' = IF waiting THEN [rec EXCEPT ![u].state = "waiting"] ELSE rec
        /\ run' = [run EXCEPT ![u] = IF waiting THEN Idle
                                     ELSE IF rediscovered THEN [pc |-> "detach", db |-> d, pend |-> {}, cur |-> "none"]
                                     ELSE AfterDb(u)]
        /\ fam' = [f \in Fams |-> IF Swept(f) THEN NoFam ELSE fam[f]]
        /\ mem' = [f \in Fams |-> IF Swept(f) THEN [v \in Uids |-> "none"] ELSE mem[f]]
        /\ todo' = [f \in Fams |-> IF Swept(f) THEN [v \in Uids |-> "none"] ELSE todo[f]]
        /\ refs' = [f \in Fams |-> IF Swept(f) THEN {} ELSE refs[f]]
        /\ residue' = [f \in Fams |-> IF Swept(f) THEN FALSE ELSE residue[f]]
        /\ fence' = IF finish THEN [fence EXCEPT ![d][u] = [exists |-> TRUE, done |-> TRUE, fams |-> [f \in Fams |-> "none"]]]
                    ELSE fence
        /\ UNCHANGED <<marker, userDoc, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* getAuth().deleteUser(uid); auth/user-not-found counts as success.
StepDeleteAuth(u) ==
    /\ run[u].pc = "deleteAuth"
    /\ auth' = [auth EXCEPT ![u] = FALSE]
    /\ run' = [run EXCEPT ![u].pc = "complete"]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, trig, flight, purgedBy, faults, devWrites, tomb>>

\* completed_at, purge_after and the sentinel next_attempt_at, one update.
StepComplete(u) ==
    /\ run[u].pc = "complete"
    /\ rec' = [rec EXCEPT ![u].state = "completed"]
    /\ run' = [run EXCEPT ![u] = Idle]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

RunnerStep(u) ==
    \/ StepFence(u) \/ StepDetach(u) \/ StepCascadeGuard(u) \/ StepCascadeWrite(u)
    \/ StepOps(u) \/ StepScrub(u) \/ StepInvites(u)
    \/ StepPurge(u) \/ StepPurgeFlag(u) \/ StepPurgeWait(u)
    \/ StepUserDocs(u) \/ StepFinal(u) \/ StepDeleteAuth(u) \/ StepComplete(u)

\* The deadline between two steps, or a step that throws: the run ends and the record is due again
\* (next_attempt_at = now, or now + backoff; the model does not tell them apart).
Yield(u) ==
    /\ run[u].pc # "idle"
    /\ faults < MaxFaults
    /\ run' = [run EXCEPT ![u] = Idle]
    /\ rec' = [rec EXCEPT ![u].state = "due"]
    /\ faults' = faults + 1
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, auth, trig, flight, purgedBy, devWrites, tomb>>

\* The process dies: nothing releases the lease.
Crash(u) ==
    /\ run[u].pc # "idle"
    /\ faults < MaxFaults
    /\ run' = [run EXCEPT ![u] = Idle]
    /\ faults' = faults + 1
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, auth, trig, flight, purgedBy, devWrites, tomb>>

LeaseExpire(u) ==
    /\ rec[u].state = "held"
    /\ run[u].pc = "idle"
    /\ rec' = [rec EXCEPT ![u].state = "due"]            \* now reaches next_attempt_at: the lease ran out
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, run, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* now reaches final_pass_after. WaitCoversCascades: by then no cascade that passed its guard before one
\* of this uid's purges is still to write.
WaitElapses(u) ==
    /\ rec[u].fpa = "pending"
    /\ WaitCoversCascades => \A f \in purgedBy[u] : ~InFlight(f)
    /\ rec' = [rec EXCEPT ![u] = [state |-> IF rec[u].state = "waiting" THEN "due" ELSE rec[u].state, fpa |-> "elapsed"]]
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, run, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

-----------------------------------------------------------------------------
\* The two Member cascades behind the triggers (cascadeMemberArchive, cascadeMemberHardDelete).

\* MemberArchivedCascade and MemberDeletedCascade, the S0 guard read: a family that is gone or due is a no-op.
TriggerGuard(t) ==
    /\ t \in trig
    /\ trig' = trig \ {t}
    /\ flight' = IF PurgeDue(t[1]) THEN flight ELSE flight \cup {t}
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, run, auth, purgedBy, faults, devWrites, tomb>>

\* The cascade's writes, some time after its guard read. The archive cascade of a parent's Member
\* archives that Member's pending Todos.
TriggerWrite(t) ==
    /\ t \in flight
    /\ flight' = flight \ {t}
    /\ todo' = IF fam[t[1]].exists /\ t[3] = "archive" /\ t[2] \in Uids /\ todo[t[1]][t[2]] = "pending"
               THEN [todo EXCEPT ![t[1]][t[2]] = "archived"] ELSE todo
    /\ residue' = [residue EXCEPT ![t[1]] = residue[t[1]] \/ ~fam[t[1]].exists]
    /\ UNCHANGED <<fam, mem, refs, marker, userDoc, fence, rec, run, auth, trig, purgedBy, faults, devWrites, tomb>>

\* The trigger is registered without retry: a failed run does nothing more.
TriggerFail(t) ==
    /\ t \in trig \cup flight
    /\ trig' = trig \ {t}
    /\ flight' = flight \ {t}
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, userDoc, fence, rec, run, auth, purgedBy, faults, devWrites, tomb>>

-----------------------------------------------------------------------------
\* Everyone else: the deleting uid's second device (its ID token lives for an hour), the other parent,
\* the daily purge.

\* acceptJoinFamily, one transaction: the fence read, the family read, the users update. A deleting uid
\* joins only after its request (SecondDeviceWrite); another parent joins at any time.
Join(v, f) ==
    /\ devWrites < MaxDeviceWrites
    /\ v \in Deleters => rec[v].state # "none"
    /\ fam[f].exists
    /\ v \notin fam[f].active
    /\ ~fam[f].deletedAt                                 \* acceptJoinFamily: family_deleted
    /\ ~fence[FamDb(f)][v].exists                        \* acceptJoinFamily: account_deletion_requested
    /\ userDoc[FamDb(f)][v]
    /\ fam' = [fam EXCEPT ![f] = [exists |-> TRUE, active |-> fam[f].active \cup {v}, archived |-> fam[f].archived \ {v},
                                  deletedAt |-> fam[f].deletedAt, due |-> fam[f].due, createdBy |-> fam[f].createdBy]]
    /\ mem' = [mem EXCEPT ![f][v] = "linked"]
    /\ refs' = [refs EXCEPT ![f] = refs[f] \cup {<<v, "invite">>}]
    /\ devWrites' = devWrites + 1
    /\ UNCHANGED <<todo, residue, marker, userDoc, fence, rec, run, auth, trig, flight, purgedBy, faults, tomb>>

\* SecondDeviceWrite into a family: an operation, an invite (createFamilyInvite) or archiveMember of a
\* child. Each checks membership in the writing transaction (assertTransactionAuthority, or isFamilyMember
\* in the Rules), not the fence: it works until the detach commits. archiveMember fires the archive trigger.
DeviceRef(u, f, k) ==
    /\ devWrites < MaxDeviceWrites
    /\ rec[u].state # "none"
    /\ fam[f].exists /\ u \in fam[f].active
    /\ ~fam[f].deletedAt                                 \* assertTransactionAuthority: family_deleted
    /\ refs' = [refs EXCEPT ![f] = refs[f] \cup {<<u, k>>}]
    /\ trig' = IF k = "archivedBy" THEN trig \cup {<<f, "child", "archive">>} ELSE trig
    /\ devWrites' = devWrites + 1
    /\ UNCHANGED <<fam, mem, todo, residue, marker, userDoc, fence, rec, run, auth, flight, purgedBy, faults, tomb>>

\* SecondDeviceWrite of users/{uid} through the Rules, or consumeInviteLookupQuota: both read the fence.
DeviceUserDoc(u, d) ==
    /\ devWrites < MaxDeviceWrites
    /\ rec[u].state # "none"
    /\ ~fence[d][u].exists                               \* Rules: !accountDeletionRequested()
    /\ userDoc' = [userDoc EXCEPT ![d][u] = TRUE]
    /\ devWrites' = devWrites + 1
    /\ UNCHANGED <<fam, mem, todo, refs, residue, marker, fence, rec, run, auth, trig, flight, purgedBy, faults, tomb>>

\* ForgedRecreate: a client commits the bootstrap batch (FamilyCreation.swift) at a chosen ID that a purge
\* deleted, through the Rules' validFamilyCreate. A former Member knows the ID. The documents under the path
\* stay where they are (residue is unchanged).
ForgedRecreate(v, f) ==
    /\ devWrites < MaxDeviceWrites
    /\ ~fam[f].exists
    /\ tomb[f] \/ marker[f] # "none" \/ (\E u \in Uids : f \in purgedBy[u])   \* f was purged
    /\ ~tomb[f]   \* Rules: validFamilyCreate, the tombstone
    /\ ~fence[FamDb(f)][v].exists                        \* Rules: !accountDeletionRequested()
    /\ userDoc[FamDb(f)][v]
    /\ \A g \in Fams : mem[g][v] # "linked"                \* users/{v}: family_id == null
    /\ fam' = [fam EXCEPT ![f] = [Family({v}, {}) EXCEPT !.createdBy = v]]
    /\ mem' = [mem EXCEPT ![f][v] = "linked"]
    /\ devWrites' = devWrites + 1
    /\ UNCHANGED <<todo, refs, residue, marker, userDoc, fence, rec, run, auth, trig, flight, purgedBy, faults, tomb>>

\* OtherParentLeave: a parent that is not deleting leaves. The last one out starts the 30-day wait.
OtherParentLeave(v, f) ==
    /\ rec[v].state = "none"
    /\ fam[f].exists /\ v \in fam[f].active
    /\ fam' = [fam EXCEPT ![f] = [exists |-> TRUE, active |-> fam[f].active \ {v}, archived |-> fam[f].archived \cup {v},
                                  deletedAt |-> fam[f].deletedAt \/ fam[f].active = {v}, due |-> fam[f].due,
                                  createdBy |-> fam[f].createdBy]]
    /\ mem' = [mem EXCEPT ![f][v] = "left"]
    /\ trig' = trig \cup {<<f, v, "archive">>}
    /\ UNCHANGED <<todo, refs, residue, marker, userDoc, fence, rec, run, auth, flight, purgedBy, faults, devWrites, tomb>>

ThirtyDaysPass(f) ==
    /\ fam[f].exists /\ fam[f].deletedAt /\ ~fam[f].due
    /\ fam' = [fam EXCEPT ![f].due = TRUE]
    /\ UNCHANGED <<mem, todo, refs, residue, marker, userDoc, fence, rec, run, auth, trig, flight, purgedBy, faults, devWrites, tomb>>

\* DailyPurge: purgeExpiredDeletedFamilies -> purgeFamily(markRecheck). The marker is (re)written and the family
\* purged in one run. With MarkBeforeDailyPurge the run can die after the marker and before the purge
\* (DailyMarkOnly); the next daily run finds the family again (it still exists and is due), marks it again and
\* purges it before its re-check runs. In the old order the run can die after the purge and before the marker.
DailyPurge(f) ==
    /\ fam[f].exists /\ Eligible(f)
    /\ PurgeFamily(f)
    /\ tomb' = [tomb EXCEPT ![f] = tomb[f] \/ fam[f].exists]   \* daily: purgeFamily(markRecheck) writes purgedFamilies/{f} before its first delete
    /\ \/ /\ marker' = [marker EXCEPT ![f] = "pending"]
          /\ UNCHANGED faults
       \/ /\ ~MarkBeforeDailyPurge /\ faults < MaxFaults     \* died between the purge and its tombstone write
          /\ faults' = faults + 1
          /\ UNCHANGED marker
    /\ UNCHANGED <<userDoc, fence, rec, run, auth, flight, purgedBy, devWrites>>

DailyMarkOnly(f) ==
    /\ MarkBeforeDailyPurge /\ faults < MaxFaults               \* died after the marker, before the first delete
    /\ fam[f].exists /\ Eligible(f)
    /\ marker' = [marker EXCEPT ![f] = "pending"]
    /\ tomb' = [tomb EXCEPT ![f] = TRUE]                \* the same merge write as the marker
    /\ faults' = faults + 1
    /\ UNCHANGED <<fam, mem, todo, refs, residue, userDoc, fence, rec, run, auth, trig, flight, purgedBy, devWrites>>

\* The daily purge's re-check one day later (D6), under the same timing assumption as the final pass.
DailyRecheck(f) ==
    /\ marker[f] = "pending"
    /\ ~fam[f].exists          \* the same daily run purges and re-marks a family that still exists before re-checks
    /\ WaitCoversCascades => ~InFlight(f)
    /\ residue' = [residue EXCEPT ![f] = FALSE]          \* recheckPurgedFamilies: recursiveDelete(family/{f})
    /\ marker' = [marker EXCEPT ![f] = "done"]
    /\ tomb' = tomb                                     \* recheck_after: FieldValue.delete(), the tombstone stays
    /\ UNCHANGED <<fam, mem, todo, refs, userDoc, fence, rec, run, auth, trig, flight, purgedBy, faults, devWrites>>

-----------------------------------------------------------------------------
Next ==
    \/ \E u \in Uids :
        \/ Request(u) \/ Claim(u) \/ RunnerStep(u) \/ Yield(u) \/ Crash(u) \/ LeaseExpire(u) \/ WaitElapses(u)
        \/ \E f \in Fams : Join(u, f) \/ OtherParentLeave(u, f) \/ ForgedRecreate(u, f) \/ (\E k \in Kinds : DeviceRef(u, f, k))
        \/ \E d \in Dbs : DeviceUserDoc(u, d)
    \/ \E t \in AllTriggers : TriggerGuard(t) \/ TriggerWrite(t) \/ TriggerFail(t)
    \/ \E f \in Fams : ThirtyDaysPass(f) \/ DailyPurge(f) \/ DailyMarkOnly(f) \/ DailyRecheck(f)

Spec == Init /\ [][Next]_vars

\* A fair sweeper: a due record is claimed, a claimed run takes its next step, a dead run's lease runs
\* out, final_pass_after arrives, and a cascade that passed its guard finishes.
FairSpec ==
    /\ Spec
    /\ \A u \in Uids : WF_vars(Claim(u)) /\ WF_vars(RunnerStep(u)) /\ WF_vars(LeaseExpire(u)) /\ WF_vars(WaitElapses(u))
    /\ WF_vars(\E t \in AllTriggers : TriggerWrite(t))

-----------------------------------------------------------------------------
\* Invariants (design section 7).

Completed(u) == rec[u].state = "completed"

\* When completed, no document in any database names the uid. The record and the fences are the
\* allowed exceptions; the creator's Member id (Q3) is not a uid in this model.
CompletedLeavesNoUid ==
    \A u \in Uids : Completed(u) =>
        /\ \A f \in Fams : /\ ~Named(f, u)
                           /\ ~(fam[f].exists /\ fam[f].createdBy = u)
                           /\ mem[f][u] \notin {"linked", "left"}
                           /\ \A k \in Kinds : <<u, k>> \notin refs[f]
        /\ \A d \in Dbs : ~userDoc[d][u]

\* When completed, nothing exists under a family path this deletion purged.
NoOrphanAfterCompletion ==
    \A u \in Uids : Completed(u) => \A f \in purgedBy[u] : ~fam[f].exists /\ ~residue[f]

\* V3-1: completion means every fence is done and its family map is empty.
CompletedFencesCleared ==
    \A u \in Uids : Completed(u) =>
        \A d \in Dbs : fence[d][u].exists /\ fence[d][u].done /\ \A f \in Fams : fence[d][u].fams[f] = "none"

\* deleteUser runs only after every database is done.
AuthDeletedOnlyWhenDone ==
    \A u \in Uids : ~auth[u] => \A d \in Dbs : fence[d][u].exists /\ fence[d][u].done

\* S0b: when completed, the deleted parent's own pending Todos are archived in every family that stays
\* (a family due for purge is exempt: the guard skips it, and the purge takes the Todos).
OwnTodosArchived ==
    \A u \in Uids : Completed(u) =>
        \A f \in Fams : (fam[f].exists /\ ~fam[f].due /\ mem[f][u] = "anon") => todo[f][u] # "pending"

\* D6: after the daily purge's re-check nothing is left under the family path.
DailyRecheckLeavesNothing ==
    \A f \in Fams : marker[f] = "done" => ~residue[f]

\* r2 B3: the daily re-check sweeps only a family whose purge finished (recheckPurgedFamilies skips a family
\* document that still exists and keeps its marker; the next daily purge purges and re-marks it).
RecheckOnlyPurged ==
    [][\A f \in Fams : (marker[f] = "pending" /\ marker'[f] = "done") => ~fam[f].exists]_vars

\* r1 B2: a write under a purged family always has a cleaner: a pending daily re-check marker, or a
\* deletion that purged the family and has not completed (its final pass removes it).
ResidueHasCleaner ==
    \A f \in Fams : residue[f] => \/ marker[f] = "pending"
                                 \/ \E u \in Uids : f \in purgedBy[u] /\ ~Completed(u)

\* Effect 2 of the family ID reuse: purge leftovers are never under a live family, where a reborn family's
\* Members could read them.
ResidueOnlyWhileGone == \A f \in Fams : residue[f] => ~fam[f].exists

\* A family with another active parent is never purged.
ActiveParentFamilyNeverPurged ==
    [][\A f \in Fams : (fam[f].exists /\ ~fam'[f].exists) => fam[f].active = {}]_vars

\* Liveness: with a fair sweeper, every request completes.
EveryRequestCompletes ==
    \A u \in Uids : (rec[u].state # "none") ~> Completed(u)

-----------------------------------------------------------------------------
\* Reachability of the end states of the seed traces that functions/test/formal-account-deletion-replay
\* .integration.test.js runs through the real code. Each is listed as an invariant in its own reach-*.cfg
\* and must be VIOLATED.

\* Two parents delete at once: one is the shared case, the other purges the family.
NeverRaceEnd ==
    ~(Completed("a") /\ Completed("b") /\ ~fam["f1"].exists /\ purgedBy["a"] = {} /\ purgedBy["b"] = {"f1"})

\* A run killed once, then resumed, ends with the shared case fully cleaned.
NeverResumeEnd ==
    ~(Completed("a") /\ faults = 1 /\ fam["f1"].exists /\ mem["f1"]["a"] = "anon" /\ todo["f1"]["a"] = "archived"
      /\ refs["f1"] \cap ({"a"} \X Kinds) = {})

\* The S0 window: a cascade that passed its guard writes under the purged family during the final-pass wait.
NeverStrayWriteDuringWait ==
    ~(rec["a"].state = "waiting" /\ fence[1]["a"].fams["f1"] = "purged" /\ residue["f1"])

=============================================================================
