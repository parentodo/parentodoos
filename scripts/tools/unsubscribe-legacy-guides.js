#!/usr/bin/env node
"use strict";

// Unsubscribes every legacy Guide subscription (docs/policies/operations/legacy-guide-unsubscribe.md).
// Dry run by default. The write list per subscription comes from the planner that unsubscribeGuide uses.
//
//   node scripts/tools/unsubscribe-legacy-guides.js --project ID [--dry-run | --apply | --verify RUN_ID]
//        [--database NAME] [--emulator[=HOST:PORT]] [--owner-order ID]
//        [--snapshot-out FILE] [--snapshot FILE] [--family ID ...]
//
// Only main() creates a Firestore client, and only after guardTarget passes; the opener and the mode functions are
// not exported. run() works on an injected db: a reviewer once called run() in-process without one and it reached
// production. Owner orders: unsubscribe-legacy-guides-order.js. firebase-admin is resolved from
// functions/ only then, so the pure parts load at the repo root. --snapshot-out and --snapshot list Todo paths with updateTime through an empty projection (.select()):
// no Custom Todo content is fetched.

const fs = require("node:fs");
const path = require("node:path");
const { createHash, randomBytes } = require("node:crypto");
const { planGuideUnsubscribe, pendingOperationId, isUnsubscribed } = require("../../functions/src/guide-unsubscribe-plan");
const { ORDER_SOURCE, checkOrder, readOrderFromOrigin } = require("./unsubscribe-legacy-guides-order");

const SCRIPT_VERSION = "1";
const MIGRATION_ID = "guide-park-unsubscribe";
const DEFAULT_DATABASE = "parentodo-dev";
const DEV_PROJECT = "parentodo-4e4c6";
const DEFAULT_EMULATOR = "127.0.0.1:8080";
const MAX_LEDGER_ENTRIES = 200;
const FUNCTIONS_DIR = path.resolve(__dirname, "../../functions");
const COUNT_KEYS = [
  "families", "subscriptions", "alreadyUnsubscribed", "unsubscribed",
  "stagedTodosDeleted", "todosReleased", "operationsSuperseded", "errors",
];
const USAGE = `usage: node scripts/tools/unsubscribe-legacy-guides.js --project ID [--dry-run | --apply | --verify RUN_ID]
  [--database NAME] [--emulator[=HOST:PORT]] [--owner-order ID (scripts/tools/owner-orders/ID.txt on origin/dev/build)]
  [--snapshot-out FILE (dry run)] [--snapshot FILE (verify)] [--family ID, repeatable: only these families]`;

function parseArgs(argv = []) {
  const options = {
    mode: "dry-run", help: false, project: null, database: DEFAULT_DATABASE, emulator: null,
    ownerOrder: null, snapshotOut: null, snapshot: null, runId: null, families: [],
  };
  const value = (flag, index) => {
    const next = argv[index + 1];
    if (next === undefined || next.startsWith("--")) throw new Error(`${flag} requires a value`);
    return next;
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--apply") options.mode = "apply";
    else if (arg === "--dry-run") options.mode = "dry-run";
    else if (arg === "--verify") { options.mode = "verify"; options.runId = value(arg, index); index += 1; }
    else if (arg === "--help" || arg === "-h") options.help = true;
    else if (arg === "--emulator") options.emulator = DEFAULT_EMULATOR;
    else if (arg.startsWith("--emulator=")) options.emulator = arg.slice("--emulator=".length) || DEFAULT_EMULATOR;
    else if (arg === "--project") { options.project = value(arg, index); index += 1; }
    else if (arg === "--database") { options.database = value(arg, index); index += 1; }
    else if (arg === "--owner-order") { options.ownerOrder = value(arg, index); index += 1; }
    else if (arg === "--snapshot-out") { options.snapshotOut = value(arg, index); index += 1; }
    else if (arg === "--snapshot") { options.snapshot = value(arg, index); index += 1; }
    else if (arg === "--family") { const family = value(arg, index); if (!options.families.includes(family)) options.families.push(family); index += 1; }
    else throw new Error(`unknown argument: ${arg}`);
  }
  if (options.snapshotOut && options.mode !== "dry-run") throw new Error("--snapshot-out is for a dry run only");
  if (options.snapshot && options.mode !== "verify") throw new Error("--snapshot is for --verify only");
  return options;
}

// Decides the target before any Firestore client exists. Returns { emulatorHost, refusals, warnings, ownerOrder }; a
// refusal names the fix. The Admin SDK writes to FIRESTORE_EMULATOR_HOST when it is set, whatever --database says, so
// an environment host without --emulator would make the report name a database that is not the one written. Only
// project=${DEV_PROJECT} with database=parentodo-dev, or the emulator, runs without an owner order.
function guardTarget(options, env = {}, { orderSource = ORDER_SOURCE, now = new Date() } = {}) {
  const refusals = [];
  const warnings = [];
  let ownerOrder = null;
  if (!options.project) refusals.push("--project is required: no Firestore client is made for a default project. Fix: pass --project parentodo-4e4c6 (or the emulator's project).");
  const envHost = env.FIRESTORE_EMULATOR_HOST || null;
  let emulatorHost = null;
  if (options.emulator) {
    if (envHost && envHost !== options.emulator) {
      refusals.push(`FIRESTORE_EMULATOR_HOST=${envHost} differs from --emulator=${options.emulator}. Fix: unset FIRESTORE_EMULATOR_HOST or pass the same host.`);
    }
    emulatorHost = options.emulator;
  } else if (envHost) {
    refusals.push(`FIRESTORE_EMULATOR_HOST=${envHost} is set without --emulator, so the Admin SDK would write to the emulator while the report names ${options.database}. Fix: unset FIRESTORE_EMULATOR_HOST, or pass --emulator=${envHost}.`);
  }
  const production = options.database === "parentodo-prod" || /prod/i.test(options.project || "");
  if (!emulatorHost && production) warnings.push("TARGET IS PRODUCTION");
  const devTarget = options.project === DEV_PROJECT && options.database === DEFAULT_DATABASE;
  if (!emulatorHost && options.project && !devTarget) {
    if (!options.ownerOrder) {
      refusals.push(`project=${options.project} database=${options.database} is not the dev target, so every mode needs --owner-order ID. Fix: the owner merges scripts/tools/owner-orders/ID.txt to origin/dev/build, then pass --owner-order ID.`);
    } else {
      const read = readOrderFromOrigin(options.ownerOrder, orderSource);
      const checked = read.refusal ? read : checkOrder(read.text, options.ownerOrder, options, now);
      if (checked.refusal) refusals.push(checked.refusal);
      else ownerOrder = { ...checked.order, commit: read.commit };
    }
  }
  return { emulatorHost, refusals, warnings, ownerOrder };
}

function targetLine(options, guard) {
  return guard.emulatorHost
    ? `emulator=${guard.emulatorHost} project=${options.project}`
    : `project=${options.project} database=${options.database}`;
}

function emptyCounts() {
  return Object.fromEntries(COUNT_KEYS.map((key) => [key, 0]));
}

function countIntents(counts, plan) {
  for (const intent of plan) {
    if (intent.collection === "todos") counts[intent.op === "delete" ? "stagedTodosDeleted" : "todosReleased"] += 1;
    if (intent.collection === "lifecycleOperations") counts.operationsSuperseded += 1;
  }
}

function needsJudgment(report) {
  return Boolean(report.snapshot && (report.snapshot.changed.length > 0 || report.snapshot.missing.length > 0 || report.snapshot.empty));
}

function formatReport(options, guard, report) {
  const mode = { "dry-run": "DRY RUN", apply: "APPLY", verify: "VERIFY" }[options.mode];
  const lines = [mode, targetLine(options, guard), ...guard.warnings];
  if (options.mode === "verify") {
    if (report.failures.length === 0 && needsJudgment(report)) lines.push("JUDGE: Todos outside the ledger changed or are gone; read each changed/gone line (exit 2)");
    lines.push(`run ${options.runId}: checked ${report.checked} documents, ${report.failures.length} failures`);
    for (const failure of report.failures) lines.push(`FAIL\t${failure}`);
    if (report.snapshot) {
      lines.push(`compared ${report.snapshot.compared} Todos against the snapshot, ${report.snapshot.changed.length} changed, ${report.snapshot.missing.length} gone`);
      for (const row of report.snapshot.changed) {
        lines.push(`changed\t${row.path}\t${row.old} -> ${row.new}\tcustom=${row.custom}`);
      }
      for (const row of report.snapshot.missing) lines.push(`gone\t${row.path}\tcustom=${row.custom}`);
      if (report.snapshot.empty) lines.push("empty\tthe snapshot lists no Todos, so nothing outside the ledger was compared");
    } else {
      lines.push("no --snapshot: Todos outside the ledger were not compared");
    }
    return lines.join("\n");
  }
  for (const key of COUNT_KEYS) lines.push(`${key}\t${report.counts[key]}`);
  for (const error of report.errors) lines.push(`error\t${error.path}\t${error.message}`);
  if (report.runId) lines.push(`run record: ${MIGRATION_ID}/runs/${report.runId} (verify with --verify ${report.runId})`);
  else lines.push("rerun with --apply to unsubscribe; Custom Todos are never read");
  if (report.snapshotPath) lines.push(`snapshot: ${report.snapshotPath} (${report.snapshotCount} Todos)`);
  return lines.join("\n");
}

function runIdFor(now, random) {
  return `${now.toISOString().replace(/[-:.]/g, "")}-${random(4).toString("hex")}`;
}

// Ids may contain "__", so the name is a hash of the two ids; the document carries both ids in full.
function ledgerKey(familyId, subscriptionId) {
  return createHash("sha256").update(`${familyId}/${subscriptionId}`).digest("hex").slice(0, 24);
}

function runRef(db, runId) {
  return db.collection("migrations").doc(MIGRATION_ID).collection("runs").doc(runId);
}

// One subscription, one transaction. Counts and ledger come from the committed attempt's return value because
// runTransaction runs the callback again on contention.
async function unsubscribeOne(db, familyRef, subscriptionRef, runId, now, withLedger) {
  return db.runTransaction(async (transaction) => {
    const subscriptionSnap = await transaction.get(subscriptionRef);
    const data = subscriptionSnap.data() || {};
    const operationId = pendingOperationId(data);
    const operationRef = operationId ? familyRef.collection("lifecycleOperations").doc(operationId) : null;
    const operationSnap = operationRef ? await transaction.get(operationRef) : null;
    const todoSnap = await transaction.get(familyRef.collection("todos").where("subscription_id", "==", subscriptionRef.id));
    const befores = new Map();
    const todos = todoSnap.docs.map((doc) => ({ id: doc.id, data: doc.data() || {} }));
    for (const todo of todos) befores.set(`todos/${todo.id}`, todo.data);
    befores.set(`guideSubscriptions/${subscriptionRef.id}`, data);
    if (operationSnap?.exists) befores.set(`lifecycleOperations/${operationId}`, operationSnap.data());
    const plan = planGuideUnsubscribe({
      subscription: { id: subscriptionRef.id, data },
      todos,
      pendingOperation: operationSnap?.exists ? { id: operationId, data: operationSnap.data() } : null,
      now,
      actor: "system",
    });
    if (plan.length === 0) return { plan, entries: [] };
    const entries = plan.map((intent) => {
      const key = `${intent.collection}/${intent.id}`;
      return {
        path: `${familyRef.path}/${key}`, op: intent.op, before: befores.get(key) ?? null,
        after: intent.op === "delete" ? null : intent.fields,
      };
    });
    for (const intent of plan) {
      const target = familyRef.collection(intent.collection).doc(intent.id);
      if (intent.op === "delete") transaction.delete(target);
      else transaction.update(target, intent.fields);
    }
    if (withLedger) {
      for (let start = 0, index = 0; start < entries.length; start += MAX_LEDGER_ENTRIES, index += 1) {
        const name = `${ledgerKey(familyRef.id, subscriptionRef.id)}__${String(index).padStart(4, "0")}`;
        transaction.set(runRef(db, runId).collection("writes").doc(name), {
          family_id: familyRef.id,
          subscription_id: subscriptionRef.id,
          entries: entries.slice(start, start + MAX_LEDGER_ENTRIES),
        });
      }
    }
    return { plan, entries };
  });
}

// listDocuments also returns a family document that has no data of its own but still has subcollections.
async function familyRefsOf(db, options) {
  return options.families.length > 0
    ? options.families.map((familyId) => db.collection("family").doc(familyId))
    : db.collection("family").listDocuments();
}

// A family named by --family exists when it has a document or any Guide subscription or Todo; a typo names none.
async function familyFound(familyRef) {
  if ((await familyRef.get()).exists) return true;
  if ((await familyRef.collection("guideSubscriptions").limit(1).get()).docs.length > 0) return true;
  return (await familyRef.collection("todos").select().limit(1).get()).docs.length > 0;
}

async function forEachSubscription(db, options, counts, errors, visit) {
  for (const familyRef of await familyRefsOf(db, options)) {
    if (options.families.length > 0 && !(await familyFound(familyRef))) {
      counts.errors += 1;
      errors.push({ path: familyRef.path, message: "family not found (check the --family id)" });
      continue;
    }
    counts.families += 1;
    for (const subscriptionRef of (await familyRef.collection("guideSubscriptions").get()).docs.map((doc) => doc.ref)) {
      counts.subscriptions += 1;
      try {
        await visit(familyRef, subscriptionRef);
      } catch (error) {
        counts.errors += 1;
        errors.push({ path: subscriptionRef.path, message: error.message });
      }
    }
  }
}

async function writeSnapshot(db, options, file, now) {
  const todos = {};
  for (const familyRef of await familyRefsOf(db, options)) {
    for (const doc of (await familyRef.collection("todos").select().get()).docs) todos[doc.ref.path] = doc.updateTime.toDate().toISOString();
  }
  const target = { project: options.project, database: options.emulator ? `emulator ${options.emulator}` : options.database };
  fs.writeFileSync(file, JSON.stringify({ target, families: options.families, taken_at: now.toISOString(), todos }, null, 1));
  return Object.keys(todos).length;
}

async function dryRun(options, db, now) {
  const report = { counts: emptyCounts(), errors: [], runId: null };
  await forEachSubscription(db, options, report.counts, report.errors, async (familyRef, subscriptionRef) => {
    const data = (await subscriptionRef.get()).data() || {};
    if (isUnsubscribed(data)) { report.counts.alreadyUnsubscribed += 1; return; }
    const operationId = pendingOperationId(data);
    const operationSnap = operationId ? await familyRef.collection("lifecycleOperations").doc(operationId).get() : null;
    const todoSnap = await familyRef.collection("todos").where("subscription_id", "==", subscriptionRef.id).get();
    const plan = planGuideUnsubscribe({
      subscription: { id: subscriptionRef.id, data },
      todos: todoSnap.docs.map((doc) => ({ id: doc.id, data: doc.data() || {} })),
      pendingOperation: operationSnap?.exists ? { id: operationId, data: operationSnap.data() } : null,
      now,
      actor: "system",
    });
    report.counts.unsubscribed += 1;
    countIntents(report.counts, plan);
  });
  if (options.snapshotOut) {
    report.snapshotPath = options.snapshotOut;
    report.snapshotCount = await writeSnapshot(db, options, options.snapshotOut, now);
  }
  return report;
}

async function finalizeRun(ref, runId, fields) {
  try {
    await ref.update(fields);
  } catch (error) {
    error.message += ` (run ${runId} could not be finalized and stays "running"; check it with --verify ${runId})`;
    throw error;
  }
}

async function apply(options, guard, db, now, random) {
  const runId = runIdFor(now, random);
  const report = { counts: emptyCounts(), errors: [], runId };
  const ref = runRef(db, runId);
  if (guard.ownerOrder) {
    // create() fails with ALREADY_EXISTS when the document exists, so two runs can never both claim one order.
    const claim = db.collection("migrations").doc(MIGRATION_ID).collection("orders").doc(guard.ownerOrder.id);
    try {
      await claim.create({ run_id: runId, claimed_at: now, order_commit: guard.ownerOrder.commit });
    } catch (error) {
      if (error.code !== 6 && !/ALREADY_EXISTS/.test(error.message)) throw error;
      const holder = (await claim.get()).data()?.run_id;
      throw Object.assign(new Error(`owner order ${guard.ownerOrder.id} was already used by run ${holder}; an apply order is good for one run. Fix: the owner writes a new order.`), { refusal: true });
    }
  }
  await ref.set({
    state: "running", database: guard.emulatorHost ? "(default) emulator" : options.database, project: options.project,
    owner_order: guard.ownerOrder ? guard.ownerOrder.text : null,
    owner_order_id: guard.ownerOrder ? guard.ownerOrder.id : null,
    owner_order_commit: guard.ownerOrder ? guard.ownerOrder.commit : null,
    families: options.families, started_at: now, script_version: SCRIPT_VERSION,
  });
  let failure = null;
  try {
    await forEachSubscription(db, options, report.counts, report.errors, async (familyRef, subscriptionRef) => {
      const { plan } = await unsubscribeOne(db, familyRef, subscriptionRef, runId, now, true);
      if (plan.length === 0) { report.counts.alreadyUnsubscribed += 1; return; }
      report.counts.unsubscribed += 1;
      countIntents(report.counts, plan);
    });
  } catch (error) {
    failure = error;
  } finally {
    await finalizeRun(ref, runId, {
      state: failure || report.counts.errors > 0 ? "failed" : "completed",
      counts: report.counts,
      errors: report.errors,
      failure: failure ? failure.message : null,
      finished_at: new Date(),
    });
  }
  if (failure) {
    failure.message += ` (run ${runId} is recorded as failed; check it with --verify ${runId})`;
    throw failure;
  }
  return report;
}

const sameValue = (left, right) => JSON.stringify(normalizeForCompare(left)) === JSON.stringify(normalizeForCompare(right));
function normalizeForCompare(value) {
  if (value && typeof value.toDate === "function") return value.toDate().toISOString();
  if (value instanceof Date) return value.toISOString();
  if (Array.isArray(value)) return value.map(normalizeForCompare);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map((key) => [key, normalizeForCompare(value[key])]));
  }
  return value === undefined ? null : value;
}

async function verify(options, db) {
  const report = { checked: 0, failures: [], snapshot: null };
  const fail = (message) => report.failures.push(message);
  const run = await runRef(db, options.runId).get();
  if (!run.exists) { fail(`run ${options.runId} does not exist`); return report; }
  const runData = run.data();
  const runStartedAt = runData.started_at;
  if (runData.state !== "completed") fail(`run ${options.runId}: state is ${runData.state}, not completed`);
  const runFamilies = runData.families || [];
  const outside = runFamilies.length > 0 ? options.families.filter((family) => !runFamilies.includes(family)) : [];
  if (outside.length > 0) fail(`--family ${outside.join(",")} is outside the run's families ${runFamilies.join(",")}`);
  options = { ...options, families: options.families.length > 0 ? options.families : runFamilies };
  const ledgerPaths = new Set();
  const deletedPaths = new Set();
  let ledgerEntries = 0;
  for (const familyRef of await familyRefsOf(db, options)) {
    if (options.families.length > 0 && !(await familyFound(familyRef))) fail(`${familyRef.path}: family not found (check the --family id)`);
    for (const doc of (await familyRef.collection("guideSubscriptions").get()).docs) {
      report.checked += 1;
      const data = doc.data() || {};
      if (!isUnsubscribed(data)) fail(`${doc.ref.path}: not unsubscribed (active=${data.active}, unsubscribed_at=${data.unsubscribed_at})`);
      for (const key of ["pending_generation", "pending_upgrade_to", "pending_upgrade_hash"]) {
        if (data[key] != null) fail(`${doc.ref.path}: ${key} is not null`);
      }
      for (const todo of (await familyRef.collection("todos").where("subscription_id", "==", doc.id).get()).docs) {
        report.checked += 1;
        if (todo.data().pending_generation != null) fail(`${todo.ref.path}: still has pending_generation`);
      }
    }
  }
  for (const ledger of (await runRef(db, options.runId).collection("writes").get()).docs) {
    for (const entry of ledger.data().entries) {
      report.checked += 1;
      ledgerEntries += 1;
      ledgerPaths.add(entry.path);
      const isTodo = entry.path.includes("/todos/");
      if (isTodo && entry.before?.pending_generation == null) fail(`${entry.path}: the run wrote a Todo that had no stage`);
      if (isTodo && entry.op === "delete" && entry.before?.status != null) fail(`${entry.path}: the run deleted a Todo that has a status`);
      const target = await db.doc(entry.path).get();
      if (entry.op === "delete") {
        deletedPaths.add(entry.path);
        if (target.exists) fail(`${entry.path}: deleted by the run but exists`);
        continue;
      }
      if (!target.exists) { fail(`${entry.path}: updated by the run but missing`); continue; }
      const expected = { ...entry.before, ...entry.after };
      const actual = target.data();
      for (const key of new Set([...Object.keys(expected), ...Object.keys(actual)])) {
        if (key === "updated_at") {
          if (!sameValue(actual[key], runStartedAt)) fail(`${entry.path}: updated_at is not the run's now`);
        } else if (!sameValue(actual[key], expected[key])) {
          fail(`${entry.path}: ${key} differs from ledger before+after`);
        }
      }
      if (entry.path.includes("/lifecycleOperations/")
        && (actual.state !== "superseded" || actual.terminal_reason !== "subscription_unsubscribed")) {
        fail(`${entry.path}: operation is not superseded with subscription_unsubscribed`);
      }
    }
  }
  const counts = runData.counts || {};
  const expectedEntries = ["unsubscribed", "stagedTodosDeleted", "todosReleased", "operationsSuperseded"]
    .reduce((sum, key) => sum + Number(counts[key] || 0), 0);
  if (ledgerEntries !== expectedEntries) {
    fail(`run ${options.runId}: the ledger has ${ledgerEntries} entries but the run's counts imply ${expectedEntries}`);
  }
  if (options.snapshot) {
    report.snapshot = await compareSnapshot(db, options, ledgerPaths, deletedPaths, runStartedAt);
    if (report.snapshot.mismatch) fail(report.snapshot.mismatch);

  }
  return report;
}

async function compareSnapshot(db, options, ledgerPaths, deletedPaths, runStartedAt) {
  const saved = JSON.parse(fs.readFileSync(options.snapshot, "utf8"));
  const before = saved.todos || {};
  const target = { project: options.project, database: options.emulator ? `emulator ${options.emulator}` : options.database };
  const result = { compared: 0, changed: [], missing: [], mismatch: null };
  if (saved.target?.project !== target.project || saved.target?.database !== target.database) {
    result.mismatch = `the snapshot ${options.snapshot} is of ${JSON.stringify(saved.target ?? null)}, not ${JSON.stringify(target)}`;
    return result;
  }
  const started = typeof runStartedAt?.toDate === "function" ? runStartedAt.toDate() : new Date(runStartedAt ?? NaN);
  if (Number.isNaN(started.getTime())) {
    result.mismatch = `run ${options.runId} has no valid started_at, so no snapshot can be placed before it`;
    return result;
  }
  const takenAt = new Date(saved.taken_at ?? NaN);
  if (Number.isNaN(takenAt.getTime()) || takenAt.getTime() > started.getTime()) {
    result.mismatch = `the snapshot ${options.snapshot} was taken at ${saved.taken_at ?? "an unknown time"}, not before the run started (${started.toISOString()}). Fix: take it with --dry-run --snapshot-out before the apply.`;
    return result;
  }
  const snapshotFamilies = saved.families || [];
  if (snapshotFamilies.length > 0 && (options.families.length === 0 || options.families.some((family) => !snapshotFamilies.includes(family)))) {
    result.mismatch = `the snapshot ${options.snapshot} covers families ${snapshotFamilies.join(",")}, not the verify scope ${options.families.join(",") || "(every family)"}`;
    return result;
  }
  // An empty snapshot can be right (a family with no Todos), so it is for the operator to judge, not a failure.
  result.empty = Object.keys(before).length === 0;
  const seen = new Set();
  for (const familyRef of await familyRefsOf(db, options)) {
    for (const doc of (await familyRef.collection("todos").select().get()).docs) {
      const todoPath = doc.ref.path;
      seen.add(todoPath);
      if (ledgerPaths.has(todoPath) || !(todoPath in before)) continue;
      result.compared += 1;
      const now = doc.updateTime.toDate().toISOString();
      if (now !== before[todoPath]) {
        result.changed.push({ path: todoPath, old: before[todoPath], new: now, custom: todoPath.split("/").pop().startsWith("custom-") });
      }
    }
  }
  for (const todoPath of Object.keys(before).sort()) {
    const inScope = options.families.length === 0 || options.families.includes(todoPath.split("/")[1]);
    if (seen.has(todoPath) || deletedPaths.has(todoPath) || !inScope) continue;
    result.missing.push({ path: todoPath, custom: todoPath.split("/").pop().startsWith("custom-") });
  }
  return result;
}

async function run(options, deps = {}) {
  if (!deps.db) throw new Error("run() needs an injected db (deps.db): it never creates a Firestore client. The CLI opens one in main() after the target guard.");
  const env = deps.env || {};
  const now = deps.now || new Date();
  const guard = guardTarget(options, env, { orderSource: deps.orderSource, now });
  if (guard.refusals.length > 0) throw Object.assign(new Error(guard.refusals.join("\n")), { refusal: true });
  const { db } = deps;
  const random = deps.random || randomBytes;
  let report;
  if (options.mode === "verify") report = await verify(options, db);
  else if (options.mode === "apply") report = await apply(options, guard, db, now, random);
  else report = await dryRun(options, db, now);
  const failed = options.mode === "verify" ? report.failures.length > 0 : report.counts.errors > 0;
  return { guard, report, failed, judge: !failed && needsJudgment(report) };
}

const resolveFromFunctions = (name) => require(require.resolve(name, { paths: [FUNCTIONS_DIR] }));

// The one place a real client is made; not exported. The target guard runs here, right before the client exists.
function openFirestore(options, env, resolve, guardDeps) {
  const guard = guardTarget(options, env, guardDeps);
  if (guard.refusals.length > 0) return { refusals: guard.refusals };
  if (guard.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = guard.emulatorHost;
  const { initializeApp } = resolve("firebase-admin/app");
  const { getFirestore } = resolve("firebase-admin/firestore");
  const app = initializeApp({ projectId: options.project }, `unsubscribe-legacy-guides-${Date.now()}`);
  return { db: guard.emulatorHost ? getFirestore(app) : getFirestore(app, options.database) };
}

// The CLI, and the only entry that builds a client. deps.resolve replaces firebase-admin with a fake; the other seams
// (orderSource, now, random) are accepted only together with it, and an in-process call without it is refused. Code
// that loads this file as the main module (Module._load(file, null, true)) is running the CLI; the guard still runs. Exit codes: 0 clean, 1 failure or refusal, 2 verify passed with Todos to judge.
async function main(argv = process.argv.slice(2), env = process.env, deps = {}) {
  let options;
  try {
    options = parseArgs(argv);
  } catch (error) {
    console.error(`${error.message}\n${USAGE}`);
    return 1;
  }
  if (options.help) { console.log(USAGE); return 0; }
  if ((deps.orderSource || deps.now || deps.random) && !deps.resolve) {
    console.error("main(): orderSource, now and random are test seams and need a fake resolve; the CLI takes none of them.");
    return 1;
  }
  // The real firebase-admin is used only when this file is the program node started, never from an in-process call.
  const resolve = deps.resolve || (require.main === module ? resolveFromFunctions : null);
  if (!resolve) {
    console.error("main() was called in-process without a fake resolve; only the CLI (node scripts/tools/unsubscribe-legacy-guides.js) builds a real client.");
    return 1;
  }
  const guardDeps = { orderSource: deps.orderSource, now: deps.now };
  try {
    const opened = openFirestore(options, env, resolve, guardDeps);
    if (opened.refusals) {
      console.error(opened.refusals.join("\n"));
      return 1;
    }
    const { db } = opened;
    const result = await run(options, { env, db, ...guardDeps, random: deps.random });
    console.log(formatReport(options, result.guard, result.report));
    if (result.failed) return 1;
    return result.judge ? 2 : 0;
  } catch (error) {
    console.error(error.message);
    return 1;
  }
}

if (require.main === module) {
  main().then((code) => { process.exitCode = code; });
}

module.exports = { COUNT_KEYS, MIGRATION_ID, SCRIPT_VERSION, formatReport, guardTarget, main, parseArgs, run, runIdFor };
