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

async function run() {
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
  await expectAllowed("active parent can update a member profile", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_date: s("2024-01-01"), updated_at: ts() },
    updateMask: ["birth_date", "updated_at"],
  }], owner.idToken));
  const restoredMember = memberDoc(null, "child", { archived_by: n(), deletion_reason: n() });
  await seedAdmin(`${root}/members/child-never-archived`, restoredMember);
  await expectAllowed("#127 active parent can rename a Member that carries no revision", commit([{
    path: `${root}/members/child-never-archived`,
    fields: { name: s("새 이름"), updated_at: ts() },
    updateMask: ["name", "updated_at"],
  }], owner.idToken));
  await seedAdmin(`${root}/members/child-restored`, { ...restoredMember, revision: i(2) });
  await expectAllowed("#127 active parent can rename a Member whose revision archive and restore wrote", commit([{
    path: `${root}/members/child-restored`,
    fields: { name: s("새 이름"), updated_at: ts() },
    updateMask: ["name", "updated_at"],
  }], owner.idToken));
  await expectDenied("#127 active parent cannot change a Member revision", commit([{
    path: `${root}/members/child-restored`,
    fields: { revision: i(3), updated_at: ts() },
    updateMask: ["revision", "updated_at"],
  }], owner.idToken));
  await expectDenied("#127 active parent cannot remove a Member revision", commit([{
    path: `${root}/members/child-restored`,
    fields: { updated_at: ts() },
    updateMask: ["revision", "updated_at"],
  }], owner.idToken));
  await expectDenied("#127 active parent cannot create a Member with a revision", firestore(
    "PATCH",
    `${root}/members/child-created-with-revision`,
    owner.idToken,
    memberDoc(null, "child", { revision: i(0) })
  ));
  const restoringSince = ts();
  await seedAdmin(`${root}/members/child-restore-done`, { ...restoredMember, revision: i(2), restoring_archived_at: n() });
  await seedAdmin(`${root}/members/child-restoring`, {
    ...restoredMember, archived_at: restoringSince, archived_by: s(owner.localId), revision: i(1), restoring_archived_at: restoringSince,
  });
  await expectAllowed("#125 active parent can rename a Member a finished restore left with a null restoring_archived_at", commit([{
    path: `${root}/members/child-restore-done`,
    fields: { name: s("새 이름"), updated_at: ts() },
    updateMask: ["name", "updated_at"],
  }], owner.idToken));
  await expectAllowed("#125 active parent can rename a Member while its restore holds restoring_archived_at", commit([{
    path: `${root}/members/child-restoring`,
    fields: { name: s("새 이름"), updated_at: ts() },
    updateMask: ["name", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot set restoring_archived_at on a null restoring_archived_at", commit([{
    path: `${root}/members/child-restore-done`,
    fields: { restoring_archived_at: ts(), updated_at: ts() },
    updateMask: ["restoring_archived_at", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot add restoring_archived_at to a Member without it", commit([{
    path: `${root}/members/child-never-archived`,
    fields: { restoring_archived_at: n(), updated_at: ts() },
    updateMask: ["restoring_archived_at", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot change a restoring_archived_at timestamp", commit([{
    path: `${root}/members/child-restoring`,
    fields: { restoring_archived_at: ts(minutesFromNow(-5)), updated_at: ts() },
    updateMask: ["restoring_archived_at", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot clear a restoring_archived_at timestamp", commit([{
    path: `${root}/members/child-restoring`,
    fields: { restoring_archived_at: n(), updated_at: ts() },
    updateMask: ["restoring_archived_at", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot remove restoring_archived_at", commit([{
    path: `${root}/members/child-restore-done`,
    fields: { updated_at: ts() },
    updateMask: ["restoring_archived_at", "updated_at"],
  }], owner.idToken));
  await expectDenied("#125 active parent cannot create a Member with restoring_archived_at", firestore(
    "PATCH",
    `${root}/members/child-created-with-restoring`,
    owner.idToken,
    memberDoc(null, "child", { restoring_archived_at: n() })
  ));
  await expectAllowed("ADR 0002 active parent can backfill a civil birth date", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_civil_date: s("2024-01-01"), updated_at: ts() },
    updateMask: ["birth_civil_date", "updated_at"],
  }], owner.idToken));
  await expectDenied("ADR 0002 a non-civil birth date is denied", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_civil_date: s("2024-02-30"), updated_at: ts() },
    updateMask: ["birth_civil_date", "updated_at"],
  }], owner.idToken));
  await expectDenied("ADR 0002 an existing civil birth date cannot change without the birth date", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_civil_date: s("2024-01-02"), updated_at: ts() },
    updateMask: ["birth_civil_date", "updated_at"],
  }], owner.idToken));
  await expectDenied("ADR 0002 an existing civil birth date cannot be removed without the birth date", commit([{
    path: `${root}/members/child-1`,
    fields: { updated_at: ts() },
    updateMask: ["birth_civil_date", "updated_at"],
  }], owner.idToken));
  await expectAllowed("ADR 0002 a birth-date correction rewrites the civil birth date with it", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_date: ts("2024-01-02T12:00:00.000Z"), birth_civil_date: s("2024-01-02"), updated_at: ts() },
    updateMask: ["birth_date", "birth_civil_date", "updated_at"],
  }], owner.idToken));
  await expectDenied("non-active family user cannot update a member profile", commit([{
    path: `${root}/members/child-1`,
    fields: { birth_date: s("2024-01-02"), updated_at: ts() },
    updateMask: ["birth_date", "updated_at"],
  }], familyUser.idToken));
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

  return {
    owner,
    outsider,
    familyUser,
    familyId,
    root,
    ownerUser,
  };
}

module.exports = { run };
