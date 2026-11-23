// Q-07 (SR-095) rules matrix: a client restore to pending may rewrite window_start/window_end of a rule-based,
// unpinned Guide Todo, because restore recomputes the window from the current anchor
// (functions/src/restore-window.js, parentodo-ios/Parentodo/Sources/Repositories/TodoRestoreWindow.swift).
// Rules cannot recompute the window, so they bound the write: any other restore keeps the stored window.

const {
  seedAdmin,
  s,
  n,
  ts,
  map,
  minutesFromNow,
  withServerTimestamps,
  commit,
  expectAllowed,
  expectDenied,
  validGuideTodo,
  validTodo,
} = require("./rules-test-harness");

const restoreMask = [
  "status", "previous_status", "pending_purge_at", "completed_at", "completed_by",
  "completion_provenance", "updated_at", "updated_by",
];
const restoreWindowMask = [...restoreMask, "window_start", "window_end"];

const archived = {
  status: s("archived"),
  previous_status: s("pending"),
  pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
  archived_at: ts(),
  archived_by: s("parent-1"),
  completion_provenance: n(),
  window_start: s("2026-03-01"),
  window_end: s("2026-03-07"),
};

function restoreFields(overrides = {}) {
  return {
    status: s("pending"),
    previous_status: n(),
    pending_purge_at: n(),
    completed_at: n(),
    completed_by: n(),
    completion_provenance: n(),
    updated_by: s("parent-1"),
    ...overrides,
  };
}

const recomputed = { window_start: s("2026-04-01"), window_end: s("2026-04-07") };

function restoreCommit(path, fields, mask, token) {
  const { fields: literalFields, transforms } = withServerTimestamps(fields, ["updated_at"]);
  return commit([{ path, fields: literalFields, updateMask: mask, transforms }], token);
}

async function run(ctx) {
  const { owner, root } = ctx;
  const path = (id) => `${root}/todos/${id}`;

  await seedAdmin(path("restore-window-legacy"), validGuideTodo(archived));
  await expectAllowed(
    "a restore without window fields stays allowed for a Guide Todo (an app before Q-07)",
    restoreCommit(path("restore-window-legacy"), restoreFields(), restoreMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-guide"), validGuideTodo(archived));
  await expectAllowed(
    "a pending restore may write the recomputed window of an unpinned Guide Todo",
    restoreCommit(path("restore-window-guide"), restoreFields(recomputed), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-offset"), validGuideTodo({
    ...archived,
    shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: { integerValue: "3" } }) }),
  }));
  await expectAllowed(
    "a pending restore may write the recomputed window of a relativeOffset Guide Todo",
    restoreCommit(path("restore-window-offset"), restoreFields(recomputed), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-done"), validGuideTodo({ ...archived, previous_status: s("done") }));
  await expectDenied(
    "a done restore cannot change the window",
    restoreCommit(path("restore-window-done"), restoreFields({ ...recomputed, status: s("done") }), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-pinned"), validGuideTodo({
    ...archived,
    shift_intent: map({ kind: s("pinned"), start: s("2026-03-01"), end: s("2026-03-07"), precision: s("period") }),
  }));
  await expectDenied(
    "a pinned Guide Todo restore cannot change the window",
    restoreCommit(path("restore-window-pinned"), restoreFields(recomputed), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-custom"), validTodo(archived));
  await expectDenied(
    "a restore of a Todo without a schedule rule cannot change the window",
    restoreCommit(path("restore-window-custom"), restoreFields(recomputed), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-invalid-date"), validGuideTodo(archived));
  await expectDenied(
    "a restore cannot write a non-calendar window date 2026-02-31",
    restoreCommit(path("restore-window-invalid-date"), restoreFields({ ...recomputed, window_end: s("2026-02-31") }), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-reversed"), validGuideTodo(archived));
  await expectDenied(
    "a restore cannot write a window that ends before it starts",
    restoreCommit(path("restore-window-reversed"), restoreFields({ window_start: s("2026-04-07"), window_end: s("2026-04-01") }), restoreWindowMask, owner.idToken),
  );

  await seedAdmin(path("restore-window-precision"), validGuideTodo(archived));
  await expectDenied(
    "a restore cannot change precision with the window",
    restoreCommit(path("restore-window-precision"), restoreFields({ ...recomputed, precision: s("week") }), [...restoreWindowMask, "precision"], owner.idToken),
  );
}

module.exports = { run };
