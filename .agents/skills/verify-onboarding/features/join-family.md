# Join a family from onboarding

A signed-in user who has no family can enter a 6-digit invite code instead of creating one. The code resolves to a family, the flow skips the invite prompt, and completion writes the user into the existing family with their child profiles.

## Sub-features

- `join-open` opens the code entry screen from the invite prompt.
- `join-validate` accepts only a complete 6-digit code and reports resolution errors inline.
- `join-resolve` moves on to child count with the invite confirmed.
- `join-complete` joins the family instead of creating one.

## How to get to it (user POV)

- Tap `Join with an invite code` on the invite prompt (`invite-yes-code`).
- Type the 6 digits a family member shared into the code field.
- Tap `Join family`.
- Or arrive from a Universal Link, which starts onboarding directly on child count.

## Driving it with XCUITest

Preconditions:

- The owned emulator suite is up on 9099/8080/5001, with the functions emulator reachable at 5001.
- A live invite exists for a family in that suite. Mint it through the app's own Settings invite flow (`FamilyRepository.createInvite`), because the code path calls `lookupFamilyInvite` on the functions emulator with an Auth token and an App Check token.
- The driving account is not already in a family. Reuse of the seeded `test@test.com` account after a create run answers `alreadyInFamily`.

No shipped XCUITest covers this journey. The bullets below are the shape of the test to add.

- **Open code entry.** Tap `invite-yes-code`. The screen shows `onboarding-invite-code` and a disabled `onboarding-invite-code-submit`.
- **Enter a short code.** Type 3 digits. `onboarding-invite-code-submit` stays disabled.
- **Enter a wrong code.** Type 6 digits that resolve to nothing and submit. `onboarding-invite-code-error` appears with the not-found message and the screen stays put.
- **Enter the real code.** Clear the field, type the live 6 digits, and submit. Child count appears with `onboarding-invite-confirmed` present.
- **Undo the invite.** Tap `onboarding-back` from child count. The code screen returns with the field cleared, which is the invited back path.
- **Complete the join.** Choose a child count, fill the profile, confirm a Guide, and continue. The completion screen shows the joined message, and `firestore/members.json` of the invited family contains the new user.

## Gotchas

- The submit control is disabled until all 6 digits are present, so a tap on a disabled button is not a result.
- The invite lookup needs a live Auth session and an App Check token. A wiped Auth store makes every code fail with not-found rather than an auth error.
- A suite started from `firebase.rules-test.json` denies the client-side Guide seeding that the UI setup performs, so the run dies at setup with a 403.
- Invites expire and are single use. Reuse the same code for a second run and expect the expired or already-used message.
- Arriving by Universal Link needs a real device or a configured association file, which the simulator does not have. Verify the code path instead and say so.
