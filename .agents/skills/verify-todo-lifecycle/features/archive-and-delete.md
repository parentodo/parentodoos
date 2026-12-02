# Archive and restore a Todo

A parent clears a Todo out of the pending list without completing it. Archive keeps it restorable from the archived list for 30 days. Archiving sets `pending_purge_at` to 30 days out (`ARCHIVE_RETENTION_DAYS` in `functions/src/lifecycle-retention.js`), and a server job that runs every 24 hours deletes each archived Todo past that time. The app has no Delete action: the expansion panel offers Edit (custom Todos only), Archive and Complete, and nothing in the app deletes a Todo.

## Sub-features

- **Archive** moves the Todo to `archived` with a retention stamp, visible from `home-archived-button` (`TodoLifecycleTransitionFactory.archive`, `functions/src/todo-lifecycle.js`). It asks for confirmation first.
- **Restore** from the archived list returns the Todo to its previous status (`ArchivedTodosView`, `restoreTodo`).
- **Archived list** rows carry `archived-row-<todoId>` and a `archived-restore-<todoId>` button.

## How to get to it (user POV)

- Expand a Todo row on Home.
- Tap Archive in the action row and confirm.
- Open the archive from `home-archived-button` and tap Restore.

## Driving it with XCUITest

No shipped XCUITest covers this journey. The bullets below are the shape of the test to add.

Preconditions. The owned suite is up with functions loaded, and Home lists a Todo.

- **Expand.** Tap `todo-row-<todoId>` at `(0.32, 0.05)`. `todo-archive-button` exists.
- **Archive.** Tap `todo-archive-button`, then `home-dialog-archive-confirm`. The row leaves the pending list, and the document reads `status == archived` with `pending_purge_at` set and `previous_status == pending`.
- **Find it again.** Tap `home-archived-button`. `archived-row-<todoId>` exists.
- **Restore.** Tap `archived-restore-<todoId>`. The document returns to `pending`, `pending_purge_at` is clear, and the row is back on Home.

## Gotchas

- The Archive button is disabled by `canArchive`; a tap on a disabled control is not a result.
- The action row shares one row with Complete (and Edit on a custom Todo), so the panel width decides hit targets. Scroll the row into view before tapping.
- Nothing here is proven by the Home row disappearing; the retention fields are the proof.
