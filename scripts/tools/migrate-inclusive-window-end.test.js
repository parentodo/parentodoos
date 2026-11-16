const test = require("node:test");
const assert = require("node:assert/strict");
const { MIGRATION_ID, fromFields, run, toValue } = require("./migrate-inclusive-window-end");
const { planMemberAnchorRecalculation } = require("../../functions/src/lifecycle");
const { planChainShiftCommit } = require("../../functions/src/lifecycle-shift");

const BASE = "https://firestore.googleapis.com/v1/projects/p/databases/parentodo-dev/documents";
const OPTIONS = { project: "p", database: "parentodo-dev", emulator: null };
const RUNS = `migrations/${MIGRATION_ID}/runs/`;

function respond(status, body = {}) {
  return { ok: status < 300, status, json: async () => body, text: async () => JSON.stringify(body) };
}

function fakeFirestore(documents, failPatch = {}) {
  const store = new Map(Object.entries(documents).map(([path, fields]) => [path, { fields, updateTime: "v0" }]));
  const patches = [];
  let version = 0;
  const fetchImpl = async (url, init = {}) => {
    const [pathPart, query = ""] = url.split("/documents/")[1].split("?");
    const path = decodeURIComponent(pathPart);
    const params = new URLSearchParams(query);
    if ((init.method || "GET") === "GET") {
      const depth = path.split("/").length + 1;
      return respond(200, {
        documents: [...store.entries()]
          .filter(([name]) => name.startsWith(`${path}/`) && name.split("/").length === depth)
          .map(([name, doc]) => ({ name: `${BASE}/${name}`, updateTime: doc.updateTime, fields: toValue(doc.fields).mapValue.fields })),
      });
    }
    const fields = fromFields(JSON.parse(init.body).fields);
    patches.push({ path, params, fields });
    if (failPatch[path]) return respond(...failPatch[path]);
    const existing = store.get(path);
    const expectedTime = params.get("currentDocument.updateTime");
    if (expectedTime && existing?.updateTime !== expectedTime) {
      return respond(400, { error: { code: 400, status: "FAILED_PRECONDITION" } });
    }
    if (params.get("currentDocument.exists") === "false" && existing) {
      return respond(409, { error: { code: 409, status: "ALREADY_EXISTS" } });
    }
    const mask = params.getAll("updateMask.fieldPaths");
    version += 1;
    store.set(path, { fields: mask.length ? { ...existing?.fields, ...fields } : fields, updateTime: `v${version}` });
    return respond(200);
  };
  const runRecords = () => [...store.keys()].filter((path) => path.startsWith(RUNS) && path.split("/").length === 4).sort();
  const writesOf = (runPath) => [...store.keys()].filter((path) => path.startsWith(`${runPath}/writes/`)).sort()
    .map((path) => [path.split("/").pop(), store.get(path).fields.entries]);
  const todoPatches = () => patches.filter((patch) => patch.path.startsWith("family/"));
  return { fetchImpl, patches, store, runRecords, writesOf, todoPatches };
}

const weekRule = { distance: {}, window_duration: { day: 7 } };
const waitlistRule = { calendar: "gregorian", distance: { month: 2 }, target: null, window_duration: { month: 1 } };
const guideTodo = (fields) => ({
  guide_id: "g", status: "pending", updated_at: "2027-01-01T00:00:00.000Z", schedule_rule: weekRule, shift_intent: { kind: "none" }, ...fields,
});
const waitlistTodo = (member, offset, window_start, window_end) => guideTodo({
  schedule_rule: waitlistRule, subscription_id: `sub-${member}`, subject_member_id: member,
  anchor_ref: { owner_member_id: member, kind: "birth_date" },
  shift_intent: { kind: "relativeOffset", offset }, window_start, window_end,
});

const TODOS = {
  "family/f1": {},
  "family/f1/members/m1": { birth_date: "2026-01-30T12:00:00.000Z" },
  "family/f1/members/m2": { birth_date: "2026-01-29T12:00:00.000Z" },
  "family/f1/todos/old-week": guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }),
  "family/f1/todos/new-week": guideTodo({ window_start: "2027-03-01", window_end: "2027-03-07" }),
  "family/f1/todos/custom": { guide_id: null, window_start: "2027-03-01", window_end: "2027-03-31" },
  "family/f1/todos/hand-pinned": guideTodo({
    window_start: "2027-03-01", window_end: "2027-03-20", shift_intent: { kind: "pinned", start: "2027-03-01", end: "2027-03-20" },
  }),
  "family/f1/todos/old-shifted": waitlistTodo("m1", { day: 1 }, "2026-03-31", "2026-05-01"),
  "family/f1/todos/new-shifted": waitlistTodo("m2", { day: 7 }, "2026-04-05", "2026-05-05"),
  "family/f1/todos/lost-anchor": waitlistTodo("gone", { day: 1 }, "2026-03-31", "2026-05-01"),
};

test("a dry run classifies every Todo and writes nothing", async () => {
  const firestore = fakeFirestore(TODOS);
  const report = await run({ ...OPTIONS, apply: false }, firestore.fetchImpl, "token");
  assert.deepEqual(report.counts, { notGuide: 1, notComponent: 0, emptyWindow: 0, pinned: 1, inclusive: 2, exclusive: 2, unmatched: 1 });
  assert.deepEqual(report.samples.pinned.map((row) => row.path), ["family/f1/todos/hand-pinned"]);
  assert.deepEqual(firestore.patches, []);
});

test("apply rewrites exclusive ends under a precondition and records every write", async () => {
  const firestore = fakeFirestore(TODOS);
  await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token");
  assert.deepEqual(firestore.todoPatches().map((patch) => [patch.path, patch.fields.window_end]), [
    ["family/f1/todos/old-week", "2027-03-07"],
    ["family/f1/todos/old-shifted", "2026-04-30"],
  ]);
  assert.ok(firestore.todoPatches().every((patch) => patch.params.get("currentDocument.updateTime") === "v0"));
  const [record] = firestore.runRecords();
  assert.equal(firestore.store.get(record).fields.counts.exclusive, 2);
  assert.deepEqual(firestore.store.get(record).fields.skipped, []);
  assert.deepEqual(firestore.writesOf(record), [["0000", [
    { path: "family/f1/todos/old-week", old_window_end: "2027-03-08", new_window_end: "2027-03-07" },
    { path: "family/f1/todos/old-shifted", old_window_end: "2026-05-01", new_window_end: "2026-04-30" },
  ]]]);
});

for (const [label, failure] of [
  ["HTTP 412", [412, { error: { code: 412 } }]],
  ["400 FAILED_PRECONDITION", [400, { error: { code: 400, status: "FAILED_PRECONDITION" } }]],
  ["404", [404, { error: { code: 404, status: "NOT_FOUND" } }]],
]) {
  test(`a Todo whose patch fails with ${label} is skipped and reported, and the run continues`, async () => {
    const firestore = fakeFirestore(TODOS, { "family/f1/todos/old-week": failure });
    const report = await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token");
    assert.deepEqual(report.skipped, ["family/f1/todos/old-week"]);
    const [record] = firestore.runRecords();
    assert.deepEqual(firestore.store.get(record).fields.skipped, ["family/f1/todos/old-week"]);
    assert.deepEqual(firestore.writesOf(record)[0][1].map((entry) => entry.path), ["family/f1/todos/old-shifted"]);
  });
}

test("any other patch failure aborts the run, and the record still lists the writes before it", async () => {
  const firestore = fakeFirestore(TODOS, { "family/f1/todos/old-shifted": [500, { error: { code: 500 } }] });
  await assert.rejects(run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token"), /old-shifted: HTTP 500/);
  const [record] = firestore.runRecords();
  assert.match(firestore.store.get(record).fields.error, /HTTP 500/);
  assert.deepEqual(firestore.writesOf(record)[0][1].map((entry) => entry.path), ["family/f1/todos/old-week"]);
});

test("a large run splits its writes into chunks of 400", async () => {
  const todos = { "family/f1": {}, ...Object.fromEntries(Array.from({ length: 401 }, (_, index) => [
    `family/f1/todos/w${String(index).padStart(3, "0")}`, guideTodo({ window_start: "2027-03-01", window_end: "2027-03-08" }),
  ])) };
  const firestore = fakeFirestore(todos);
  await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token");
  const chunks = firestore.writesOf(firestore.runRecords()[0]);
  assert.deepEqual(chunks.map(([id, entries]) => [id, entries.length]), [["0000", 400], ["0001", 1]]);
});

test("after apply, recalculated and chain-shifted windows are left alone and every run keeps its own record", async () => {
  const firestore = fakeFirestore(TODOS);
  const now = new Date("2027-01-02T00:00:00.000Z");
  await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now);
  const [firstRecord] = firestore.runRecords();
  const firstRecordSnapshot = JSON.stringify([firestore.store.get(firstRecord), firestore.writesOf(firstRecord)]);
  const todo = (id) => ({ id, ...firestore.store.get(`family/f1/todos/${id}`).fields });
  const write = (id, fields) => {
    const path = `family/f1/todos/${id}`;
    firestore.store.set(path, { fields: { ...firestore.store.get(path).fields, ...fields }, updateTime: `local-${id}` });
  };

  const before = firestore.store.get("family/f1/members/m1").fields;
  const after = { birth_date: "2026-01-31T12:00:00.000Z" };
  firestore.store.set("family/f1/members/m1", { fields: after, updateTime: "local-m1" });
  for (const update of planMemberAnchorRecalculation({ todos: [todo("old-shifted")] }, "m1", before, after, now)) {
    write(update.id, update.fields);
  }
  const shift = planChainShiftCommit({
    beforeTodos: [todo("new-shifted")],
    targetTodoId: "new-shifted",
    chainIntent: { kind: "relativeOffset", offset: { month: 1, day: 3 } },
    expectedUpdatedAtByTodoId: { "new-shifted": todo("new-shifted").updated_at },
    anchorDates: { "new-shifted": new Date("2026-01-29T12:00:00.000Z") },
    now,
  });
  for (const update of shift.todoUpdates) write(update.id, update.fields);
  assert.deepEqual([todo("old-shifted").window_end, todo("new-shifted").window_end], ["2026-04-30", "2026-06-07"]);

  const rerun = await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now);
  assert.equal(rerun.counts.exclusive, 0);
  assert.equal(firestore.todoPatches().length, 2);
  assert.equal(firestore.runRecords().length, 2);
  assert.equal(JSON.stringify([firestore.store.get(firstRecord), firestore.writesOf(firstRecord)]), firstRecordSnapshot);
});
