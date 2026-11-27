#!/usr/bin/env node
"use strict";
const {
  LIVE_NOW_OUTCOME, LAST_APPLY_RULE, ROLLOUT_WAIT_SECONDS, lastParentRows, pendingRows, liveNowRows, purgedNoTombstoneRows, rebornFamilies, parseArgs,
  openDatabase,
} = require("./family-id-tombstone-queries");

const USAGE = [
  "usage: node scripts/tools/check-family-id-reuse.js --project <project-id> [--database <name>]...",
  "  Read-only. Default databases parentodo-dev and parentodo-prod. Per database it prints:",
  "  pendingSweepFamilies, pendingFlaggedPurged, pendingFamilyIds: the lastParent entries of unfinished account deletions.",
  "  pendingLiveNow: entries of that set whose family/{id} exists now, with uid and purged flag.",
  `  purged true: ${LIVE_NOW_OUTCOME.true}.`,
  `  purged false: ${LIVE_NOW_OUTCOME.false}.`,
  "  purgedNoTombstone: lastParent entries of any account deletion fence whose family/{id} is gone and that have no",
  "  tombstone. Such an ID can be created again; the backfill writes its tombstone.",
  "  reborn: families at a tombstoned ID with no deleted_at (a family in its 30-day wait or mid-purge has one), or with",
  "  a created_at later than the tombstone's purged_at. created_at is chosen by the client, so it never clears a row.",
  "  Exit 2 when any pendingLiveNow, purgedNoTombstone or reborn row exists, and 0 only when all three are empty.",
  "  Before the Rules deploy, purgedNoTombstone rows mean run the backfill, and pendingLiveNow or reborn rows mean stop the",
  `  deploy and ask the owner. Skip the backfill only if a check run that started at least ${ROLLOUT_WAIT_SECONDS} s after the`,
  `  Functions deploy finished (deleteAccount and the sweep have timeoutSeconds ${ROLLOUT_WAIT_SECONDS}) shows no purgedNoTombstone row.`,
  `  ${LAST_APPLY_RULE}`,
  "  Run it again after the Rules deploy; it must exit 0, and any row then means stop and ask the owner.",
].join("\n");

async function checkDatabase(db) {
  const rows = await lastParentRows(db);
  const pending = pendingRows(rows);
  return {
    pendingSweepFamilies: pending.length,
    pendingFlaggedPurged: pending.filter((row) => row.purged).length,
    pendingFamilyIds: pending.map((row) => row.familyId),
    pendingLiveNow: liveNowRows(rows),
    purgedNoTombstone: purgedNoTombstoneRows(rows),
    reborn: await rebornFamilies(db),
  };
}

async function run(options, dbFor) {
  const report = {};
  for (const database of options.databases) report[database] = await checkDatabase(dbFor(database));
  return report;
}

function findingLines(database, { pendingLiveNow, purgedNoTombstone, reborn }) {
  return [
    ...pendingLiveNow.map(({ familyId, uid, purged }) => `${database}: pendingLiveNow ${familyId} (uid ${uid}, purged ${purged}): ${LIVE_NOW_OUTCOME[purged]}`),
    ...purgedNoTombstone.map(({ familyId, uid, purged, finished }) => `${database}: purgedNoTombstone ${familyId} (uid ${uid}, purged ${purged}, finished ${finished})`),
    ...reborn.map(({ familyId, reasons }) => `${database}: reborn ${familyId} (${reasons.join(", ")})`),
  ];
}

async function main(argv, dbFor = (database, project) => openDatabase(project, database)) {
  const options = parseArgs(argv);
  if (options.help) {
    console.log(USAGE);
    return 0;
  }
  if (options.apply) throw new Error("this check is read-only; it takes no --apply");
  const report = await run(options, (database) => dbFor(database, options.project));
  console.log(JSON.stringify({ project: options.project, ...report }, null, 2));
  const findings = Object.entries(report).flatMap(([database, result]) => findingLines(database, result));
  if (!findings.length) return 0;
  for (const line of findings) console.error(line);
  console.error("purgedNoTombstone before the Rules deploy: run the backfill. Any other row, or any row after it: stop and ask the owner");
  return 2;
}

if (require.main === module) {
  main(process.argv.slice(2)).then((code) => { process.exitCode = code; }, (error) => {
    console.error(`${error.message}\n${USAGE}`);
    process.exit(1);
  });
}

module.exports = { checkDatabase, run, main, USAGE };
