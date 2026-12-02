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
  const resubscribeSubscriptionId = "resubscribe-guide__child-1";
  const unsubscribedSubscription = guideSubscription({
    guide_id: s("resubscribe-guide"),
    guide_document_id: s("resubscribe-guide"),
    unsubscribed_at: ts(new Date(Date.now() - 60000)),
    active: b(false),
  });
  await seedAdmin(`${root}/guideSubscriptions/${resubscribeSubscriptionId}`, unsubscribedSubscription);
  await expectAllowed("resubscribe clears unsubscribed_at and active", firestore(
    "PATCH",
    `${root}/guideSubscriptions/${resubscribeSubscriptionId}`,
    owner.idToken,
    { ...unsubscribedSubscription, unsubscribed_at: n(), active: b(true), updated_at: ts() }
  ));
  const activeSubscriptionId = "resubscribe-active-guide__child-1";
  const activeSubscription = guideSubscription({
    guide_id: s("resubscribe-active-guide"),
    guide_document_id: s("resubscribe-active-guide"),
    active: b(true),
  });
  await seedAdmin(`${root}/guideSubscriptions/${activeSubscriptionId}`, activeSubscription);
  await expectDenied("resubscribe cannot set active false while unsubscribed_at stays null", firestore(
    "PATCH",
    `${root}/guideSubscriptions/${activeSubscriptionId}`,
    owner.idToken,
    { ...activeSubscription, active: b(false), updated_at: ts() }
  ));
  await expectDenied("resubscribe of an active subscription is denied", firestore(
    "PATCH",
    `${root}/guideSubscriptions/${activeSubscriptionId}`,
    owner.idToken,
    { ...activeSubscription, updated_at: ts() }
  ));
  const archivedChildSubscriptionId = "resubscribe-archived-guide__child-archived";
  const archivedChildSubscription = guideSubscription({
    guide_id: s("resubscribe-archived-guide"),
    guide_document_id: s("resubscribe-archived-guide"),
    subject_member_id: s("child-archived"),
    anchor_ref: map({ owner_member_id: s("child-archived"), kind: s("school_entry_date") }),
    unsubscribed_at: ts(new Date(Date.now() - 60000)),
    active: b(false),
  });
  await seedAdmin(`${root}/members/child-archived`, {
    ...bootstrapChildDoc(),
    archived_at: ts(),
    archived_by: s("parent-1"),
  });
  await seedAdmin(`${root}/guideSubscriptions/${archivedChildSubscriptionId}`, archivedChildSubscription);
  await expectDenied("resubscribe of an archived subject is denied", firestore(
    "PATCH",
    `${root}/guideSubscriptions/${archivedChildSubscriptionId}`,
    owner.idToken,
    { ...archivedChildSubscription, unsubscribed_at: n(), active: b(true), updated_at: ts() }
  ));
  const deletedChildSubscriptionId = "resubscribe-deleted-guide__child-deleted";
  const deletedChildSubscription = guideSubscription({
    guide_id: s("resubscribe-deleted-guide"),
    guide_document_id: s("resubscribe-deleted-guide"),
    subject_member_id: s("child-deleted"),
    anchor_ref: map({ owner_member_id: s("child-deleted"), kind: s("school_entry_date") }),
    unsubscribed_at: ts(new Date(Date.now() - 60000)),
    active: b(false),
  });
  await seedAdmin(`${root}/members/child-deleted`, {
    ...bootstrapChildDoc(),
    deleted_at: ts(),
  });
  await seedAdmin(`${root}/guideSubscriptions/${deletedChildSubscriptionId}`, deletedChildSubscription);
  await expectDenied("resubscribe of a deleted subject is denied", firestore(
    "PATCH",
    `${root}/guideSubscriptions/${deletedChildSubscriptionId}`,
    owner.idToken,
    { ...deletedChildSubscription, unsubscribed_at: n(), active: b(true), updated_at: ts() }
  ));
  // M-SYNC (.agents/skills/formal-sync-scheduler/SyncScheduler.tla CreateEval) relies on this denial: a queued guideCreate
  // whose writeMissing branch writes only the Todos is refused once its subject child is archived (validGuideTodoCreate,
  // activeChildMember). The active-child control shows the Todo-only write is otherwise allowed.
  for (const [child, archived] of [["child-1", false], ["child-create-archived", true]]) {
    const createSubscriptionId = `create-writemissing-guide__${child}`;
    if (archived) {
      await seedAdmin(`${root}/members/${child}`, { ...bootstrapChildDoc(), archived_at: ts(), archived_by: s("parent-1") });
    }
    await seedAdmin(`${root}/guideSubscriptions/${createSubscriptionId}`, guideSubscription({
      guide_id: s("create-writemissing-guide"),
      guide_document_id: s("create-writemissing-guide"),
      subject_member_id: s(child),
      anchor_ref: map({ owner_member_id: s(child), kind: s("school_entry_date") }),
    }));
    const writeMissing = commit([{
      path: `${root}/todos/${createSubscriptionId}__create-item`,
      fields: validGuideTodo({
        guide_id: s("create-writemissing-guide"),
        source_guide_id: s("create-writemissing-guide"),
        source_guide_item_id: s("create-item"),
        subscription_id: s(createSubscriptionId),
        subject_member_id: s(child),
        anchor_ref: map({ owner_member_id: s(child), kind: s("school_entry_date") }),
        updated_by: s("parent-1"),
      }),
    }], owner.idToken);
    if (archived) {
      await expectDenied("M-SYNC CreateEval: a Guide Todo create for an archived child is denied", writeMissing);
    } else {
      await expectAllowed("M-SYNC CreateEval control: the same Guide Todo create for an active child is allowed", writeMissing);
    }
  }
  const guideSubscriptionId = "us_ca_grade8_events__child-1";
  const guideTodoId = `${guideSubscriptionId}__us_ca_g8_01`;
  const atomicGuideSubscription = guideSubscription();
  const atomicGuideTodo = validGuideTodo({
    subscription_id: s(guideSubscriptionId),
    updated_by: s("parent-1"),
  });
  await expectAllowed("ADR 0002 Guide subscription create stores a civil school-entry anchor", commit([{
    path: `${root}/guideSubscriptions/us_ca_kindergarten_launch__child-1`,
    fields: guideSubscription({
      guide_id: s("us_ca_kindergarten_launch"),
      guide_document_id: s("us_ca_kindergarten_launch"),
      anchor: map({
        kind: s("school_entry_date"),
        date: s("2032-09-01"),
        school_system: map({ entry_month: i(9), entry_day: i(1), birth_year_offset: i(6) }),
        entry_year: i(2032),
      }),
    }),
  }], owner.idToken));
  await expectAllowed("ADR 0002 Guide subscription with an anchor and 14 Guide Todos commit atomically", commit([
    {
      path: `${root}/guideSubscriptions/us_tx_kindergarten_launch__child-1`,
      fields: guideSubscription({
        guide_id: s("us_tx_kindergarten_launch"),
        guide_document_id: s("us_tx_kindergarten_launch"),
        anchor: map({
          kind: s("school_entry_date"),
          date: s("2031-09-01"),
          school_system: map({ entry_month: i(9), entry_day: i(1), birth_year_offset: i(6) }),
          entry_year: i(2031),
        }),
      }),
    },
    ...Array.from({ length: 14 }, (_, index) => ({
      path: `${root}/todos/us_tx_kindergarten_launch__child-1__us_tx_kg_${index}`,
      fields: validGuideTodo({
        guide_id: s("us_tx_kindergarten_launch"),
        source_guide_id: s("us_tx_kindergarten_launch"),
        source_guide_item_id: s(`us_tx_kg_${index}`),
        subscription_id: s("us_tx_kindergarten_launch__child-1"),
      }),
    })),
  ], owner.idToken));
  await expectDenied("ADR 0002 Guide subscription create rejects an anchor off the school entry day", commit([{
    path: `${root}/guideSubscriptions/us_ny_kindergarten_launch__child-1`,
    fields: guideSubscription({
      guide_id: s("us_ny_kindergarten_launch"),
      guide_document_id: s("us_ny_kindergarten_launch"),
      anchor: map({
        kind: s("school_entry_date"),
        date: s("2032-09-02"),
        school_system: map({ entry_month: i(9), entry_day: i(1), birth_year_offset: i(6) }),
        entry_year: i(2032),
      }),
    }),
  }], owner.idToken));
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
  const pinnedGuideTodo = validGuideTodo({
    source_guide_item_id: s("pinned-intent"),
    subscription_id: s("us_ca_grade8_events__child-1"),
    schedule_rule: map({ distance: map({ day: i(0) }) }),
    shift_intent: map({
      kind: s("pinned"),
      start: s("2026-06-01"),
      end: s("2026-06-01"),
      precision: s("day"),
    }),
  });
  // A minimal schedule_rule keeps this create under the emulator's 1000-expression cap.
  await expectAllowed("pinned shift intent with start and end is allowed", firestore(
    "PATCH",
    `${root}/todos/us_ca_grade8_events__child-1__pinned-intent`,
    owner.idToken,
    pinnedGuideTodo
  ));
  await expectDenied("pinned shift intent with window_start and window_end is denied", firestore(
    "PATCH",
    `${root}/todos/us_ca_grade8_events__child-1__legacy-pinned-intent`,
    owner.idToken,
    validGuideTodo({
      source_guide_item_id: s("legacy-pinned-intent"),
      subscription_id: s("us_ca_grade8_events__child-1"),
      shift_intent: map({
        kind: s("pinned"),
        window_start: s("2026-06-01"),
        window_end: s("2026-06-01"),
        precision: s("day"),
      }),
    })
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

module.exports = { run };
