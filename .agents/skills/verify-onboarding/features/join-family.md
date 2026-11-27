# Join a family from onboarding

A signed-in user who has no family can enter a 6-digit invite code instead of creating one. The code resolves to a family, the flow skips the invite prompt, and completion joins the existing family instead of creating one.

## Sub-features

- **Invite prompt code path** opens from `invite-yes-code`, which clears any resolved invite and switches to the code entry step (`OnboardingFlowView.swift:97-108`).
- **Code entry field** is a transparent text field behind six visible digit slots, carrying `onboarding-invite-code` and an accessibility value of the form "N of 6 digits" (`InviteCodeEntryView.swift:120-153,177-190`). There is no visible text field.
- **Submit gate** `onboarding-invite-code-submit` is disabled until exactly 6 digits are present (`InviteCodeEntryViewModel.swift:35-37`, `InviteCodeEntryView.swift:93-110`).
- **Inline error** `onboarding-invite-code-error` reports a failed lookup; not-found and expired collapse into one message, "This code is invalid or has expired. Check it and try again." (`InviteCodeEntryViewModel.swift:61-79`, `FamilyInvite.swift:103-110`).
- **Invited child count** carries the `onboarding-invite-confirmed` badge once a code or Universal Link token is effective (`ChildCountView.swift:87-106`, `OnboardingFlowViewModel.swift:42-48`).
- **Back from child count** is `dual-back`; for the code path it returns to the code screen (`OnboardingFlowView.swift:151-161`).
- **Join on completion** calls `acceptJoinFamily` instead of family creation (`OnboardingFlowViewModel.swift:163-178`, `functions/src/invites.js:130-205`).

## How to get to it (user POV)

- Tap `invite-yes-code` on the invite prompt.
- Type the 6 digits a family member shared.
- Tap `Join family`.
- Or arrive from a Universal Link, which starts onboarding directly on child count (`OnboardingFlowView.swift:31-33,143-149`).

## Driving it with XCUITest

Preconditions:

- The owned emulator suite is up on 9099/8080/5001 and the driving account is not in a family.
- A live short code exists for a family in that suite. Mint it through the app's own Settings invite flow (`SettingViewModel.swift:149-175`); the short code is the `c=` query parameter of the share URL, and the app never displays the code itself.
- Under the emulator the lookup carries only the Firebase ID token. No App Check header is sent (`FamilyInvite.swift:94-101`, `functions/src/index-invites.js:68`).

No shipped XCUITest covers this journey. Both UI suites only tap `invite-no-start-fresh`; grep `ParentodoUITests` for `invite-yes-code|onboarding-invite` returns nothing. The bullets below are the shape of the test to add.

- **Open code entry.** Tap `invite-yes-code`. `onboarding-invite-code` exists, `onboarding-invite-code-submit` exists and is disabled, and the field value reads "No digits entered".
- **Partial entry keeps the gate shut.** Type 3 digits. The field value reads "3 of 6 digits" and submit stays disabled.
- **Wrong code reports the shared message.** Type 6 digits that resolve to nothing and submit. `onboarding-invite-code-error` appears carrying the invalid-or-expired copy, and the screen stays on code entry.
- **Right code advances.** Clear the field, type the live 6 digits, submit. `onboarding-invite-confirmed` exists on child count and `onboarding-invite-code` is gone.
- **Back path.** Tap `dual-back` from child count. The code screen returns. Do **not** assume the field was cleared: re-read `onboarding-invite-code`'s value, because the view only calls `onBack` (`InviteCodeEntryView.swift:34-41`).
- **Complete the join.** Choose a child count, fill the profile, confirm a Guide, continue. The completion screen shows the joined message as a static text (no identifier; only `onboarding-completion-continue` has one), and the invited family gains the new member (`functions/src/invites.js:158-186`).

## Gotchas

- The submit control is disabled until 6 digits are present, so a tap on a disabled button is not a result.
- Not-found and expired produce the same message at lookup time. Do not assert distinct copy for a used or expired code.
- A missing Auth user yields "invalid code", but a token-fetch failure yields the connection-error copy instead (`FamilyInvite.swift:19-31`, `InviteCodeEntryViewModel.swift:81-92`). A wiped Auth store is not automatically an invalid-code result.
- Invites expire and are single use; the reward for reuse is `invite_already_used` at accept time (`FamilyDeletionLifecycle.swift:132-152`), not at lookup time.
- Arriving by Universal Link needs a real device or a configured association file, which the simulator does not have. Verify the code path instead and say so.
- Guide availability depends on simulator region, so a join run that later reaches Guide selection needs the US region.
