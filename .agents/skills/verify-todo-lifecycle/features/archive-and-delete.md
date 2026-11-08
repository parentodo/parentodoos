# Archive and delete a Todo

A parent clears a Todo out of the pending list without completing it. Archive keeps it restorable from the archived list; Delete removes it from the working list. Both write through the same queued-operation path.

## Sub-features

- **Archive** moves the Todo to `archived` with a retention stamp, visible from `home-archived-button` (`TodoLifecycleTransitionFactory.archive`, `functions/src/todo-lifecycle.js`).
- **Delete** soft-deletes through the same archive status with `previous_status` kept for undo (`TodoLifecycleTransitionFactory.softDelete`).
- **Restore** from the archived list returns the Todo to its previous status (`ArchivedTodosView`, `restoreTodo`).
- **Archived list** rows carry `archived-row-<todoId>`.

## How to get to it (user POV)

- Expand a Todo row on Home.
- Tap Archive or Delete in the action row.
- Open the archive from `home-archived-button` to restore or confirm removal.

## Driving it with XCUITest

No shipped XCUITest covers this journey. The bullets below are the shape of the test to add.

Preconditions. The owned suite is up with functions loaded, and Home lists a Todo.

- **Expand.** Tap `todo-row-<todoId>` at `(0.32, 0.05)`. `todo-archive-button` and `todo-delete-button` exist.
- **Archive.** Tap `todo-archive-button`. The row leaves the pending list, and the document reads `status == archived` with `pending_purge_at` set and `previous_status == pending`.
- **Find it again.** Tap `home-archived-button`. `archived-row-<todoId>` exists.
- **Restore.** Restore from the archived list. The document returns to `pending`, `pending_purge_at` is clear, and the row is back on Home.
- **Delete.** Expand the row again and tap `todo-delete-button`. The document reads `status == archived` with `previous_status` preserved.

## Gotchas

- Both buttons are disabled by `canDelete` / `canArchive`; a tap on a disabled control is not a result.
- The action row is three buttons in one row, so the panel width decides hit targets. Scroll the row into view before tapping.
- Archive and delete share a status value (`archived`). Distinguish them by `previous_status` and the purge stamp, not by the status alone.
- Nothing here is proven by the Home row disappearing; the retention fields are the proof.
