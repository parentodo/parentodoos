"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const backfill = require("./backfill-family-tombstones");
const { run } = backfill;
const check = require("./check-family-id-reuse");
const { parseArgs, LAST_APPLY_RULE } = require("./family-id-tombstone-queries");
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
const NOW = new Date("2026-11-27T00:00:00Z");
const options = (apply) => ({ project: "fake", databases: ["parentodo-dev"], apply });

test("the dry run writes nothing and lists every lastParent family of an unfinished deletion without a tombstone", async () => {
  const { db, writes } = fakeDb(seed());
  const report = await run(options(false), () => db, NOW);
  assert.deepEqual(writes, []);
  assert.deepEqual(report["parentodo-dev"], { pending: 3, wouldWrite: ["finished", "gone", "unflagged"], needsOwnerDecision: [] }, "purged == false is not trusted");
});

test("--apply writes exactly the missing tombstones, with purged_at and no recheck_after, and a rerun writes nothing", async () => {
  const { db, writes, store } = fakeDb(seed());
  const first = await run(options(true), () => db, NOW);
  assert.deepEqual(first["parentodo-dev"], { pending: 3, written: ["finished", "gone", "unflagged"], needsOwnerDecision: [] });
  assert.deepEqual(writes.map(({ path, data, options: opts }) => [path, data, opts]), [
    ["purgedFamilies/finished", { purged_at: NOW }, { merge: true }],
    ["purgedFamilies/gone", { purged_at: NOW }, { merge: true }],
    ["purgedFamilies/unflagged", { purged_at: NOW }, { merge: true }],
  ]);
  assert.deepEqual(store.purgedFamilies.get("already"), { purged_at: PURGED_AT }, "an existing tombstone is not rewritten");

  const again = await run(options(true), () => db, new Date(NOW.getTime() + 60000));
  assert.deepEqual(again["parentodo-dev"], { pending: 3, written: [], needsOwnerDecision: [] });
  assert.equal(writes.length, 3, "the rerun changed nothing");
});

test("each database is backfilled through its own injected db", async () => {
  const dbs = { "parentodo-dev": fakeDb(seed()), "parentodo-prod": fakeDb({}) };
  const report = await run({ project: "fake", databases: ["parentodo-dev", "parentodo-prod"], apply: true }, (name) => dbs[name].db, NOW);
  assert.deepEqual(report["parentodo-prod"], { pending: 0, written: [], needsOwnerDecision: [] });
  assert.equal(dbs["parentodo-prod"].writes.length, 0);
});

test("--project is required, there is no default project, and the dry run is the default", () => {
  assert.throws(() => parseArgs([]), /--project is required/);
  assert.throws(() => parseArgs(["--apply"]), /--project is required/);
  assert.throws(() => parseArgs(["--project", "--apply"]), /--project needs a project ID, got "--apply"/, "a flag is not a project ID");
  assert.deepEqual(parseArgs(["--project", "p"]), { project: "p", databases: ["parentodo-dev", "parentodo-prod"], apply: false, help: false });
  assert.equal(parseArgs(["--project", "p", "--apply"]).apply, true);
});

const rebornBeforeDeploy = () => ({
  accountDeletions: {
    u: { database_done: false, families: { f1: { case: "lastParent", purged: true }, f2: { case: "lastParent", purged: true } } },
    w: { database_done: false, families: { f3: { case: "lastParent", purged: false } } },
  },
  family: { f1: { created_by: "former", created_at: new Date("2026-11-20T00:00:00Z") }, f3: { created_by: "w" } },
});
const liveNow = [{ familyId: "f1", uid: "u", purged: true }, { familyId: "f3", uid: "w", purged: false }];

test("F1: a family that exists now at a pending ID gets no tombstone and is listed for the owner, by the check and the backfill", async () => {
  const { db, writes, store } = fakeDb(rebornBeforeDeploy());
  const applied = await run(options(true), () => db, NOW);
  assert.deepEqual(applied["parentodo-dev"].written, ["f2"], "only the gone family is tombstoned");
  assert.deepEqual(writes.map(({ path }) => path), ["purgedFamilies/f2"]);
  assert.equal(store.purgedFamilies.has("f1"), false, "the live family's ID is not tombstoned");
  assert.deepEqual(applied["parentodo-dev"].needsOwnerDecision, liveNow);

  const fresh = fakeDb(rebornBeforeDeploy()).db;
  assert.deepEqual((await run(options(false), () => fresh, NOW))["parentodo-dev"], { pending: 3, wouldWrite: ["f2"], needsOwnerDecision: liveNow });
  const checked = await check.run({ databases: ["parentodo-dev"] }, () => fresh);
  assert.deepEqual(checked["parentodo-dev"].pendingLiveNow, liveNow, "the check flags every pending ID whose family exists now");
});

for (const apply of [false, true]) {
  test(`F1: the backfill exits 2 and names the IDs when a pending family exists now (${apply ? "--apply" : "dry run"})`, async () => {
    const { db } = fakeDb(rebornBeforeDeploy());
    const out = [];
    const errors = [];
    const { log, error } = console;
    console.log = (line) => out.push(line);
    console.error = (line) => errors.push(line);
    let code;
    try {
      code = await backfill.main(["--project", "fake", "--database", "parentodo-dev", ...(apply ? ["--apply"] : [])], () => db);
    } finally {
      Object.assign(console, { log, error });
    }
    assert.equal(code, 2);
    assert.match(out.join("\n"), /"needsOwnerDecision"/, "the report is printed before the exit");
    const stderr = errors.join("\n");
    assert.match(stderr, /parentodo-dev: f1 \(uid u, purged true\): if it does not name the deleting uid, its account deletion's final pass deletes it/);
    assert.match(stderr, /parentodo-dev: f3 \(uid w, purged false\): step 5 of its account deletion purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past/);
    assert.doesNotMatch(stderr, /purged false\)[^\n]*final pass deletes/, "a purged false row never claims the final pass deletes it");
    assert.match(errors.join("\n"), /stop and ask the owner/);
  });
}

test("F1: the backfill exits 0 when no pending family exists now", async () => {
  const { db } = fakeDb(seed());
  const { log } = console;
  console.log = () => {};
  try {
    assert.equal(await backfill.main(["--project", "fake", "--database", "parentodo-dev"], () => db), 0);
  } finally {
    console.log = log;
  }
});

const CLI = path.join(__dirname, "backfill-family-tombstones.js");
const PRELOAD = path.join(__dirname, "family-id-tombstone-cli-fake.js");
function spawnCli(args, seeds) {
  return spawnSync(process.execPath, ["--require", PRELOAD, CLI, ...args], {
    encoding: "utf8",
    env: { ...process.env, FAMILY_ID_TOMBSTONE_SEEDS: JSON.stringify(seeds) },
  });
}
const livePending = () => ({
  accountDeletions: { b: { database_done: false, families: { f: { case: "lastParent", purged: true } } } },
  family: { f: { created_by: "x" } },
});
const cleanPending = () => ({ accountDeletions: { a: { database_done: false, families: { g: { case: "lastParent", purged: true } } } } });

test("the real CLI process exits 2 on a live pending family in a dry run, and 0 when there is none", () => {
  const live = spawnCli(["--project", "fake", "--database", "parentodo-dev"], { "parentodo-dev": livePending() });
  assert.equal(live.status, 2, live.stderr);
  assert.match(live.stderr, /parentodo-dev: f \(uid b, purged true\)/);
  assert.match(live.stdout, /"applied": false/);
  const clean = spawnCli(["--project", "fake", "--database", "parentodo-dev"], { "parentodo-dev": cleanPending() });
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.stdout, /"wouldWrite": \[\n\s+"g"/);
});

test("a live family only in the second default database (prod) still exits 2 and names prod", async () => {
  const dbs = { "parentodo-dev": fakeDb(cleanPending()), "parentodo-prod": fakeDb(livePending()) };
  const errors = [];
  const { log, error } = console;
  console.log = () => {};
  console.error = (line) => errors.push(line);
  let code;
  try {
    code = await backfill.main(["--project", "fake"], (name) => dbs[name].db);
  } finally {
    Object.assign(console, { log, error });
  }
  assert.equal(code, 2);
  assert.match(errors.join("\n"), /parentodo-prod: f \(uid b, purged true\)/);
  assert.doesNotMatch(errors.join("\n"), /parentodo-dev:/);
});

test("P2: a family an old-instance purge deletes after the backfill read it gets its tombstone on a rerun", async () => {
  const { db, store } = fakeDb({
    accountDeletions: { u: { database_done: false, families: { F: { case: "lastParent", purged: false } } } },
    family: { F: { created_by: "u", deleted_at: new Date("2026-11-26T23:00:00Z") } },
  });
  const first = await run(options(true), () => db, NOW);
  assert.deepEqual(first["parentodo-dev"], { pending: 1, written: [], needsOwnerDecision: [{ familyId: "F", uid: "u", purged: false }] });
  store.family.delete("F");
  assert.equal(store.purgedFamilies?.has("F") ?? false, false, "the old purge finished with no tombstone");
  const rerun = await run(options(true), () => db, NOW);
  assert.deepEqual(rerun["parentodo-dev"], { pending: 1, written: ["F"], needsOwnerDecision: [] });
  assert.equal(store.purgedFamilies.has("F"), true);
});

test("the usage texts give each purged flag its own outcome and say when to rerun", () => {
  for (const usage of [backfill.USAGE, check.USAGE]) {
    assert.match(usage, /purged true: if it does not name the deleting uid, its account deletion's final pass deletes it with everything under it; if it does, [^\n]*stop and ask the owner\./);
    assert.match(usage, /purged false: step 5 of its account deletion purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past; otherwise step 5 fails with family_purge_not_eligible and retries, and the final pass does not run while it fails\./);
    assert.doesNotMatch(usage, /created again; the final pass|if it was created again/, "no outcome is predicted from who created the family");
    assert.match(usage, /after the Rules deploy/i);
    assert.ok(usage.includes(LAST_APPLY_RULE), "both usage texts carry the 540 s rule for the last --apply run");
    assert.match(LAST_APPLY_RULE, /last backfill --apply run that exits 0 must start at least 540 s after the Functions deploy has finished: deleteAccount and the account deletion sweep have timeoutSeconds 540/);
    assert.match(usage, /purgedNoTombstone/);
  }
  assert.match(backfill.USAGE, /Rerun with --apply until it exits 0\./);
  assert.match(check.USAGE, /Exit 2 when any pendingLiveNow, purgedNoTombstone or reborn row exists, and 0 only when all three are empty/);
});

test("parseArgs refuses an option-looking --database and a blank --project", () => {
  assert.throws(() => parseArgs(["--project", "p", "--database", "--apply"]), /--database needs a name, got "--apply"/);
  assert.throws(() => parseArgs(["--project", "p", "--database", "--project"]), /--database needs a name, got "--project"/);
  assert.throws(() => parseArgs(["--project", "p", "--database"]), /--database needs a name, got null/);
  assert.throws(() => parseArgs(["--project", "p", "--database", " "]), /--database needs a name/);
  assert.throws(() => parseArgs(["--project", " "]), /--project needs a project ID, got " "/);
  assert.throws(() => parseArgs(["--project", "\t"]), /--project needs a project ID/);
  assert.throws(() => parseArgs(["--project", "-h"]), /--project needs a project ID, got "-h"/);
  assert.deepEqual(parseArgs(["--help"]), { project: null, databases: ["parentodo-dev", "parentodo-prod"], apply: false, help: true });
  assert.deepEqual(parseArgs(["--project", "p", "--database", "parentodo-prod"]).databases, ["parentodo-prod"]);
});

test("A3: the purged false text follows the family's state, so a family created again whose last parent left is purged by step 5", async () => {
  const { familyHardDeleteEligibility } = require("../../functions/src/lifecycle-retention");
  const left = new Date("2026-11-26T11:00:00Z");
  const createdAgainThenLeft = {
    id: "F", created_by: "x", user_ids: [], active_parent_user_ids: [], archived_parent_user_ids: ["x"],
    created_at: new Date("2020-01-01T00:00:00Z"), deleted_at: left, scheduled_hard_delete_at: left, deletion_requested_by: "x",
  };
  assert.equal(familyHardDeleteEligibility(createdAgainThenLeft, NOW).eligible, true, "step 5's purgeFamily purges it");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, active_parent_user_ids: ["x"] }, NOW).reason, "active_parents_remaining");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, scheduled_hard_delete_at: new Date("2026-12-27T00:00:00Z") }, NOW).reason, "not_due");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, deleted_at: null }, NOW).reason, "missing_deleted_at");
  const { LIVE_NOW_OUTCOME } = require("./family-id-tombstone-queries");
  assert.match(LIVE_NOW_OUTCOME.false, /purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past/);
  assert.doesNotMatch(LIVE_NOW_OUTCOME.false, /created again/);

  const { db } = fakeDb({ accountDeletions: { x: { database_done: false, families: { F: { case: "lastParent", purged: false } } } }, family: { F: createdAgainThenLeft } });
  const errors = [];
  const { log, error } = console;
  console.log = () => {};
  console.error = (line) => errors.push(line);
  try {
    assert.equal(await backfill.main(["--project", "fake", "--database", "parentodo-dev"], () => db), 2);
  } finally {
    Object.assign(console, { log, error });
  }
  assert.match(errors.join("\n"), /F \(uid x, purged false\): step 5 of its account deletion purges it, whoever created it/);
});
