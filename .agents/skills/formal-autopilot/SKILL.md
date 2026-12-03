---
name: formal-autopilot
description: "Formally verify the autopilot issue loop and the merge train of docs/plans/process/autopilot-merge-train-2026-12-03.md with TLA+: no double claim, no landing without a receipt for the exact head, no landing without a gate stamp and a tip receipt for the combined tree, a returned lane's review is not reused, one queue return per failure reason, no stranding, and liveness under fairness."
---

# Formal Autopilot And Merge Train Verification

Use this skill when the autopilot loop or the merge train changes: the issue states and the claim lease, the lane review and receipt, `train.sh add`/`gate`/`land`, the train-tip receipt, the conflict return, the retry budget, or the escalation. It models the design in `docs/plans/process/autopilot-merge-train-2026-12-03.md`, not code. There is no `train.sh` or `autopilot.js` on this tree yet. When the code lands, this model is the specification it must match, and a trace export is the next step (see Modelling Boundaries).

The model is a hand-written description of the design, so on its own it proves the rules agree with each other, not that any implementation follows them. The design doc is `coverage.txt`'s covered file, so a change to it fails `FORMAL_SYNC` until the maintainer re-runs the model and moves the sync line.

## What is Modelled

Two issues (`i1`, `i2`), two lanes (`l1`, `l2`), two claimants (`c1`, `c2`), and a train with `Capacity = 2` slots. The constants live in `AutopilotTrain.tla`.

Issue states: `queued`, `claimed`, `running` (lane-running), `reviewed`, `train`, `landed`, `blocked`, `done`. Each lane has two heads: `l1` has `a1` then `a1b`, and `l2` has `a2` then `a2b`. A conflict return moves a lane to its next head, and two versions bound the model.

Actions, every interleaving:

- **Claim(i, c, l)**: a queued issue with no claim takes a free lane, writing the durable claim marker (`c`) and the running label. A lane freed by an earlier issue starts unreviewed, so Claim clears that lane's receipt. **Start(i)** begins the lane on a live claim. **Expire(i)** marks the claim lease stale while nothing started. **Reclaim(i, c, l)** replaces a stale claim, releasing its lane and taking the same or a free lane (the new lead after `AUTOPILOT_CLAIM_TTL`).
- **Finish(i)**: the reviewer approves the lane's DONE-VERIFIED head, and the approved head is recorded with the issue's generation. **Record(i)** records the receipt for that head. `Add(i)` requires the receipt to name the lane's exact current head (`laneReceipt[lane] = Head(lane)`). The brief's state set has no separate review state, so Finish is the approve outcome and `Fail(i, "review")` is the design's REQUEST_CHANGES outcome from the same point.
- **Add(i)**: `train.sh add` puts the lane's head in a free train slot. **Gate** runs the gate once and stamps the combined tree (`gateStamp := TreeOf(trainSlots)`). It does not touch the review status, so a late add leaves the old stamp. **ReviewTrain** reviews the train tip and records a receipt for the combined tree (`tipReceipt := TreeOf(trainSlots)`). **Land** requires `trainPhase = "reviewed"`, `gateStamp = TreeOf(trainSlots)`, `tipReceipt = TreeOf(trainSlots)`, and a non-empty train. It sets every slot's issue to `landed`, frees the lanes and claims, and records what the system actually held in the ghosts.
- **Return(i)**: a merge conflict sends the lane back. The train tip is merged into the lane, so `headVer` moves to the next head, `generation` rises, and the approval is invalidated. The earlier receipt stays where it is and no longer matches the head.
- **Fail(i, r)**, `r` in `{gate, review, bisect}`: the design's three lane-failure causes (the lane's own gate, REQUEST_CHANGES, and a bisect that names the lane). The first failure for a reason returns the issue to `queued`; a later failure for the same reason sets `blocked` and the issue waits for the owner. The queue-entry count rises only on an entry into `queued`. A merge conflict is not a failure here; it is the Return action.
- **Close(i)** closes a landed issue. **Escalate(i)** comments the failure on a blocked issue and stops automating it.

The train phases are `collecting` and `reviewed`. A late add can join a batch after the gate or the review, and the exact stamp and tip-receipt checks exist for that case.

The `Fairness` conjunction gives weak fairness to claiming (the brief's rule) and to every other step, except lane start. Start takes strong fairness because a lease can expire and be reclaimed while a claim waits, which disables Start without taking it, so weak fairness alone would let that cycle starve a live claim. Finish is safe under weak fairness because the per-reason budget blocks after a bounded number of failures, and the head versions bound a conflict return.

## Invariants Proven

Safety pass (`AutopilotSafety.cfg`):

1. **NoDoubleClaim**: every issue has at most one claim record. A reclaim that adds without revoking the stale claim fails it.
2. **ClaimHasLane**: an active issue has a claim, and the claim's lane is owned by that issue. A claim that takes no lane fails it.
3. **NoLandWithoutExactLaneReceipt**: a landing records a lane receipt equal to the head it lands. Recording a receipt for one head and landing another fails it. The comparison is `landedEvidence = landedHead`, the values the system actually held at landing.
4. **NoLandWithoutExactStamp**: a landing records a gate stamp equal to the combined tree. Landing on a stamp for an earlier tree fails it.
5. **NoLandWithoutExactTipReceipt**: a landing records a train-tip receipt equal to the combined tree. Landing on a receipt for an earlier tree fails it.
6. **ReturnInvalidatesReview**: while an issue is `reviewed` or `train`, the review generation equals the issue's generation. A conflict return that keeps the issue reviewed for its new head fails it.
7. **QueuedOncePerReason**: an issue enters `queued` at most once per failure reason. A second failure for the same reason that returns it to the queue fails it. This is the brief's per-reason rule. The design's claim marker keeps a single `retry=N` total, which is stricter, so an implementation that honors the design also satisfies this invariant.
8. **NotStranded**: `NoStrandedInTrain` (an issue in `train` is in a slot, and every slot's issue is in `train`), `NoLostLane` (a lane is held only by an active issue), and `QueuedHasLane` (a queued issue has a lane it can take). A landing that empties the slots but leaves an issue in `train` fails it.

Liveness pass (`AutopilotLiveness.cfg`):

- **Liveness**: every `queued` issue eventually leaves `queued`; every `claimed`, `running`, `reviewed` or `train` issue eventually reaches `landed`, `done` or `blocked`; every `blocked` issue is eventually escalated.

NoDoubleClaim, ClaimHasLane and QueuedHasLane hold by construction in the unmutated model, because every action writes the claim set as one record or none and two issues over two lanes always leave a free lane. Their mutants show the checks are not vacuous.

## How to Run

```bash
.agents/skills/formal-autopilot/check.sh                  # both passes, about 6 min on an idle M4 (safety 10 s, liveness 6 min)
.agents/skills/formal-autopilot/check.sh --cfg safety     # one pass
.agents/skills/formal-autopilot/mutations.sh              # 8 mutants, one per safety invariant, about 15 s
```

`TLC_WORKERS` caps the TLC workers of both passes and of `mutations.sh`; the default is `auto`. Each TLC run gets its own `java.io.tmpdir`.

Toolchain: Java (`$JAVA`, else `java` on PATH, else `~/.local/bin/java`, else the Homebrew openjdk@17 path) and `tla2tools.jar` (`$TLA2TOOLS`, else `~/.local/share/tla/tla2tools.jar`, else the TLA+ Toolbox copy), pinned to tla2tools 2.19 (sha256 `936a2620…0e88`) by `scripts/verify/lib/tla-toolchain.sh`. Another jar may pick other behaviours, so `check.sh` refuses it.

check.sh exit codes:

- **Exit 0**: every selected pass holds.
- **Exit 1**: a selected pass is not a clean pass: a violated invariant or property, or a TLC error. `/tmp/formal-autopilot-out/report.md` names the pass and carries the failure.
- **Exit 2**: the toolchain is missing or not the pinned jar. Report the check as blocked, and do not claim verification.

## Proving the Check Can Fail

Never edit the checked-in spec to make it fail. `mutations.sh` reads `mutations.txt`; for each block it copies this folder to a temp dir, applies one mutation to the behaviour (never to the invariant), keeps only the named invariant in the safety cfg, and runs the copy's `check.sh --cfg safety`. It requires exit 1 and TLC to name that invariant. A parse error, the wrong invariant, or an invariant with no mutant fails the proof.

| Invariant | Mutation |
|-----------|----------|
| NoDoubleClaim | a reclaim adds its claim without revoking the stale one |
| ClaimHasLane | a claim takes no lane |
| NoLandWithoutExactLaneReceipt | add accepts the lane's earlier receipt for its new head |
| NoLandWithoutExactStamp | land accepts any stamp, not one for the combined tree |
| NoLandWithoutExactTipReceipt | land accepts a tip receipt for an earlier tree |
| ReturnInvalidatesReview | a returned lane is still treated as reviewed for its new head |
| QueuedOncePerReason | a second failure for the same reason returns the issue to the queue again |
| NotStranded | landing empties the slots but leaves the issues in `train` |

## Results (2026-12-03)

- Safety: PASS, 1,139,080 distinct states (4,102,957 generated, depth 42).
- Liveness: PASS, 1,139,080 distinct states (6,834,480 states in the temporal graph; the property check took 3m47s).
- Mutants: 8 of 8, each exit 1 and naming its invariant.

Run `check.sh` and `mutations.sh` again after a design or model change, and update this list from `/tmp/formal-autopilot-out/report.md`.

## Modelling Boundaries (do not over-claim)

- The model describes the design, not code; there is no `train.sh`, `autopilot.js` or `train-manifest.js` on this tree to replay against. When they land, the next step is a trace or state-graph export and a replay test, as the other formal skills do.
- The head and tree values are abstract names (`a1`, `a1b`, sets of heads). Git objects, merges, trees, bases and `--no-ff` are not modelled; a "combined tree" is the set of slot heads.
- Two issues, two lanes, two claimants and two slots. Capacity, the retry budget and the head versions bound every behaviour, so this is bounded model checking over the design's shape, not over any deployment size.
- Time is not modelled: the 30-minute quiet window, `AUTOPILOT_CLAIM_TTL` hours and the `gate-hold` lease are abstract actions (Gate, Expire, Reclaim), not clocks.
- The GitHub surface is not modelled: comments, labels, assignees, `gh issue list` filtering, the `Area`/`Type`/`Slug`/`Acceptance` fields and the product decisions (queue order, label set, train size) are outside it. The design assumes one lead claims at a time; the model checks that a second claim is never present in one state, not that two real GitHub writers cannot race.
- The gate, receipt and hook tooling (`merge-gate.js`, `gate-stamp.js`, `review-receipt.sh`, `check-review-receipts.sh`, `pre-merge-commit`, `post-merge`) is not modelled; the model states the properties those tools must keep, not that they keep them.
- Failure attribution and bisect (`train.sh bisect`) are reduced to the `Fail` action and the per-reason budget; the prefix-branch mechanics are not modelled. Release and push are outside the model: landing is local, as the design says, and push is an owner decision.
- The design's order (gate the combined tree, then review the tip) is not enforced as a transition order. Land requires the exact stamp and the exact tip receipt for the tree it lands, so a review before a gate, or a gate after a review, cannot land an unstamped or unreviewed tree. The transition order is a process rule, not a safety rule.
- `train.sh add` refuses a lane that touches the risk-tier gate row (`scripts/`, `.githooks/`, `functions/tools/`) and lands it alone. That filter is not modelled. With two issues the mixed-train cases the model explores need two non-harness lanes, and the rule belongs to the add filter rather than to the issue state machine.
- Restart reconciliation (deriving the loop's next action from labels, markers and the train graph after a lead crash) is not modelled. Expire and Reclaim cover only the claim marker, not a resumed lane or train.
- Machine capacity, `hc-capacity`, build slots, the opti/M4 split and `opti-run` are outside the model.

## Maintenance and Updates

If the design changes:

1. Update `AutopilotTrain.tla` and the configs to the new rule.
2. Run `check.sh`, then `mutations.sh`. Add a mutant for every new invariant.
3. Move the `sync` line in `coverage.txt` to the commit that re-checks the model, and update the Results section from `report.md`.
