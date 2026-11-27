"use strict";
const path = require("node:path");

const DEFAULT_DATABASES = ["parentodo-dev", "parentodo-prod"];

// One row per lastParent entry of every accountDeletions fence, finished or not.
async function lastParentRows(db) {
  const fences = await db.collection("accountDeletions").get();
  const rows = [];
  for (const fence of fences.docs) {
    const finished = fence.data()?.database_done === true;
    for (const [familyId, entry] of Object.entries(fence.data()?.families || {})) {
      if (entry?.case !== "lastParent") continue;
      const liveNow = (await db.collection("family").doc(familyId).get()).exists;
      const tombstoned = (await db.collection("purgedFamilies").doc(familyId).get()).exists;
      rows.push({ uid: fence.id, familyId, purged: entry.purged === true, finished, liveNow, tombstoned });
    }
  }
  return rows.sort((a, b) => a.familyId.localeCompare(b.familyId) || a.uid.localeCompare(b.uid));
}

const pendingRows = (rows) => rows.filter((row) => !row.finished);

const LIVE_NOW_OUTCOME = {
  true: "if it does not name the deleting uid, its account deletion's final pass deletes it with everything under it; if it does, the deletion reruns step 1 on it first and the outcome depends on its members, so stop and ask the owner",
  false: "step 5 of its account deletion purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past; otherwise step 5 fails with family_purge_not_eligible and retries, and the final pass does not run while it fails",
};

const liveNowRows = (rows) => pendingRows(rows).filter((row) => row.liveNow).map(({ familyId, uid, purged }) => ({ familyId, uid, purged }));

// A family/{id} only a purge deletes, so a gone family with no tombstone is a purged ID that can be created again.
const purgedNoTombstoneRows = (rows) => rows.filter((row) => !row.liveNow && !row.tombstoned)
  .map(({ familyId, uid, purged, finished }) => ({ familyId, uid, purged, finished }));

// An old revision's final pass deletes a family created again at a purged ID with no log line and leaves its users
// linked, so a user whose family_id names a missing family is the only sign left.
async function danglingUserLinks(db) {
  const users = await db.collection("users").get();
  const familyExists = {};
  const rows = [];
  for (const user of users.docs) {
    const familyId = user.data()?.family_id;
    if (typeof familyId !== "string" || !familyId) continue;
    if (!(familyId in familyExists)) familyExists[familyId] = (await db.collection("family").doc(familyId).get()).exists;
    if (familyExists[familyId]) continue;
    const tombstoned = (await db.collection("purgedFamilies").doc(familyId).get()).exists;
    rows.push({ familyId, uid: user.id, tombstoned });
  }
  return rows.sort((a, b) => a.familyId.localeCompare(b.familyId) || a.uid.localeCompare(b.uid));
}

const ROLLOUT_WAIT_SECONDS = 540;
const ROLLOUT_POINT = `the old Functions revisions of deleteAccount, the account deletion sweep and the daily deleted-family purge serve no instances, and at least ${ROLLOUT_WAIT_SECONDS} s have passed since the Functions deploy finished`;
const LAST_APPLY_RULE = `The last backfill --apply run that exits 0 must start only after ${ROLLOUT_POINT}. The ${ROLLOUT_WAIT_SECONDS} s timeoutSeconds of deleteAccount and the sweep is not enough on its own: Cloud Run does not stop an instance when a request times out, so an old instance can still purge a family without a tombstone. After that run, rerun check-family-id-reuse.js; it must exit 0 before the Rules deploy.`;
const ROLLOUT_POINT_HOW = 'How the owner sees that the old revisions serve no instances: step 1 of "Family ID tombstone 배포 순서" in docs/policies/operations/firebase-deploy.md.';
const LOG_SEARCH_RULE = "After the Rules deploy, also search the logs from the start of the Functions deploy for final_pass_family_present and deleted_user_dangling_family, as step 5 of that section says. Any hit means stop and ask the owner.";

const toMillis = (value) => (value?.toMillis ? value.toMillis() : value instanceof Date ? value.getTime() : null);

async function rebornFamilies(db) {
  const tombstones = await db.collection("purgedFamilies").get();
  const rows = [];
  const iso = (millis) => (millis == null ? null : new Date(millis).toISOString());
  for (const tombstone of tombstones.docs) {
    const family = await db.collection("family").doc(tombstone.id).get();
    if (!family.exists) continue;
    const purgedAt = toMillis(tombstone.data()?.purged_at);
    const createdAt = toMillis(family.data()?.created_at);
    const reasons = [];
    if (family.data()?.deleted_at == null) reasons.push("no deleted_at");
    if (purgedAt != null && createdAt != null && createdAt > purgedAt) reasons.push("created_at after purged_at");
    if (reasons.length) rows.push({ familyId: tombstone.id, purgedAt: iso(purgedAt), createdAt: iso(createdAt), reasons });
  }
  return rows;
}

function parseArgs(argv) {
  const options = { project: null, databases: [], apply: false, help: false };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--project") options.project = argv[++index] || null;
    else if (arg === "--database") options.databases.push(argv[++index]);
    else if (arg === "--apply") options.apply = true;
    else if (arg === "--dry-run") options.apply = false;
    else if (arg === "--help" || arg === "-h") options.help = true;
    else throw new Error(`unknown argument: ${arg}`);
  }
  if (!options.help && !options.project) throw new Error("--project is required (no default project)");
  const optionLike = (value) => !value?.trim() || value.startsWith("-");
  if (options.project != null && optionLike(options.project)) throw new Error(`--project needs a project ID, got ${JSON.stringify(options.project)}`);
  const badDatabase = options.databases.findIndex(optionLike);
  if (badDatabase >= 0) throw new Error(`--database needs a name, got ${JSON.stringify(options.databases[badDatabase] ?? null)}`);
  if (!options.databases.length) options.databases = [...DEFAULT_DATABASES];
  return options;
}

function openDatabase(project, database) {
  const fromFunctions = (name) => require(require.resolve(name, { paths: [path.join(__dirname, "../../functions")] }));
  const { initializeApp } = fromFunctions("firebase-admin/app");
  const { getFirestore } = fromFunctions("firebase-admin/firestore");
  const app = initializeApp({ projectId: project }, `family-id-tombstone-${database}`);
  return getFirestore(app, database);
}

module.exports = {
  DEFAULT_DATABASES, LIVE_NOW_OUTCOME, ROLLOUT_WAIT_SECONDS, ROLLOUT_POINT, LAST_APPLY_RULE, ROLLOUT_POINT_HOW, LOG_SEARCH_RULE,
  lastParentRows, pendingRows, liveNowRows, purgedNoTombstoneRows, rebornFamilies, danglingUserLinks, parseArgs, openDatabase,
};
