const test = require("node:test");
const assert = require("node:assert/strict");
const { fromFields, run, toValue } = require("./migrate-inclusive-window-end");

const BASE = "https://firestore.googleapis.com/v1/projects/p/databases/parentodo-dev/documents";
const OPTIONS = { project: "p", database: "parentodo-dev", emulator: null };

function encode(fields) {
  return toValue(fields).mapValue.fields;
}

function fakeFirestore(todos) {
  const store = new Map(Object.entries(todos));
  const patches = [];
  const fetchImpl = async (url, init = {}) => {
    const method = init.method || "GET";
    const path = url.split("/documents/")[1].split("?")[0];
    if (method === "PATCH") {
      patches.push({ path, url, fields: fromFields(JSON.parse(init.body).fields) });
      if (store.has(path)) store.set(path, { ...store.get(path), ...fromFields(JSON.parse(init.body).fields) });
      return { ok: true, status: 200, json: async () => ({}) };
    }
    if (path === "family") return { ok: true, status: 200, json: async () => ({ documents: [{ name: `${BASE}/family/f1` }] }) };
    assert.equal(path, "family/f1/todos");
    return {
      ok: true,
      status: 200,
      json: async () => ({
        documents: [...store.entries()].map(([name, fields]) => ({
          name: `${BASE}/${name}`, updateTime: "2027-01-01T00:00:00Z", fields: encode(fields),
        })),
      }),
    };
  };
  return { fetchImpl, patches, store };
}

const TODOS = {
  "family/f1/todos/old-week": {
    guide_id: "g", window_start: "2027-03-01", window_end: "2027-03-08",
    schedule_rule: { distance: {}, window_duration: { day: 7 } }, shift_intent: { kind: "none" },
  },
  "family/f1/todos/new-week": {
    guide_id: "g", window_start: "2027-03-01", window_end: "2027-03-07",
    schedule_rule: { distance: {}, window_duration: { day: 7 } }, shift_intent: { kind: "none" },
  },
  "family/f1/todos/custom": { guide_id: null, window_start: "2027-03-01", window_end: "2027-03-31" },
  "family/f1/todos/hand-pinned": {
    guide_id: "g", window_start: "2027-03-01", window_end: "2027-03-20",
    schedule_rule: { distance: {}, window_duration: { day: 7 } }, shift_intent: { kind: "pinned" },
  },
};

test("a dry run classifies every Todo and writes nothing", async () => {
  const firestore = fakeFirestore(TODOS);
  const report = await run({ ...OPTIONS, apply: false }, firestore.fetchImpl, "token");
  assert.deepEqual(report.counts, { notGuide: 1, notComponent: 0, emptyWindow: 0, inclusive: 1, exclusive: 1, unmatched: 1 });
  assert.equal(firestore.patches.length, 0);
});

test("apply rewrites only exclusive ends under a precondition, logs the run, and reruns as a no-op", async () => {
  const firestore = fakeFirestore(TODOS);
  const now = new Date("2027-01-02T00:00:00.000Z");
  await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now);
  const todoPatches = firestore.patches.filter((patch) => patch.path.startsWith("family/"));
  assert.deepEqual(todoPatches.map((patch) => [patch.path, patch.fields.window_end]), [["family/f1/todos/old-week", "2027-03-07"]]);
  assert.match(todoPatches[0].url, /currentDocument\.updateTime=/);
  assert.ok(firestore.patches.some((patch) => patch.path === "migrations/adr-0001-inclusive-window-end"));

  const rerun = await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now);
  assert.equal(rerun.counts.exclusive, 0);
  assert.equal(rerun.counts.inclusive, 2);
  assert.equal(firestore.patches.filter((patch) => patch.path.startsWith("family/")).length, 1);
});
