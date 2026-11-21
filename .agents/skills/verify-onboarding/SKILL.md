---
name: verify-onboarding
description: "Drive the Parentodo iOS onboarding journey on a simulator and prove it end to end: login, invite prompt, child count, child profile, Guide selection, completion, Home with Guide Todos. Use before calling an onboarding change verified, when reproducing an onboarding defect, or for /skill:verify-onboarding."
user-invocable: true
---

# Verify Parentodo onboarding

This skill drives the real app through the onboarding flow on a simulator and leaves evidence a reviewer can read. It wraps the repo's own UI harness (`ParentodoUITests`) instead of inventing a second one. Read the feature map before driving a path other than the default journey.

Scope: the onboarding flow that starts right after sign-in (`Sources/Views/Onboarding/`, `OnboardingFlowViewModel`). Login itself is exercised as the entry step. Tutorial, ATT and Home appear only as journey endpoints.

## Launch

Start from a checkout, never from a copied tree. The suite needs the Firebase emulator on the default ports, a booted simulator, and the generated Xcode project.

```bash
cd <checkout>
./.agents/skills/verify-onboarding/scripts/verify-onboarding.sh run
```

That command does the launch sequence for you. It copies the gitignored Firebase plist, runs `xcodegen`, starts an emulator suite it owns, wipes Firestore and Auth, resets the simulator Keychain, drives one journey while recording the simulator screen, captures evidence, and stops the suite it started.

Ready means all of these are true. The script starts or reuses the suite itself and refuses on the rest.

- `curl -fsS http://127.0.0.1:8080/` answers, so the suite is up on the default ports.
- The stored emulator state for this worktree reports offset 0 (see Gotchas).
- `xcrun simctl list devices available` shows the target device, or `PARENTODO_SIMULATOR_ID` names one.
- `df -g /` reports at least 8 GiB free.

An app process answering on the simulator is not ready. The onboarding screen appearing after login is.

Teardown: the script stops the suite it started. With `--keep-emulators` the suite stays up and you stop it with `./scripts/local-dev.sh --stop`. Evidence survives both.

## Doctor

Read-only, safe to run at any time, and the first thing to run when a drive fails.

```bash
./.agents/skills/verify-onboarding/scripts/verify-onboarding.sh doctor
```

Exit 0 means drivable. Exit 2 prints each refusal with its reason. The checks are tool availability, the Firebase plist and its two `project.pbxproj` Resources entries, `functions/node_modules`, emulator port ownership and offset, a live `xcodebuild` holding the derived data path, free disk, an available simulator, and the `ParentodoUITests` scheme.

## Drive

The harness is XCUITest in `parentodo-ios/ParentodoUITests`. Launch arguments come from `LoginUITestBase`.

```swift
app.launchArguments += [
  "--useEmulators",
  "--emulatorPortOffset=0",
  "--resetAuth",
  "--childBirthDate=2021/06/15",
]
```

`UITestEmulator.resetAndSeed()` runs in `setUpWithError`. It clears Auth accounts and Firestore documents over REST, creates `test@test.com` / `test1234`, and PATCHes the Guide document `guides/us_ca_kindergarten_launch` with one `pre_event_countdown` todo. That seed is why a Guide tile exists at all in a wiped emulator.

Stable handles, by screen.

| Screen | Identifiers |
|---|---|
| Invite prompt | `invite-yes-code`, `invite-no-start-fresh` |
| Invite code | `onboarding-invite-code`, `onboarding-invite-code-submit`, `onboarding-invite-code-error` |
| Child count | `onboarding-child-count-single`, `-twins`, `-two_kids`, `-more`, `onboarding-child-count-stepper`, `onboarding-parent-name`, `dual-next` |
| Child profile | `onboarding-child-name`, `onboarding-child-gender-boy`/`-girl`/`-unknown`, `onboarding-child-status-<id>`, `onboarding-child-date`, `onboarding-child-date-choose`, `onboarding-child-date-done`, `onboarding-child-profile-error`, `dual-next` |
| Guide selection | `onboarding-guide-<guideId>`, `onboarding-guide-toggle-<guideId>`, `onboarding-guide-preview-confirm`, `onboarding-guide-preview-close`, `onboarding-guide-next`, `onboarding-guides-empty`, `onboarding-guide-selection-summary` |
| Completion | `onboarding-completion-continue` |
| Tutorial and ATT | `tutorial-next`, `tutorial-start`, `att-continue` |
| Home endpoint | `tab-home`, `todo-row-<id>` |

The command for a single journey, after the launch sequence is already up. The wrapper takes the UI lock, prepares the simulator, and fails a run that executed zero tests.

```bash
~/.local/bin/buildslot scripts/build/xcodebuild-test.sh \
  -destination "platform=iOS Simulator,id=$PARENTODO_SIMULATOR_ID" \
  -derivedDataPath <checkout derived data> \
  -enableCodeCoverage NO -resultBundlePath /tmp/run.xcresult \
  -only-testing:ParentodoUITests/UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle \
  -parallel-testing-enabled NO -- CODE_SIGN_IDENTITY=-
```

Do not add `-testPlan`. The UI target is absent from `Parentodo.xctestplan`, so a plan-carrying scheme rejects a cross-target selector before it builds.

## Evidence

Default location is `/tmp/parentodo-onboarding-verify/<UTC timestamp>/`. Override with `--evidence <dir>`.

| Artifact | What it proves |
|---|---|
| `summary.txt` | verdict, test counts, simulator, commit, ports, run time |
| `test-summary.json` | `totalTestCount`, `passedTests`, `failedTests` from the xcresult |
| `xcodebuild.log` | the drive itself, including each `Test Case ... passed` line |
| `attachments/` | screenshots and the accessibility tree the harness attached |
| `firestore/family.json`, `members.json`, `todos.json`, `users.json` | the side effects: the family document, the parent member, the child member, the Guide Todos, `onboarded: true` |
| `onboarding.mp4` | the whole drive recorded from the simulator display, from app launch to the Home screen |
| `run.xcresult` | the raw bundle, re-exportable |

Proof standards.

- Exercise the user path through the UI, not a repository method. A `FamilyRepositoryIntegrationTests` pass says nothing about onboarding.
- Capture the action and the resulting state. The completion screen alone is not proof that a family exists. The Firestore dump is what proves it.
- A green exit code is not the count. Read `totalTestCount` from `test-summary.json` and require 1 or more. An `xcodebuild` that exits 0 having executed no test proves nothing.
- Screenshots come from the xcresult, so a capture you cannot name by screen is not evidence.
- The recording is the deliverable for a visual claim. A missing or 0-byte mp4 fails the verdict, so watch it, or sample frames from it, before writing "verified".
- Read the PNG yourself before writing "verified" for a visual change. The harness captures the tutorial screen by default. Capture the changed screen when your change is elsewhere.

## Cleanup

- `cleanup_emulators` stops only the suite this run started, matched by the recorded PID and repo identity. A reused suite stays up.
- Never kill by process name. If a run dies hard, `./scripts/local-dev.sh --stop` from that checkout stops the owned suite.
- Emulator data is in memory. Dump the documents before any stop that matters, and never stop a suite another session is using as evidence.
- Evidence is never deleted by cleanup. Leftover `/tmp/parentodo-onboarding-verify/*` directories are yours to prune.

## Helpers

`scripts/verify-onboarding.sh` is the only helper. Its interface.

```bash
./scripts/verify-onboarding.sh doctor
./scripts/verify-onboarding.sh run [--test <Class>/<method>] [--evidence <dir>] [--keep-emulators]
```

`--test` selects one XCUITest case inside `ParentodoUITests`, for example `UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle`. Exit codes: 0 pass, 1 the drive failed, 2 refused before driving, 3 internal error.

It reads `PARENTODO_SIMULATOR_ID` when set and otherwise takes the one simulator named `iPhone 12` (`scripts/build/ui-test-simulator.js select`). UI tests run only on iPhone 12-type or iPhone Duo simulators.

## Feature map

`features/README.md` is the index. Each feature file names the user path, the exact handles, and what observable end state proves it.

## Gotchas

- The suite must be the permissive default-port one. A config that loads `firestore.rules` denies the client-side Guide seeding and the drive fails at setup with a 403.
- Offset ports do not work for this drive. The UI runner needs 9099/8080, and the primary checkout cannot offset while another suite holds them. The script refuses instead of writing into someone else's suite.
- `xcodegen` must run after `GoogleService-Info.plist` exists. Generated in the wrong order, the app crashes in `+[FIRApp configure]` a few seconds into the run, which reads like an onboarding crash.
- `-resultBundlePath` must not exist. A leftover bundle fails the run in about 10 seconds with exit 64, before any test starts.
- `-only-testing` filters execution, not compilation. One broken unit-test file blocks this drive too.
- The child birthday comes from the launch argument `--childBirthDate=2021/06/15`, and the child profile date picker still needs `onboarding-child-date-done` confirmed before Next works.
- `dual-next` on child count is disabled until a count is chosen. `onboarding-guide-next` on Guide selection is disabled until at least one Guide is confirmed.
- The Guide preview is a gate, not a detail sheet. `onboarding-guide-preview-confirm` must be tapped before `onboarding-guide-next` accepts the selection, and `onboarding-guide-preview-close` must leave the selection unchanged.
- Do not assert on English copy. The simulator language decides the strings, and the copy lives in `Onboarding.xcstrings`.
- One `xcodebuild` per derived data path. Two runs sharing a path block on `build.db`. The doctor names the holder.
- The machine may be shared with another session. A full drive is a machine owner, so check `ps -ww -axo pid=,command= | grep '[x]codebuild'` before starting.
- `simctl io recordVideo` finalizes the mp4 only on SIGINT. The script sends SIGINT, stops the recorder on every exit path, and fails the verdict below 100 KiB. Killing the recorder with SIGTERM or SIGKILL leaves an unplayable file.
- The suite must be started by a process that keeps running, so the ownership state is written. A bare `firebase emulators:start` from a throwaway shell leaves a suite this checkout refuses to reuse.
