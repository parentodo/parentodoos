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

require("../src/index-todos");
require("../src/index-members");
require("../src/index-invites");

test("every callable is wrapped for input and output logging exactly once", () => {
  assert.deepStrictEqual([...wrapped].sort(), [
    "acceptJoinFamily",
    "archiveMember",
    "archiveTodo",
    "commitChainShift",
    "createCustomTodos",
    "createFamilyInvite",
    "hardDeleteExpiredTodo",
    "lookupFamilyInvite",
    "resolveCustomTodoWindow",
    "restoreMember",
    "restoreTodo",
    "transitionTodoStatus",
    "unsubscribeGuide",
    "upgradeGuide",
  ]);
});
