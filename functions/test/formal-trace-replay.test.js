// Replays every formal trace (TLC-generated and hand-written seeds) through the real server shift path and
// compares the whole Todo state after every step. Contract: the "formal trace file" section of the lane brief
// (version 1, model FuzzyDateScheduler). A step the server refuses must leave the state unchanged.
//
// Shift steps run commitChainShift (src/chain-shift.js) end to end: the candidate query (same subscription,
// same subject, pending only), sortChainCandidates, selectShiftScope and planChainShiftCommit with the server's
// own today (earliestCivilToday). Firestore is an in-memory stand-in injected through adapter-core.dbFor; no
// emulator. Only that I/O seam is replaced.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { isDeepStrictEqual } = require("node:util");

const adapterCore = require("../src/adapter-core");
const { civilNoon, isoDateString } = require("../src/lifecycle-dates");

const TRACE_ROOT = path.join(__dirname, "..", "..", "parentodo-ios", "ParentodoTests", "Fixtures", "FormalTraces");
const TRACE_DIRS = ["tlc", "seed"];

// Actions the server cannot drive, each with the reason. Any other action the adapter does not know fails the
// replay with "UNSUPPORTED <action>". An allowlisted step is not verified here: the replay takes the trace's
// expected state as the new state, and says so in the test output.
const UNSUPPORTED_ALLOWLIST = {
  Complete: "the server has no complete path: status and occurred_on are a client Firestore write checked by "
    + "firestore.rules (lane SR replays it through the Swift transition factory)",
  Revert: "the server has no revert path: the write is the client's, as for Complete",
};

// Every function functions/index.js exports, with why it is not a Complete or Revert path. The allowlist above
// holds only while this is true, so a new export fails the replay until someone classifies it.
const NOT_COMPLETE_OR_REVERT = {
  commitChainShift: "the shift path this replay drives",
  resolveCustomTodoWindow: "resolves a new custom Todo's window; writes no status",
  archiveTodo: "pending, done or skipped to archived",
  restoreTodo: "archived back to its previous status: archive lifecycle, not the model's Revert",
  hardDeleteExpiredTodo: "deletes an expired archived Todo",
  upgradeGuide: "hides or archives Guide Todos on a Guide upgrade",
  unsubscribeGuide: "hides the subscription's Todos",
  archiveMember: "archives a member and cascades archived to its Todos",
  restoreMember: "restores a member's Todos to their previous status",
  createFamilyInvite: "invites; no Todo write",
  lookupFamilyInvite: "invites; no Todo write",
  acceptJoinFamily: "invites; no Todo write",
  purgeExpiredArchivedTodos: "deletes expired archived Todos",
  purgeExpiredTerminalOperations: "deletes operation receipts",
  purgeExpiredDeletedFamilies: "deletes families",
  resumePendingAnchorRecalculations: "moves windows after an anchor change; writes no status",
  purgeExpiredAnchorRecalculations: "deletes anchor recalculation records",
  onTodoCreatedParentodoDev: "notification trigger",
  onTodoCreatedParentodoProd: "notification trigger",
  onTodoCreatedEmulator: "notification trigger",
  onMemberUpdatedParentodoDev: "member cascade trigger: archive and restore",
  onMemberUpdatedParentodoProd: "member cascade trigger: archive and restore",
  onMemberUpdatedEmulator: "member cascade trigger: archive and restore",
  onMemberDeletedParentodoDev: "member delete cascade",
  onMemberDeletedParentodoProd: "member delete cascade",
  onMemberDeletedEmulator: "member delete cascade",
  onGuideUpdatedParentodoDev: "Guide upgrade trigger",
  onGuideUpdatedParentodoProd: "Guide upgrade trigger",
};

// Steps where the real code differs from the contract, as "<trace>#<step>": { reason, differs }. differs lists
// exactly what differs: "outcome:<actual>" (accepted vs refused; <actual> is "accepted" or the server's refusal
// code), "error:<code>" (another refusal code), or "<todo id>.<field>".
// The replay asserts the step still differs in exactly that way (so a fix, or a different failure, shows up as a
// failure), then stops that trace.
const KNOWN_DIFFERENCES = {};

// Real server error codes -> the trace's error names.
const ERROR_CODES = {
  window_end_before_today: "past_window",
  target_not_pending: "not_pending",
  incomplete_chain_scope: "incomplete_scope",
  target_not_in_scope: "not_in_scope",
  stale_updated_at: "stale",
};

const FAMILY = "family-1";
const UID = "uid-1";
const MEMBER = "parent-1";
const SUBJECT = "child-1";
const SUBSCRIPTION = "sub-1";
const REVISION = "2030-12-01T00:00:00.000Z";

function dayToCivil(epoch, day) {
  const date = civilNoon(epoch);
  date.setUTCDate(date.getUTCDate() + day);
  return isoDateString(date);
}

function civilToDay(epoch, civil) {
  return Math.round((civilNoon(civil).getTime() - civilNoon(epoch).getTime()) / 86400000);
}

function intentToServer(epoch, intent) {
  if (intent == null) return null;
  if (intent.kind === "relativeOffset") {
    return { kind: "relativeOffset", offset: { year: 0, month: 0, week_of_year: 0, day: intent.days } };
  }
  if (intent.kind === "pinned") {
    return { kind: "pinned", start: dayToCivil(epoch, intent.start), end: dayToCivil(epoch, intent.end), precision: "day" };
  }
  throw new Error(`unknown trace intent ${JSON.stringify(intent)}`);
}

// A server intent that has no day-number form (a year, month or week component) is returned raw, so it can never
// equal a trace intent and the mismatch shows it.
function intentFromServer(epoch, intent) {
  if (intent == null) return null;
  if (intent.kind === "relativeOffset") {
    const offset = intent.offset || {};
    const calendar = ["year", "month", "week_of_year", "weekOfYear", "weekOfMonth", "week_of_month"]
      .some((key) => (offset[key] ?? 0) !== 0);
    return calendar ? { kind: "relativeOffset", raw: offset } : { kind: "relativeOffset", days: offset.day ?? 0 };
  }
  if (intent.kind === "pinned") {
    return { kind: "pinned", start: civilToDay(epoch, intent.start), end: civilToDay(epoch, intent.end) };
  }
  return { raw: intent };
}

// A Todo's optional "subject" names the member it is for; without it the Todo is for SUBJECT.
// A Guide Todo's optional "subscription" names its Guide subscription; without it the Todo is in SUBSCRIPTION.
// A custom Todo has no subscription.
function traceSubscription(todo) {
  if (todo.kind === "custom") {
    if (todo.subscription != null) throw new Error(`custom trace todo ${todo.id} has a subscription`);
    return null;
  }
  return todo.subscription ?? SUBSCRIPTION;
}

function todoToServer(epoch, todo) {
  const doc = {
    status: todo.status,
    sort_order: todo.sortOrder,
    window_start: dayToCivil(epoch, todo.window.start),
    window_end: dayToCivil(epoch, todo.window.end),
    precision: "day",
    occurred_on: todo.occurredOn == null ? null : dayToCivil(epoch, todo.occurredOn),
    shift_intent: intentToServer(epoch, todo.intent),
    updated_at: REVISION,
    subject_member_id: todo.subject ?? SUBJECT,
  };
  if (todo.kind === "guide") Object.assign(doc, { guide_id: "guide-1", subscription_id: traceSubscription(todo) });
  else if (todo.kind !== "custom") throw new Error(`unknown trace todo kind ${todo.kind}`);
  return doc;
}

function todoFromServer(epoch, id, doc) {
  return {
    id,
    sortOrder: doc.sort_order,
    kind: doc.guide_id || doc.subscription_id ? "guide" : "custom",
    subject: doc.subject_member_id,
    subscription: doc.subscription_id ?? null,
    window: { start: civilToDay(epoch, doc.window_start), end: civilToDay(epoch, doc.window_end) },
    status: doc.status,
    occurredOn: doc.occurred_on == null ? null : civilToDay(epoch, doc.occurred_on),
    intent: intentFromServer(epoch, doc.shift_intent),
  };
}

function normalizeTraceTodo(todo) {
  return {
    id: todo.id,
    sortOrder: todo.sortOrder,
    kind: todo.kind,
    subject: todo.subject ?? SUBJECT,
    subscription: traceSubscription(todo),
    window: { start: todo.window.start, end: todo.window.end },
    status: todo.status,
    occurredOn: todo.occurredOn ?? null,
    intent: todo.intent ?? null,
  };
}

const byId = (a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

// In-memory Firestore: the calls commitChainShift makes (doc/collection refs, transaction get/getAll/update, an
// equality query). Writes apply when the transaction callback resolves, as a Firestore commit does.
function memoryDb(docs) {
  const snap = (docPath) => ({
    id: docPath.split("/").pop(),
    exists: docs.has(docPath),
    data: () => (docs.has(docPath) ? structuredClone(docs.get(docPath)) : undefined),
  });
  const collectionRef = (collPath) => ({
    path: collPath,
    doc: (id) => docRef(`${collPath}/${id}`),
    where: (field, op, value) => {
      assert.equal(op, "==", `memoryDb supports equality queries only, got ${op}`);
      return { query: true, collPath, field, value };
    },
  });
  const docRef = (docPath) => ({ path: docPath, id: docPath.split("/").pop(), collection: (name) => collectionRef(`${docPath}/${name}`) });
  const read = (ref) => {
    if (!ref.query) return snap(ref.path);
    const prefix = `${ref.collPath}/`;
    const matches = [...docs.keys()]
      .filter((key) => key.startsWith(prefix) && !key.slice(prefix.length).includes("/"))
      .filter((key) => docs.get(key)[ref.field] === ref.value)
      .sort();
    return { docs: matches.map(snap) };
  };
  return {
    collection: (name) => collectionRef(name),
    async runTransaction(callback) {
      const writes = [];
      const transaction = {
        get: async (ref) => read(ref),
        getAll: async (...refs) => refs.map(read),
        update: (ref, fields) => writes.push([ref.path, fields]),
        set: (ref, fields) => writes.push([ref.path, fields, "set"]),
      };
      const result = await callback(transaction);
      for (const [docPath, fields, kind] of writes) {
        docs.set(docPath, kind === "set" ? structuredClone(fields) : { ...docs.get(docPath), ...structuredClone(fields) });
      }
      return result;
    },
  };
}

// The real chain-shift module, with only the Firestore handle replaced. chain-shift.js reads dbFor when it loads,
// so the stand-in is installed first and the module is loaded fresh.
function loadCommitChainShift(db) {
  const original = adapterCore.dbFor;
  const modulePath = require.resolve("../src/chain-shift");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => db;
  try {
    return require("../src/chain-shift").commitChainShift;
  } finally {
    adapterCore.dbFor = original;
    delete require.cache[modulePath];
  }
}

function seedDocs(trace) {
  const docs = new Map();
  docs.set(`users/${UID}`, { family_id: FAMILY, member_id: MEMBER });
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(`family/${FAMILY}/members/${MEMBER}`, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  for (const todo of trace.todos) docs.set(`family/${FAMILY}/todos/${todo.id}`, todoToServer(trace.epoch, todo));
  return docs;
}

function currentState(trace, docs) {
  const prefix = `family/${FAMILY}/todos/`;
  return [...docs.keys()].filter((key) => key.startsWith(prefix))
    .map((key) => todoFromServer(trace.epoch, key.slice(prefix.length), docs.get(key)))
    .sort(byId);
}

// The trace's chain order, (window.start, sortOrder, id). The client sends the revisions of the suffix it shows:
// pending Guide rows of the target's subscription and subject, the target alone for a custom Todo. Which rows the
// server then moves is what the replay compares.
function requestedIds(state, step) {
  const target = state.find((todo) => todo.id === step.target);
  if (!target) throw new Error(`trace step targets unknown todo ${step.target}`);
  if (step.action === "ShiftSolo" || target.kind === "custom") return [target.id];
  const order = [...state].sort((a, b) => a.window.start - b.window.start || a.sortOrder - b.sortOrder || byId(a, b));
  return order.slice(order.indexOf(target))
    .filter((todo) => todo.status === "pending" && todo.kind === "guide" && todo.subscription === target.subscription
      && todo.subject === target.subject)
    .map((todo) => todo.id);
}

function shiftMode(step) {
  if (step.action === "ShiftChain") return "chain";
  if (step.mode === "relative") return "soloRelative";
  if (step.mode === "pinned") return "soloPinned";
  throw new Error(`ShiftSolo step has unknown mode ${step.mode}`);
}

let operationCounter = 0;

async function runShift(trace, docs, step) {
  const db = memoryDb(docs);
  const commitChainShift = loadCommitChainShift(db);
  const state = currentState(trace, docs);
  const revisions = Object.fromEntries(requestedIds(state, step).map((id) => [id, docs.get(`family/${FAMILY}/todos/${id}`).updated_at]));
  // The server's today is the earliest civil date current anywhere (UTC-12): at noon UTC on day D it is D.
  const now = civilNoon(dayToCivil(trace.epoch, trace.today));
  operationCounter += 1;
  try {
    const result = await commitChainShift("parentodo-dev", UID, step.target,
      { kind: "relativeOffset", offset: { day: step.delta } }, revisions, `replay-${operationCounter}`, shiftMode(step), now);
    return result.ok ? { ok: true } : { ok: false, code: result.reason };
  } catch (error) {
    return { ok: false, code: error.message };
  }
}

function stateDifferences(actual, expected) {
  const ids = [...new Set([...actual, ...expected].map((todo) => todo.id))].sort();
  return ids.flatMap((id) => {
    const a = actual.find((todo) => todo.id === id);
    const e = expected.find((todo) => todo.id === id);
    if (!a || !e) return [id];
    return Object.keys(e).filter((key) => !isDeepStrictEqual(a[key], e[key])).map((key) => `${id}.${key}`);
  });
}

function stepDifferences(trace, docs, step, outcome, before) {
  if (outcome.ok !== (step.expect.ok !== false)) return [`outcome:${outcome.ok ? "accepted" : outcome.code}`];
  if (!outcome.ok) {
    if (step.expect.error && ERROR_CODES[outcome.code] !== step.expect.error) return [`error:${outcome.code}`];
    return stateDifferences(currentState(trace, docs), before);
  }
  return stateDifferences(currentState(trace, docs), step.expect.todos.map(normalizeTraceTodo).sort(byId));
}

function checkStep(trace, docs, step, outcome, before) {
  const label = `${step.action} ${step.target}${step.delta === undefined ? "" : ` delta ${step.delta}`}`;
  if (step.expect.ok === false) {
    assert.equal(outcome.ok, false, `${label}: expected a refusal${step.expect.error ? ` (${step.expect.error})` : ""}, the server accepted it`);
    if (step.expect.error) {
      assert.equal(ERROR_CODES[outcome.code] ?? `unmapped:${outcome.code}`, step.expect.error, `${label}: refusal code`);
    }
    assert.deepEqual(currentState(trace, docs), before, `${label}: a refused step changed the state`);
    return;
  }
  assert.equal(outcome.ok, true, `${label}: the server refused it with ${outcome.code}`);
  assert.deepEqual(currentState(trace, docs), step.expect.todos.map(normalizeTraceTodo).sort(byId), `${label}: state after the step`);
}

async function replay(t, relativeName, trace, knownDifferences = KNOWN_DIFFERENCES) {
  const docs = seedDocs(trace);
  for (const [index, step] of trace.steps.entries()) {
    const key = `${relativeName}#${index}`;
    const before = currentState(trace, docs);
    if (!["ShiftSolo", "ShiftChain"].includes(step.action)) {
      if (!UNSUPPORTED_ALLOWLIST[step.action]) assert.fail(`UNSUPPORTED ${step.action} at ${key}`);
      assert.ok(step.expect.ok !== false, `UNSUPPORTED ${step.action} at ${key}: an allowlisted step must not expect a refusal`);
      t.diagnostic(`${key} ${step.action} not verified on the server (${UNSUPPORTED_ALLOWLIST[step.action]}); expected state adopted`);
      for (const todo of step.expect.todos) docs.set(`family/${FAMILY}/todos/${todo.id}`, todoToServer(trace.epoch, todo));
      continue;
    }
    const outcome = await runShift(trace, docs, step);
    const known = knownDifferences[key];
    if (known) {
      const found = stepDifferences(trace, docs, step, outcome, before);
      assert.notDeepEqual(found, [], `${key} matches the contract now; remove its KNOWN_DIFFERENCES entry (${known.reason})`);
      assert.deepEqual(found, known.differs, `${key} differs from the contract in another way than its KNOWN_DIFFERENCES entry says (${known.reason})`);
      t.diagnostic(`${key} known difference: ${known.reason}; trace stops here`);
      return;
    }
    checkStep(trace, docs, step, outcome, before);
  }
}

function loadTraces() {
  const traces = [];
  for (const dir of TRACE_DIRS) {
    const full = path.join(TRACE_ROOT, dir);
    if (!fs.existsSync(full)) continue;
    for (const name of fs.readdirSync(full).filter((file) => file.endsWith(".json")).sort()) {
      traces.push({ relativeName: `${dir}/${name}`, trace: JSON.parse(fs.readFileSync(path.join(full, name), "utf8")) });
    }
  }
  return traces;
}

const traces = loadTraces();

test("the trace folders hold the seed-node traces and every trace has the contract header", () => {
  assert.ok(traces.filter(({ relativeName }) => /^seed\/seed-node-.*\.json$/.test(relativeName)).length >= 6);
  for (const { relativeName, trace } of traces) {
    assert.equal(trace.version, 1, relativeName);
    assert.equal(trace.model, "FuzzyDateScheduler", relativeName);
    assert.equal(trace.source, relativeName.startsWith("tlc/") ? "tlc" : "seed", relativeName);
    assert.equal(civilNoon(trace.epoch).getUTCDay(), 1, `${relativeName}: epoch must be a Monday`);
    assert.ok(Number.isInteger(trace.today), relativeName);
  }
});

test("no server entry point completes or reverts a Todo, so the Complete and Revert allowlist still holds", () => {
  const source = fs.readFileSync(path.join(__dirname, "..", "index.js"), "utf8");
  const exported = [...source.matchAll(/^\s*exports\.(\w+)\s*=/gm)].map((match) => match[1]);
  assert.ok(exported.includes("commitChainShift"), "functions/index.js exports no commitChainShift; the export pattern is stale");
  for (const name of exported) {
    assert.ok(NOT_COMPLETE_OR_REVERT[name], `functions/index.js exports ${name}, which NOT_COMPLETE_OR_REVERT does not classify. `
      + "Fix: if it completes or reverts a Todo, replay Complete/Revert through it and remove them from UNSUPPORTED_ALLOWLIST; "
      + "otherwise add it with the reason it does neither");
  }
  for (const name of Object.keys(NOT_COMPLETE_OR_REVERT)) {
    assert.ok(exported.includes(name), `NOT_COMPLETE_OR_REVERT names ${name}, which functions/index.js no longer exports. Fix: delete the entry`);
  }
});

test("every allowlist entry points at a trace step that exists", () => {
  const steps = new Set(traces.flatMap(({ relativeName, trace }) => trace.steps.map((_, index) => `${relativeName}#${index}`)));
  for (const [key, entry] of Object.entries(KNOWN_DIFFERENCES)) {
    assert.ok(steps.has(key), `KNOWN_DIFFERENCES ${key} names no trace step`);
    assert.ok(Array.isArray(entry.differs) && entry.differs.length, `KNOWN_DIFFERENCES ${key} must list what differs`);
  }
});

for (const { relativeName, trace } of traces) {
  test(`replay ${relativeName}`, async (t) => replay(t, relativeName, trace));
}

test("a known difference must still differ, and in exactly the way its entry names", async (t) => {
  const name = "seed/seed-node-custom-past-window.json";
  const { trace } = traces.find(({ relativeName }) => relativeName === name);
  const oldContract = structuredClone(trace);
  oldContract.steps[2].expect.todos[0].intent = { kind: "relativeOffset", days: 1 };
  const entry = (differs) => ({ [`${name}#2`]: { reason: "custom solo relative shift", differs } });

  await replay(t, name, oldContract, entry(["c1.intent"]));
  await assert.rejects(replay(t, name, oldContract, entry(["c1.window"])), /differs from the contract in another way/);
  await assert.rejects(replay(t, name, trace, entry(["c1.intent"])), /matches the contract now/);

  const accepts = structuredClone(trace);
  accepts.steps[0].expect = { ok: true, todos: trace.todos };
  const refusal = (differs) => ({ [`${name}#0`]: { reason: "past-window refusal", differs } });
  await replay(t, name, accepts, refusal(["outcome:window_end_before_today"]));
  await assert.rejects(replay(t, name, accepts, refusal(["outcome:target_not_pending"])), /differs from the contract in another way/);
});
