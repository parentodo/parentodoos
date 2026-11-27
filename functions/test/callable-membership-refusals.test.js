"use strict";

// D7 / LC5 (review r1 of sync-d-d7, agreed with the server side, fix/lc5-deactivation): a parent who left the family
// or was deactivated gets a definite answer from every callable it can still reach: HttpsError permission-denied
// with details.reason not_family_member (users/{uid}.family_id is null, so it comes first) or not_active_parent.
// The device ends a queued op on that reason alone (TodoLifecycleErrorClassifier .membershipEnded); any other
// permission-denied stays on the drain path. The callable list comes from functions/index.js, so a callable added
// later must be put in one of the two tables below, and a membership callable without the mapping fails here.

const test = require("node:test");
const assert = require("node:assert/strict");

const adapter = require("../src/firestore-adapter");

// Every adapter call refuses with the reason under test, as resolveAuthContext and the adapters do for a departed or
// deactivated parent (adapter-core.js, chain-shift.js, custom-todos.js). The index modules destructure the adapter
// when they load, so the stubs go in before functions/index.js is required.
let refusal = "not_family_member";
for (const name of Object.keys(adapter)) {
  if (typeof adapter[name] === "function") adapter[name] = async () => { throw new Error(refusal); };
}
// upgradeGuide checks the client's civil today against the server clock before membership; accept any value here.
require("../src/client-civil-today").acceptedClientCivilToday = (value) => value;
const exported = require("../index");
const callables = Object.entries(exported).filter(([, fn]) => fn?.__endpoint?.callableTrigger).map(([name]) => name);

const ISO = "2031-01-01T00:00:00.000Z";
// A payload each callable accepts, so the call reaches its membership check.
const MEMBERSHIP = {
  commitChainShift: () => ({ operationId: "op-1", targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, expectedUpdatedAtByTodoId: { t1: ISO } }),
  resolveCustomTodoWindow: () => ({}),
  archiveTodo: () => ({ operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }),
  restoreTodo: () => ({ operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }),
  hardDeleteExpiredTodo: () => ({ operationId: "op-1", todoId: "t1", expectedUpdatedAt: ISO }),
  upgradeGuide: () => ({ operationId: "op-1", guideId: "g1", subjectMemberId: "m2", toVersion: 2, today: "2031-01-01" }),
  unsubscribeGuide: () => ({ operationId: "op-1", guideId: "g1", subjectMemberId: "m2" }),
  archiveMember: () => ({ familyId: "f1", memberId: "m2", reason: "left" }),
  restoreMember: () => ({ memberId: "m2", restoreTodos: false, expectedMemberRevision: 0 }),
  createFamilyInvite: () => ({ familyId: "f1" }),
};
// Callables that are not a family member's path, with why.
const NOT_MEMBERSHIP = {
  lookupFamilyInvite: "reads an invite by token or short code before the caller joins any family",
  acceptJoinFamily: "joins a family; it refuses another user with auth_user_mismatch, not a membership reason",
};

test("every exported callable is in exactly one table, so a new callable has to say how it refuses an ex-parent", () => {
  assert.ok(callables.length >= 12, "functions/index.js exports the callables: " + callables.join(", "));
  const both = callables.filter((name) => name in MEMBERSHIP && name in NOT_MEMBERSHIP);
  const neither = callables.filter((name) => !(name in MEMBERSHIP) && !(name in NOT_MEMBERSHIP));
  assert.deepEqual({ both, neither }, { both: [], neither: [] });
  const stale = [...Object.keys(MEMBERSHIP), ...Object.keys(NOT_MEMBERSHIP)].filter((name) => !callables.includes(name));
  assert.deepEqual(stale, [], "a table entry names a callable functions/index.js no longer exports");
});

// D7 r2 F3: a family that is gone, by the callables that can meet each reason and the code each answers with.
// family_not_found comes from resolveAuthContext and from commitChainShift's own read; family_deleted comes from
// assertTransactionAuthority, when the family is deleted after resolveAuthContext read it. The device ends a queued
// op on either reason (TodoLifecycleErrorClassifier.familyGoneReasons). An unmapped reason answers internal, which
// the device retries until the family is purged. deleted-family-callables.test.js runs the producers themselves.
const FAMILY_GONE = {
  family_not_found: {
    "not-found": ["commitChainShift", "archiveTodo", "restoreTodo", "hardDeleteExpiredTodo", "upgradeGuide",
      "unsubscribeGuide", "archiveMember", "restoreMember"],
  },
  family_deleted: {
    "failed-precondition": ["archiveTodo", "restoreTodo", "hardDeleteExpiredTodo", "upgradeGuide", "unsubscribeGuide"],
    "permission-denied": ["archiveMember", "restoreMember", "createFamilyInvite"],
  },
};

for (const [reason, byCode] of Object.entries(FAMILY_GONE)) {
  for (const [code, names] of Object.entries(byCode)) {
    for (const name of names) {
      test(name + " answers " + reason + " as " + code + " with details.reason", async () => {
        refusal = reason;
        await assert.rejects(
          exported[name].run({ auth: { uid: "uid-1", token: {} }, data: MEMBERSHIP[name](), rawRequest: { headers: {} } }),
          (error) => {
            assert.equal(error.code, code, name + ": " + error.code + " " + error.message);
            assert.deepEqual(error.details, { reason }, name + " details");
            return true;
          },
        );
      });
    }
  }
}

for (const reason of ["not_family_member", "not_active_parent"]) {
  for (const name of Object.keys(MEMBERSHIP)) {
    test(name + " answers " + reason + " as permission-denied with details.reason", async () => {
      refusal = reason;
      await assert.rejects(
        exported[name].run({ auth: { uid: "uid-1", token: {} }, data: MEMBERSHIP[name](), rawRequest: { headers: {} } }),
        (error) => {
          assert.equal(error.code, "permission-denied", name + ": " + error.code + " " + error.message);
          assert.deepEqual(error.details, { reason }, name + " details");
          return true;
        },
      );
    });
  }
}
