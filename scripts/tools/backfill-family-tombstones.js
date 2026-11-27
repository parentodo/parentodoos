#!/usr/bin/env node
"use strict";
const {
  LIVE_NOW_OUTCOME, LAST_APPLY_RULE, ROLLOUT_POINT_HOW, LOG_SEARCH_RULE, lastParentRows, pendingRows, liveNowRows, purgedNoTombstoneRows, parseArgs, openDatabase,
} = require("./family-id-tombstone-queries");

const USAGE = [
  "usage: node scripts/tools/backfill-family-tombstones.js --project <project-id> [--database <name>]... [--apply]",
  "  Dry run without --apply. Writes purgedFamilies/{id} { purged_at } for every lastParent entry of an account deletion",
  "  fence, finished or not, whose family/{id} is gone and has no tombstone (the check's purgedNoTombstone).",
  "  Default databases parentodo-dev and parentodo-prod.",
  "  An ID whose family/{id} exists now at an unfinished deletion gets no tombstone. It is listed under needsOwnerDecision",
  "  with its deletion's uid and purged flag, and the script exits 2, in a dry run too. Exit 2 means stop the deploy and",
  "  ask the owner. Skipping the tombstone does not save that family.",
  `  purged true: ${LIVE_NOW_OUTCOME.true}.`,
  `  purged false: ${LIVE_NOW_OUTCOME.false}.`,
  "  Rerun with --apply until it exits 0. Exit 2 on a rerun still means stop and ask.",
  `  ${ROLLOUT_POINT_HOW}`,
  `  ${LAST_APPLY_RULE}`,
  "  Only then deploy the Rules.",
  "  After the Rules deploy, rerun check-family-id-reuse.js. It must exit 0.",
  `  ${LOG_SEARCH_RULE}`,
].join("\n");

async function backfillDatabase(db, { apply, now }) {
  const rows = await lastParentRows(db);
  const missing = [...new Set(purgedNoTombstoneRows(rows).map((row) => row.familyId))];
  if (apply) {
    for (const familyId of missing) {
      const ref = db.collection("purgedFamilies").doc(familyId);
      if (!(await ref.get()).exists) await ref.set({ purged_at: now }, { merge: true });
    }
  }
  return {
    pending: new Set(pendingRows(rows).map((row) => row.familyId)).size,
    [apply ? "written" : "wouldWrite"]: missing,
    needsOwnerDecision: liveNowRows(rows),
  };
}

async function run(options, dbFor, now = new Date()) {
  const report = {};
  for (const database of options.databases) report[database] = await backfillDatabase(dbFor(database), { apply: options.apply, now });
  return report;
}

async function main(argv, dbFor = (database, project) => openDatabase(project, database)) {
  const options = parseArgs(argv);
  if (options.help) {
    console.log(USAGE);
    return 0;
  }
  const report = await run(options, (database) => dbFor(database, options.project));
  console.log(JSON.stringify({ project: options.project, applied: options.apply, ...report }, null, 2));
  if (!options.apply) console.log("dry run: rerun with --apply to write the tombstones");
  const undecided = Object.entries(report).filter(([, result]) => result.needsOwnerDecision.length);
  if (!undecided.length) return 0;
  console.error("needs owner decision: a family exists now at a pending ID, so it got no tombstone");
  for (const [database, { needsOwnerDecision }] of undecided) {
    for (const { familyId, uid, purged } of needsOwnerDecision) {
      console.error(`  ${database}: ${familyId} (uid ${uid}, purged ${purged}): ${LIVE_NOW_OUTCOME[purged]}`);
    }
  }
  console.error("stop and ask the owner before the Rules deploy");
  return 2;
}

if (require.main === module) {
  main(process.argv.slice(2)).then((code) => { process.exitCode = code; }, (error) => {
    console.error(`${error.message}\n${USAGE}`);
    process.exit(1);
  });
}

module.exports = { backfillDatabase, run, main, USAGE };
