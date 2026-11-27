"use strict";
// Read-only queries for the family ID tombstone (purgedFamilies/{familyId}). Every function takes its Firestore db by
// injection and only reads; backfill-family-tombstones.js and check-family-id-reuse.js share them.
const path = require("node:path");

// The deployed functions' databases (functions/src/index-shared.js CALLABLE_DATABASES outside the emulator).
const DEFAULT_DATABASES = ["parentodo-dev", "parentodo-prod"];

// Every lastParent family of an account deletion that is not done in this database. A sweep of the family may still
// be pending, so it needs a tombstone. The purged flag is not trusted: a purge that finished but died before the
// flag, or one still running on an old instance at deploy, has purged == false and a gone family.
// liveNow: family/{id} exists now. Before the tombstone, step 5 purged without one, so a client may have created the
// ID again since; the pending final pass would delete that live family. Only the owner can decide such an entry.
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

const liveNowRows = (rows) => rows.filter((row) => row.liveNow).map(({ familyId, uid, purged }) => ({ familyId, uid, purged }));

const toMillis = (value) => (value?.toMillis ? value.toMillis() : value instanceof Date ? value.getTime() : null);

// Families whose ID carries a tombstone and whose created_at is later than the tombstone's purged_at: a purged ID
// that a client created again.
async function rebornFamilies(db) {
  const tombstones = await db.collection("purgedFamilies").get();
  const rows = [];
  for (const tombstone of tombstones.docs) {
    const family = await db.collection("family").doc(tombstone.id).get();
    if (!family.exists) continue;
    const purgedAt = toMillis(tombstone.data()?.purged_at);
    const createdAt = toMillis(family.data()?.created_at);
    if (purgedAt != null && createdAt != null && createdAt > purgedAt) {
      rows.push({ familyId: tombstone.id, purgedAt: new Date(purgedAt).toISOString(), createdAt: new Date(createdAt).toISOString() });
    }
  }
  return rows;
}

// --project is required and has no default, so no run can reach a real project by accident.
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
  if (options.project?.startsWith("-")) throw new Error(`--project needs a project ID, got ${options.project}`);
  if (options.databases.some((name) => !name)) throw new Error("--database needs a name");
  if (!options.databases.length) options.databases = [...DEFAULT_DATABASES];
  return options;
}

// The real client, built only by a CLI entry point, never by a test.
function openDatabase(project, database) {
  const fromFunctions = (name) => require(require.resolve(name, { paths: [path.join(__dirname, "../../functions")] }));
  const { initializeApp } = fromFunctions("firebase-admin/app");
  const { getFirestore } = fromFunctions("firebase-admin/firestore");
  const app = initializeApp({ projectId: project }, `family-id-tombstone-${database}`);
  return getFirestore(app, database);
}

module.exports = { DEFAULT_DATABASES, pendingSweepFamilies, liveNowRows, rebornFamilies, parseArgs, openDatabase };
