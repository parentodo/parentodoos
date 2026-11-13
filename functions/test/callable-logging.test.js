"use strict";

const test = require("node:test");
const assert = require("node:assert");

const { logCallable } = require("../src/callable-logging");

async function captureLines(run) {
  const lines = [];
  const original = console.log;
  console.log = (line) => lines.push(JSON.parse(line));
  try {
    await run();
  } finally {
    console.log = original;
  }
  return lines;
}

test("a callable logs its input and its output as JSON lines", async () => {
  const handler = logCallable("resolveCustomTodoWindow", async (request) => ({
    window_start: "2026-11-15",
    echoedToday: request.data.today,
  }));
  const request = {
    auth: { uid: "uid-1" },
    data: { databaseId: "parentodo-dev", selection: { kind: "nextWeek" }, today: "2026-11-12" },
  };

  let output;
  const lines = await captureLines(async () => {
    output = await handler(request);
  });

  assert.deepStrictEqual(output, { window_start: "2026-11-15", echoedToday: "2026-11-12" });
  assert.strictEqual(lines.length, 2);

  assert.strictEqual(lines[0].event, "callable_request");
  assert.strictEqual(lines[0].callable, "resolveCustomTodoWindow");
  assert.strictEqual(lines[0].uid, "uid-1");
  assert.strictEqual(lines[0].databaseId, "parentodo-dev");
  assert.deepStrictEqual(lines[0].input.selection, { kind: "nextWeek" });

  assert.strictEqual(lines[1].event, "callable_response");
  assert.strictEqual(lines[1].output.window_start, "2026-11-15");
});

test("a failing callable logs the error and rethrows it", async () => {
  const failure = new Error("invalid_selection_window");
  const handler = logCallable("createCustomTodos", async () => {
    throw failure;
  });

  let caught;
  const lines = await captureLines(async () => {
    try {
      await handler({ auth: { uid: "uid-2" }, data: { databaseId: "parentodo-dev" } });
    } catch (error) {
      caught = error;
    }
  });

  assert.strictEqual(caught, failure);
  assert.strictEqual(lines.length, 2);
  assert.strictEqual(lines[1].event, "callable_error");
  assert.strictEqual(lines[1].error, "invalid_selection_window");
});

test("an unserializable payload is dropped and the result still returns", async () => {
  const circular = { window_start: "2026-11-15" };
  circular.self = circular;
  const handler = logCallable("resolveCustomTodoWindow", async () => circular);

  let output;
  const lines = await captureLines(async () => {
    output = await handler({ auth: { uid: "uid-3" }, data: { databaseId: "parentodo-dev" } });
  });

  assert.strictEqual(output, circular);
  assert.strictEqual(lines.length, 2);
  assert.strictEqual(lines[1].event, "callable_response");
  assert.strictEqual(lines[1].dropped, "unserializable payload");
});
