const { FieldValue } = require("firebase-admin/firestore");
const { familyHardDeleteEligibility } = require("./lifecycle");
const { MAX_WRITES } = require("./lifecycle-operations");

const PURGE_CHUNK = 400;
const DAY_MS = 24 * 60 * 60 * 1000;

function pastDeadline({ deadline, clock }) {
  return deadline != null && clock().getTime() >= deadline.getTime();
}

async function clearFamilyUserLinks(db, familyId, userIds, now) {
  let batch = db.batch();
  let batchWrites = 0;
  let userLinkCount = 0;
  for (const uid of userIds) {
    const ref = db.collection("users").doc(uid);
    const snap = await ref.get();
    if (!snap.exists) continue;
    const user = snap.data() || {};
    if (user.family_id !== familyId) continue;
    batch.update(ref, {
      family_id: null,
      member_id: null,
      updated_at: now,
    });
    batchWrites += 1;
    userLinkCount += 1;
    if (batchWrites === MAX_WRITES) {
      await batch.commit();
      batch = db.batch();
      batchWrites = 0;
    }
  }
  if (batchWrites) await batch.commit();
  return { userLinkCount };
}

// Deletes inviteShortCodes/{code} for each invite of the family, when the code still points at this family.
async function deleteInviteShortCodes(db, invites, familyId) {
  const codeRefs = invites
    .map((invite) => invite.data()?.short_code)
    .filter((code) => typeof code === "string" && code)
    .map((code) => db.collection("inviteShortCodes").doc(code));
  for (let offset = 0; offset < codeRefs.length; offset += PURGE_CHUNK) {
    const refs = codeRefs.slice(offset, offset + PURGE_CHUNK);
    const snaps = await db.getAll(...refs);
    const batch = db.batch();
    const owned = snaps.filter((snap) => snap.exists && snap.data()?.family_id === familyId);
    owned.forEach((snap) => batch.delete(snap.ref));
    if (owned.length) await batch.commit();
  }
  return codeRefs.length;
}

async function deleteDocumentsChunked(collectionRef, timing) {
  let deleted = 0;
  for (;;) {
    if (pastDeadline(timing)) return { deleted, done: false };
    const snapshot = await collectionRef.select().limit(PURGE_CHUNK).get();
    if (snapshot.empty) return { deleted, done: true };
    const batch = collectionRef.firestore.batch();
    snapshot.docs.forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
    deleted += snapshot.size;
  }
}

// lifecycleOperationTargets parents usually do not exist, so a query misses them; listDocuments finds them.
async function deleteOperationTargets(collectionRef, timing) {
  let deleted = 0;
  for (const ref of await collectionRef.listDocuments()) {
    if (pastDeadline(timing)) return { deleted, done: false };
    await collectionRef.firestore.recursiveDelete(ref);
    deleted += 1;
  }
  return { deleted, done: true };
}

// Purges family/{id} and everything under it, chunk by chunk, checking the deadline between chunks.
// Returns { state: "purged" | "notEligible" | "deadline" }. A rerun after "deadline" picks up where it stopped.
// The tombstone purgedFamilies/{id} is written once the family is eligible and before the first delete, by every
// caller. The family document is the last delete, so family/{id} is gone only while its tombstone exists, and the
// Rules (validFamilyCreate) refuse a create at a tombstoned ID: no sweep still pending can meet a reborn family.
// markRecheck (the daily purge, D6) adds recheck_after, so a run that dies mid-purge or after it still gets its re-check.
async function purgeFamily(db, familyRef, now, { deadline = null, clock = () => now, markRecheck = false } = {}) {
  const timing = { deadline, clock };
  const snap = await familyRef.get();
  if (snap.exists) {
    const eligibility = familyHardDeleteEligibility({ id: familyRef.id, ...snap.data() }, now);
    if (!eligibility.eligible) return { state: "notEligible", reason: eligibility.reason, deletedCount: 0 };
    await writeTombstone(db, familyRef.id, now, markRecheck);
    await clearFamilyUserLinks(db, familyRef.id, eligibility.userIds, now);
    await deleteInviteShortCodes(db, (await familyRef.collection("invites").select("short_code").get()).docs, familyRef.id);
  }
  let deletedCount = 0;
  for (const collectionRef of await familyRef.listCollections()) {
    const step = collectionRef.id === "lifecycleOperationTargets"
      ? await deleteOperationTargets(collectionRef, timing)
      : await deleteDocumentsChunked(collectionRef, timing);
    deletedCount += step.deleted;
    if (!step.done) return { state: "deadline", deletedCount };
  }
  await db.recursiveDelete(familyRef);
  return { state: "purged", deletedCount };
}

// merge keeps the recheck_after of a daily run that died. The tombstone is never deleted.
async function writeTombstone(db, familyId, now, markRecheck) {
  const recheck = markRecheck ? { recheck_after: new Date(now.getTime() + DAY_MS) } : {};
  await db.collection("purgedFamilies").doc(familyId).set({ purged_at: now, ...recheck }, { merge: true });
}

// The daily purge's final pass (D6): one day after a purge, delete anything a racing cascade wrote under the family.

async function recheckPurgedFamilies(db, now, limit = 100) {
  const markers = await db.collection("purgedFamilies").where("recheck_after", "<=", now).limit(limit).get();
  for (const marker of markers.docs) {
    const familyRef = db.collection("family").doc(marker.id);
    // r2 B3: a marker can precede a purge that died. That family still exists; the next daily purge purges and
    // re-marks it, so its marker stays and its path is not swept here (the model's DailyRecheck guard).
    if ((await familyRef.get()).exists) continue;
    await db.recursiveDelete(familyRef);
    // The tombstone stays (the ID stays refused); without recheck_after it leaves the re-check queue.
    await marker.ref.update({ recheck_after: FieldValue.delete() });
  }
  return { recheckedCount: markers.size };
}

module.exports = {
  purgeFamily,
  clearFamilyUserLinks,
  deleteInviteShortCodes,
  recheckPurgedFamilies,
};
