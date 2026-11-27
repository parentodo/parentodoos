#!/usr/bin/env node
"use strict";
// One-shot backfill before the Rules deploy (design section 5): a tombstone purgedFamilies/{familyId} { purged_at }
// for every lastParent family of an unfinished account deletion. Dry run by default; --apply writes. Idempotent: an
// existing tombstone is left as it is, so a rerun writes nothing. Deploy order: functions, this, then the Rules.
const { pendingSweepFamilies, parseArgs, openDatabase } = require("./family-id-tombstone-queries");

const USAGE = "usage: node scripts/tools/backfill-family-tombstones.js --project <project-id> [--database <name>]... [--apply]  (dry run without --apply)";

async function backfillDatabase(db, { apply, now }) {
  const familyIds = [...new Set((await pendingSweepFamilies(db)).map((row) => row.familyId))];
  const missing = [];
  for (const familyId of familyIds) {
    const ref = db.collection("purgedFamilies").doc(familyId);
    if ((await ref.get()).exists) continue;
    missing.push(familyId);
    if (apply) await ref.set({ purged_at: now }, { merge: true });
  }
  return { pending: familyIds.length, [apply ? "written" : "wouldWrite"]: missing };
}

async function run(options, dbFor, now = new Date()) {
  const report = {};
  for (const database of options.databases) report[database] = await backfillDatabase(dbFor(database), { apply: options.apply, now });
  return report;
}

async function main(argv) {
  const options = parseArgs(argv);
  if (options.help) return console.log(USAGE);
  const report = await run(options, (database) => openDatabase(options.project, database));
  console.log(JSON.stringify({ project: options.project, applied: options.apply, ...report }, null, 2));
  if (!options.apply) console.log("dry run: rerun with --apply to write the tombstones");
}

if (require.main === module) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(`${error.message}\n${USAGE}`);
    process.exit(1);
  });
}

module.exports = { backfillDatabase, run, USAGE };
