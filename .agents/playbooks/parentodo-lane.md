---
extends: bug-fix, feature, refactoring, multi-phase-plan
when: Any Parentodo lane task, the work an agent does in a lane worktree of this repo and hands to the lead as a lane report.
---

# Parentodo lane

This file changes the bundled poteto-mode playbooks for work in this repo. Copy the steps of your routed playbook into the todolist first. Then apply each change below at the step that holds its quoted text. The sections after the change list hold the procedure. Each change only points at a section.

`.claude/hooks/poteto-playbook-gate.sh` refuses an edit of a repo file and a `git commit` until the agent that loaded `pstack:poteto-mode` has read its routed playbook and this file with the Read tool. A context compaction voids both reads.

## Changes

- **Before** "Reproduce it yourself on the matching surface" (bug-fix): do **Lane setup**.
- **In** "Delegate implementation to a subagent using your configured bug-fix model" (bug-fix): the brief opens as **Machine rules** says and carries that section.
- **In** "Stage the commits so the failing repro lands before the fix in git history." (bug-fix): **Red first** is mandatory here. The skip clause of this step does not apply.
- **In** "When publication or deployment is part of the task" (bug-fix): a lane never deploys or publishes. Report "not deployed".
- **Before** "`how` over the affected subsystem." (feature): do **Lane setup**.
- **In** "Delegate code-writing to a subagent using your configured feature model" (feature): the brief opens as **Machine rules** says and carries that section. The **Red first** test comes before the code.
- **In** "Give every file-writing delegate its own worktree" (feature): never use the built-in worktree isolation, because it branches from `main`. Use `git worktree add` from the lane HEAD under the root from `scripts/build/build-paths.sh worktree-root`; it falls back to `~/parentodo-wt` when the Build volume is absent or not writable.
- **Replace** "Rebase into small, ordered commits." (feature): commit by logical unit and keep the commits few.
- **Before** "Pin the behavior contract first." (refactoring): do **Lane setup**.
- **In** "write a characterization test, snapshot, or equivalence harness" (refactoring): the pin is a repo test in its own commit. Show it red once against a deliberate break (**Red first**).
- **In** "Delegate the mechanical edits to a subagent using your configured refactoring model" (refactoring): the brief opens as **Machine rules** says and carries that section.
- **Replace** "Run **Opening a PR**." (bug-fix, feature, refactoring): do **Lane close**. Do not open a PR to `main`.
- **Before** "When the change is one or two files with an obvious approach, skip the plan." (multi-phase-plan): do **Lane setup**. The plan file goes under /Volumes/Build/Work/lanes.
- **In** "Explore in subagents with" (multi-phase-plan): each brief opens as **Machine rules** says and carries that section.
- **In** "Pick `playbooks/autopilot-stack.md` when a PR builds on another PR, and `playbooks/autopilot-full.md` when every PR stands alone." (multi-phase-plan): a PR id is a lane id. The sentence that says who merges names the receipt and the train (**Lane close**), not a PR to `main`.
- **Replace** "Both branch from `main`." (multi-phase-plan): Both branch from `dev/build`.
- **Replace** "Open the PR ready, never draft, per **Opening a PR**." (multi-phase-plan): do **Lane close** for that lane. Do not open a PR to `main`.
- **In** "Ten lanes on the configured `swarm workers` model at the PR head drive the real surface" (multi-phase-plan): keep the ten boxes, because check-plan.mjs needs them. The boot recipe of each lane obeys **Machine rules**. Simulator slots come from buildslot, and UI tests run once, in the release gate.
- **After** "Hand back. Post the plan path and the script's output, then stop." (multi-phase-plan): end with the **Lane report** shape.

## Lane setup

- Work in a worktree of your own under the root from `scripts/build/build-paths.sh worktree-root` (it falls back to `~/parentodo-wt` when the Build volume is absent or not writable), on a branch from `dev/build`. Never branch from `main`. Never edit the main checkout. See docs/policies/operations/worktree-rules.md.
- Run `df -h /` before a build or a test run. At 10 GB free or less, clean build output first. See docs/policies/operations/local-build-deploy.md.
- Run `node <plugin>/skills/poteto-mode/scripts/check-playbooks.mjs` from the worktree root and report each line it prints. Do not guess where an unanchored change belongs.

## Machine rules

- Every brief for a subagent or a lane opens with this line: load pstack:poteto-mode first with the Skill tool (Skill pstack:poteto-mode), then read your routed playbook and .agents/playbooks/parentodo-lane.md with the Read tool. An agent that only reads SKILL.md did not load the skill and is not gated.
- Paste this section into every such brief, after that line.
- Check capacity (hc-capacity) before a dispatch to another machine.
- While a merge gate runs on the M4 (`scripts/build/gate-running.sh` exits 0): no xcodebuild, no multi-file `node --test`, no TLC, no `npm ci`, no push. Wait and check again.
- Never run raw xcodebuild. Use the wrappers in scripts/build under buildslot. Use no simulator unless the brief names one.
- Send a heavy Node or TLC job to opti with opti-run.
- Give builds and tests wide timeouts. A slow pass is better than a load failure and a second run.
- Never use `--no-verify`. Push only when the lead says so.

## Red first

The failing test is committed and shown red before the change that makes it green. When the pre-commit hook refuses a red commit, keep red first as the run order and quote both runs in the lane report.

## Lane close

Do these in order.

1. Merge `dev/build` into the lane.
2. Run /deslop and /no-comments, then the gate tier for the diff (`scripts/verify/run-merge-gate.sh`).
3. Pre-review attack: ONE fresh opus reviewer subagent attacks the diff. Fix or answer each finding. Your own pass does not count. A docs lane that changes one or two lines skips this step.
4. Write the **Lane report**.
5. Get the APPROVE receipt. It must be an independent receipt, unless every landed path is self-eligible. This step gives only the lane's own exception. See the review receipt part of scripts/AGENTS.md, and docs/policies/operations/autopilot-train.md for the review tiers.
6. Hand the lane to the lead for a train into `dev/build`, then stop.

Do not open a PR to `main`. Do not deploy without a new order from the owner in the same session.

## Lane report

- A "Playbook:" line that names the routed playbook and this file.
- "Executed N tests" with N above 0 and the command that ran them. scripts/review/review-receipt.sh checks this.
- The tests as use cases covered and not covered.
- A "Pre-review attack" section with each finding and its fix or answer.
- The last line, exactly: `Lane-Status: DONE-VERIFIED head=<40-char sha> executed=<N>`. A round that is not verified ends with no Lane-Status line.
