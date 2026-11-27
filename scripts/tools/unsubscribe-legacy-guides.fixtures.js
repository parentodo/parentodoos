"use strict";

// Shared by unsubscribe-legacy-guides.test.js and unsubscribe-legacy-guides-run.test.js.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const {
  MIGRATION_ID, formatReport, guardTarget, main, parseArgs, run,
} = require("./unsubscribe-legacy-guides");
const { ORDER_DIR, cleanEnv } = require("./unsubscribe-legacy-guides-order");

const NOW = new Date("2031-05-06T07:08:09.000Z");
const tempDirs = [];
const tempDir = (prefix) => { const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix)); tempDirs.push(dir); return dir; };
test.after(() => { for (const dir of tempDirs) fs.rmSync(dir, { recursive: true, force: true }); });
const ledgerName = (familyId, subscriptionId, index = 0) =>
  `${createHash("sha256").update(`${familyId}/${subscriptionId}`).digest("hex").slice(0, 24)}__${String(index).padStart(4, "0")}`;
const RANDOM = () => Buffer.from("deadbeef", "hex");
const RUN_ID = "20310506T070809000Z-deadbeef";

// In-memory Firestore with the surface the script uses. readLog holds the path of every document whose content a
// read returned (a select() read returns none), so a test can show that a Custom Todo was never read.
// structuredClone, but a Timestamp-like value (an object with toDate) is kept as it is, as Firestore returns it.
function clone(value) {
  if (value && typeof value.toDate === "function") return value;
  if (value instanceof Date) return new Date(value);
  if (Array.isArray(value)) return value.map(clone);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, clone(item)]));
  return value;
}

function fakeFirestore(seed, { retryOnce = false, failTransactionOn = null } = {}) {
  const store = new Map();
  let version = 0;
  const writeLog = [];
  const readLog = [];
  const put = (docPath, data) => store.set(docPath, { data: clone(data), version: (version += 1) });
  for (const [docPath, data] of Object.entries(seed)) put(docPath, data);
  const snapshot = (docPath, projected = false) => {
    const row = store.get(docPath);
    if (row && !projected) readLog.push(docPath);
    return {
      id: docPath.split("/").pop(), ref: refOf(docPath), exists: Boolean(row),
      data: () => (row ? (projected ? {} : clone(row.data)) : undefined),
      updateTime: row ? { toDate: () => new Date(Date.UTC(2031, 0, 1, 0, 0, row.version)) } : undefined,
    };
  };
  const children = (collectionPath) => [...store.keys()]
    .filter((key) => key.startsWith(`${collectionPath}/`) && !key.slice(collectionPath.length + 1).includes("/"));
  const queryOf = (collectionPath, filter = null, projected = false, limit = null) => ({
    path: collectionPath, filter, isQuery: true,
    where: (field, op, value) => { assert.equal(op, "=="); return queryOf(collectionPath, { field, value }, projected, limit); },
    select: () => queryOf(collectionPath, filter, true, limit),
    limit: (count) => queryOf(collectionPath, filter, projected, count),
    get: async () => ({ docs: queryRows(collectionPath, filter).slice(0, limit ?? Infinity).map((key) => snapshot(key, projected)) }),
    listDocuments: async () => {
      const names = new Set([...store.keys()].filter((key) => key.startsWith(`${collectionPath}/`))
        .map((key) => key.slice(collectionPath.length + 1).split("/")[0]));
      return [...names].sort().map((name) => refOf(`${collectionPath}/${name}`));
    },
    doc: (id) => refOf(`${collectionPath}/${id}`),
  });
  const queryRows = (collectionPath, filter) => children(collectionPath)
    .filter((key) => !filter || store.get(key).data[filter.field] === filter.value).sort();
  function refOf(docPath) {
    return {
      path: docPath, id: docPath.split("/").pop(),
      get: async () => snapshot(docPath),
      set: async (data) => { writeLog.push({ op: "set", path: docPath }); put(docPath, data); },
      create: async (data) => {
        if (store.has(docPath)) throw Object.assign(new Error(`6 ALREADY_EXISTS: ${docPath}`), { code: 6 });
        writeLog.push({ op: "create", path: docPath });
        put(docPath, data);
      },
      update: async (fields) => {
        assert.ok(store.has(docPath), `update of missing ${docPath}`);
        writeLog.push({ op: "update", path: docPath });
        put(docPath, { ...store.get(docPath).data, ...fields });
      },
      collection: (name) => queryOf(`${docPath}/${name}`),
    };
  }
  const db = {
    collection: (name) => queryOf(name),
    doc: refOf,
    runTransaction: async (callback) => {
      let attempts = retryOnce ? 2 : 1;
      for (;;) {
        const buffered = [];
        const transaction = {
          get: async (target) => (target.isQuery ? target.get() : target.get()),
          set: (ref, data) => buffered.push({ op: "set", path: ref.path, data }),
          update: (ref, fields) => buffered.push({ op: "update", path: ref.path, fields }),
          delete: (ref) => buffered.push({ op: "delete", path: ref.path }),
        };
        const result = await callback(transaction);
        attempts -= 1;
        if (attempts > 0) continue;
        if (failTransactionOn && buffered.some((write) => write.path === failTransactionOn)) throw new Error("injected failure");
        for (const write of buffered) {
          writeLog.push({ op: write.op, path: write.path });
          if (write.op === "delete") store.delete(write.path);
          else if (write.op === "set") put(write.path, write.data);
          else put(write.path, { ...store.get(write.path).data, ...write.fields });
        }
        return result;
      }
    },
  };
  const dump = (prefix = "") => Object.fromEntries([...store.entries()].filter(([key]) => key.startsWith(prefix))
    .sort(([a], [b]) => a.localeCompare(b)).map(([key, row]) => [key, row.data]));
  return { db, store, writeLog, readLog, dump };
}

const T0 = new Date("2031-01-01T00:00:00.000Z");
const stage = { operation_id: "op1" };
function seed() {
  return {
    "family/f1": { name: "one" },
    "family/f1/guideSubscriptions/g1__c1": {
      active: true, revision: 2, updated_at: T0, pending_generation: stage, pending_upgrade_to: 3, pending_upgrade_hash: "h",
    },
    "family/f1/guideSubscriptions/g2__c1": { active: true, revision: 1, updated_at: T0, pending_generation: null },
    "family/f1/guideSubscriptions/g3__c1": { active: false, unsubscribed_at: T0, revision: 5, updated_at: T0 },
    "family/f1/lifecycleOperations/op1": { state: "running", lease: { owner: "w" }, updated_at: T0, created_at: T0, kind: "guideUpgrade" },
    "family/f1/todos/g1__c1__a": { subscription_id: "g1__c1", status: null, pending_generation: stage },
    "family/f1/todos/g1__c1__b": { subscription_id: "g1__c1", status: "pending", pending_generation: stage, title: "b" },
    "family/f1/todos/g1__c1__c": { subscription_id: "g1__c1", status: "pending", pending_generation: null, title: "c" },
    // The shape canonicalGuideTodo writes: no pending_generation key, and a staged add with no status key.
    "family/f1/todos/g1__c1__d": { subscription_id: "g1__c1", status: "done", title: "d" },
    "family/f1/todos/g1__c1__e": { subscription_id: "g1__c1", pending_generation: stage },
    "family/f1/todos/g2__c1__x": { subscription_id: "g2__c1", status: "pending", pending_generation: null, title: "x" },
    "family/f1/todos/custom-1": { subscription_id: null, status: "pending", title: "secret custom" },
    "family/f2/guideSubscriptions/g1__c2": { active: true, revision: 0, updated_at: T0 },
    "family/f3/todos/custom-2": { subscription_id: null, status: "pending", title: "secret custom 2" },
  };
}

// Stands in for firebase-admin in main(): records what the opener asked for and hands back the fake db.
function fakeAdmin(db, calls = []) {
  const resolve = (name) => (name === "firebase-admin/app"
    ? { initializeApp: (config, appName) => { calls.push({ initializeApp: config, emulatorEnv: process.env.FIRESTORE_EMULATOR_HOST ?? null, appName: typeof appName }); return { app: true }; } }
    : { getFirestore: (...args) => { calls.push({ getFirestore: args.slice(1) }); return db; } });
  return { resolve, calls };
}

const optionsFor = (...argv) => parseArgs(argv);
const DEV_ENV = {};
async function runWith(fake, argv, extra = {}) {
  const withProject = argv.includes("--project") ? argv : [...argv, "--project", "parentodo-4e4c6"];
  return run(parseArgs(withProject), { db: fake.db, now: NOW, random: RANDOM, env: DEV_ENV, ...extra });
}
const DRY_COUNTS = {
  families: 3, subscriptions: 4, alreadyUnsubscribed: 1, unsubscribed: 3,
  stagedTodosDeleted: 2, todosReleased: 1, operationsSuperseded: 1, errors: 0,
};

// A bare "origin" with a dev/build branch, a clone that publishes to it (the owner's merge) and the lane clone the
// script reads from. source points the order reader at the lane clone; urlPattern accepts the local path.
function originRepo() {
  const dir = tempDir("origin-");
  const bare = path.join(dir, "origin.git");
  const owner = path.join(dir, "owner");
  const lane = path.join(dir, "lane");
  const git = (cwd, ...args) => execFileSync("/usr/bin/git", ["-c", "user.email=t@t", "-c", "user.name=t", "-c", "core.hooksPath=/dev/null", ...args], { cwd, stdio: "ignore", env: cleanEnv(process.env) });
  git(dir, "init", "-q", "--bare", bare);
  git(dir, "init", "-q", "-b", "dev/build", owner);
  fs.writeFileSync(path.join(owner, "README"), "x\n");
  git(owner, "add", "README");
  git(owner, "commit", "-q", "-m", "init");
  git(owner, "remote", "add", "origin", bare);
  git(owner, "push", "-q", "origin", "dev/build");
  git(dir, "clone", "-q", "--no-local", "-b", "dev/build", bare, lane);
  const place = (repo, id, body) => {
    const file = path.join(repo, ORDER_DIR, `${id}.txt`);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, body);
  };
  return {
    source: { repoDir: lane, remote: "origin", branch: "dev/build", urlPattern: /.*/ },
    lane,
    publish: (id, body) => { place(owner, id, body); git(owner, "add", "."); git(owner, "commit", "-q", "-m", id); git(owner, "push", "-q", "origin", "dev/build"); },
    localCommit: (id, body) => { place(lane, id, body); git(lane, "add", "."); git(lane, "commit", "-q", "-m", id); },
    worktreeOnly: (id, body) => place(lane, id, body),
    git,
    owner,
    bare,
  };
}

const refused = (guard) => guard.refusals.length > 0;
const P = ["--project", "parentodo-4e4c6"];
const orderBody = (id, database, mode, { expires = "2031-05-08T00:00:00Z", project = "parentodo-4e4c6", extra = "" } = {}) =>
  `owner order\nid=${id}\nproject=${project}\ndatabase=${database}\nmode=${mode}\nexpires=${expires}\n${extra}`;

module.exports = {
  MIGRATION_ID, ORDER_DIR, formatReport, guardTarget, main, parseArgs, run, NOW, tempDirs, tempDir, ledgerName, RANDOM, RUN_ID, fakeFirestore,
  fakeAdmin, T0, stage, seed, optionsFor, DEV_ENV, runWith, DRY_COUNTS, originRepo, refused, P, orderBody,
};
