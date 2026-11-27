"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const {
  ALLOWED_SIGNERS, MIGRATION_ID, formatReport, guardTarget, main, openFirestore, parseArgs, run, tempDir, RUN_ID, fakeFirestore, seed, runWith, ownerKeys, refused, P, orderBody,
} = require("./unsubscribe-legacy-guides.fixtures");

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

test("two applies racing on one owner order: only one claims it", async () => {
  const keys = ownerKeys();
  const order = keys.order("race.txt", orderBody("parentodo-prod", "apply"));
  const fake = fakeFirestore(seed());
  const argv = ["--apply", "--database", "parentodo-prod", "--owner-order-file", order];
  const results = await Promise.allSettled([
    runWith(fake, argv, { allowedSigners: keys.signers, random: () => Buffer.from("00000003", "hex") }),
    runWith(fake, argv, { allowedSigners: keys.signers, random: () => Buffer.from("00000004", "hex") }),
  ]);
  assert.deepEqual(results.map((result) => result.status).sort(), ["fulfilled", "rejected"]);
  assert.match(results.find((result) => result.status === "rejected").reason.message, /already used by run/);
});

test("an order line in another case cannot contradict the order", () => {
  const keys = ownerKeys();
  const order = keys.order("case.txt", orderBody("parentodo-prod", "apply", "Mode=dry-run\n"));
  const guard = guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order-file", order]), {},
    { allowedSigners: keys.signers });
  assert.match(guard.refusals[0], /exactly one mode=/);
});

test("the default trust anchor counts only when committed and unchanged", () => {
  const keys = ownerKeys();
  const repo = tempDir("anchor-repo-");
  const git = (...args) => execFileSync("git", ["-c", "user.email=t@t", "-c", "user.name=t", "-c", "core.hooksPath=/dev/null", ...args], { cwd: repo, stdio: "ignore" });
  git("init", "-q");
  const anchor = path.join(repo, "owner-order-allowed-signers");
  fs.copyFileSync(keys.signers, anchor);
  const order = keys.order("anchor.txt", orderBody("parentodo-prod", "apply"));
  const guard = () => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order-file", order]), {},
    { allowedSigners: anchor, requireCommitted: true });
  assert.match(guard().refusals[0], /not committed/);
  git("add", "owner-order-allowed-signers");
  git("commit", "-q", "-m", "anchor");
  assert.deepEqual(guard().refusals, []);
  fs.appendFileSync(anchor, "# planted\n");
  assert.match(guard().refusals[0], /not committed/);
});
