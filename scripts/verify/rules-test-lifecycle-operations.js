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
  const { owner, outsider, familyUser, root } = ctx;

  const operationTypes = [
    "guideCreate",
    "statusTransition",
    "scheduleShift",
    "customTodoCreate",
    "softDeleteTodo",
    "archiveTodo",
    "restoreTodo",
    "undoDeleteTodo",
    "permanentlyDeleteTodo",
    "guideUnsubscribe",
    "guideUpgrade",
  ];
  for (const [index, type] of operationTypes.entries()) {
    await expectAllowed(
      `REQ-004 REQ-005 active parent creates queued ${type} operation`,
      firestore(
        "PATCH",
        `${root}/operations/valid-${index}`,
        owner.idToken,
        operationDoc(type, owner.localId)
      )
    );
  }
  // TodoMutationOperationPayloadEncoder writes expected_subscription_updated_at on every
  // guideUnsubscribe and guideUpgrade payload, as a timestamp or null. Rules that left it out
  // of the key list denied every one of these operations the app queued.
  const appGuidePayload = (type, value) => map({
    ...operationPayload(type, "parent-1").mapValue.fields,
    expected_subscription_updated_at: value,
  });
  for (const type of ["guideUnsubscribe", "guideUpgrade"]) {
    for (const [label, value] of [["timestamp", ts("2026-11-16T12:09:06.000Z")], ["null", n()]]) {
      await expectAllowed(
        `REQ-004 REQ-005 active parent creates the app's ${type} operation with a ${label} expected_subscription_updated_at`,
        firestore(
          "PATCH",
          `${root}/operations/app-${type}-${label}`,
          owner.idToken,
          operationDoc(type, owner.localId, "parent-1", { payload: appGuidePayload(type, value) })
        )
      );
    }
    await expectDenied(
      `REQ-004 REQ-005 ${type} operation rejects a non-timestamp expected_subscription_updated_at`,
      firestore(
        "PATCH",
        `${root}/operations/app-${type}-string`,
        owner.idToken,
        operationDoc(type, owner.localId, "parent-1", { payload: appGuidePayload(type, s("2026-11-16")) })
      )
    );
  }
  const schoolAnchor = (overrides = {}) => map({
    kind: s("school_entry_date"),
    date: s("2031-09-01"),
    school_system: map({ entry_month: i(9), entry_day: i(1), birth_year_offset: i(6) }),
    entry_year: i(2031),
    ...overrides,
  });
  const guideCreateWithAnchor = (anchor) => operationDoc("guideCreate", owner.localId, "parent-1", {
    payload: map({ ...operationPayload("guideCreate").mapValue.fields, anchor }),
  });
  await expectAllowed("ADR 0002 guideCreate accepts a civil school-entry anchor", firestore(
    "PATCH", `${root}/operations/guide-anchor-valid`, owner.idToken, guideCreateWithAnchor(schoolAnchor())
  ));
  await expectOperationDeniedWithoutTargetWrite(root, owner,
    "ADR 0002 guideCreate rejects a non-map anchor",
    "guide-anchor-non-map",
    guideCreateWithAnchor(s("2031-09-01"))
  );
  const statusTransitionPayload = (occurredOn, overrides = {}) => map({
    ...operationPayload("statusTransition", "parent-1").mapValue.fields,
    ...(occurredOn === undefined ? {} : { occurred_on: occurredOn }),
    ...overrides,
  });
  for (const [name, occurredOn, overrides] of [
    ["missing", undefined, {}],
    ["null", n(), {}],
    ["canonical date", s("2026-06-01"), { from: s("done"), to: s("pending") }],
  ]) {
    await expectAllowed(
      `REQ-005 status transition accepts ${name} occurred_on`,
      firestore(
        "PATCH",
        `${root}/operations/status-occurred-on-${name.replaceAll(" ", "-")}`,
        owner.idToken,
        operationDoc("statusTransition", owner.localId, "parent-1", {
          payload: statusTransitionPayload(occurredOn, overrides),
        })
      )
    );
  }
  for (const [name, occurredOn] of [
    ["non-string", i(1)],
    ["timestamp", ts()],
    ["non-canonical format", s("2026-6-01")],
    ["invalid month", s("2026-13-01")],
  ]) {
    await expectDenied(
      `REQ-005 status transition rejects ${name} occurred_on`,
      firestore(
        "PATCH",
        `${root}/operations/status-invalid-occurred-on-${name.replaceAll(" ", "-")}`,
        owner.idToken,
        operationDoc("statusTransition", owner.localId, "parent-1", {
          payload: statusTransitionPayload(occurredOn),
        })
      )
    );
  }
  await expectAllowed(
    "REQ-004 REQ-005 same-family member reads an operation",
    firestore("GET", `${root}/operations/valid-0`, familyUser.idToken)
  );
  await expectDenied(
    "REQ-015 non-member cannot read a family operation",
    firestore("GET", `${root}/operations/valid-0`, outsider.idToken)
  );

  const operationDrainer = await signUp("operation-drainer");
  await seedAdmin(root, familyDoc(
    owner.localId,
    [],
    [owner.localId, familyUser.localId, operationDrainer.localId],
    [owner.localId, operationDrainer.localId]
  ));
  await expectAllowed("REQ-005 active parent can create second drainer Member", firestore(
    "PATCH",
    `${root}/members/operation-drainer`,
    owner.idToken,
    memberDoc(operationDrainer.localId)
  ));
  const drainableOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 actor creates queued operation",
    firestore(
      "PATCH",
      `${root}/operations/drainable`,
      owner.idToken,
      drainableOperation
    )
  );
  await expectDenied(
    "REQ-005 peer active parent cannot acknowledge another actor's queued operation",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("acknowledged"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], operationDrainer.idToken)
  );
  await expectAllowed(
    "REQ-005 operation actor may acknowledge its queued operation",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("acknowledged"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  const incrementingAcknowledgement = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 actor creates queued operation for acknowledgement attempt matrix",
    firestore(
      "PATCH",
      `${root}/operations/acknowledge-increment`,
      owner.idToken,
      incrementingAcknowledgement
    )
  );
  await expectDenied(
    "REQ-005 acknowledgement that increments attempt_count is denied",
    commit([{
      path: `${root}/operations/acknowledge-increment`,
      fields: {
        state: s("acknowledged"),
        attempt_count: i(1),
        last_error_code: n(),
      },
      updateMask: ["state", "attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 acknowledged operation is immutable",
    commit([{
      path: `${root}/operations/drainable`,
      fields: { last_error_code: s("schema") },
      updateMask: ["last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 terminal operation client deletion is denied",
    firestore("DELETE", `${root}/operations/drainable`, owner.idToken)
  );

  const retryOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for retry state matrix",
    firestore("PATCH", `${root}/operations/retry`, owner.idToken, retryOperation)
  );
  await expectAllowed(
    "REQ-005 queued retry increments attempt and uses server request time",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(1),
        last_error_code: s("network"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry rejects attempt jumps",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(3),
        last_error_code: s("server"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry rejects non-retry error codes",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(2),
        last_error_code: s("schema"),
      },
      updateMask: ["attempt_count", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued retry requires request-time updated_at",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        attempt_count: i(2),
        last_error_code: s("server"),
        updated_at: ts("2020-01-01T00:00:00.000Z"),
      },
      updateMask: ["attempt_count", "last_error_code", "updated_at"],
    }], owner.idToken)
  );

  const rejectedOperation = operationDoc("statusTransition", owner.localId);
  await expectAllowed(
    "REQ-005 creates queued operation for rejection state matrix",
    firestore("PATCH", `${root}/operations/rejected`, owner.idToken, rejectedOperation)
  );
  await expectAllowed(
    "REQ-005 queued operation transitions once to rejected",
    commit([{
      path: `${root}/operations/rejected`,
      fields: {
        state: s("rejected"),
        last_error_code: s("schema"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 rejected operation cannot return to queued",
    commit([{
      path: `${root}/operations/rejected`,
      fields: {
        state: s("queued"),
        last_error_code: n(),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 acknowledged operation cannot transition to rejected",
    commit([{
      path: `${root}/operations/drainable`,
      fields: {
        state: s("rejected"),
        last_error_code: s("schema"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued operation rejects unknown state transitions",
    commit([{
      path: `${root}/operations/retry`,
      fields: { state: s("inFlight") },
      updateMask: ["state"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued acknowledgement rejects an error code",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        state: s("acknowledged"),
        last_error_code: s("server"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );
  await expectDenied(
    "REQ-005 queued rejection rejects a retry-only error code",
    commit([{
      path: `${root}/operations/retry`,
      fields: {
        state: s("rejected"),
        last_error_code: s("network"),
      },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], owner.idToken)
  );

  const schemaVersions = [
    ["boolean", b(true)],
    ["string", s("1")],
    ["float", d(1)],
    ["null", n()],
    ["missing", undefined],
    ["zero", i(0)],
    ["above-one", i(2)],
  ];
  for (const [name, schemaVersion] of schemaVersions) {
    await expectOperationDeniedWithoutTargetWrite(root, owner, 
      `REQ-005 REQ-015 rejects ${name} schema_version with zero target writes`,
      `schema-${name}`,
      operationDoc("statusTransition", owner.localId, "parent-1", {
        schema_version: schemaVersion,
      })
    );
  }

  for (const field of [
    "type",
    "actor_uid",
    "actor_member_id",
    "payload",
    "created_at",
    "state",
    "attempt_count",
    "last_error_code",
    "updated_at",
  ]) {
    await expectOperationDeniedWithoutTargetWrite(root, owner, 
      `REQ-005 REQ-015 rejects missing required ${field}`,
      `missing-${field}`,
      operationDoc("statusTransition", owner.localId, "parent-1", { [field]: undefined })
    );
  }
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects unknown closed operation type",
    "unknown-type",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      type: s("unknownOperation"),
      payload: map({}),
    })
  );
  for (const [name, fields] of [
    ["non-string actor_uid", { actor_uid: i(1) }],
    ["non-string actor_member_id", { actor_member_id: i(1) }],
    ["non-map payload", { payload: s("not-a-map") }],
    ["non-timestamp created_at", { created_at: s("2026-06-01") }],
    ["non-queued creation state", { state: s("acknowledged") }],
    ["non-integer attempt_count", { attempt_count: b(false) }],
    ["non-string last_error_code", { last_error_code: i(1) }],
    ["non-timestamp updated_at", { updated_at: s("2026-06-01") }],
  ]) {
    await expectOperationDeniedWithoutTargetWrite(root, owner, 
      `REQ-005 REQ-015 rejects ${name}`,
      `typed-${name.replaceAll(" ", "-")}`,
      operationDoc("statusTransition", owner.localId, "parent-1", fields)
    );
  }

  for (const [index, type] of operationTypes.entries()) {
    await expectOperationDeniedWithoutTargetWrite(root, owner, 
      `REQ-005 REQ-015 rejects empty ${type} payload`,
      `empty-payload-${index}`,
      operationDoc(type, owner.localId, "parent-1", { payload: map({}) })
    );
  }
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects guideCreate snapshot without deterministic fields",
    "guide-snapshot",
    operationDoc("guideCreate", owner.localId, "parent-1", {
      payload: map({
        guide_id: s("operation-guide"),
        guide_version: i(1),
        subject_member_id: s("child-1"),
        anchor_date: ts(),
        subscription_id: s("operation-guide__child-1"),
        activity_id: s("operation-guide__child-1__subscribed"),
        todo_creates: arr([map(guideOperationTodoCreate({ id: s("wrong-id") }))]),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects status payload with closed-state self transition",
    "status-self-transition",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        from: s("pending"),
        to: s("pending"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
      }),
    })
  );
  await expectAllowed(
    "REQ-005 status transition accepts canonical occurred_on",
    firestore(
      "PATCH",
      `${root}/operations/status-occurred-on`,
      owner.idToken,
      operationDoc("statusTransition", owner.localId, "parent-1", {
        payload: map({
          todo_id: s("todo-ok"),
          from: s("pending"),
          to: s("done"),
          actor_member_id: s("parent-1"),
          expected_updated_at: ts(),
          occurred_on: s("2026-06-01"),
        }),
      })
    )
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects non-canonical occurred_on",
    "status-invalid-occurred-on",
    operationDoc("statusTransition", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        from: s("pending"),
        to: s("done"),
        actor_member_id: s("parent-1"),
        expected_updated_at: ts(),
        occurred_on: s("06/01/2026"),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects schedule payload with duplicate affected Todo IDs",
    "schedule-duplicates",
    operationDoc("scheduleShift", owner.localId, "parent-1", {
      payload: map({
        target_todo_id: s("todo-ok"),
        affected_todo_ids: arr([s("todo-ok"), s("todo-ok")]),
        offset: map({ day: i(1) }),
        actor_member_id: s("parent-1"),
        expected_updated_at_by_todo_id: map({ "todo-ok": ts() }),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects custom Todo member outside the family",
    "custom-foreign-member",
    operationDoc("customTodoCreate", owner.localId, "parent-1", {
      payload: map({
        title: s("Operation custom Todo"),
        member_ids: arr([s("foreign-member")]),
        subject_kind: s("member"),
        guide_id: n(),
        window_start: s("2026-06-01"),
        window_end: s("2026-06-01"),
        precision: s("day"),
        due_at: n(),
        actor_member_id: s("parent-1"),
      }),
    })
  );
  // The client queues the choice it made (selection / today / first weekday) so a late drain can
  // re-resolve the same window. Production carries them; this pins that the rules accept them.
  await expectAllowed(
    "REQ-004 custom Todo create operation carries the client selection envelope",
    firestore(
      "PATCH",
      `${root}/operations/custom-selection`,
      owner.idToken,
      operationDoc("customTodoCreate", owner.localId, "parent-1", {
        payload: map({
          title: s("Operation custom Todo"),
          member_ids: arr([]),
          subject_kind: s("family"),
          guide_id: n(),
          window_start: s("2026-11-07"),
          window_end: s("2026-11-07"),
          precision: s("day"),
          due_at: n(),
          actor_member_id: s("parent-1"),
          selection: map({ kind: s("today") }),
          today: s("2026-11-07"),
          first_weekday: i(1),
        }),
      })
    )
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-004 rejects a custom Todo create operation with an out-of-range first weekday",
    "custom-bad-weekday",
    operationDoc("customTodoCreate", owner.localId, "parent-1", {
      payload: map({
        title: s("Operation custom Todo"),
        member_ids: arr([]),
        subject_kind: s("family"),
        guide_id: n(),
        window_start: s("2026-11-07"),
        window_end: s("2026-11-07"),
        precision: s("day"),
        due_at: n(),
        actor_member_id: s("parent-1"),
        selection: map({ kind: s("today") }),
        today: s("2026-11-07"),
        first_weekday: i(9),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects lifecycle payload without expected timestamp",
    "lifecycle-revision",
    operationDoc("archiveTodo", owner.localId, "parent-1", {
      payload: map({
        todo_id: s("todo-ok"),
        actor_member_id: s("parent-1"),
        expected_updated_at: s("not-a-timestamp"),
      }),
    })
  );
  await expectOperationDeniedWithoutTargetWrite(root, owner, 
    "REQ-005 REQ-015 rejects guide upgrade without increasing target version",
    "guide-upgrade-version",
    operationDoc("guideUpgrade", owner.localId, "parent-1", {
      payload: map({
        subscription_id: s("us_ca_grade8_events__child-1"),
        subject_member_id: s("child-1"),
        guide_id: s("us_ca_grade8_events"),
        guide_version: i(1),
        to_version: i(1),
        actor_member_id: s("parent-1"),
      }),
    })
  );

}

module.exports = { run };
