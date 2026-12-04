const crypto = require("node:crypto");
const { FieldValue } = require("firebase-admin/firestore");
const { dbFor, assertTransactionAuthority, normalizeDate } = require("./adapter-core");

function createInviteToken() {
  return crypto.randomBytes(32).toString("base64url");
}

function createInviteShortCode() {
  return crypto.randomInt(0, 1_000_000).toString().padStart(6, "0");
}

async function createFamilyInvite(databaseId, { uid, familyId }, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const userRef = db.collection("users").doc(uid);
  const expiresAt = new Date(now.getTime());
  expiresAt.setUTCDate(expiresAt.getUTCDate() + 7);

  for (let attempt = 0; attempt < 32; attempt += 1) {
    const token = createInviteToken();
    const shortCode = createInviteShortCode();
    const inviteRef = familyRef.collection("invites").doc(token);
    const shortCodeRef = db.collection("inviteShortCodes").doc(shortCode);

    try {
      return await db.runTransaction(async (transaction) => {
        const [userSnap, inviteSnap, shortCodeSnap, matchingInvites] = await Promise.all([
          transaction.get(userRef),
          transaction.get(inviteRef),
          transaction.get(shortCodeRef),
          transaction.get(db.collectionGroup("invites").where("short_code", "==", shortCode).limit(1)),
        ]);
        const actorMemberId = userSnap.data()?.member_id;
        await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
        if (inviteSnap.exists) throw new Error("invite_token_collision");
        if (shortCodeSnap.exists || !matchingInvites.empty) throw new Error("invite_short_code_collision");

        transaction.create(shortCodeRef, {
          family_id: familyId,
          invite_token: token,
          created_at: now,
        });
        transaction.create(inviteRef, {
          token,
          family_id: familyId,
          created_by: uid,
          short_code: shortCode,
          expires_at: expiresAt,
          used: false,
          used_by: null,
          created_at: now,
          updated_at: now,
        });
        return {
          token,
          shortCode,
          expiresAt: expiresAt.toISOString(),
        };
      });
    } catch (error) {
      if (["invite_token_collision", "invite_short_code_collision"].includes(error?.message)) continue;
      throw error;
    }
  }

  throw new Error("invite_short_code_exhausted");
}

function inviteProjection(invite, token) {
  const expiresAt = normalizeDate(invite.expires_at);
  return {
    token,
    familyId: invite.family_id,
    shortCode: invite.short_code,
    createdBy: invite.created_by,
    expiresAt: expiresAt?.toISOString() || null,
    used: false,
  };
}

// 3.5: a uid whose account deletion was requested may not re-link to a family or recreate its documents.
async function assertNoAccountDeletion(transaction, db, uid) {
  const fence = await transaction.get(db.collection("accountDeletions").doc(uid));
  if (fence.exists) throw new Error("account_deletion_requested");
}

async function consumeInviteLookupQuota(databaseId, uid, now = new Date()) {
  const db = dbFor(databaseId);
  const ref = db.collection("inviteLookupRateLimits").doc(uid);
  await db.runTransaction(async (transaction) => {
    await assertNoAccountDeletion(transaction, db, uid);
    const snap = await transaction.get(ref);
    const data = snap.data() || {};
    const windowStartedAt = normalizeDate(data.window_started_at);
    const sameWindow = windowStartedAt && now.getTime() - windowStartedAt.getTime() < 10 * 60 * 1000;
    const attemptCount = sameWindow ? Number(data.attempt_count || 0) + 1 : 1;
    if (attemptCount > 20) throw new Error("invite_lookup_rate_limited");
    transaction.set(ref, {
      window_started_at: sameWindow ? windowStartedAt : now,
      attempt_count: attemptCount,
      updated_at: now,
    });
  });
}

async function lookupFamilyInvite(databaseId, { token, shortCode }, now = new Date()) {
  const db = dbFor(databaseId);
  if ((typeof token === "string") === (typeof shortCode === "string")) {
    throw new Error("invalid_invite_lookup");
  }
  let inviteRef;
  if (token) {
    const snapshot = await db.collectionGroup("invites").where("token", "==", token).limit(1).get();
    if (snapshot.empty) throw new Error("invite_not_found");
    inviteRef = snapshot.docs[0].ref;
  } else {
    const shortCodeSnap = await db.collection("inviteShortCodes").doc(shortCode).get();
    if (!shortCodeSnap.exists) throw new Error("invite_not_found");
    const lookup = shortCodeSnap.data() || {};
    if (lookup.reusable_after != null) throw new Error("invite_expired");
    if (typeof lookup.family_id !== "string" || typeof lookup.invite_token !== "string") {
      throw new Error("invite_not_found");
    }
    inviteRef = db.collection("family").doc(lookup.family_id).collection("invites").doc(lookup.invite_token);
  }
  const inviteSnap = await inviteRef.get();
  if (!inviteSnap.exists) throw new Error("invite_not_found");
  const invite = inviteSnap.data() || {};
  if (invite.used !== false) throw new Error("invite_not_found");
  const expiresAt = normalizeDate(invite.expires_at);
  if (!expiresAt || expiresAt <= now) throw new Error("invite_expired");
  if (typeof invite.family_id !== "string" || typeof invite.short_code !== "string"
    || typeof invite.created_by !== "string") throw new Error("invite_not_found");
  return inviteProjection(invite, inviteSnap.id);
}

async function acceptJoinFamily(databaseId, { uid, familyId, userId, inviteToken, children = [] }, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const inviteRef = familyRef.collection("invites").doc(inviteToken);
  const userRef = db.collection("users").doc(userId);
  const parentMemberRef = familyRef.collection("members").doc();
  const childMemberRefs = children.map(() => familyRef.collection("members").doc());

  await db.runTransaction(async (transaction) => {
    if (uid !== userId) throw new Error("auth_user_mismatch");
    await assertNoAccountDeletion(transaction, db, uid);
    const [familySnap, inviteSnap, userSnap] = await Promise.all([
      transaction.get(familyRef),
      transaction.get(inviteRef),
      transaction.get(userRef),
    ]);
    if (!familySnap.exists) throw new Error("family_not_found");
    const family = familySnap.data() || {};
    if (family.deleted_at != null) throw new Error("family_deleted");
    if (!inviteSnap.exists) throw new Error("invite_not_found");
    const invite = inviteSnap.data() || {};
    if (invite.used !== false) throw new Error("invite_already_used");
    const expiresAt = typeof invite.expires_at?.toDate === "function" ? invite.expires_at.toDate() : invite.expires_at;
    if (expiresAt && expiresAt < now) throw new Error("invite_expired");
    const user = userSnap.data() || {};
    if (user.family_id != null) throw new Error("already_in_family");

    transaction.update(familyRef, {
      user_ids: FieldValue.arrayUnion(userId),
      active_parent_user_ids: FieldValue.arrayUnion(userId),
      archived_parent_user_ids: FieldValue.arrayRemove(userId),
      updated_at: now,
    });
    transaction.set(parentMemberRef, {
      name: "",
      gender: "",
      birth_date: null,
      role: "parent",
      user_id: userId,
      created_at: now,
      updated_at: now,
    });
    children.forEach((child, index) => {
      const birthDate = normalizeDate(child.birthDate || child.birth_date);
      transaction.set(childMemberRefs[index], {
        name: child.name,
        gender: child.gender,
        birth_date: birthDate,
        is_born: child.isBorn ?? child.is_born ?? true,
        role: "child",
        user_id: null,
        created_at: now,
        updated_at: now,
      });
    });
    transaction.update(userRef, {
      family_id: familyId,
      member_id: parentMemberRef.id,
      updated_at: now,
    });
    transaction.update(inviteRef, {
      used: true,
      used_by: userId,
      updated_at: now,
    });
  });

  return {
    familyId,
    parentMemberId: parentMemberRef.id,
    childMemberIds: childMemberRefs.map((ref) => ref.id),
  };
}

module.exports = {
  createInviteToken,
  createInviteShortCode,
  createFamilyInvite,
  inviteProjection,
  consumeInviteLookupQuota,
  lookupFamilyInvite,
  acceptJoinFamily,
};
