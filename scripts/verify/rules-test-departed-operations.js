// LC5: a parent who left the family may get the op docs it wrote, and nothing else.
// The departure state is the one departParent commits (FamilyDeletionLifecycle+Feature.swift:91-137): the uid is out
// of user_ids and active_parent_user_ids, in archived_parent_user_ids, its Member is archived, users/{uid}.family_id is null.
const {
  BASE,
  s,
  n,
  ts,
  commit,
  firestore,
  signUp,
  seedAdmin,
  readAdmin,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
  operationDoc,
} = require("./rules-test-harness");

const reject = (path) => ({
  path,
  fields: { state: s("rejected"), last_error_code: s("permission_denied") },
  updateMask: ["state", "last_error_code"],
  transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
});

const ownOperationsQuery = (root, uid, token) => fetch(`${BASE}/${root}:runQuery`, {
  method: "POST",
  headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
  body: JSON.stringify({
    structuredQuery: {
      from: [{ collectionId: "operations" }],
      where: { fieldFilter: { field: { fieldPath: "actor_uid" }, op: "EQUAL", value: { stringValue: uid } } },
    },
  }),
});

async function run(ctx) {
  const { outsider } = ctx;
  const stayer = await signUp("lc5-stayer");
  const leaver = await signUp("lc5-leaver");
  const familyId = `rules-lc5-${Date.now()}`;
  const root = `family/${familyId}`;

  await seedAdmin(root, familyDoc(stayer.localId, [leaver.localId], [stayer.localId], [stayer.localId]));
  await seedAdmin(`${root}/members/parent-1`, memberDoc(stayer.localId, "parent"));
  await seedAdmin(`${root}/members/parent-2`, memberDoc(leaver.localId, "parent", { archived_at: ts() }));
  await seedAdmin(`users/${stayer.localId}`, userDoc(familyId, "parent-1", { uid: s(stayer.localId) }));
  await seedAdmin(`users/${leaver.localId}`, userDoc(null, null, { uid: s(leaver.localId) }));
  await seedAdmin(`${root}/operations/leaver-queued`, operationDoc("scheduleShift", leaver.localId, "parent-2"));
  await seedAdmin(`${root}/operations/leaver-rejected`, operationDoc("scheduleShift", leaver.localId, "parent-2", {
    state: s("rejected"),
    last_error_code: s("permission_denied"),
  }));
  await seedAdmin(`${root}/operations/stayer-queued`, operationDoc("scheduleShift", stayer.localId, "parent-1"));

  const read = await expectAllowed(
    "LC5 a departed parent gets its own terminal op doc",
    firestore("GET", `${root}/operations/leaver-rejected`, leaver.idToken)
  );
  if ((await read.json()).fields?.state?.stringValue !== "rejected") {
    throw new Error("LC5 own-op get: the departed parent did not read the rejected state");
  }
  await expectAllowed(
    "LC5 a departed parent gets its own queued op doc",
    firestore("GET", `${root}/operations/leaver-queued`, leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot get another parent's op doc",
    firestore("GET", `${root}/operations/stayer-queued`, leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot get an op doc that does not exist",
    firestore("GET", `${root}/operations/never-written`, leaver.idToken)
  );
  await expectDenied(
    "LC5 a non-member cannot get a departed parent's op doc",
    firestore("GET", `${root}/operations/leaver-rejected`, outsider.idToken)
  );
  await expectDenied(
    "LC5 an unauthenticated client cannot get a departed parent's op doc",
    firestore("GET", `${root}/operations/leaver-rejected`)
  );
  await expectDenied(
    "LC5 a departed parent cannot list the family's op docs",
    firestore("GET", `${root}/operations`, leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot query op docs by its own actor_uid",
    ownOperationsQuery(root, leaver.localId, leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot write the rejection of its own queued op doc",
    commit([reject(`${root}/operations/leaver-queued`)], leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot write to its own terminal op doc",
    commit([{
      path: `${root}/operations/leaver-rejected`,
      fields: { state: s("acknowledged"), last_error_code: n() },
      updateMask: ["state", "last_error_code"],
      transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
    }], leaver.idToken)
  );
  await expectDenied(
    "LC5 a departed parent cannot create an op doc",
    firestore("PATCH", `${root}/operations/leaver-new`, leaver.idToken,
      operationDoc("scheduleShift", leaver.localId, "parent-2"))
  );
  await expectDenied(
    "LC5 a departed parent cannot delete its own op doc",
    firestore("DELETE", `${root}/operations/leaver-rejected`, leaver.idToken)
  );
  if ((await readAdmin(`${root}/operations/leaver-queued`))?.state !== "queued") {
    throw new Error("LC5: a denied write changed the departed parent's queued op doc");
  }
  await expectAllowed(
    "LC5 a parent still in the family gets a departed parent's op doc",
    firestore("GET", `${root}/operations/leaver-queued`, stayer.idToken)
  );
  await expectAllowed(
    "LC5 a parent still in the family lists the family's op docs",
    firestore("GET", `${root}/operations`, stayer.idToken)
  );
}

module.exports = { run };
