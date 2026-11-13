const test = require("node:test");
const assert = require("node:assert/strict");
const {
  FIXTURES,
  expectedDocument,
  compareDocuments,
  compareClientOutput,
  parseClientPayload,
} = require("./compare-custom-todo-payloads");

function clientFixture(fixture) {
  const expected = expectedDocument(fixture);
  return { name: fixture.name, todoId: expected.todoId, values: { ...expected.values } };
}

function clientOutput(overrides = {}) {
  return { fixtures: FIXTURES.map((fixture) => ({ ...clientFixture(fixture), ...overrides[fixture.name] })) };
}

test("the server expectation and the client fixture agree for every fixture", () => {
  const result = compareClientOutput(clientOutput());
  assert.deepEqual(result.differences, []);
  assert.equal(result.compared, FIXTURES.length);
});

test("a dropped key is reported by name", () => {
  const output = clientOutput();
  delete output.fixtures[1].values.sort_order;
  const result = compareClientOutput(output);
  assert.deepEqual(result.differences, [`${FIXTURES[1].name}: missing key: sort_order`]);
});

test("the red-proof switch drops a key and fails the comparison", () => {
  const result = compareClientOutput(clientOutput(), { dropKey: "window_start" });
  assert.equal(result.differences.length, FIXTURES.length);
  assert.ok(result.differences.every((difference) => difference.endsWith("missing key: window_start")));
});

test("a changed value is reported with both sides", () => {
  const output = clientOutput();
  output.fixtures[0].values.window_end = "2099-01-01";
  const result = compareClientOutput(output);
  assert.equal(result.differences.length, 1);
  assert.match(result.differences[0], /window_end: server "2026-11-07" != client "2099-01-01"/);
});

test("a mismatched todo id is reported", () => {
  const output = clientOutput();
  output.fixtures[0].todoId = "custom-0000000000000000000000000000000000000000";
  const result = compareClientOutput(output);
  assert.equal(result.differences.length, 1);
  assert.match(result.differences[0], /todoId: server custom-[0-9a-f]{40} != client custom-0{40}/);
});

test("missing and unexpected fixtures are reported", () => {
  const output = clientOutput();
  output.fixtures.pop();
  output.fixtures.push({ name: "extra", todoId: "custom-x", values: {} });
  const result = compareClientOutput(output);
  assert.ok(result.differences.includes(`${FIXTURES[2].name}: missing client fixture`));
  assert.ok(result.differences.includes("extra: unexpected client fixture"));
});

test("compareDocuments reports extra keys, not just missing ones", () => {
  const differences = compareDocuments({ a: 1 }, { a: 1, b: 2 });
  assert.deepEqual(differences, ["unexpected key: b"]);
});

test("nested object key order does not count as a difference", () => {
  const differences = compareDocuments(
    { shift_intent: { kind: "pinned", window_start: "a", window_end: "b" } },
    { shift_intent: { window_end: "b", kind: "pinned", window_start: "a" } }
  );
  assert.deepEqual(differences, []);
});

test("a test log carrying the marker line is parsed as the client payload", () => {
  const payload = clientOutput();
  const log = `noise\nTest Suite passed\nCUSTOM_TODO_EQUIVALENCE_OUTPUT ${JSON.stringify(payload)}\nmore noise\n`;
  assert.deepEqual(parseClientPayload(log), payload);
  assert.deepEqual(parseClientPayload(JSON.stringify(payload)), payload);
});
