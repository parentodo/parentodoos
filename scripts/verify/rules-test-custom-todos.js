// Custom Todo client-write matrix. The client writes `family/{familyId}/todos/{custom-<40 hex>}`
// from the window returned by the `resolveCustomTodoWindow` callable; the server-only receipt in
// `customTodoReceipts/{todoId}` is the proof of that resolution.
const {
  seedAdmin,
  s,
  i,
  ts,
  map,
  n,
  minutesFromNow,
  commit,
  firestore,
  expectAllowed,
  expectDenied,
  signUp,
  familyDoc,
  memberDoc,
  userDoc,
  validGuideTodo,
} = require("./rules-test-harness");
const { digest } = require("../../functions/src/lifecycle-operations");

function customTodoId(operationId, subjectMemberId) {
  return `custom-${digest({ operationId, subjectMemberId }).slice(0, 40)}`;
}

function customReceipt({
  actorMemberId = "parent-1",
  subjectMemberId = null,
  windowStart = "2026-11-07",
  windowEnd = "2026-11-07",
  precision = "day",
  dueAt = null,
  expiresAt = minutesFromNow(60),
} = {}) {
  return {
    actor_member_id: s(actorMemberId),
    subject_kind: subjectMemberId == null ? s("family") : s("member"),
    subject_member_id: subjectMemberId == null ? n() : s(subjectMemberId),
    window_start: s(windowStart),
    window_end: s(windowEnd),
    precision: s(precision),
    due_at: dueAt == null ? n() : ts(dueAt),
    created_at: ts(),
    expires_at: ts(expiresAt),
  };
}

function customTodo({
  subjectMemberId = null,
  windowStart = "2026-11-07",
  windowEnd = "2026-11-07",
  precision = "day",
  dueAt = null,
  shiftIntent = null,
  overrides = {},
} = {}) {
  return {
    title: s("Custom todo"),
    guide_id: n(),
    source_guide_id: n(),
    source_guide_item_id: n(),
    subscription_id: n(),
    guide_version: n(),
    subject_kind: subjectMemberId == null ? s("family") : s("member"),
    subject_member_id: subjectMemberId == null ? n() : s(subjectMemberId),
    anchor_ref: n(),
    anchor_offset: n(),
    schedule_rule: n(),
    shift_intent: map(shiftIntent || {
      kind: s("pinned"),
      start: s(windowStart),
      end: s(windowEnd),
      precision: s(precision),
    }),
    sort_order: i(9007199254740991),
    window_start: s(windowStart),
    window_end: s(windowEnd),
    precision: s(precision),
    due_at: dueAt == null ? n() : ts(dueAt),
    status: s("pending"),
    memo: n(),
    completed_at: n(),
    completed_by: n(),
    archived_at: n(),
    archived_by: n(),
    deleted_at: n(),
    pending_purge_at: n(),
    previous_status: n(),
    task_type: n(),
    created_at: ts(),
    updated_at: ts(),
    updated_by: s("parent-1"),
    ...overrides,
  };
}

async function run(ctx) {
  const { owner, familyUser, root } = ctx;
  const acceptedFailures = [];
  async function expectTrackedAllowed(label, promise) {
    try {
      await expectAllowed(label, promise);
    } catch (error) {
      acceptedFailures.push(error.message);
    }
  }

  async function createAttempt(path, fields, token = owner.idToken) {
    return commit([{ path, fields }], token);
  }

  const familyTodoId = customTodoId("operation-family", null);
  await seedAdmin(`${root}/customTodoReceipts/${familyTodoId}`, customReceipt());
  await expectTrackedAllowed(
    "custom Todo create is allowed with a valid family receipt",
    createAttempt(`${root}/todos/${familyTodoId}`, customTodo()),
  );
  await expectDenied(
    "custom Todo replay with the same id is denied",
    createAttempt(`${root}/todos/${familyTodoId}`, customTodo({
      overrides: { created_at: ts(minutesFromNow(1)) },
    })),
  );
  await expectDenied(
    "custom Todo create without a receipt is denied",
    createAttempt(`${root}/todos/${customTodoId("operation-missing", null)}`, customTodo()),
  );

  const expiredId = customTodoId("operation-expired", null);
  await seedAdmin(`${root}/customTodoReceipts/${expiredId}`, customReceipt({ expiresAt: minutesFromNow(-1) }));
  await expectDenied(
    "custom Todo create with an expired receipt is denied",
    createAttempt(`${root}/todos/${expiredId}`, customTodo()),
  );

  const otherParentId = customTodoId("operation-other-parent", null);
  await seedAdmin(`${root}/customTodoReceipts/${otherParentId}`, customReceipt({ actorMemberId: "parent-other" }));
  await expectDenied(
    "custom Todo create with another parent's receipt is denied",
    createAttempt(`${root}/todos/${otherParentId}`, customTodo()),
  );

  const windowId = customTodoId("operation-window", null);
  await seedAdmin(`${root}/customTodoReceipts/${windowId}`, customReceipt({
    windowStart: "2026-11-08",
    windowEnd: "2026-11-14",
    precision: "week",
  }));
  await expectDenied(
    "custom Todo create with window_start mutated from the receipt is denied",
    createAttempt(`${root}/todos/${windowId}`, customTodo({
      windowStart: "2026-11-09", windowEnd: "2026-11-14", precision: "week",
    })),
  );
  await expectDenied(
    "custom Todo create with window_end mutated from the receipt is denied",
    createAttempt(`${root}/todos/${windowId}`, customTodo({
      windowStart: "2026-11-08", windowEnd: "2026-11-15", precision: "week",
    })),
  );
  await expectDenied(
    "custom Todo create with precision mutated from the receipt is denied",
    createAttempt(`${root}/todos/${windowId}`, customTodo({
      windowStart: "2026-11-08", windowEnd: "2026-11-14", precision: "month",
    })),
  );
  await expectDenied(
    "custom Todo create with due_at mutated from the receipt is denied",
    createAttempt(`${root}/todos/${windowId}`, customTodo({
      windowStart: "2026-11-08", windowEnd: "2026-11-14", precision: "week",
      dueAt: "2026-11-10T00:00:00.000Z",
    })),
  );

  const dueId = customTodoId("operation-due", null);
  await seedAdmin(`${root}/customTodoReceipts/${dueId}`, customReceipt({ dueAt: "2026-11-07T00:00:00.000Z" }));
  await expectTrackedAllowed(
    "custom Todo create with the receipt's due_at is allowed on day precision",
    createAttempt(`${root}/todos/${dueId}`, customTodo({ dueAt: "2026-11-07T00:00:00.000Z" })),
  );
  await expectDenied(
    "custom Todo create with due_at on week precision is denied",
    createAttempt(`${root}/todos/${customTodoId("operation-due-week", null)}`, customTodo({
      windowStart: "2026-11-01", windowEnd: "2026-11-07", precision: "week",
      dueAt: "2026-11-07T00:00:00.000Z",
    })),
  );

  const guideFieldId = customTodoId("operation-guide-field", null);
  await seedAdmin(`${root}/customTodoReceipts/${guideFieldId}`, customReceipt());
  await expectDenied(
    "custom predicates on a Todo carrying guide fields are denied",
    createAttempt(`${root}/todos/${guideFieldId}`, customTodo({
      overrides: { guide_id: s("us_ca_grade8_events") },
    })),
  );
  await expectDenied(
    "custom predicates on a Todo carrying a schedule rule are denied",
    createAttempt(`${root}/todos/${guideFieldId}`, customTodo({
      overrides: {
        schedule_rule: map({ calendar: s("gregorian"), distance: map({ day: i(1) }) }),
      },
    })),
  );

  await expectDenied(
    "custom Todo create with an inconsistent shift_intent is denied",
    createAttempt(`${root}/todos/${guideFieldId}`, customTodo({
      shiftIntent: {
        kind: s("pinned"),
        start: s("2026-11-01"),
        end: s("2026-11-07"),
        precision: s("day"),
      },
    })),
  );
  await expectDenied(
    "custom Todo create with a relative shift_intent is denied",
    createAttempt(`${root}/todos/${guideFieldId}`, customTodo({
      shiftIntent: { kind: s("relativeOffset"), offset: map({ day: i(1) }) },
    })),
  );

  await expectDenied(
    "custom Todo create with a malformed custom id is denied",
    createAttempt(`${root}/todos/custom-not-a-digest`, customTodo()),
  );
  await expectDenied(
    "custom Todo create with a guide-shaped id and receipt is denied",
    createAttempt(`${root}/todos/guide-shaped-id`, customTodo()),
  );

  const familySubjectId = customTodoId("operation-subject-family", null);
  await seedAdmin(`${root}/customTodoReceipts/${familySubjectId}`, customReceipt());
  await expectDenied(
    "custom Todo create with a family receipt and a member subject is denied",
    createAttempt(`${root}/todos/${familySubjectId}`, customTodo({ subjectMemberId: "child-1" })),
  );

  const memberSubjectId = customTodoId("operation-subject-member", "child-1");
  await seedAdmin(`${root}/customTodoReceipts/${memberSubjectId}`, customReceipt({ subjectMemberId: "child-1" }));
  await expectDenied(
    "custom Todo create with a member receipt and a family subject is denied",
    createAttempt(`${root}/todos/${memberSubjectId}`, customTodo()),
  );

  const firstMemberId = customTodoId("operation-two-members", "child-1");
  const secondMemberId = customTodoId("operation-two-members", "child-2");
  await seedAdmin(`${root}/members/child-2`, memberDoc(null, "child"));
  const firstMemberTodo = customTodo({ subjectMemberId: "child-1" });
  const secondMemberTodo = customTodo({ subjectMemberId: "child-2" });
  await seedAdmin(`${root}/customTodoReceipts/${firstMemberId}`, customReceipt({ subjectMemberId: "child-1" }));
  await seedAdmin(`${root}/customTodoReceipts/${secondMemberId}`, customReceipt({ subjectMemberId: "child-2" }));
  await expectTrackedAllowed(
    "two member Todos created in one commit are allowed",
    commit([
      { path: `${root}/todos/${firstMemberId}`, fields: firstMemberTodo },
      { path: `${root}/todos/${secondMemberId}`, fields: secondMemberTodo },
    ], owner.idToken),
  );
  await expectDenied(
    "replaying the two member Todo commit is denied",
    commit([
      { path: `${root}/todos/${firstMemberId}`, fields: { ...firstMemberTodo, created_at: ts(minutesFromNow(1)) } },
      { path: `${root}/todos/${secondMemberId}`, fields: { ...secondMemberTodo, created_at: ts(minutesFromNow(1)) } },
    ], owner.idToken),
  );

  await expectTrackedAllowed(
    "memo and title updates stay allowed on a custom Todo",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, {
      ...firstMemberTodo,
      title: s("Renamed custom todo"),
      memo: s("note"),
      updated_at: ts(),
      updated_by: s("parent-1"),
    }),
  );

  const rescheduledTodo = {
    ...firstMemberTodo,
    window_start: s("2026-11-08"),
    window_end: s("2026-11-14"),
    precision: s("week"),
    shift_intent: map({
      kind: s("pinned"),
      start: s("2026-11-08"),
      end: s("2026-11-14"),
      precision: s("week"),
    }),
    subject_kind: s("family"),
    subject_member_id: n(),
    updated_at: ts(),
  };
  await expectTrackedAllowed(
    "custom Todo window and subject update is allowed",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, rescheduledTodo),
  );
  const dayRescheduled = {
    ...rescheduledTodo,
    window_start: s("2026-11-12"),
    window_end: s("2026-11-12"),
    precision: s("day"),
    shift_intent: map({
      kind: s("pinned"),
      start: s("2026-11-12"),
      end: s("2026-11-12"),
      precision: s("day"),
    }),
  };
  await expectTrackedAllowed(
    "custom Todo day update may keep a due time",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, {
      ...dayRescheduled,
      due_at: ts(),
    }),
  );
  await expectDenied(
    "custom Todo update that keeps a due time while leaving day precision is denied",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, {
      ...rescheduledTodo,
      due_at: ts(),
    }),
  );
  await expectDenied(
    "custom Todo update moving a field outside the allow-list is denied",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, {
      ...rescheduledTodo,
      sort_order: i(1),
      updated_at: ts(),
    }),
  );
  await expectDenied(
    "custom Todo update with a malformed window is denied",
    firestore("PATCH", `${root}/todos/${firstMemberId}`, owner.idToken, {
      ...rescheduledTodo,
      window_start: s("2026-11-31"),
      window_end: s("2026-12-01"),
      precision: s("month"),
      shift_intent: map({
        kind: s("pinned"),
        start: s("2026-11-31"),
        end: s("2026-12-01"),
        precision: s("month"),
      }),
      updated_at: ts(),
    }),
  );
  const guideTodoPath = `${root}/todos/guide-edit-existing`;
  await seedAdmin(guideTodoPath, validGuideTodo());
  await expectDenied(
    "guide Todo schedule update stays denied through the client edit path",
    firestore("PATCH", guideTodoPath, owner.idToken, validGuideTodo({
      window_start: s("2026-06-08"),
      window_end: s("2026-06-08"),
      shift_intent: map({
        kind: s("pinned"),
        start: s("2026-06-08"),
        end: s("2026-06-08"),
        precision: s("day"),
      }),
      updated_at: ts(),
    })),
  );

  await expectDenied(
    "a child token cannot create a custom Todo",
    createAttempt(`${root}/todos/${guideFieldId}`, customTodo(), familyUser.idToken),
  );

  const archivedChild = "child-archived";
  await seedAdmin(`${root}/members/${archivedChild}`, memberDoc(null, "child", { archived_at: ts() }));
  const archivedId = customTodoId("operation-archived-subject", archivedChild);
  await seedAdmin(`${root}/customTodoReceipts/${archivedId}`, customReceipt({ subjectMemberId: archivedChild }));
  await expectDenied(
    "custom Todo create for an archived subject is denied",
    createAttempt(`${root}/todos/${archivedId}`, customTodo({ subjectMemberId: archivedChild })),
  );

  await expectDenied(
    "clients cannot create customTodoReceipts",
    firestore("PATCH", `${root}/customTodoReceipts/${customTodoId("operation-client-write", null)}`,
      owner.idToken, customReceipt()),
  );
  await expectDenied(
    "clients cannot update customTodoReceipts",
    firestore("PATCH", `${root}/customTodoReceipts/${familyTodoId}`, owner.idToken,
      customReceipt({ expiresAt: minutesFromNow(60 * 24) })),
  );

  // A receipt for another family never authorizes this family's Todo.
  const otherFamilyId = `custom-other-${Date.now()}`;
  const otherRoot = `family/${otherFamilyId}`;
  const otherOwner = await signUp("custom-other-owner");
  await seedAdmin(otherRoot, familyDoc(otherOwner.localId));
  await seedAdmin(`users/${otherOwner.localId}`, userDoc(otherFamilyId, "parent-1", { uid: s(otherOwner.localId) }));
  await seedAdmin(`${otherRoot}/members/parent-1`, memberDoc(otherOwner.localId));
  await seedAdmin(`${otherRoot}/members/child-1`, memberDoc(null, "child"));
  const otherFamilyReceiptId = customTodoId("operation-other-family", null);
  await seedAdmin(`${otherRoot}/customTodoReceipts/${otherFamilyReceiptId}`, customReceipt());
  await expectDenied(
    "a receipt from another family does not authorize this family's custom Todo",
    createAttempt(`${root}/todos/${otherFamilyReceiptId}`, customTodo()),
  );
  await expectTrackedAllowed(
    "the same receipt authorizes the owning family's custom Todo",
    createAttempt(`${otherRoot}/todos/${otherFamilyReceiptId}`, customTodo(), otherOwner.idToken),
  );

  if (acceptedFailures.length > 0) throw new Error(acceptedFailures.join("\n"));
}

module.exports = { run, customTodo, customReceipt, customTodoId };
