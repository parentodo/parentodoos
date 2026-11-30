// Steps 0-7 of runAccountDeletion for one database (design 3.3). Each step finds its work from live data
// and the database's fence, so a rerun after a crash replays the list from the top.
const logger = require("firebase-functions/logger");
const { FieldPath, FieldValue } = require("firebase-admin/firestore");
const { dataWithId } = require("./adapter-core");
const { ensureMemberArchiveCascade } = require("./member-cascade");
const { purgeFamily, quarantineInviteShortCodes } = require("./family-purge");
const { planFamilyDetach, FINAL_PASS_WAIT_MS, SHARED_CONTENT_POLICY } = require("./account-deletion-plan");

const UID_ARRAYS = ["user_ids", "active_parent_user_ids", "archived_parent_user_ids"];
const DELETE_CHUNK = 400;

const pastDeadline = (ctx) => ctx.deadline != null && ctx.clock().getTime() >= ctx.deadline.getTime();
const inProgress = (dueAt) => ({ state: "inProgress", dueAt });

async function readFence(ctx) {
  return (await ctx.fenceRef.get()).data() || { families: {} };
}

function fenceFamilies(fence, cases) {
  return Object.entries(fence.families || {})
    .filter(([, entry]) => cases.includes(entry.case))
    .map(([familyId, entry]) => ({ familyId, ...entry }));
}

// N2: once another deletion purged the family, a write into it that fails counts as done.
async function tolerateGoneFamily(ctx, familyId, work) {
  try {
    return await work();
  } catch (error) {
    const family = await ctx.db.collection("family").doc(familyId).get();
    if (!family.exists || family.data()?.deleted_at != null) return null;
    throw error;
  }
}

async function discoverFamilies(db, uid) {
  const snapshots = await Promise.all(UID_ARRAYS.map((field) => db.collection("family").where(field, "array-contains", uid).select().get()));
  return [...new Set(snapshots.flatMap((snapshot) => snapshot.docs.map((doc) => doc.id)))].sort();
}

async function ensureFence(ctx) {
  try {
    await ctx.fenceRef.create({ created_at: ctx.now, families: {}, database_done: false });
  } catch (error) {
    if (error?.code !== 6) throw error;
  }
}

async function detachFamily(ctx, familyId) {
  const { db, uid, now } = ctx;
  const familyRef = db.collection("family").doc(familyId);
  const userRef = db.collection("users").doc(uid);
  await db.runTransaction(async (transaction) => {
    const [familySnap, memberSnap, userSnap, fenceSnap] = await Promise.all([
      transaction.get(familyRef),
      transaction.get(familyRef.collection("members").where("user_id", "==", uid)),
      transaction.get(userRef),
      transaction.get(ctx.fenceRef),
    ]);
    if (!familySnap.exists) return;
    const plan = planFamilyDetach(familySnap.data() || {}, uid, memberSnap.docs.map(dataWithId), now);
    if (!plan) return;
    transaction.update(familyRef, plan.familyUpdate);
    for (const { id, fields } of plan.memberUpdates) transaction.update(familyRef.collection("members").doc(id), fields);
    if (userSnap.exists && userSnap.data()?.family_id === familyId) {
      transaction.update(userRef, { family_id: null, member_id: null, updated_at: now });
    }
    const prior = fenceSnap.data()?.families?.[familyId];
    const memberIds = [...new Set([...(prior?.member_ids || []), ...plan.memberIds])].sort();
    transaction.update(ctx.fenceRef, new FieldPath("families", familyId), { member_ids: memberIds, case: plan.familyCase, purged: false });
  });
}

// Step 1. Afterwards the cases are copied to the prod record, outside the transaction (the fence is the truth).
async function detachFamilies(ctx) {
  for (const familyId of await discoverFamilies(ctx.db, ctx.uid)) await detachFamily(ctx, familyId);
  const cases = [...new Set(Object.values((await readFence(ctx)).families || {}).map((entry) => entry.case))].sort();
  if (cases.length) await ctx.recordRef.update({ family_cases: FieldValue.arrayUnion(...cases) });
}

// Step 1b (S0b): the archive cascade for the uid's Members, even when the archive trigger failed.
async function archiveCascade(ctx) {
  for (const { familyId, member_ids: memberIds = [] } of fenceFamilies(await readFence(ctx), ["shared", "formerMember"])) {
    for (const memberId of memberIds) {
      await tolerateGoneFamily(ctx, familyId, () => ensureMemberArchiveCascade(ctx.databaseId, familyId, memberId, ctx.clock()));
    }
  }
}

async function deleteQueryChunked(db, query) {
  for (;;) {
    const snapshot = await query.select().limit(DELETE_CHUNK).get();
    if (snapshot.empty) return;
    const batch = db.batch();
    snapshot.docs.forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
  }
}

// Step 2 (S7): the uid's own mutation requests in the families that stay.
async function deleteOperations(ctx) {
  for (const { familyId } of fenceFamilies(await readFence(ctx), ["shared", "formerMember"])) {
    const operations = ctx.db.collection("family").doc(familyId).collection("operations").where("actor_uid", "==", ctx.uid);
    await tolerateGoneFamily(ctx, familyId, () => deleteQueryChunked(ctx.db, operations));
  }
}

// Step 2b (Q1/OQ4, author link cut): a Member the uid archived (archiveMember writes archived_by = uid, members.js)
// keeps its archive, now attributed to the system, like the uid's own anonymized Member.
async function scrubArchivedBy(ctx) {
  for (const { familyId } of fenceFamilies(await readFence(ctx), ["shared", "formerMember"])) {
    const members = ctx.db.collection("family").doc(familyId).collection("members").where("archived_by", "==", ctx.uid);
    await tolerateGoneFamily(ctx, familyId, async () => {
      const snapshot = await members.get();
      if (snapshot.empty) return;
      const batch = ctx.db.batch();
      snapshot.docs.forEach((doc) => batch.update(doc.ref, { archived_by: "system", updated_at: ctx.now }));
      await batch.commit();
    });
  }
}

// Step 3 (S7): invites the uid created or used. Their short codes stay quarantined first (#140).
async function deleteInvites(ctx) {
  for (const { familyId } of fenceFamilies(await readFence(ctx), ["shared", "formerMember", "lastParent"])) {
    const invites = ctx.db.collection("family").doc(familyId).collection("invites");
    await tolerateGoneFamily(ctx, familyId, async () => {
      for (const field of ["created_by", "used_by"]) {
        const snapshot = await invites.where(field, "==", ctx.uid).get();
        if (snapshot.empty) continue;
        await quarantineInviteShortCodes(ctx.db, snapshot.docs, familyId, ctx.now);
        const batch = ctx.db.batch();
        snapshot.docs.forEach((doc) => batch.delete(doc.ref));
        await batch.commit();
      }
    });
  }
}

// Step 4 (Q1 seam). Today the family keeps the uid's shared content; the author link is cut by step 1.
async function sharedContent() {
  if (SHARED_CONTENT_POLICY !== "keep") throw new Error("shared_content_policy_unsupported");
}

// Step 5 (Q2): purge each lastParent family now, chunk by chunk, stopping at the deadline.
async function purgeLastParentFamilies(ctx) {
  const pending = fenceFamilies(await readFence(ctx), ["lastParent"]).filter((entry) => !entry.purged);
  for (const { familyId } of pending) {
    const result = await purgeFamily(ctx.db, ctx.db.collection("family").doc(familyId), ctx.now, { deadline: ctx.deadline, clock: ctx.clock });
    if (result.state === "deadline") return inProgress(ctx.now);
    if (result.state !== "purged") throw new Error("family_purge_not_eligible");
    await ctx.afterStep("purgeLastParentFamilies:purged", { familyId });
    // final_pass_after first: a run that dies before the flag purges again and rewrites the wait, so the
    // final pass never runs without one (formal-account-deletion, WaitBeforeFlag).
    await ctx.recordRef.update({ final_pass_after: new Date(ctx.now.getTime() + FINAL_PASS_WAIT_MS) });
    await ctx.fenceRef.update(new FieldPath("families", familyId, "purged"), true);
  }
  return null;
}

// Step 6. A user still linked to a missing family is the only trace an old revision's final pass leaves when it
// deletes a family created again at a purged ID, and deleting the user erases it, so the deletion logs it first.
async function deleteUserDocuments(ctx) {
  const userRef = ctx.db.collection("users").doc(ctx.uid);
  const familyId = (await userRef.get()).data()?.family_id;
  if (typeof familyId === "string" && familyId && !(await ctx.db.collection("family").doc(familyId).get()).exists) {
    logger.error("deleted_user_dangling_family", { databaseId: ctx.databaseId, familyId });
  }
  const batch = ctx.db.batch();
  batch.delete(ctx.db.collection("inviteLookupRateLimits").doc(ctx.uid));
  batch.delete(userRef);
  await batch.commit();
}

// Step 7 (S0, V3-1): one sweeper interval after a purge, rediscover and sweep the purged paths again.
// Only then is the fence's family map cleared and the database marked done.
async function finalPass(ctx) {
  const record = (await ctx.recordRef.get()).data() || {};
  const finalPassAfter = record.final_pass_after?.toDate?.() ?? null;
  if (finalPassAfter && finalPassAfter.getTime() > ctx.now.getTime()) return inProgress(finalPassAfter);
  if ((await discoverFamilies(ctx.db, ctx.uid)).length) return { state: "rediscovered" };
  const fence = await readFence(ctx);
  for (const { familyId } of fenceFamilies(fence, ["lastParent"]).filter((entry) => entry.purged)) {
    const familyRef = ctx.db.collection("family").doc(familyId);
    if ((await familyRef.get()).exists) logger.error("final_pass_family_present", { databaseId: ctx.databaseId });
    await ctx.db.recursiveDelete(familyRef);
  }
  await ctx.fenceRef.update({ families: {}, database_done: true });
  return null;
}

const STEPS = [
  ["detachFamilies", detachFamilies],
  ["archiveCascade", archiveCascade],
  ["deleteOperations", deleteOperations],
  ["scrubArchivedBy", scrubArchivedBy],
  ["deleteInvites", deleteInvites],
  ["sharedContent", sharedContent],
  ["purgeLastParentFamilies", purgeLastParentFamilies],
  ["deleteUserDocuments", deleteUserDocuments],
  ["finalPass", finalPass],
];

// Runs steps 0-7 in one database. Returns null when the database is done, or { state: "inProgress", dueAt }.
async function runDatabaseSteps(ctx) {
  await ensureFence(ctx);
  await ctx.afterStep("ensureFence");
  if ((await readFence(ctx)).database_done) return null;
  for (;;) {
    let outcome = null;
    for (const [name, step] of STEPS) {
      if (pastDeadline(ctx)) return inProgress(ctx.now);
      outcome = await step(ctx);
      if (outcome) break;
      await ctx.afterStep(name);
    }
    if (outcome?.state !== "rediscovered") return outcome;
  }
}

module.exports = {
  STEP_NAMES: ["ensureFence", ...STEPS.map(([name]) => name)],
  discoverFamilies,
  runDatabaseSteps,
};
