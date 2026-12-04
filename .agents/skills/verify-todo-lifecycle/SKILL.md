---
name: verify-todo-lifecycle
description: "Drive the Parentodo daily Todo loop on a simulator and prove it against the emulator's Firestore: open a seeded legacy Guide Todo, complete it, and assert the server recorded it as done. Undo has no UI test today. Use before calling Todo completion or the Home pending list verified, when reproducing a lifecycle defect, or for /skill:verify-todo-lifecycle."
user-invocable: true
---

# Verify the Todo lifecycle

The parent-facing promise this check guards has two halves. Completing a Todo records it. Undo puts it back. Only the first half has a drive today: `UserFlowUITests` completes a Todo and never taps Undo, because 464e54c0 deleted the undo suite. Report undo as not covered.

The tap sequence is not proof. Completion is a queued operation drained by the client-side status transition in `TodoRepositoryClientLifecycle.swift`, so the row can leave the list while the document never changes. The custom-Todo defect on 2026-11-07 had that shape, which is why this run reads the document, not only the screen.

Scope: Home pending list, row expansion, Complete, the completion date sheet, the server transition, the undo toast, and the return to pending. Onboarding runs only as the road to an empty Home; v1 onboarding creates no Todos, so the drive seeds a legacy Guide subscription and two Guide Todos before it completes one. Onboarding's own proof lives in `verify-onboarding`.

## Launch

Start from a checkout, never a copied tree. Emulator suite on the default ports, booted simulator, generated Xcode project.

```bash
./.agents/skills/verify-todo-lifecycle/scripts/verify-todo-lifecycle.sh run
```

That command hands the launch sequence to `verify-onboarding.sh`, which copies the gitignored Firebase plist, runs `xcodegen`, starts an emulator suite it owns, wipes Firestore and Auth, resets the simulator Keychain, records the screen, captures evidence, and stops the suite it started.

Ready means onboarding has reached an empty Home and `UITestEmulator.seedLegacyGuideTodos()` has written the subscription and two Guide Todos. v1 onboarding creates no Todos, so the drive seeds them over the emulator REST API. The drive completes the first seeded row. A process answering on the simulator is not ready.

## Doctor

Read-only. Run it first when a drive fails.

```bash
./.agents/skills/verify-todo-lifecycle/scripts/verify-todo-lifecycle.sh doctor
```

Exit 0 means drivable, exit 2 prints each refusal with its reason. The checks are the onboarding skill's: tools, the Firebase plist and its `project.pbxproj` entries, `functions/node_modules`, port ownership, a live `xcodebuild` holding the derived data path, free disk, an available simulator, and the UI scheme.

`functions/node_modules` matters more here than anywhere else. Without it the drain never runs and the Todo stays pending, which looks like a product defect.

## Drive

The harness is `parentodo-ios/ParentodoUITests/UserFlowUITests.swift`, on the same base class as the onboarding drive.

```bash
~/.local/bin/buildslot scripts/build/xcodebuild-test.sh \
  -destination "platform=iOS Simulator,id=$PARENTODO_SIMULATOR_ID" \
  -derivedDataPath <checkout derived data> \
  -enableCodeCoverage NO -resultBundlePath /tmp/run.xcresult \
  -only-testing:ParentodoUITests/UserFlowUITests/testSignupOnboardingThenTodoLifecycle \
  -parallel-testing-enabled NO -- CODE_SIGN_IDENTITY=-
```

Stable handles, in tap order.

| Step | Identifier or label |
|---|---|
| Home row | `todo-row-<todoId>`, tapped at normalized offset `(0.32, 0.05)` |
| Expand action | `todo-complete-button`, or label `Complete` |
| Completion date sheet | `todo-completion-date-sheet`, confirm with `todo-completion-date-save` or label `Save` |
| Undo toast | `todo-completion-undo-button`, or label `Undo completion`; dismiss with `todo-completion-undo-dismiss` |
| Home endpoint | `tab-home` |

The drive matches identifier or label because SwiftUI copies a container's identifier onto its children. Read the gotcha before simplifying those queries.

The test reads `family/{familyId}/todos/{todoId}` and `family/{familyId}/operations` over the Firestore emulator REST API, so the assertion is on what the drain wrote, not on the optimistic UI.

## Evidence

Default location is `/tmp/parentodo-todo-lifecycle-verify/<UTC timestamp>/`. Override with `--evidence <dir>`.

| Artifact | What it proves |
|---|---|
| `summary.txt` | verdict, test counts, simulator, commit, ports, run time |
| `test-summary.json` | `totalTestCount`, `failedTests` from the xcresult |
| `xcodebuild.log` | each `Test Case ... passed` line |
| `attachments/` | the screenshots `UserFlowUITests` captures |
| `firestore/todos.json` | the final documents, which the helper re-checks for at least one `done` Todo |
| `onboarding.mp4` | the drive from app launch to the restored row; the inherited launcher names it `onboarding.mp4` |
| `run.xcresult` | the raw bundle |

Proof standards.

- Exercise the user path, never a repository method. A `FamilyRepositoryIntegrationTests` pass says nothing about the Home screen.
- Capture the action and the resulting state. The undo toast alone is not proof that the document moved; the two document dumps are.
- A done document must carry `completed_at`. A pending document must not carry a live `completed_at`.
- No operation may stay `queued`. A queued operation after the pending document returns means the drain stalled.
- The verdict needs `totalTestCount >= 1`. An `xcodebuild` that exits 0 having run no test proves nothing.
- Read the screenshots before writing "verified" for a visual claim.

## Cleanup

`verify-onboarding.sh` stops only the suite it started. Evidence is never deleted by cleanup. `--keep-emulators` leaves the suite up; stop it with `./scripts/local-dev.sh --stop` from that checkout.

Never kill by process name. Emulator data is in memory, so the documents that matter are the dumps, not the live suite.

## Helpers

`scripts/verify-todo-lifecycle.sh` is the only helper.

```bash
./scripts/verify-todo-lifecycle.sh doctor
./scripts/verify-todo-lifecycle.sh run [--evidence <dir>] [--keep-emulators]
./scripts/verify-todo-lifecycle.sh check <evidence dir>
```

`check` re-runs only the document assertion against an existing evidence directory, so a failed verdict can be re-read without rebuilding.

Exit codes: 0 pass, 1 the drive or the document check failed, 2 refused before driving, 3 internal error.

## Feature map

`features/README.md` is the index. One file per feature names the user path, the exact handles, and what observable end state proves it.

## Feature coverage

The app's important features are split across five project-local checks. Pick by the surface that changed.

| Important feature | Check | What it proves |
|---|---|---|
| Onboarding: login, invite prompt, child profile, empty Home | `verify-onboarding` | The journey plus the family and member documents; v1 onboarding creates no Todos |
| Todo complete, Home pending list | this skill | The server records the completion (undo is not covered) |
| Custom Todo creation and delete against a deployed project | `verify-custom-todo` | Resolver receipt, pinned intent, no orphan receipt, no permission write failure |
| Notification scheduling and reschedule ordering | `formal-scheduler` | TLA+ invariants over every interleaving of the coordinator |
| Fuzzy date windows for Guide items | `formal-date-scheduler` | TLA+ bounds and precision for the resolver |

A change that touches more than one row runs more than one check. None of them substitutes for another.

## Gotchas

- A missing server write shows up as the row returning to the list, because the store reconciles from the document. The list assertion catches that defect before the document poll (2026-11-08 red run).
- The completion write is a queued operation. A row that leaves the list while the document stays `pending` is the defect this skill exists to catch, not a slow save.
- SwiftUI copies `accessibilityIdentifier` from a container onto its children. The panel's Complete and Archive buttons (and Edit on a custom Todo) all report `todo-row-<todoId>`, while the undo toast's container has carried no identifier since `ee3329b97`, so its buttons report their own `todo-completion-undo-button` and `todo-completion-undo-dismiss`. Match the label as a fallback, as `actionButton(identifier:label:)` does, and keep the simulator in English. A first drive failed on identifier-only queries for exactly this reason.
- The probe polls the emulator REST API every 250 ms behind an `XCTNSPredicateExpectation`. It exists because the server write has no event the test process can subscribe to.
- The run wipes Firestore and Auth. Never point it at `parentodo-dev` or `parentodo-prod`.
- A completed Todo leaves the Home pending list, so `todo-row-<id>` disappearing is correct behavior, not a missing row.
- `-only-testing` filters execution, not compilation. A broken unit-test file blocks this drive too.
- One `xcodebuild` per derived data path, and one drive per machine. The doctor names the holder.
- `-resultBundlePath` must not exist. A leftover bundle fails the run in about 10 seconds with exit 64.
- `simctl io recordVideo` finalizes the mp4 only on SIGINT. The inherited script sends SIGINT and fails the verdict below 100 KiB.
- A Todo created outside the run is gone after the wipe, so never assert on a document you saw only in an earlier run.
- The two Guide Todos are seeded over the REST API after onboarding. A missing row means the seed failed or the listener did not deliver it, not that the app lost the Todo.

## Coverage record

- `parentodo-ios/ParentodoUITests/UserFlowUITests.swift` drives the journey (completion only; no undo).
- `parentodo-ios/Parentodo/Sources/Views/Main/HomeView.swift` owns the completion sheet and undo toast.
- `parentodo-ios/Parentodo/Sources/Views/Main/TodoCompletionDateSheet.swift` owns the date confirm.
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift` owns the optimistic state.
- `parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift` and `TodoMutationQueueRepository.swift` own the queued write and drain.
- `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift` owns the status transition.

Sync commit: `5b683b7`. The drive that produced the green evidence ran on this branch before the merge, and the merge added no product source change. If `git log <sync>..HEAD -- <files above>` is non-empty, re-run `run` before claiming the lifecycle verified.

The check can fail. On 2026-11-08 the drain call in `TodoMutationQueueRepository.performQueuedOperation` was replaced with `return true`, and the drive failed on `A completed Todo must leave the pending list` (evidence `/tmp/parentodo-todo-lifecycle-verify/run3-red`). With the call restored the drive passed twice at the sync commit (evidence `/tmp/parentodo-todo-lifecycle-verify/run2` and `/tmp/parentodo-todo-lifecycle-verify/run4-green`).
