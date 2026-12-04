---
extends: autopilot-full
when: A Parentodo autopilot program. A lead session drives ready-for-agent issues and teammate PRs to merge-ready with this repo's lanes, train, gates, receipts, cards, and night shift.
---

# Parentodo autopilot

This file changes the bundled `autopilot-full` playbook for this repo. Copy its steps into the todolist first. Then apply each change below at the step that holds its quoted text. Issue #146 is the repo spec. This file is the adapter. Where the two disagree, #146 wins and this file is fixed.

## Changes

- **In** "A verdict covers one patch and green CI covers one head.": there is no cloud CI. A verdict covers one merge tree `T2`. A new head needs a new card.
- **Replace** "A program of more than three owners waits for the operator's go on that size, unless the operator's request already named it.": post the size to the tracking issue and proceed. The standing grant covers that call.
- **In** "Open the PR early so CI and bots run alongside the work.": there is no cloud CI. Internal lanes open one train PR when the train is gated. The card is posted when the PR is code-ready. If `train.sh` is not built, follow **Manual fallback**.
- **In** "babysits to green per `playbooks/babysit.md`": there is no cloud CI. Green means the `T2` gate stamp and no open review thread.
- **In** "Fix rounds stay on that base unless trunk conflicts, breaks CI, or lands a known concurrent change to the same files": read "breaks the gate" for "breaks CI".
- **In** "They re-run the gates, prove the load-bearing behavior live on the real surface through the driver skill, and audit the diff.": the live proof is a project verify skill or a scripted simulator drive. The full UI suite stays at the release gate.
- **In** "Green CI alone never authorizes a merge, and your clean verdict is a precondition for the operator's click, never a substitute for it.": there is no cloud CI. The precondition is the `T2` gate stamp and the card.
- **In** "Once the swarm's lanes have started, merge prep rebases onto current trunk, reports the new head, and waits for green CI.": there is no cloud CI. Re-gate the new `T2` and wait for the stamp.
- **Replace** "The owner presents the merge-ready PR to the operator with its verdict and pinned head SHA, then returns, and a fresh owner takes the next item per poteto-mode's Subagents section.": the lead posts the card to the PR and the issue. The owner or the PR's designer author merges. The lead never merges.
- **In** "Stand down at once on the operator's stop.": a stop is the HOLD order in this file.

## Precedence

Repo rules win. Read `CLAUDE.md`, `scripts/AGENTS.md`, issue #146, this file, then `autopilot-full`. Where `orchestrate` says "call no scripts, run no polling loops", this repo uses `scripts/work.sh`, `scripts/verify/run-merge-gate.sh`, and a 10-minute tick. This file wins.

## Spec delta

This file assumes the owner applies these changes to issue #146 and the plan. Until a change is applied, the #146 body wins and the affected path stays off.

- #146 non-goal 5: "poller on this laptop" becomes "poller on imac". The M4 stays the gate host. Two leads never run.
- #146 conditions 13 and 14: the preflight and the post-merge audit.
- Designer merge: `enjay99` merges own product and UI PRs. Trust paths stay owner-only.
- Labels: `agent:running`, `agent:blocked`, `owner-gate`, `merge-ready`, `HOLD`.
- `CLAUDE.md` release exception and ADR 0004 or 0005: `dev/build` moves by verified PR merges. The owner or the designer clicks.

## Program state

- Canonical and shared: one tracking issue. Its body holds the objective, the grant, the queue, the size, and the stop rules.
- Local: `~/.claude/orchestrate/parentodo-autopilot/`.
  - `notes.md` mirrors the tracking issue. The issue is canonical.
  - `decisions.tsv` is the show-me-your-work ledger. One row per decision.
  - `trail.tsv` holds agent id, kind, state, stuck-after, and last side effect. A running agent with no new side effect past its stuck-after is stuck. Replace it at once.
  - `HOLD` is a stop file. Mirror it as a `HOLD` label on the tracking issue.
- Resume: `node <plugin>/skills/poteto-mode/scripts/resume.mjs` under the repo's git common dir `pstack/resume/`. Use pause-safely and session-pickup.

## Devices

- Lane: `scripts/work.sh start <area> <what> --type <type> --base dev/build`.
- Train: `scripts/verify/train.sh start|add|gate|review|manifest|land`. Gate session: `scripts/build/gate-hold.sh start|done|abandon`. M4 quiet check: `scripts/build/gate-running.sh`.
- Gate: `scripts/verify/run-merge-gate.sh` on the M4, `scripts/verify/risk-tier.js`, and the stamp path that runner writes. For t0, t1, t2, and harness it includes the base SHA.
- Review: `scripts/review/review-receipt.sh record|verify|export|import`. The reviewer is a separate Claude Code session or a human. A Claude subagent id is refused.
- Card: `scripts/autopilot/pr-verdict.js`, or the `scripts/autopilot/preflight.sh` wrapper. The card is issue #146 criterion 10 plus `Stale:` and the designer block. If the script is missing, report `not built`.
- Audit: `scripts/autopilot/merge-guard.js` checks card expiry and audits every new first-parent commit. If it is missing, report `not built`.
- Ledger: show-me-your-work `decisions.tsv`, plus `trail.tsv`.
- Heartbeat: launchd tick on imac for the night shift. The built-in `loop` skill for an interactive session. Watch an event first. Use a time fallback.
- Stop: the `HOLD` file and label. Zero writes while set.

## Loop

1. Read the tracking issue and the local state. Reconcile them.
2. Pick the oldest `ready-for-agent` issue with a complete spec. Claim it with the marker comment, `--add-assignee @me`, and `agent:running`. Remove `ready-for-agent`.
3. Spawn one owner in its own worktree. The kickoff names the issue, the acceptance, the paths it may write, and the evidence that proves done.
4. Run one independent verifier in a separate Claude Code session on opti, or use a human. A Claude subagent id is refused. Use a subagent only for the pre-review attack. The gate runs on the M4. The verifier may be off-host, read-only, and runs the required tests and angle lanes. It records and exports the receipt.
5. The lead imports the receipt if the verifier is on another clone. Post the card to the PR and the issue. It carries the criterion 10 fields, `Stale:`, and the designer block.
6. The owner or the PR's designer author runs `preflight.sh`, then clicks "Create a merge commit". The lead never clicks and never runs `gh pr merge`.
7. Audit every new first-parent commit on `origin/dev/build`. Check that the tree equals `T2`, the second parent equals `H`, and the actor is allowed. A mismatch sets `HOLD` and reports. Do not revert.
8. Write a `decisions.tsv` row and update `trail.tsv`. Remove `agent:running`. Add `merge-ready` on success or `agent:blocked` on failure. Continue.

## Card

Use the card in issue #146 criterion 10. It carries the recommendation, `D`, `H`, `T2`, the gate grade and stamp, the independent test command and output, the independent review receipt, the angle verdicts, the live proof, the follow-ups, and the card time. Add `Stale: no` or `Stale: base moved to <sha>`, and the designer block.

```text
For the designer:
- What changes: ...
- Screens / Figma: ...
- Tested / Not covered: ...
- Safe to merge: yes | no - run the preflight before you click.
```

## Machine rules

- Every brief for a subagent opens with this line. Load `pstack:poteto-mode` first with the Skill tool. Then read the routed playbook and `.agents/playbooks/parentodo-lane.md` with the Read tool. An agent that only reads SKILL.md did not load the skill and is not gated.
- Carry the parentodo-lane **Machine rules** section in every brief. Check capacity with `hc-capacity` before a dispatch to another machine. Use no raw `xcodebuild`. Give builds and tests wide timeouts. Never use `--no-verify`.
- Push only when the lead says so.

## Rules

- No cloud CI. No GitHub Actions.
- The trust set is issue #146 criterion 2. `scripts/verify/risk-tier.js` at the base commit is the mechanism. If the two disagree, the issue wins and the tier is fixed in the same lane. The lead never edits a branch. A mixed PR stops, gets `owner-gate`, and the author splits it.
- The designer merges own product and UI PRs. New Swift files under `parentodo-ios/Parentodo/Sources/**` are allowed. A new target or top-level folder is owner-only.
- One fix round. On a second failure, post the options and move on.
- A base move expires every card. Re-gate the new `T2`. Never reuse a stamp.
- A missing device is not invented. Report `not built` and follow **Manual fallback**.
- Night shift runs on imac under launchd with a heartbeat watchdog, only after the spec delta is applied. M4 is the gate host. No reviewer or gate host means `BLOCKED`, not a silent skip.
- A lane report that claims verification ends with `Lane-Status` as its last line. A non-verified report has none.

## Manual fallback

If `train.sh`, `pr-verdict.js`, or `merge-guard.js` is not built, stop and report `not built`. Do not land locally and do not claim the autopilot path. The owner may use the current local landing under the release exception, recorded as `legacy-local`. That path is temporary and is not the target model.
