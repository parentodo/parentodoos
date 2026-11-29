"use strict";

const test = require("node:test");
const assert = require("node:assert");

const logging = require("../src/callable-logging");

const wrapped = [];
const original = logging.logCallable;
logging.logCallable = (name, handler) => {
  wrapped.push(name);
  return original(name, handler);
};

const modules = [
  require("../src/index-todos"),
  require("../src/index-members"),
  require("../src/index-invites"),
  require("../src/index-account"),
];

test("every exported callable is wrapped for input and output logging exactly once", () => {
  const exported = Object.keys(Object.assign({}, ...modules)).sort();

  assert.deepStrictEqual([...wrapped].sort(), exported);
  assert.deepStrictEqual(exported, [
    "acceptJoinFamily", "archiveMember", "archiveTodo", "commitChainShift", "createFamilyInvite", "deleteAccount",
    "hardDeleteExpiredTodo", "lookupFamilyInvite", "resolveCustomTodoWindow", "restoreMember",
    "restoreTodo", "unsubscribeGuide", "upgradeGuide",
  ].sort());
});
