"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const adapterCore = require("../src/adapter-core");

let db;
adapterCore.dbFor = () => db;
require("../src/client-civil-today").acceptedClientCivilToday = (value) => value;
const exported = require("../index");

const UID = "uid-1";
const ISO = "2031-01-01T00:00:00.000Z";
const LINKED = { family_id: "family-1", member_id: "member-1" };
const UNLINKED = { family_id: null, member_id: null };
const LIVE = { user_ids: [UID], active_parent_user_ids: [UID], archived_parent_user_ids: [], deleted_at: null };
const DELETED = { user_ids: [], active_parent_user_ids: [], archived_parent_user_ids: [UID], deleted_at: ISO };

function docs(user, family) {
  return new Map([
    ["users/" + UID, user],
    ["family/family-1", family],
    ["family/family-1/members/member-1", { role: "parent", user_id: UID, archived_at: null, deleted_at: null }],
  ]);
}
const BEFORE = docs(LINKED, LIVE);
const AFTER = docs(UNLINKED, DELETED);

// The last parent's departure is one commit: it clears users/{uid}.family_id and deletes the family. It commits right
// after the read numbered departAfterRead (0: before any read). A plain get reads the store as it is at that moment; a
// transaction reads one snapshot, taken at its first read, as a Firestore transaction does.
function fakeDb(departAfterRead) {
  let state = departAfterRead === 0 ? AFTER : BEFORE;
  let reads = 0;
  const read = (source, path) => {
    const result = { id: path.split("/").pop(), exists: source.has(path), data: () => source.get(path) };
    reads += 1;
    if (reads === departAfterRead) state = AFTER;
    return result;
  };
  const docRef = (path) => ({
    path,
    get: async () => read(state, path),
    collection: (name) => ({ doc: (id) => docRef(path + "/" + name + "/" + id) }),
  });
  return {
    departed: () => state === AFTER,
    collection: (name) => ({ doc: (id) => docRef(name + "/" + id) }),
    runTransaction: (callback) => {
      let snapshot;
      return callback({ get: async (ref) => read(snapshot ??= state, ref.path) });
    },
  };
}

const CALLABLES = {
  archiveTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, resolvesAuth: true },
  restoreTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, resolvesAuth: true },
  hardDeleteExpiredTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, resolvesAuth: true },
  upgradeGuide: { data: { operationId: "op-1", guideId: "g1", subjectMemberId: "m2", toVersion: 2, today: "2031-01-01" },
    resolvesAuth: true },
  unsubscribeGuide: { data: { operationId: "op-1", guideId: "g1", subjectMemberId: "m2" }, resolvesAuth: true },
  archiveMember: { data: { familyId: "family-1", memberId: "m2", reason: "left" }, resolvesAuth: true },
  restoreMember: { data: { memberId: "m2", restoreTodos: false, expectedMemberRevision: 0 }, resolvesAuth: true },
  commitChainShift: { data: { operationId: "op-1", targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, expectedUpdatedAtByTodoId: { t1: ISO } }, resolvesAuth: false },
};

async function refusal(name) {
  let caught;
  await assert.rejects(
    exported[name].run({ auth: { uid: UID, token: {} }, data: CALLABLES[name].data, rawRequest: { headers: {} } }),
    (error) => { caught = error; return true; },
  );
  return { code: caught.code, details: caught.details };
}

const NOT_FAMILY_MEMBER = { code: "permission-denied", details: { reason: "not_family_member" } };

for (const [name, { resolvesAuth }] of Object.entries(CALLABLES)) {
  test(name + " after the departure answers not_family_member", async () => {
    db = fakeDb(0);
    assert.deepEqual(await refusal(name), NOT_FAMILY_MEMBER);
  });

  if (!resolvesAuth) continue;

  // resolveAuthContext reads the user, the family and the member: the departure lands after each of them in turn.
  for (const departAfterRead of [1, 2, 3]) {
    test(name + " with the departure committed after read " + departAfterRead + " answers not_family_member", async () => {
      db = fakeDb(departAfterRead);
      assert.deepEqual(await refusal(name), NOT_FAMILY_MEMBER);
      assert.ok(db.departed(), "the departure committed during the call");
    });
  }
}
