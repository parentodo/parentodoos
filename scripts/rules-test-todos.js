const {
  AUTH_URL,
  FIRESTORE_URL,
  PROJECT_ID,
  DATABASE_ID,
  BASE,
  DOCUMENT_NAME_BASE,
  admin,
  adminApp,
  adminDb,
  decodeValue,
  seedAdmin,
  readAdmin,
  s,
  i,
  d,
  b,
  ts,
  arr,
  map,
  n,
  minutesFromNow,
  withServerTimestamps,
  passed,
  signUp,
  firestore,
  commit,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
  bootstrapParentDoc,
  bootstrapChildDoc,
  validTodo,
  validGuideTodo,
  guideSubscription,
  activity,
  guideOperationTodoCreate,
  operationPayload,
  operationDoc,
  markPassed,
  getPassed,
  shutdown,
} = require("./rules-test-harness");

async function run(ctx) {
  const { owner, root } = ctx;

function guideSubscriptionCommit(subscriptionId, itemId) {
  const todoId = `${subscriptionId}__${itemId}`;
  return commit([
    {
      path: `${root}/guideSubscriptions/${subscriptionId}`,
      fields: guideSubscription({
        guide_id: s(subscriptionId.split("__")[0]),
        guide_document_id: s(subscriptionId.split("__")[0]),
      }),
    },
    {
      path: `${root}/todos/${todoId}`,
      fields: validGuideTodo({
        guide_id: s(subscriptionId.split("__")[0]),
        source_guide_id: s(subscriptionId.split("__")[0]),
        source_guide_item_id: s(itemId),
        subscription_id: s(subscriptionId),
      }),
    },
  ], owner.idToken);
}


  await expectDenied("client Todo create is denied; Admin fixture remains unchanged", firestore("PATCH", `${root}/todos/todo-ok`, owner.idToken, validTodo()));
  await seedAdmin(`${root}/todos/todo-ok`, validTodo());
  const metadataTodo = validTodo();
  await seedAdmin(`${root}/todos/metadata-only`, metadataTodo);
  await expectAllowed("document-local memo metadata update remains allowed", firestore(
    "PATCH",
    `${root}/todos/metadata-only`,
    owner.idToken,
    { ...metadataTodo, memo: s("metadata-only"), updated_at: ts() }
  ));
  await expectDenied("client guide subscription write is denied", firestore("PATCH", `${root}/guideSubscriptions/birth-basic__child-1`, owner.idToken, guideSubscription()));
  const guideSubscriptionId = "us_ca_grade8_events__child-1";
  const guideTodoId = `${guideSubscriptionId}__us_ca_g8_01`;
  const atomicGuideSubscription = guideSubscription();
  const atomicGuideTodo = validGuideTodo({
    subscription_id: s(guideSubscriptionId),
    updated_by: s("parent-1"),
  });
  await expectAllowed("Guide subscription create is allowed without an activity document", commit([
    {
      path: `${root}/guideSubscriptions/${guideSubscriptionId}`,
      fields: atomicGuideSubscription,
    },
  ], owner.idToken));
  await expectAllowed(
    "Guide subscription and Guide Todo commit atomically without an activity document",
    guideSubscriptionCommit("canonical-activity__child-1", "canonical-item")
  );
  await expectDenied(
    "Guide Activity write with canonical actor fields is denied",
    firestore("PATCH", `${root}/activities/canonical-activity__child-1__subscribed`, owner.idToken, activity({
      actor_member_id: s("parent-1"),
      actor_name: s("부모"),
      after_snapshot: arr([map({ id: s("canonical-activity__child-1__canonical-item"), todo_id: s("canonical-activity__child-1__canonical-item") })]),
    }))
  );
  await expectDenied(
    "Guide Activity write with spoofed actor name is denied",
    firestore("PATCH", `${root}/activities/spoofed-actor-name__child-1__subscribed`, owner.idToken, activity({
      actor_member_id: s("parent-1"),
      actor_name: s("다른 이름"),
    }))
  );
  await expectDenied(
    "Guide Activity write with spoofed actor member is denied",
    firestore("PATCH", `${root}/activities/spoofed-actor-member__child-1__subscribed`, owner.idToken, activity({
      actor_member_id: s("child-1"),
      actor_name: s("아이"),
    }))
  );
  await expectDenied(
    "Guide Activity write with mismatched snapshot id and todo_id is denied",
    firestore("PATCH", `${root}/activities/mismatched-snapshot__child-1__subscribed`, owner.idToken, activity({
      after_snapshot: arr([map({ id: s("first-todo"), todo_id: s("second-todo") })]),
    }))
  );
  await expectDenied("Guide Todo with unsupported precision is rejected", commit([
    {
      path: `${root}/guideSubscriptions/invalid-precision-guide__child-1`,
      fields: guideSubscription({
        guide_id: s("invalid-precision-guide"),
        guide_document_id: s("invalid-precision-guide"),
      }),
    },
    {
      path: `${root}/todos/invalid-precision-guide__child-1__us_ca_g8_01`,
      fields: validGuideTodo({
        guide_id: s("invalid-precision-guide"),
        source_guide_id: s("invalid-precision-guide"),
        subscription_id: s("invalid-precision-guide__child-1"),
        precision: s("quarter"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with unsupported task type is rejected", commit([
    {
      path: `${root}/guideSubscriptions/invalid-task-type-guide__child-1`,
      fields: guideSubscription({
        guide_id: s("invalid-task-type-guide"),
        guide_document_id: s("invalid-task-type-guide"),
      }),
    },
    {
      path: `${root}/todos/invalid-task-type-guide__child-1__us_ca_g8_01`,
      fields: validGuideTodo({
        guide_id: s("invalid-task-type-guide"),
        source_guide_id: s("invalid-task-type-guide"),
        subscription_id: s("invalid-task-type-guide__child-1"),
        task_type: s("unsupported_task_type"),
      }),
    },
  ], owner.idToken));
  const transformedSubscriptionId = "timestamp-guide__child-1";
  const transformedTodoId = `${transformedSubscriptionId}__timestamp-item`;
  const transformedSubscription = withServerTimestamps(guideSubscription({
    guide_id: s("timestamp-guide"),
    guide_document_id: s("timestamp-guide"),
  }), ["subscribed_at", "created_at", "updated_at"]);
  const transformedTodo = withServerTimestamps(validGuideTodo({
    guide_id: s("timestamp-guide"),
    source_guide_id: s("timestamp-guide"),
    source_guide_item_id: s("timestamp-item"),
    subscription_id: s(transformedSubscriptionId),
  }), ["updated_at"]);
  await expectAllowed("atomic Guide creation accepts server timestamp transforms", commit([
    { path: `${root}/guideSubscriptions/${transformedSubscriptionId}`, ...transformedSubscription },
    { path: `${root}/todos/${transformedTodoId}`, ...transformedTodo },
  ], owner.idToken));
  await expectDenied("replayed Guide subscription cannot change an existing projection", commit([
    { path: `${root}/guideSubscriptions/${guideSubscriptionId}`, fields: guideSubscription({ guide_version: i(2) }) },
    { path: `${root}/todos/${guideTodoId}`, fields: atomicGuideTodo },
  ], owner.idToken));
  await expectAllowed("standalone valid Guide subscription create is allowed", commit([
    {
      path: `${root}/guideSubscriptions/standalone__child-1`,
      fields: guideSubscription({
        guide_id: s("standalone"),
        guide_document_id: s("standalone"),
      }),
    },
  ], owner.idToken));
  await expectDenied("activity document create with arbitrary ID is denied", commit([
    {
      path: `${root}/activities/arbitrary-activity-id`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with wrong deterministic ID is denied", commit([
    {
      path: `${root}/todos/wrong-guide-todo-id`,
      fields: atomicGuideTodo,
    },
  ], owner.idToken));
  await expectDenied("Guide Todo with child actor is denied", commit([
    {
      path: `${root}/todos/${guideSubscriptionId}__wrong-actor`,
      fields: validGuideTodo({
        subscription_id: s(guideSubscriptionId),
        source_guide_item_id: s("wrong-actor"),
        updated_by: s("child-1"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide Todo without matching subscription is denied", commit([
    {
      path: `${root}/todos/missing-subscription__us_ca_g8_01`,
      fields: validGuideTodo({
        subscription_id: s("missing-subscription"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide subscription with mismatched guide document ID is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/mismatched-guide-document`,
    owner.idToken,
    guideSubscription({ guide_document_id: s("other-guide") })
  ));
  await expectDenied("guide subscription with unsupported field is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/birth-basic__child-1-unsupported`,
    owner.idToken,
    guideSubscription({ legacy_guide_item_id: s("legacy-rule") })
  ));
  await expectDenied("client guide todo create with schedule rule is denied", firestore("PATCH", `${root}/todos/guide-ok`, owner.idToken, validGuideTodo()));
  await expectDenied("client guide todo with week-of-month target is denied", firestore(
    "PATCH",
    `${root}/todos/guide-week-of-month`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_10"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(8), month: i(8) }),
        target: map({ weekOfMonth: i(2) }),
        windowDuration: map({ day: i(7) }),
      }),
    })
  ));
  await expectDenied("client schedule rule with minimum interval is denied", firestore(
    "PATCH",
    `${root}/todos/guide-min-interval`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_11"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(1), weekOfYear: i(2), day: i(3) }),
        target: map({ month: i(5), day: i(15) }),
        windowDuration: s("mid"),
        minIntervalFromPrevious: map({ day: i(14) }),
      }),
    })
  ));
  await expectDenied("min-interval guide todo cannot be shifted earlier through direct rules path", firestore(
    "PATCH",
    `${root}/todos/guide-min-interval`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_11"),
      window_start: s("2026-05-15"),
      window_end: s("2026-05-22"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(1), weekOfYear: i(2), day: i(3) }),
        target: map({ month: i(5), day: i(15) }),
        windowDuration: s("mid"),
        minIntervalFromPrevious: map({ day: i(14) }),
      }),
    })
  ));
  await expectDenied("client schedule rule with snake_case aliases is denied", firestore(
    "PATCH",
    `${root}/todos/guide-snake-case-schedule`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("us_ca_g8_12"),
      schedule_rule: map({
        calendar: s("gregorian"),
        distance: map({ year: i(2), week_of_year: i(1), day: i(4) }),
        target: map({ week_of_month: i(3), day: i(2) }),
        window_duration: map({ day: i(5) }),
        min_interval_from_previous: map({ month: i(1) }),
      }),
    })
  ));
  await expectDenied("guide todo with schedule rule but no anchor ref is rejected", firestore(
    "PATCH",
    `${root}/todos/guide-no-anchor`,
    owner.idToken,
    validGuideTodo({ anchor_ref: n() })
  ));
  await expectDenied("anchor offset todo without anchor ref is rejected", firestore(
    "PATCH",
    `${root}/todos/offset-no-anchor`,
    owner.idToken,
    validTodo({
      anchor_offset: map({ day: i(3) }),
      shift_intent: map({ kind: s("none") }),
    })
  ));
  await expectDenied("guide subscription without anchor ref is rejected", firestore(
    "PATCH",
    `${root}/guideSubscriptions/birth-basic__child-1-no-anchor`,
    owner.idToken,
    guideSubscription({ anchor_ref: n() })
  ));
  await expectDenied("client activity append is denied", firestore("PATCH", `${root}/activities/act-1`, owner.idToken, activity()));
  await expectDenied("client activity append remains denied", firestore(
    "PATCH",
    `${root}/activities/act-2`,
    owner.idToken,
    activity({ action: s(".todoDone"), target_todo_ids: arr([s("todo-ok"), s("todo-done")]) })
  ));
  await seedAdmin(`${root}/activities/act-1`, activity());
  await seedAdmin(
    `${root}/activities/act-2`,
    activity({ action: s(".todoDone"), target_todo_ids: arr([s("todo-ok"), s("todo-done")]) })
  );
  await expectDenied("activity with unsupported top-level field is rejected", firestore(
    "PATCH",
    `${root}/activities/act-unsupported-field`,
    owner.idToken,
    activity({ occurred_at: ts() })
  ));
  await expectDenied("activity update of existing first entry is rejected", firestore(
    "PATCH",
    `${root}/activities/act-1`,
    owner.idToken,
    activity({ action: s(".todoShifted") })
  ));
  await expectDenied("activity update of existing second entry is rejected", firestore(
    "PATCH",
    `${root}/activities/act-2`,
    owner.idToken,
    activity({ action: s(".todoUndone") })
  ));
  await expectDenied("activity delete of existing first entry is rejected", firestore("DELETE", `${root}/activities/act-1`, owner.idToken));
  await expectDenied("activity delete of existing second entry is rejected", firestore("DELETE", `${root}/activities/act-2`, owner.idToken));
  await expectDenied("activity without actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-no-actor`,
    owner.idToken,
    activity({ created_by: n() })
  ));
  await expectDenied("activity missing actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-missing-actor`,
    owner.idToken,
    activity({ created_by: undefined })
  ));
  await expectDenied("activity with empty actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-empty-actor`,
    owner.idToken,
    activity({ created_by: s("") })
  ));
  await expectDenied("activity with non-string actor member id is rejected", firestore(
    "PATCH",
    `${root}/activities/act-non-string-actor`,
    owner.idToken,
    activity({ created_by: i(1) })
  ));
  await expectDenied("activity with non-timestamp created_at is rejected", firestore(
    "PATCH",
    `${root}/activities/act-created-at-type`,
    owner.idToken,
    activity({ created_at: s("2026-06-01") })
  ));
  await expectDenied("legacy activity shape is rejected", firestore("PATCH", `${root}/activities/act-legacy`, owner.idToken, {
    todo_id: s("todo-ok"),
    kind: s("created"),
    occurred_at: ts(),
  }));
  // REQ-004/005/015: durable operation ABI, state machine, and family isolation.
}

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

  if (acceptedFailures.length > 0) throw new Error(acceptedFailures.join("\n"));
}

module.exports = { run, runLifecycleUpdateMatrix };
