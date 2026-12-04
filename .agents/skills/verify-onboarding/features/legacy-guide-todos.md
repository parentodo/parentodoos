# Legacy Guide Todos on Home

v1 has no Guide UI, but a family that already holds a Guide subscription keeps rendering its Guide Todos. The drive writes one subscription and two pending Todo documents over the emulator REST API, waits for the Home rows, completes one, and shifts the other by one week.

## Sub-features

- **Legacy subscription document**: `family/{familyId}/guideSubscriptions/{guideId}__{memberId}` carries `guide_id` and `guide_document_id`, `subject_kind` `member`, `subject_member_id`, an `anchor_ref` map (`owner_member_id`, `kind` `school_entry_date`), `guide_version`, `subscribed_at`, the null `unsubscribed_at`/`pending_upgrade_to`/`approved_at`, and `created_at`/`updated_at`. Every field the app's `GuideSubscription` decoder reads is present.
- **Two pending Guide Todos**: `family/{familyId}/todos/{subscriptionId}__{itemId}` with the seeded Guide item ids ui-kindergarten-start and ui-kindergarten-mid (not app identifiers), titles "Prepare kindergarten enrollment" and "Meet the teacher", `task_type` `pre_event_countdown`, a simple `schedule_rule`, `shift_intent` `{kind: "none"}`, `sort_order` 1 and 2, `window_start` today, `window_end` today + 7, `precision` `week`, and status `pending`.
- **Home rows**: the Todo snapshot listener feeds them as `todo-row-<guideId>__<memberId>__<itemId>`, three `__`-separated components.
- **Shift**: tapping the date opens the schedule editor; `schedule-edit-week-plus` then `schedule-edit-mode-solo-relative` then `schedule-edit-confirm` moves only that row by one week. Its title stays and its date text changes.
- **Completion**: `todo-complete-button` then `todo-completion-date-save` records the completion, and the row leaves the pending list.

## How to get to it (user POV)

- Complete onboarding so the app lands on the empty Home state.
- The fixture writes the legacy subscription and Todos, and they appear on Home without a Guide screen.
- Complete one row and shift the other, as a parent would with Todos that arrived from an earlier Guide subscription.

## Driving it with XCUITest

Preconditions:

- The owned emulator suite is up on 9099/8080/5001, Firestore and Auth wiped, and onboarding has created the family and its child Member.
- `UITestEmulator.seedLegacyGuideTodos()` reads the family document and the child Member (`role == child`), writes the subscription and both Todos with the admin token, and returns a `LegacyGuideSeed` with the member, subscription and the two Todo ids.
- The app is on Home. No Guide tab exists; the rows come from the todos listener, not from a UI action.

Bullets:

- **Seed.** Call `seedLegacyGuideTodos()` after Home appears.
- **Rows appear.** Wait for `todo-row-<seed.startTodoId>` and `todo-row-<seed.midTodoId>`; both carry three `__`-separated components.
- **Complete the first.** Tap the start row, tap `todo-complete-button`, then `todo-completion-date-save`. The start row leaves the pending list.
- **Status counts it.** `tab-status` shows `1/2` with `50 percent` for every period and one Member row, because the done Todo has an `occurred_on` of today.
- **Shift the second.** Tap the mid row's date, tap `schedule-edit-week-plus`, then `schedule-edit-mode-solo-relative`, then `schedule-edit-confirm`. The title is unchanged and `todo-date-<seed.midTodoId>` changed.
- **Relaunch keeps one copy.** Relaunch on the same family and wait for both remaining rows; each identifier matches exactly one element.

## Gotchas

- The full subscription document matters. A missing `anchor_ref` or `subscribed_at` makes the projection throw and the rows never get a Guide record.
- The Todo ids must keep the `<subscriptionId>__<itemId>` shape so the row identifier stays `todo-row-<guideId>__<memberId>__<itemId>`.
- A one-week shift is a solo-relative move; the title must not change, only the date text.
- The seeded rows are server documents. Do not wait for a Guide card or an onboarding Guide step to create them; v1 has neither.
