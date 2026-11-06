# Create a family from onboarding

A signed-in user with no family starts on the invite prompt, chooses to start fresh, picks a child count, fills one child profile, confirms at least one Guide, and lands on Home with Guide Todos already created.

## Sub-features

- `create-invite-prompt` offers the two starting paths and can go back to the Start screen.
- `create-child-count` picks 1, twins, 2 kids, or more, and optionally collects the parent's name.
- `create-child-profile` takes a name, birthday, birth status, and gender for each child.
- `create-guides` selects Guides and confirms each selection through a preview.
- `create-completion` shows the family is ready and continues to the Tutorial.
- `create-home-todos` writes the Todos for each selected Guide on the matching child and shows them on Home.

## How to get to it (user POV)

- Tap `Next` on the Start screen (`start-next-button`).
- Sign in with an email and password on the login screen.
- Choose `Start a new family` on the invite prompt (`invite-no-start-fresh`).

## Driving it with XCUITest

Preconditions:

- The owned emulator suite is up on 9099/8080/5001 and both stores are wiped.
- The simulator Keychain is reset and `--resetAuth` is passed at launch.
- The Guide document `guides/us_ca_kindergarten_launch` is seeded by `UITestEmulator.resetAndSeed()`.

- **Log in.** Run `LoginOnboardingUITests/testFullOnboarding` through `scripts/verify-onboarding.sh run`. `start-next-button`, `login-email-field`, `login-send-link-button`, `login-password-fallback-button`, `login-password-field` and `login-password-continue-button` each appear in that order, and the invite prompt follows.
- **Start fresh.** Tap `invite-no-start-fresh`. The child count screen appears.
- **Choose one child.** Tap `onboarding-child-count-single`. `dual-next` becomes enabled and advances.
- **Name the child.** Tap `onboarding-child-name` and type a name, then dismiss the keyboard. The profile Next control stays reachable.
- **Confirm the birthday.** The date picker is prefilled from `--childBirthDate`; tap `onboarding-child-date-done`. The profile screen returns with a valid birthday.
- **Set gender.** Tap `onboarding-child-gender-boy`. The control reports `isSelected`.
- **Leave the profile.** Tap `dual-next`. The Guide selection screen appears.
- **Select a Guide.** Tap `onboarding-guide-us_ca_kindergarten_launch`, then `onboarding-guide-preview-confirm`. The card shows as selected and `onboarding-guide-next` becomes enabled.
- **Leave the Guides.** Tap `onboarding-guide-next`. The saving screen shows, then the completion screen, then the Tutorial.
- **Reach Home.** Tap `onboarding-end-state`, advance `tutorial-next` until `tutorial-start`, tap it, then `att-continue` if the tracking alert appears. `tab-home` exists and at least one `todo-row-<id>` is visible after at most four swipes.
- **Proof.** Read `summary.txt` for `verdict=pass` and `families=1`, and read `firestore/members.json` and `firestore/todos.json` for the child member and the created Todos.

## Gotchas

- `dual-next` on child count does nothing until a count is selected, and a disabled tap silently wastes a step.
- The child profile date picker needs `onboarding-child-date-done`. Typing the name and pressing Next skips the picker only if the keyboard dismissal already advanced it.
- Guide cards can sit below the fold. Swipe up once before concluding a Guide is missing.
- `onboarding-guide-next` stays disabled when no Guide is confirmed. The preview confirm, not the card tap alone, is what enables it.
- The Tutorial loop must be bounded. Advance `tutorial-next` at most 8 times, then require `tutorial-start`.
- The completion screen advances to the Tutorial on its own after about 700 ms, so `onboarding-completion-continue` may already be gone.
- The Guide anchor type decides which child receives Todos. A born child matches `birth_date` and `school_entry_date` Guides, and an unborn child matches `due_date` Guides. A mismatch produces no Home rows even though onboarding succeeded.
