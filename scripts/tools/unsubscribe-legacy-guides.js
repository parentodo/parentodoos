#!/usr/bin/env node
"use strict";

// Unsubscribes every legacy Guide subscription (docs/policies/operations/legacy-guide-unsubscribe.md).
// Dry run by default. The write list per subscription comes from the planner that unsubscribeGuide uses.
//
//   node scripts/tools/unsubscribe-legacy-guides.js --project ID [--dry-run | --apply | --verify RUN_ID]
//        [--database NAME] [--emulator[=HOST:PORT]] [--owner-order-file FILE]
//        [--snapshot-out FILE] [--snapshot FILE] [--family ID ...]
//
// Only main() creates a Firestore client, and only after guardTarget passes. run() works on an injected db: a
// reviewer once called run() in-process without one and it reached production. firebase-admin is resolved from
// functions/ only then, so the pure parts load at the repo root. --snapshot-out and --snapshot list Todo paths with updateTime through an empty projection (.select()):
// no Custom Todo content is fetched.

const fs = require("node:fs");
const path = require("node:path");
const { createHash, randomBytes } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { planGuideUnsubscribe, pendingOperationId, isUnsubscribed } = require("../../functions/src/guide-unsubscribe-plan");

const SCRIPT_VERSION = "1";
const MIGRATION_ID = "guide-park-unsubscribe";
const DEFAULT_DATABASE = "parentodo-dev";
const DEFAULT_EMULATOR = "127.0.0.1:8080";
const MAX_LEDGER_ENTRIES = 200;
const FUNCTIONS_DIR = path.resolve(__dirname, "../../functions");
const OWNER_ORDER_NAMESPACE = "parentodo-owner-order";
const OWNER_ORDER_PRINCIPAL = "parentodo-owner";
// The trust anchor is a file in the repo, so adding a signer is a reviewed commit and no $HOME can swap it.
const ALLOWED_SIGNERS = path.join(__dirname, "owner-order-allowed-signers");
const COUNT_KEYS = [
  "families", "subscriptions", "alreadyUnsubscribed", "unsubscribed",
  "stagedTodosDeleted", "todosReleased", "operationsSuperseded", "errors",
];
const USAGE = `usage: node scripts/tools/unsubscribe-legacy-guides.js --project ID [--dry-run | --apply | --verify RUN_ID]
  [--database NAME] [--emulator[=HOST:PORT]] [--owner-order-file FILE (signed, FILE.sig)]
  [--snapshot-out FILE (dry run)] [--snapshot FILE (verify)] [--family ID, repeatable: only these families]`;

function parseArgs(argv = []) {
  const options = {
    mode: "dry-run", help: false, project: null, database: DEFAULT_DATABASE, emulator: null,
    ownerOrderFile: null, snapshotOut: null, snapshot: null, runId: null, families: [],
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
    else if (arg === "--owner-order-file") { options.ownerOrderFile = value(arg, index); index += 1; }
    else if (arg === "--snapshot-out") { options.snapshotOut = value(arg, index); index += 1; }
    else if (arg === "--snapshot") { options.snapshot = value(arg, index); index += 1; }
    else if (arg === "--family") { options.families.push(value(arg, index)); index += 1; }
    else throw new Error(`unknown argument: ${arg}`);
  }
  if (options.snapshotOut && options.mode !== "dry-run") throw new Error("--snapshot-out is for a dry run only");
  if (options.snapshot && options.mode !== "verify") throw new Error("--snapshot is for --verify only");
  return options;
}

// An owner order is a text file signed with `ssh-keygen -Y sign -n parentodo-owner-order` by a key in ALLOWED_SIGNERS,
// with exactly one project=<id>, database=<name> and mode=<dry-run|apply|verify> line. An apply refuses an order an
// earlier run already used (apply checks the run records by owner_order_sha256). Returns { order } or { refusal }.
// The repo anchor counts only as committed: tracked and unchanged against HEAD, so a planted file is refused.
function anchorUncommitted(file) {
  const cwd = path.dirname(file);
  try {
    execFileSync("git", ["ls-files", "--error-unmatch", path.basename(file)], { cwd, stdio: "ignore" });
    execFileSync("git", ["diff", "--quiet", "HEAD", "--", path.basename(file)], { cwd, stdio: "ignore" });
    return false;
  } catch {
    return true;
  }
}

function readOwnerOrder(options, allowedSigners, requireCommitted) {
  const file = options.ownerOrderFile;
  const fix = `Fix: ask the owner for a new signed order file (FILE and FILE.sig, namespace ${OWNER_ORDER_NAMESPACE}) with the lines project=${options.project}, database=${options.database} and mode=${options.mode}, then pass --owner-order-file FILE.`;
  if (!file) return { refusal: `project=${options.project} database=${options.database} is not parentodo-dev, so every mode needs --owner-order-file. ${fix}` };
  if (!fs.existsSync(allowedSigners)) return { refusal: `no allowed signers file at ${allowedSigners}, so no owner order can be checked. ${fix}` };
  if (requireCommitted && anchorUncommitted(allowedSigners)) return { refusal: `the allowed signers file ${allowedSigners} is not committed or differs from HEAD; a signer is added only by a reviewed commit. ${fix}` };
  let text;
  try {
    text = fs.readFileSync(file, "utf8");
    execFileSync("ssh-keygen", ["-Y", "verify", "-f", allowedSigners, "-I", OWNER_ORDER_PRINCIPAL, "-n", OWNER_ORDER_NAMESPACE, "-s", `${file}.sig`],
      { input: text, stdio: ["pipe", "ignore", "ignore"] });
  } catch {
    return { refusal: `the owner order ${file} has no valid signature from the allowed signers in ${allowedSigners}. ${fix}` };
  }
  const lines = text.split(/\r?\n/).map((line) => line.trim());
  for (const [key, value] of [["project", options.project], ["database", options.database], ["mode", options.mode]]) {
    const named = lines.filter((line) => line.toLowerCase().includes(`${key}=`));
    if (named.length !== 1 || named[0] !== `${key}=${value}`) {
      return { refusal: `the owner order ${file} must name exactly one ${key}= line, ${key}=${value}. ${fix}` };
    }
  }
  return { order: { text, sha256: createHash("sha256").update(text).digest("hex") } };
}

// Decides the target before any Firestore client exists. Returns { emulatorHost, refusals, warnings, ownerOrder }; a
// refusal names the fix. The Admin SDK writes to FIRESTORE_EMULATOR_HOST when it is set, whatever --database says, so
// an environment host without --emulator would make the report name a database that is not the one written.
function guardTarget(options, env = {}, { allowedSigners = ALLOWED_SIGNERS, requireCommitted = allowedSigners === ALLOWED_SIGNERS } = {}) {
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
  if (!emulatorHost && options.project && (production || options.database !== DEFAULT_DATABASE)) {
    const order = readOwnerOrder(options, allowedSigners, requireCommitted);
    if (order.refusal) refusals.push(order.refusal);
    else ownerOrder = order.order;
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

function formatReport(options, guard, report) {
  const mode = { "dry-run": "DRY RUN", apply: "APPLY", verify: "VERIFY" }[options.mode];
  const lines = [mode, targetLine(options, guard), ...guard.warnings];
  if (options.mode === "verify") {
    lines.push(`run ${options.runId}: checked ${report.checked} documents, ${report.failures.length} failures`);
    for (const failure of report.failures) lines.push(`FAIL\t${failure}`);
    if (report.snapshot) {
      lines.push(`compared ${report.snapshot.compared} Todos against the snapshot, ${report.snapshot.changed.length} changed, ${report.snapshot.missing.length} gone`);
      for (const row of report.snapshot.changed) {
        lines.push(`changed\t${row.path}\t${row.old} -> ${row.new}\tcustom=${row.custom}`);
      }
      for (const row of report.snapshot.missing) lines.push(`gone\t${row.path}\tcustom=${row.custom}`);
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

async function forEachSubscription(db, options, counts, errors, visit) {
  for (const familyRef of await familyRefsOf(db, options)) {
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

async function writeSnapshot(db, options, file) {
  const todos = {};
  for (const familyRef of await familyRefsOf(db, options)) {
    for (const doc of (await familyRef.collection("todos").select().get()).docs) todos[doc.ref.path] = doc.updateTime.toDate().toISOString();
  }
  fs.writeFileSync(file, JSON.stringify({ todos }, null, 1));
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
    report.snapshotCount = await writeSnapshot(db, options, options.snapshotOut);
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
    // create() fails when the document exists, so two runs can never both claim one order.
    const claim = db.collection("migrations").doc(MIGRATION_ID).collection("orders").doc(guard.ownerOrder.sha256);
    try {
      await claim.create({ run_id: runId, claimed_at: now });
    } catch {
      const holder = (await claim.get()).data()?.run_id;
      throw Object.assign(new Error(`the owner order was already used by run ${holder}; each run needs a new signed order. Fix: ask the owner for a new order.`), { refusal: true });
    }
  }
  await ref.set({
    state: "running", database: guard.emulatorHost ? "(default) emulator" : options.database, project: options.project,
    owner_order: guard.ownerOrder ? guard.ownerOrder.text : null,
    owner_order_sha256: guard.ownerOrder ? guard.ownerOrder.sha256 : null,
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
  const ledgerPaths = new Set();
  const deletedPaths = new Set();
  let ledgerEntries = 0;
  for (const familyRef of await familyRefsOf(db, options)) {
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
    report.snapshot = await compareSnapshot(db, options, ledgerPaths, deletedPaths);

  }
  return report;
}

async function compareSnapshot(db, options, ledgerPaths, deletedPaths) {
  const before = JSON.parse(fs.readFileSync(options.snapshot, "utf8")).todos;
  const result = { compared: 0, changed: [], missing: [] };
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
  const guard = guardTarget(options, env, { allowedSigners: deps.allowedSigners });
  if (guard.refusals.length > 0) throw Object.assign(new Error(guard.refusals.join("\n")), { refusal: true });
  const { db } = deps;
  const now = deps.now || new Date();
  const random = deps.random || randomBytes;
  let report;
  if (options.mode === "verify") report = await verify(options, db);
  else if (options.mode === "apply") report = await apply(options, guard, db, now, random);
  else report = await dryRun(options, db, now);
  return { guard, report, failed: options.mode === "verify" ? report.failures.length > 0 : report.counts.errors > 0 };
}

const resolveFromFunctions = (name) => require(require.resolve(name, { paths: [FUNCTIONS_DIR] }));

// The one place a real client is made. It runs the target guard itself, with the repo's trust anchor, and trusts no
// verdict handed to it.
function openFirestore(options, resolve = resolveFromFunctions, env = process.env) {
  const guard = guardTarget(options, env);
  if (guard.refusals.length > 0) throw new Error(`openFirestore refused: ${guard.refusals.join(" ")}`);
  if (guard.emulatorHost) process.env.FIRESTORE_EMULATOR_HOST = guard.emulatorHost;
  const { initializeApp } = resolve("firebase-admin/app");
  const { getFirestore } = resolve("firebase-admin/firestore");
  const app = initializeApp({ projectId: options.project }, `unsubscribe-legacy-guides-${Date.now()}`);
  return guard.emulatorHost ? getFirestore(app) : getFirestore(app, options.database);
}

async function main(argv = process.argv.slice(2), env = process.env, deps = {}) {
  let options;
  try {
    options = parseArgs(argv);
  } catch (error) {
    console.error(`${error.message}\n${USAGE}`);
    return 1;
  }
  if (options.help) { console.log(USAGE); return 0; }
  const guard = guardTarget(options, env);
  if (guard.refusals.length > 0) {
    console.error(guard.refusals.join("\n"));
    return 1;
  }
  try {
    const db = (deps.openFirestore || openFirestore)(options);
    const result = await run(options, { env, db });
    console.log(formatReport(options, result.guard, result.report));
    return result.failed ? 1 : 0;
  } catch (error) {
    console.error(error.message);
    return 1;
  }
}

if (require.main === module) {
  main().then((code) => { process.exitCode = code; });
}

module.exports = {
  ALLOWED_SIGNERS, COUNT_KEYS, MIGRATION_ID, OWNER_ORDER_NAMESPACE, SCRIPT_VERSION, apply, dryRun, formatReport, guardTarget, main, openFirestore,
  parseArgs, run, runIdFor, verify,
};
