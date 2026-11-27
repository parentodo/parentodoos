#!/usr/bin/env node
"use strict";
const { LIVE_NOW_OUTCOME, pendingSweepFamilies, liveNowRows, parseArgs, openDatabase } = require("./family-id-tombstone-queries");

const USAGE = [
  "usage: node scripts/tools/backfill-family-tombstones.js --project <project-id> [--database <name>]... [--apply]",
  "  Dry run without --apply. Writes purgedFamilies/{id} { purged_at } for every lastParent family of an unfinished",
  "  account deletion that has no tombstone. Default databases parentodo-dev and parentodo-prod.",
  "  An ID whose family/{id} exists now gets no tombstone. It is listed under needsOwnerDecision with its deletion's",
  "  uid and purged flag, and the script exits 2, in a dry run too. Exit 2 means stop the deploy and ask the owner.",
  "  Skipping the tombstone does not save that family.",
  `  purged true: ${LIVE_NOW_OUTCOME.true}.`,
  `  purged false: ${LIVE_NOW_OUTCOME.false}.`,
  "  Rerun with --apply until it exits 0 before the Rules deploy: a purge still running on an old instance can delete",
  "  a family after this run read it, which leaves its ID with no tombstone. Exit 2 on a rerun still means stop and ask.",
  "  After the Rules deploy, rerun check-family-id-reuse.js.",
].join("\n");

async function backfillDatabase(db, { apply, now }) {
  const rows = await pendingSweepFamilies(db);
  const familyIds = [...new Set(rows.map((row) => row.familyId))];
  const missing = [];
  for (const familyId of new Set(rows.filter((row) => !row.liveNow).map((row) => row.familyId))) {
    const ref = db.collection("purgedFamilies").doc(familyId);
    if ((await ref.get()).exists) continue;
    missing.push(familyId);
    if (apply) await ref.set({ purged_at: now }, { merge: true });
  }
  return { pending: familyIds.length, [apply ? "written" : "wouldWrite"]: missing, needsOwnerDecision: liveNowRows(rows) };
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
