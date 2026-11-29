// Self-test of the shared Firestore stand-in (formal-replay-harness.js memoryDb and realModulesOn). The formal replays
// trust it to behave as Firestore does for the calls the real server modules make, so this file checks it twice:
// end to end, by running the real anchor recalculation (recalculateMemberAnchors, resumeAnchorRecalculation and its
// discovery) and the real member restore (lifecycle-operations-store.js) to completion on a small family; and
// form by form, for the Firestore rules the replays rely on (read after write, ordering, cursors, "<" in chained
// where, set-merge, updateTime and lastUpdateTime, create and update preconditions, unsupported forms).
const test = require("node:test");
const assert = require("node:assert/strict");
const { FieldValue, Timestamp } = require("firebase-admin/firestore");

const { memoryDb, realModulesOn } = require("./formal-replay-harness");

const DATABASE = "parentodo-dev";
const FAMILY = "family-1";
const CHILD = "child-1";
const SIBLING = "child-2";
const PARENT = "parent-1";
const UID = "uid-1";
const NOW = new Date("2031-03-01T12:00:00Z");
const family = (rest) => `family/${FAMILY}/${rest}`;

const BEFORE_CHILD = { role: "child", birth_date: Timestamp.fromDate(new Date("2018-06-01T00:00:00Z")), birth_civil_date: "2018-06-01", archived_at: null, deleted_at: null };
const AFTER_CHILD = { ...BEFORE_CHILD, birth_date: Timestamp.fromDate(new Date("2019-01-01T00:00:00Z")), birth_civil_date: "2019-01-01" };

function guideTodo(owner, month) {
  return {
    title: `month ${month}`, status: "pending", subject_kind: "member", subject_member_id: owner,
    subscription_id: `sub-${owner}`, guide_id: "guide-1", window_start: "2018-07-01", window_end: "2018-07-01", precision: "day",
    anchor_ref: { member_id: owner, owner_member_id: owner, kind: "birth_date" },
    schedule_rule: { calendar: "gregorian", distance: { month } }, shift_intent: { kind: "none" },
  };
}

// Three anchored Todos of CHILD, one of SIBLING and one custom Todo, so generation pages over five documents and
// keeps three targets.
function anchorFamily() {
  const docs = new Map();
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(family(`members/${CHILD}`), AFTER_CHILD);
  docs.set(family(`members/${SIBLING}`), BEFORE_CHILD);
  docs.set(family(`guideSubscriptions/sub-${CHILD}`), { subject_member_id: CHILD, guide_id: "guide-1", anchor: { kind: "birth_date", date: "2018-06-01" } });
  docs.set(family(`guideSubscriptions/sub-${SIBLING}`), { subject_member_id: SIBLING, guide_id: "guide-1", anchor: { kind: "birth_date", date: "2018-06-01" } });
  docs.set(family("todos/t1"), guideTodo(CHILD, 1));
  docs.set(family("todos/t2"), guideTodo(SIBLING, 1));
  docs.set(family("todos/t3"), guideTodo(CHILD, 2));
  docs.set(family("todos/t4"), { title: "custom", status: "pending", subject_member_id: CHILD, window_start: "2031-04-01", window_end: "2031-04-01", precision: "day" });
  docs.set(family("todos/t5"), guideTodo(CHILD, 3));
  return docs;
}

const anchorModules = (db) => realModulesOn(db, ["anchor-recalculation", "lifecycle"], { anchorRecalcPageSize: 2 });

function assertRecalculated(docs, operationId) {
  const { lifecycle } = anchorModules(memoryDb(docs));
  const op = docs.get(family(`lifecycleOperations/${operationId}`));
  assert.equal(op.state, "completed");
  assert.equal(op.targetCount, 3);
  assert.deepEqual(op.counters, { changed: 3, noop: 0, skipped: 0 });
  const items = [...docs.keys()].filter((key) => key.startsWith(family(`lifecycleOperationTargets/${operationId}/items/`)));
  assert.deepEqual(items.map((key) => docs.get(key).targetId), ["t1", "t3", "t5"]);
  const markers = [...docs.values()].filter((doc) => doc.operation_id === operationId && doc.target_id);
  assert.deepEqual(markers.map((marker) => [marker.target_id, marker.status]).sort(), [["t1", "complete"], ["t3", "complete"], ["t5", "complete"]]);
  assert.deepEqual(
    ["t1", "t3", "t5"].map((id) => [docs.get(family(`todos/${id}`)).window_start, docs.get(family(`todos/${id}`)).window_end]),
    [["2019-02-01", "2019-02-01"], ["2019-03-01", "2019-03-01"], ["2019-04-01", "2019-04-01"]],
  );
  for (const id of ["t1", "t3", "t5"]) {
    const todo = { id, ...anchorFamily().get(family(`todos/${id}`)) };
    const [plan] = lifecycle.planMemberAnchorRecalculation({ todos: [todo], subscriptions: [] }, CHILD, AFTER_CHILD, NOW);
    assert.equal(docs.get(family(`todos/${id}`)).window_start, plan.fields.window_start, `${id} is the planner's window`);
  }
  assert.deepEqual(docs.get(family("todos/t2")), anchorFamily().get(family("todos/t2")), "the sibling's Todo is untouched");
  assert.deepEqual(docs.get(family("todos/t4")), anchorFamily().get(family("todos/t4")), "the custom Todo is untouched");
  assert.equal(docs.get(family(`guideSubscriptions/sub-${CHILD}`)).anchor.date, "2019-01-01");
  assert.equal(docs.get(family(`guideSubscriptions/sub-${SIBLING}`)).anchor.date, "2018-06-01");
}

test("recalculateMemberAnchors and resumeAnchorRecalculation complete on the stand-in", async () => {
  const docs = anchorFamily();
  const db = memoryDb(docs);
  const { "anchor-recalculation": recalc } = anchorModules(db);
  const first = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, BEFORE_CHILD, AFTER_CHILD, "event-1", NOW);
  assert.equal(first.state, "generatingTargets");
  const states = [first.state];
  let result = first;
  while (result.state !== "completed" && states.length < 20) {
    result = await recalc.resumeAnchorRecalculation(DATABASE, FAMILY, first.operationId, NOW);
    states.push(result.state);
  }
  // Five Todos at page size 2: three generation pages (the first inside recalculateMemberAnchors), the empty page
  // that seals, then two effect chunks of the three targets, the second of which finalizes.
  assert.deepEqual(states, ["generatingTargets", "generatingTargets", "generatingTargets", "generatingTargets", "running", "completed"]);
  assertRecalculated(docs, first.operationId);
  const again = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, BEFORE_CHILD, AFTER_CHILD, "event-1", NOW);
  assert.deepEqual(again, { operationId: first.operationId, state: "completed" }, "the same event is idempotent");
});

test("resumeAnchorRecalculation discovery (collection group, range, cursors) completes the same operation", async () => {
  const docs = anchorFamily();
  const db = memoryDb(docs);
  const { "anchor-recalculation": recalc } = anchorModules(db);
  const first = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, BEFORE_CHILD, AFTER_CHILD, "event-1", NOW);
  for (let round = 0; round < 10 && docs.get(family(`lifecycleOperations/${first.operationId}`)).state !== "completed"; round += 1) {
    const { discoveryFailures } = await recalc.resumeAnchorRecalculation(DATABASE, undefined, undefined, NOW);
    assert.deepEqual(discoveryFailures, []);
  }
  assertRecalculated(docs, first.operationId);
  assert.ok(docs.get("systemLifecycleCursors/member-anchor-recalc-v2-generatingTargets").document_path.endsWith(first.operationId));
});

test("a member edit during generation supersedes the operation", async () => {
  const docs = anchorFamily();
  const db = memoryDb(docs);
  const { "anchor-recalculation": recalc } = anchorModules(db);
  const first = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, BEFORE_CHILD, AFTER_CHILD, "event-1", NOW);
  await db.doc(family(`members/${CHILD}`)).update({ birth_civil_date: "2019-02-02" });
  assert.equal((await recalc.resumeAnchorRecalculation(DATABASE, FAMILY, first.operationId, NOW)).state, "superseded");
  assert.equal(docs.get(family("todos/t1")).window_start, "2018-07-01");
});

test("restoreMember runs lifecycle-operations-store.js to completed on the stand-in", async () => {
  const docs = new Map();
  docs.set(`users/${UID}`, { family_id: FAMILY, member_id: PARENT });
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(family(`members/${PARENT}`), { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  docs.set(family(`members/${CHILD}`), { ...AFTER_CHILD, archived_at: Timestamp.fromDate(NOW), revision: 3 });
  const archived = (previous) => ({ ...guideTodo(CHILD, 1), status: "archived", previous_status: previous, member_archive_provenance: { member_id: CHILD } });
  docs.set(family("todos/r1"), archived("pending"));
  docs.set(family("todos/r2"), archived("done"));
  docs.set(family("todos/r3"), { ...archived("pending"), member_archive_provenance: { member_id: SIBLING } });
  const { members } = realModulesOn(memoryDb(docs), ["members"]);
  const result = await members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, NOW);
  assert.equal(result.ok, true, JSON.stringify(result));
  assert.equal(result.state, "completed");
  assert.deepEqual(result.restoredTodoIds, ["r1", "r2"]);
  assert.deepEqual(["r1", "r2", "r3"].map((id) => docs.get(family(`todos/${id}`)).status), ["pending", "done", "archived"]);
  const member = docs.get(family(`members/${CHILD}`));
  assert.equal(member.archived_at, null);
  assert.equal(member.revision, 4);
});

test("realModulesOn leaves the require cache as it was", () => {
  const before = require("../src/anchor-recalculation");
  realModulesOn(memoryDb(new Map()), ["anchor-recalculation"]);
  assert.equal(require("../src/anchor-recalculation"), before);
  assert.notEqual(realModulesOn(memoryDb(new Map()), ["anchor-recalculation"])["anchor-recalculation"], before);
});

test("a read after a write in one transaction throws, and nothing commits", async () => {
  const docs = new Map([["a/1", { n: 1 }]]);
  const db = memoryDb(docs);
  await assert.rejects(db.runTransaction(async (transaction) => {
    transaction.update(db.doc("a/1"), { n: 2 });
    await transaction.get(db.doc("a/1"));
  }), /read after write in one transaction/);
  await assert.rejects(db.runTransaction(async (transaction) => {
    transaction.set(db.doc("a/2"), { n: 2 });
    await transaction.getAll(db.doc("a/1"));
  }), /read after write in one transaction/);
  assert.deepEqual([...docs], [["a/1", { n: 1 }]]);
});

test("a transaction commits all of its writes or none", async () => {
  const docs = new Map([["a/1", { n: 1 }]]);
  const db = memoryDb(docs);
  await assert.rejects(db.runTransaction(async (transaction) => {
    transaction.update(db.doc("a/1"), { n: 2 });
    transaction.create(db.doc("a/1"), { n: 3 });
  }), (error) => error.code === 6);
  await assert.rejects(db.runTransaction(async (transaction) => {
    transaction.set(db.doc("a/2"), { n: 2 });
    transaction.update(db.doc("a/missing"), { n: 3 });
  }), (error) => error.code === 5);
  assert.deepEqual([...docs], [["a/1", { n: 1 }]]);
  await db.runTransaction(async (transaction) => {
    transaction.create(db.doc("a/2"), { at: NOW });
    transaction.update(db.doc("a/1"), { "nested.n": 2 });
  });
  assert.ok(docs.get("a/2").at instanceof Timestamp, "a Date is stored as a Timestamp");
  assert.deepEqual(docs.get("a/1"), { n: 1, nested: { n: 2 } });
});

test("queries: chained where with == and <, ordering, cursors, limit, collection groups", async () => {
  const docs = new Map();
  docs.set("family/f1/guideSubscriptions/s1", { guide_id: "g", guide_version: 1 });
  docs.set("family/f1/guideSubscriptions/s2", { guide_id: "g", guide_version: 3 });
  docs.set("family/f2/guideSubscriptions/s3", { guide_id: "g", guide_version: 2 });
  docs.set("family/f2/guideSubscriptions/s4", { guide_id: "h", guide_version: 1 });
  docs.set("family/f2/guideSubscriptions/s5", { guide_id: "g", guide_version: "1" });
  docs.set("family/f2/guideSubscriptions/s6", { guide_id: "g" });
  docs.set("family/f2/guideSubscriptions/s7/nested/x", { guide_id: "g", guide_version: 1 });
  const db = memoryDb(docs);
  const paths = (snapshot) => snapshot.docs.map((snap) => snap.ref.path);
  const group = db.collectionGroup("guideSubscriptions").where("guide_id", "==", "g").where("guide_version", "<", 3);
  assert.deepEqual(paths(await group.get()), ["family/f1/guideSubscriptions/s1", "family/f2/guideSubscriptions/s3"],
    "range filters match one type only, order by the range field, skip documents without it");
  const scoped = db.collection("family").doc("f2").collection("guideSubscriptions").where("guide_id", "==", "g").where("guide_version", "<", 3);
  assert.deepEqual(paths(await scoped.get()), ["family/f2/guideSubscriptions/s3"]);
  assert.equal((await scoped.get()).docs[0].ref.parent.parent.id, "f2");
  const byName = db.collection("family/f2/guideSubscriptions").orderBy("__name__");
  assert.deepEqual((await byName.startAt("s4").limit(2).get()).docs.map((snap) => snap.id), ["s4", "s5"]);
  assert.deepEqual((await byName.startAfter("s4").limit(2).get()).docs.map((snap) => snap.id), ["s5", "s6"]);
  const ordered = db.collectionGroup("guideSubscriptions").where("guide_id", "==", "g").orderBy("guide_version").orderBy("__name__");
  const firstPage = await ordered.limit(2).get();
  assert.deepEqual(paths(firstPage), ["family/f1/guideSubscriptions/s1", "family/f2/guideSubscriptions/s3"]);
  assert.deepEqual(paths(await ordered.startAfter(2, db.doc("family/f2/guideSubscriptions/s3")).get()),
    ["family/f1/guideSubscriptions/s2", "family/f2/guideSubscriptions/s5"]);
  assert.deepEqual(paths(await ordered.startAfter(firstPage.docs[1]).limit(1).get()), ["family/f1/guideSubscriptions/s2"]);
  assert.deepEqual(paths(await db.collectionGroup("guideSubscriptions").where("guide_version", "in", [2, 3]).get()),
    ["family/f1/guideSubscriptions/s2", "family/f2/guideSubscriptions/s3"], "without orderBy, by document path");
  assert.equal((await db.collectionGroup("nested").get()).size, 1);
});

test("set with merge merges maps deeply; set without it replaces", async () => {
  const docs = new Map([["a/1", { keep: 1, pending: { status: "hidden", payload: { a: 1 } }, list: [1, 2] }]]);
  const db = memoryDb(docs);
  await db.doc("a/1").set({ pending: { operation_id: "op", payload: { b: 2 } }, list: [3] }, { merge: true });
  assert.deepEqual(docs.get("a/1"), { keep: 1, pending: { status: "hidden", operation_id: "op", payload: { a: 1, b: 2 } }, list: [3] });
  await db.doc("a/2").set({ x: 1 }, { merge: true });
  assert.deepEqual(docs.get("a/2"), { x: 1 });
  await db.doc("a/1").set({ only: true });
  assert.deepEqual(docs.get("a/1"), { only: true });
});

test("updateTime moves on every write, and lastUpdateTime fails with FAILED_PRECONDITION after another write", async () => {
  const docs = new Map([["family/f/todos/t", { window_end: "2031-01-02" }]]);
  const db = memoryDb(docs);
  const created = await db.doc("family/f/todos/t").get();
  assert.ok(created.updateTime instanceof Timestamp);
  assert.deepEqual((await db.doc("family/f/todos/t").get()).updateTime, created.updateTime, "a read does not move it");
  await created.ref.update({ window_end: "2031-01-01" }, { lastUpdateTime: created.updateTime });
  const updated = await db.doc("family/f/todos/t").get();
  assert.ok(updated.updateTime > created.updateTime || updated.updateTime.toMillis() > created.updateTime.toMillis());
  assert.deepEqual(updated.createTime, created.createTime);
  await assert.rejects(created.ref.update({ window_end: "2031-01-03" }, { lastUpdateTime: created.updateTime }),
    (error) => error.code === 9);
  assert.equal(docs.get("family/f/todos/t").window_end, "2031-01-01");
  const times = memoryDb(docs);
  assert.deepEqual((await times.doc("family/f/todos/t").get()).updateTime, updated.updateTime, "times outlive one stand-in");
});

test("every unsupported form throws a memoryDb: unsupported error", async () => {
  const db = memoryDb(new Map([["a/1", { n: 1, m: 1 }]]));
  const unsupported = /memoryDb: unsupported /;
  assert.throws(() => db.collection("a").where("n", "!=", 1), unsupported);
  assert.throws(() => db.collection("a").where("n", "array-contains", 1), unsupported);
  assert.throws(() => db.collection("a").where("n", "not-in", [1]), unsupported);
  assert.throws(() => db.collection("a").offset(1), unsupported);
  assert.throws(() => db.collection("a").endAt(1), unsupported);
  assert.throws(() => db.collection("a").limitToLast(1), unsupported);
  assert.throws(() => db.collection("a").select("n"), unsupported);
  assert.throws(() => db.collection("a").add({}), unsupported);
  await assert.rejects(db.collection("a").where("n", "<", 2).where("m", ">", 0).get(), unsupported);
  await assert.rejects(db.collection("a").where("n", "<", 2).orderBy("m").get(), unsupported);
  await assert.rejects(db.collectionGroup("a").orderBy("__name__").startAt("1").get(), unsupported);
  await assert.rejects(db.doc("a/1").update({ n: FieldValue.increment(1) }), unsupported);
  await assert.rejects(db.doc("a/1").set({ n: 2 }, { mergeFields: ["n"] }), unsupported);
  await assert.rejects(db.runTransaction(async (transaction) => transaction.get({ path: "a/1" })), unsupported);
});
