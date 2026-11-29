const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const { civilNoon } = require("../src/lifecycle-dates");
const { memoryDb, realModulesOn } = require("./formal-replay-harness");
const L = require("./calendar-oracle/oracle");

// Calendar oracle P1, server half (design-calendar-v2 section 6): every request the app sends for a wire-table row,
// as CalendarOracleWireTests recorded it in wire-requests.json, runs through the server's commitChainShift
// (src/chain-shift.js: actor check, transaction, candidate query, selectShiftScope, anchor lookup from the Member and
// subscription documents, planChainShiftCommit, the writes) over the row's pre-state from wire-expect.json. The
// stored windows must equal the oracle's, or the "wire" ledger pin in calendar-oracle-known.json.
// Only Firestore is replaced (the memoryDb stand-in of formal-replay-harness.js). The callable wrapper (index-todos.js) is not run: it takes
// the clock's now, and this table needs a fixed one. What the test supplies instead of the app: the uid, the
// operation id, and expectedUpdatedAtByTodoId (the stored revision of each id the app named in affected_todo_ids;
// the app sends the same ids with its snapshot's revisions). targetTodoId, chainIntent and mode are the recorded
// callable data as they are.
// CALENDAR_ORACLE_DUMP=<dir> writes every differing key with the server's value to <dir>/node-wire.json.

const FAMILY = "family-1";
const UID = "uid-1";
const ACTOR = "parent-1";
const REVISION = "2026-11-10T00:00:00.000Z";
// The server's today (earliestCivilToday) is 1898-01-01, before every window the table writes, as the app's "now".
const NOW = civilNoon("1898-01-01");

const expected = L.readFixture("wire-expect.json");
const recorded = L.readFixture("wire-requests.json");
const ledger = L.ledgerIndex(L.readLedger()).wire || {};

const docs = new Map();
const commitChainShift = realModulesOn(memoryDb(docs), ["chain-shift"])["chain-shift"].commitChainShift;
const todoPath = (id) => `family/${FAMILY}/todos/${id}`;

function seed(todos, birth) {
  docs.clear();
  docs.set(`users/${UID}`, { family_id: FAMILY, member_id: ACTOR });
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(`family/${FAMILY}/members/${ACTOR}`, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  if (birth) {
    docs.set(`family/${FAMILY}/members/child-1`, { role: "child", birth_civil_date: birth, archived_at: null, deleted_at: null });
  }
  for (const [id, doc] of todos) docs.set(todoPath(id), doc);
}

// The Custom Todo CalendarOracleWireTests builds (makeScheduleEditTodo with no Guide): week precision, no intent.
function customDocs(window) {
  const [start, end] = window.split(",");
  return [["todo-1", { status: "pending", sort_order: 1, window_start: start, window_end: end, precision: "week",
    shift_intent: null, updated_at: REVISION }]];
}

// A Guide case's Todos as the app's model holds them (CalendarOracleWireTests.guideTodo).
function guideDocs(guideCase, rules) {
  return guideCase.todos.map((t) => [t.id, {
    status: "pending", sort_order: t.sort_order, window_start: t.start, window_end: t.end, precision: t.precision,
    shift_intent: t.intent ? { kind: "pinned", start: t.intent.start, end: t.intent.end, precision: t.precision } : null,
    updated_at: REVISION, guide_id: "guide-1", subscription_id: "sub-1", subject_member_id: "child-1",
    ...(t.rule ? { schedule_rule: rules[t.rule] } : {}),
    ...(t.anchored ? { anchor_ref: { owner_member_id: "child-1", kind: "birth_date" } } : {}),
  }]);
}

let operation = 0;

// The recorded request through commitChainShift. Returns the written windows, "id=S,E" joined by ";" in id order,
// or "!reason" for a refusal (and asserts a refusal wrote nothing).
async function replay(record) {
  if (!record.callable) return "!not_sent";
  const { targetTodoId, chainIntent, mode } = record.callable;
  const revisions = Object.fromEntries(record.request.affected_todo_ids.map((id) => [id, docs.get(todoPath(id))?.updated_at ?? REVISION]));
  const before = structuredClone([...docs]);
  operation += 1;
  let result;
  try {
    result = await commitChainShift("parentodo-dev", UID, targetTodoId, chainIntent, revisions, `wire-${operation}`, mode, NOW);
  } catch (error) {
    result = { ok: false, reason: error.message };
  }
  if (!result.ok) {
    assert.deepEqual([...docs], before, `a refused request (${result.reason}) changed the documents`);
    return "!" + result.reason;
  }
  return result.updatedTodoIds.map((id) => {
    const doc = docs.get(todoPath(id));
    return `${id}=${doc.window_start},${doc.window_end}`;
  }).join(";");
}

function check(results, oracle) {
  const dir = process.env.CALENDAR_ORACLE_DUMP;
  if (dir) {
    const differences = Object.keys(results).sort().filter((k) => results[k] !== oracle[k])
      .map((key) => ({ key, node: results[key], oracle: oracle[key] }));
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, "node-wire.json");
    const old = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : [];
    fs.writeFileSync(file, JSON.stringify([...old.filter((d) => !(d.key in results)), ...differences], null, 1));
  }
  const problems = L.compareWithLedger("wire", results, oracle, ledger);
  assert.equal(problems.length, 0, problems.length + " problems:\n" + problems.slice(0, 40).join("\n"));
}

test("the wire table was generated from today's schedule-shift-rules.md", () => {
  assert.equal(L.docDigestProblem(expected.header), null);
});

test("Custom wire rows: the server stores the oracle's window for the request the app sends, or the ledger pin", async () => {
  const want = new Map(expected.custom.map((r) => [r.window + "|" + r.gesture, r.expected]));
  assert.equal(recorded.custom.length, want.size, "one recorded request per Custom wire row");
  const results = {};
  const oracle = {};
  for (const record of recorded.custom) {
    const key = record.window + "|" + record.gesture;
    assert.ok(want.has(key), "a recorded request has no wire row: " + key);
    seed(customDocs(record.window), null);
    const written = await replay(record);
    results[key] = written.startsWith("!") ? written : written.replace(/^todo-1=/, "");
    oracle[key] = want.get(key);
  }
  check(results, oracle);
});

test("Guide wire rows: the server stores each mode's oracle windows for the request the app sends, or the ledger pin", async () => {
  const { cases, rules, rows } = expected.guide;
  const want = new Map(rows.map((r) => [r.case + "|" + r.mode + "|" + r.gesture, r.expected]));
  assert.equal(recorded.guide.length, want.size, "one recorded request per Guide wire row");
  const results = {};
  const oracle = {};
  for (const record of recorded.guide) {
    const key = record.case + "|" + record.mode + "|" + record.gesture;
    assert.ok(want.has(key), "a recorded request has no wire row: " + key);
    const guideCase = cases[record.case];
    seed(guideDocs(guideCase, rules), guideCase.birth);
    results[key] = await replay(record);
    oracle[key] = want.get(key);
  }
  check(results, oracle);
});
