const test = require("node:test");
const assert = require("node:assert/strict");

const { COUNT, ZONES, generateVectors, serialize } = require("./generate-shift-parity-vectors");

const vectors = generateVectors();

test("the same seed gives the same bytes and another seed gives other vectors", () => {
  assert.equal(serialize(generateVectors()), serialize(vectors));
  assert.notEqual(serialize(generateVectors({ seed: 7 })), serialize(vectors));
});

test("the file holds the requested count and stays under 2 MB", () => {
  assert.equal(vectors.length, COUNT);
  assert.ok(Buffer.byteLength(serialize(vectors)) < 2 * 1024 * 1024);
});

test("the inputs cover every zone, delta kind, mode, intent kind and the calendar edges", () => {
  const has = (predicate) => vectors.some(predicate);
  for (const zone of ZONES) assert.ok(has((v) => v.zone === zone), zone);
  for (const mode of ["chain", "soloRelative", "soloPinned"]) assert.ok(has((v) => v.mode === mode), mode);
  for (const kind of ["guide", "custom"]) assert.ok(has((v) => v.kind === kind), kind);
  assert.ok(has((v) => v.delta.day !== undefined), "day delta");
  assert.ok(has((v) => v.delta.month !== undefined), "month delta");
  assert.ok(has((v) => v.delta.year === 1), "year delta");
  assert.ok(has((v) => v.todos.some((t) => t.shift_intent?.kind === "pinned")), "pinned intent");
  assert.ok(has((v) => v.todos.some((t) => t.shift_intent?.kind === "relativeOffset")), "relative intent");
  assert.ok(has((v) => v.todos.some((t) => t.window_start.endsWith("-02-29"))), "Feb 29");
  assert.ok(has((v) => v.todos.some((t) => /-(01|03|05|07|08|10|12)-31$|-(04|06|09|11)-30$/.test(t.window_start))), "month end");
  const years = vectors.flatMap((v) => v.todos.map((t) => Number(t.window_start.slice(0, 4))));
  assert.ok(Math.min(...years) >= 2025 && years.includes(2025) && years.includes(2035));
  assert.ok(has((v) => v.localToday !== v.serverToday), "a client today that differs from the server today");
});

test("every accepted vector keeps every window at or after the server today and refusals name a reason", () => {
  assert.ok(vectors.some((v) => v.result.ok) && vectors.some((v) => !v.result.ok));
  for (const v of vectors) {
    if (!v.result.ok) {
      assert.equal(typeof v.result.error, "string", v.id);
      continue;
    }
    const before = new Map(v.todos.map((t) => [t.id, t]));
    for (const after of v.result.todos) {
      const unchanged = JSON.stringify(after) === JSON.stringify({ id: after.id, window_start: before.get(after.id).window_start,
        window_end: before.get(after.id).window_end, shift_intent: before.get(after.id).shift_intent });
      if (!unchanged) assert.ok(after.window_end >= v.serverToday, `${v.id} ${after.id} ends before ${v.serverToday}`);
    }
  }
});

test("a solo shift changes the target only", () => {
  for (const v of vectors.filter((row) => row.mode !== "chain" && row.result.ok)) {
    const before = new Map(v.todos.map((t) => [t.id, t]));
    for (const after of v.result.todos.filter((t) => t.id !== v.target)) {
      const row = before.get(after.id);
      assert.deepEqual(after, { id: row.id, window_start: row.window_start, window_end: row.window_end, shift_intent: row.shift_intent }, v.id);
    }
  }
});
