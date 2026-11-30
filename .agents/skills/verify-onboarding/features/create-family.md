# Create a family from onboarding

A signed-in parent with no family starts on the invite prompt, chooses to start fresh, picks a child count, fills one child profile, confirms at least one Guide, and lands on Home with the Guide Todos already queued on the new family.

## Sub-features

- **Start fresh** from `invite-no-start-fresh`, which routes to child count (`OnboardingFlowView.swift:101-106`).
- **Child count** cards `onboarding-child-count-<single|twins|two_kids|more>` with an `isSelected` trait, plus `onboarding-parent-name`; `dual-next` stays disabled until a count is chosen (`ChildCountView.swift:148-212`).
- **Child profile**: `onboarding-child-name`, `onboarding-child-status-<id>`, `onboarding-child-gender-<gender>`, and a date control whose default shape is the inline `onboarding-child-date` (`ChildProfileView.swift:43-86`, `ChildProfileView+Sections.swift:18-53,146-192`).
- **Profile validation** runs on `dual-next`; a failure keeps the screen and may open the date picker sheet with `onboarding-child-date-done` (`ChildProfileView+State.swift:79-100`).
- **Guide selection** gates `onboarding-guide-next` on at least one confirmed Guide (`TodoSetSelectionView.swift:112-121`).
- **Write pipeline** creates the family and members, prepares store context, queues one guide-create per matching Guide, and marks the user onboarded (`OnboardingFlowViewModel.swift:61-106`).
- **Completion** shows after the write returns; it auto-advances to the tutorial after about 700 ms (`OnboardingFlowView.swift:44-56,207-218`).
- **Tutorial to Home**: `tutorial-next` pages, and `tutorial-start` routes straight to Home (`TutorialView.swift:22-53,107-133`). The ATT screen was removed on 2026-11-26 (the app does no App Tracking Transparency).

## How to get to it (user POV)

- Sign in on the start and login screens.
- Tap `invite-no-start-fresh`.
- Choose a child count, then Next.
- Fill the child profile, then Next.
- Confirm at least one Guide, then `onboarding-guide-next`.
- Page through the tutorial, tap `tutorial-start`, then `att-continue`, and land on Home.

## Driving it with XCUITest

Preconditions:

- The owned emulator suite on 9099/8080/5001, Firestore and Auth wiped, simulator Keychain reset, `UITestEmulator.resetAndSeed()` run so `test@test.com` exists.
- Launch args `--useEmulators --emulatorPortOffset=0 --resetAuth --childBirthDate=2021/06/15`.
- Simulator region **US**. Guides are bundled JSON filtered by `Locale.current.region` (`KoreanTemplates.swift:146-155`), so a non-US region yields an empty Guide list.
- The seeded Guide `us_ca_kindergarten_launch` uses a `school_entry_date` anchor, so the child must be born for its Todos to appear (`KoreanTemplates.swift:64-78`).

One command: `./.agents/skills/verify-onboarding/scripts/verify-onboarding.sh run`.

- **Login.** `start-next-button` -> `login-email-field` -> `login-send-link-button` -> `login-password-fallback-button` -> `login-password-field` -> `login-password-continue-button`. Proof: `invite-no-start-fresh` exists.
- **Child count.** Tap `invite-no-start-fresh`, then `onboarding-child-count-single`; `dual-next` becomes enabled; tap it.
- **Profile.** Type into `onboarding-child-name`. The birthday is **already prefilled** from `--childBirthDate`, so `onboarding-child-date` shows the date and `onboarding-child-date-done` appears only if the picker sheet opens. Tap it only when it exists. Tap `onboarding-child-gender-boy`, then `dual-next`.
- **Guides.** `onboarding-guide-next` exists and is disabled. Two selection paths exist and both are valid:
  - tap `onboarding-guide-us_ca_kindergarten_launch`, then `onboarding-guide-preview-confirm`;
  - or tap `onboarding-guide-toggle-us_ca_kindergarten_launch` directly, which skips the preview (`GuideSelectionCard.swift:127-155`).
  Proof: `onboarding-guide-next` becomes enabled.
- **Submit.** Tap `onboarding-guide-next`. The Guide button stays and shows its own Saving state until the write returns (`TodoSetSelectionView.swift:127-134`); then the completion screen appears and auto-advances.
- **Tutorial.** Loop waiting for `tutorial-start`, tapping `tutorial-next` when it is absent, up to about 8 pages.
- **Tutorial to Home.** Tap `tutorial-start`, then `att-continue`. `att-continue` is unconditional: `tutorial-start` always routes to the ATT step.
- **Home.** `tab-home` exists and at least one `todo-row-` element appears (swipe up to four times before calling it missing).
- **Proof.** `summary.txt` carries `verdict=pass`, `families=`; the Firestore dump carries `family.json`, `members.json`, `todos.json`.

## Gotchas

- `onboarding-child-date-done` is not on the normal path; the profile is prefilled from the launch argument. Treat it as optional, exactly as `completeOnboardingToHome()` in `LoginUITestBase.swift` does.
- A Guide can be selected without the preview, through `onboarding-guide-toggle-<guideId>`. Confirming in the preview is one path, not a requirement.
- `onboarding-end-state` is not an app identifier. It is only the name of a UI-test failure attachment; do not wait for or assert on it.
- A mismatched Guide anchor creates no Todos, so a green selection with an empty Home is a data mismatch, not a UI defect.
- The completion screen can auto-advance before a test taps `onboarding-completion-continue`; wait for the tutorial instead of asserting the completion button.
- Home rows can lag one drain cycle because the guide create is queued; wait or swipe before concluding the rows are missing.
