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
  expectOperationDeniedWithoutTargetWrite,
} = require("./rules-test-harness");

async function run(ctx) {
  const { owner, outsider, familyUser, familyId, root } = ctx;

  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects non-member operation actor",
    "outsider-actor",
    operationDoc("statusTransition", outsider.localId, "parent-1")
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects actor_member_id from another family",
    "foreign-actor-member",
    operationDoc("statusTransition", owner.localId, "foreign-parent", {
      payload: operationPayload("statusTransition", "foreign-parent"),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects payload actor_member_id mismatch",
    "payload-actor-mismatch",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: operationPayload("statusTransition", "child-1"),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects forged actor_uid from an otherwise active parent",
    "forged-actor-uid",
    operationDoc("statusTransition", outsider.localId)
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects queued creation by a non-active family user",
    "inactive-family-user",
    operationDoc("statusTransition", familyUser.localId)
  );

  const foreignOperationFamily = `foreign-operation-${Date.now()}`;
  await seedAdmin(
    `family/${foreignOperationFamily}/todos/foreign-todo`,
    validTodo()
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-015 rejects cross-family Todo target with zero target-domain writes",
    "cross-family-target",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("foreign-todo"),
        from: s("pending"),
        to: s("done"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
      }),
    })
  );

  const immutableOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for immutable identity checks",
    firestore("PATCH", `${root}/operations/immutable`, owner.idToken, immutableOperation)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable actor mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { actor_uid: s(outsider.localId) },
      updateMask: ["actor_uid"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable payload mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: {
        payload: map({
          todo_id: s("todo-ok"),
          from: s("pending"),
          to: s("skipped"),
          actor_member_id: s("parent-1"),
          expected_updated_at: ts(),
        }),
      },
      updateMask: ["payload"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable created_at mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { created_at: ts("2020-01-01T00:00:00.000Z") },
      updateMask: ["created_at"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable schema_version mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { schema_version: i(2) },
      updateMask: ["schema_version"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable type mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { type: s("archiveTodo") },
      updateMask: ["type"],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 REQ-015 rejects immutable actor_member_id mutation",
    commit([{
      path: `${root}/operations/immutable`,
      fields: { actor_member_id: s("child-1") },
      updateMask: ["actor_member_id"],
    }], owner.idToken)
  );

  const invitePath = `${root}/invites/operation-rules-invite`;
  const inviteFixture = {
    token: s("operation-rules-token"),
    short_code: s("123456"),
    family_id: s(familyId),
    created_by: s(owner.localId),
    expires_at: ts(minutesFromNow(60)),
    used: b(false),
    used_by: n(),
    created_at: ts(),
    updated_at: ts(),
  };
  await expectDenied(
    "REQ-015 client Invite create is denied",
    firestore("PATCH", invitePath, owner.idToken, inviteFixture)
  );
  await seedAdmin(invitePath, inviteFixture);
  await expectDenied(
    "REQ-015 client Invite reads are denied",
    firestore("GET", invitePath, outsider.idToken)
  );
  await expectDenied(
    "REQ-015 client Invite update is denied while callable/Admin accept remains available",
    firestore("PATCH", invitePath, owner.idToken, {
      ...inviteFixture,
      used: b(true),
      used_by: s(owner.localId),
      updated_at: ts(),
    })
  );

  await expectDenied("invalid status is rejected", firestore("PATCH", `${root}/todos/bad-status`, owner.idToken, validTodo({ status: s("open") })));
  await expectDenied("todo without updated_by is rejected", firestore("PATCH", `${root}/todos/bad-updated-by`, owner.idToken, validTodo({ updated_by: undefined })));
  await expectDenied("todo with empty updated_by is rejected", firestore("PATCH", `${root}/todos/bad-empty-updated-by`, owner.idToken, validTodo({ updated_by: s("") })));
  await expectDenied("todo with non-timestamp updated_at is rejected", firestore("PATCH", `${root}/todos/bad-updated-at-type`, owner.idToken, validTodo({ updated_at: s("2026-06-01") })));
  await expectDenied("todo update without updated_by is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ updated_by: undefined })
  ));
  await expectDenied("todo update with non-timestamp updated_at is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ updated_at: s("2026-06-01") })
  ));
  await expectDenied("done todo without completed_by is rejected", firestore("PATCH", `${root}/todos/bad-done-actor`, owner.idToken, validTodo({ status: s("done"), completed_at: ts() })));
  await expectDenied("done todo update without completed_by is rejected", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: ts() })
  ));
  await expectDenied("done todo with empty completed_by is rejected", firestore("PATCH", `${root}/todos/bad-empty-completed-by`, owner.idToken, validTodo({ status: s("done"), completed_at: ts(), completed_by: s("") })));
  await expectDenied("done todo with non-timestamp completed_at is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-completed-at-type`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: s("2026-06-01"), completed_by: s("parent-1") })
  ));
  await expectDenied("todo with only completed_by is rejected", firestore("PATCH", `${root}/todos/bad-completion-pair`, owner.idToken, validTodo({ completed_by: s("parent-1") })));
  await expectDenied("pending todo with completion timestamp and actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-completion-pair`,
    owner.idToken,
    validTodo({ completed_at: ts(), completed_by: s("parent-1") })
  ));
  await seedAdmin(`${root}/todos/todo-done`, validTodo());
  await expectDenied("client status update is denied", firestore(
    "PATCH",
    `${root}/todos/todo-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("member subject without member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-1`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: n() })));
  await expectDenied("family subject with member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-2`, owner.idToken, validTodo({ subject_kind: s("family"), subject_member_id: s("child-1") })));
  await expectDenied("member subject with empty member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-empty-member`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: s("") })));
  await expectDenied("member subject with non-string member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-non-string-member`, owner.idToken, validTodo({ subject_kind: s("member"), subject_member_id: i(1) })));
  await expectDenied("undetermined subject with member id is rejected", firestore("PATCH", `${root}/todos/bad-subject-undetermined-member`, owner.idToken, validTodo({ subject_kind: s("undetermined"), subject_member_id: s("child-1") })));
  await expectDenied("unknown subject kind is rejected", firestore("PATCH", `${root}/todos/bad-subject-kind`, owner.idToken, validTodo({ subject_kind: s("household"), subject_member_id: n() })));
  await expectDenied("null subject kind is rejected", firestore("PATCH", `${root}/todos/bad-subject-null-kind`, owner.idToken, validTodo({ subject_kind: n(), subject_member_id: n() })));
  await expectDenied("client todo write with undetermined subject is denied", firestore("PATCH", `${root}/todos/todo-undetermined-subject`, owner.idToken, validTodo({ subject_kind: s("undetermined"), subject_member_id: n() })));
  await expectDenied("todo with unsupported top-level field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-unsupported-field`,
    owner.idToken,
    validTodo({ legacy_visibility: arr([s("parent-1")]) })
  ));
  await expectDenied("floating todo without pinned shift intent is rejected", firestore("PATCH", `${root}/todos/bad-source`, owner.idToken, validTodo({ shift_intent: map({ kind: s("none") }) })));
  await expectDenied("forbidden DateComponents field is rejected", firestore("PATCH", `${root}/todos/bad-date-components`, owner.idToken, validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ hour: i(1) }) }) })));
  await expectDenied("DateComponents value with non-integer field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-date-components-value`,
    owner.idToken,
    validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: s("1") }) }) })
  ));
  await expectDenied("schedule rule with unsupported distance field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-distance-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ hour: i(1) }) }) })
  ));
  await expectDenied("schedule rule with non-map distance is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-distance-type`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: s("one-month") }) })
  ));
  await expectDenied("schedule rule with unsupported target field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-target-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), target: map({ minute: i(30) }) }) })
  ));
  await expectDenied("schedule rule with unsupported window duration field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-window-duration-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), windowDuration: map({ second: i(30) }) }) })
  ));
  await expectDenied("schedule rule with unsupported window duration label is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-window-duration-label`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), windowDuration: s("soon") }) })
  ));
  await expectDenied("schedule rule with unsupported min interval field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-min-interval-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), minIntervalFromPrevious: map({ nanosecond: i(1) }) }) })
  ));
  await expectDenied("schedule rule with non-integer snake_case min interval is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-snake-min-interval-value`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), min_interval_from_previous: map({ day: s("14") }) }) })
  ));
  await expectDenied("schedule rule with unknown field is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-unknown-field`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("gregorian"), distance: map({ month: i(1) }), weekday: i(1) }) })
  ));
  await expectDenied("schedule rule with non-map value is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-type`,
    owner.idToken,
    validGuideTodo({ schedule_rule: s("monthly") })
  ));
  await expectDenied("schedule rule with unsupported calendar is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-schedule-calendar`,
    owner.idToken,
    validGuideTodo({ schedule_rule: map({ calendar: s("iso8601"), distance: map({ month: i(1) }) }) })
  ));
  await expectDenied("archived status without purge deadline is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-missing-purge`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: n(), previous_status: s("pending") })
  ));
  await expectDenied("archived status with archive actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-actor`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), archived_by: s("parent-1"), previous_status: s("pending") })
  ));
  await expectDenied("archived status with archive timestamp is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-time`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), archived_at: ts(), previous_status: s("pending") })
  ));
  await expectDenied("archived status with deleted timestamp is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-deleted-at`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), deleted_at: ts(), previous_status: s("pending") })
  ));
  await expectDenied("archived status without previous_status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-archive-missing-previous`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), previous_status: n() })
  ));
  await expectDenied("pending todo with archive timestamp and actor is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-archive-fields`,
    owner.idToken,
    validTodo({ archived_at: ts(), archived_by: s("parent-1") })
  ));
  await expectDenied("deleted status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-delete`,
    owner.idToken,
    validTodo({ status: s("deleted"), deleted_at: ts(), pending_purge_at: ts(minutesFromNow(5)), previous_status: s("pending") })
  ));
  await expectDenied("pending todo with deleted lifecycle fields is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-delete-fields`,
    owner.idToken,
    validTodo({ deleted_at: ts(), pending_purge_at: ts(minutesFromNow(5)) })
  ));
  await expectDenied("pending todo with previous_status is rejected", firestore(
    "PATCH",
    `${root}/todos/bad-pending-previous-status`,
    owner.idToken,
    validTodo({ previous_status: s("pending") })
  ));

  for (const field of ["assigned_member_id", "user_delta_days", "guide_item_id", "due_at"]) {
    const legacy = validTodo({ [field]: field === "user_delta_days" ? i(1) : field === "due_at" ? ts() : s("legacy") });
    await expectDenied(`legacy todo field ${field} is rejected`, firestore("PATCH", `${root}/todos/legacy-${field}`, owner.idToken, legacy));
  }

  await expectDenied("client archived todo write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-archived`,
    owner.idToken,
    validTodo({ status: s("archived"), pending_purge_at: ts(minutesFromNow(30 * 24 * 60)), previous_status: s("pending") })
  ));
  await seedAdmin(
    `${root}/todos/todo-archived`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending")
    })
  );
  await expectDenied("archived todo cannot jump directly to done", firestore(
    "PATCH",
    `${root}/todos/todo-archived`,
    owner.idToken,
    validTodo({ status: s("done"), completed_at: ts(), completed_by: s("parent-1") })
  ));

}

module.exports = { run };
