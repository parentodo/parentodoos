const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const {
  ALLOWED_SIGNERS, MIGRATION_ID, OWNER_ORDER_NAMESPACE, formatReport, guardTarget, main, openFirestore, parseArgs, run,
} = require("./unsubscribe-legacy-guides");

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
function fakeFirestore(seed, { retryOnce = false, failTransactionOn = null } = {}) {
  const store = new Map();
  let version = 0;
  const writeLog = [];
  const readLog = [];
  const put = (docPath, data) => store.set(docPath, { data: structuredClone(data), version: (version += 1) });
  for (const [docPath, data] of Object.entries(seed)) put(docPath, data);
  const snapshot = (docPath, projected = false) => {
    const row = store.get(docPath);
    if (row && !projected) readLog.push(docPath);
    return {
      id: docPath.split("/").pop(), ref: refOf(docPath), exists: Boolean(row),
      data: () => (row ? (projected ? {} : structuredClone(row.data)) : undefined),
      updateTime: row ? { toDate: () => new Date(Date.UTC(2031, 0, 1, 0, 0, row.version)) } : undefined,
    };
  };
  const children = (collectionPath) => [...store.keys()]
    .filter((key) => key.startsWith(`${collectionPath}/`) && !key.slice(collectionPath.length + 1).includes("/"));
  const queryOf = (collectionPath, filter = null, projected = false) => ({
    path: collectionPath, filter, isQuery: true,
    where: (field, op, value) => { assert.equal(op, "=="); return queryOf(collectionPath, { field, value }, projected); },
    select: () => queryOf(collectionPath, filter, true),
    get: async () => ({ docs: queryRows(collectionPath, filter).map((key) => snapshot(key, projected)) }),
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

test("parseArgs defaults to a dry run on parentodo-dev", () => {
  assert.deepEqual(parseArgs([]), {
    mode: "dry-run", help: false, project: null, database: "parentodo-dev", emulator: null,
    ownerOrderFile: null, snapshotOut: null, snapshot: null, runId: null, families: [],
  });
  assert.throws(() => parseArgs(["--owner-order", "x"]), /unknown argument: --owner-order/);
});

test("parseArgs reads every flag", () => {
  const options = parseArgs(["--apply", "--project", "p", "--database", "d", "--emulator=h:1", "--owner-order-file", "o.txt"]);
  assert.deepEqual(
    [options.mode, options.project, options.database, options.emulator, options.ownerOrderFile],
    ["apply", "p", "d", "h:1", "o.txt"],
  );
  assert.equal(parseArgs(["--emulator"]).emulator, "127.0.0.1:8080");
  assert.deepEqual([parseArgs(["--verify", "r1"]).mode, parseArgs(["--verify", "r1"]).runId], ["verify", "r1"]);
  assert.equal(parseArgs(["--dry-run", "--snapshot-out", "f"]).snapshotOut, "f");
  assert.equal(parseArgs(["--verify", "r", "--snapshot", "f"]).snapshot, "f");
  assert.equal(parseArgs(["--help"]).help, true);
});

test("parseArgs refuses unknown flags, missing values and flags in the wrong mode", () => {
  assert.throws(() => parseArgs(["--nope"]), /unknown argument/);
  assert.throws(() => parseArgs(["--project"]), /--project requires a value/);
  assert.throws(() => parseArgs(["--verify"]), /--verify requires a value/);
  assert.throws(() => parseArgs(["--owner-order-file", "--apply"]), /requires a value/);
  assert.throws(() => parseArgs(["--apply", "--snapshot-out", "f"]), /dry run only/);
  assert.throws(() => parseArgs(["--snapshot", "f"]), /--verify only/);
});

// A throwaway ssh key that signs owner-order files the way the owner does (ssh-keygen -Y sign).
function ownerKeys() {
  const dir = tempDir("owner-order-");
  const key = path.join(dir, "owner");
  execFileSync("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "owner", "-f", key]);
  const signers = path.join(dir, "allowed_signers");
  fs.writeFileSync(signers, `parentodo-owner namespaces="${OWNER_ORDER_NAMESPACE}" ${fs.readFileSync(`${key}.pub`, "utf8")}`);
  const order = (name, body, { sign = true } = {}) => {
    const file = path.join(dir, name);
    fs.writeFileSync(file, body);
    if (sign) execFileSync("ssh-keygen", ["-q", "-Y", "sign", "-f", key, "-n", OWNER_ORDER_NAMESPACE, file]);
    return file;
  };
  return { dir, signers, order };
}

const refused = (guard) => guard.refusals.length > 0;
const P = ["--project", "parentodo-4e4c6"];
const orderBody = (database, mode, extra = "") => `2031-01-01 order 7\nproject=parentodo-4e4c6\ndatabase=${database}\nmode=${mode}\n${extra}`;
test("the target guard, every cell", () => {
  const keys = ownerKeys();
  const guard = (argv, env = {}) => guardTarget(parseArgs(argv), env, { allowedSigners: keys.signers });
  const prod = [...P, "--database", "parentodo-prod"];
  // a real client needs an explicit project, in every mode
  assert.match(guard([]).refusals[0], /--project/);
  assert.match(guard(["--apply"]).refusals[0], /--project/);
  assert.equal(refused(guard(P)), false);
  assert.equal(refused(guard(["--apply", ...P])), false);
  // a production project or database needs a signed order for that mode, in every mode
  for (const [mode, argv] of [["dry-run", []], ["apply", ["--apply"]], ["verify", ["--verify", "r"]]]) {
    assert.match(guard([...argv, ...prod]).refusals[0], /--owner-order-file/);
    const order = keys.order(`order-${mode}.txt`, orderBody("parentodo-prod", mode));
    const passed = guard([...argv, ...prod, "--owner-order-file", order]);
    assert.deepEqual(passed.refusals, []);
    assert.equal(passed.ownerOrder.text, orderBody("parentodo-prod", mode));
    assert.match(passed.ownerOrder.sha256, /^[0-9a-f]{64}$/);
  }
  assert.match(guard(["--project", "parentodo-prod"]).refusals.join("\n"), /--owner-order-file/);
  assert.equal(refused(guard(["--apply", ...P, "--database", "mystery"])), true);
  const applyOrder = keys.order("apply.txt", orderBody("parentodo-prod", "apply"));
  assert.deepEqual(guard([...prod, "--owner-order-file", applyOrder]).warnings, ["TARGET IS PRODUCTION"]);
  // an order for another mode, project or database, a look-alike name, or two database lines is refused
  assert.match(guard([...prod, "--owner-order-file", applyOrder]).refusals[0], /mode=dry-run/);
  const otherProject = keys.order("other-project.txt", orderBody("parentodo-prod", "apply").replace("project=parentodo-4e4c6", "project=other"));
  assert.match(guard(["--apply", ...prod, "--owner-order-file", otherProject]).refusals[0], /project=parentodo-4e4c6/);
  const lookAlike = keys.order("look-alike.txt", orderBody("parentodo-prod-old", "apply"));
  assert.match(guard(["--apply", ...prod, "--owner-order-file", lookAlike]).refusals[0], /database=parentodo-prod/);
  const twoDatabases = keys.order("two.txt", orderBody("parentodo-prod", "apply", "database=parentodo-dev\n"));
  assert.match(guard(["--apply", ...prod, "--owner-order-file", twoDatabases]).refusals[0], /exactly one database=/);
  // an unsigned, tampered or foreign-signed order is refused
  const body = orderBody("parentodo-prod", "apply");
  const unsigned = keys.order("unsigned.txt", body, { sign: false });
  assert.match(guard(["--apply", ...prod, "--owner-order-file", unsigned]).refusals[0], /signature/);
  const tampered = keys.order("tampered.txt", body);
  fs.appendFileSync(tampered, "extra\n");
  assert.match(guard(["--apply", ...prod, "--owner-order-file", tampered]).refusals[0], /signature/);
  const foreign = ownerKeys().order("foreign.txt", body);
  assert.match(guard(["--apply", ...prod, "--owner-order-file", foreign]).refusals[0], /signature/);
  assert.match(guardTarget(parseArgs(["--apply", ...prod, "--owner-order-file", applyOrder]), {},
    { allowedSigners: path.join(keys.dir, "missing") }).refusals[0], /allowed signers/);
  // emulator: allowed for any database name, host comes from the flag
  const emulator = guard(["--apply", ...P, "--emulator=h:9", "--database", "parentodo-prod"]);
  assert.equal(refused(emulator), false);
  assert.equal(emulator.emulatorHost, "h:9");
  assert.deepEqual(emulator.warnings, []);
  // environment host
  assert.equal(refused(guard(P, { FIRESTORE_EMULATOR_HOST: "h:9" })), true);
  assert.match(guard(["--apply", ...P], { FIRESTORE_EMULATOR_HOST: "h:9" }).refusals[0], /without --emulator/);
  assert.equal(refused(guard([...P, "--emulator=h:9"], { FIRESTORE_EMULATOR_HOST: "other:1" })), true);
  assert.equal(refused(guard([...P, "--emulator=h:9"], { FIRESTORE_EMULATOR_HOST: "h:9" })), false);
});

test("the trust anchor is the repo's signers file, whatever HOME says", () => {
  assert.equal(ALLOWED_SIGNERS, path.join(__dirname, "owner-order-allowed-signers"));
  const keys = ownerKeys();
  const order = keys.order("home.txt", orderBody("parentodo-prod", "apply"));
  const savedHome = process.env.HOME;
  try {
    process.env.HOME = keys.dir;
    fs.mkdirSync(path.join(keys.dir, ".config", "parentodo"), { recursive: true });
    fs.copyFileSync(keys.signers, path.join(keys.dir, ".config", "parentodo", "owner-order-allowed-signers"));
    const guard = guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order-file", order]), {});
    assert.equal(refused(guard), true);
  } finally {
    process.env.HOME = savedHome;
  }
});

test("run refuses before it touches a database", async () => {
  await assert.rejects(run(parseArgs(P), { env: {} }), /injected db/);
  await assert.rejects(run(parseArgs(["--apply", ...P]), { db: null, env: {} }), /injected db/);
  const fake = fakeFirestore(seed());
  await assert.rejects(run(parseArgs(["--apply", "--database", "parentodo-prod"]), { db: fake.db, env: {} }), /--project/);
  await assert.rejects(run(parseArgs(P), { db: fake.db, env: { FIRESTORE_EMULATOR_HOST: "h:1" } }), /without --emulator/);
  assert.deepEqual(fake.writeLog, []);
  assert.deepEqual(fake.readLog, []);
});

test("the real opener gets exactly the guarded target and sets the emulator host first", () => {
  const calls = [];
  const fakeAdmin = (name) => (name === "firebase-admin/app"
    ? { initializeApp: (config, appName) => { calls.push({ initializeApp: config, emulatorEnv: process.env.FIRESTORE_EMULATOR_HOST ?? null, appName: typeof appName }); return { app: true }; } }
    : { getFirestore: (...args) => { calls.push({ getFirestore: args.slice(1) }); return { db: true }; } });
  const saved = process.env.FIRESTORE_EMULATOR_HOST;
  try {
    delete process.env.FIRESTORE_EMULATOR_HOST;
    openFirestore(parseArgs(P), fakeAdmin, {});
    openFirestore(parseArgs([...P, "--emulator=h:9", "--database", "parentodo-prod"]), fakeAdmin, {});
  } finally {
    if (saved === undefined) delete process.env.FIRESTORE_EMULATOR_HOST; else process.env.FIRESTORE_EMULATOR_HOST = saved;
  }
  assert.deepEqual(calls, [
    { initializeApp: { projectId: "parentodo-4e4c6" }, emulatorEnv: null, appName: "string" },
    { getFirestore: ["parentodo-dev"] },
    { initializeApp: { projectId: "parentodo-4e4c6" }, emulatorEnv: "h:9", appName: "string" },
    { getFirestore: [] },
  ]);
  assert.throws(() => openFirestore(parseArgs(["--database", "parentodo-prod"]), fakeAdmin, {}), /refused/);
  assert.throws(() => openFirestore(parseArgs([...P, "--database", "parentodo-prod"]), fakeAdmin, {}), /refused/);
  assert.throws(() => openFirestore(parseArgs(P), fakeAdmin, { FIRESTORE_EMULATOR_HOST: "h:1" }), /refused/);
  assert.equal(calls.length, 4);
});

test("the report names the mode and the real target", async () => {
  const fake = fakeFirestore(seed());
  const dry = await runWith(fake, []);
  assert.deepEqual(formatReport(parseArgs(P), dry.guard, dry.report).split("\n").slice(0, 2),
    ["DRY RUN", "project=parentodo-4e4c6 database=parentodo-dev"]);
  const emulatorArgs = ["--apply", "--emulator=h:9", "--project", "demo-x"];
  const applied = await runWith(fake, emulatorArgs);
  assert.deepEqual(formatReport(parseArgs(emulatorArgs), applied.guard, applied.report).split("\n").slice(0, 2),
    ["APPLY", "emulator=h:9 project=demo-x"]);
  const verifyArgs = ["--verify", RUN_ID, "--emulator=h:9", ...P];
  const verified = await runWith(fake, verifyArgs);
  assert.deepEqual(formatReport(parseArgs(verifyArgs), verified.guard, verified.report).split("\n").slice(0, 2),
    ["VERIFY", "emulator=h:9 project=parentodo-4e4c6"]);
  const prod = parseArgs([...P, "--database", "parentodo-prod"]);
  assert.equal(formatReport(prod, guardTarget(prod, {}), dry.report).split("\n")[2], "TARGET IS PRODUCTION");
});

test("a dry run counts, writes nothing and never reads a Custom Todo", async () => {
  const fake = fakeFirestore(seed());
  const before = fake.dump();
  const { report, failed } = await runWith(fake, []);
  assert.deepEqual(report.counts, DRY_COUNTS);
  assert.equal(failed, false);
  assert.deepEqual(fake.writeLog, []);
  assert.deepEqual(fake.dump(), before);
  assert.deepEqual(fake.readLog.filter((read) => read.includes("custom-")), []);
});

test("a dry run's snapshot lists Todo paths with updateTime and fetches no content", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  const { report } = await runWith(fake, ["--snapshot-out", file]);
  const saved = JSON.parse(fs.readFileSync(file, "utf8")).todos;
  assert.equal(Object.keys(saved).length, 8);
  assert.match(saved["family/f1/todos/custom-1"], /^2031-01-01T/);
  assert.equal(report.snapshotCount, 8);
  assert.deepEqual(fake.readLog.filter((read) => read.includes("custom-")), []);
});

test("apply unsubscribes, writes a ledger per subscription and a completed run record", async () => {
  const fake = fakeFirestore(seed());
  const { report, failed } = await runWith(fake, ["--apply"]);
  assert.deepEqual(report.counts, DRY_COUNTS);
  assert.equal(failed, false);
  assert.equal(report.runId, RUN_ID);
  const runPath = `migrations/${MIGRATION_ID}/runs/${RUN_ID}`;
  const runDoc = fake.dump()[runPath];
  assert.deepEqual(
    [runDoc.state, runDoc.database, runDoc.project, runDoc.owner_order, runDoc.script_version, runDoc.counts, runDoc.errors],
    ["completed", "parentodo-dev", "parentodo-4e4c6", null, "1", DRY_COUNTS, []],
  );
  assert.deepEqual(runDoc.started_at, NOW);
  assert.ok(runDoc.finished_at instanceof Date);

  const data = fake.dump();
  assert.equal(data["family/f1/guideSubscriptions/g1__c1"].active, false);
  assert.equal(data["family/f1/guideSubscriptions/g1__c1"].unsubscribed_by, "system");
  assert.equal(data["family/f1/guideSubscriptions/g1__c1"].revision, 3);
  assert.equal(data["family/f2/guideSubscriptions/g1__c2"].active, false);
  assert.equal("family/f1/todos/g1__c1__a" in data, false);
  assert.equal("family/f1/todos/g1__c1__e" in data, false);
  assert.deepEqual(data["family/f1/todos/g1__c1__d"], seed()["family/f1/todos/g1__c1__d"]);
  assert.deepEqual(data["family/f1/todos/g1__c1__c"], seed()["family/f1/todos/g1__c1__c"]);
  assert.equal(data["family/f1/todos/g1__c1__b"].pending_generation, null);
  assert.equal(data["family/f1/lifecycleOperations/op1"].state, "superseded");
  assert.deepEqual(data["family/f1/guideSubscriptions/g3__c1"], seed()["family/f1/guideSubscriptions/g3__c1"]);
  assert.deepEqual(data["family/f1/todos/custom-1"], seed()["family/f1/todos/custom-1"]);
  assert.deepEqual(data["family/f3/todos/custom-2"], seed()["family/f3/todos/custom-2"]);

  const ledger = data[`${runPath}/writes/${ledgerName("f1", "g1__c1")}`];
  assert.deepEqual([ledger.family_id, ledger.subscription_id], ["f1", "g1__c1"]);
  assert.deepEqual(ledger.entries.map((entry) => [entry.op, entry.path]), [
    ["update", "family/f1/guideSubscriptions/g1__c1"],
    ["delete", "family/f1/todos/g1__c1__a"],
    ["update", "family/f1/todos/g1__c1__b"],
    ["delete", "family/f1/todos/g1__c1__e"],
    ["update", "family/f1/lifecycleOperations/op1"],
  ]);
  assert.deepEqual(ledger.entries[4].before, seed()["family/f1/lifecycleOperations/op1"]);
  assert.deepEqual(ledger.entries[1].before, seed()["family/f1/todos/g1__c1__a"]);
  assert.equal(ledger.entries[1].after, null);
  assert.deepEqual(ledger.entries[2].after, { pending_generation: null, updated_at: NOW });
  assert.deepEqual(ledger.entries[0].before, seed()["family/f1/guideSubscriptions/g1__c1"]);
  assert.ok(`${runPath}/writes/${ledgerName("f1", "g2__c1")}` in data);
  assert.equal(`${runPath}/writes/${ledgerName("f1", "g3__c1")}` in data, false);
  assert.deepEqual([runDoc.owner_order_sha256, runDoc.families], [null, []]);
  assert.deepEqual(fake.readLog.filter((read) => read.includes("custom-")), []);
});

test("a second apply plans nothing everywhere and writes no data document", async () => {
  const fake = fakeFirestore(seed());
  await runWith(fake, ["--apply"]);
  const dataBefore = Object.fromEntries(Object.entries(fake.dump()).filter(([key]) => !key.startsWith("migrations/")));
  fake.writeLog.length = 0;
  const second = await runWith(fake, ["--apply"], { random: () => Buffer.from("00000001", "hex") });
  assert.deepEqual(second.report.counts, { ...DRY_COUNTS, unsubscribed: 0, alreadyUnsubscribed: 4,
    stagedTodosDeleted: 0, todosReleased: 0, operationsSuperseded: 0 });
  assert.deepEqual(fake.writeLog.filter((write) => !write.path.startsWith("migrations/")), []);
  assert.deepEqual(Object.fromEntries(Object.entries(fake.dump()).filter(([key]) => !key.startsWith("migrations/"))), dataBefore);
  assert.equal(Object.keys(fake.dump("migrations/")).filter((key) => key.includes("/writes/")).length, 3);
});

test("counts do not accumulate across a retried transaction attempt", async () => {
  const fake = fakeFirestore(seed(), { retryOnce: true });
  const { report } = await runWith(fake, ["--apply"]);
  assert.deepEqual(report.counts, DRY_COUNTS);
});

test("a subscription that fails is counted and listed, the run continues, the run record says failed", async () => {
  const fake = fakeFirestore(seed(), { failTransactionOn: "family/f1/guideSubscriptions/g2__c1" });
  const { report, failed } = await runWith(fake, ["--apply"]);
  assert.equal(failed, true);
  assert.equal(report.counts.errors, 1);
  assert.equal(report.counts.unsubscribed, 2);
  assert.deepEqual(report.errors, [{ path: "family/f1/guideSubscriptions/g2__c1", message: "injected failure" }]);
  const runDoc = fake.dump()[`migrations/${MIGRATION_ID}/runs/${RUN_ID}`];
  assert.equal(runDoc.state, "failed");
  assert.equal(runDoc.errors.length, 1);
  assert.equal(fake.dump()["family/f1/guideSubscriptions/g2__c1"].active, true);
  assert.equal(fake.dump()["family/f2/guideSubscriptions/g1__c2"].active, false);
});

test("a ledger document holds at most 200 entries", async () => {
  const data = seed();
  for (let index = 0; index < 450; index += 1) {
    data[`family/f1/todos/g2__c1__s${String(index).padStart(3, "0")}`] = {
      subscription_id: "g2__c1", status: "pending", pending_generation: { operation_id: "none" },
    };
  }
  const fake = fakeFirestore(data);
  await runWith(fake, ["--apply"]);
  const ledgers = Object.entries(fake.dump(`migrations/${MIGRATION_ID}/runs/${RUN_ID}/writes/${ledgerName("f1", "g2__c1").slice(0, -4)}`));
  assert.deepEqual(ledgers.map(([, row]) => row.entries.length), [200, 200, 51]);
});

test("verify passes after an apply and reports each broken item", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  await runWith(fake, ["--snapshot-out", file]);
  await runWith(fake, ["--apply"]);
  const ok = await runWith(fake, ["--verify", RUN_ID, "--snapshot", file]);
  assert.deepEqual(ok.report.failures, []);
  assert.equal(ok.failed, false);
  assert.equal(ok.report.snapshot.compared, 5);
  assert.deepEqual(ok.report.snapshot.changed, []);

  const broken = fake;
  const tamper = async (docPath, fields) => broken.db.doc(docPath).update(fields);
  await tamper("family/f1/guideSubscriptions/g2__c1", { active: true });
  await tamper("family/f1/todos/g1__c1__b", { pending_generation: stage, title: "changed" });
  await tamper("family/f1/lifecycleOperations/op1", { terminal_reason: "other", state: "running" });
  await broken.db.doc("family/f1/todos/g1__c1__a").set({ status: null });
  await tamper("family/f1/todos/custom-1", { title: "touched" });
  const bad = await runWith(broken, ["--verify", RUN_ID, "--snapshot", file]);
  assert.equal(bad.failed, true);
  const text = bad.report.failures.join("\n");
  assert.match(text, /g2__c1: not unsubscribed/);
  assert.match(text, /g1__c1__b: still has pending_generation/);
  assert.match(text, /g1__c1__b: title differs from ledger/);
  assert.match(text, /g1__c1__a: deleted by the run but exists/);
  assert.match(text, /op1: operation is not superseded/);
  assert.deepEqual(bad.report.snapshot.changed.map((row) => [row.path, row.custom]), [["family/f1/todos/custom-1", true]]);
  const printed = formatReport(parseArgs(["--verify", RUN_ID]), bad.guard, bad.report);
  assert.match(printed, /changed\tfamily\/f1\/todos\/custom-1\t.* -> .*\tcustom=true/);
  assert.match(printed, /compared 5 Todos against the snapshot, 1 changed/);
});

test("--family limits every pass to the named families", async () => {
  const fake = fakeFirestore(seed());
  const { report } = await runWith(fake, ["--apply", "--family", "f2", "--family", "f3"]);
  assert.deepEqual(report.counts, { ...DRY_COUNTS, families: 2, subscriptions: 1, alreadyUnsubscribed: 0, unsubscribed: 1,
    stagedTodosDeleted: 0, todosReleased: 0, operationsSuperseded: 0 });
  assert.equal(fake.dump()["family/f1/guideSubscriptions/g1__c1"].active, true);
  const verified = await runWith(fake, ["--verify", RUN_ID, "--family", "f2"]);
  assert.deepEqual(verified.report.failures, []);
});

test("verify of an unknown run fails", async () => {
  const fake = fakeFirestore(seed());
  const result = await runWith(fake, ["--verify", "nope"]);
  assert.equal(result.failed, true);
  assert.match(result.report.failures[0], /run nope does not exist/);
});

test("a production apply with a signed order records the order text in the run record", async () => {
  const keys = ownerKeys();
  const body = orderBody("parentodo-prod", "apply");
  const order = keys.order("order.txt", body);
  const fake = fakeFirestore(seed());
  const argv = ["--apply", "--database", "parentodo-prod", "--owner-order-file", order];
  const { report } = await runWith(fake, argv, { allowedSigners: keys.signers });
  const runDoc = fake.dump()[`migrations/${MIGRATION_ID}/runs/${report.runId}`];
  assert.deepEqual([runDoc.database, runDoc.owner_order, runDoc.owner_order_sha256],
    ["parentodo-prod", body, createHash("sha256").update(body).digest("hex")]);
  const writesBefore = fake.writeLog.length;
  await assert.rejects(runWith(fake, argv, { allowedSigners: keys.signers, random: () => Buffer.from("00000002", "hex") }),
    /already used by run/);
  assert.equal(fake.writeLog.length, writesBefore);
});

test("main exits 1 with the fix named when the target guard refuses, and prints nothing to stdout", async () => {
  const errors = [];
  const logs = [];
  const originalError = console.error;
  const originalLog = console.log;
  console.error = (line) => errors.push(line);
  console.log = (line) => logs.push(line);
  const unreachable = { openFirestore: () => { throw new Error("opener reached"); } };
  try {
    assert.equal(await main(["--apply", ...P, "--database", "parentodo-prod"], {}, unreachable), 1);
    assert.equal(await main(["--apply"], {}, unreachable), 1);
    assert.equal(await main(P, { FIRESTORE_EMULATOR_HOST: "h:1" }, unreachable), 1);
    assert.equal(await main(["--bogus"], {}, unreachable), 1);
    assert.equal(await main(["--help"], {}, unreachable), 0);
  } finally {
    console.error = originalError;
    console.log = originalLog;
  }
  assert.match(errors[0], /--owner-order-file/);
  assert.match(errors[1], /--project/);
  assert.match(errors[2], /Fix: unset FIRESTORE_EMULATOR_HOST/);
  assert.match(errors[3], /unknown argument: --bogus/);
  assert.equal(errors.length, 4);
  assert.equal(logs.length, 1);
});

test("main opens Firestore only through the opener, with the guarded target", async () => {
  const logs = [];
  const opened = [];
  const originalLog = console.log;
  console.log = (line) => logs.push(line);
  const fake = fakeFirestore(seed());
  try {
    assert.equal(await main(P, {}, { openFirestore: (options) => {
      opened.push([options.project, options.database, options.emulator]);
      return fake.db;
    } }), 0);
  } finally {
    console.log = originalLog;
  }
  assert.deepEqual(opened, [["parentodo-4e4c6", "parentodo-dev", null]]);
  assert.match(logs[0], /^DRY RUN\nproject=parentodo-4e4c6 database=parentodo-dev/);
  assert.deepEqual(fake.writeLog, []);
});

test("verify fails on the run record, an incomplete ledger, a stage-less write and a Todo gone from the snapshot", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  await runWith(fake, ["--snapshot-out", file]);
  await runWith(fake, ["--apply"]);
  const runPath = `migrations/${MIGRATION_ID}/runs/${RUN_ID}`;
  const failuresAfter = async (change) => {
    const copy = fakeFirestore(fake.dump());
    await change(copy);
    const result = await runWith(copy, ["--verify", RUN_ID, "--snapshot", file]);
    assert.equal(result.failed, true);
    return result.report.failures.join("\n");
  };
  assert.match(await failuresAfter((copy) => copy.db.doc(runPath).update({ state: "running" })), /state is running, not completed/);
  assert.match(await failuresAfter((copy) => { copy.store.delete(`${runPath}/writes/${ledgerName("f1", "g2__c1")}`); }),
    /the ledger has 6 entries but the run's counts imply 7/);
  assert.match(await failuresAfter((copy) => {
    const key = `${runPath}/writes/${ledgerName("f1", "g1__c1")}`;
    const row = copy.store.get(key);
    delete row.data.entries[2].before.pending_generation;
  }), /g1__c1__b: the run wrote a Todo that had no stage/);
  assert.match(await failuresAfter((copy) => {
    const row = copy.store.get(`${runPath}/writes/${ledgerName("f1", "g1__c1")}`);
    row.data.entries[1].before.status = "pending";
  }), /g1__c1__a: the run deleted a Todo that has a status/);
  assert.match(await failuresAfter((copy) => { copy.store.delete("family/f1/todos/custom-1"); }),
    /custom-1: in the snapshot but gone, and not deleted by the run \(custom=true\)/);
  assert.match(await failuresAfter((copy) => copy.db.doc("family/f1/todos/g1__c1__b").update({ updated_at: T0 })),
    /g1__c1__b: updated_at is not the run's now/);
  assert.match(await failuresAfter((copy) => copy.db.doc("family/f1/guideSubscriptions/g2__c1").update({ pending_upgrade_to: 4 })),
    /g2__c1: pending_upgrade_to is not null/);
  assert.match(await failuresAfter((copy) => {
    const row = copy.store.get(`${runPath}/writes/${ledgerName("f1", "g1__c1")}`);
    row.data.entries[4].before = null;
  }), /op1: created_at differs from ledger before\+after/);
});

test("ledger names never collide, even when ids contain the separator", async () => {
  const fake = fakeFirestore({
    "family/a__g1/guideSubscriptions/c1__m": { active: true, revision: 0, updated_at: T0 },
    "family/a/guideSubscriptions/g1__c1__m": { active: true, revision: 0, updated_at: T0 },
  });
  await runWith(fake, ["--apply"]);
  const ledgers = Object.values(fake.dump(`migrations/${MIGRATION_ID}/runs/${RUN_ID}/writes/`));
  assert.deepEqual(ledgers.map((row) => [row.family_id, row.subscription_id]).sort(), [["a", "g1__c1__m"], ["a__g1", "c1__m"]]);
});

test("an apply that fails outside a subscription names its run id", async () => {
  const fake = fakeFirestore(seed());
  const collection = fake.db.collection;
  fake.db.collection = (name) => (name === "family"
    ? { ...collection(name), listDocuments: async () => { throw new Error("listing failed"); } }
    : collection(name));
  await assert.rejects(runWith(fake, ["--apply"]), new RegExp(`listing failed \\(run ${RUN_ID} is recorded as failed`));
  assert.equal(fake.dump()[`migrations/${MIGRATION_ID}/runs/${RUN_ID}`].state, "failed");
});
