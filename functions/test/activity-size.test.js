const test = require("node:test");
const assert = require("node:assert/strict");
const { Firestore, Timestamp, GeoPoint, FieldValue } = require("firebase-admin/firestore");
const { activitySizeUpperBound, assertActivityFits, MAX_ACTIVITY_BYTES } = require("../src/activity-size");
const path = "family/family/activities/activity";
const size = (data, documentPath = path) => activitySizeUpperBound(documentPath, data);

test("storage bound counts UTF-8 field names, strings and every document path component", () => {
  assert.equal(size({ memo: "한😀" }) - size({ memo: "" }), 7);
  assert.equal(size({ "한😀": "" }) - size({ a: "" }), 6);
  assert.equal(size({}, "family/한😀/activities/activity") - size({}), 1);
  assert.ok(size({}) >= 32 + 16 + Buffer.byteLength(path) + 6 * 1024);
});

test("bound includes nested maps, arrays, scalar widths and resolved timestamp transforms", () => {
  const db = new Firestore({ projectId: "demo-activity-size" });
  const values = {
    null: null, bool: true, int: Number.MAX_SAFE_INTEGER, double: 1.5, nan: NaN,
    date: new Date(0), timestamp: Timestamp.fromMillis(0), point: new GeoPoint(0, 0),
    reference: db.doc("family/family"), bytes: Buffer.from([0, 255]), uint8: new Uint8Array([0, 255]),
    nested: { rows: [{ memo: "메모😀", nullable: null, components: { day: 1 } }] },
    created_at: FieldValue.serverTimestamp(),
  };
  assert.doesNotThrow(() => assertActivityFits(path, values));
  assert.equal(size({ at: FieldValue.serverTimestamp() }), size({ at: Timestamp.fromMillis(0) }));
  assert.equal(size({ at: new Date(0) }), size({ at: Timestamp.fromMillis(0) }));
  assert.ok(size({ array: Array(1000).fill(false) }) > 17 * 1000);
  assert.ok(size({ nested: { deeper: { value: null } } }) > size({ nested: null }) + 64);
});

test("complete Activity including canonical binding is admitted up to its conservative byte budget", () => {
  const activity = { before_snapshot: [{ memo: "" }], after_snapshot: [{ memo: "" }],
    request_binding: { version: 1, canonical_request: "{}" }, created_at: FieldValue.serverTimestamp() };
  const remaining = MAX_ACTIVITY_BYTES - size(activity);
  activity.request_binding.canonical_request += "x".repeat(remaining);
  assert.equal(size(activity), MAX_ACTIVITY_BYTES);
  assert.doesNotThrow(() => assertActivityFits(path, activity));
  activity.request_binding.canonical_request += "x";
  assert.throws(() => assertActivityFits(path, activity), { message: "activity_size_exceeded" });
});

test("ordinary fifty Todo snapshots fit but full eleven-KiB memos in before and after do not", () => {
  for (const memo of ["small", "한".repeat(3667)]) {
    const rows = Array.from({ length: 50 }, (_, index) => ({ id: String(index), memo }));
    const activity = { before_snapshot: rows, after_snapshot: rows };
    if (memo === "small") assert.doesNotThrow(() => assertActivityFits(path, activity));
    else assert.throws(() => assertActivityFits(path, activity), { message: "activity_size_exceeded" });
    assert.equal(rows[0].memo, memo);
  }
});

test("unsupported values and shapes fail closed instead of undercounting", () => {
  const cycle = {}; cycle.self = cycle;
  let deep = {}; for (let index = 0; index < 21; index += 1) deep = { nested: deep };
  for (const value of [undefined, () => 1, 1n, Symbol("value"), new Map(), new Set(), new Date(NaN),
    FieldValue.increment(1), FieldValue.delete(), FieldValue.arrayUnion(1), cycle, deep,
    [[1]], [FieldValue.serverTimestamp()], { [Symbol("hidden")]: "unmeasured" },
    Object.defineProperty({}, "getter", { enumerable: true, get() { return "unmeasured"; } })]) {
    assert.throws(() => size({ value }), { message: "unsupported_activity_value" });
  }
});
