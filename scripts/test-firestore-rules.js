#!/usr/bin/env node
// Firestore Security Rules regression tests using only emulator REST APIs.
// Run: firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 "node scripts/test-firestore-rules.js"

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
const lifecycleOperations = require("./rules-test-lifecycle-operations");
const invites = require("./rules-test-invites");
const legacyDeparture = require("./rules-test-legacy-departure");

async function main() {
  for (const childCount of [0, 2, 13, 18]) {
    const bootstrap = await signUp(`bootstrap-${childCount}`);
    const familyId = `bootstrap-${childCount}-${Date.now()}`;
    const root = `family/${familyId}`;
    const parentId = bootstrap.localId;
    const initialUser = userDoc(null, null, { uid: s(bootstrap.localId) });
    await seedAdmin(`users/${bootstrap.localId}`, initialUser);
    const writes = [
      { path: root, fields: familyDoc(bootstrap.localId) },
      { path: `${root}/members/${parentId}`, fields: bootstrapParentDoc(bootstrap.localId) },
    ];
    for (let index = 0; index < childCount; index += 1) {
      writes.push({ path: `${root}/members/child-${index}`, fields: bootstrapChildDoc() });
    }
    writes.push({
      path: `users/${bootstrap.localId}`,
      fields: { ...initialUser, family_id: s(familyId), member_id: s(parentId), updated_at: ts() },
    });
    await expectAllowed(`bootstrap with N=${childCount} children is allowed`, commit(writes, bootstrap.idToken));
    if (!await readAdmin(root) || !await readAdmin(`${root}/members/${parentId}`)
      || !await readAdmin(`users/${bootstrap.localId}`)) {
      throw new Error(`bootstrap N=${childCount}: committed graph was not readable`);
    }
    for (let index = 0; index < childCount; index += 1) {
      if (!await readAdmin(`${root}/members/child-${index}`)) {
        throw new Error(`bootstrap N=${childCount}: child ${index} was not readable`);
      }
    }
    markPassed();
    console.log(`✓ bootstrap N=${childCount} readback is complete`);
  }
  {
    const bootstrap = await signUp("bootstrap-incomplete");
    const familyId = `bootstrap-incomplete-${Date.now()}`;
    const root = `family/${familyId}`;
    await seedAdmin(`users/${bootstrap.localId}`, userDoc(null, null, { uid: s(bootstrap.localId) }));
    await expectDenied(
      "bootstrap rejects a Family without reciprocal User and canonical Parent writes",
      firestore("PATCH", root, bootstrap.idToken, familyDoc(bootstrap.localId))
    );
    if (await readAdmin(root)) throw new Error("incomplete bootstrap left a family document");
  }
  {
    const bootstrap = await signUp("bootstrap-negative");
    const familyId = `bootstrap-negative-${Date.now()}`;
    const root = `family/${familyId}`;
    const initialUser = userDoc(null, null, { uid: s(bootstrap.localId) });
    await seedAdmin(`users/${bootstrap.localId}`, initialUser);
    await expectDenied("bootstrap rejects legacy random parent member id", commit([
      { path: root, fields: familyDoc(bootstrap.localId) },
      { path: `${root}/members/legacy-parent`, fields: bootstrapParentDoc(bootstrap.localId) },
      {
        path: `users/${bootstrap.localId}`,
        fields: { ...initialUser, family_id: s(familyId), member_id: s("legacy-parent"), updated_at: ts() },
      },
    ], bootstrap.idToken));
    if (await readAdmin(root)) throw new Error("legacy random parent denial left a family document");
  }
  const owner = await signUp("owner");
  const outsider = await signUp("outsider");
  const familyUser = await signUp("family-user");
  const familyId = `rules-${Date.now()}`;
  const root = `family/${familyId}`;

  await seedAdmin(root, familyDoc(
    owner.localId,
    [],
    [owner.localId, familyUser.localId],
    [owner.localId]
  ));
  const ownerUser = userDoc(familyId, "parent-1", { uid: s(owner.localId) });
  await seedAdmin(`users/${owner.localId}`, ownerUser);
  await expectDenied("client Family membership additions require an authoritative flow", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId, outsider.localId], [owner.localId])
  ));
  await expectDenied("client Family membership updates cannot schedule deletion", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId], {
      deleted_at: ts(),
      scheduled_hard_delete_at: ts(minutesFromNow(30 * 24 * 60)),
      deletion_requested_by: s(owner.localId),
    })
  ));
  await expectAllowed("owner can create parent member", firestore("PATCH", `${root}/members/parent-1`, owner.idToken, memberDoc(owner.localId)));
  await expectAllowed("owner can create child member", firestore("PATCH", `${root}/members/child-1`, owner.idToken, memberDoc(null, "child")));
  await expectAllowed("owner can create extended member label", firestore("PATCH", `${root}/members/extended-1`, owner.idToken, memberDoc(null, "extended")));
  await expectAllowed("owner user link identifies authenticated parent member", firestore(
    "PATCH",
    `users/${owner.localId}`,
    owner.idToken,
    { ...ownerUser, updated_at: ts() }
  ));
  await expectDenied("family document with unsupported field is rejected", firestore(
    "PATCH",
    root,
    owner.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId], { household_name: s("Legacy") })
  ));
  await expectDenied("member document with unsupported field is rejected", firestore(
    "PATCH",
    `${root}/members/member-unsupported-field`,
    owner.idToken,
    memberDoc(null, "child", { legacy_avatar_url: s("https://example.invalid/avatar.png") })
  ));
  await expectDenied("non-active family user cannot add outsider user id", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId, outsider.localId], [owner.localId])
  ));
  await expectDenied("non-active family user cannot rebind family creator", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(outsider.localId, [], [owner.localId, familyUser.localId], [owner.localId])
  ));
  await expectDenied("non-active family user cannot promote parent list", firestore(
    "PATCH",
    root,
    familyUser.idToken,
    familyDoc(owner.localId, [], [owner.localId, familyUser.localId], [owner.localId, familyUser.localId])
  ));
  await expectDenied("non-active family user cannot rebind member role", firestore(
    "PATCH",
    `${root}/members/child-1`,
    familyUser.idToken,
    memberDoc(null, "parent")
  ));
  await expectDenied("non-active family user cannot rebind member user id", firestore(
    "PATCH",
    `${root}/members/child-1`,
    familyUser.idToken,
    memberDoc(familyUser.localId, "child")
  ));
  await expectDenied("active parent cannot mutate a Member role outside an authoritative flow", firestore(
    "PATCH",
    `${root}/members/child-1`,
    owner.idToken,
    memberDoc(null, "parent")
  ));
  await expectDenied("active parent cannot rebind a Member user id outside an authoritative flow", firestore(
    "PATCH",
    `${root}/members/child-1`,
    owner.idToken,
    memberDoc(owner.localId, "child")
  ));
  await expectDenied("non-member cannot write family todo", firestore("PATCH", `${root}/todos/nonmember`, outsider.idToken, validTodo()));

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
  await expectAllowed("Guide Activity retains the legacy created_by-only dotted-action form", commit([
    {
      path: `${root}/guideSubscriptions/${guideSubscriptionId}`,
      fields: atomicGuideSubscription,
    },
    {
      path: `${root}/todos/${guideTodoId}`,
      fields: atomicGuideTodo,
    },
    {
      path: `${root}/activities/${guideSubscriptionId}__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  function guideActivityCommit(subscriptionId, itemId, activityFields) {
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
      {
        path: `${root}/activities/${subscriptionId}__subscribed`,
        fields: activity({
          action: s("subscriptionSubscribed"),
          target_todo_ids: arr([s(todoId)]),
          ...activityFields,
        }),
      },
    ], owner.idToken);
  }
  await expectAllowed(
    "Guide Activity accepts canonical actor fields, action alias, and dual snapshot identity",
    guideActivityCommit("canonical-activity__child-1", "canonical-item", {
      actor_member_id: s("parent-1"),
      actor_name: s("부모"),
      after_snapshot: arr([map({ id: s("canonical-activity__child-1__canonical-item"), todo_id: s("canonical-activity__child-1__canonical-item") })]),
    })
  );
  await expectDenied(
    "Guide Activity rejects spoofed actor name",
    guideActivityCommit("spoofed-actor-name__child-1", "spoofed-name-item", {
      actor_member_id: s("parent-1"),
      actor_name: s("다른 이름"),
    })
  );
  await expectDenied(
    "Guide Activity rejects spoofed actor member",
    guideActivityCommit("spoofed-actor-member__child-1", "spoofed-member-item", {
      actor_member_id: s("child-1"),
      actor_name: s("아이"),
    })
  );
  await expectDenied(
    "Guide Activity rejects mismatched snapshot id and todo_id",
    guideActivityCommit("mismatched-snapshot__child-1", "mismatched-item", {
      after_snapshot: arr([map({ id: s("first-todo"), todo_id: s("second-todo") })]),
    })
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
    {
      path: `${root}/activities/invalid-precision-guide__child-1__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s("invalid-precision-guide__child-1__us_ca_g8_01")]),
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
    {
      path: `${root}/activities/invalid-task-type-guide__child-1__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s("invalid-task-type-guide__child-1__us_ca_g8_01")]),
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
  const transformedActivity = withServerTimestamps(activity({
    target_todo_ids: arr([s(transformedTodoId)]),
    action: s(".subscriptionSubscribed"),
  }), ["created_at"]);
  await expectAllowed("atomic Guide creation accepts server timestamp transforms", commit([
    { path: `${root}/guideSubscriptions/${transformedSubscriptionId}`, ...transformedSubscription },
    { path: `${root}/todos/${transformedTodoId}`, ...transformedTodo },
    { path: `${root}/activities/${transformedSubscriptionId}__subscribed`, ...transformedActivity },
  ], owner.idToken));
  await expectDenied("replayed Guide creation cannot mutate an existing atomic projection", commit([
    { path: `${root}/guideSubscriptions/${guideSubscriptionId}`, fields: atomicGuideSubscription },
    { path: `${root}/todos/${guideTodoId}`, fields: atomicGuideTodo },
    {
      path: `${root}/activities/${guideSubscriptionId}__subscribed`,
      fields: activity({
        action: s(".subscriptionSubscribed"),
        target_todo_ids: arr([s(guideTodoId)]),
      }),
    },
  ], owner.idToken));
  await expectDenied("standalone valid Guide subscription is denied", commit([
    {
      path: `${root}/guideSubscriptions/standalone__child-1`,
      fields: guideSubscription({
        guide_id: s("standalone"),
        guide_document_id: s("standalone"),
      }),
    },
  ], owner.idToken));
  await expectDenied("Guide subscription Activity with arbitrary ID is denied", commit([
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
  async function expectOperationDeniedWithoutTargetWrite(label, operationId, fields) {
    const targetPath = `${root}/todos/operation-zero-write-${operationId}`;
    const targetFixture = validTodo();
    await seedAdmin(targetPath, targetFixture);
    await expectDenied(label, commit([
      { path: `${root}/operations/${operationId}`, fields },
      {
        path: targetPath,
        fields: {
          ...targetFixture,
          memo: s("must-not-write"),
          updated_at: ts(),
        },
      },
    ], owner.idToken));
    const after = await readAdmin(targetPath);
    if (after == null || after.memo != null) {
      throw new Error(`${label}: denied operation wrote a target-domain Todo`);
    }
    markPassed();
    console.log(`✓ ${label} leaves zero target-domain writes`);
  }

  const ctx = { owner, outsider, familyUser, familyId, root, ownerUser };
  await lifecycleOperations.run(ctx);
  await invites.run(ctx);
  await legacyDeparture.run(ctx);

  console.log(`Firestore rules tests passed: ${getPassed()}`);
}

main()
  .catch((error) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(() => shutdown());
