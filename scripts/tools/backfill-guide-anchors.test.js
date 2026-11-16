const test = require("node:test");
const assert = require("node:assert/strict");
const { fromFields, toValue } = require("./migrate-inclusive-window-end");
const { deriveSchoolEntryAnchor, formatReport, run } = require("./backfill-guide-anchors");

const BASE = "https://firestore.googleapis.com/v1/projects/p/databases/parentodo-dev/documents";
const OPTIONS = { project: "p", database: "parentodo-dev", emulator: null };
const US_SCHOOL = { entry_month: 9, entry_day: 1, birth_year_offset: 6 };
const KG_01 = { calendar: "gregorian", distance: { month: -8 }, windowDuration: { month: 1 } };
const KG_02 = { calendar: "gregorian", distance: { month: -6 }, windowDuration: { day: 14 } };
const schoolSystems = new Map([["us_ca_kindergarten_launch", US_SCHOOL]]);

function guideTodo(subscriptionId, itemId, rule, windowStart, windowEnd, extra = {}) {
  return {
    guide_id: subscriptionId.split("__")[0],
    subscription_id: subscriptionId,
    source_guide_item_id: itemId,
    status: "pending",
    anchor_ref: { owner_member_id: "child-1", kind: "school_entry_date" },
    schedule_rule: rule,
    shift_intent: { kind: "none" },
    window_start: windowStart,
    window_end: windowEnd,
    ...extra,
  };
}

test("the anchor is the one school-entry year that reproduces every pending Todo", () => {
  const todos = [
    guideTodo("s", "kg_01", KG_01, "2031-01-01", "2031-01-31"),
    guideTodo("s", "kg_02", KG_02, "2031-03-01", "2031-03-14", {
      shift_intent: { kind: "relativeOffset", offset: { day: 2 } },
      window_start: "2031-03-03", window_end: "2031-03-16",
    }),
    guideTodo("s", "kg_03", KG_02, "2030-01-01", "2030-01-01", { shift_intent: { kind: "pinned" } }),
    guideTodo("s", "kg_04", KG_02, "1999-01-01", "1999-01-01", { status: "done" }),
    guideTodo("s", "custom", null, "2020-01-01", "2020-01-01"),
    guideTodo("s", "no-window", KG_02, null, null),
    guideTodo("s", "birth", KG_02, "1999-01-01", "1999-01-01", { anchor_ref: { owner_member_id: "child-1", kind: "birth_date" } }),
  ];
  assert.deepEqual(deriveSchoolEntryAnchor(todos, US_SCHOOL), {
    kind: "anchor",
    anchor: { kind: "school_entry_date", date: "2031-09-01", school_system: US_SCHOOL, entry_year: 2031 },
  });
});

test("Todos that no single school-entry year reproduces are a conflict", () => {
  const todos = [
    guideTodo("s", "kg_01", KG_01, "2031-01-01", "2031-01-31"),
    guideTodo("s", "kg_02", KG_02, "2032-03-01", "2032-03-14"),
  ];
  assert.deepEqual(deriveSchoolEntryAnchor(todos, US_SCHOOL), { kind: "conflict" });
  assert.deepEqual(deriveSchoolEntryAnchor([guideTodo("s", "kg_01", KG_01, "2031-01-02", "2031-02-01")], US_SCHOOL), { kind: "conflict" });
  assert.deepEqual(deriveSchoolEntryAnchor([], US_SCHOOL), { kind: "noPendingTodo" });
});

function fakeFirestore(documents) {
  const store = new Map(Object.entries(documents));
  const patches = [];
  const fetchImpl = async (url, init = {}) => {
    const method = init.method || "GET";
    const path = decodeURIComponent(url.split("/documents/")[1].split("?")[0]);
    if (method === "PATCH") {
      const fields = fromFields(JSON.parse(init.body).fields);
      patches.push({ path, url, fields });
      store.set(path, { ...(store.get(path) || {}), ...fields });
      return { ok: true, status: 200, json: async () => ({}) };
    }
    if (!url.includes("?")) {
      return store.has(path)
        ? { ok: true, status: 200, json: async () => ({ name: `${BASE}/${path}` }) }
        : { ok: false, status: 404, text: async () => "not found" };
    }
    if (path === "family") return { ok: true, status: 200, json: async () => ({ documents: [{ name: `${BASE}/family/f1` }] }) };
    const prefix = `${path}/`;
    const rows = [...store.entries()]
      .filter(([name]) => name.startsWith(prefix) && !name.slice(prefix.length).includes("/"));
    return {
      ok: true,
      status: 200,
      json: async () => ({
        documents: rows.map(([name, fields]) => ({
          name: `${BASE}/${name}`, updateTime: "2027-01-01T00:00:00Z", fields: toValue(fields).mapValue.fields,
        })),
      }),
    };
  };
  return { fetchImpl, patches, store };
}

const SCHOOL_REF = { owner_member_id: "child-1", kind: "school_entry_date" };
const INCLUSIVE_WINDOW_END_MARKER = "migrations/adr-0001-inclusive-window-end/runs/run-1";
const DOCUMENTS = {
  [INCLUSIVE_WINDOW_END_MARKER]: { ran_at: "2027-01-01T00:00:00Z", error: null },
  "family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-1": {
    guide_id: "us_ca_kindergarten_launch", subject_member_id: "child-1", anchor_ref: SCHOOL_REF,
  },
  "family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-2": {
    guide_id: "us_ca_kindergarten_launch", subject_member_id: "child-2", anchor_ref: SCHOOL_REF,
  },
  "family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-3": {
    guide_id: "us_ca_kindergarten_launch", subject_member_id: "child-3", anchor_ref: SCHOOL_REF,
    anchor: { kind: "school_entry_date", date: "2032-09-01", school_system: US_SCHOOL, entry_year: 2032 },
  },
  "family/f1/guideSubscriptions/unknown_guide__child-1": {
    guide_id: "unknown_guide", subject_member_id: "child-1", anchor_ref: SCHOOL_REF,
  },
  "family/f1/guideSubscriptions/us_ca_baby_first_year__child-1": {
    guide_id: "us_ca_baby_first_year", subject_member_id: "child-1",
    anchor_ref: { owner_member_id: "child-1", kind: "birth_date" },
  },
  "family/f1/todos/a": guideTodo("us_ca_kindergarten_launch__child-1", "kg_01", KG_01, "2031-01-01", "2031-01-31"),
  "family/f1/todos/b": guideTodo("us_ca_kindergarten_launch__child-2", "kg_01", KG_01, "2031-01-01", "2031-01-31"),
  "family/f1/todos/c": guideTodo("us_ca_kindergarten_launch__child-2", "kg_02", KG_02, "2032-03-01", "2032-03-14"),
};

test("a dry run classifies school-entry subscriptions and writes nothing", async () => {
  const firestore = fakeFirestore(DOCUMENTS);
  const report = await run({ ...OPTIONS, apply: false }, firestore.fetchImpl, "token", undefined, schoolSystems);
  assert.deepEqual(report.counts, {
    notSchoolEntry: 1, alreadyAnchored: 1, unknownSchoolSystem: 1, noPendingTodo: 0, anchor: 1, conflict: 1,
  });
  assert.equal(firestore.patches.length, 0);
});

test("apply writes the derived anchor or the conflict marker, guarded by updateTime, and is idempotent", async () => {
  const firestore = fakeFirestore(DOCUMENTS);
  const now = new Date("2027-02-01T00:00:00Z");
  await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now, schoolSystems);
  const byPath = Object.fromEntries(firestore.patches.map((row) => [row.path, row]));
  assert.deepEqual(byPath["family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-1"].fields.anchor, {
    kind: "school_entry_date", date: "2031-09-01", school_system: US_SCHOOL, entry_year: 2031,
  });
  assert.equal(byPath["family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-2"].fields.anchor_backfill, "conflict");
  assert.match(byPath["family/f1/guideSubscriptions/us_ca_kindergarten_launch__child-1"].url,
    /currentDocument\.updateTime=2027-01-01T00%3A00%3A00Z/);
  assert.ok(byPath["migrations/adr-0002-guide-anchor-backfill"]);
  assert.equal(Object.keys(byPath).length, 3);

  const rerun = await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", now, schoolSystems);
  assert.equal(rerun.counts.anchor + rerun.counts.conflict, 0, "a second run finds nothing left to write");
});

test("apply refuses and writes nothing until the ADR 0001 inclusive-window-end migration has run", async () => {
  const { [INCLUSIVE_WINDOW_END_MARKER]: _marker, ...withoutMarker } = DOCUMENTS;
  const firestore = fakeFirestore(withoutMarker);
  const report = await run({ ...OPTIONS, apply: true }, firestore.fetchImpl, "token", new Date(), schoolSystems);
  assert.equal(report.applied, false);
  assert.match(formatReport(OPTIONS, report), /^REFUSED .*no completed run in migrations\/adr-0001-inclusive-window-end\/runs/);
  assert.equal(firestore.patches.length, 0);

  const failedRun = fakeFirestore({ ...withoutMarker, [INCLUSIVE_WINDOW_END_MARKER]: { error: "HTTP 503" } });
  assert.equal((await run({ ...OPTIONS, apply: true }, failedRun.fetchImpl, "token", new Date(), schoolSystems)).applied, false,
    "a run that recorded an error does not count");

  const dryRun = await run({ ...OPTIONS, apply: false }, firestore.fetchImpl, "token", undefined, schoolSystems);
  assert.equal(dryRun.counts.anchor, 1, "a dry run still classifies");
  assert.match(formatReport(OPTIONS, dryRun), /\nWARNING: no completed run in migrations\/adr-0001-inclusive-window-end\/runs/);
  assert.doesNotMatch(formatReport(OPTIONS, await run({ ...OPTIONS, apply: false }, fakeFirestore(DOCUMENTS).fetchImpl, "token", undefined, schoolSystems)), /WARNING/);
});

test("every bundled school-entry Guide's Todos from the shared fixture recover their anchor", () => {
  const { bundledSchoolSystems } = require("./backfill-guide-anchors");
  const fixture = require("../../functions/test/fixtures/guide-window-fixture.json");
  const systems = bundledSchoolSystems();
  const byGuide = new Map();
  for (const row of fixture.cases.filter((entry) => entry.source.startsWith("bundle:"))) {
    const guideId = row.source.slice("bundle:".length).split("/")[0];
    if (!systems.has(guideId)) continue;
    if (!byGuide.has(guideId)) byGuide.set(guideId, []);
    byGuide.get(guideId).push(row);
  }
  assert.ok(byGuide.size >= 10, `expected the bundled school Guides, found ${byGuide.size}`);
  for (const [guideId, rows] of byGuide) {
    const todos = rows.map((row) => guideTodo(`${guideId}__child-1`, row.source, row.rule, row.window_start, row.window_end));
    const result = deriveSchoolEntryAnchor(todos, systems.get(guideId));
    assert.equal(result.anchor?.date, rows[0].anchor, guideId);
  }
});
