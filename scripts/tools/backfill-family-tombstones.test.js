"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { run } = require("./backfill-family-tombstones");
const { parseArgs } = require("./family-id-tombstone-queries");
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
  assert.deepEqual(report["parentodo-dev"], { pending: 3, wouldWrite: ["gone", "unflagged"] }, "purged == false is not trusted");
});

test("--apply writes exactly the missing tombstones, with purged_at and no recheck_after, and a rerun writes nothing", async () => {
  const { db, writes, store } = fakeDb(seed());
  const first = await run(options(true), () => db, NOW);
  assert.deepEqual(first["parentodo-dev"], { pending: 3, written: ["gone", "unflagged"] });
  assert.deepEqual(writes.map(({ path, data, options: opts }) => [path, data, opts]), [
    ["purgedFamilies/gone", { purged_at: NOW }, { merge: true }],
    ["purgedFamilies/unflagged", { purged_at: NOW }, { merge: true }],
  ]);
  assert.deepEqual(store.purgedFamilies.get("already"), { purged_at: PURGED_AT }, "an existing tombstone is not rewritten");

  const again = await run(options(true), () => db, new Date(NOW.getTime() + 60000));
  assert.deepEqual(again["parentodo-dev"], { pending: 3, written: [] });
  assert.equal(writes.length, 2, "the rerun changed nothing");
});

test("each database is backfilled through its own injected db", async () => {
  const dbs = { "parentodo-dev": fakeDb(seed()), "parentodo-prod": fakeDb({}) };
  const report = await run({ project: "fake", databases: ["parentodo-dev", "parentodo-prod"], apply: true }, (name) => dbs[name].db, NOW);
  assert.deepEqual(report["parentodo-prod"], { pending: 0, written: [] });
  assert.equal(dbs["parentodo-prod"].writes.length, 0);
});

test("--project is required, there is no default project, and the dry run is the default", () => {
  assert.throws(() => parseArgs([]), /--project is required/);
  assert.throws(() => parseArgs(["--apply"]), /--project is required/);
  assert.deepEqual(parseArgs(["--project", "p"]), { project: "p", databases: ["parentodo-dev", "parentodo-prod"], apply: false, help: false });
  assert.equal(parseArgs(["--project", "p", "--apply"]).apply, true);
});
