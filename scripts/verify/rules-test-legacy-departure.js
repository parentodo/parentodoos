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
  const { owner, familyUser, root } = ctx;

  await expectDenied("client lifecycle fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo()
  ));
  await seedAdmin(`${root}/todos/lifecycle-archive`, validTodo());
  await expectDenied("client archive lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending")
    })
  );
  await expectDenied("client restore lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive`,
    owner.idToken,
    validTodo()
  ));
  const archivedLifecyclePurgeTime = ts(minutesFromNow(30 * 24 * 60));
  await expectDenied("client lifecycle transition fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-reject`,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("pending")
    })
  );
  await expectDenied("archived todo cannot transition directly to done", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("archived todo cannot mutate purge deadline while remaining archived", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(31 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("archived todo cannot mutate previous_status while remaining archived", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: archivedLifecyclePurgeTime,
      previous_status: s("done"),
    })
  ));
  await expectDenied("client done lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-done`,
    validTodo({ status: s("done"), completed_at: ts(), completed_by: s("parent-1") })
  );
  await expectDenied("client done archive lifecycle update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      completed_at: n(),
      completed_by: n(),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-archive-done`,
    validTodo({
      status: s("archived"),
      completed_at: n(),
      completed_by: n(),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done")
    })
  );
  await expectDenied("client restore lifecycle completion update is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-done`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
      pending_purge_at: n(),
      previous_status: n(),
    })
  ));
  await expectDenied("archive rejects mismatched previous_status", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("done"),
    })
  ));
  await expectDenied("archive rejects missing pending_purge_at", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: n(),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("restore rejects uncleared pending_purge_at", firestore(
    "PATCH",
    `${root}/todos/lifecycle-archive-reject`,
    owner.idToken,
    validTodo({ pending_purge_at: ts(minutesFromNow(5)) })
  ));
  await expectDenied("client future purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-future`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-future`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(5)),
      previous_status: s("pending")
    })
  );
  await expectDenied("permanent purge rejects before pending_purge_at", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-future`,
    owner.idToken
  ));
  await expectDenied("client past purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-past`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-past`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending")
    })
  );
  await expectDenied("client permanent purge is denied", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-past`,
    owner.idToken
  ));
  await expectDenied("client archived-parent purge fixture write is denied", firestore(
    "PATCH",
    `${root}/todos/lifecycle-purge-archived-parent`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending"),
    })
  ));
  await seedAdmin(
    `${root}/todos/lifecycle-purge-archived-parent`,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(-5)),
      previous_status: s("pending")
    })
  );

  await expectDenied("family user outside active-parent list cannot archive member", firestore("PATCH", `${root}/members/child-1`, familyUser.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(familyUser.localId),
    deletion_reason: s("memberArchived"),
  }));
  await expectDenied("client Family membership update cannot archive a parent", firestore("PATCH", root, owner.idToken, familyDoc(owner.localId, [owner.localId])));
  await expectDenied("active parent cannot perform destructive member lifecycle write outside an authoritative flow", firestore("PATCH", `${root}/members/child-1`, owner.idToken, {
    ...memberDoc(null, "child"),
    archived_at: ts(),
    archived_by: s(owner.localId),
    deletion_reason: s("memberArchived"),
  }));
  await expectDenied("client cannot create todo", firestore(
    "PATCH",
    `${root}/todos/archived-parent-create`,
    owner.idToken,
    validTodo()
  ));
  await expectDenied("client cannot complete todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("done"),
      completed_at: ts(),
      completed_by: s("parent-1"),
    })
  ));
  await expectDenied("client cannot archive todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("client cannot archive another todo", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      status: s("archived"),
      pending_purge_at: ts(minutesFromNow(30 * 24 * 60)),
      previous_status: s("pending"),
    })
  ));
  await expectDenied("client cannot permanently purge todo", firestore(
    "DELETE",
    `${root}/todos/lifecycle-purge-archived-parent`,
    owner.idToken
  ));
  await expectDenied("client cannot create todo lifecycle activity", firestore(
    "PATCH",
    `${root}/activities/act-archived-parent`,
    owner.idToken,
    activity({ action: s(".todoDone") })
  ));

  const departing = await signUp("departing-parent");
  const remaining = await signUp("remaining-parent");
  const departureFamilyId = `depart-${Date.now()}`;
  const departureRoot = `family/${departureFamilyId}`;
  const departureFamilyCreatedAt = ts("2026-06-01T00:00:00.000Z");
  const departingMemberCreatedAt = ts("2026-06-01T00:01:00.000Z");
  const remainingMemberCreatedAt = ts("2026-06-01T00:02:00.000Z");
  const departingUser = userDoc(departureFamilyId, "departing-parent-member", { uid: s(departing.localId) });
  await seedAdmin(`users/${departing.localId}`, departingUser);
  const remainingUser = userDoc(departureFamilyId, "remaining-parent-member", { uid: s(remaining.localId) });
  await seedAdmin(`users/${remaining.localId}`, remainingUser);
  await seedAdmin(
    departureRoot,
    familyDoc(
      departing.localId,
      [],
      [departing.localId, remaining.localId],
      [departing.localId, remaining.localId],
      { created_at: departureFamilyCreatedAt }
    )
  );
  await seedAdmin(
    `${departureRoot}/members/departing-parent-member`,
    memberDoc(departing.localId, "parent", { created_at: departingMemberCreatedAt })
  );
  await seedAdmin(
    `${departureRoot}/members/remaining-parent-member`,
    memberDoc(remaining.localId, "parent", { created_at: remainingMemberCreatedAt })
  );
  await expectAllowed("atomic self parent departure is allowed", commit([
    {
      path: departureRoot,
      fields: familyDoc(
        departing.localId,
        [departing.localId],
        [remaining.localId],
        [remaining.localId],
        { created_at: departureFamilyCreatedAt }
      ),
    },
    {
      path: `${departureRoot}/members/departing-parent-member`,
      fields: memberDoc(departing.localId, "parent", {
        archived_at: ts(),
        archived_by: s(departing.localId),
        deletion_reason: s("selfLeft"),
        deleted_at: n(),
        scheduled_hard_delete_at: n(),
        created_at: departingMemberCreatedAt,
      }),
    },
    {
      path: `users/${departing.localId}`,
      fields: { ...departingUser, family_id: n(), member_id: n(), updated_at: ts() },
    },
  ], departing.idToken));
  await expectDenied("archived departed parent cannot write family after leaving", firestore(
    "PATCH",
    departureRoot,
    departing.idToken,
    familyDoc(
      departing.localId,
      [departing.localId],
      [remaining.localId, departing.localId],
      [remaining.localId]
    )
  ));

  const partial = await signUp("partial-departure");
  const partialFamilyId = `partial-${Date.now()}`;
  const partialRoot = `family/${partialFamilyId}`;
  const partialFamilyCreatedAt = ts("2026-06-01T00:03:00.000Z");
  const partialMemberCreatedAt = ts("2026-06-01T00:04:00.000Z");
  const partialUser = userDoc(partialFamilyId, "partial-parent-member", { uid: s(partial.localId) });
  await seedAdmin(`users/${partial.localId}`, partialUser);
  await seedAdmin(
    partialRoot,
    familyDoc(partial.localId, [], [partial.localId], [partial.localId], {
      created_at: partialFamilyCreatedAt,
    })
  );
  await seedAdmin(
    `${partialRoot}/members/partial-parent-member`,
    memberDoc(partial.localId, "parent", { created_at: partialMemberCreatedAt })
  );
  await expectDenied("partial self departure without user link clear is denied", commit([
    {
      path: partialRoot,
      fields: familyDoc(
        partial.localId,
        [partial.localId],
        [],
        [],
        {
          deleted_at: ts(),
          scheduled_hard_delete_at: ts(minutesFromNow(30 * 24 * 60)),
          deletion_requested_by: s(partial.localId),
          created_at: partialFamilyCreatedAt,
        }
      ),
    },
    {
      path: `${partialRoot}/members/partial-parent-member`,
      fields: memberDoc(partial.localId, "parent", {
        archived_at: ts(),
        archived_by: s(partial.localId),
        deletion_reason: s("selfLeft"),
        deleted_at: n(),
        scheduled_hard_delete_at: n(),
        created_at: partialMemberCreatedAt,
      }),
    },
  ], partial.idToken));
  // Lane E1b: every direct lifecycle/shift mutation is denied; callable Functions own these writes.
  await expectDenied("E1b direct pinned write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({
      window_start: s("2026-06-02"),
      window_end: s("2026-06-02"),
      shift_intent: map({
        kind: s("pinned"),
        window_start: ts("2026-06-02T00:00:00.000Z"),
        window_end: ts("2026-06-02T00:00:00.000Z"),
        precision: s("day"),
      }),
    })
  ));
  await expectDenied("E1b direct window write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ window_start: s("2026-06-02"), window_end: s("2026-06-02") })
  ));
  await expectDenied("E1b direct schedule write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ schedule_rule: map({ calendar: s("gregorian"), target: map({ day: i(2) }) }) })
  ));
  await expectDenied("E1b direct shift write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ shift_intent: map({ kind: s("relativeOffset"), offset: map({ day: i(1) }) }) })
  ));
  await expectDenied("E1b direct chain write is denied", firestore(
    "PATCH",
    `${root}/todos/todo-ok`,
    owner.idToken,
    validTodo({ anchor_offset: map({ day: i(1) }) })
  ));

}

module.exports = { run };
