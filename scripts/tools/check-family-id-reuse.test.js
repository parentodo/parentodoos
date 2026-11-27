"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { run } = require("./check-family-id-reuse");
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
    pendingSweepFamilies: 3, pendingFlaggedPurged: 2, pendingFamilyIds: ["already", "gone", "unflagged"], pendingLiveNow: [], reborn: [],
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
