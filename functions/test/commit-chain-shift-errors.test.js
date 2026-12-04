"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const adapter = require("../src/firestore-adapter");

// The commitChainShift callable with only the adapter call replaced, so each refusal reason the adapter throws
// goes through the callable's real HttpsError mapping.
function callableThrowing(reason) {
  const original = adapter.commitChainShift;
  const modulePath = require.resolve("../src/index-todos");
  delete require.cache[modulePath];
  adapter.commitChainShift = async () => { throw new Error(reason); };
  try {
    return require("../src/index-todos").commitChainShift;
  } finally {
    adapter.commitChainShift = original;
    delete require.cache[modulePath];
  }
}

const request = {
  auth: { uid: "uid-1" },
  data: {
    operationId: "op-1",
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } },
    expectedUpdatedAtByTodoId: { t1: "2031-01-01T00:00:00.000Z" },
  },
};

for (const reason of ["window_end_before_today", "guide_anchor_conflict", "operation_terminal"]) {
  test(`commitChainShift reports ${reason} as failed-precondition`, async () => {
    await assert.rejects(callableThrowing(reason).run(request), (error) => {
      assert.equal(error.code, "failed-precondition");
      assert.equal(error.message, reason);
      return true;
    });
  });
}
