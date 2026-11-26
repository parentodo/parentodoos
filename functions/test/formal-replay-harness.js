// Shared by formal-trace-replay.test.js (the TLC and seed traces) and formal-state-graph-replay.test.js (every edge
// of the core pass): the real server shift path, commitChainShift (src/chain-shift.js), with Firestore replaced by an
// in-memory stand-in injected through adapter-core.dbFor, and the conversions between the trace contract and the
// server's Todo documents. Only that I/O seam is replaced.
const assert = require("node:assert/strict");
const path = require("node:path");
const { isDeepStrictEqual } = require("node:util");
const { FieldValue, Timestamp } = require("firebase-admin/firestore");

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
  invalid_client_time_zone: "today_out_of_range",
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

// In-memory Firestore shared by every formal replay (the shift replays here, the M-ANCHOR and M-GUIDE graph
// replays): the real server modules run on it through adapter-core.dbFor (realModulesOn below). It implements the
// calls those modules make and no others, so a replay never runs on a guess at Firestore's behaviour:
// - refs: db.collection/doc/collectionGroup, ref.parent, ref.get/set/update/create/delete, db.getAll, db.batch;
// - queries: chained where with ==, <, <=, >, >=, in; orderBy (a field or "__name__", asc or desc); startAt and
//   startAfter with field values or a document snapshot; limit; get;
// - writes: set (with { merge: true } as a deep map merge), update (dotted field paths; a missing document fails
//   NOT_FOUND), create (an existing document fails ALREADY_EXISTS), delete; Date values are stored as Timestamps;
// - per-document createTime and updateTime, and the { lastUpdateTime } precondition of update and delete
//   (FAILED_PRECONDITION when it differs);
// - transactions: writes apply atomically when the callback resolves, as a Firestore commit does, and a read after a
//   write in one transaction throws, as the Admin SDK does.
// Anything else (another operator, offset, endAt, a FieldValue sentinel, a merge with mergeFields, ...) throws
// "memoryDb: unsupported ...", so a replay that reaches it fails instead of passing on an invented answer.
const UNSUPPORTED = (what) => { throw new Error(`memoryDb: unsupported ${what}`); };
const FIRESTORE_CODES = { NOT_FOUND: 5, ALREADY_EXISTS: 6, FAILED_PRECONDITION: 9 };
function firestoreError(name, message) {
  const error = new Error(`${FIRESTORE_CODES[name]} ${name}: ${message}`);
  error.code = FIRESTORE_CODES[name];
  return error;
}

// Stored values are what Firestore keeps: a Date becomes a Timestamp, maps and arrays are copied, Timestamps
// (immutable) are shared. A FieldValue sentinel has no stand-in here.
function storedValue(value) {
  if (value instanceof Date) return Timestamp.fromDate(value);
  if (value instanceof Timestamp) return value;
  if (value instanceof FieldValue) return UNSUPPORTED(`FieldValue sentinel ${value.constructor.name || "FieldValue"}`);
  if (Array.isArray(value)) return value.map(storedValue);
  if (value && typeof value === "object") {
    if (value.path && typeof value.collection === "function") return UNSUPPORTED("DocumentReference as a field value");
    if (Object.getPrototypeOf(value) !== Object.prototype && Object.getPrototypeOf(value) !== null) {
      return UNSUPPORTED(`field value of class ${value.constructor?.name}`);
    }
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, storedValue(item)]));
  }
  return value;
}
function copyStored(value) {
  if (value === null || typeof value !== "object" || value instanceof Timestamp) return value;
  if (Array.isArray(value)) return value.map(copyStored);
  const out = {};
  for (const key in value) out[key] = copyStored(value[key]);
  return out;
}

const isMap = (value) => value != null && typeof value === "object" && !Array.isArray(value) && !(value instanceof Timestamp);
function mergeMaps(target, source) {
  const out = { ...target };
  for (const [key, value] of Object.entries(source)) out[key] = isMap(value) && isMap(out[key]) ? mergeMaps(out[key], value) : value;
  return out;
}
function setFieldPath(data, fieldPath, value) {
  const keys = fieldPath.split(".");
  const out = { ...data };
  let node = out;
  for (const key of keys.slice(0, -1)) {
    node[key] = isMap(node[key]) ? { ...node[key] } : {};
    node = node[key];
  }
  node[keys.at(-1)] = value;
  return out;
}
const fieldOf = (data, fieldPath) => fieldPath.split(".").reduce((node, key) => (isMap(node) && key in node ? node[key] : undefined), data);

// Firestore's cross-type order (null, boolean, number, timestamp, string, reference, array, map); a range filter
// only matches values of the filter value's type.
function typeRank(value) {
  if (value === null) return 0;
  if (typeof value === "boolean") return 1;
  if (typeof value === "number") return 2;
  if (value instanceof Timestamp) return 3;
  if (typeof value === "string") return 4;
  if (value && value.memoryDbPath) return 5;
  if (Array.isArray(value)) return 6;
  if (isMap(value)) return 7;
  return UNSUPPORTED(`comparison of value ${String(value)}`);
}
function compareValues(a, b) {
  const rank = typeRank(a) - typeRank(b);
  if (rank) return Math.sign(rank);
  if (a === null) return 0;
  if (a instanceof Timestamp) return Math.sign(a.seconds - b.seconds) || Math.sign(a.nanoseconds - b.nanoseconds);
  if (a.memoryDbPath) return comparePaths(a.memoryDbPath, b.memoryDbPath);
  if (Array.isArray(a)) {
    for (let index = 0; index < Math.min(a.length, b.length); index += 1) {
      const order = compareValues(a[index], b[index]);
      if (order) return order;
    }
    return Math.sign(a.length - b.length);
  }
  if (isMap(a)) return UNSUPPORTED("ordering by a map value");
  return a < b ? -1 : a > b ? 1 : 0;
}
function equalValues(a, b) {
  if (typeRank(a) !== typeRank(b)) return false;
  if (Array.isArray(a)) return a.length === b.length && a.every((item, index) => equalValues(item, b[index]));
  if (isMap(a)) {
    return isDeepStrictEqual(Object.keys(a).sort(), Object.keys(b).sort()) && Object.keys(a).every((key) => equalValues(a[key], b[key]));
  }
  return compareValues(a, b) === 0;
}
// Document names order segment by segment.
function comparePaths(a, b) {
  const left = a.split("/"); const right = b.split("/");
  for (let index = 0; index < Math.min(left.length, right.length); index += 1) {
    if (left[index] !== right[index]) return left[index] < right[index] ? -1 : 1;
  }
  return Math.sign(left.length - right.length);
}

const FILTERS = {
  "==": (value, operand) => equalValues(value, operand),
  "<": (value, operand) => typeRank(value) === typeRank(operand) && compareValues(value, operand) < 0,
  "<=": (value, operand) => typeRank(value) === typeRank(operand) && compareValues(value, operand) <= 0,
  ">": (value, operand) => typeRank(value) === typeRank(operand) && compareValues(value, operand) > 0,
  ">=": (value, operand) => typeRank(value) === typeRank(operand) && compareValues(value, operand) >= 0,
  in: (value, operand) => operand.some((item) => equalValues(value, item)),
};
const RANGE_OPS = new Set(["<", "<=", ">", ">="]);

// Documents live in the caller's Map (path -> data), so a replay can seed and read it directly; their times live in
// a side table per Map, so they survive the stand-ins a replay makes over the same Map. Times are logical: one
// strictly increasing Timestamp per commit. The classes below hold no per-call closures: the shift replay builds a
// stand-in per edge, millions of times.
const documentTimes = new WeakMap();

class MemoryDocumentSnapshot {
  constructor(db, docPath, data) {
    this.memoryDb = db;
    this.ref = db.doc(docPath);
    this.id = this.ref.id;
    this.exists = data !== undefined;
    this.stored = data;
    this.times = this.exists ? db.timesOf(docPath) : null;
  }
  data() { return this.exists ? copyStored(this.stored) : undefined; }
  get(fieldPath) { return this.exists ? copyStored(fieldOf(this.stored, fieldPath)) : undefined; }
  get createTime() { return this.times?.createTime; }
  get updateTime() { return this.times?.updateTime; }
}

function derivedQuery(query, changes) {
  return new MemoryQuery(query.memoryDb, { ...query.memoryDbQuery, ...changes });
}

class MemoryQuery {
  constructor(db, base) {
    this.memoryDb = db;
    this.memoryDbQuery = base;
  }
  where(field, op, value) {
    if (typeof field !== "string") UNSUPPORTED("where() with a Filter or FieldPath object");
    if (!FILTERS[op]) UNSUPPORTED(`where operator "${op}" (supported: ${Object.keys(FILTERS).join(", ")})`);
    if (op === "in" && (!Array.isArray(value) || value.length === 0 || value.length > 30)) UNSUPPORTED("\"in\" without a 1-30 item array");
    if (field === "__name__") UNSUPPORTED("where on __name__");
    return derivedQuery(this, { filters: [...this.memoryDbQuery.filters, { field, op, value: storedValue(value) }] });
  }
  orderBy(field, direction = "asc") {
    if (typeof field !== "string") UNSUPPORTED("orderBy() with a FieldPath object");
    if (!["asc", "desc"].includes(direction)) UNSUPPORTED(`orderBy direction ${direction}`);
    if (this.memoryDbQuery.cursor) UNSUPPORTED("orderBy after startAt/startAfter");
    return derivedQuery(this, { orders: [...this.memoryDbQuery.orders, { field, direction }] });
  }
  limit(count) {
    if (!Number.isInteger(count) || count < 0) UNSUPPORTED(`limit(${count})`);
    return derivedQuery(this, { limit: count });
  }
  startAt(...values) { return derivedQuery(this, { cursor: { values, inclusive: true } }); }
  startAfter(...values) { return derivedQuery(this, { cursor: { values, inclusive: false } }); }
  endAt() { return UNSUPPORTED("endAt"); }
  endBefore() { return UNSUPPORTED("endBefore"); }
  limitToLast() { return UNSUPPORTED("limitToLast"); }
  offset() { return UNSUPPORTED("offset"); }
  select() { return UNSUPPORTED("select"); }
  count() { return UNSUPPORTED("count"); }
  onSnapshot() { return UNSUPPORTED("onSnapshot"); }
  async get() { return this.memoryDb.runQuery(this.memoryDbQuery); }
}

class MemoryCollectionReference extends MemoryQuery {
  constructor(db, collPath) {
    super(db, { collPath, group: null, filters: [], orders: [], cursor: null, limit: null });
    this.path = collPath;
    this.id = collPath.slice(collPath.lastIndexOf("/") + 1);
  }
  get parent() {
    const cut = this.path.lastIndexOf("/");
    return cut < 0 ? null : this.memoryDb.doc(this.path.slice(0, cut));
  }
  doc(id) { return id == null ? UNSUPPORTED("doc() without an id") : this.memoryDb.doc(`${this.path}/${id}`); }
  add() { return UNSUPPORTED("add() (auto ids)"); }
  listDocuments() { return UNSUPPORTED("listDocuments"); }
}

class MemoryDocumentReference {
  constructor(db, docPath) {
    const segments = docPath.split("/");
    if (segments.length % 2 !== 0 || segments.some((segment) => !segment)) UNSUPPORTED(`document path ${docPath}`);
    this.memoryDb = db;
    this.memoryDbRef = true;
    this.path = docPath;
    this.id = segments.at(-1);
  }
  get parent() { return this.memoryDb.collection(this.path.slice(0, this.path.lastIndexOf("/"))); }
  collection(name) { return this.memoryDb.collection(`${this.path}/${name}`); }
  isEqual(other) { return other?.path === this.path; }
  async get() { return this.memoryDb.read(this); }
  async create(data) { return this.memoryDb.writeOne("create", this, data); }
  async set(data, options) { return this.memoryDb.writeOne("set", this, data, options); }
  async update(data, options) { return this.memoryDb.writeOne("update", this, data, options); }
  async delete(options) { return this.memoryDb.writeOne("delete", this, options); }
}

// One staged write: [kind, path, data, options].
function stagedWrite(kind, ref, data, options) {
  if (!ref?.memoryDbRef) UNSUPPORTED(`${kind} on something that is not a DocumentReference`);
  if (kind === "update" && (data == null || typeof data !== "object")) UNSUPPORTED("update() with field/value arguments");
  if (kind === "delete") return [kind, ref.path, undefined, writeOptions(kind, data)];
  return [kind, ref.path, data, writeOptions(kind, options)];
}
function writeOptions(kind, options) {
  if (options == null) return {};
  const allowed = kind === "set" ? ["merge"] : kind === "update" || kind === "delete" ? ["lastUpdateTime"] : [];
  const unknown = Object.keys(options).filter((key) => !allowed.includes(key));
  if (unknown.length) UNSUPPORTED(`${kind} option ${unknown.join(", ")}`);
  if (kind === "set" && options.merge != null && typeof options.merge !== "boolean") UNSUPPORTED("set merge that is not a boolean");
  return options;
}

class MemoryWriteBatch {
  constructor(db) { this.memoryDb = db; this.writes = []; }
  create(ref, data) { this.writes.push(stagedWrite("create", ref, data)); return this; }
  set(ref, data, options) { this.writes.push(stagedWrite("set", ref, data, options)); return this; }
  update(ref, data, options) { this.writes.push(stagedWrite("update", ref, data, options)); return this; }
  delete(ref, options) { this.writes.push(stagedWrite("delete", ref, options)); return this; }
  async commit() { this.memoryDb.commit(this.writes); }
}

class MemoryTransaction extends MemoryWriteBatch {
  readGuard() {
    if (this.writes.length) {
      throw new Error("memoryDb: read after write in one transaction (Firestore transactions require all reads to be executed before all writes)");
    }
  }
  async get(target) { this.readGuard(); return this.memoryDb.read(target); }
  async getAll(...refs) { this.readGuard(); return refs.map((ref) => this.memoryDb.read(ref)); }
}

const querySnapshot = (snaps) => ({ docs: snaps, size: snaps.length, empty: snaps.length === 0, forEach: (fn) => snaps.forEach(fn) });

class MemoryFirestore {
  constructor(docs) {
    if (!documentTimes.has(docs)) documentTimes.set(docs, { clock: 0, times: new Map() });
    this.docs = docs;
    this.meta = documentTimes.get(docs);
    this.docRefs = new Map();
  }
  timesOf(docPath) {
    const { meta } = this;
    if (!meta.times.has(docPath) && this.docs.has(docPath)) {
      meta.clock += 1;
      meta.times.set(docPath, { createTime: Timestamp.fromMillis(meta.clock), updateTime: Timestamp.fromMillis(meta.clock) });
    }
    return meta.times.get(docPath);
  }
  collection(collPath) { return new MemoryCollectionReference(this, collPath); }
  doc(docPath) {
    let ref = this.docRefs.get(docPath);
    if (!ref) {
      ref = new MemoryDocumentReference(this, docPath);
      this.docRefs.set(docPath, ref);
    }
    return ref;
  }
  collectionGroup(name) { return new MemoryQuery(this, { collPath: null, group: name, filters: [], orders: [], cursor: null, limit: null }); }
  async getAll(...refs) { return refs.map((ref) => this.read(ref)); }
  batch() { return new MemoryWriteBatch(this); }
  async runTransaction(callback) {
    const transaction = new MemoryTransaction(this);
    const result = await callback(transaction);
    this.commit(transaction.writes);
    return result;
  }
  bulkWriter() { return UNSUPPORTED("bulkWriter"); }
  recursiveDelete() { return UNSUPPORTED("recursiveDelete"); }

  async writeOne(kind, ref, data, options) {
    this.commit([stagedWrite(kind, ref, data, options)]);
    return { writeTime: this.timesOf(ref.path)?.updateTime };
  }

  read(target) {
    if (target?.memoryDbRef) return new MemoryDocumentSnapshot(this, target.path, this.docs.get(target.path));
    if (target?.memoryDbQuery) return this.runQuery(target.memoryDbQuery);
    return UNSUPPORTED("read of something that is neither a DocumentReference nor a Query");
  }

  runQuery(base) {
    const { docs } = this;
    const depth = base.group ? null : base.collPath.split("/").length + 1;
    const orders = effectiveOrders(base);
    const sortKey = (snap, field) => (field === "__name__" ? { memoryDbPath: snap.ref.path } : fieldOf(snap.stored, field));
    let matches = [];
    for (const [key, data] of docs) {
      const segments = key.split("/");
      if (base.group ? segments.length % 2 !== 0 || segments.at(-2) !== base.group
        : segments.length !== depth || !key.startsWith(`${base.collPath}/`)) continue;
      if (!base.filters.every((filter) => {
        const value = fieldOf(data, filter.field);
        return value !== undefined && FILTERS[filter.op](value, filter.value);
      })) continue;
      if (!orders.every((order) => order.field === "__name__" || fieldOf(data, order.field) !== undefined)) continue;
      matches.push(new MemoryDocumentSnapshot(this, key, data));
    }
    const compare = (a, b) => {
      for (const order of orders) {
        const result = compareValues(sortKey(a, order.field), sortKey(b, order.field));
        if (result) return order.direction === "desc" ? -result : result;
      }
      return 0;
    };
    matches.sort(compare);
    if (base.cursor) {
      const keys = cursorKeys(base, orders);
      const position = (snap) => {
        for (let index = 0; index < keys.length; index += 1) {
          const result = compareValues(sortKey(snap, orders[index].field), keys[index]);
          if (result) return orders[index].direction === "desc" ? -result : result;
        }
        return 0;
      };
      matches = matches.filter((snap) => (base.cursor.inclusive ? position(snap) >= 0 : position(snap) > 0));
    }
    if (base.limit != null) matches = matches.slice(0, base.limit);
    return querySnapshot(matches);
  }

  // Applies the writes in order to a staged view, then commits them all with one new updateTime, or none when one
  // fails (a create of an existing document, an update of a missing one, a failed lastUpdateTime precondition).
  commit(writes) {
    const { docs, meta } = this;
    const staged = new Map();
    const current = (docPath) => (staged.has(docPath) ? staged.get(docPath) : docs.get(docPath));
    for (const [kind, docPath, data, options = {}] of writes) {
      const before = current(docPath);
      if (options.lastUpdateTime) {
        if (!(options.lastUpdateTime instanceof Timestamp)) UNSUPPORTED("lastUpdateTime that is not a Timestamp");
        const updateTime = staged.has(docPath) ? null : this.timesOf(docPath)?.updateTime;
        if (!updateTime || !updateTime.isEqual(options.lastUpdateTime)) {
          throw firestoreError("FAILED_PRECONDITION", `${docPath} was updated after lastUpdateTime`);
        }
      }
      if (kind === "create") {
        if (before !== undefined) throw firestoreError("ALREADY_EXISTS", `${docPath} already exists`);
        staged.set(docPath, storedValue(data));
      } else if (kind === "set") {
        staged.set(docPath, options.merge ? mergeMaps(before ?? {}, storedValue(data)) : storedValue(data));
      } else if (kind === "update") {
        if (before === undefined) throw firestoreError("NOT_FOUND", `no document to update: ${docPath}`);
        let next = before;
        for (const fieldPath of Object.keys(data)) next = setFieldPath(next, fieldPath, storedValue(data[fieldPath]));
        staged.set(docPath, next);
      } else {
        staged.set(docPath, undefined);
      }
    }
    if (!staged.size) return;
    meta.clock += 1;
    const time = Timestamp.fromMillis(meta.clock);
    for (const [docPath, data] of staged) {
      if (data === undefined) {
        docs.delete(docPath);
        meta.times.delete(docPath);
      } else {
        const createTime = docs.has(docPath) ? this.timesOf(docPath).createTime : time;
        docs.set(docPath, data);
        meta.times.set(docPath, { createTime, updateTime: time });
      }
    }
  }
}

function effectiveOrders(base) {
  const ranges = [...new Set(base.filters.filter((filter) => RANGE_OPS.has(filter.op)).map((filter) => filter.field))];
  if (ranges.length > 1) UNSUPPORTED(`range filters on several fields (${ranges.join(", ")})`);
  if (ranges.length && base.orders.length && base.orders[0].field !== ranges[0]) {
    UNSUPPORTED(`a range filter on ${ranges[0]} with a first orderBy on ${base.orders[0].field}`);
  }
  const orders = base.orders.length ? [...base.orders] : ranges.map((field) => ({ field, direction: "asc" }));
  if (!orders.some((order) => order.field === "__name__")) {
    orders.push({ field: "__name__", direction: orders.at(-1)?.direction ?? "asc" });
  }
  return orders;
}

function cursorKeys(base, orders) {
  const { values } = base.cursor;
  if (values.length === 1 && values[0] instanceof MemoryDocumentSnapshot) {
    const snap = values[0];
    if (!snap.exists) UNSUPPORTED("a cursor snapshot of a missing document");
    return orders.map((order) => (order.field === "__name__" ? { memoryDbPath: snap.ref.path } : fieldOf(snap.stored, order.field)));
  }
  if (values.length > orders.length) UNSUPPORTED(`${values.length} cursor values for ${orders.length} orderings`);
  return values.map((value, index) => {
    if (orders[index].field !== "__name__") return storedValue(value);
    if (value?.memoryDbRef) return { memoryDbPath: value.path };
    if (typeof value !== "string" || base.group || value.includes("/")) {
      UNSUPPORTED("a __name__ cursor other than a document id (collection query) or a DocumentReference");
    }
    return { memoryDbPath: `${base.collPath}/${value}` };
  });
}

const memoryDb = (docs) => new MemoryFirestore(docs);

// The real server modules, with only the Firestore handle replaced. Modules bind dbFor when they load
// (chain-shift.js, anchor-recalculation.js:20-23, anchor-recalculation-writes.js:19-23, lifecycle-operations-store.js,
// members.js), so each set is loaded once into its own module graph: every src module but adapter-core is loaded
// fresh with adapter-core.dbFor pointing at a dispatcher, and the require cache is then put back as it was, so other
// tests keep the untouched modules. realModulesOn(db, ...) points the dispatcher at db. options.anchorRecalcPageSize
// replaces ANCHOR_RECALC_PAGE_SIZE in that graph (so a small family crosses page boundaries).
let currentDb = null;
const loadedGraphs = new Map();
const SRC_DIR = path.join(__dirname, "..", "src") + path.sep;
function realModulesOn(db, names, options = {}) {
  currentDb = db;
  const key = JSON.stringify([names, options]);
  if (loadedGraphs.has(key)) return loadedGraphs.get(key);
  const adapterPath = require.resolve("../src/adapter-core");
  const saved = Object.keys(require.cache).filter((file) => file.startsWith(SRC_DIR) && file !== adapterPath)
    .map((file) => [file, require.cache[file]]);
  for (const [file] of saved) delete require.cache[file];
  const original = adapterCore.dbFor;
  adapterCore.dbFor = () => currentDb;
  let modules;
  try {
    if (options.anchorRecalcPageSize != null) require("../src/anchor-recalc-config").ANCHOR_RECALC_PAGE_SIZE = options.anchorRecalcPageSize;
    modules = Object.fromEntries(names.map((name) => [name, require(`../src/${name}`)]));
  } finally {
    adapterCore.dbFor = original;
    for (const file of Object.keys(require.cache)) if (file.startsWith(SRC_DIR) && file !== adapterPath) delete require.cache[file];
    for (const [file, entry] of saved) require.cache[file] = entry;
  }
  loadedGraphs.set(key, modules);
  return modules;
}

function commitChainShiftOn(db) {
  return realModulesOn(db, ["chain-shift"])["chain-shift"].commitChainShift;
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

// The trace's serverToday (default: today) is the server's UTC date and its today is the client's civil today. The
// server derives that day from the request's time zone at evaluation (Q-03), so the replay picks a clock on the UTC
// date and a zone whose civil date there is the trace's today: noon UTC in UTC (same day), noon UTC in
// Pacific/Kiritimati (UTC+14, 02:00 the next day), and 06:00 UTC in Etc/GMT+12 (UTC-12, 18:00 the day before). No zone
// is two days from the UTC date, so the model's today_out_of_range is a request whose day the server cannot read: the
// replay sends a zone that is no IANA id, which the server refuses at the same point (before any Todo read, after
// the chain intent) with nothing written.
const ZONE_FOR_OFFSET = { [-1]: ["T06:00:00.000Z", "Etc/GMT+12"], 0: ["T12:00:00.000Z", "UTC"], 1: ["T12:00:00.000Z", "Pacific/Kiritimati"] };
function clockFor(trace) {
  const serverDay = dayToCivil(trace.epoch, trace.serverToday ?? trace.today);
  const [time, timeZone] = ZONE_FOR_OFFSET[trace.today - (trace.serverToday ?? trace.today)] ?? ["T12:00:00.000Z", "Not/AZone"];
  return { now: new Date(serverDay + time), timeZone };
}

async function runShift(trace, docs, step) {
  const commitChainShift = commitChainShiftOn(memoryDb(docs));
  const state = currentState(trace, docs);
  const revisions = Object.fromEntries(requestedIds(state, step).map((id) => [id, docs.get(`family/${FAMILY}/todos/${id}`).updated_at]));
  const { now, timeZone } = clockFor(trace);
  operationCounter += 1;
  try {
    const result = await commitChainShift("parentodo-dev", UID, step.target, chainIntent(trace, state, step), revisions,
      `replay-${operationCounter}`, shiftMode(step), now, timeZone);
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
  memoryDb,
  realModulesOn,
  FAMILY,
  UID,
  memoryDb,
  commitChainShiftOn,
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
