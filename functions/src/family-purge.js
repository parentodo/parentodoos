const { familyHardDeleteEligibility } = require("./lifecycle");
const { MAX_WRITES } = require("./lifecycle-operations");

const PURGE_CHUNK = 400;
const DAY_MS = 24 * 60 * 60 * 1000;
// A freed invite code stays taken for 30 days (F6), so a person who types an old code gets invite_expired and never
// another family's live invite.
const INVITE_CODE_QUARANTINE_MS = 30 * DAY_MS;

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

// Marks inviteShortCodes/{code} of each invite with reusable_after (server time plus the quarantine), when the code
// still points at this family. The document stays, so createFamilyInvite treats the code as taken, a lookup by it
// gets invite_expired, and purgeExpiredInvites deletes it later. Each chunk is read and marked in one transaction, so a
// code that the purge deletes or another family takes meanwhile is read again on Firestore's retry and skipped; such a
// race does not fail the caller.
async function quarantineInviteShortCodes(db, invites, familyId, now) {
  const reusableAfter = new Date(now.getTime() + INVITE_CODE_QUARANTINE_MS);
  const codeRefs = invites
    .map((invite) => invite.data()?.short_code)
    .filter((code) => typeof code === "string" && code)
    .map((code) => db.collection("inviteShortCodes").doc(code));
  for (let offset = 0; offset < codeRefs.length; offset += PURGE_CHUNK) {
    const refs = codeRefs.slice(offset, offset + PURGE_CHUNK);
    await db.runTransaction(async (transaction) => {
      const snaps = await transaction.getAll(...refs);
      snaps
        .filter((snap) => snap.exists && snap.data()?.family_id === familyId)
        .forEach((snap) => transaction.update(snap.ref, { reusable_after: reusableAfter }));
    });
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
// markRecheck (the daily purge, D6): the re-check marker is written once the family is eligible and before
// the first delete, so a run that dies mid-purge or after it never leaves a purged family without a marker.
async function purgeFamily(db, familyRef, now, { deadline = null, clock = () => now, markRecheck = false } = {}) {
  const timing = { deadline, clock };
  const snap = await familyRef.get();
  if (snap.exists) {
    const eligibility = familyHardDeleteEligibility({ id: familyRef.id, ...snap.data() }, now);
    if (!eligibility.eligible) return { state: "notEligible", reason: eligibility.reason, deletedCount: 0 };
    if (markRecheck) await markPurgedFamily(db, familyRef.id, now);
    await clearFamilyUserLinks(db, familyRef.id, eligibility.userIds, now);
    await quarantineInviteShortCodes(db, (await familyRef.collection("invites").select("short_code").get()).docs, familyRef.id, now);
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

// The daily purge's final pass (D6): one day after a purge, delete anything a racing cascade wrote under the family.
async function markPurgedFamily(db, familyId, now) {
  await db.collection("purgedFamilies").doc(familyId).set({
    purged_at: now,
    recheck_after: new Date(now.getTime() + DAY_MS),
  });
}

async function recheckPurgedFamilies(db, now, limit = 100) {
  const markers = await db.collection("purgedFamilies").where("recheck_after", "<=", now).limit(limit).get();
  for (const marker of markers.docs) {
    const familyRef = db.collection("family").doc(marker.id);
    // r2 B3: a marker can precede a purge that died. That family still exists; the next daily purge purges and
    // re-marks it, so its marker stays and its path is not swept here (the model's DailyRecheck guard).
    if ((await familyRef.get()).exists) continue;
    await db.recursiveDelete(familyRef);
    await marker.ref.delete();
  }
  return { recheckedCount: markers.size };
}

module.exports = {
  purgeFamily,
  clearFamilyUserLinks,
  quarantineInviteShortCodes,
  INVITE_CODE_QUARANTINE_MS,
  markPurgedFamily,
  recheckPurgedFamilies,
};
