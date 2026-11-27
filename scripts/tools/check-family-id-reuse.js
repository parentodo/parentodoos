#!/usr/bin/env node
"use strict";
const { LIVE_NOW_OUTCOME, pendingSweepFamilies, liveNowRows, rebornFamilies, parseArgs, openDatabase } = require("./family-id-tombstone-queries");

const USAGE = [
  "usage: node scripts/tools/check-family-id-reuse.js --project <project-id> [--database <name>]...",
  "  Read-only. Default databases parentodo-dev and parentodo-prod. Per database it prints:",
  "  pendingSweepFamilies, pendingFlaggedPurged, pendingFamilyIds: the backfill's set (0 everywhere: skip the backfill).",
  "  pendingLiveNow: entries of that set whose family/{id} exists now, with uid and purged flag. Any entry means stop",
  "  the deploy and ask the owner; the backfill skips them and exits 2.",
  `  purged true: ${LIVE_NOW_OUTCOME.true}.`,
  `  purged false: ${LIVE_NOW_OUTCOME.false}.`,
  "  reborn: families at a tombstoned ID with no deleted_at (a family in its 30-day wait or mid-purge has one), or with",
  "  a created_at later than the tombstone's purged_at. created_at is chosen by the client, so it never clears a row.",
  "  Run it again after the Rules deploy; any pendingLiveNow or reborn entry then means ask the owner.",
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
