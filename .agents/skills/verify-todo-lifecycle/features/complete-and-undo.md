# Complete and undo a Todo

A parent opens a Todo, taps Complete, picks whether to record the day it actually happened, and sees it leave the pending list. A toast offers Undo, and Undo returns the Todo to pending.

## Sub-features

- **Expand a row** reveals the action row: Edit (custom Todos only), Archive, Complete, with a memo and interval status above it (`TodoExpansionPanelView.swift`).
- **Complete opens a date sheet** instead of writing immediately. The sheet carries the title, an `omitsDate` toggle and a graphical date picker (`TodoCompletionDateSheet.swift`, `HomeView+Notifications.swift`).
- **Save or Cancel** closes the sheet. Save writes the completion, recording the picked civil date unless the toggle is on; Cancel writes nothing.
- **Undo toast** appears after a successful completion and carries the title, Undo and Dismiss. It hides itself after 10 seconds, or 45 with VoiceOver (`HomeCompletionUndoToast.swift`, `HomeView.swift`).
- **Client transition** is a queued operation drained by `clientLifecycleMutation` in `TodoRepositoryClientLifecycle.swift`. The optimistic store flips the row first; the document follows when the drain is acknowledged (`FamilyDataStore+TodoToggle.swift`, `TodoMutationQueueRepository.swift`).

## How to get to it (user POV)

- Finish onboarding and land on the empty Home.
- Seed two legacy Guide Todos with `UITestEmulator.seedLegacyGuideTodos()`; they appear on Home through the Todo listener.
- Tap a Todo row to expand it.
- Tap Complete.
- Choose a date or switch on the no-date toggle, then Save.
- Tap Undo in the toast.

## Driving it with XCUITest

`UserFlowUITests/testSignupOnboardingThenTodoLifecycle` drives the steps up to the row leaving the list; it completes one of the two seeded legacy Guide Todos. The Undo steps below have no test since 464e54c0; they are the shape of the test to add.

Preconditions. The owned suite is up with functions loaded, onboarding has created the family, `UITestEmulator.seedLegacyGuideTodos()` has written the two Todos, Home lists them, and the Todo document reads `pending`.

- **Record the starting document.** Read `family/{familyId}/todos/{todoId}` over the emulator REST API with `Authorization: Bearer owner`. Expect `status == pending`.
- **Expand.** Tap `todo-row-<todoId>` at `(0.32, 0.05)`. `todo-complete-button` exists.
- **Complete.** Tap `todo-complete-button`. `todo-completion-date-save` exists within 10 s; capture `lifecycle-completion-date-sheet`.
- **Save.** Tap `todo-completion-date-save`. `todo-completion-undo-button` exists; capture `lifecycle-undo-toast`.
- **Row leaves the list.** `todo-row-<todoId>` no longer exists.
- **Server agrees, both ways.** Poll the document until `status == done` with a live `completed_at` and no `queued` operation in `family/{familyId}/operations`; attach it as `todo-document-done`.
- **Undo.** Tap `todo-completion-undo-button`. The row exists again.
- **Server agrees again.** Poll until `status == pending` with `completed_at` cleared, no queued operation, and capture `lifecycle-home-after-undo`.

## Gotchas

- The Complete button animates a checkmark for 500 ms before it calls `onComplete`, so a second tap inside that window is lost.
- A pending Todo completes through the sheet; a Todo already done toggles straight back with no sheet (`HomeView.completeTodo`).
- The undo toast disappears after 10 seconds. Capture it before the document poll, not after.
- Undo only works while the Todo is still `done` in the store; otherwise it just dismisses (`HomeView.undoCompletedTodo`).
- The optimistic row and the document disagree during the drain. Neither alone is the verdict; the pair is.
