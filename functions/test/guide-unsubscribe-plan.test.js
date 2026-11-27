"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const { isUnsubscribed, normalizeDate, pendingOperationId, planGuideUnsubscribe } = require("../src/guide-unsubscribe-plan");

const NOW = new Date("2031-05-06T07:08:09.000Z");
const subscription = (data = {}) => ({ id: "g1__c1", data: { active: true, revision: 4, ...data } });
const todo = (id, data) => ({ id, data: { subscription_id: "g1__c1", status: "pending", pending_generation: null, ...data } });
const staged = { operation_id: "op1" };
const plan = (overrides = {}) => planGuideUnsubscribe({
  subscription: subscription(), todos: [], pendingOperation: null, now: NOW, actor: "m1", ...overrides,
});

test("an unsubscribed subscription plans nothing", () => {
  const ended = subscription({ active: false, unsubscribed_at: NOW, pending_generation: staged });
  assert.deepEqual(plan({ subscription: ended, todos: [todo("t", { pending_generation: staged })] }), []);
});

test("an active subscription without a stage plans one update", () => {
  assert.deepEqual(plan({ todos: [todo("t1", {}), todo("t2", { status: "done" })] }), [{
    op: "update", collection: "guideSubscriptions", id: "g1__c1",
    fields: {
      active: false, unsubscribed_at: NOW, unsubscribed_by: "m1", pending_generation: null,
      pending_upgrade_to: null, pending_upgrade_hash: null, updated_at: NOW, revision: 5,
    },
  }]);
});

test("the actor defaults to system and a missing revision counts as 0", () => {
  const [intent] = plan({ subscription: { id: "g1__c1", data: { active: true } }, actor: undefined });
  assert.equal(intent.fields.unsubscribed_by, "system");
  assert.equal(intent.fields.revision, 1);
});

test("active false without a valid unsubscribed_at is still planned", () => {
  for (const unsubscribed_at of [null, undefined, "not a date", {}]) {
    assert.equal(plan({ subscription: subscription({ active: false, unsubscribed_at }) }).length, 1);
  }
});

test("a staged hidden add is deleted, staged Todos are released, in the order given", () => {
  const intents = plan({
    todos: [
      todo("a", { status: null, pending_generation: staged }),
      todo("b", { pending_generation: staged }),
      todo("c", { status: "done", pending_generation: staged }),
      todo("d", {}),
    ],
  });
  assert.deepEqual(intents.slice(1), [
    { op: "delete", collection: "todos", id: "a" },
    { op: "update", collection: "todos", id: "b", fields: { pending_generation: null, updated_at: NOW } },
    { op: "update", collection: "todos", id: "c", fields: { pending_generation: null, updated_at: NOW } },
  ]);
});

test("an archived slot that the stage linked is unlinked", () => {
  const slot = todo("s", { status: "archived", archived_by: "system", pending_generation: staged });
  assert.deepEqual(plan({ todos: [slot] })[1].fields, { pending_generation: null, subscription_id: null, updated_at: NOW });
  const byParent = todo("p", { status: "archived", archived_by: "m1", pending_generation: staged });
  assert.deepEqual(plan({ todos: [byParent] })[1].fields, { pending_generation: null, updated_at: NOW });
});

test("the operation is superseded unless it already ended", () => {
  const expected = {
    op: "update", collection: "lifecycleOperations", id: "op1",
    fields: { state: "superseded", terminal_reason: "subscription_unsubscribed", lease: null, updatedAt: NOW, updated_at: NOW },
  };
  for (const state of ["queued", "running", "retry", undefined]) {
    assert.deepEqual(plan({ pendingOperation: { id: "op1", data: { state } } }).slice(1), [expected], String(state));
  }
  for (const state of ["completed", "superseded", "failedPermanent"]) {
    assert.deepEqual(plan({ pendingOperation: { id: "op1", data: { state } } }).slice(1), [], state);
  }
});

test("intents are ordered subscription, Todos, operation", () => {
  const intents = plan({
    todos: [todo("a", { status: null, pending_generation: staged }), todo("b", { pending_generation: staged })],
    pendingOperation: { id: "op1", data: { state: "running" } },
  });
  assert.deepEqual(intents.map((i) => `${i.op}:${i.collection}/${i.id}`), [
    "update:guideSubscriptions/g1__c1", "delete:todos/a", "update:todos/b", "update:lifecycleOperations/op1",
  ]);
});

test("isUnsubscribed reads active false and a valid unsubscribed_at", () => {
  assert.equal(isUnsubscribed({ active: false, unsubscribed_at: NOW }), true);
  assert.equal(isUnsubscribed({ active: false, unsubscribed_at: { toDate: () => NOW } }), true);
  assert.equal(isUnsubscribed({ active: false, unsubscribed_at: "2031-01-01T00:00:00Z" }), true);
  assert.equal(isUnsubscribed({ active: true, unsubscribed_at: NOW }), false);
  assert.equal(isUnsubscribed({ active: false, unsubscribed_at: "garbage" }), false);
  assert.equal(isUnsubscribed({ active: false }), false);
  assert.equal(isUnsubscribed(undefined), false);
});

test("pendingOperationId reads the stage's operation id", () => {
  assert.equal(pendingOperationId({ pending_generation: staged }), "op1");
  assert.equal(pendingOperationId({ pending_generation: null }), null);
  assert.equal(pendingOperationId({}), null);
});

test("normalizeDate matches adapter-core on every kind of input", () => {
  const adapter = require("../src/adapter-core");
  const inputs = [null, undefined, 0, "", NOW, new Date("x"), "2031-01-01", "garbage", 1e12, { toDate: () => NOW },
    { toDate: () => new Date("x") }, {}, true];
  for (const input of inputs) assert.deepEqual(normalizeDate(input), adapter.normalizeDate(input), String(input));
});

test("the Todo shape canonicalGuideTodo writes: no pending_generation key is never written, a staged add with no status key is deleted", () => {
  const written = plan({ todos: [
    { id: "plain", data: { subscription_id: "g1__c1", status: "pending" } },
    { id: "done", data: { subscription_id: "g1__c1", status: "done" } },
    { id: "hidden", data: { subscription_id: "g1__c1", pending_generation: staged } },
  ] });
  assert.deepEqual(written.slice(1), [{ op: "delete", collection: "todos", id: "hidden" }]);
});
