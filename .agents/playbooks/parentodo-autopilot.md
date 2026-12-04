---
extends: autopilot-full
when: A Parentodo autopilot program. A lead session drives ready-for-agent issues and teammate PRs to merge-ready with this repo's lanes, gates, receipts, cards, and night shift.
---

# Parentodo autopilot

This file changes the bundled `autopilot-full` playbook for this repo. Copy the steps of `autopilot-full` into the todolist first. Then apply each change below at the step that holds its quoted text. The sections after the change list hold the procedure.

## Changes

- **In** "A verdict covers one patch and green CI covers one head.": there is no cloud CI. A verdict covers one merge tree `T2`. A new head needs a new card.
- **Replace** "A program of more than three owners waits for the operator's go on that size, unless the operator's request already named it.": post the size to the tracking issue and proceed. The standing grant covers that call.
- **In** "Open the PR early so CI and bots run alongside the work.": there is no cloud CI. Internal lanes open one train PR when the train is gated. The card is posted when the PR is code-ready. If the train tool is not built, use the local train in **Manual fallback**.
- **In** "They re-run the gates, prove the load-bearing behavior live on the real surface through the driver skill, and audit the diff.": the live proof is a project verify skill or a scripted simulator drive. The full UI suite stays at the release gate.
- **In** "Green CI alone never authorizes a merge, and your clean verdict is a precondition for the operator's click, never a substitute for it.": there is no cloud CI. The precondition is the `T2` gate stamp and the card.
- **Replace** "The owner presents the merge-ready PR to the operator with its verdict and pinned head SHA, then returns, and a fresh owner takes the next item per poteto-mode's Subagents section.": the lead posts the card to the PR and the issue. The owner or the PR's designer author merges. The lead never merges.
- **In** "Stand down at once on the operator's stop.": a stop is the HOLD order in this file.

## Precedence

Repo rules win. Read `CLAUDE.md`, `scripts/AGENTS.md`, this file, then `autopilot-full`. Where `orchestrate` says "call no scripts, run no polling loops", this repo uses `scripts/work.sh`, `scripts/verify/run-merge-gate.sh`, and a 10-minute tick. This file wins.

## Program state

- Canonical and shared: one tracking issue. Its body holds the objective, the grant, the queue, the size, and the stop rules.
- Local: `~/.claude/orchestrate/parentodo-autopilot/`.
  - `notes.md` mirrors the tracking issue. The issue is canonical.
  - `decisions.tsv` is the show-me-your-work ledger. One row per decision.
  - `HOLD` is a stop file. Mirror it as a `HOLD` label on the tracking issue.
- Resume: `node <plugin>/skills/poteto-mode/scripts/resume.mjs` under the repo's git common dir `pstack/resume/`. Use pause-safely and session-pickup.

## Devices

- Lane: `scripts/work.sh start <area> <what> --type <type> --base dev/build`.
- Gate: `scripts/verify/run-merge-gate.sh`, `scripts/verify/risk-tier.js`, and a stamp under `refs/gates/<kind>/<T2>`.
- Review: `scripts/review/review-receipt.sh record|verify|export|import`. The reviewer differs from the author. A Claude subagent id is refused.
- Card: `scripts/autopilot/preflight.sh <n>` and the card below. If the script is missing, report `not built` and use the manual fallback.
- Audit: `scripts/autopilot/audit.js`. If it is missing, report `not built`.
- Ledger: show-me-your-work `decisions.tsv`.
- Heartbeat: the built-in `loop` skill. Watch an event first. Use a time fallback.
- Stop: the `HOLD` file and label. Zero writes while set.

## Loop

1. Read the tracking issue and the local state. Reconcile them.
2. Pick the oldest `ready-for-agent` issue with a complete spec. Claim it with a marker and `agent:running`.
3. Spawn one owner in its own worktree. The kickoff names the issue, the acceptance, the paths it may write, and the evidence that proves done.
4. Spawn one independent verifier on another host or model family. It runs the gate on `T2`, the required tests, and the angle lanes the changed paths require. It records the receipt.
5. Post the card to the PR and the issue. It carries the recommendation, `D`, `H`, `T2`, the gate stamp, the receipt, and the designer block.
6. The owner or the PR's designer author runs `preflight.sh`, then clicks "Create a merge commit". The lead never clicks and never runs `gh pr merge`.
7. Audit every new first-parent commit on `origin/dev/build`. Check that the tree equals `T2`, the second parent equals `H`, and the actor is allowed. A mismatch sets `HOLD` and reports. Do not revert.
8. Write a `decisions.tsv` row. Update the tracking issue. Continue.

## Card

```text
Autopilot verdict
Recommendation: MERGE-READY | BLOCKED | UNKNOWN | OWNER-GATE
Card-Id: <sha256(pr|D|H|T2|gate|receipt) first 16>
Base D / Head H / Tree T2: <sha> / <sha> / <tree>
Gate: <kind> pass <refs/gates/...>
Receipt: <sha> author=<id> reviewer=<id>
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
- Trust paths are owner-only. The list is read from the base commit. It covers `scripts/**`, `parentodo-ios/scripts/**`, `functions/tools/**`, `.claude/**`, `.agents/**`, any `AGENTS.md` or `CLAUDE.md`, root `README.md` and `GLOSSARY.md`, `.github/**`, `docs/policies/**`, `docs/adr/**`, `docs/agents/**`, every `package.json` and lockfile, `parentodo-ios/project.yml`, `Makefile`, a new top-level source folder, and a new target. A mixed PR stops, reverts the trust edit, and splits.
- The designer `enjay99` merges own product and UI PRs. New Swift files under `parentodo-ios/Parentodo/Sources/**` are allowed. A new target or top-level folder is owner-only.
- One fix round. On a second failure, post the options and move on.
- A base move expires every card. Re-gate the new `T2`. Never reuse a stamp.
- A missing device is not invented. Report `not built` and use the manual fallback.
- Night shift runs on imac under launchd with a heartbeat watchdog. M4 is not the night host. No reviewer or gate host means `BLOCKED`, not a silent skip.
- Every report ends with `Lane-Status` as its last line.

## Manual fallback

When `preflight.sh` or the card is not built, the verifier posts a lane report with the head, the gate stamp, and the receipt. The owner merges through the existing receipt and hook path. Do not claim a card exists.

When `scripts/verify/train.sh` is not built, land through the existing local train. Merge the verified lane into `dev/build` with `PARENTODO_LANDING=1`, then let `pre-merge-commit` check the stamp and the receipt. Do not open a remote PR and do not push.
