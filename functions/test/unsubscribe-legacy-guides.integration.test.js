const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const admin = require("firebase-admin");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");

const { unsubscribeGuide } = require("../src/firestore-adapter");
const { parseArgs, run } = require("../../scripts/tools/unsubscribe-legacy-guides");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const FIRESTORE_HOST = process.env.FIRESTORE_EMULATOR_HOST;
if (!FIRESTORE_HOST) throw new Error("Emulator integration prerequisites missing: set FIRESTORE_EMULATOR_HOST. Run npm run test:emulator.");
const runId = crypto.randomUUID();
admin.initializeApp({ projectId: PROJECT_ID });
const app = admin.initializeApp({ projectId: PROJECT_ID }, `unsubscribe-legacy-${runId}`);
const db = getFirestore(app);
const NOW = new Date("2031-05-06T07:08:09.000Z");
const T0 = Timestamp.fromDate(new Date("2031-01-01T00:00:00.000Z"));
const STAGE = { operation_id: "op1" };
const SUBTREES = ["guideSubscriptions", "todos", "lifecycleOperations"];

// Family one: a subscription in the middle of an upgrade (pending operation, a hidden staged add and a staged
// Todo), a plain active one, one already unsubscribed, and a Custom Todo.
async function seedFamily(label) {
  const familyId = `${label}-${runId}`;
  const uid = `uid-${familyId}`;
  const family = db.collection("family").doc(familyId);
  const batch = db.batch();
  batch.set(db.collection("users").doc(uid), { uid, family_id: familyId, member_id: "parent", created_at: T0, updated_at: T0 });
  batch.set(family, {
    created_by: uid, user_ids: [uid], active_parent_user_ids: [uid], archived_parent_user_ids: [],
    deleted_at: null, created_at: T0, updated_at: T0,
  });
  batch.set(family.collection("members").doc("parent"), {
    name: "Parent", role: "parent", user_id: uid, archived_at: null, deleted_at: null, created_at: T0, updated_at: T0,
  });
  const subscription = (extra) => ({
    subject_kind: "member", subject_member_id: "child", guide_version: 1, active: true, unsubscribed_at: null,
    revision: 2, created_at: T0, updated_at: T0, pending_generation: null, ...extra,
  });
  batch.set(family.collection("guideSubscriptions").doc("g1__child"), subscription({
    guide_id: "g1", pending_generation: STAGE, pending_upgrade_to: 2, pending_upgrade_hash: "h2",
  }));
  batch.set(family.collection("guideSubscriptions").doc("g2__child"), subscription({ guide_id: "g2" }));
  batch.set(family.collection("guideSubscriptions").doc("g3__child"), subscription({
    guide_id: "g3", active: false, unsubscribed_at: T0, unsubscribed_by: "parent", revision: 4,
  }));
  batch.set(family.collection("lifecycleOperations").doc("op1"), { state: "running", lease: { owner: "w1" }, created_at: T0, updated_at: T0 });
  const todo = (subscriptionId, extra) => ({
    subscription_id: subscriptionId, status: "pending", pending_generation: null, title: "t",
    window_start: "2031-07-01", window_end: "2031-07-01", created_at: T0, updated_at: T0, ...extra,
  });
  batch.set(family.collection("todos").doc("g1__child__hidden"), todo("g1__child", { status: null, pending_generation: STAGE }));
  batch.set(family.collection("todos").doc("g1__child__staged"), todo("g1__child", { pending_generation: STAGE }));
  batch.set(family.collection("todos").doc("g1__child__plain"), todo("g1__child", {}));
  batch.set(family.collection("todos").doc("g2__child__done"), todo("g2__child", { status: "done" }));
  batch.set(family.collection("todos").doc("custom-1"), todo(null, { title: "custom" }));
  await batch.commit();
  return { familyId, uid, family };
}

async function readFamily(family) {
  const out = {};
  for (const name of SUBTREES) {
    for (const doc of (await family.collection(name).get()).docs) out[`${name}/${doc.id}`] = { data: doc.data(), updateTime: doc.updateTime.toMillis() };
  }
  return out;
}
const dataOf = (snapshot) => Object.fromEntries(Object.entries(snapshot).map(([key, row]) => [key, row.data]));
const times = (snapshot) => Object.fromEntries(Object.entries(snapshot).map(([key, row]) => [key, row.updateTime]));

const argsFor = (family, ...rest) => parseArgs([`--emulator=${FIRESTORE_HOST}`, "--project", PROJECT_ID, "--family", family.familyId, ...rest]);
const runScript = (options) => run(options, { db, now: NOW, env: process.env });

test("legacy Guide unsubscribe: dry run, apply, every item of the check list, second apply, verify", async () => {
  const fixture = await seedFamily("legacy");
  const untouchedFamily = await seedFamily("legacy-out-of-scope");
  const before = await readFamily(fixture.family);
  const outOfScopeBefore = await readFamily(untouchedFamily.family);
  const snapshotFile = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "legacy-guides-")), "snapshot.json");

  const dry = await runScript(argsFor(fixture, "--snapshot-out", snapshotFile));
  assert.deepEqual(dry.report.counts, {
    families: 1, subscriptions: 3, alreadyUnsubscribed: 1, unsubscribed: 2,
    stagedTodosDeleted: 1, todosReleased: 1, operationsSuperseded: 1, errors: 0,
  });
  assert.deepEqual(times(await readFamily(fixture.family)), times(before));

  const applied = await runScript(argsFor(fixture, "--apply"));
  assert.deepEqual(applied.report.counts, dry.report.counts);
  const after = await readFamily(fixture.family);

  for (const id of ["g1__child", "g2__child", "g3__child"]) {
    const data = after[`guideSubscriptions/${id}`].data;
    assert.equal(data.active, false, id);
    assert.notEqual(data.unsubscribed_at, null, id);
    for (const key of ["pending_generation", "pending_upgrade_to", "pending_upgrade_hash"]) assert.equal(data[key] ?? null, null, `${id} ${key}`);
  }
  assert.equal(after["guideSubscriptions/g1__child"].data.unsubscribed_by, "system");
  assert.equal(after["guideSubscriptions/g1__child"].data.revision, 3);
  assert.deepEqual(after["guideSubscriptions/g3__child"], before["guideSubscriptions/g3__child"]);
  for (const [key, row] of Object.entries(after)) {
    if (key.startsWith("todos/")) assert.equal(row.data.pending_generation ?? null, null, key);
  }
  assert.equal("todos/g1__child__hidden" in after, false);
  const operation = after["lifecycleOperations/op1"].data;
  assert.deepEqual([operation.state, operation.terminal_reason], ["superseded", "subscription_unsubscribed"]);
  for (const key of ["todos/g1__child__plain", "todos/g2__child__done", "todos/custom-1"]) assert.deepEqual(after[key], before[key], key);
  const { updated_at: releasedAt, pending_generation: released, ...otherFields } = after["todos/g1__child__staged"].data;
  const { updated_at: ignoredAt, pending_generation: ignored, ...originalFields } = before["todos/g1__child__staged"].data;
  assert.deepEqual(otherFields, originalFields);
  assert.equal(released, null);
  assert.deepEqual(await readFamily(untouchedFamily.family), outOfScopeBefore);

  const second = await runScript(argsFor(fixture, "--apply"));
  assert.deepEqual(second.report.counts, {
    families: 1, subscriptions: 3, alreadyUnsubscribed: 3, unsubscribed: 0,
    stagedTodosDeleted: 0, todosReleased: 0, operationsSuperseded: 0, errors: 0,
  });
  assert.deepEqual(times(await readFamily(fixture.family)), times(after));

  const verified = await runScript(argsFor(fixture, "--verify", applied.report.runId, "--snapshot", snapshotFile));
  assert.deepEqual(verified.report.failures, []);
  assert.deepEqual(verified.report.snapshot.changed, []);
});

test("the script and the unsubscribeGuide callable leave the same documents", async () => {
  const bySript = await seedFamily("xcheck-script");
  const byCallable = await seedFamily("xcheck-callable");
  await runScript(argsFor(bySript, "--apply"));
  for (const guideId of ["g1", "g2"]) {
    await unsubscribeGuide("parentodo-dev", {
      uid: byCallable.uid, familyId: byCallable.familyId, actorMemberId: "parent",
      operationId: `op-${guideId}-${runId}`, guideId, subjectMemberId: "child",
    }, NOW);
  }
  const scripted = dataOf(await readFamily(bySript.family));
  const called = dataOf(await readFamily(byCallable.family));
  for (const id of ["g1__child", "g2__child"]) {
    assert.equal(scripted[`guideSubscriptions/${id}`].unsubscribed_by, "system");
    assert.equal(called[`guideSubscriptions/${id}`].unsubscribed_by, "parent");
    delete scripted[`guideSubscriptions/${id}`].unsubscribed_by;
    delete called[`guideSubscriptions/${id}`].unsubscribed_by;
  }
  assert.deepEqual(scripted, called);
});
