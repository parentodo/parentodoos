# Parentodo onboarding verification map

This directory is the maintained source for verifying the user-facing behavior of Parentodo onboarding. Read the index before driving the app, then use the matching feature file as the recipe.

## Baseline preconditions

- Launch the app in the simulator with `--useEmulators`, `--emulatorPortOffset=0`, `--resetAuth` and `--childBirthDate=2021/06/15`.
- Run the Firebase emulator suite on 9099/8080/5001, owned by this checkout (`scripts/dev/emulator-lib.sh`).
- Wipe Firestore documents and Auth accounts before every run. The suite keeps both in memory across runs.
- Reset the simulator Keychain before the run. Firebase Auth stores the session there.
- Sign in as `test@test.com` / `test1234`. `UITestEmulator.resetAndSeed()` creates that account.
- Use `scripts/verify-onboarding.sh run` so all of the above happens in one owned sequence.
- Never drive a suite this worktree does not own. Query someone else's suite read-only.

## Driving conventions

- Start every recipe from the baseline state, which the seed step creates.
- Prefer the accessibility identifiers listed in each feature file. Do not match on visible copy, because the copy is localized in `Onboarding.xcstrings`.
- Treat every identifier and flag as literal. Keep the spelling exact.
- Drive through XCUITest. The app has no debug deep links into onboarding steps.
- One `xcodebuild` per derived data path, and one drive at a time per machine.

## Proof and skip reporting

- Capture the user action and the resulting state, not only the last screen.
- UI proof is a screenshot exported from the xcresult plus the assertion that named the element.
- Onboarding proof includes the Firestore side effects: `family/{id}`, `family/{id}/members`, `family/{id}/todos`, and `users/{uid}.onboarded == true`.
- Report an unreachable path with the attempted selector and the unmet precondition.
- Do not report a skipped entry point as verified through a different path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with XCUITest` starts with `Preconditions:` and uses labeled bullets that pair each user action with an exact selector and an observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

Keep implementation details out of the map. Name only user paths, stable handles, required state, and observable proof.

## Features

- **Create a family** (`create-family.md`) covers the invite prompt, child count, child profile, completion, tutorial, and the empty Home landing.
- **Join a family** (`join-family.md`) covers the invite prompt's code path, code entry, and the invited child count state. No shipped XCUITest covers it yet.
- **Legacy Guide Todos** (`legacy-guide-todos.md`) covers seeding a legacy Guide subscription and two Guide Todos, the Home rows, completion, the one-week shift, and the relaunch copy check.
