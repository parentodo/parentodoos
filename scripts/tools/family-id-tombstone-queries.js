"use strict";
const path = require("node:path");

const DEFAULT_DATABASES = ["parentodo-dev", "parentodo-prod"];

async function pendingSweepFamilies(db) {
  const fences = await db.collection("accountDeletions").where("database_done", "==", false).get();
  const rows = [];
  for (const fence of fences.docs) {
    for (const [familyId, entry] of Object.entries(fence.data()?.families || {})) {
      if (entry?.case !== "lastParent") continue;
      const liveNow = (await db.collection("family").doc(familyId).get()).exists;
      rows.push({ uid: fence.id, familyId, purged: entry.purged === true, liveNow });
    }
  }
  return rows.sort((a, b) => a.familyId.localeCompare(b.familyId) || a.uid.localeCompare(b.uid));
}

const LIVE_NOW_OUTCOME = {
  true: "its account deletion's final pass deletes it",
  false: "step 5 of its account deletion purges it if it is the original family, or fails with family_purge_not_eligible on every retry if it was created again; the final pass does not run for it",
};

const liveNowRows = (rows) => rows.filter((row) => row.liveNow).map(({ familyId, uid, purged }) => ({ familyId, uid, purged }));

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

module.exports = { DEFAULT_DATABASES, LIVE_NOW_OUTCOME, pendingSweepFamilies, liveNowRows, rebornFamilies, parseArgs, openDatabase };
