"use strict";

// The real unsubscribeGuide on an in-memory Firestore, with literal expected writes. It pins what the callable
// writes (documents, order, fields) so that moving the write block into the planner changes nothing observable.
const test = require("node:test");
const assert = require("node:assert/strict");

const adapterCore = require("../src/adapter-core");

const NOW = new Date("2031-05-06T07:08:09.000Z");
const BEFORE = new Date("2031-05-01T00:00:00.000Z");
const FAMILY = "family/f1";
const SUB_ID = "g1__c1";
const SUB_PATH = `${FAMILY}/guideSubscriptions/${SUB_ID}`;
const OP_PATH = `${FAMILY}/lifecycleOperations/op1`;
const ARGS = {
  uid: "u1", familyId: "f1", operationId: "client-op", guideId: "g1", subjectMemberId: "c1", actorMemberId: "m1",
};

function snapshotOf(path, docs) {
  const data = docs.get(path);
  return { id: path.split("/").pop(), ref: { path }, exists: data !== undefined, data: () => data };
}

function collectionOf(docs, path, filter = null) {
  return {
    doc: (id) => docOf(docs, `${path}/${id}`),
    where: (field, op, value) => {
      assert.equal(op, "==");
      return collectionOf(docs, path, { field, value });
    },
    path,
    filter,
  };
}

function docOf(docs, path) {
  return { path, collection: (name) => collectionOf(docs, `${path}/${name}`) };
}

// Documents sort by id, as a Firestore query without orderBy returns them.
function fakeDb(seed) {
  const docs = new Map(Object.entries(seed).map(([path, data]) => [path, structuredClone(data)]));
  const writes = [];
  const db = {
    collection: (name) => collectionOf(docs, name),
    runTransaction: async (callback) => {
      const buffered = [];
      const transaction = {
        get: async (target) => {
          if (target.filter === undefined) return snapshotOf(target.path, docs);
          const prefix = `${target.path}/`;
          const rows = [...docs.keys()]
            .filter((path) => path.startsWith(prefix) && !path.slice(prefix.length).includes("/"))
            .filter((path) => !target.filter || docs.get(path)[target.filter.field] === target.filter.value)
            .sort()
            .map((path) => snapshotOf(path, docs));
          return { docs: rows };
        },
        update: (ref, fields) => buffered.push({ op: "update", path: ref.path, fields }),
        delete: (ref) => buffered.push({ op: "delete", path: ref.path }),
      };
      const result = await callback(transaction);
      for (const write of buffered) {
        writes.push(write);
        if (write.op === "delete") docs.delete(write.path);
        else docs.set(write.path, { ...docs.get(write.path), ...write.fields });
      }
      return result;
    },
  };
  return { db, writes, docs };
}

function unsubscribeOn(db) {
  const original = adapterCore.dbFor;
  const modulePath = require.resolve("../src/subscriptions");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => db;
  try {
    return require("../src/subscriptions").unsubscribeGuide;
  } finally {
    adapterCore.dbFor = original;
    delete require.cache[modulePath];
  }
}

function baseSeed(subscription, extra = {}) {
  return {
    "users/u1": { family_id: "f1", member_id: "m1" },
    [FAMILY]: { active_parent_user_ids: ["u1"] },
    [`${FAMILY}/members/m1`]: { role: "parent", user_id: "u1" },
    [SUB_PATH]: subscription,
    ...extra,
  };
}

const ACTIVE = { active: true, revision: 4, updated_at: BEFORE, unsubscribed_at: null, pending_generation: null };
const STAGED = { ...ACTIVE, pending_generation: { operation_id: "op1" }, pending_upgrade_to: 3, pending_upgrade_hash: "h3" };
const ENDED = {
  pending_generation: null, pending_upgrade_to: null, pending_upgrade_hash: null, unsubscribed_by: "m1",
  active: false, unsubscribed_at: NOW, updated_at: NOW,
};

function todo(fields) {
  return { subscription_id: SUB_ID, status: "pending", pending_generation: null, ...fields };
}

function run(seed, args = ARGS, now = NOW) {
  const fake = fakeDb(seed);
  return { fake, result: unsubscribeOn(fake.db)("parentodo-dev", args, now) };
}

test("an active subscription without a stage gets one update and nothing else", async () => {
  const { fake, result } = run(baseSeed(ACTIVE, {
    [`${FAMILY}/todos/t1`]: todo({}),
  }));
  assert.deepEqual(await result, {
    subscriptionId: SUB_ID, unsubscribed: true, revision: 5,
    updatedAt: "2031-05-06T07:08:09.000Z", acknowledgedAt: "2031-05-06T07:08:09.000Z",
  });
  assert.deepEqual(fake.writes, [{ op: "update", path: SUB_PATH, fields: { ...ENDED, revision: 5 } }]);
});

test("a stage is rolled back: hidden add deleted, staged Todos released, linked slot unlinked, operation superseded", async () => {
  const seed = baseSeed(STAGED, {
    [`${FAMILY}/todos/a-hidden`]: todo({ status: null, pending_generation: { operation_id: "op1" } }),
    [`${FAMILY}/todos/b-staged`]: todo({ pending_generation: { operation_id: "op1" } }),
    [`${FAMILY}/todos/c-slot`]: todo({
      status: "archived", archived_by: "system", pending_generation: { operation_id: "op1" },
    }),
    [`${FAMILY}/todos/d-plain`]: todo({}),
    [`${FAMILY}/todos/custom-1`]: { subscription_id: null, status: "pending" },
    [`${FAMILY}/todos/e-done`]: todo({ status: "done", pending_generation: { operation_id: "op1" } }),
    [OP_PATH]: { state: "running", lease: { owner: "w1" } },
  });
  const { fake, result } = run(seed);
  assert.equal((await result).revision, 5);
  assert.deepEqual(fake.writes, [
    { op: "update", path: SUB_PATH, fields: { ...ENDED, revision: 5 } },
    { op: "delete", path: `${FAMILY}/todos/a-hidden` },
    { op: "update", path: `${FAMILY}/todos/b-staged`, fields: { pending_generation: null, updated_at: NOW } },
    { op: "update", path: `${FAMILY}/todos/c-slot`, fields: { pending_generation: null, subscription_id: null, updated_at: NOW } },
    { op: "update", path: `${FAMILY}/todos/e-done`, fields: { pending_generation: null, updated_at: NOW } },
    {
      op: "update", path: OP_PATH,
      fields: { state: "superseded", terminal_reason: "subscription_unsubscribed", lease: null, updatedAt: NOW, updated_at: NOW },
    },
  ]);
  assert.deepEqual(fake.docs.get(`${FAMILY}/todos/d-plain`), todo({}));
});

for (const state of ["completed", "superseded", "failedPermanent"]) {
  test(`a ${state} operation is left alone`, async () => {
    const { fake, result } = run(baseSeed(STAGED, { [OP_PATH]: { state } }));
    await result;
    assert.deepEqual(fake.writes.map((write) => write.path), [SUB_PATH]);
    assert.deepEqual(fake.docs.get(OP_PATH), { state });
  });
}

test("a pending operation id with no operation document writes only the subscription", async () => {
  const { fake, result } = run(baseSeed(STAGED));
  await result;
  assert.deepEqual(fake.writes.map((write) => write.path), [SUB_PATH]);
});

test("an actor member that is missing is refused before anything is read or written", async () => {
  const { fake, result } = run(baseSeed(ACTIVE), { ...ARGS, actorMemberId: undefined });
  await assert.rejects(result, { message: "not_family_member" });
  assert.deepEqual(fake.writes, []);
});

test("the actor member id is recorded as unsubscribed_by", async () => {
  const { fake, result } = run(baseSeed(ACTIVE));
  await result;
  assert.equal(fake.docs.get(SUB_PATH).unsubscribed_by, "m1");
});

test("an already unsubscribed subscription returns its stored state and writes nothing", async () => {
  const ended = { active: false, unsubscribed_at: BEFORE, revision: 7, updated_at: BEFORE };
  const { fake, result } = run(baseSeed(ended, { [`${FAMILY}/todos/b`]: todo({ pending_generation: { operation_id: "x" } }) }));
  assert.deepEqual(await result, {
    subscriptionId: SUB_ID, unsubscribed: true, revision: 7, idempotent: true,
    updatedAt: "2031-05-01T00:00:00.000Z", acknowledgedAt: "2031-05-01T00:00:00.000Z",
  });
  assert.deepEqual(fake.writes, []);
});

test("a stale expectedSubscriptionUpdatedAt is refused and writes nothing", async () => {
  const { fake, result } = run(baseSeed(ACTIVE), { ...ARGS, expectedSubscriptionUpdatedAt: "2031-04-01T00:00:00.000Z" });
  await assert.rejects(result, { message: "stale_subscription_updated_at" });
  assert.deepEqual(fake.writes, []);
});

test("a matching expectedSubscriptionUpdatedAt goes through", async () => {
  const { fake, result } = run(baseSeed(ACTIVE), { ...ARGS, expectedSubscriptionUpdatedAt: BEFORE.toISOString() });
  assert.equal((await result).revision, 5);
  assert.equal(fake.writes.length, 1);
});

test("a missing subscription is refused", async () => {
  const seed = baseSeed(ACTIVE);
  delete seed[SUB_PATH];
  const { fake, result } = run(seed);
  await assert.rejects(result, { message: "subscription_not_found" });
  assert.deepEqual(fake.writes, []);
});
