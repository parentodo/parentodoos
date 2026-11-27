"use strict";

// D7 r2 F3: what a parent's device hears from the real callables when its family is gone. The device ends a queued
// op on details.reason family_deleted or family_not_found (TodoLifecycleErrorClassifier.familyGoneReasons); an
// internal error is retryable, so the op was sent again until the family was purged. Only adapter-core.dbFor is
// replaced, so each reason comes from the code that produces it: resolveAuthContext and commitChainShift say
// family_not_found for a deleted family, and assertTransactionAuthority says family_deleted when the family is
// deleted between resolveAuthContext's read and the transaction. Nothing sends archived_parent: its one producer,
// validateChainShiftActor, has no caller, and an archived parent is refused as not_active_parent.

const test = require("node:test");
const assert = require("node:assert/strict");

const adapterCore = require("../src/adapter-core");

let db;
adapterCore.dbFor = () => db;
const exported = require("../index");

const UID = "uid-1";
const ISO = "2031-01-01T00:00:00.000Z";
const LIVE = { user_ids: [UID], active_parent_user_ids: [UID], archived_parent_user_ids: [], deleted_at: null };
const DELETED = { ...LIVE, deleted_at: ISO };
const ARCHIVED_PARENT = { ...LIVE, archived_parent_user_ids: [UID] };

function familyDocs(family) {
  return new Map([
    ["users/" + UID, { family_id: "family-1", member_id: "member-1" }],
    ["family/family-1", family],
    ["family/family-1/members/member-1", { role: "parent", user_id: UID, archived_at: null, deleted_at: null }],
  ]);
}

// Plain reads see `docs`; reads inside a transaction see `inTransaction`.
function fakeDb(docs, inTransaction = docs) {
  const snap = (source, path) => ({ id: path.split("/").pop(), exists: source.has(path), data: () => source.get(path) });
  const docRef = (path) => ({
    path,
    get: async () => snap(docs, path),
    collection: (name) => ({ doc: (id) => docRef(path + "/" + name + "/" + id) }),
  });
  return {
    collection: (name) => ({ doc: (id) => docRef(name + "/" + id) }),
    runTransaction: (callback) => callback({ get: async (ref) => snap(inTransaction, ref.path) }),
  };
}

const LIFECYCLE = { operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO };
const SHIFT = { operationId: "op-1", targetTodoId: "t1",
  chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, expectedUpdatedAtByTodoId: { t1: ISO } };

async function refusal(name, data) {
  let caught;
  await assert.rejects(
    exported[name].run({ auth: { uid: UID, token: {} }, data, rawRequest: { headers: {} } }),
    (error) => { caught = error; return true; },
  );
  return { code: caught.code, details: caught.details };
}

for (const name of ["archiveTodo", "restoreTodo", "hardDeleteExpiredTodo"]) {
  test(name + " on a deleted family answers not-found with details.reason family_not_found", async () => {
    db = fakeDb(familyDocs(DELETED));
    assert.deepEqual(await refusal(name, LIFECYCLE), { code: "not-found", details: { reason: "family_not_found" } });
  });

  test(name + " on a family deleted during the call answers failed-precondition with details.reason family_deleted", async () => {
    db = fakeDb(familyDocs(LIVE), familyDocs(DELETED));
    assert.deepEqual(await refusal(name, LIFECYCLE), { code: "failed-precondition", details: { reason: "family_deleted" } });
  });

  test(name + " refuses an archived parent as not_active_parent", async () => {
    db = fakeDb(familyDocs(ARCHIVED_PARENT));
    assert.deepEqual(await refusal(name, LIFECYCLE), { code: "permission-denied", details: { reason: "not_active_parent" } });
  });
}

test("commitChainShift on a deleted family answers not-found with details.reason family_not_found, never family_deleted", async () => {
  db = fakeDb(familyDocs(DELETED));
  assert.deepEqual(await refusal("commitChainShift", SHIFT), { code: "not-found", details: { reason: "family_not_found" } });
});

test("commitChainShift refuses an archived parent as not_active_parent, never archived_parent", async () => {
  db = fakeDb(familyDocs(ARCHIVED_PARENT));
  assert.deepEqual(await refusal("commitChainShift", SHIFT), { code: "permission-denied", details: { reason: "not_active_parent" } });
});
