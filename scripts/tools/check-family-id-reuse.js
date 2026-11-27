#!/usr/bin/env node
"use strict";
// Read-only owner check before the family ID tombstone deploy, per database:
// (a) pre-deploy: lastParent families of unfinished account deletions (the backfill's set; 0 means skip the backfill)
// (b) reborn: families whose ID has a purgedFamilies tombstone and a created_at later than its purged_at
const { pendingSweepFamilies, rebornFamilies, parseArgs, openDatabase } = require("./family-id-tombstone-queries");

const USAGE = "usage: node scripts/tools/check-family-id-reuse.js --project <project-id> [--database <name>]...  (read-only; default databases parentodo-dev and parentodo-prod)";

async function checkDatabase(db) {
  const pending = await pendingSweepFamilies(db);
  return {
    pendingSweepFamilies: pending.length,
    pendingFlaggedPurged: pending.filter((row) => row.purged).length,
    pendingFamilyIds: pending.map((row) => row.familyId),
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
