// Shared by formal-trace-replay.test.js (the TLC and seed traces) and formal-state-graph-replay.test.js (every edge
// of the core pass): the real server shift path, commitChainShift (src/chain-shift.js), with Firestore replaced by an
// in-memory stand-in injected through adapter-core.dbFor, and the conversions between the trace contract and the
// server's Todo documents. Only that I/O seam is replaced.
const assert = require("node:assert/strict");
const { isDeepStrictEqual } = require("node:util");

const adapterCore = require("../src/adapter-core");
const { civilNoon, isoDateString } = require("../src/lifecycle-dates");

// Actions the server cannot drive, each with the reason. Any other action the adapter does not know fails the
// replay with "UNSUPPORTED <action>". An allowlisted step is not verified here: the replay takes the trace's
// expected state as the new state, and says so in the test output.
const UNSUPPORTED_ALLOWLIST = {
  Complete: "the server has no complete path: status and occurred_on are a client Firestore write checked by "
    + "firestore.rules (lane SR replays it through the Swift transition factory)",
  Revert: "the server has no revert path: the write is the client's, as for Complete",
};
// An allowlisted step the contract refuses (Complete with an occurred_on after today, Q-06) is not verified either:
// the replay keeps the state unchanged, as the contract says, and says so in the test output.

// Real server error codes -> the trace's error names.
const ERROR_CODES = {
  window_end_before_today: "past_window",
  invalid_chain_intent: "invalid_chain_intent",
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

// The real chain-shift module, with only the Firestore handle replaced. chain-shift.js reads dbFor when it loads, so
// a dispatcher to the current stand-in is installed first and the module is loaded once, fresh; runShift then points
// the dispatcher at each step's in-memory Firestore.
let currentDb = null;
let loadedCommitChainShift = null;
function commitChainShiftOn(db) {
  currentDb = db;
  if (loadedCommitChainShift) return loadedCommitChainShift;
  const original = adapterCore.dbFor;
  const modulePath = require.resolve("../src/chain-shift");
  delete require.cache[modulePath];
  adapterCore.dbFor = () => currentDb;
  try {
    loadedCommitChainShift = require("../src/chain-shift").commitChainShift;
  } finally {
    adapterCore.dbFor = original;
    delete require.cache[modulePath];
  }
  return loadedCommitChainShift;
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
// the target, then the pending Guide rows of its subscription and subject after it; the target alone for a custom
// Todo. The target is sent whatever its status, so a done target reaches the server's status check. Which rows the
// server then moves is what the replay compares.
function requestedIds(state, step) {
  const target = state.find((todo) => todo.id === step.target);
  if (!target) throw new Error(`trace step targets unknown todo ${step.target}`);
  if (step.action === "ShiftSolo" || target.kind === "custom") return [target.id];
  const order = [...state].sort((a, b) => a.window.start - b.window.start || a.sortOrder - b.sortOrder || byId(a, b));
  return order.slice(order.indexOf(target))
    .filter((todo) => todo === target || (todo.status === "pending" && todo.kind === "guide"
      && todo.subscription === target.subscription && todo.subject === target.subject))
    .map((todo) => todo.id);
}

function shiftMode(step) {
  if (step.action === "ShiftChain") return "chain";
  if (step.mode === "relative") return "soloRelative";
  if (step.mode === "pinned") return "soloPinned";
  throw new Error(`ShiftSolo step has unknown mode ${step.mode}`);
}

// A pinned chain step (Q-05) asks for the target's window moved by delta as an explicit pinned window.
function chainIntent(trace, state, step) {
  if (step.action === "ShiftChain" && step.mode === "pinned") {
    const target = state.find((todo) => todo.id === step.target);
    return { kind: "pinned", window_start: dayToCivil(trace.epoch, target.window.start + step.delta),
      window_end: dayToCivil(trace.epoch, target.window.end + step.delta) };
  }
  return { kind: "relativeOffset", offset: { day: step.delta } };
}

let operationCounter = 0;

async function runShift(trace, docs, step) {
  const commitChainShift = commitChainShiftOn(memoryDb(docs));
  const state = currentState(trace, docs);
  const revisions = Object.fromEntries(requestedIds(state, step).map((id) => [id, docs.get(`family/${FAMILY}/todos/${id}`).updated_at]));
  // The server's clock is the trace's serverToday (default: today) at noon UTC, where the UTC date and the earliest
  // civil date current anywhere (UTC-12) are both that day. The trace's today is the client's civil today, which the
  // contract checks the floor with (Q-03); the server has no request field for it yet, so the replay cannot send it.
  const now = civilNoon(dayToCivil(trace.epoch, trace.serverToday ?? trace.today));
  operationCounter += 1;
  try {
    const result = await commitChainShift("parentodo-dev", UID, step.target, chainIntent(trace, state, step), revisions,
      `replay-${operationCounter}`, shiftMode(step), now);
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


module.exports = {
  FAMILY,
  UNSUPPORTED_ALLOWLIST,
  ERROR_CODES,
  SUBJECT,
  dayToCivil,
  civilToDay,
  normalizeTraceTodo,
  todoToServer,
  byId,
  seedDocs,
  currentState,
  runShift,
  stateDifferences,
  stepDifferences,
};
