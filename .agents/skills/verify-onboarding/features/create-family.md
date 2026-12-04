# Create a family from onboarding

A signed-in parent with no family starts on the invite prompt, chooses to start fresh, picks a child count, fills the child profiles, and lands on the tutorial and then Home. Onboarding ends at the last child profile: v1 has no Guide step, so a new family starts on an empty Home.

## Sub-features

- **Start fresh** from `invite-no-start-fresh`, which routes to child count (`InvitePromptView.swift:73`, `OnboardingFlowView.swift:70`).
- **Child count** cards `onboarding-child-count-<single|twins|two_kids|more>` with an `isSelected` trait, plus `onboarding-parent-name`; `dual-next` stays disabled until a count is chosen (`ChildCountView.swift:148-212`).
- **Child profile**: `onboarding-child-name`, `onboarding-child-status-<id>`, `onboarding-child-gender-<gender>`, and a date control whose default shape is the inline `onboarding-child-date` (`ChildProfileView.swift:43-86`, `ChildProfileView+Sections.swift:18-53,146-192`).
- **Profile validation** runs on `dual-next`; a failure keeps the screen and may open the date picker sheet with `onboarding-child-date-done` (`ChildProfileView+State.swift:79-100`).
- **Finish** on the last child profile: `dual-next` calls the onboarding completion; there is no Guide screen after it (`ChildProfileView.swift:80-82`, `OnboardingFlowView.swift:101-106`).
- **Write pipeline** creates the family and Members, prepares store context, and marks the user onboarded, with no Todo creation (`OnboardingFlowViewModel.swift:61-106`).
- **Completion** shows after the write returns; it auto-advances to the tutorial after about 700 ms (`OnboardingFlowView.swift:153-164`).
- **Tutorial to Home**: `tutorial-next` pages, and `tutorial-start` routes straight to Home (`TutorialView.swift:22-53,107-133`). The ATT screen was removed on 2026-11-26 (the app does no App Tracking Transparency).
- **Empty Home is the endpoint**: `home-empty-state` is the expected state, because a new family has no Todos.

## How to get to it (user POV)

- Sign in on the start and login screens.
- Tap `invite-no-start-fresh`.
- Choose a child count, then Next.
- Fill the child profile, then Next. That Next is the final onboarding action.
- Page through the tutorial and tap `tutorial-start`, which lands on Home.

## Driving it with XCUITest

Preconditions:

- The owned emulator suite on 9099/8080/5001, Firestore and Auth wiped, simulator Keychain reset, `UITestEmulator.resetAndSeed()` run so `test@test.com` exists.
- Launch args `--useEmulators --emulatorPortOffset=0 --resetAuth --childBirthDate=2021/06/15`.
- Simulator region does not affect this drive. v1 onboarding shows no Guide data, so no `-AppleLocale` launch argument is needed.

One command: `./.agents/skills/verify-onboarding/scripts/verify-onboarding.sh run`.

- **Login.** `start-next-button` -> `login-email-field` -> `login-send-link-button` -> `login-password-fallback-button` -> `login-password-field` -> `login-password-continue-button`. Proof: `invite-no-start-fresh` exists.
- **Child count.** Tap `invite-no-start-fresh`, then `onboarding-child-count-single`; `dual-next` becomes enabled; tap it.
- **Profile.** Type into `onboarding-child-name`. The birthday is **already prefilled** from `--childBirthDate`, so `onboarding-child-date` shows the date and `onboarding-child-date-done` appears only if the picker sheet opens. Tap it only when it exists. Tap `onboarding-child-gender-boy`, then `dual-next`.
- **Submit.** The last child profile's `dual-next` is the final onboarding action. The completion screen appears after the write returns and auto-advances.
- **Tutorial.** Loop waiting for `tutorial-start`, tapping `tutorial-next` when it is absent, up to about 8 pages.
- **Tutorial to Home.** Tap `tutorial-start`. It sets `appState.currentFlow` to `.main` in `TutorialView.swift`, so it always lands on Home; there is no ATT step.
- **Home.** `tab-home` exists and `home-empty-state` appears. No `todo-row-` element exists for a new family.
- **Proof.** `summary.txt` carries `verdict=pass`, `families=`; the Firestore dump carries `family.json`, `members.json`, and an empty `todos.json`; `users.json` carries `onboarded: true`.

## Gotchas

- `onboarding-child-date-done` is not on the normal path; the profile is prefilled from the launch argument. Treat it as optional, exactly as `completeOnboardingToHome()` in `LoginUITestBase.swift` does.
- `onboarding-end-state` is not an app identifier. It is only the name of a UI-test failure attachment; do not wait for or assert on it.
- The completion screen can auto-advance before a test taps `onboarding-completion-continue`; wait for the tutorial instead of asserting the completion button.
- Home starts empty in v1. `home-empty-state` after onboarding is the expected state, not a failure.
