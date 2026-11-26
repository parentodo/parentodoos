// Client lifecycle (archive / restore / status transition) rules matrix.
// Split out of rules-test-todos.js when that file passed the 600-line scripts budget.
// The matrices mirror functions/src/todo-lifecycle.js: the accepted shapes are the field sets the
// server callables write, and every rejected shape is something the callables would have refused.

const {
  seedAdmin,
  s,
  i,
  n,
  ts,
  map,
  minutesFromNow,
  withServerTimestamps,
  commit,
  expectAllowed,
  expectDenied,
  validTodo,
  validGuideTodo,
  signUp,
  familyDoc,
  memberDoc,
  userDoc,
} = require("./rules-test-harness");

// Client lifecycle writes mirror functions/src/todo-lifecycle.js. The affected-key sets below
// are the exact fields the server callables write for archive, restore and transition.
const archiveLifecycleMask = [
  "status", "archived_at", "archived_by", "deleted_at", "completed_at", "completed_by",
  "completion_provenance", "pending_purge_at", "previous_status", "updated_at", "updated_by",
];
const restoreLifecycleMask = [
  "status", "previous_status", "pending_purge_at", "completed_at", "completed_by",
  "completion_provenance", "updated_at", "updated_by",
];
const transitionLifecycleMask = [
  "status", "completed_at", "completed_by", "occurred_on", "updated_at", "updated_by",
];

function lifecycleCommit(path, fields, updateMask, transformKeys) {
  const { fields: literalFields, transforms } = withServerTimestamps(fields, transformKeys);
  return { path, fields: literalFields, updateMask, transforms };
}

function archiveLifecycleFields(overrides = {}) {
  return {
    status: s("archived"),
    archived_by: s("parent-1"),
    deleted_at: n(),
    completed_at: n(),
    completed_by: n(),
    completion_provenance: n(),
    pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
    previous_status: s("pending"),
    updated_by: s("parent-1"),
    ...overrides,
  };
}

function restoreLifecycleFields(overrides = {}) {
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

function transitionLifecycleFields(overrides = {}) {
  return {
    status: s("done"),
    completed_by: s("parent-1"),
    occurred_on: s("2026-11-07"),
    updated_by: s("parent-1"),
    ...overrides,
  };
}

function archivedLifecycleTodo(overrides = {}) {
  return validTodo({
    status: s("archived"),
    previous_status: s("pending"),
    pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
    archived_at: ts(),
    archived_by: s("parent-1"),
    completion_provenance: n(),
    ...overrides,
  });
}

async function runLifecycleUpdateMatrix(ctx) {
  const { owner, familyUser, root } = ctx;
  const acceptedFailures = [];
  async function expectLifecycleAllowed(label, promise) {
    try {
      await expectAllowed(label, promise);
    } catch (error) {
      acceptedFailures.push(error.message);
    }
  }

  await seedAdmin(`${root}/todos/client-archive`, validTodo());
  await expectLifecycleAllowed(
    "client archive is allowed with the server archive field set",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive`,
        archiveLifecycleFields(),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-restore`, archivedLifecycleTodo());
  await expectLifecycleAllowed(
    "client restore is allowed from an archived Todo",
    commit([
      lifecycleCommit(
        `${root}/todos/client-restore`,
        restoreLifecycleFields(),
        restoreLifecycleMask,
        ["updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-transition`, validTodo());
  await expectLifecycleAllowed(
    "client pending to done transition is allowed",
    commit([
      lifecycleCommit(
        `${root}/todos/client-transition`,
        transitionLifecycleFields(),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-transition-back`, validTodo({
    status: s("done"),
    completed_at: ts(),
    completed_by: s("parent-1"),
  }));
  await expectLifecycleAllowed(
    "client done to pending transition nulls completion fields",
    commit([
      lifecycleCommit(
        `${root}/todos/client-transition-back`,
        transitionLifecycleFields({
          status: s("pending"),
          completed_at: n(),
          completed_by: n(),
          occurred_on: n(),
        }),
        transitionLifecycleMask,
        ["updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-forged-status`, validTodo());
  await expectDenied(
    "forged status transition is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-forged-status`,
        transitionLifecycleFields({ status: s("skipped") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  // Schedule fields move only through commitChainShift; a family member's masked update is denied.
  const scheduleEdits = [
    ["window_start and window_end", { window_start: s("2026-06-02"), window_end: s("2026-06-02") }],
    ["schedule_rule", { schedule_rule: map({ calendar: s("gregorian"), distance: map({ day: i(1) }) }) }],
    ["shift_intent", { shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: i(1) }) }) }],
    ["anchor_offset", { anchor_offset: map({ day: i(1) }) }],
  ];
  for (const [kind, seed] of [["custom", validTodo()], ["Guide", validGuideTodo()]]) {
    for (const [label, fields] of scheduleEdits) {
      const path = `${root}/todos/direct-schedule-${kind}-${label.replace(/ /g, "-")}`;
      await seedAdmin(path, seed);
      await expectDenied(
        `direct ${label} update on a ${kind} Todo by a family parent is denied`,
        commit([
          lifecycleCommit(path, { ...fields, updated_by: s("parent-1") },
            [...Object.keys(fields), "updated_at", "updated_by"], ["updated_at"]),
        ], owner.idToken),
      );
    }
  }

  await seedAdmin(`${root}/todos/client-extra-field`, validTodo());
  await expectDenied(
    "archive with an extra affected field is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-extra-field`,
        archiveLifecycleFields({ memo: s("forged") }),
        [...archiveLifecycleMask, "memo"],
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-forged-purge`, validTodo());
  await expectDenied(
    "archive with a 28 day pending_purge_at is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-forged-purge`,
        archiveLifecycleFields({ pending_purge_at: ts(minutesFromNow(28 * 24 * 60)) }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-purge-band-low`, validTodo());
  await expectLifecycleAllowed(
    "archive with a 29 day pending_purge_at is allowed",
    commit([
      lifecycleCommit(
        `${root}/todos/client-purge-band-low`,
        archiveLifecycleFields({ pending_purge_at: ts(minutesFromNow(29 * 24 * 60 + 5)) }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-purge-band-high`, validTodo());
  await expectLifecycleAllowed(
    "archive with a 31 day pending_purge_at is allowed",
    commit([
      lifecycleCommit(
        `${root}/todos/client-purge-band-high`,
        archiveLifecycleFields({ pending_purge_at: ts(minutesFromNow(31 * 24 * 60 - 5)) }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-forged-purge-long`, validTodo());
  await expectDenied(
    "archive with a 32 day pending_purge_at is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-forged-purge-long`,
        archiveLifecycleFields({ pending_purge_at: ts(minutesFromNow(32 * 24 * 60)) }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-forged-provenance`, validTodo());
  await expectDenied(
    "archive with a forged completion provenance is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-forged-provenance`,
        archiveLifecycleFields({ completion_provenance: map({ status: s("done") }) }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-non-parent`, validTodo());
  await expectDenied(
    "non-parent family writer cannot archive a Todo",
    commit([
      lifecycleCommit(
        `${root}/todos/client-non-parent`,
        archiveLifecycleFields(),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], familyUser.idToken),
  );

  await seedAdmin(`${root}/todos/client-spoofed-actor`, validTodo());
  await expectDenied(
    "a parent cannot write another member's updated_by",
    commit([
      lifecycleCommit(
        `${root}/todos/client-spoofed-actor`,
        archiveLifecycleFields({ archived_by: s("child-1"), updated_by: s("child-1") }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-non-server-updated-at`, validTodo());
  await expectDenied(
    "non-server updated_at is denied",
    commit([
      {
        path: `${root}/todos/client-non-server-updated-at`,
        fields: {
          ...transitionLifecycleFields(),
          completed_at: ts(),
          updated_at: ts(),
        },
        updateMask: transitionLifecycleMask,
      },
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-stale-updated-at`, validTodo());
  await expectDenied(
    "stale updated_at is denied",
    commit([
      {
        path: `${root}/todos/client-stale-updated-at`,
        fields: {
          ...transitionLifecycleFields(),
          completed_at: ts("2026-01-01T00:00:00.000Z"),
          updated_at: ts("2026-01-01T00:00:00.000Z"),
        },
        updateMask: transitionLifecycleMask,
      },
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-restore-wrong-status`, archivedLifecycleTodo());
  await expectDenied(
    "restore to a status other than previous_status is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-restore-wrong-status`,
        restoreLifecycleFields({ status: s("done") }),
        restoreLifecycleMask,
        ["updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-non-calendar-occurred-on`, validTodo());
  await expectDenied(
    "transition with a non-calendar occurred_on 2026-02-31 is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-non-calendar-occurred-on`,
        transitionLifecycleFields({ occurred_on: s("2026-02-31") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-non-leap-occurred-on`, validTodo());
  await expectDenied(
    "transition with 2026-02-29 is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-non-leap-occurred-on`,
        transitionLifecycleFields({ occurred_on: s("2026-02-29") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-leap-occurred-on`, validTodo());
  await expectLifecycleAllowed(
    "transition with 2024-02-29 is allowed",
    commit([
      lifecycleCommit(
        `${root}/todos/client-leap-occurred-on`,
        transitionLifecycleFields({ occurred_on: s("2024-02-29") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-malformed-occurred-on`, validTodo());
  await expectDenied(
    "transition with a malformed occurred_on is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-malformed-occurred-on`,
        transitionLifecycleFields({ occurred_on: s("2026-11") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-not-a-date-occurred-on`, validTodo());
  await expectDenied(
    "transition with a non-date occurred_on is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-not-a-date-occurred-on`,
        transitionLifecycleFields({ occurred_on: s("not-a-date") }),
        transitionLifecycleMask,
        ["completed_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-archive-already-archived`, archivedLifecycleTodo());
  await expectDenied(
    "archive from an already archived Todo is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive-already-archived`,
        archiveLifecycleFields(),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-archive-done-keeps-completion`, validTodo({
    status: s("done"),
    completed_at: ts(),
    completed_by: s("parent-1"),
  }));
  await expectDenied(
    "archive of a done Todo must null completed_at and completed_by",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive-done-keeps-completion`,
        archiveLifecycleFields({
          completed_at: ts(),
          completed_by: s("parent-1"),
          previous_status: s("done"),
          completion_provenance: map({ status: s("done") }),
        }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );

  await seedAdmin(`${root}/todos/client-restore-not-archived`, validTodo());
  await expectDenied(
    "restore from a non-archived Todo is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-restore-not-archived`,
        restoreLifecycleFields(),
        restoreLifecycleMask,
        ["updated_at"],
      ),
    ], owner.idToken),
  );

  const largeOwner = await signUp("large-population-owner");
  const largeFamilyId = `lifecycle-large-${Date.now()}`;
  const largeRoot = `family/${largeFamilyId}`;
  const largeMemberIds = Array.from({ length: 19 }, (_, index) => `large-child-${index}`);
  const largeUserIds = [
    largeOwner.localId,
    ...Array.from({ length: 29 }, (_, index) => `large-user-${index}`),
  ];
  await seedAdmin(largeRoot, familyDoc(largeOwner.localId, [], largeUserIds, [largeOwner.localId]));
  await seedAdmin(`users/${largeOwner.localId}`, userDoc(largeFamilyId, "parent-large", {
    uid: s(largeOwner.localId),
  }));
  await seedAdmin(`${largeRoot}/members/parent-large`, memberDoc(largeOwner.localId));
  for (const memberId of largeMemberIds) {
    await seedAdmin(`${largeRoot}/members/${memberId}`, memberDoc(null, "child"));
  }
  await seedAdmin(`${largeRoot}/todos/large-archive`, validTodo({ updated_by: s("parent-large") }));
  await expectLifecycleAllowed(
    "archive stays allowed for a 30-user, 20-member family",
    commit([
      lifecycleCommit(
        `${largeRoot}/todos/large-archive`,
        archiveLifecycleFields({ archived_by: s("parent-large"), updated_by: s("parent-large") }),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], largeOwner.idToken),
  );

  // LC-PROV (#103, owner 2026-11-24): a hand archive or restore clears the member-cascade mark. The client may write
  // member_archive_provenance only to clear it, and an older app that leaves the key alone is still allowed.
  const cascadeMark = () => map({ member_id: s("child-1"), operation_id: s("member-archive-op") });
  await seedAdmin(`${root}/todos/client-archive-marked`, validTodo({ member_archive_provenance: cascadeMark() }));
  await expectLifecycleAllowed(
    "client archive of a marked Todo may clear the member-cascade mark",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive-marked`,
        archiveLifecycleFields({ member_archive_provenance: n() }),
        [...archiveLifecycleMask, "member_archive_provenance"],
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );
  await seedAdmin(`${root}/todos/client-restore-marked`, archivedLifecycleTodo({ member_archive_provenance: cascadeMark() }));
  await expectLifecycleAllowed(
    "client restore of a marked Todo may clear the member-cascade mark",
    commit([
      lifecycleCommit(
        `${root}/todos/client-restore-marked`,
        restoreLifecycleFields({ member_archive_provenance: n() }),
        [...restoreLifecycleMask, "member_archive_provenance"],
        ["updated_at"],
      ),
    ], owner.idToken),
  );
  await seedAdmin(`${root}/todos/client-archive-marked-kept`, validTodo({ member_archive_provenance: cascadeMark() }));
  await expectLifecycleAllowed(
    "client archive of a marked Todo that leaves the mark alone is still allowed (an app from before #103)",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive-marked-kept`,
        archiveLifecycleFields(),
        archiveLifecycleMask,
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );
  await seedAdmin(`${root}/todos/client-archive-forged-mark`, validTodo());
  await expectDenied(
    "client archive that writes a member-cascade mark is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-archive-forged-mark`,
        archiveLifecycleFields({ member_archive_provenance: cascadeMark() }),
        [...archiveLifecycleMask, "member_archive_provenance"],
        ["archived_at", "updated_at"],
      ),
    ], owner.idToken),
  );
  await seedAdmin(`${root}/todos/client-restore-forged-mark`, archivedLifecycleTodo());
  await expectDenied(
    "client restore that writes a member-cascade mark is denied",
    commit([
      lifecycleCommit(
        `${root}/todos/client-restore-forged-mark`,
        restoreLifecycleFields({ member_archive_provenance: cascadeMark() }),
        [...restoreLifecycleMask, "member_archive_provenance"],
        ["updated_at"],
      ),
    ], owner.idToken),
  );

  if (acceptedFailures.length > 0) throw new Error(acceptedFailures.join("\n"));
}

module.exports = { runLifecycleUpdateMatrix };
