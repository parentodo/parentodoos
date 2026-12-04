"use strict";

// Replays every server edge of the M-SYNC sync graphs through the real commitChainShift callable (plan step 8 of
// design-msync-v2, section 6.2). The graphs are exported from the landed cfgs by
// .agents/skills/formal-sync-scheduler/export-sync-graph.sh; check-sync-graph-current.sh proves they are current.
//
// A server edge is a Send of a shift op from an online device. Each one starts from its own model state: the
// state's Todos, family, members and op docs are seeded into an in-memory Firestore, the request and op docs are the
// ones the real iOS client sent (shift-requests.json), and the callable runs with the clock at the model's today (index-todos.js, so callableError's mapping
// is real). The wire reply must equal the edge's outcome and the Todos after must equal the successor's srv, whether
// the model keeps or loses the reply (a lost reply changes only the device). Status ops (txn ...) run a client
// transaction with no server path and offline Sends never leave the device; those edges and every device and
// environment edge are counted here and run by the Swift replay (FormalSyncGraphReplayTests).
//
// Labels and days. A revision label k is the instant T + k s and the server's clock is T + (rev + 1) s, where T is
// noon UTC of the model's today, so the label the server writes is the model's fresh label rev + 1. Day k is
// 2031-01-10 + k; earliestCivilToday(T + n s) is that day.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");
const readline = require("node:readline");

const adapterCore = require("../src/adapter-core");

const GRAPH_ROOT = path.join(__dirname, "..", "..", "parentodo-ios", "ParentodoTests", "Fixtures", "FormalSyncGraph");
const FAMILY = "family-1";
const DAY0 = Date.UTC(2031, 0, 10);
const DAY_MS = 86400000;
// Swift's FormalSyncClock.label(0).
const SWIFT_LABEL0_MS = 1924000000 * 1000;
const SHIFT_REQUESTS = JSON.parse(fs.readFileSync(path.join(GRAPH_ROOT, "shift-requests.json"), "utf8"));

// Per scenario: the server edges this file runs, by wire reply, and the edges it only counts, by class. A change in
// the model, the bounds or the export moves these numbers; re-export (check-sync-graph-current.sh) and update them.
const PINNED = {
  ShiftOnly: {
    ran: { "200 ok": 36, "400 failed-precondition operation_terminal": 252, "400 failed-precondition stale_updated_at": 1086, "400 failed-precondition window_end_before_today": 81 },
    counted: { device: 17671, network: 60, txn: 0 },
  },
  ToggleOnly: {
    ran: {},
    counted: { device: 646984, network: 7122, txn: 47946 },
  },
  ScopeChange: {
    ran: { "200 ok": 594, "400 invalid-argument incomplete_chain_scope": 1796 },
    counted: { device: 205560, network: 0, txn: 6059 },
  },
  Reorder: {
    ran: { "200 ok": 870, "400 failed-precondition stale_updated_at": 552 },
    counted: { device: 64286, network: 0, txn: 0 },
  },
  Deactivate: {
    ran: { "200 ok": 52, "400 failed-precondition operation_terminal": 580, "400 failed-precondition stale_updated_at": 1514, "400 failed-precondition window_end_before_today": 110, "403 permission-denied actor_member_mismatch": 1041, "403 permission-denied not_active_parent": 4027 },
    counted: { device: 98426, network: 250, txn: 0 },
  },
  MissedShift: {
    ran: { "200 ok": 357, "400 failed-precondition stale_updated_at": 1342, "400 invalid-argument incomplete_chain_scope": 2788 },
    counted: { device: 309783, network: 0, txn: 5346 },
  },
};

// A fixture directory whose landed cfg runs another scenario's script names that scenario in graph.json; shift-requests.json
// and these pins are keyed by the directory.
const MODEL_SCENARIO = { Deactivate: "ShiftOnly" };

// Deactivate, the one graph where a parent leaves, also sets LC5g (a departed parent gets the op docs it wrote). LC5g
// changes no wire reply.
const LANDED_FIX = { Deactivate: ["Q09", "LC5", "LC5e", "OT", "LC5g"] };

// Differences between an edge and the code that a rule explains. The design expects none for Node on day one; an
// entry names its rule and pins the edge numbers per scenario by count and sha256, so the list only shrinks.
const KNOWN_DIFFERENCES = [];

const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const dayText = (day) => new Date(DAY0 + day * DAY_MS).toISOString().slice(0, 10);
const dayOf = (text) => {
  const ms = Date.parse(text + "T00:00:00.000Z");
  assert.ok(Number.isFinite(ms), "not a civil date: " + text);
  return (ms - DAY0) / DAY_MS;
};

// Reads one deflated table line by line, and checks its sha256 against graph.json on the way.
async function readTable(dir, name, expectedSha, onLine) {
  const hash = crypto.createHash("sha256");
  const inflate = fs.createReadStream(path.join(dir, name + ".txt.deflate")).pipe(zlib.createInflateRaw());
  inflate.on("data", (chunk) => hash.update(chunk));
  let number = 0;
  for await (const line of readline.createInterface({ input: inflate, crlfDelay: Infinity })) {
    onLine(line, number);
    number += 1;
  }
  assert.equal(hash.digest("hex"), expectedSha, name + ".txt does not match the sha256 in graph.json (" + dir + ")");
  return number;
}

// FormalSyncOp.requestKey in the Swift replay.
const opKey = (op) => op.kind + " " + op.dev + " " + op.todo + " " + op.delta + " ids=" + op.ids.join(",")
  + " exp=" + Object.keys(op.exp).sort().map((id) => id + ":" + op.exp[id]).join(",");

function shiftEntry(scenario, op) {
  const entry = SHIFT_REQUESTS[scenario]?.[opKey(op)];
  assert.ok(entry, scenario + ": shift-requests.json has no entry for " + opKey(op) + "; run FormalSyncGraphReplayTests with FORMAL_SYNC_RECORD_DIR");
  return structuredClone(entry);
}

// Throws on any instant that is not an exact Swift label, so a misread revision is never sent.
function swiftLabel(iso) {
  const ms = Date.parse(iso);
  const k = (ms - SWIFT_LABEL0_MS) / 1000;
  if (!Number.isInteger(k) || k < 0 || k >= 10000 || new Date(ms).toISOString() !== iso) {
    throw new Error("not a Swift revision label: " + iso);
  }
  return k;
}

const relabel = (byTodo, toLabel) => Object.fromEntries(Object.entries(byTodo).map(([id, iso]) => [id, toLabel(swiftLabel(iso))]));

// The slot a step names: the store's direct call or the drain's in-flight call.
function slotOf(state, device, pathName) {
  return pathName === "direct" ? state.direct[device] : state.drain[device].slot;
}

function edgeClass(step, outcome) {
  if (step.action !== "Send") return "device";
  if (outcome === "network") return "network";
  if (outcome.startsWith("txn ")) return "txn";
  return "server";
}

async function loadScenario(scenario) {
  const dir = path.join(GRAPH_ROOT, scenario);
  const header = JSON.parse(fs.readFileSync(path.join(dir, "graph.json"), "utf8"));
  const server = [];
  const counted = { device: 0, network: 0, txn: 0 };
  const actions = {};
  const edges = await readTable(dir, "edges", header.sha256.edges, (line, number) => {
    const [src, stepText, outcome, dst] = line.split("|");
    const [action, arg, pathName, choice] = stepText.split(" ");
    const step = { action, arg, path: pathName, choice };
    actions[action] = (actions[action] || 0) + 1;
    const kind = edgeClass(step, outcome);
    if (kind === "server") server.push({ number, src: Number(src), dst: Number(dst), step, outcome, line });
    else counted[kind] += 1;
  });
  const needed = new Set(server.flatMap((edge) => [edge.src, edge.dst]));
  const states = new Map();
  const stateCount = await readTable(dir, "states", header.sha256.states, (line, number) => {
    if (needed.has(number)) states.set(number, JSON.parse(line));
  });
  return { scenario, header, edges, stateCount, server, counted, actions, states };
}

function revisionClock(state) {
  const base = DAY0 + state.today * DAY_MS + DAY_MS / 2;
  return {
    label: (k) => new Date(base + k * 1000),
    now: base + (state.rev + 1) * 1000,
    labelOf: (value) => {
      const ms = value instanceof Date ? value.getTime() : Date.parse(value);
      const k = (ms - base) / 1000;
      return Number.isInteger(k) && k >= 0 && k <= state.rev + 1 ? k : "?" + new Date(ms).toISOString();
    },
  };
}

const memberOf = (uid) => "member-" + uid;

function seedDocs(scenario, header, state, clock) {
  const docs = new Map();
  const uids = [...new Set(Object.values(header.constants.devices))].sort();
  for (const uid of uids) {
    docs.set("users/" + uid, { family_id: FAMILY, member_id: memberOf(uid) });
    docs.set("family/" + FAMILY + "/members/" + memberOf(uid),
      { role: "parent", user_id: uid, archived_at: null, deleted_at: null });
  }
  docs.set("family/" + FAMILY, { user_ids: uids, active_parent_user_ids: [...state.active], deleted_at: null });
  for (const [id, row] of Object.entries(state.srv)) {
    docs.set("family/" + FAMILY + "/todos/" + id, {
      status: row.status, guide_id: "guide-1", subscription_id: "sub-1", subject_member_id: "child-1",
      window_start: dayText(row.start), window_end: dayText(row.start), precision: "day",
      updated_at: clock.label(row.rev),
    });
  }
  state.srvOps.forEach((doc, index) => {
    const op = state.ops[index];
    if (doc.st === "absent" || !["chain", "solo"].includes(op.kind)) return;
    const { registration } = shiftEntry(scenario, op);
    registration.state = doc.st;
    registration.payload.expected_updated_at_by_todo_id = relabel(registration.payload.expected_updated_at_by_todo_id, clock.label);
    docs.set("family/" + FAMILY + "/operations/op-" + (index + 1), registration);
  });
  return docs;
}

// The in-memory Firestore of sync-defect-pins.test.js (equality queries; transaction get, getAll and update; writes
// apply when the callback resolves). It throws on a write it does not implement, so a new write path fails loudly.
function memoryDb(docs) {
  const snap = (docPath) => ({
    id: docPath.split("/").pop(),
    exists: docs.has(docPath),
    data: () => (docs.has(docPath) ? structuredClone(docs.get(docPath)) : undefined),
  });
  const collectionRef = (collPath) => ({
    path: collPath,
    doc: (id) => docRef(collPath + "/" + id),
    where: (field, op, value) => {
      assert.equal(op, "==", "memoryDb supports equality queries only, got " + op);
      return { query: true, collPath, field, value };
    },
  });
  const docRef = (docPath) => ({
    path: docPath,
    id: docPath.split("/").pop(),
    collection: (name) => collectionRef(docPath + "/" + name),
    get: async () => snap(docPath),
  });
  const read = (ref) => {
    if (!ref.query) return snap(ref.path);
    const prefix = ref.collPath + "/";
    const matches = [...docs.keys()]
      .filter((key) => key.startsWith(prefix) && !key.slice(prefix.length).includes("/"))
      .filter((key) => docs.get(key)[ref.field] === ref.value)
      .sort();
    return { docs: matches.map(snap) };
  };
  const unsupported = (name) => () => { throw new Error("memoryDb: transaction." + name + " is not implemented"); };
  return {
    collection: (name) => collectionRef(name),
    async runTransaction(callback) {
      const writes = [];
      const transaction = {
        get: async (ref) => read(ref),
        getAll: async (...refs) => refs.map(read),
        update: (ref, fields) => {
          assert.ok(docs.has(ref.path), "memoryDb: update of a missing document " + ref.path);
          writes.push([ref.path, fields]);
        },
        set: unsupported("set"),
        create: unsupported("create"),
        delete: unsupported("delete"),
      };
      const result = await callback(transaction);
      for (const [docPath, fields] of writes) docs.set(docPath, { ...docs.get(docPath), ...structuredClone(fields) });
      return result;
    },
  };
}

// The real commitChainShift callable over a db the test swaps per edge: adapter-core.dbFor is replaced before
// chain-shift.js, firestore-adapter.js and index-todos.js load (chain-shift.js reads dbFor when it loads).
function loadCallable() {
  const box = { db: null };
  const original = adapterCore.dbFor;
  const modules = ["../src/chain-shift", "../src/firestore-adapter", "../src/index-todos"].map((name) => require.resolve(name));
  for (const modulePath of modules) delete require.cache[modulePath];
  adapterCore.dbFor = () => box.db;
  try {
    return { box, callable: require("../src/index-todos").commitChainShift };
  } finally {
    adapterCore.dbFor = original;
    for (const modulePath of modules) delete require.cache[modulePath];
  }
}

function requestFor(scenario, header, state, edge, clock, used) {
  const slot = slotOf(state, edge.step.arg, edge.step.path);
  assert.ok(slot.op > 0 && slot.ph === "call", "edge " + edge.number + ": the Send's slot holds no call");
  const op = state.ops[slot.op - 1];
  assert.equal(op.dev, edge.step.arg, "edge " + edge.number + ": the slot's op belongs to another device");
  used.add(opKey(op));
  const { request } = shiftEntry(scenario, op);
  request.operationId = "op-" + slot.op;
  // The app sends its calendar's zone (Q-03); the Swift replay's calendar is GMT, where the callable's clock (noon UTC
  // of the model day) is on the model day.
  request.time_zone = "GMT";
  request.expectedUpdatedAtByTodoId = relabel(request.expectedUpdatedAtByTodoId, (k) => clock.label(k).toISOString());
  return { auth: { uid: header.constants.devices[op.dev] }, data: request };
}

function rowsOf(header, docs, clock) {
  return Object.fromEntries(Object.keys(header.constants.todos).sort().map((id) => {
    const doc = docs.get("family/" + FAMILY + "/todos/" + id);
    return [id, { start: dayOf(doc.window_start), status: doc.status, rev: clock.labelOf(doc.updated_at) }];
  }));
}

// The 200 reply FormalSyncGraphDriver.reply (parentodo-ios/ParentodoTests/FormalSyncGraphDriver+Compare.swift) feeds the
// real Swift client, and the fields its writeServerShift writes on each moved Todo. A change here changes that stub.
const SWIFT_REPLY_KEYS = ["acknowledgedAt", "ok", "updatedAt", "updatedTodoIds", "updatedTodos"];
const SWIFT_SHIFT_FIELDS = ["anchor_offset", "precision", "shift_intent", "updated_at", "updated_by", "window_end", "window_start"];

function replyShapeDiffers(result) {
  const differs = [];
  if (JSON.stringify(Object.keys(result).sort()) !== JSON.stringify(SWIFT_REPLY_KEYS)) differs.push("reply keys:" + Object.keys(result).sort());
  if (result.updatedAt !== result.acknowledgedAt) differs.push("reply updatedAt differs from acknowledgedAt");
  for (const snapshot of result.updatedTodos) {
    if (typeof snapshot.id !== "string") differs.push("reply snapshot without id");
    const missing = SWIFT_SHIFT_FIELDS.filter((field) => !(field in snapshot));
    if (missing.length) differs.push("reply snapshot " + snapshot.id + " lacks " + missing);
    if (snapshot.updated_at !== result.updatedAt) differs.push("reply snapshot " + snapshot.id + " updated_at is not updatedAt");
    if (JSON.stringify(snapshot.shift_intent?.offset) !== JSON.stringify(snapshot.anchor_offset)
      || JSON.stringify(Object.keys(snapshot.anchor_offset || {})) !== JSON.stringify(["year", "month", "week_of_year", "day"])) {
      differs.push("reply snapshot " + snapshot.id + " offset " + JSON.stringify(snapshot.anchor_offset));
    }
  }
  return differs;
}

function wireOf(header, result, error, rows) {
  if (error) {
    const status = error.httpErrorCode?.status;
    return (status === undefined ? "?" : status) + " " + error.code + " " + error.message;
  }
  const byRank = [...result.updatedTodoIds].sort((a, b) => header.constants.todos[a] - header.constants.todos[b]);
  return "200 ok " + byRank.map((id) => [id, rows[id].start, rows[id].status, rows[id].rev].join(",")).join(" ");
}

// Runs one server edge from its own source state and lists how the code differs from the model.
async function replayEdge(runner, graph, edge, mockTimers, used) {
  const { header } = graph;
  const from = graph.states.get(edge.src);
  const to = graph.states.get(edge.dst);
  const clock = revisionClock(from);
  const docs = seedDocs(graph.scenario, header, from, clock);
  // DenyChoice (review r1 of sync-d-d7): the model's actor_member_mismatch refusal of an active parent. The actor's
  // Member names another user, so the real callable refuses it for that reason.
  if (edge.step.choice === "deny") {
    const uid = header.constants.devices[edge.step.arg];
    const memberPath = "family/" + FAMILY + "/members/" + memberOf(uid);
    docs.set(memberPath, { ...docs.get(memberPath), user_id: "another-user" });
  }
  const untouched = new Map([...docs].filter(([key]) => !key.includes("/todos/")).map(([key, value]) => [key, JSON.stringify(value)]));
  runner.box.db = memoryDb(docs);
  mockTimers.setTime(clock.now);
  let result = null;
  let error = null;
  try {
    result = await runner.callable.run(requestFor(graph.scenario, header, from, edge, clock, used));
  } catch (caught) {
    error = caught;
  }
  const rows = rowsOf(header, docs, clock);
  const differs = [];
  const wire = wireOf(header, result, error, rows);
  if (wire !== edge.outcome) differs.push("wire:" + wire);
  if (result) differs.push(...replyShapeDiffers(result));
  for (const [id, row] of Object.entries(rows)) {
    const want = to.srv[id];
    if (want.missed !== 0 || want.tok !== 0) differs.push("model:" + id + " missed/tok set, the code has no such field");
    for (const field of ["start", "status", "rev"]) {
      if (row[field] !== want[field]) differs.push("todo:" + id + "." + field + "=" + row[field] + " want " + want[field]);
    }
  }
  for (const [key, value] of untouched) {
    if (JSON.stringify(docs.get(key)) !== value) differs.push("doc:" + key + " changed");
  }
  for (const key of docs.keys()) {
    if (!untouched.has(key) && !key.includes("/todos/")) differs.push("doc:" + key + " created");
  }
  return differs;
}

async function replayScenario(runner, graph, mockTimers) {
  const result = { ran: {}, matched: 0, known: new Map(), unexplained: [], used: new Set() };
  for (const edge of graph.server) {
    const differs = await replayEdge(runner, graph, edge, mockTimers, result.used);
    result.ran[edge.outcome.startsWith("200 ok") ? "200 ok" : edge.outcome] =
      (result.ran[edge.outcome.startsWith("200 ok") ? "200 ok" : edge.outcome] || 0) + 1;
    const rule = KNOWN_DIFFERENCES.find((known) => known.matches(graph, edge));
    if (!differs.length) result.matched += 1;
    else if (rule) {
      const key = rule.rule + " " + differs.join(",");
      if (!result.known.has(key)) result.known.set(key, []);
      result.known.get(key).push(edge.number);
    } else result.unexplained.push("edge " + edge.number + " (" + edge.line.slice(0, 200) + "): " + differs.join(", "));
  }
  return result;
}

function pinnedKnown(scenario) {
  const summary = {};
  for (const known of KNOWN_DIFFERENCES) {
    for (const [signature, pinned] of Object.entries(known.signatures[scenario] || {})) {
      summary[known.rule + " " + signature] = pinned;
    }
  }
  return Object.fromEntries(Object.entries(summary).sort());
}

for (const scenario of Object.keys(PINNED)) {
  test("every server edge of the " + scenario + " sync graph replays through commitChainShift", async (t) => {
    const graph = await loadScenario(scenario);
    const { counts } = graph.header;
    assert.equal(graph.header.scenario, MODEL_SCENARIO[scenario] ?? scenario);
    assert.deepEqual(graph.header.constants.fix, LANDED_FIX[scenario] ?? ["Q09", "LC5", "LC5e", "OT"], "the replay maps the wire of the fixes its landed cfg sets; a landed fix extends it");
    assert.equal(graph.edges, counts.edges);
    assert.equal(graph.stateCount, counts.states);
    assert.deepEqual(graph.actions, counts.actions);
    const sendOutcomes = {};
    for (const [outcome, n] of Object.entries(counts.outcomes)) {
      if (outcome !== "network" && !outcome.startsWith("txn ")) sendOutcomes[outcome] = n;
    }
    assert.deepEqual(PINNED[scenario].ran, sendOutcomes, "the pinned server edges differ from graph.json's Send outcomes");
    assert.deepEqual(graph.counted, PINNED[scenario].counted);

    t.mock.timers.enable({ apis: ["Date"], now: DAY0 });
    // logCallable prints two lines per call; thousands of calls would bury the test report.
    t.mock.method(console, "log", () => {});
    const runner = loadCallable();
    const result = await replayScenario(runner, graph, t.mock.timers);
    const known = Object.fromEntries([...result.known.entries()].sort()
      .map(([key, numbers]) => [key, { edges: numbers.length, sha256: sha(numbers.join("\n")) }]));
    t.diagnostic("SYNC-GRAPH node " + scenario + " edges=" + graph.edges + " server=" + graph.server.length
      + " matched=" + result.matched + " counted=" + JSON.stringify(graph.counted) + " known=" + JSON.stringify(known));
    assert.deepEqual(result.unexplained.slice(0, 20), [], result.unexplained.length + " server edges differ from the "
      + "model with no KNOWN_DIFFERENCES rule (first 20 shown)");
    assert.deepEqual(known, pinnedKnown(scenario), "the edges that differ under a KNOWN_DIFFERENCES rule are not the pinned set");
    assert.deepEqual(result.ran, PINNED[scenario].ran);
    assert.deepEqual([...result.used].sort(), Object.keys(SHIFT_REQUESTS[scenario] || {}).sort(),
      "shift-requests.json must hold exactly the shift ops this graph's server edges send");
    assert.equal(result.matched + result.unexplained.length
      + [...result.known.values()].reduce((sum, numbers) => sum + numbers.length, 0), graph.server.length);
  });
}

test("a shift Send sends the iOS client's request: the fixture entry plus only the fields the Swift fixture drops", async () => {
  const graph = await loadScenario("ShiftOnly");
  const later = graph.server.find((edge) => graph.states.get(edge.src).today > graph.header.constants.today0);
  assert.ok(later, "ShiftOnly has a server edge after a day change");
  const state = graph.states.get(later.src);
  const op = state.ops[slotOf(state, later.step.arg, later.step.path).op - 1];
  const { data } = requestFor(graph.header.scenario, graph.header, state, later, revisionClock(state), new Set());
  // FormalSyncShiftRequests.swift drops the random operationId and the time_zone that follows the replay calendar.
  const added = Object.keys(data).filter((key) => !(key in shiftEntry(graph.header.scenario, op).request));
  assert.deepEqual(added.filter((key) => key !== "operationId" && key !== "time_zone"), [],
    "the replay sends a field the iOS client does not (today was one: the app sends none)");
});
