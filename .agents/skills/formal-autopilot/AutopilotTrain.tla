------------------------------- MODULE AutopilotTrain -------------------------------
\* The autopilot issue loop and the merge train of
\* docs/plans/process/autopilot-merge-train-2026-12-03.md, as a bounded state machine.
\* Two issues, two lanes, two claimants and a train with two slots. A spec of the design,
\* not of the code: there are no train.sh or autopilot.js implementations yet.
EXTENDS Naturals, FiniteSets

Issues == {"i1", "i2"}
Lanes == {"l1", "l2"}
Claimants == {"c1", "c2"}
\* The design's three lane-failure causes: the lane's own gate, REQUEST_CHANGES, and a
\* bisect that names the lane. A merge conflict is the separate Return action.
Reasons == {"gate", "review", "bisect"}
Capacity == 2

\* Each lane's heads in review order: index 0 is the head at claim, each conflict return
\* moves the lane to the next head. Two versions bound the model; a third conflict cannot
\* happen, so the lane must either add cleanly or fail.
HeadsOf(l) == CASE l = "l1" -> <<"a1", "a1b">>
                  [] l = "l2" -> <<"a2", "a2b">>
LastVersion == 1
Heads == {"a1", "a1b", "a2", "a2b"}

States == {"queued", "claimed", "running", "reviewed", "train", "landed", "blocked", "done"}
Terminal == {"done", "blocked"}
Active == {"claimed", "running", "reviewed", "train"}
Phases == {"collecting", "reviewed"}

ClaimRecord == [who : Claimants, lane : Lanes, lease : {"live", "expired"}]
Slot == [issue : Issues, head : Heads]

VARIABLES
  state, claims, laneOwner, headVer, laneReceipt,
  reviewedHead, reviewedGen, generation, queueEvents, escalated,
  trainSlots, trainPhase, gateStamp, tipReceipt,
  landedHead, landedEvidence, landedStamp, landedTip, landedTree

vars == <<state, claims, laneOwner, headVer, laneReceipt,
          reviewedHead, reviewedGen, generation, queueEvents, escalated,
          trainSlots, trainPhase, gateStamp, tipReceipt,
          landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

Head(l) == HeadsOf(l)[headVer[l] + 1]
ClaimOf(i) == CHOOSE r \in claims[i]: TRUE
ClaimLane(i) == (ClaimOf(i)).lane
SingleClaim(i) == Cardinality(claims[i]) = 1
LiveClaim(i) == SingleClaim(i) /\ (ClaimOf(i)).lease = "live"
ExpiredClaim(i) == SingleClaim(i) /\ (ClaimOf(i)).lease = "expired"

SlotIssues == {s.issue : s \in trainSlots}
TreeOf(slots) == {s.head : s \in slots}
SlotOf(i) == CHOOSE s \in trainSlots: s.issue = i
SlotLane(s) == (CHOOSE r \in claims[s.issue]: TRUE).lane
InSlots(i) == i \in SlotIssues

Init ==
  /\ state = [i \in Issues |-> "queued"]
  /\ claims = [i \in Issues |-> {}]
  /\ laneOwner = [l \in Lanes |-> "none"]
  /\ headVer = [l \in Lanes |-> 0]
  /\ laneReceipt = [l \in Lanes |-> "none"]
  /\ reviewedHead = [i \in Issues |-> "none"]
  /\ reviewedGen = [i \in Issues |-> 0]
  /\ generation = [i \in Issues |-> 0]
  /\ queueEvents = [i \in Issues |-> [r \in Reasons |-> 0]]
  /\ escalated = [i \in Issues |-> FALSE]
  /\ trainSlots = {}
  /\ trainPhase = "collecting"
  /\ gateStamp = {}
  /\ tipReceipt = {}
  /\ landedHead = [i \in Issues |-> "none"]
  /\ landedEvidence = [i \in Issues |-> "none"]
  /\ landedStamp = [i \in Issues |-> {}]
  /\ landedTip = [i \in Issues |-> {}]
  /\ landedTree = [i \in Issues |-> {}]

\* A lead takes a queued issue by writing the claim marker and the running label, and
\* takes a free lane with it. Two claims for one issue would be two leads racing.
Claim(i, c, l) ==
  /\ state[i] = "queued"
  /\ claims[i] = {}
  /\ laneOwner[l] = "none"
  /\ state' = [state EXCEPT ![i] = "claimed"]
  /\ claims' = [claims EXCEPT ![i] = {[who |-> c, lane |-> l, lease |-> "live"]}]
  /\ laneOwner' = [laneOwner EXCEPT ![l] = i]
  \* A lane released by an earlier issue starts this claim unreviewed: the earlier
  \* issue's receipt belongs to that issue, not to the new one.
  /\ laneReceipt' = [laneReceipt EXCEPT ![l] = "none"]
  /\ UNCHANGED <<headVer, reviewedHead, reviewedGen, generation,
                  queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

Start(i) ==
  /\ state[i] = "claimed"
  /\ LiveClaim(i)
  /\ state' = [state EXCEPT ![i] = "running"]
  /\ UNCHANGED <<claims, laneOwner, headVer, laneReceipt, reviewedHead, reviewedGen,
                  generation, queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* The claim lease runs out while nothing has started: the label is stale, not a new claim.
Expire(i) ==
  /\ state[i] = "claimed"
  /\ LiveClaim(i)
  /\ \E r \in claims[i]:
       claims' = [claims EXCEPT ![i] = {[r EXCEPT !.lease = "expired"]}]
  /\ UNCHANGED <<state, laneOwner, headVer, laneReceipt, reviewedHead, reviewedGen,
                  generation, queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* A lead reclaims an issue whose claim expired, releasing the stale lane and taking one.
Reclaim(i, c, l) ==
  /\ state[i] = "claimed"
  /\ ExpiredClaim(i)
  /\ l = ClaimLane(i) \/ laneOwner[l] = "none"
  /\ claims' = [claims EXCEPT ![i] = {[who |-> c, lane |-> l, lease |-> "live"]}]  \* revoke, then claim
  /\ laneOwner' = [ml \in Lanes |->
       IF ml = ClaimLane(i) /\ ml /= l THEN "none"
       ELSE IF ml = l THEN i
       ELSE laneOwner[ml]]
  /\ UNCHANGED <<state, headVer, laneReceipt, reviewedHead, reviewedGen, generation,
                  queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* The lane reports DONE-VERIFIED; the independent review approves that head.
Finish(i) ==
  /\ state[i] = "running"
  /\ SingleClaim(i)
  /\ state' = [state EXCEPT ![i] = "reviewed"]
  /\ reviewedHead' = [reviewedHead EXCEPT ![i] = Head(ClaimLane(i))]
  /\ reviewedGen' = [reviewedGen EXCEPT ![i] = generation[i]]
  /\ UNCHANGED <<claims, laneOwner, headVer, laneReceipt, generation, queueEvents,
                  escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* The reviewer records the receipt for the approved head.
Record(i) ==
  /\ state[i] = "reviewed"
  /\ SingleClaim(i)
  /\ laneReceipt' = [laneReceipt EXCEPT ![ClaimLane(i)] = reviewedHead[i]]
  /\ UNCHANGED <<state, claims, laneOwner, headVer, reviewedHead, reviewedGen,
                  generation, queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* train.sh add: the lane joins the train only with a receipt for its exact current head.
Add(i) ==
  /\ state[i] = "reviewed"
  /\ SingleClaim(i)
  /\ ~InSlots(i)
  /\ Cardinality(trainSlots) < Capacity
  /\ laneReceipt[ClaimLane(i)] = Head(ClaimLane(i))
  /\ state' = [state EXCEPT ![i] = "train"]
  /\ trainSlots' = trainSlots \cup {[issue |-> i, head |-> Head(ClaimLane(i))]}
  /\ UNCHANGED <<claims, laneOwner, headVer, laneReceipt, reviewedHead, reviewedGen,
                  generation, queueEvents, escalated, trainPhase, gateStamp, tipReceipt, landedHead, landedEvidence,
                  landedStamp, landedTip, landedTree>>

\* A merge conflict sends the lane back: the train tip is merged into the lane, giving it a
\* new head, and the approval and its receipt no longer cover it.
Return(i) ==
  /\ state[i] = "reviewed"
  /\ SingleClaim(i)
  /\ headVer[ClaimLane(i)] < LastVersion
  /\ state' = [state EXCEPT ![i] = "running"]  \* send the lane back
  /\ headVer' = [headVer EXCEPT ![ClaimLane(i)] = @ + 1]
  /\ generation' = [generation EXCEPT ![i] = @ + 1]
  /\ reviewedHead' = [reviewedHead EXCEPT ![i] = "none"]
  /\ UNCHANGED <<claims, laneOwner, laneReceipt, reviewedGen, queueEvents, escalated,
                  trainSlots, trainPhase, gateStamp, tipReceipt, landedHead, landedEvidence,
                  landedStamp, landedTip, landedTree>>

\* A lane failure (self gate, REQUEST_CHANGES, bisect-named): one return to the queue per
\* reason, then ready-for-human. The count rises only on an entry into "queued".
Fail(i, r) ==
  /\ state[i] = "running"
  /\ SingleClaim(i)
  /\ state' = [state EXCEPT ![i] =
       IF queueEvents[i][r] = 0 THEN "queued" ELSE "blocked"]
  /\ claims' = [claims EXCEPT ![i] = {}]
  /\ laneOwner' = [laneOwner EXCEPT ![ClaimLane(i)] = "none"]
  /\ queueEvents' = [queueEvents EXCEPT ![i][r] =
       IF state'[i] = "queued" THEN queueEvents[i][r] + 1 ELSE queueEvents[i][r]]
  /\ UNCHANGED <<headVer, laneReceipt, reviewedHead, reviewedGen, generation,
                  escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* The batch closed, or a late add changed it: one gate run stamps the combined tree.
\* The gate does not touch the review status: a late add leaves the old tip receipt.
Gate ==
  /\ trainSlots /= {}
  /\ gateStamp' = TreeOf(trainSlots)
  /\ UNCHANGED <<state, claims, laneOwner, headVer, laneReceipt, reviewedHead,
                  reviewedGen, generation, queueEvents, escalated, trainSlots, trainPhase,
                  tipReceipt, landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* The train tip is reviewed; the receipt names that exact tree.
ReviewTrain ==
  /\ trainSlots /= {}
  /\ trainPhase' = "reviewed"
  /\ tipReceipt' = TreeOf(trainSlots)
  /\ UNCHANGED <<state, claims, laneOwner, headVer, laneReceipt, reviewedHead,
                  reviewedGen, generation, queueEvents, escalated, trainSlots, gateStamp,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* Landing needs the stamp and the tip receipt for the tree being landed, and every lane's
\* receipt was checked at add. The ghosts record what the system actually held.
Land ==
  /\ trainPhase = "reviewed"
  /\ trainSlots /= {}
  /\ gateStamp = TreeOf(trainSlots)  \* the landing tree
  /\ tipReceipt = TreeOf(trainSlots)
  /\ state' = [i \in Issues |->
       IF InSlots(i) THEN "landed" ELSE state[i]]
  /\ claims' = [i \in Issues |-> IF InSlots(i) THEN {} ELSE claims[i]]
  /\ laneOwner' = [l \in Lanes |->
       IF \E s \in trainSlots: SlotLane(s) = l THEN "none" ELSE laneOwner[l]]
  /\ landedHead' = [i \in Issues |->
       IF InSlots(i) THEN (SlotOf(i)).head ELSE landedHead[i]]
  /\ landedEvidence' = [i \in Issues |->
       IF InSlots(i) THEN laneReceipt[SlotLane(SlotOf(i))] ELSE landedEvidence[i]]
  /\ landedStamp' = [i \in Issues |->
       IF InSlots(i) THEN gateStamp ELSE landedStamp[i]]
  /\ landedTip' = [i \in Issues |->
       IF InSlots(i) THEN tipReceipt ELSE landedTip[i]]
  /\ landedTree' = [i \in Issues |->
       IF InSlots(i) THEN TreeOf(trainSlots) ELSE landedTree[i]]
  /\ trainSlots' = {}
  /\ trainPhase' = "collecting"
  /\ gateStamp' = {}
  /\ tipReceipt' = {}
  /\ UNCHANGED <<headVer, laneReceipt, reviewedHead, reviewedGen, generation,
                  queueEvents, escalated>>

Close(i) ==
  /\ state[i] = "landed"
  /\ state' = [state EXCEPT ![i] = "done"]
  /\ UNCHANGED <<claims, laneOwner, headVer, laneReceipt, reviewedHead, reviewedGen,
                  generation, queueEvents, escalated, trainSlots, trainPhase, gateStamp, tipReceipt,
                  landedHead, landedEvidence, landedStamp, landedTip, landedTree>>

\* ready-for-human: the lead comments the failure and stops touching the issue.
Escalate(i) ==
  /\ state[i] = "blocked"
  /\ ~escalated[i]
  /\ escalated' = [escalated EXCEPT ![i] = TRUE]
  /\ UNCHANGED <<state, claims, laneOwner, headVer, laneReceipt, reviewedHead,
                  reviewedGen, generation, queueEvents, trainSlots, trainPhase, gateStamp, tipReceipt, landedHead, landedEvidence,
                  landedStamp, landedTip, landedTree>>

AllResolved == \A i \in Issues: state[i] \in Terminal
Terminate == AllResolved /\ UNCHANGED vars

ClaimStep(i) == \E c \in Claimants, l \in Lanes: Claim(i, c, l)
ReclaimStep(i) == \E c \in Claimants, l \in Lanes: Reclaim(i, c, l)
FailStep(i) == \E r \in Reasons: Fail(i, r)

Next ==
  \/ \E i \in Issues: ClaimStep(i)
  \/ \E i \in Issues: Start(i)
  \/ \E i \in Issues: Expire(i)
  \/ \E i \in Issues: ReclaimStep(i)
  \/ \E i \in Issues: Finish(i)
  \/ \E i \in Issues: Record(i)
  \/ \E i \in Issues: Add(i)
  \/ \E i \in Issues: Return(i)
  \/ \E i \in Issues: FailStep(i)
  \/ Gate
  \/ ReviewTrain
  \/ Land
  \/ \E i \in Issues: Close(i)
  \/ \E i \in Issues: Escalate(i)
  \/ Terminate

\* Weak fairness on claiming is the brief's rule. Every progress step also takes weak
\* fairness, except Start: an expired lease is reclaimed and can disable Start without
\* taking it, so a lease cycle could starve a live claim under weak fairness alone, and
\* Start takes strong fairness. Finish is not starved by failures: the per-reason budget
\* blocks after a bounded number of returns, and a return is bounded by the head versions.
Fairness ==
  /\ \A i \in Issues: WF_vars(ClaimStep(i))
  /\ \A i \in Issues: WF_vars(ReclaimStep(i))
  /\ \A i \in Issues: SF_vars(Start(i))
  /\ \A i \in Issues: WF_vars(Finish(i))
  /\ \A i \in Issues: WF_vars(Record(i))
  /\ \A i \in Issues: WF_vars(Add(i))
  /\ \A i \in Issues: WF_vars(Close(i))
  /\ \A i \in Issues: WF_vars(Escalate(i))
  /\ WF_vars(Gate)
  /\ WF_vars(ReviewTrain)
  /\ WF_vars(Land)

Spec == Init /\ [][Next]_vars /\ Fairness

\* Safety: the properties a lane, the train and the queue must never break.
NoDoubleClaim ==
  \A i \in Issues: Cardinality(claims[i]) <= 1

ClaimHasLane ==
  \A i \in Issues:
    state[i] \in Active =>
      /\ claims[i] /= {}
      /\ \E r \in claims[i]: laneOwner[r.lane] = i

NoLandWithoutExactLaneReceipt ==
  \A i \in Issues:
    state[i] \in {"landed", "done"} => landedEvidence[i] = landedHead[i]

NoLandWithoutExactStamp ==
  \A i \in Issues:
    state[i] \in {"landed", "done"} => landedStamp[i] = landedTree[i]

NoLandWithoutExactTipReceipt ==
  \A i \in Issues:
    state[i] \in {"landed", "done"} => landedTip[i] = landedTree[i]

ReturnInvalidatesReview ==
  \A i \in Issues:
    state[i] \in {"reviewed", "train"} => reviewedGen[i] = generation[i]

QueuedOncePerReason ==
  \A i \in Issues, r \in Reasons: queueEvents[i][r] <= 1

\* No stranding. An issue in "train" is in the slots; a lane is held only by an active issue;
\* and a queued issue has a lane it can take.
NoStrandedInTrain ==
  /\ \A i \in Issues: state[i] = "train" => InSlots(i)
  /\ \A s \in trainSlots: state[s.issue] = "train"
NoLostLane ==
  \A l \in Lanes:
    laneOwner[l] /= "none" => state[laneOwner[l]] \in Active
QueuedHasLane ==
  \A i \in Issues:
    state[i] = "queued" =>
      \E l \in Lanes: laneOwner[l] = "none"

NotStranded ==
  /\ NoStrandedInTrain
  /\ NoLostLane
  /\ QueuedHasLane

\* Liveness. Every queued issue claims; every claimed issue resolves to landed or blocked;
\* every blocked issue is escalated to the owner.
Liveness ==
  /\ \A i \in Issues: (state[i] = "queued") ~> (state[i] /= "queued")
  /\ \A i \in Issues:
       (state[i] \in Active) ~> (state[i] \in {"landed", "done", "blocked"})
  /\ \A i \in Issues: (state[i] = "blocked") ~> escalated[i]

======================================================================================
