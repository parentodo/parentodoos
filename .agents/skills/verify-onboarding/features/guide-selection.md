# Select Guides during onboarding

Guide selection is the step where a parent chooses which Guides become Todos. Each card opens a preview of the Todo titles the Guide would create, confirming that preview toggles the selection, and the Next control stays disabled until at least one Guide is selected.

## Sub-features

- **Card list** renders one card per Guide that applies to the entered children. The list container has no accessibility identifier; each card carries `onboarding-guide-<guideId>` on its preview button (`GuideSelectionCard.swift:99`).
- **Round toggle** on the card carries `onboarding-guide-toggle-<guideId>` and exposes an `isSelected` trait plus a value string when selected (`GuideSelectionCard.swift:131-136`).
- **Preview sheet** opens from the card body and offers `onboarding-guide-preview-confirm` and `onboarding-guide-preview-close` (`TodoSetSelectionView.swift:115-117`).
- **Selection summary** is a Text with identifier `onboarding-guide-selection-summary` (`TodoSetSelectionView.swift:58`); zero selection reads "Choose at least one Guide. Each Guide adds related Todos to matching child profiles." and one or more reads "%d Guides will add Todos to matching child profiles." (`TodoSetSelectionView.swift:16-28`).
- **Empty state** with identifier `onboarding-guides-empty` renders when no Guide applies (`TodoSetSelectionView.swift:63-70`).
- **Next gate** `onboarding-guide-next` is disabled while the selected set is empty (`TodoSetSelectionView.swift:101`).

## How to get to it (user POV)

- Finish the child profile and tap `dual-next`; the Guide step is the next screen.
- Tap a Guide card to open its Todo preview.
- Confirm the preview to select the Guide, or cancel to leave the selection unchanged.
- Tap the round toggle to change the selection without opening a preview.
- Tap `onboarding-guide-next` once at least one Guide is selected.

## Driving it with XCUITest

Preconditions:

- A complete child profile, with a born child so `school_entry_date` applicability matches. The suite passes `--childBirthDate=2021/06/15` (`LoginUITestBase.swift:27`).
- Device region US. Guides are bundled JSON under `Parentodo/Resources/guides/`, loaded by `GuideLoader.loadAll` and filtered by `Locale.current.region` (`KoreanTemplates.swift:151-161`); a non-US device region yields an empty list. No Firestore seed provides Guides.

- **See the gates.** On arrival `onboarding-guide-next` exists and is disabled, and `staticTexts["onboarding-guide-selection-summary"]` equals the zero-state string.
- **Open a preview.** Tap `onboarding-guide-us_ca_kindergarten_launch`. `onboarding-guide-preview-confirm` and `onboarding-guide-preview-close` both exist.
- **Cancel the preview.** Tap `onboarding-guide-preview-close`. The preview closes, `onboarding-guide-next` is still disabled, and the toggle value still reads not selected.
- **Confirm the preview.** Tap the card again and tap `onboarding-guide-preview-confirm`. The toggle gains `isSelected`, `onboarding-guide-next` becomes enabled, and the summary changes to the plural selected string.
- **Toggle from the toggle button.** Tap `onboarding-guide-toggle-us_ca_kindergarten_launch`. The selection clears, the summary returns to the zero-state string, and `onboarding-guide-next` disables again.
- **Swipe defensively.** The existing drive swipes up before tapping the card, because the list can sit below the fold (`LoginUITestBase.swift`, `completeOnboardingToHome()`).
- **Proof.** With one Guide confirmed, continue to completion and read `firestore/todos.json` for the Todos the Guide created.

## Gotchas

- The card body and the round toggle are different controls. The card opens the preview; only the toggle (or a confirmed preview) changes the selection.
- Confirming an already-selected Guide **deselects** it: the preview confirm label reads "Remove" in that state (`TodoSetSelectionView.swift:156-161`), and the confirm path runs the same toggle (`:118-121`, `:167-173`).
- `onboarding-guide-preview-close` renders the visible label "Cancel", not "Close" (`TodoSetSelectionView.swift:116`). `GuideTodoTitlePreview` defaults to "Close" but onboarding overrides it.
- `onboarding-guide-selection-summary` and `onboarding-guides-empty` are text elements, so match them through `staticTexts`, not `buttons`. No shipped UI test uses either identifier yet.
- The summary string is plural at one selected Guide. Assert the exact localized text, never a numeric count element.
- A non-US device region produces the empty state, not a short scrolled list. Treat that as a precondition failure, not a pass.
- A Guide whose anchor type matches no child creates no Todos, so a green selection with zero `todos.json` documents is a data mismatch, not a UI defect.
