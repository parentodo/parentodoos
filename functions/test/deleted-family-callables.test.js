"use strict";

// D7 r2 F3: what a parent's device hears from the real callables when its family is deleted. Only adapter-core.dbFor
// is replaced, so each reason comes from the code that produces it.
//
// The one writer of family.deleted_at is the last parent's departure (departParent on the device), and the same
// commit clears users/{uid}.family_id; the Rules require it (validSelfParentDepartureUserAfter). So a read that sees
// the deleted family and still sees the user's link is a race, and only resolveAuthContext can lose it: it reads the
// user doc and then the family doc outside a transaction. It answers family_not_found, which the callables that
// call it left unmapped (500 internal, retried by the device). Every transactional check reads the user link first
// and answers not_family_member, so family_deleted (assertTransactionAuthority) and archived_parent
// (validateChainShiftActor, which has no caller) reach no device from data the app can write.

const test = require("node:test");
const assert = require("node:assert/strict");

const adapterCore = require("../src/adapter-core");

let db;
adapterCore.dbFor = () => db;
// upgradeGuide checks the client's civil today against the server clock before membership; accept any value here.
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
// resolveAuthContext read the user doc before the departure and the family doc after it.
const TORN = docs(LINKED, DELETED);

// Plain reads see `plain`; reads inside a transaction see `inTransaction`, one consistent state.
function fakeDb(plain, inTransaction) {
  const snap = (source, path) => ({ id: path.split("/").pop(), exists: source.has(path), data: () => source.get(path) });
  const docRef = (path) => ({
    path,
    get: async () => snap(plain, path),
    collection: (name) => ({ doc: (id) => docRef(path + "/" + name + "/" + id) }),
  });
  return {
    collection: (name) => ({ doc: (id) => docRef(name + "/" + id) }),
    runTransaction: (callback) => callback({ get: async (ref) => snap(inTransaction, ref.path) }),
  };
}

// A payload each callable accepts, and whether it calls resolveAuthContext before its transaction.
const CALLABLES = {
  archiveTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, plainRead: true },
  restoreTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, plainRead: true },
  hardDeleteExpiredTodo: { data: { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }, plainRead: true },
  upgradeGuide: { data: { operationId: "op-1", guideId: "g1", subjectMemberId: "m2", toVersion: 2, today: "2031-01-01" },
    plainRead: true },
  unsubscribeGuide: { data: { operationId: "op-1", guideId: "g1", subjectMemberId: "m2" }, plainRead: true },
  archiveMember: { data: { familyId: "family-1", memberId: "m2", reason: "left" }, plainRead: true },
  restoreMember: { data: { memberId: "m2", restoreTodos: false, expectedMemberRevision: 0 }, plainRead: true },
  commitChainShift: { data: { operationId: "op-1", targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, expectedUpdatedAtByTodoId: { t1: ISO } }, plainRead: false },
};
// resolveCustomTodoWindow and createFamilyInvite are not driven here. Like commitChainShift they read the user link
// and the family in one transaction, so they cannot see the torn state.

async function refusal(name) {
  let caught;
  await assert.rejects(
    exported[name].run({ auth: { uid: UID, token: {} }, data: CALLABLES[name].data, rawRequest: { headers: {} } }),
    (error) => { caught = error; return true; },
  );
  return { code: caught.code, details: caught.details };
}

const NOT_FAMILY_MEMBER = { code: "permission-denied", details: { reason: "not_family_member" } };

for (const [name, { plainRead }] of Object.entries(CALLABLES)) {
  test(name + " after the family was deleted answers not_family_member", async () => {
    db = fakeDb(AFTER, AFTER);
    assert.deepEqual(await refusal(name), NOT_FAMILY_MEMBER);
  });

  if (!plainRead) continue;

  test(name + " whose resolveAuthContext straddles the deletion answers not-found with details.reason family_not_found", async () => {
    db = fakeDb(TORN, AFTER);
    assert.deepEqual(await refusal(name), { code: "not-found", details: { reason: "family_not_found" } });
  });

  test(name + " whose family is deleted after resolveAuthContext answers not_family_member, not family_deleted", async () => {
    db = fakeDb(BEFORE, AFTER);
    assert.deepEqual(await refusal(name), NOT_FAMILY_MEMBER);
  });
}
