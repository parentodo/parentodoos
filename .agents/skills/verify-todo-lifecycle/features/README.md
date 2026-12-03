# Parentodo Todo lifecycle verification map

This directory is the maintained source for verifying what a parent does with a Todo after onboarding: complete it, undo it, and clear it out of the list. Read the index before driving the app, then use the matching feature file as the recipe.

## Baseline preconditions

- Launch the app with `--useEmulators`, `--emulatorPortOffset=0`, `--resetAuth` and `--childBirthDate=2021/06/15`, which `LoginUITestBase` does.
- Run the Firebase emulator suite on 9099/8080/5001, owned by this checkout (`scripts/dev/emulator-lib.sh`), with functions loaded. Completion is drained by the client-side status transition in `TodoRepositoryClientLifecycle.swift`.
- Wipe Firestore and Auth before every run. v1 onboarding creates no Todos; after it reaches Home, `UITestEmulator.seedLegacyGuideTodos()` writes one legacy Guide subscription and two pending Guide Todos.
- Sign in as `test@test.com` / `test1234`.
- Use `scripts/verify-todo-lifecycle.sh run` so launch, drive, evidence and cleanup run as one owned sequence.

## Driving conventions

- Reach Home through `completeOnboardingToHome()`. Do not re-drive onboarding steps that `verify-onboarding` already covers.
- Match accessibility identifiers, never visible copy; the copy is localized.
- Tap a row at normalized offset `(0.32, 0.05)`; the row itself is not hittable as a whole.
- Read the Firestore emulator REST API for the server state. The UI is optimistic, so it is not evidence of the write.
- One `xcodebuild` per derived data path, one drive per machine.

## Proof and skip reporting

- Capture the action and the resulting state. The undo toast is not proof; the two Todo document dumps are.
- `completed_at` must exist on a done document and must not survive the undo.
- No operation may stay `queued` after the pending document returns.
- Report an unreachable path with the attempted selector and the unmet precondition. Do not substitute a unit test for a drive.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph of user-visible behavior, then four H2 sections in this order: `Sub-features`, `How to get to it (user POV)`, `Driving it with XCUITest`, `Gotchas`. Keep implementation detail out.

## Features

- **Complete and undo a Todo** (`complete-and-undo.md`) is driven by `UserFlowUITests` for the completion half only. Undo has no XCUITest since 464e54c0 deleted the undo suite.
- **Archive and restore a Todo** (`archive-and-delete.md`) is documented only. No XCUITest covers it yet. The app has no Todo delete action.
