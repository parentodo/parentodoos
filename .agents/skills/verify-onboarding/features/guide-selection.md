# Select Guides during onboarding

Guide selection is the step where a parent chooses which Guides become Todos. Each card toggles a Guide, every toggle passes through a preview that can be confirmed or cancelled, and the Next control is gated on at least one confirmation.

## Sub-features

- `guides-list` shows one card per active Guide with a title and a selection state.
- `guides-toggle` selects or deselects a Guide.
- `guides-preview` shows the Todo titles the Guide would create, with a confirm and a close action.
- `guides-summary` reports how many Guides are selected.
- `guides-empty` reports the empty state when no available Guide applies to the entered children.
- `guides-next` advances only when at least one Guide is confirmed.

## How to get to it (user POV)

- Finish the child profile and tap `Next`.
- Tap any Guide card in the list.
- Confirm or close the preview that appears.

## Driving it with XCUITest

Preconditions:

- A child profile is complete and the flow is on the Guide step.
- At least one Guide document is active in the emulator, which the seed provides as `us_ca_kindergarten_launch`.

- **See the gates.** On arrival, `onboarding-guide-next` exists and is disabled, and `onboarding-guide-selection-summary` reports zero selected.
- **Open a preview.** Tap `onboarding-guide-us_ca_kindergarten_launch`. `onboarding-guide-preview-confirm` and `onboarding-guide-preview-close` appear.
- **Cancel the preview.** Tap `onboarding-guide-preview-close`. The list returns and the Guide stays unselected, so `onboarding-guide-next` is still disabled.
- **Confirm the preview.** Tap the card again and tap `onboarding-guide-preview-confirm`. The card shows as selected, the summary reports one, and `onboarding-guide-next` is enabled.
- **Toggle from the card.** Tap `onboarding-guide-toggle-us_ca_kindergarten_launch`. The selection clears and `onboarding-guide-next` disables again.
- **Proof.** With one Guide confirmed, continue to completion and read `firestore/todos.json` for the Todos the Guide created.

## Gotchas

- Tapping the card and tapping the toggle identifier are different controls. The card opens the preview, the toggle changes the selection.
- Close, not confirm, is the cancel path. A run that closes and then asserts a selection is asserting the bug.
- A Guide whose anchor type matches no child creates no Todos, so a green selection with zero `todos.json` documents is a data mismatch and not a UI defect.
- `onboarding-guides-empty` appears when no available Guide applies to the entered child profiles, not only when the collection is empty. A wiped emulator with no seed lands there, and that is a precondition failure, not a pass.
- The list scrolls below the fold for markets other than the seeded one.
