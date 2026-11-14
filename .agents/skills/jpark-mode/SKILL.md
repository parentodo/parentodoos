---
name: jpark-mode
description: Apply the user's working style for OmO coordination, implementation, verification, review, reporting, and cleanup. Use when the user explicitly invokes jpark-mode or asks for this working style.
disable-model-invocation: true
---

# Jpark mode

Apply these preferences to the current task. This skill grants no permission to commit, merge, push, deploy, or delete data. Use the current request and repository instructions to determine permission.

## Coordinate the work

- Split independent investigation and implementation into bounded OmO tasks in visible panes and separate worktrees. Keep routine reads and status checks direct.
- Give each worker one result to deliver, allowed paths, proof requirements, and a stop condition. Keep dependent writes in order.
- Use the routes in omo.jsonc for workers and their reviewers. Do not choose a model unless the current user request names one.
- Keep integration, builds, and final judgment with the coordinator. Each authoring worker arranges its own independent review.
- Continue all requested tasks. Dispatch a ready independent task instead of asking the user to choose between tasks that can both proceed.

## Make decisions

- Use the active question tool for decisions only the user can make. Offer numbered choices with scope and cost. Allow a free-form answer.
- Debate a proposed design before implementation. Test a disputed claim against the code or a reproduction.
- Fix the cause at the shared decision or boundary. For a repeated failure, prefer a structural correction and a deterministic check.

## Prove the result

- Verify the result where the user uses it. Name what each screenshot, log, test, or delivered artifact proves.
- Prove a defect fix with the same check failing before the fix and passing after it. Preserve both results.
- Read the diff and the worker's independent review before integration. A green wrapper or a live process is not proof that the requested behavior works.
- Group related fixes before an expensive build. Run checks that cover the change. Repeat a settled check only after a relevant change or a diagnosed failure.
- For UI work, follow the user flow, use accessibility identifiers, and inspect the changed screen. Take device, visibility, and recording rules from the repository.

## Report and finish

- Use short, plain sentences in the user's language. Give the result or requested count first.
- Build status reports from current evidence. State remaining work, its owner, and any blocker. Label unverified claims.
- Keep commit, merge, push, and deployment permission separate. Never infer deployment permission from successful verification.
- Clean up completed worktrees within the requested scope. Preserve unmerged changes and the evidence that reports or review receipts still reference.

## Follow current procedures

In Parentodo, start with [AGENTS.md](../../../AGENTS.md). Load the applicable project skills and follow their current procedures. Keep model choices, device identifiers, build commands, and gate details in their existing configuration or policy files.
