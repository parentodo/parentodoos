const test = require("node:test");
const assert = require("node:assert/strict");
const { becameInactiveParent, receiptSaysOk } = require("../src/departed-operations");

const at = new Date("2026-11-26T00:00:00Z");
const deleteOp = { type: "permanentlyDeleteTodo", payload: { todo_id: "todo-1" } };
const deleteReceipt = { type: "permanentlyDeleteTodo", todo_id: "todo-1", acknowledged_at: at, updated_at: at };

test("LC5: only a parent Member whose archived_at or deleted_at was just set became inactive", () => {
  const parent = { role: "parent", archived_at: null, deleted_at: null };
  assert.equal(becameInactiveParent(parent, { ...parent, archived_at: at }), true);
  assert.equal(becameInactiveParent(parent, { ...parent, deleted_at: at }), true);
  assert.equal(becameInactiveParent({ role: "parent" }, { role: "parent", archived_at: at }), true);
  assert.equal(becameInactiveParent(parent, { ...parent, name: "renamed" }), false);
  assert.equal(becameInactiveParent({ ...parent, archived_at: at }, { ...parent, archived_at: at, name: "renamed" }), false);
  assert.equal(becameInactiveParent({ ...parent, archived_at: at }, parent), false);
  assert.equal(becameInactiveParent({ role: "child", archived_at: null }, { role: "child", archived_at: at }), false);
});

test("LC5: a receipt says ok only in the success shape hardDeleteExpiredTodo writes for that op's Todo", () => {
  assert.equal(receiptSaysOk(deleteOp, deleteReceipt), true);
  assert.equal(receiptSaysOk(deleteOp, null), false);
  assert.equal(receiptSaysOk(deleteOp, { ...deleteReceipt, todo_id: "todo-2" }), false);
  assert.equal(receiptSaysOk(deleteOp, { ...deleteReceipt, acknowledged_at: null }), false);
  assert.equal(receiptSaysOk(deleteOp, { ...deleteReceipt, type: "scheduleShift" }), false);
  assert.equal(receiptSaysOk(deleteOp, { type: "permanentlyDeleteTodo", outcome: "stale" }), false);
  assert.equal(receiptSaysOk({ type: "scheduleShift", payload: { todo_id: "todo-1" } }, deleteReceipt), false);
  assert.equal(receiptSaysOk({ type: "permanentlyDeleteTodo" }, { ...deleteReceipt, todo_id: undefined }), false);
});
