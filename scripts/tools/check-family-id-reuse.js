#!/usr/bin/env node
"use strict";
// Read-only owner check before the family ID tombstone deploy, per database:
// (a) pre-deploy: lastParent families of unfinished account deletions (the backfill's set; 0 means skip the backfill)
//     pendingLiveNow: those whose family/{id} exists now (the backfill skips them and exits 2; ask the owner)
// (b) reborn: families whose ID has a purgedFamilies tombstone and a created_at later than its purged_at
const { pendingSweepFamilies, liveNowRows, rebornFamilies, parseArgs, openDatabase } = require("./family-id-tombstone-queries");

const USAGE = [
  "usage: node scripts/tools/check-family-id-reuse.js --project <project-id> [--database <name>]...",
  "  Read-only. Default databases parentodo-dev and parentodo-prod. Per database it prints:",
  "  pendingSweepFamilies, pendingFlaggedPurged, pendingFamilyIds: the backfill's set (0 everywhere: skip the backfill).",
  "  pendingLiveNow: entries of that set whose family/{id} exists now, with uid and purged flag. Any entry means stop",
  "  the deploy and ask the owner; the backfill skips them and exits 2, and their final pass would delete them.",
  "  reborn: families whose tombstone's purged_at is earlier than their created_at.",
].join("\n");

async function checkDatabase(db) {
  const pending = await pendingSweepFamilies(db);
  return {
    pendingSweepFamilies: pending.length,
    pendingFlaggedPurged: pending.filter((row) => row.purged).length,
    pendingFamilyIds: pending.map((row) => row.familyId),
    pendingLiveNow: liveNowRows(pending),
    reborn: await rebornFamilies(db),
  };
}

async function run(options, dbFor) {
  const report = {};
  for (const database of options.databases) report[database] = await checkDatabase(dbFor(database));
  return report;
}

async function main(argv) {
  const options = parseArgs(argv);
  if (options.help) return console.log(USAGE);
  if (options.apply) throw new Error("this check is read-only; it takes no --apply");
  const report = await run(options, (database) => openDatabase(options.project, database));
  console.log(JSON.stringify({ project: options.project, ...report }, null, 2));
}

if (require.main === module) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(`${error.message}\n${USAGE}`);
    process.exit(1);
  });
}

module.exports = { checkDatabase, run, USAGE };
