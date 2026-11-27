"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");

const {
  MIGRATION_ID, formatReport, parseArgs, run, NOW, tempDir, ledgerName, RUN_ID, fakeFirestore, T0, stage, seed, runWith, DRY_COUNTS, P, fakeAdmin, main,
} = require("./unsubscribe-legacy-guides.fixtures");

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
  assert.deepEqual([runDoc.owner_order_id, runDoc.owner_order_commit, runDoc.families], [null, null, []]);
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
  assert.match(printed, /compared 5 Todos against the snapshot, 1 changed, 0 gone/);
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

test("verify lists Todos gone from the snapshot for judgment, scoped to --family, and says when no snapshot was given", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  await runWith(fake, ["--snapshot-out", file]);
  await runWith(fake, ["--apply"]);
  fake.store.delete("family/f1/todos/custom-1");
  fake.store.delete("family/f3/todos/custom-2");
  const all = await runWith(fake, ["--verify", RUN_ID, "--snapshot", file]);
  assert.deepEqual(all.report.failures, []);
  assert.deepEqual(all.report.snapshot.missing, [
    { path: "family/f1/todos/custom-1", custom: true },
    { path: "family/f3/todos/custom-2", custom: true },
  ]);
  assert.match(formatReport(parseArgs(["--verify", RUN_ID, ...P]), all.guard, all.report), /gone\tfamily\/f1\/todos\/custom-1\tcustom=true/);
  const scoped = await runWith(fake, ["--verify", RUN_ID, "--snapshot", file, "--family", "f2"]);
  assert.deepEqual(scoped.report.snapshot.missing, []);
  const bare = await runWith(fake, ["--verify", RUN_ID]);
  assert.match(formatReport(parseArgs(["--verify", RUN_ID, ...P]), bare.guard, bare.report), /no --snapshot: Todos outside the ledger were not compared/);
});

test("a run record that cannot be finalized names its run id", async () => {
  const fake = fakeFirestore(seed());
  fake.db.collection = ((collection) => (name) => {
    const ref = collection(name);
    if (name !== "migrations") return ref;
    return { ...ref, doc: (id) => {
      const migration = ref.doc(id);
      return { ...migration, collection: (child) => {
        const runs = migration.collection(child);
        return { ...runs, doc: (runId) => ({ ...runs.doc(runId), update: async () => { throw new Error("finalize failed"); } }) };
      } };
    } };
  })(fake.db.collection);
  await assert.rejects(runWith(fake, ["--apply"]), new RegExp(`finalize failed \\(run ${RUN_ID} could not be finalized`));
});

test("a --family that names no family is an error in dry run, apply and verify", async () => {
  const fake = fakeFirestore(seed());
  const dry = await runWith(fake, ["--family", "f1-typo"]);
  assert.equal(dry.failed, true);
  assert.deepEqual(dry.report.errors, [{ path: "family/f1-typo", message: "family not found (check the --family id)" }]);
  const applied = await runWith(fake, ["--apply", "--family", "f1-typo", "--family", "f2"]);
  assert.equal(applied.failed, true);
  assert.deepEqual([applied.report.counts.families, applied.report.counts.unsubscribed, applied.report.counts.errors], [1, 1, 1]);
  const verified = await runWith(fake, ["--verify", RUN_ID, "--family", "f1-typo"]);
  assert.equal(verified.failed, true);
  assert.match(verified.report.failures.join("\n"), /family\/f1-typo: family not found/);
});

test("verify with Todos to judge passes with exit 2 and a JUDGE line", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  await runWith(fake, ["--snapshot-out", file]);
  await runWith(fake, ["--apply"]);
  const clean = await runWith(fake, ["--verify", RUN_ID, "--snapshot", file]);
  assert.deepEqual([clean.failed, clean.judge], [false, false]);
  await fake.db.doc("family/f1/todos/custom-1").update({ title: "touched" });
  const touched = await runWith(fake, ["--verify", RUN_ID, "--snapshot", file]);
  assert.deepEqual([touched.failed, touched.judge], [false, true]);
  assert.match(formatReport(parseArgs(["--verify", RUN_ID, ...P]), touched.guard, touched.report), /^VERIFY\n.*\nJUDGE: /);
  const logs = [];
  const originalLog = console.log;
  console.log = (line) => logs.push(line);
  try {
    assert.equal(await main(["--verify", RUN_ID, "--snapshot", file, ...P], {}, { resolve: fakeAdmin(fake.db).resolve }), 2);
  } finally {
    console.log = originalLog;
  }
  assert.match(logs[0], /JUDGE: /);
  const gone = fakeFirestore(seed());
  gone.store.set("family/f3", { data: {}, version: 0 });
  const goneFile = path.join(tempDir("snap-"), "gone.json");
  await runWith(gone, ["--snapshot-out", goneFile]);
  await runWith(gone, ["--apply"]);
  gone.store.delete("family/f3/todos/custom-2");
  const goneResult = await runWith(gone, ["--verify", RUN_ID, "--snapshot", goneFile]);
  assert.deepEqual([goneResult.failed, goneResult.judge, goneResult.report.snapshot.changed.length, goneResult.report.snapshot.missing.length],
    [false, true, 0, 1]);
  await gone.db.doc("family/f1/guideSubscriptions/g2__c1").update({ active: true });
  const both = await runWith(gone, ["--verify", RUN_ID, "--snapshot", goneFile]);
  assert.deepEqual([both.failed, both.judge], [true, false]);
  assert.doesNotMatch(formatReport(parseArgs(["--verify", RUN_ID, ...P]), both.guard, both.report), /JUDGE/);
});

test("verify takes the run's --family scope and refuses a snapshot of another target", async () => {
  const fake = fakeFirestore(seed());
  const file = path.join(tempDir("snap-"), "s.json");
  await runWith(fake, ["--snapshot-out", file]);
  await runWith(fake, ["--apply", "--family", "f2"]);
  const scoped = await runWith(fake, ["--verify", RUN_ID]);
  assert.deepEqual(scoped.report.failures, []);
  const other = await runWith(fake, ["--verify", RUN_ID, "--family", "f1"]);
  assert.match(other.report.failures.join("\n"), /--family f1 is outside the run's families f2/);
  const foreign = path.join(tempDir("snap-"), "foreign.json");
  fs.writeFileSync(foreign, JSON.stringify({ target: { project: "parentodo-4e4c6", database: "parentodo-prod" }, todos: {} }));
  const mismatched = await runWith(fake, ["--verify", RUN_ID, "--snapshot", foreign]);
  assert.match(mismatched.report.failures.join("\n"), /the snapshot .* is of .*parentodo-prod/);
  const bare = path.join(tempDir("snap-"), "bare.json");
  fs.writeFileSync(bare, JSON.stringify({ todos: {} }));
  assert.equal((await runWith(fake, ["--verify", RUN_ID, "--snapshot", bare])).failed, true);
});

test("verify refuses a snapshot taken after the run, one of other families, and an empty one", async () => {
  const fake = fakeFirestore(seed());
  const early = path.join(tempDir("snap-"), "early.json");
  await runWith(fake, ["--snapshot-out", early]);
  const narrow = path.join(tempDir("snap-"), "narrow.json");
  await runWith(fake, ["--snapshot-out", narrow, "--family", "f1"]);
  await runWith(fake, ["--apply"]);
  const late = path.join(tempDir("snap-"), "late.json");
  await runWith(fake, ["--snapshot-out", late], { now: new Date(NOW.getTime() + 1000) });
  assert.deepEqual((await runWith(fake, ["--verify", RUN_ID, "--snapshot", early])).report.failures, []);
  assert.match((await runWith(fake, ["--verify", RUN_ID, "--snapshot", late])).report.failures.join("\n"), /not before the run started/);
  assert.match((await runWith(fake, ["--verify", RUN_ID, "--snapshot", narrow])).report.failures.join("\n"), /covers families f1, not the verify scope \(every family\)/);
  assert.deepEqual((await runWith(fake, ["--verify", RUN_ID, "--snapshot", narrow, "--family", "f1"])).report.failures, []);
  const empty = path.join(tempDir("snap-"), "empty.json");
  fs.writeFileSync(empty, JSON.stringify({ ...JSON.parse(fs.readFileSync(early, "utf8")), todos: {} }));
  const emptyResult = await runWith(fake, ["--verify", RUN_ID, "--snapshot", empty]);
  assert.deepEqual([emptyResult.failed, emptyResult.judge], [false, true]);
  assert.match(formatReport(parseArgs(["--verify", RUN_ID, ...P]), emptyResult.guard, emptyResult.report), /empty\tthe snapshot lists no Todos/);
  // started_at as Firestore stores it (a Timestamp), and a run record without one
  const runPath = `migrations/${MIGRATION_ID}/runs/${RUN_ID}`;
  fake.store.get(runPath).data.started_at = { toDate: () => new Date(NOW) };
  assert.deepEqual((await runWith(fake, ["--verify", RUN_ID, "--snapshot", early])).report.failures.filter((line) => /snapshot/.test(line)), []);
  assert.match((await runWith(fake, ["--verify", RUN_ID, "--snapshot", late])).report.failures.join("\n"), /not before the run started/);
  delete fake.store.get(runPath).data.started_at;
  assert.match((await runWith(fake, ["--verify", RUN_ID, "--snapshot", early])).report.failures.join("\n"), /has no valid started_at/);
});
