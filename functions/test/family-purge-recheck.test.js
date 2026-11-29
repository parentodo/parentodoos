"use strict";
// recheckPurgedFamilies (D6) against a fake Firestore: a due marker re-checks only a family whose purge finished.
// A marker written before a purge that then died (r2 B3) must leave the family, its user links and short codes
// to the next daily purge, which purges and re-marks it.
const test = require("node:test");
const assert = require("node:assert/strict");
const { recheckPurgedFamilies, purgeFamily } = require("../src/family-purge");

function fakeDb({ families, markers }) {
  const deleted = { families: [], markers: [] };
  const cleared = [];
  const db = {
    collection(name) {
      if (name === "purgedFamilies") {
        return {
          where: () => ({
            limit: () => ({
              get: async () => {
                const docs = markers.map((id) => ({ id, ref: {
                  delete: async () => { deleted.markers.push(id); },
                  update: async (fields) => { if (Object.keys(fields).join() === "recheck_after") cleared.push(id); },
                } }));
                return { docs, size: docs.length };
              },
            }),
          }),
        };
      }
      if (name === "family") return { doc: (id) => ({ id, path: "family/" + id, get: async () => ({ exists: families.includes(id) }) }) };
      throw new Error("unexpected collection " + name);
    },
    recursiveDelete: async (ref) => { deleted.families.push(ref.id); },
  };
  return { db, deleted, cleared };
}

test("r2 B3: a due marker on a family that still exists keeps the family and the marker", async () => {
  const { db, deleted, cleared } = fakeDb({ families: ["live"], markers: ["live", "gone"] });
  await recheckPurgedFamilies(db, new Date("2026-01-06T09:00:00Z"));
  assert.deepEqual(deleted.families, ["gone"], "only the purged family's path is swept again");
  assert.deepEqual(cleared, ["gone"], "the live family's marker stays due for the next daily purge");
});

test("family ID reuse: the re-check keeps the tombstone and only takes it out of the queue", async () => {
  const { db, deleted, cleared } = fakeDb({ families: [], markers: ["gone"] });
  await recheckPurgedFamilies(db, new Date("2026-01-06T09:00:00Z"));
  assert.deepEqual(deleted.markers, [], "the tombstone is permanent");
  assert.deepEqual(cleared, ["gone"], "recheck_after is cleared, so the marker is no longer due");
});

function purgeDb(now) {
  const log = [];
  const past = new Date(now.getTime() - 1000);
  const db = {
    collection(name) {
      return { doc: (id) => ({
        id, path: `${name}/${id}`,
        get: async () => (name === "users" ? { exists: true, data: () => ({ family_id: "F" }) } : { exists: false }),
        set: async (data, options) => { log.push({ op: "set", path: `${name}/${id}`, data, options }); },
      }) };
    },
    batch() {
      const ops = [];
      return {
        delete: (ref) => ops.push({ op: "delete", path: ref.path }),
        update: (ref) => ops.push({ op: "update", path: ref.path }),
        commit: async () => { log.push(...ops); },
      };
    },
    getAll: async (...refs) => refs.map((ref) => ({ exists: true, data: () => ({ family_id: "F" }), ref })),
    runTransaction: async (fn) => fn({
      getAll: async (...refs) => refs.map((ref) => ({ exists: true, data: () => ({ family_id: "F" }), ref })),
      update: (ref) => { log.push({ op: "update", path: ref.path }); },
    }),
    recursiveDelete: async (ref) => { log.push({ op: "delete", path: ref.path }); },
  };
  let todosLeft = true;
  const todos = {
    id: "todos", firestore: db,
    select: () => ({ limit: () => ({ get: async () => {
      const docs = todosLeft ? [{ ref: { path: "family/F/todos/t1" } }] : [];
      todosLeft = false;
      return { docs, size: docs.length, empty: docs.length === 0 };
    } }) }),
  };
  const familyRef = {
    id: "F", path: "family/F", firestore: db,
    get: async () => ({ exists: true, data: () => ({ active_parent_user_ids: [], user_ids: ["u"], deleted_at: past, scheduled_hard_delete_at: past }) }),
    collection: () => ({ select: () => ({ get: async () => ({ docs: [{ data: () => ({ short_code: "CODE" }) }] }) }) }),
    listCollections: async () => [todos],
  };
  return { db, familyRef, log };
}

for (const markRecheck of [false, true]) {
  test(`family ID reuse: purgeFamily writes the tombstone before its first delete (${markRecheck ? "daily purge" : "account deletion step 5"})`, async () => {
    const now = new Date("2026-01-06T09:00:00Z");
    const { db, familyRef, log } = purgeDb(now);
    assert.equal((await purgeFamily(db, familyRef, now, { markRecheck })).state, "purged");
    const tombstone = log.findIndex((entry) => entry.op === "set" && entry.path === "purgedFamilies/F");
    const order = JSON.stringify(log.map((entry) => entry.op + " " + entry.path));
    assert.ok(log.some((entry) => entry.op === "update" && entry.path === "users/u"), `the user link is cleared: ${order}`);
    assert.ok(log.some((entry) => entry.op === "update" && entry.path === "inviteShortCodes/CODE"), `the invite's short code is quarantined: ${order}`);
    assert.equal(tombstone, 0, `the tombstone is the first write, before the user links and short codes: ${order}`);
    assert.equal(log.at(-1).path, "family/F", "the family document is the last delete");
    const { data, options } = log[tombstone];
    assert.deepEqual(options, { merge: true }, "merge keeps a pending recheck_after");
    assert.deepEqual(Object.keys(data).sort(), markRecheck ? ["purged_at", "recheck_after"] : ["purged_at"]);
  });
}
