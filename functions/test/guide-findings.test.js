"use strict";
// Pins of M-GUIDE findings F9, F10 and F11 (design-mguide-v2 sections 2 and 13, plan step 2).
// Each test asserts what the code does TODAY, which breaks a Guide rule (GR id in the test name). When the fix
// named in the test lands (seams GS4, GS5, GS7), the test fails: the fix commit turns it into the decided assertion
// in the same change. Firestore is an in-memory stand-in injected through adapter-core.dbFor, and the upgrade is
// stopped at its first write (createLifecycleOperation), whose target list is exactly what the call would stage.
const test = require("node:test");
const assert = require("node:assert/strict");
const adapterCore = require("../src/adapter-core");
const operationsStore = require("../src/lifecycle-operations-store");
const { resolveWindow, civilNoon } = require("../src/lifecycle-dates");

const NOW = new Date("2026-11-23T12:00:00.000Z");
const TODAY = "2026-11-23";

// --- F11, GR-02b (DC-WOM): a weekOfMonth target whose base day is already inside the target week ----------------
// Decided: start on the base day (golden rows GG03, GG06). Today Node jumps to the target week of the next month.
// Fixed by GS4 (nextWeekOfMonthStart in functions/src/lifecycle-dates.js).
const weekRule = (weekOfMonth) => ({
  calendar: "gregorian", distance: {}, target: { weekOfMonth }, window_duration: { day: 7 },
});

test("F11 GR-02b GG03: base 2027-05-05 (Wed, inside week 2), target week 2 starts 2027-06-07 today, decided 2027-05-05", () => {
  const window = resolveWindow(civilNoon("2027-05-05"), weekRule(2), 0);
  assert.deepEqual(window, { window_start: "2027-06-07", window_end: "2027-06-13", precision: "week" });
});

test("F11 GR-02b GG06: base 2027-05-02 (Sun, still week 1), target week 1 starts 2027-06-01 today, decided 2027-05-02", () => {
  const window = resolveWindow(civilNoon("2027-05-02"), weekRule(1), 0);
  assert.deepEqual(window, { window_start: "2027-06-01", window_end: "2027-06-07", precision: "week" });
});

// --- Upgrade stand-in ---------------------------------------------------------------------------------------------
// The reads applyCriticalGuideUpgrade makes before its first write: a collection-group or family-scoped
// subscription query (== and <), member and lifecycle-operation documents, and a todos equality query.
// Any other query form throws, so a fix that reads differently fails loudly instead of matching nothing.
function memoryDb(docs) {
  const snap = (docPath) => ({
    id: docPath.split("/").pop(),
    exists: docs.has(docPath),
    ref: docRef(docPath),
    data: () => (docs.has(docPath) ? structuredClone(docs.get(docPath)) : undefined),
  });
  const matches = { "==": (a, b) => (a ?? null) === b, "<": (a, b) => typeof a === "number" && a < b };
  const query = (select, filters = []) => ({
    where: (field, op, value) => {
      if (!matches[op]) throw new Error(`memoryDb: unsupported query operator ${op}`);
      return query(select, [...filters, { field, op, value }]);
    },
    get: async () => ({
      docs: [...docs.keys()].filter(select).sort()
        .filter((key) => filters.every(({ field, op, value }) => matches[op](docs.get(key)[field], value)))
        .map(snap),
    }),
  });
  const inCollection = (collPath) => (key) => key.startsWith(`${collPath}/`) && !key.slice(collPath.length + 1).includes("/");
  const collectionRef = (collPath) => ({ ...query(inCollection(collPath)), doc: (id) => docRef(`${collPath}/${id}`) });
  function docRef(docPath) {
    const parts = docPath.split("/");
    const parentPath = parts.slice(0, -1).join("/");
    return {
      path: docPath,
      id: parts[parts.length - 1],
      parent: { id: parentPath.split("/").pop(), parent: parts.length > 2 ? docRef(parts.slice(0, -2).join("/")) : null },
      collection: (name) => collectionRef(`${docPath}/${name}`),
      get: async () => snap(docPath),
    };
  }
  return {
    collection: (name) => collectionRef(name),
    collectionGroup: (name) => query((key) => key.split("/").slice(-2, -1)[0] === name),
  };
}

class StoppedAtFirstWrite extends Error {}

// Runs the real applyCriticalGuideUpgrade against the stand-in and returns the target ids the operation would
// stage, per family. The module destructures dbFor and createLifecycleOperation when it loads, so both are
// replaced first and the module is loaded fresh.
async function stagedTargets(docs, guideId, guideData, toVersion, scope = null) {
  const db = memoryDb(docs);
  const staged = [];
  const originalDbFor = adapterCore.dbFor;
  const originalCreate = operationsStore.createLifecycleOperation;
  const modulePath = require.resolve("../src/guide-upgrade-apply");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => db;
  operationsStore.createLifecycleOperation = async (_databaseId, familyId, _type, targetIds) => {
    staged.push({ familyId, targetIds: [...targetIds].sort() });
    throw new StoppedAtFirstWrite();
  };
  try {
    const { applyCriticalGuideUpgrade } = require("../src/guide-upgrade-apply");
    await assert.rejects(
      applyCriticalGuideUpgrade("parentodo-dev", guideId, guideData, toVersion, NOW, scope),
      StoppedAtFirstWrite,
    );
  } finally {
    adapterCore.dbFor = originalDbFor;
    operationsStore.createLifecycleOperation = originalCreate;
    delete require.cache[modulePath];
  }
  return staged;
}

const GUIDE = "kr_test_guide";
const rule = (distance) => ({ calendar: "gregorian", distance, target: null, window_duration: { month: 1 } });
const child = (birthCivilDate) => ({ role: "child", birth_civil_date: birthCivilDate, deleted_at: null });
const subscription = (memberId, fields = {}) => ({
  guide_id: GUIDE, guide_version: 1, subject_member_id: memberId, anchor_ref: { kind: "birth_date" },
  active: true, unsubscribed_at: null, ...fields,
});
const pendingTodo = (subscriptionId, itemId, memberId, window) => ({
  guide_id: GUIDE, subscription_id: subscriptionId, source_guide_item_id: itemId, subject_member_id: memberId,
  status: "pending", shift_intent: { kind: "none" }, anchor_ref: { kind: "birth_date", owner_member_id: memberId },
  schedule_rule: rule({ year: 10 }), ...window,
});

// --- F9, GR-06c (DC-UPGRADE): an upgrade adds an item whose window already ended --------------------------------
// Decided: a v2 item with no Todo document is created only if its window ends today or later. Today every such
// item is staged. Fixed by GS5 (the add loop in functions/src/guide-upgrade-apply.js).
test("F9 GR-06c: an upgrade stages an added item whose window ended (2020-02-29 < today) beside a future one", async () => {
  const items = [
    { id: "a", title: "kept", schedule_rule: rule({ year: 10 }) },
    { id: "ended", title: "added, ended", schedule_rule: rule({ month: 1 }) },
    { id: "future", title: "added, future", schedule_rule: rule({ year: 10, month: 1 }) },
  ];
  const ended = resolveWindow(civilNoon("2020-01-01"), items[1].schedule_rule, 0);
  assert.equal(ended.window_end, "2020-02-29");
  assert.ok(ended.window_end < TODAY);
  assert.ok(resolveWindow(civilNoon("2020-01-01"), items[2].schedule_rule, 0).window_start > TODAY);

  const docs = new Map([
    ["family/f1/members/c1", child("2020-01-01")],
    ["family/f1/guideSubscriptions/kr_test_guide__c1", subscription("c1")],
    ["family/f1/todos/kr_test_guide__c1__a", pendingTodo("kr_test_guide__c1", "a", "c1", {
      window_start: "2030-01-01", window_end: "2030-01-31",
    })],
  ]);
  const staged = await stagedTargets(docs, GUIDE, { items }, 2, { familyId: "f1", subjectMemberId: "c1", operationId: "op-1" });
  assert.deepEqual(staged, [{
    familyId: "f1",
    targetIds: [
      "kr_test_guide__c1__a",
      "kr_test_guide__c1__ended",
      "kr_test_guide__c1__future",
      "subscription:kr_test_guide__c1",
    ],
  }]);
});

// --- F10, GR-07: the upgrade query keeps an unsubscribed subscription ----------------------------------------------
// Decided: an upgrade never stages or finalizes for an unsubscribed subscription. Today the trigger's query filters
// on guide_id and guide_version only, so the unsubscribed subscription and its pending Todo are staged (and the
// finalizer then throws guide_upgrade_superseded). Fixed by GS7 (scopedSubscriptions in guide-upgrade-apply.js).
test("F10 GR-07: the trigger upgrade stages an unsubscribed subscription and its pending Todo", async () => {
  const items = [{ id: "a", title: "moved by v2", schedule_rule: rule({ year: 10, month: 2 }) }];
  const window = { window_start: "2030-01-01", window_end: "2030-01-31" };
  const docs = new Map([
    ["family/f2/members/c1", child("2020-01-01")],
    ["family/f2/members/c2", child("2021-06-15")],
    ["family/f2/guideSubscriptions/kr_test_guide__c1", subscription("c1")],
    ["family/f2/guideSubscriptions/kr_test_guide__c2", subscription("c2", {
      active: false, unsubscribed_at: new Date("2026-10-01T00:00:00.000Z"),
    })],
    ["family/f2/todos/kr_test_guide__c1__a", pendingTodo("kr_test_guide__c1", "a", "c1", window)],
    ["family/f2/todos/kr_test_guide__c2__a", pendingTodo("kr_test_guide__c2", "a", "c2", window)],
  ]);
  const staged = await stagedTargets(docs, GUIDE, { items }, 2);
  assert.deepEqual(staged, [{
    familyId: "f2",
    targetIds: [
      "kr_test_guide__c1__a",
      "kr_test_guide__c2__a",
      "subscription:kr_test_guide__c1",
      "subscription:kr_test_guide__c2",
    ],
  }]);
});
