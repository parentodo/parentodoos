"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const check = require("./check-family-id-reuse");
const backfill = require("./backfill-family-tombstones");
const { run } = check;
const { fakeDb } = require("./family-id-tombstone-fake-db");

const PURGED_AT = new Date("2026-11-01T00:00:00Z");
function seed() {
  return {
    accountDeletions: {
      pending: { database_done: false, families: {
        gone: { case: "lastParent", purged: true, member_ids: ["m"] },
        unflagged: { case: "lastParent", purged: false, member_ids: ["m"] },
        kept: { case: "shared", purged: false, member_ids: ["m"] },
      } },
      tombstoned: { database_done: false, families: { already: { case: "lastParent", purged: true } } },
      done: { database_done: true, families: {} },
      doneStale: { database_done: true, families: { finished: { case: "lastParent", purged: true } } },
    },
    purgedFamilies: { already: { purged_at: PURGED_AT } },
  };
}
const ts = (iso) => ({ toMillis: () => Date.parse(iso) });

test("the pre-deploy check counts the backfill's set per database and reports how many carry purged == true", async () => {
  const { db } = fakeDb(seed(), { readOnly: true });
  const report = await run({ databases: ["parentodo-dev"] }, () => db);
  assert.deepEqual(report["parentodo-dev"], {
    pendingSweepFamilies: 3,
    pendingFlaggedPurged: 2,
    pendingFamilyIds: ["already", "gone", "unflagged"],
    pendingLiveNow: [],
    purgedNoTombstone: [
      { familyId: "finished", uid: "doneStale", purged: true, finished: true },
      { familyId: "gone", uid: "pending", purged: true, finished: false },
      { familyId: "unflagged", uid: "pending", purged: false, finished: false },
    ],
    reborn: [],
    danglingUserLinks: [],
  });
});

test("the reborn check lists a family created after its tombstone's purged_at, and not one created before it", async () => {
  const { db } = fakeDb({
    purgedFamilies: { reborn: { purged_at: ts("2026-11-01T00:00:00Z") }, stale: { purged_at: ts("2026-11-01T00:00:00Z") }, gone: { purged_at: ts("2026-11-01T00:00:00Z") } },
    family: {
      reborn: { created_at: ts("2026-11-02T00:00:00Z"), deleted_at: ts("2026-11-03T00:00:00Z") },
      stale: { created_at: ts("2026-10-01T00:00:00Z"), deleted_at: ts("2026-10-02T00:00:00Z") },
      unrelated: { created_at: ts("2026-11-03T00:00:00Z") },
    },
  }, { readOnly: true });
  const report = await run({ databases: ["parentodo-prod"] }, () => db);
  assert.deepEqual(report["parentodo-prod"].reborn, [
    { familyId: "reborn", purgedAt: "2026-11-01T00:00:00.000Z", createdAt: "2026-11-02T00:00:00.000Z", reasons: ["created_at after purged_at"] },
  ]);
});

test("the reborn check does not trust created_at: a live family at a tombstone with no deleted_at is listed, back-dated or not", async () => {
  const { db } = fakeDb({
    purgedFamilies: {
      backdated: { purged_at: ts("2026-11-26T03:00:00Z"), recheck_after: ts("2026-11-27T03:00:00Z") },
      undated: { purged_at: ts("2026-11-26T03:00:00Z") },
      waiting: { purged_at: ts("2026-11-26T03:00:00Z") },
    },
    family: {
      backdated: { created_by: "forger", created_at: ts("2020-01-01T00:00:00Z") },
      undated: { created_by: "forger" },
      waiting: { created_by: "u", created_at: ts("2026-01-01T00:00:00Z"), deleted_at: ts("2026-10-20T00:00:00Z") },
    },
  }, { readOnly: true });
  const report = await run({ databases: ["parentodo-dev"] }, () => db);
  assert.deepEqual(report["parentodo-dev"].reborn, [
    { familyId: "backdated", purgedAt: "2026-11-26T03:00:00.000Z", createdAt: "2020-01-01T00:00:00.000Z", reasons: ["no deleted_at"] },
    { familyId: "undated", purgedAt: "2026-11-26T03:00:00.000Z", createdAt: null, reasons: ["no deleted_at"] },
  ], "a family in its wait or mid-purge has deleted_at and is not listed");
});

test("read-only: every write call of the injected db throws and none is reached", async () => {
  const { db } = fakeDb({ ...seed(), family: { already: { created_at: ts("2026-12-01T00:00:00Z") } } }, { readOnly: true });
  const report = await run({ databases: ["parentodo-dev", "parentodo-prod"] }, () => db);
  assert.equal(report["parentodo-dev"].reborn.length, 1);
});

test("read-only: neither the check nor its query module names a write call", () => {
  for (const name of ["check-family-id-reuse.js", "family-id-tombstone-queries.js"]) {
    const source = fs.readFileSync(path.join(__dirname, name), "utf8");
    assert.doesNotMatch(source, /\.(set|update|delete|create|add|commit|batch|runTransaction|recursiveDelete|bulkWriter)\(/, name);
    assert.doesNotMatch(source, /require\([^)]*backfill/, `${name} does not load the backfill`);
  }
});

async function captured(fn) {
  const out = [];
  const err = [];
  const { log, error } = console;
  console.log = (line) => out.push(line);
  console.error = (line) => err.push(line);
  try {
    return { code: await fn(), stdout: out.join("\n"), stderr: err.join("\n") };
  } finally {
    Object.assign(console, { log, error });
  }
}
const DEV = ["--project", "fake", "--database", "parentodo-dev"];

test("A1: an old revision purges after the last --apply read it; the check lists the ID under purgedNoTombstone and exits 2, and a backfill rerun clears it", async () => {
  const { db, store } = fakeDb({ accountDeletions: { a: { database_done: false, families: { g: { case: "lastParent", purged: true } } } } });
  const applied = await captured(() => backfill.main([...DEV, "--apply"], () => db));
  assert.equal(applied.code, 0);
  store.accountDeletions.set("late", { database_done: false, families: { L: { case: "lastParent", purged: true } } });
  assert.equal(store.purgedFamilies.has("L"), false, "the old revision's purge wrote no tombstone");
  assert.deepEqual((await run({ databases: ["parentodo-dev"] }, () => db))["parentodo-dev"].purgedNoTombstone,
    [{ familyId: "L", uid: "late", purged: true, finished: false }], "the check's report names the untombstoned purged ID");

  const after = await captured(() => check.main(DEV, () => db));
  assert.equal(after.code, 2, "the post-Rules check does not pass an untombstoned purged ID");
  assert.deepEqual(JSON.parse(after.stdout)["parentodo-dev"].purgedNoTombstone, [{ familyId: "L", uid: "late", purged: true, finished: false }]);
  assert.match(after.stderr, /parentodo-dev: purgedNoTombstone L \(uid late, purged true, finished false\)/);

  const rerun = await captured(() => backfill.main([...DEV, "--apply"], () => db));
  assert.equal(rerun.code, 0);
  assert.deepEqual(JSON.parse(rerun.stdout)["parentodo-dev"].written, ["L"]);
  assert.equal((await captured(() => check.main(DEV, () => db))).code, 0, "clean once L has its tombstone");
});

test("a finished fence's lastParent entry: a gone family is listed and tombstoned, a live one is neither", async () => {
  const seedFinished = () => ({
    accountDeletions: { d: { database_done: true, families: { goneF: { case: "lastParent", purged: true }, liveF: { case: "lastParent", purged: true } } } },
    family: { liveF: { created_by: "x", deleted_at: PURGED_AT } },
  });
  const checked = await run({ databases: ["parentodo-dev"] }, () => fakeDb(seedFinished(), { readOnly: true }).db);
  assert.deepEqual(checked["parentodo-dev"].purgedNoTombstone, [{ familyId: "goneF", uid: "d", purged: true, finished: true }]);
  assert.deepEqual(checked["parentodo-dev"].pendingLiveNow, [], "a finished deletion sweeps nothing more");
  const { db, writes } = fakeDb(seedFinished());
  const report = await backfill.run({ databases: ["parentodo-dev"], apply: true }, () => db, PURGED_AT);
  assert.deepEqual(report["parentodo-dev"].written, ["goneF"]);
  assert.deepEqual(writes.map(({ path: written }) => written), ["purgedFamilies/goneF"], "the live family's ID gets no tombstone");
});

const ROW_KINDS = {
  pendingLiveNow: { accountDeletions: { b: { database_done: false, families: { f: { case: "lastParent", purged: false } } } }, family: { f: { created_by: "b", deleted_at: PURGED_AT } }, purgedFamilies: { f: { purged_at: PURGED_AT } } },
  purgedNoTombstone: { accountDeletions: { b: { database_done: false, families: { f: { case: "lastParent", purged: true } } } } },
  reborn: { family: { f: { created_by: "x" } }, purgedFamilies: { f: { purged_at: PURGED_AT } } },
  danglingUserLinks: { users: { u: { family_id: "f", member_id: "m" } } },
};
const CLEAN = { accountDeletions: { b: { database_done: false, families: { f: { case: "lastParent", purged: true } } } }, purgedFamilies: { f: { purged_at: PURGED_AT } } };

for (const [kind, seeded] of Object.entries(ROW_KINDS)) {
  test(`the check exits 2 on a ${kind} row alone and names it`, async () => {
    const result = await captured(() => check.main(DEV, () => fakeDb(seeded, { readOnly: true }).db));
    assert.equal(result.code, 2);
    const report = JSON.parse(result.stdout)["parentodo-dev"];
    for (const other of Object.keys(ROW_KINDS)) assert.equal(report[other].length, other === kind ? 1 : 0, other);
    assert.match(result.stderr, new RegExp(`parentodo-dev: ${kind} f `));
  });
}

test("the check exits 0 only when every row list is empty, and --help exits 0", async () => {
  const clean = await captured(() => check.main(DEV, () => fakeDb(CLEAN, { readOnly: true }).db));
  assert.equal(clean.code, 0, clean.stderr);
  assert.equal(clean.stderr, "");
  assert.equal((await captured(() => check.main(["--help"], () => { throw new Error("no db for --help"); }))).code, 0);
});

test("the check exits 2 on a row only in the second default database (prod) and names prod", async () => {
  const dbs = { "parentodo-dev": fakeDb(CLEAN, { readOnly: true }), "parentodo-prod": fakeDb(ROW_KINDS.purgedNoTombstone, { readOnly: true }) };
  const result = await captured(() => check.main(["--project", "fake"], (name) => dbs[name].db));
  assert.equal(result.code, 2);
  assert.match(result.stderr, /parentodo-prod: purgedNoTombstone f /);
  assert.doesNotMatch(result.stderr, /parentodo-dev:/);
});

test("the real check CLI process exits 2 on any row and 0 on a clean database", () => {
  const spawnCheck = (seeds) => spawnSync(process.execPath, ["--require", path.join(__dirname, "family-id-tombstone-cli-fake.js"), path.join(__dirname, "check-family-id-reuse.js"), ...DEV], {
    encoding: "utf8",
    env: { ...process.env, FAMILY_ID_TOMBSTONE_SEEDS: JSON.stringify(seeds) },
  });
  for (const [kind, seeded] of Object.entries(ROW_KINDS)) {
    const result = spawnCheck({ "parentodo-dev": seeded });
    assert.equal(result.status, 2, `${kind}: ${result.stderr}`);
    assert.match(result.stderr, new RegExp(`parentodo-dev: ${kind} f `));
  }
  const clean = spawnCheck({ "parentodo-dev": CLEAN });
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.stdout, /"purgedNoTombstone": \[\]/);
});

test("residual: an old final pass deletes a family created again at a purged ID with no log line; the check lists the user still linked to it and exits 2", async () => {
  const afterOldFinalPass = {
    accountDeletions: { U: { database_done: true, families: {} } },
    users: { C: { family_id: "live", member_id: "m2" }, D: { family_id: null, member_id: null }, B: { family_id: "F", member_id: "m1" } },
    family: { live: { created_by: "C", deleted_at: null } },
  };
  const result = await captured(() => check.main(DEV, () => fakeDb(afterOldFinalPass, { readOnly: true }).db));
  assert.equal(result.code, 2, "the old final pass is not silent to the check");
  const report = JSON.parse(result.stdout)["parentodo-dev"];
  assert.deepEqual(report.danglingUserLinks, [{ familyId: "F", uid: "B", tombstoned: false }], "only the link to a missing family is listed");
  assert.deepEqual([report.pendingLiveNow, report.purgedNoTombstone, report.reborn], [[], [], []], "no other row sees it");
  assert.match(result.stderr, /parentodo-dev: danglingUserLinks F \(uid B, tombstoned false\)/);
});

test("a user linked to a missing family at a tombstoned ID is listed with tombstoned true", async () => {
  const seeded = { users: { A: { family_id: "live" }, B: { family_id: "F" } }, family: { live: { deleted_at: null } }, purgedFamilies: { F: { purged_at: PURGED_AT } } };
  const report = await run({ databases: ["parentodo-dev"] }, () => fakeDb(seeded, { readOnly: true }).db);
  assert.deepEqual(report["parentodo-dev"].danglingUserLinks, [{ familyId: "F", uid: "B", tombstoned: true }]);
});
