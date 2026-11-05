const crypto = require("node:crypto");
const { assertActivityFits } = require("./activity-size");
const {
  deterministicOperationId,
  deterministicActivityId,
  operationManifest,
  MAX_WRITES,
  digest,
  leaseAvailable,
  leaseFor,
  canClaimLease,
  targetRows,
  targetOrdinal,
  deterministicMarkerId,
  retryableOperation,
} = require("./lifecycle-operations");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const {
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  TERMINAL_OPERATION_STATES,
  planMemberAnchorRecalculation,
  planCriticalGuideUpgrade,
  planChainShiftCommit,
  validateChainIntent,
  resolveMemberAnchorDate,
  resolveWindow,
  archiveFields,
  isExpiredArchivedTodo,
  FAMILY_HARD_DELETE_SUBCOLLECTIONS,
  familyHardDeleteEligibility,
  isStrictCivilDate,
  anchorChanged,
  anchorFingerprint,
  isTerminalMember,
  terminalMemberReason,
} = require("./lifecycle");

function dbFor(databaseId) {
  return process.env.FIRESTORE_EMULATOR_HOST ? getFirestore() : getFirestore(databaseId);
}

function dataWithId(snapshot) {
  return { id: snapshot.id, ...snapshot.data() };
}
async function assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId) {
  if (!uid || !familyId || !actorMemberId) throw new Error("not_family_member");
  const userRef = db.collection("users").doc(uid);
  const familyRef = db.collection("family").doc(familyId);
  const actorRef = familyRef.collection("members").doc(actorMemberId);
  const [userSnap, familySnap, actorSnap] = await Promise.all([
    transaction.get(userRef),
    transaction.get(familyRef),
    transaction.get(actorRef),
  ]);
  const user = userSnap.data() || {};
  const family = familySnap.data() || {};
  const actor = actorSnap.data() || {};
  if (!userSnap.exists || user.family_id !== familyId || user.member_id !== actorMemberId) throw new Error("not_family_member");
  if (!familySnap.exists || family.deleted_at != null) throw new Error("family_deleted");
  if (!Array.isArray(family.active_parent_user_ids) || !family.active_parent_user_ids.includes(uid)
    || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
  if (!actorSnap.exists || actor.role !== "parent" || actor.user_id !== uid
    || actor.archived_at != null || actor.deleted_at != null) throw new Error("actor_member_mismatch");
  return { userSnap, familySnap, actorSnap };
}
function activityTodoSnapshot(todo = {}) {
  const todoId = todo.todo_id || todo.id || null;
  return { ...todo, id: todoId, todo_id: todoId };
}
function anchorActivitySnapshot(todo = {}) {
  const snapshot = activityTodoSnapshot(todo);
  const fields = [
    "id", "todo_id", "title", "status", "window_start", "window_end", "precision",
    "shift_intent", "subject_kind", "subject_member_id", "guide_id", "guide_version",
    "subscription_id", "updated_by", "updated_at", "completed_by", "completed_at",
    "occurred_on",
  ];
  return Object.fromEntries(fields.filter((key) => snapshot[key] !== undefined)
    .map((key) => [key, snapshot[key]]));
}

function activitySnapshots(todos = []) {
  return todos.map(activityTodoSnapshot);
}

function activityActorFields(actorMemberId = null, actor = null) {
  if (!actorMemberId || actorMemberId === "system") {
    return { created_by: "system", actor_member_id: null, actor_name: null };
  }
  return {
    created_by: actorMemberId,
    actor_member_id: actorMemberId,
    actor_name: typeof actor?.name === "string" ? actor.name : null,
  };
}

function transitionActivity({ action, familyId, actorMemberId = null, actor = null, targetTodoIds = [], before = [], after = [], previousStatus = null, now, operationId, extra = {} }) {
  return {
    action,
    family_id: familyId,
    ...activityActorFields(actorMemberId, actor),
    target_todo_ids: targetTodoIds,
    before_snapshot: activitySnapshots(before),
    after_snapshot: activitySnapshots(after),
    previous_status: previousStatus,
    created_at: now,
    acknowledged_at: now,
    operation_id: operationId,
    ...extra,
  };
}

function normalizeDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value.toDate === "function") return normalizeDate(value.toDate());
  if (typeof value === "string" || typeof value === "number") {
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  return null;
}
const TODO_DATE_FIELDS = [
  "created_at",
  "updated_at",
  "due_at",
  "completed_at",
  "archived_at",
  "deleted_at",
  "pending_purge_at",
];

function callableTodoSnapshot(todo) {
  return Object.fromEntries(Object.entries(todo)
    .filter(([key]) => key !== "todo_id")
    .map(([key, value]) => {
      if (!TODO_DATE_FIELDS.includes(key) || value == null) return [key, value];
      const date = normalizeDate(value);
      return [key, date ? date.toISOString() : value];
    }));
}

async function queryFamilyTodos(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("todos");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const rows = [];
  let cursor = null;
  while (true) {
    let page = query.orderBy("__name__").limit(MAX_WRITES - 1);
    if (cursor) page = page.startAfter(cursor);
    const snapshot = await page.get();
    rows.push(...snapshot.docs.map(dataWithId));
    if (snapshot.empty || snapshot.size < MAX_WRITES - 1) break;
    cursor = snapshot.docs[snapshot.docs.length - 1];
  }
  return rows;
}

async function queryFamilySubscriptions(db, familyId, memberId = null) {
  let query = db.collection("family").doc(familyId).collection("guideSubscriptions");
  if (memberId) query = query.where("subject_member_id", "==", memberId);
  const rows = [];
  let cursor = null;
  while (true) {
    let page = query.orderBy("__name__").limit(MAX_WRITES - 1);
    if (cursor) page = page.startAfter(cursor);
    const snapshot = await page.get();
    rows.push(...snapshot.docs.map(dataWithId));
    if (snapshot.empty || snapshot.size < MAX_WRITES - 1) break;
    cursor = snapshot.docs[snapshot.docs.length - 1];
  }
  return rows;
}

async function purgeExpiredArchivedTodos(databaseId, now = new Date(), limit = 250) {
  const db = dbFor(databaseId);
  const todoSnapshot = await db.collectionGroup("todos")
    .where("status", "==", "archived")
    .where("pending_purge_at", "<=", now)
    .limit(limit)
    .get();

  const todos = todoSnapshot.docs.map(dataWithId);
  const todoRefs = new Map(todoSnapshot.docs.map((doc) => [doc.ref.path, doc.ref]));
  const activityRefsById = new Map();
  for (const doc of todoSnapshot.docs) {
    const todoRef = doc.ref;
    const familyRef = todoRef.parent.parent;
    const activities = await familyRef.collection("activities")
      .where("target_todo_ids", "array-contains", doc.id)
      .limit(Math.max(0, MAX_WRITES - todoRefs.size - activityRefsById.size - 1))
      .get();
    for (const activity of activities.docs) activityRefsById.set(activity.ref.path, activity.ref);
  }

  const plan = planExpiredTodoPurge({
    todos,
    activities: [...activityRefsById.values()].map((ref) => ({ id: ref.path, target_todo_ids: [] })),
  }, now);

  const batch = db.batch();
  for (const ref of todoRefs.values()) batch.delete(ref);
  for (const ref of activityRefsById.values()) batch.delete(ref);
  if (todoRefs.size || activityRefsById.size) await batch.commit();
  return { todoCount: todoRefs.size, activityCount: activityRefsById.size, plannedTodoIds: plan.todoIds };
}
async function purgeExpiredTerminalOperations(databaseId, now = new Date(), batchLimit = 400) {
  const db = dbFor(databaseId);
  const { cutoff, batchLimit: normalizedBatchLimit } = planTerminalOperationCleanup({}, now, batchLimit);
  let deletedCount = 0;
  let chunkCount = 0;

  while (true) {
    let deletedThisPass = 0;
    for (const state of TERMINAL_OPERATION_STATES) {
      const snapshot = await db.collectionGroup("operations")
        .where("state", "==", state)
        .where("updated_at", "<", cutoff)
        .limit(normalizedBatchLimit)
        .get();
      const docsByPath = new Map(snapshot.docs.map((doc) => [doc.ref.path, doc]));
      const plan = planTerminalOperationCleanup({
        operations: snapshot.docs.map((doc) => ({ id: doc.ref.path, ...doc.data() })),
      }, now, normalizedBatchLimit);
      if (!plan.operationIds.length) continue;

      const batch = db.batch();
      for (const operationId of plan.operationIds) {
        batch.delete(docsByPath.get(operationId).ref);
      }
      await batch.commit();
      deletedCount += plan.operationIds.length;
      deletedThisPass += plan.operationIds.length;
      chunkCount += 1;
    }
    if (!deletedThisPass) break;
  }

  return {
    deletedCount,
    chunkCount,
    cutoff: cutoff.toISOString(),
  };
}


async function purgeExpiredDeletedFamilies(databaseId, now = new Date(), limit = 25, batchLimit = 400) {
  const db = dbFor(databaseId);
  const familySnapshot = await db.collection("family")
    .where("scheduled_hard_delete_at", "<=", now)
    .limit(limit)
    .get();

  const results = [];
  for (const familyDoc of familySnapshot.docs) {
    const family = { id: familyDoc.id, ...familyDoc.data() };
    const eligibility = familyHardDeleteEligibility(family, now);
    if (!eligibility.eligible) {
      results.push({ familyId: familyDoc.id, ok: false, reason: eligibility.reason });
      continue;
    }
    const operation = await createLifecycleOperation(
      databaseId, familyDoc.id, "family-purge",
      FAMILY_HARD_DELETE_SUBCOLLECTIONS.map((name) => `${familyDoc.ref.path}/${name}`),
      {}, now, { subject: familyDoc.id },
    );
    const cleanup = await clearFamilyUserLinks(db, familyDoc.id, eligibility.userIds, now);
    const deletion = await deleteFamilySubcollectionChunk(familyDoc.ref, batchLimit);
    if (!deletion.remaining) {
      await familyDoc.ref.delete();
    }
    results.push({
      familyId: familyDoc.id,
      operationId: operation.operationId,
      ok: true,
      userLinkCount: cleanup.userLinkCount,
      deletedSubcollectionCount: deletion.deletedCount,
      remaining: deletion.remaining,
      familyDeleted: !deletion.remaining,
    });
  }
  return {
    familyCount: results.filter((row) => row.ok).length,
    skippedCount: results.filter((row) => !row.ok).length,
    results,
  };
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

async function deleteFamilySubcollectionChunk(familyRef, batchLimit) {
  const limit = Math.max(1, Math.min(Number(batchLimit) || MAX_WRITES, MAX_WRITES));
  let remainingBudget = limit;
  let deletedCount = 0;
  let remaining = false;

  // Parent manifest documents do not delete their nested target items.
  const targetParents = await familyRef.collection("lifecycleOperationTargets").limit(remainingBudget).get();
  for (const parent of targetParents.docs) {
    if (remainingBudget <= 0) { remaining = true; break; }
    const items = await parent.ref.collection("items").limit(remainingBudget).get();
    if (items.empty) {
      const parentBatch = familyRef.firestore.batch();
      parentBatch.delete(parent.ref);
      await parentBatch.commit();
      deletedCount += 1;
      remainingBudget -= 1;
      continue;
    }
    const itemBatch = familyRef.firestore.batch();
    for (const item of items.docs) {
      itemBatch.delete(item.ref);
      deletedCount += 1;
      remainingBudget -= 1;
    }
    await itemBatch.commit();
    remaining = items.size >= limit || remainingBudget <= 0;
    if (remaining) break;
  }
  if (remainingBudget <= 0) remaining = true;
  if (!remaining) {
    const targetProbe = await familyRef.collection("lifecycleOperationTargets").limit(1).get();
    remaining = !targetProbe.empty;
  }
  if (remaining) return { deletedCount, remaining: true };

  const batch = familyRef.firestore.batch();
  for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
    if (remainingBudget <= 0) { remaining = true; break; }
    const snapshot = await familyRef.collection(name).limit(remainingBudget).get();
    for (const doc of snapshot.docs) {
      batch.delete(doc.ref);
      deletedCount += 1;
      remainingBudget -= 1;
    }
    if (snapshot.size > 0 && remainingBudget <= 0) remaining = true;
  }
  if (deletedCount) await batch.commit();
  if (!remaining) {
    for (const name of FAMILY_HARD_DELETE_SUBCOLLECTIONS) {
      const probe = await familyRef.collection(name).limit(1).get();
      if (!probe.empty) { remaining = true; break; }
    }
  }
  return { deletedCount, remaining };
}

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

async function consumeInviteLookupQuota(databaseId, uid, now = new Date()) {
  const db = dbFor(databaseId);
  const ref = db.collection("inviteLookupRateLimits").doc(uid);
  await db.runTransaction(async (transaction) => {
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

const ANCHOR_RECALC_LEASE_OWNER = `anchor-recalc-${crypto.randomUUID()}`;
const ANCHOR_RECALC_LEASE_MS = 60000;
const ANCHOR_RECALC_TYPE = "member-anchor-recalc-v2";
const ANCHOR_RECALC_PAGE_SIZE = 100;

const ANCHOR_RECALC_UNSEALED_RETENTION_DAYS = 7;
const ANCHOR_RECALC_SEALED_RETENTION_DAYS = 30;
let anchorRecalcHooks = {};

function setAnchorRecalculationHooks(hooks = {}) {
  anchorRecalcHooks = hooks;
}

function anchorRecalcPermanentError(error) {
  return ["operation_identity_mismatch", "marker_mismatch", "invalid_existing_civil_date"].includes(error?.message);
}

async function recordAnchorRecalcFailure(db, operationRef, error, now) {
  await db.runTransaction(async (transaction) => {
    const snap = await transaction.get(operationRef);
    if (!snap.exists || ["completed", "superseded", "failedPermanent"].includes(snap.data().state)) return;
    const failure = anchorRecalcPermanentError(error)
      ? { state: "failedPermanent", failure: { message: String(error.message), at: now } }
      : retryableOperation(error, snap.data().attempt, now);
    transaction.update(operationRef, { ...failure, lease: null, updated_at: now });
  });
}

async function runAnchorRecalculationPhase(db, operationRef, phase, work, now) {
  try {
    if (anchorRecalcHooks[phase]) await anchorRecalcHooks[phase]();
    return await work();
  } catch (error) {
    await recordAnchorRecalcFailure(db, operationRef, error, now);
    return { state: anchorRecalcPermanentError(error) ? "failedPermanent" : "retryable" };
  }
}
function anchorRecalcOperationId(databaseId, familyId, memberId, eventId, fingerprint) {
  return deterministicOperationId(ANCHOR_RECALC_TYPE, familyId, memberId, eventId, fingerprint, databaseId);
}

async function recalculateMemberAnchors(databaseId, familyId, memberId, beforeMember, afterMember, eventId = "legacy", now = new Date()) {
  if (isTerminalMember(afterMember) || !anchorChanged(beforeMember, afterMember)) return { state: "ignored" };
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const fingerprint = anchorFingerprint(afterMember);
  const operationId = anchorRecalcOperationId(databaseId, familyId, memberId, eventId, fingerprint);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  await db.runTransaction(async (transaction) => {
    const existing = await transaction.get(operationRef);
    if (existing.exists) return;
    transaction.create(operationRef, {
      operation_id: operationId, type: ANCHOR_RECALC_TYPE, family_id: familyId, member_id: memberId,
      event_id: eventId, anchor_fingerprint: fingerprint, state: "generatingTargets", sealed: false,
      generation_cursor: null, targetCount: 0, cursor: 0, manifestDigest: digest([]),
      next_retry_at: now, lease: null, attempt: 0, created_at: now, updated_at: now,
    });
  });
  return runAnchorRecalculationPhase(db, operationRef, "generation", () => (
    resumeAnchorRecalculation(databaseId, familyId, operationId, now)
  ), now);
}

async function supersedeAnchorRecalculation(transaction, operationRef, member, now) {
  transaction.update(operationRef, {
    state: "superseded", terminal_reason: terminalMemberReason(member) || "anchor_changed",
    lease: null, next_retry_at: null, updated_at: now,
  });
}

async function discoverAnchorRecalculations(db, state, now = new Date()) {
  if (anchorRecalcHooks.discovery) await anchorRecalcHooks.discovery({ state });
  const cursorRef = db.collection("systemLifecycleCursors").doc(`${ANCHOR_RECALC_TYPE}-${state}`);
  const cursorSnap = await cursorRef.get();
  const cursor = cursorSnap.data() || {};
  const baseQuery = db.collectionGroup("lifecycleOperations")
    .where("type", "==", ANCHOR_RECALC_TYPE)
    .where("state", "==", state)
    .where("next_retry_at", "<=", now)
    .orderBy("next_retry_at")
    .orderBy("__name__");
  const pageAfter = async (retryAt, documentPath) => {
    if (!retryAt || !documentPath) return baseQuery.limit(5).get();
    const page = await baseQuery
      .startAfter(retryAt, db.doc(documentPath))
      .limit(5)
      .get();
    return page.empty ? baseQuery.limit(5).get() : page;
  };
  const forward = await pageAfter(cursor.next_retry_at, cursor.document_path);
  const forwardAdvance = forward.docs.at(-1);
  let wrapCyclePages = cursor.wrap_cycle_pages || 1;
  let wrapPagesRemaining = cursor.wrap_pages_remaining ?? wrapCyclePages;
  let wrapRetryAt = cursor.wrap_next_retry_at;
  let wrapDocumentPath = cursor.wrap_document_path;
  if (wrapPagesRemaining <= 0) {
    wrapCyclePages *= 2;
    wrapPagesRemaining = wrapCyclePages;
    wrapRetryAt = null;
    wrapDocumentPath = null;
  }
  let wrap;
  if (wrapRetryAt && wrapDocumentPath) {
    wrap = await baseQuery
      .startAfter(wrapRetryAt, db.doc(wrapDocumentPath))
      .limit(5)
      .get();
  } else {
    wrap = await baseQuery.limit(5).get();
  }
  if (wrap.empty) {
    wrap = await baseQuery.limit(5).get();
    wrapCyclePages = 1;
    wrapPagesRemaining = 1;
  }
  wrapPagesRemaining -= 1;
  const rows = [...new Map(
    [...forward.docs, ...wrap.docs].map((row) => [row.ref.path, row])
  ).values()];
  const wrapAdvance = wrap.docs.at(-1);
  if (forwardAdvance || wrapAdvance) {
    await cursorRef.set({
      ...(forwardAdvance ? {
        next_retry_at: forwardAdvance.data().next_retry_at,
        document_path: forwardAdvance.ref.path,
      } : {}),
      ...(wrapAdvance ? {
        wrap_next_retry_at: wrapAdvance.data().next_retry_at,
        wrap_document_path: wrapAdvance.ref.path,
        wrap_cycle_pages: wrapCyclePages,
        wrap_pages_remaining: wrapPagesRemaining,
      } : {}),
      updated_at: now,
    });
  }
  return rows;
}

async function resumeAnchorRecalculation(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  if (!familyId || !operationId) {
    const states = ["generatingTargets", "running", "retryable", "finalizing"];
    const resumed = [];
    const discoveryFailures = [];
    const dueByState = [];
    for (const state of states) {
      try {
        dueByState.push(await discoverAnchorRecalculations(db, state, now));
      } catch (error) {
        const failure = {
          event: "resumer_discovery_index_error",
          state,
          retryable: true,
          code: typeof error?.code === "string" ? error.code : "query_failed",
        };
        console.error(JSON.stringify(failure));
        discoveryFailures.push(failure);
        dueByState.push([]);
      }
    }
    if (discoveryFailures.length) {
      const error = new Error("anchor_recalculation_discovery_failed");
      error.code = "anchor_recalculation_discovery_failed";
      error.retryable = true;
      error.discoveryFailures = discoveryFailures.map(({ state, code }) => ({ state, code }));
      throw error;
    }
    for (const due of dueByState) {
      for (const row of due) {
        const family = row.ref.parent.parent;
        resumed.push(await resumeAnchorRecalculation(databaseId, family.id, row.id, now));
      }
    }
    return { resumed, discoveryFailures };
  }
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  const opSnap = await operationRef.get();
  const operation = opSnap.data();
  if (!operation || ["completed", "superseded", "failedPermanent"].includes(operation.state)) return { operationId, state: operation?.state || "missing" };
  if (operation.state === "retryable") {
    await db.runTransaction(async (transaction) => {
      const current = await transaction.get(operationRef);
      if (current.exists && current.data().state === "retryable") {
        transaction.update(operationRef, { state: current.data().sealed ? "running" : "generatingTargets", next_retry_at: now, updated_at: now });
      }
    });
    return resumeAnchorRecalculation(databaseId, familyId, operationId, now);
  }
  if (operation.state === "generatingTargets") {
    const memberRef = familyRef.collection("members").doc(operation.member_id);
    const memberSnap = await memberRef.get();
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== operation.anchor_fingerprint) {
      await db.runTransaction((transaction) => supersedeAnchorRecalculation(transaction, operationRef, member, now));
      return { operationId, state: "superseded" };
    }
    await db.runTransaction(async (transaction) => {
      const [currentOpSnap, currentMemberSnap] = await Promise.all([transaction.get(operationRef), transaction.get(memberRef)]);
      const currentOp = currentOpSnap.data();
      const currentMember = currentMemberSnap.exists ? currentMemberSnap.data() : null;
      if (!currentOp || currentOp.state !== "generatingTargets") return;
      if ((currentOp.generation_cursor || null) !== (operation.generation_cursor || null)) return;
      if (!currentMember || isTerminalMember(currentMember) || anchorFingerprint(currentMember) !== currentOp.anchor_fingerprint) {
        await supersedeAnchorRecalculation(transaction, operationRef, currentMember, now);
        return;
      }
      let query = familyRef.collection("todos").orderBy("__name__").limit(ANCHOR_RECALC_PAGE_SIZE);
      if (currentOp.generation_cursor) query = query.startAfter(currentOp.generation_cursor);
      const page = await transaction.get(query);
      if (anchorRecalcHooks.generationPage) {
        await anchorRecalcHooks.generationPage({
          cursor: currentOp.generation_cursor || null,
          pageSize: page.size,
        });
      }
      if (page.empty) {
        transaction.update(operationRef, { state: "running", sealed: true, sealed_at: now, cursor: 0, next_retry_at: now, updated_at: now });
        return;
      }
      const targetManifestRef = familyRef.collection("lifecycleOperationTargets").doc(operationId);
      const itemsRef = targetManifestRef.collection("items");
      let count = Number(currentOp.targetCount || 0);
      let rolling = currentOp.manifestDigest || digest([]);
      transaction.set(targetManifestRef, {
        operation_id: operationId,
        updated_at: now,
      }, { merge: true });
      for (const todo of page.docs.map(dataWithId).filter((row) => row.anchor_ref
        && (row.anchor_ref.owner_member_id || row.anchor_ref.member_id) === currentOp.member_id)) {
        const item = { operation_id: operationId, ordinal: count, targetId: todo.id, hash: digest(todo) };
        transaction.set(itemsRef.doc(targetOrdinal(count)), item);
        rolling = digest([rolling, item.targetId, item.hash]);
        count += 1;
      }
      transaction.update(operationRef, {
        generation_cursor: page.docs.at(-1).id, targetCount: count, manifestDigest: rolling,
        next_retry_at: now, updated_at: now,
      });
    });
    return { operationId, state: "generatingTargets" };
  }
  if (operation.state === "running") {
    await runAnchorRecalculationPhase(db, operationRef, "effect", () => (
      applyAnchorRecalculationChunk(databaseId, familyId, operationId, now)
    ), now);
  }
  const latest = (await operationRef.get()).data();
  if (latest?.state === "finalizing") {
    await runAnchorRecalculationPhase(db, operationRef, "finalizer", () => (
      finalizeAnchorRecalculation(databaseId, familyId, operationId, now)
    ), now);
  }
  return { operationId, state: (await operationRef.get()).data()?.state };
}

async function applyAnchorRecalculationChunk(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(operationRef);
    const op = opSnap.data();
    if (!op || op.state !== "running" || !op.sealed) return { state: op?.state || "missing" };
    if (!canClaimLease(op, ANCHOR_RECALC_LEASE_OWNER, now)) return { state: op.state, leased: true };
    const memberSnap = await transaction.get(familyRef.collection("members").doc(op.member_id));
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== op.anchor_fingerprint) {
      await supersedeAnchorRecalculation(transaction, operationRef, member, now);
      return { state: "superseded" };
    }
    const items = await transaction.get(familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items")
      .orderBy("__name__").startAt(targetOrdinal(Number(op.cursor || 0))).limit(ANCHOR_RECALC_PAGE_SIZE));
    if (items.empty) {
      transaction.update(operationRef, { state: "finalizing", next_retry_at: now, updated_at: now });
      return { state: "finalizing" };
    }
    const targetItems = items.docs.map((itemDoc) => itemDoc.data());
    const markerRefs = targetItems.map((item) => familyRef.collection("lifecycleMarkers").doc(deterministicMarkerId(operationId, item.targetId)));
    const todoRefs = targetItems.map((item) => familyRef.collection("todos").doc(item.targetId));
    const [markerSnaps, todoSnaps] = await Promise.all([
      transaction.getAll(...markerRefs),
      transaction.getAll(...todoRefs),
    ]);
    transaction.update(operationRef, {
      lease: leaseFor(operationId, ANCHOR_RECALC_LEASE_OWNER, now, ANCHOR_RECALC_LEASE_MS),
    });
    let changed = 0; let noop = 0; let skipped = 0;
    for (let index = 0; index < targetItems.length; index += 1) {
      const item = targetItems[index];
      if (markerSnaps[index].exists) continue;
      const todoSnap = todoSnaps[index];
      const todo = todoSnap.exists ? dataWithId(todoSnap) : null;
      const update = todo
        ? planMemberAnchorRecalculation({ todos: [todo] }, op.member_id, {}, member, now)[0] : null;
      const changedFields = update && Object.entries(update.fields)
        .some(([key, value]) => key !== "updated_at" && key !== "updated_by" && JSON.stringify(todo[key]) !== JSON.stringify(value));
      if (update && changedFields) { transaction.update(todoRefs[index], update.fields); changed += 1; } else if (update) noop += 1; else skipped += 1;
      transaction.create(markerRefs[index], {
        operation_id: operationId,
        target_id: item.targetId,
        status: update ? (changedFields ? "complete" : "noop") : "skipped",
        before_snapshot: anchorActivitySnapshot(todo),
        after_snapshot: anchorActivitySnapshot(update && changedFields ? { ...todo, ...update.fields } : todo),
        completed_at: now,
      });
    }
    if (anchorRecalcHooks.effectChunk) {
      await anchorRecalcHooks.effectChunk({
        cursor: Number(op.cursor || 0),
        itemCount: targetItems.length,
      });
    }
    const cursor = Number(op.cursor || 0) + items.size;
    transaction.update(operationRef, {
      cursor, state: cursor >= Number(op.targetCount || 0) ? "finalizing" : "running",
      counters: { ...(op.counters || {}), changed: Number(op.counters?.changed || 0) + changed, noop: Number(op.counters?.noop || 0) + noop, skipped: Number(op.counters?.skipped || 0) + skipped },
      next_retry_at: now, lease: null, updated_at: now,
    });
    return { state: cursor >= Number(op.targetCount || 0) ? "finalizing" : "running" };
  });
}
async function purgeExpiredAnchorRecalculations(databaseId, now = new Date(), limit = 25) {
  const db = dbFor(databaseId);
  const terminalStates = ["completed", "superseded", "failedPermanent"];
  const unsealedCutoff = new Date(now.getTime() - ANCHOR_RECALC_UNSEALED_RETENTION_DAYS * 86400000);
  const sealedCutoff = new Date(now.getTime() - ANCHOR_RECALC_SEALED_RETENTION_DAYS * 86400000);
  const unsealedLimit = Math.ceil(limit / 2);
  const sealedLimit = Math.floor(limit / 2);
  const [unsealed, sealed] = await Promise.all([
    db.collectionGroup("lifecycleOperations")
      .where("type", "==", ANCHOR_RECALC_TYPE)
      .where("state", "in", terminalStates)
      .where("sealed", "==", false)
      .where("updated_at", "<", unsealedCutoff)
      .orderBy("updated_at")
      .limit(unsealedLimit)
      .get(),
    db.collectionGroup("lifecycleOperations")
      .where("type", "==", ANCHOR_RECALC_TYPE)
      .where("state", "in", terminalStates)
      .where("sealed", "==", true)
      .where("updated_at", "<", sealedCutoff)
      .orderBy("updated_at")
      .limit(sealedLimit)
      .get(),
  ]);
  const terminal = { docs: [...unsealed.docs, ...sealed.docs] };
  const childDeleteLimit = Math.floor((MAX_WRITES - 2) / 2);
  let deleted = 0;
  for (const opSnap of terminal.docs) {
    const familyRef = opSnap.ref.parent.parent;
    const operationId = opSnap.id;
    const targetManifestRef = familyRef.collection("lifecycleOperationTargets").doc(operationId);
    const [items, markers] = await Promise.all([
      targetManifestRef.collection("items").limit(childDeleteLimit).get(),
      familyRef.collection("lifecycleMarkers")
        .where("operation_id", "==", operationId).limit(childDeleteLimit).get(),
    ]);
    const batch = db.batch();
    for (const row of items.docs) batch.delete(row.ref);
    for (const row of markers.docs) batch.delete(row.ref);
    const childrenExhausted = items.size < childDeleteLimit && markers.size < childDeleteLimit;
    if (childrenExhausted) {
      batch.delete(targetManifestRef);
      batch.delete(opSnap.ref);
    }
    await batch.commit();
    if (childrenExhausted) deleted += 1;
  }
  return { deleted };
}

async function finalizeAnchorRecalculation(databaseId, familyId, operationId, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const operationRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(operationRef);
    const op = opSnap.data();
    if (!op || op.state === "completed" || op.state === "superseded") return { state: op?.state || "missing" };
    if (op.state !== "finalizing" || Number(op.cursor || 0) !== Number(op.targetCount || 0)) return { state: op.state };
    const terminalMarkerCount = Number(op.counters?.changed || 0)
      + Number(op.counters?.noop || 0)
      + Number(op.counters?.skipped || 0);
    if (terminalMarkerCount !== Number(op.targetCount || 0)) return { state: "finalizing" };
    const memberSnap = await transaction.get(familyRef.collection("members").doc(op.member_id));
    const member = memberSnap.exists ? memberSnap.data() : null;
    if (!member || isTerminalMember(member) || anchorFingerprint(member) !== op.anchor_fingerprint) {
      await supersedeAnchorRecalculation(transaction, operationRef, member, now);
      return { state: "superseded" };
    }
    const changedMarkerSnap = await transaction.get(
      familyRef.collection("lifecycleMarkers")
        .where("operation_id", "==", operationId)
        .where("status", "==", "complete")
        .limit(20)
    );
    const changedMarkers = changedMarkerSnap.docs
      .map((row) => row.data())
      .map((marker) => ({
        ...marker,
        before_snapshot: marker.before_snapshot?.subject_member_id === op.member_id
          ? { ...marker.before_snapshot, subject_name: member.name || null }
          : marker.before_snapshot,
        after_snapshot: marker.after_snapshot?.subject_member_id === op.member_id
          ? { ...marker.after_snapshot, subject_name: member.name || null }
          : marker.after_snapshot,
      }));
    const activityRef = familyRef.collection("activities").doc(
      deterministicActivityId(operationId, "summary")
    );
    if (anchorRecalcHooks.finalizerCommit) {
      await anchorRecalcHooks.finalizerCommit({ targetCount: Number(op.targetCount || 0) });
    }
    if (!(await transaction.get(activityRef)).exists) {
      const preview = changedMarkers.slice(0, 20);
      transaction.create(activityRef, transitionActivity({
        action: ".memberAnchorRecalculated",
        familyId,
        targetTodoIds: changedMarkers.slice(0, 100).map((marker) => marker.target_id),
        before: preview.map((marker) => marker.before_snapshot).filter(Boolean),
        after: preview.map((marker) => marker.after_snapshot).filter(Boolean),
        now,
        operationId,
        extra: {
          summary: {
            target_count: op.targetCount,
            ...(op.counters || {}),
            preview_count: preview.length,
            target_ids_truncated: Number(op.counters?.changed || 0) > changedMarkers.length,
          },
        },
      }));
    }
    transaction.update(operationRef, { state: "completed", completed_at: now, next_retry_at: null, lease: null, updated_at: now });
    return { state: "completed" };
  });
}

async function cascadeMemberHardDelete(databaseId, familyId, memberId, now = new Date()) {
  const db = dbFor(databaseId);
  const [todos, subscriptions] = await Promise.all([
    queryFamilyTodos(db, familyId, memberId),
    queryFamilySubscriptions(db, familyId, memberId),
  ]);
  const targetIds = [
    ...todos.filter((todo) => todo.status === "pending").map((todo) => `todo:${todo.id}`),
    ...subscriptions.filter((subscription) => subscription.subject_member_id === memberId).map((subscription) => `subscription:${subscription.id}`),
  ];
  const operation = await createLifecycleOperation(databaseId, familyId, "member-cascade", targetIds, {}, now);
  const completedTodoIds = new Set();
  const clearedSubscriptionIds = new Set();
  let result;
  do {
    result = await claimLifecycleOperationChunk(databaseId, familyId, operation.operationId, "member-cascade", async (transaction, target, familyRef) => {
      const isTodo = target.targetId.startsWith("todo:");
      const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
      const ref = familyRef.collection(isTodo ? "todos" : "guideSubscriptions").doc(id);
      const snap = await transaction.get(ref);
      if (!snap.exists) return 0;
      const before = dataWithId(snap);
      if (isTodo) {
        if (before.status !== "pending") return 0;
        const fields = { ...archiveFields("pending", now), subscription_id: null };
        transaction.update(ref, fields);
        transaction.create(
          familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId)
          ),
          transitionActivity({
            action: ".memberDeleted",
            familyId,
            targetTodoIds: [id],
            before: [before],
            after: [{ ...before, ...fields }],
            previousStatus: "pending",
            now,
            operationId: operation.operationId,
          })
        );
        completedTodoIds.add(id);
        return 2;
      } else {
        if (before.subject_member_id !== memberId) return 0;
        transaction.update(ref, { subject_member_id: null, member_deleted_at: now, deleted_subscription_snapshot: before, updated_at: now });
        clearedSubscriptionIds.add(id);
        return 1;
      }
    }, now);
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async () => {}, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");
  return { operationId: operation.operationId, archivedTodoIds: [...completedTodoIds].sort(), clearedSubscriptionIds: [...clearedSubscriptionIds].sort(), state: result.state };
}
async function cascadeMemberArchive(databaseId, familyId, memberId, now = new Date(), restore = false) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const todos = await queryFamilyTodos(db, familyId, memberId);
  const candidates = restore
    ? todos.filter((todo) => todo.status === "archived"
      && todo.member_archive_provenance?.member_id === memberId
      && ["pending", "done", "skipped"].includes(todo.previous_status))
    : todos.filter((todo) => todo.status === "pending");
  const operation = await createLifecycleOperation(
    databaseId,
    familyId,
    restore ? "member-restore-cascade" : "member-archive-cascade",
    candidates.map((todo) => `todo:${todo.id}`),
    {},
    now,
    { subject: memberId },
  );
  let result;
  do {
    result = await claimLifecycleOperationChunk(
      databaseId,
      familyId,
      operation.operationId,
      restore ? "member-restore" : "member-archive",
      async (transaction, target) => {
        const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
        const ref = familyRef.collection("todos").doc(id);
        const snap = await transaction.get(ref);
        if (!snap.exists) return 0;
        const before = dataWithId(snap);
        if (restore) {
          const provenance = before.member_archive_provenance;
          if (before.status !== "archived" || provenance?.member_id !== memberId
            || !["pending", "done", "skipped"].includes(before.previous_status)) return 0;
          const fields = {
            status: before.previous_status,
            archived_at: null,
            archived_by: null,
            deleted_at: null,
            pending_purge_at: null,
            previous_status: null,
            member_archive_provenance: null,
            updated_at: now,
          };
          transaction.update(ref, fields);
          transaction.create(
            familyRef.collection("activities").doc(
              deterministicActivityId(operation.operationId, target.markerId)
            ),
            transitionActivity({
              action: ".memberRestored",
              familyId,
              targetTodoIds: [id],
              before: [before],
              after: [{ ...before, ...fields }],
              previousStatus: before.previous_status,
              now,
              operationId: operation.operationId,
            })
          );
          return 2;
        }
        if (before.status !== "pending") return 0;
        const fields = {
          ...archiveFields("pending", now),
          member_archive_provenance: { member_id: memberId, operation_id: operation.operationId },
        };
        transaction.update(ref, fields);
        transaction.create(
          familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId)
          ),
          transitionActivity({
            action: ".memberArchived",
            familyId,
            targetTodoIds: [id],
            before: [before],
            after: [{ ...before, ...fields }],
            previousStatus: "pending",
            now,
            operationId: operation.operationId,
          })
        );
        return 2;
      },
      now,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async () => {}, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");
  return {
    operationId: operation.operationId,
    affectedTodoIds: candidates.map((todo) => todo.id).sort(),
    state: result.state,
    restore,
  };
}
async function archiveMember(databaseId, uid, familyId, actorMemberId, memberId, reason, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const memberRef = familyRef.collection("members").doc(memberId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const memberSnap = await transaction.get(memberRef);
    if (!memberSnap.exists) throw new Error("member_not_found");
    const member = memberSnap.data() || {};
    if (member.deleted_at != null || member.role === "parent") throw new Error("member_not_archivable");
    if (member.archived_at != null) {
      return {
        ok: true,
        memberId,
        revision: Number(member.revision || 0),
        state: "completed",
        replayed: true,
      };
    }
    const revision = Number(member.revision || 0) + 1;
    transaction.update(memberRef, {
      archived_at: now,
      archived_by: uid,
      deletion_reason: reason,
      revision,
      updated_at: now,
    });
    return {
      ok: true,
      memberId,
      revision,
      state: "completed",
      replayed: false,
    };
  });
}
async function restoreMember(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  memberId,
  restoreTodos,
  expectedMemberRevision,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const memberRef = familyRef.collection("members").doc(memberId);
  if (!restoreTodos) {
    return db.runTransaction(async (transaction) => {
      await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
      const memberSnap = await transaction.get(memberRef);
      if (!memberSnap.exists) throw new Error("member_not_found");
      const member = memberSnap.data() || {};
      if (member.deleted_at != null) throw new Error("member_not_archived");
      if ([expectedMemberRevision + 1, expectedMemberRevision + 2].includes(Number(member.revision || 0))
          && member.archived_at == null) {
        return {
          ok: true,
          operationId: `member-restore:${familyId}:${memberId}:${expectedMemberRevision}:member`,
          memberId,
          restoreTodos: false,
          revision: Number(member.revision || 0),
          state: "completed",
          replayed: true,
        };
      }
      const currentRevision = Number(member.revision || 0);
      if (currentRevision !== expectedMemberRevision && currentRevision !== expectedMemberRevision + 1) {
        throw new Error("stale_member_revision");
      }
      if (member.archived_at == null) throw new Error("member_not_archived");
      const revision = currentRevision + 1;
      transaction.update(memberRef, {
        archived_at: null,
        archived_by: null,
        deletion_reason: null,
        revision,
        updated_at: now,
      });
      return {
        ok: true,
        operationId: `member-restore:${familyId}:${memberId}:${expectedMemberRevision}:member`,
        memberId,
        restoreTodos: false,
        revision,
        state: "completed",
        replayed: false,
      };
    });
  }

  await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
  });
  const replayOperationId = deterministicOperationId("member-restore", familyId, memberId);
  const replayOperation = await familyRef.collection("lifecycleOperations").doc(replayOperationId).get();
  if (replayOperation.exists && replayOperation.data()?.state === "completed") {
    return {
      ok: true,
      operationId: replayOperationId,
      memberId,
      restoreTodos: true,
      restoredTodoIds: [],
      revision: Number(replayOperation.data()?.revision || expectedMemberRevision + 1),
      state: "completed",
      replayed: true,
    };
  }
  const member = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const memberSnap = await transaction.get(memberRef);
    if (!memberSnap.exists) throw new Error("member_not_found");
    return memberSnap.data() || {};
  });
  const archivedRevision = Number(member.revision || 0);
  if (archivedRevision !== expectedMemberRevision && archivedRevision !== expectedMemberRevision + 1) {
    throw new Error("stale_member_revision");
  }
  if (member.archived_at == null || member.deleted_at != null) throw new Error("member_not_archived");

  const candidates = (await queryFamilyTodos(db, familyId, memberId)).filter((todo) => (
    todo.status === "archived"
      && todo.member_archive_provenance?.member_id === memberId
      && ["pending", "done", "skipped"].includes(todo.previous_status)
  ));
  const operation = await createLifecycleOperation(
    databaseId,
    familyId,
    "member-restore",
    candidates.map((todo) => `todo:${todo.id}`),
    {},
    now,
    { subject: memberId, revision: archivedRevision },
  );
  let result;
  do {
    result = await claimLifecycleOperationChunk(
      databaseId,
      familyId,
      operation.operationId,
      "member-restore",
      async (transaction, target) => {
        const id = target.targetId.slice(target.targetId.indexOf(":") + 1);
        const ref = familyRef.collection("todos").doc(id);
        const snap = await transaction.get(ref);
        if (!snap.exists) return 0;
        const before = dataWithId(snap);
        const provenance = before.member_archive_provenance;
        if (before.status !== "archived" || provenance?.member_id !== memberId
          || !["pending", "done", "skipped"].includes(before.previous_status)) return 0;
        const fields = {
          status: before.previous_status,
          archived_at: null,
          archived_by: null,
          deleted_at: null,
          pending_purge_at: null,
          previous_status: null,
          member_archive_provenance: null,
          updated_at: now,
        };
        transaction.update(ref, fields);
        transaction.create(
          familyRef.collection("activities").doc(
            deterministicActivityId(operation.operationId, target.markerId)
          ),
          transitionActivity({
            action: ".memberRestored",
            familyId,
            targetTodoIds: [id],
            before: [before],
            after: [{ ...before, ...fields }],
            previousStatus: before.previous_status,
            now,
            operationId: operation.operationId,
          })
        );
        return 2;
      },
      now,
    );
    if (result.state === "finalizing") {
      result = await finalizeLifecycleOperation(databaseId, familyId, operation.operationId, async (transaction) => {
        const authority = await assertTransactionAuthority(
          transaction,
          db,
          uid,
          familyId,
          actorMemberId
        );
        const currentSnap = await transaction.get(memberRef);
        if (!currentSnap.exists) throw new Error("member_not_found");
        const current = currentSnap.data() || {};
        if (Number(current.revision || 0) !== archivedRevision) throw new Error("stale_member_revision");
        if (current.archived_at == null || current.deleted_at != null) throw new Error("member_not_archived");
        transaction.update(memberRef, {
          archived_at: null,
          archived_by: null,
          deletion_reason: null,
          revision: archivedRevision + 1,
          updated_at: now,
        });
        transaction.create(familyRef.collection("activities").doc(
          deterministicActivityId(operation.operationId, "member"),
        ), {
          action: ".memberRestored",
          family_id: familyId,
          ...activityActorFields(actorMemberId, authority.actorSnap.data()),
          target_member_ids: [memberId],
          target_todo_ids: [],
          before_snapshot: [{ id: memberId, ...current }],
          after_snapshot: [{
            id: memberId,
            ...current,
            archived_at: null,
            archived_by: null,
            revision: archivedRevision + 1,
          }],
          previous_status: null,
          created_at: now,
          acknowledged_at: now,
          operation_id: operation.operationId,
        });
      }, now);
      break;
    }
  } while (result.state !== "completed" && result.state !== "failedPermanent");

  return {
    ok: result.state === "completed",
    operationId: operation.operationId,
    memberId,
    restoreTodos: true,
    restoredTodoIds: candidates.map((todo) => todo.id).sort(),
    revision: archivedRevision + 1,
    state: result.state,
    replayed: result.state === "completed" && member.archived_at == null,
  };
}

async function validateChainShiftActor(databaseId, familyId, actorMemberId, uid) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const [familySnap, actorSnap] = await Promise.all([
    familyRef.get(),
    familyRef.collection("members").doc(actorMemberId).get(),
  ]);
  if (!familySnap.exists) return { ok: false, reason: "family_not_found" };
  const family = familySnap.data() || {};
  if (!Array.isArray(family.user_ids) || !family.user_ids.includes(uid)) {
    return { ok: false, reason: "not_family_member" };
  }
  if (family.deleted_at != null) return { ok: false, reason: "family_deleted" };
  if (Array.isArray(family.archived_parent_user_ids) && family.archived_parent_user_ids.includes(uid)) {
    return { ok: false, reason: "archived_parent" };
  }
  if (!Array.isArray(family.active_parent_user_ids) || !family.active_parent_user_ids.includes(uid)) {
    return { ok: false, reason: "not_active_parent" };
  }
  if (!actorSnap.exists) return { ok: false, reason: "actor_member_not_found" };
  const actor = actorSnap.data() || {};
  if (actor.role !== "parent" || actor.user_id !== uid || actor.archived_at != null || actor.deleted_at != null) {
    return { ok: false, reason: "actor_member_mismatch" };
  }
  return { ok: true };
}

function requireOperationId(operationId) {
  if (typeof operationId !== "string" || operationId.length < 1 || operationId.length > 128
    || !/^[A-Za-z0-9._:-]+$/.test(operationId)) {
    throw new Error("invalid_operation_id");
  }
  return operationId;
}

function chainShiftRequestFields(targetTodoId, chainIntent, revisions) {
  if (typeof targetTodoId !== "string" || !targetTodoId || targetTodoId.includes("/")) {
    throw new Error("target_todo_required");
  }
  validateChainIntent(chainIntent);
  const intentKeys = chainIntent.kind === "pinned" ? ["kind", "window_start", "window_end"] : ["kind", "offset"];
  if (Object.keys(chainIntent).some((key) => !intentKeys.includes(key))
    || (chainIntent.kind === "relativeOffset" && (Array.isArray(chainIntent.offset)
      || [["weekOfYear", "week_of_year"], ["weekOfMonth", "week_of_month"]].some(([camel, snake]) =>
        chainIntent.offset[camel] !== undefined && chainIntent.offset[snake] !== undefined
        && chainIntent.offset[camel] !== chainIntent.offset[snake])))) {
    throw new Error("invalid_chain_intent");
  }
  const intent = chainIntent.kind === "pinned"
    ? { kind: "pinned", window_start: chainIntent.window_start, window_end: chainIntent.window_end }
    : { kind: "relativeOffset", offset: {
      year: chainIntent.offset.year ?? 0,
      month: chainIntent.offset.month ?? 0,
      week_of_year: chainIntent.offset.weekOfYear ?? chainIntent.offset.week_of_year ?? 0,
      week_of_month: chainIntent.offset.weekOfMonth ?? chainIntent.offset.week_of_month ?? 0,
      day: chainIntent.offset.day ?? 0,
    } };
  if (!revisions || typeof revisions !== "object" || Array.isArray(revisions)) {
    throw new Error("expected_updated_at_by_todo_id_required");
  }
  const ids = Object.keys(revisions).sort();
  if (!ids.includes(targetTodoId) || ids.some((id) => !id || id.includes("/"))) {
    throw new Error("incomplete_chain_scope");
  }
  const expected = Object.fromEntries(ids.map((id) => {
    const date = normalizeDate(revisions[id]);
    if (!date) throw new Error("expected_updated_at_by_todo_id_required");
    return [id, date.toISOString()];
  }));
  return { target_todo_id: targetTodoId, chain_intent: intent, expected_updated_at_by_todo_id: expected };
}

function assertChainShiftRegistration(operation, uid, memberId, fields) {
  const payload = operation.payload || {};
  if (operation.schema_version !== 1 || operation.type !== "scheduleShift"
    || operation.actor_uid !== uid || operation.actor_member_id !== memberId
    || payload.actor_member_id !== memberId || fields.chain_intent.kind !== "relativeOffset") {
    throw new Error("operation_request_mismatch");
  }
  let registered;
  try {
    registered = chainShiftRequestFields(payload.target_todo_id,
      { kind: "relativeOffset", offset: payload.offset }, payload.expected_updated_at_by_todo_id);
  } catch {
    throw new Error("operation_request_mismatch");
  }
  if (JSON.stringify(registered) !== JSON.stringify(fields)
    || !Array.isArray(payload.affected_todo_ids)
    || JSON.stringify([...payload.affected_todo_ids].sort()) !== JSON.stringify(Object.keys(fields.expected_updated_at_by_todo_id).sort())) {
    throw new Error("operation_request_mismatch");
  }
}

async function commitChainShift(
  databaseId,
  uid,
  targetTodoId,
  chainIntent,
  expectedUpdatedAtByTodoId,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  return db.runTransaction(async (transaction) => {
    const userRef = db.collection("users").doc(uid);
    const userSnap = await transaction.get(userRef);
    if (!userSnap.exists || !userSnap.data()?.family_id) throw new Error("not_family_member");
    const familyId = userSnap.data().family_id;
    const scopedFamilyRef = db.collection("family").doc(familyId);
    const memberId = userSnap.data().member_id;
    const [familySnap, actorSnap] = await Promise.all([
      transaction.get(scopedFamilyRef),
      transaction.get(scopedFamilyRef.collection("members").doc(memberId)),
    ]);
    if (!familySnap.exists || familySnap.data()?.deleted_at != null) throw new Error("family_not_found");
    const family = familySnap.data() || {};
    if (!family.active_parent_user_ids?.includes(uid)
      || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
    if (!actorSnap.exists || actorSnap.data()?.role !== "parent" || actorSnap.data()?.user_id !== uid
      || actorSnap.data()?.archived_at != null || actorSnap.data()?.deleted_at != null) {
      throw new Error("actor_member_mismatch");
    }

    const requestFields = chainShiftRequestFields(targetTodoId, chainIntent, expectedUpdatedAtByTodoId);
    const requestBinding = {
      version: 1,
      canonical_request: JSON.stringify({
        database_id: databaseId,
        family_id: familyId,
        operation_id: operationId,
        actor_uid: uid,
        actor_member_id: memberId,
        ...requestFields,
      }),
    };
    const activityRef = scopedFamilyRef.collection("activities").doc(
      deterministicActivityId(operationId, "commit"),
    );
    const existingActivity = await transaction.get(activityRef);
    if (existingActivity.exists) {
      const receipt = existingActivity.data() || {};
      const binding = receipt.request_binding;
      if (!binding || binding.version !== 1 || typeof binding.canonical_request !== "string"
        || Object.keys(binding).sort().join(",") !== "canonical_request,version") {
        throw new Error("invalid_idempotency_receipt");
      }
      if (binding.canonical_request !== requestBinding.canonical_request) {
        throw new Error("idempotency_request_mismatch");
      }
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at || receipt.created_at);
      const snapshots = Array.isArray(receipt.after_snapshot) ? receipt.after_snapshot : [];
      const updatedAt = normalizeDate(receipt.updated_at || snapshots.map((row) => row.updated_at).sort().pop() || receipt.created_at);
      if (receipt.action !== ".todoShifted" || !acknowledgedAt || !updatedAt) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        updatedTodoIds: receipt.target_todo_ids || [],
        updatedTodos: snapshots.map(callableTodoSnapshot),
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
        activityId: activityRef.id,
        replayed: true,
      };
    }

    const operationSnap = await transaction.get(scopedFamilyRef.collection("operations").doc(operationId));
    if (operationSnap.exists) assertChainShiftRegistration(operationSnap.data(), uid, memberId, requestFields);

    const targetRef = scopedFamilyRef.collection("todos").doc(targetTodoId);
    const targetSnapshot = await transaction.get(targetRef);
    if (!targetSnapshot.exists) throw new Error("todo_not_found");
    const target = dataWithId(targetSnapshot);
    if (target.status !== "pending") throw new Error("target_not_pending");
    let candidates;
    if (!target.subscription_id) {
      if (target.guide_id) throw new Error("target_not_in_scope");
      candidates = [target];
    } else {
      const scopeSnapshot = await transaction.get(scopedFamilyRef.collection("todos")
        .where("subscription_id", "==", target.subscription_id));
      candidates = scopeSnapshot.docs.map(dataWithId).filter((todo) => todo.status === "pending"
        && todo.subject_member_id === target.subject_member_id);
    }
    const chronological = (a, b) => String(a.window_start || "").localeCompare(String(b.window_start || ""))
      || (normalizeDate(a.created_at)?.getTime() || 0) - (normalizeDate(b.created_at)?.getTime() || 0)
      || a.id.localeCompare(b.id);
    candidates.sort(chronological);
    const targetIndex = candidates.findIndex((todo) => todo.id === targetTodoId);
    if (targetIndex < 0) throw new Error("target_not_in_scope");
    const predecessor = targetIndex > 0 ? candidates[targetIndex - 1] : null;
    const beforeTodos = candidates.slice(targetIndex);
    const result = planChainShiftCommit({
      beforeTodos,
      predecessorTodo: predecessor,
      targetTodoId,
      chainIntent,
      expectedUpdatedAtByTodoId,
      actorMemberId: memberId,
      now,
    });
    if (!result.ok) {
      const activity = transitionActivity({
        action: result.activity.action,
        familyId,
        actorMemberId: memberId,
        actor: actorSnap.data(),
        targetTodoIds: result.activity.target_todo_ids,
        before: result.activity.before_snapshot,
        after: result.activity.after_snapshot,
        previousStatus: result.activity.previous_status,
        now,
        operationId,
      });
      assertActivityFits(activityRef.path, activity);
      transaction.create(activityRef, activity);
      return result;
    }
    const updatedTodos = result.todoUpdates.map((update) => ({ ...update.before, ...update.fields }));
    const activity = transitionActivity({
      action: ".todoShifted",
      familyId,
      actorMemberId: memberId,
      actor: actorSnap.data(),
      targetTodoIds: result.todoUpdates.map((update) => update.id).sort(),
      before: beforeTodos,
      after: updatedTodos,
      now,
      operationId,
      extra: { updated_at: now, request_binding: requestBinding },
    });
    assertActivityFits(activityRef.path, activity);
    for (const update of result.todoUpdates) {
      transaction.update(scopedFamilyRef.collection("todos").doc(update.id), update.fields);
    }
    transaction.create(activityRef, activity);
    return {
      ok: true,
      updatedTodoIds: result.todoUpdates.map((update) => update.id).sort(),

      updatedTodos: updatedTodos.map(callableTodoSnapshot),
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId: activityRef.id,
      replayed: false,
    };
  });
}
async function createCustomTodos(databaseId, uid, payload, now = new Date()) {
  const db = dbFor(databaseId);
  return db.runTransaction(async (transaction) => {
    if (!payload || typeof payload !== "object") throw new Error("invalid_custom_payload");
    const { operationId, title, memberIds = [], subjectKind = "family", windowStart, windowEnd,
      precision = "day", dueAt = null, guideId = null } = payload;
    if (typeof operationId !== "string" || operationId.length < 1 || operationId.length > 128
      || !/^[A-Za-z0-9._:-]+$/.test(operationId)) throw new Error("invalid_operation_id");
    if (typeof title !== "string" || title.trim().length < 1 || title.trim().length > 200) throw new Error("invalid_title");
    if (!["family", "member"].includes(subjectKind) || !Array.isArray(memberIds)
      || (subjectKind === "family" && memberIds.length !== 0)
      || (subjectKind === "member" && (memberIds.length < 1 || memberIds.length > 50))
      || new Set(memberIds).size !== memberIds.length || memberIds.some((id) => typeof id !== "string" || !id)) {
      throw new Error("invalid_subject_members");
    }
    if (guideId != null) throw new Error("custom_guide_forbidden");
    if (!isStrictCivilDate(windowStart) || !isStrictCivilDate(windowEnd) || windowStart > windowEnd) {
      throw new Error("invalid_pinned_window");
    }
    if (!["day", "week", "month"].includes(precision)) throw new Error("invalid_precision");
    const parsedDueAt = dueAt == null ? null : normalizeDate(dueAt);
    if (dueAt != null && !parsedDueAt) throw new Error("invalid_due_at");
    if (parsedDueAt && precision !== "day") throw new Error("due_at_requires_day_precision");
    const userSnap = await transaction.get(db.collection("users").doc(uid));
    if (!userSnap.exists || !userSnap.data()?.family_id) throw new Error("not_family_member");
    const familyId = userSnap.data().family_id;
    const actorMemberId = userSnap.data().member_id;
    const familyRef = db.collection("family").doc(familyId);
    const [familySnap, actorSnap] = await Promise.all([
      transaction.get(familyRef), transaction.get(familyRef.collection("members").doc(actorMemberId)),
    ]);
    const family = familySnap.data() || {};
    const actor = actorSnap.data() || {};
    if (!familySnap.exists || family.deleted_at != null || !family.active_parent_user_ids?.includes(uid)
      || !actorSnap.exists || actor.role !== "parent" || actor.user_id !== uid
      || actor.archived_at != null || actor.deleted_at != null) throw new Error("not_active_parent");
    const memberRefs = memberIds.map((memberId) => familyRef.collection("members").doc(memberId));
    const memberSnaps = memberRefs.length ? await transaction.getAll(...memberRefs) : [];
    if (memberSnaps.some((snap) => !snap.exists || snap.data()?.archived_at != null || snap.data()?.deleted_at != null)) {
      throw new Error("invalid_subject_members");
    }
    const activityRef = familyRef.collection("activities").doc(deterministicActivityId(`custom-${operationId}`, "create"));
    const existing = await transaction.get(activityRef);
    if (existing.exists) {
      const receipt = existing.data() || {};
      const snapshots = Array.isArray(receipt.after_snapshot) ? receipt.after_snapshot : [];
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at || receipt.created_at);
      if (receipt.action !== ".todoCreated" || !acknowledgedAt) throw new Error("invalid_idempotency_receipt");
      return { ok: true, createdTodos: snapshots.map(callableTodoSnapshot), updatedAt: acknowledgedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(), activityId: activityRef.id, replayed: true };
    }
    const subjects = subjectKind === "family" ? [null] : memberIds;
    const createdTodos = subjects.map((subjectMemberId) => {
      const id = `custom-${digest({ operationId, subjectMemberId }).slice(0, 40)}`;
      return {
        id, title: title.trim(), subject_kind: subjectKind, subject_member_id: subjectMemberId,
        guide_id: null, subscription_id: null, source_guide_id: null, source_guide_item_id: null,
        guide_version: null, anchor_ref: null, anchor_offset: null, schedule_rule: null,
        shift_intent: { kind: "pinned", start: windowStart, end: windowEnd, precision },
        window_start: windowStart, window_end: windowEnd, precision, due_at: parsedDueAt, status: "pending",
        memo: null, completed_at: null, archived_at: null, archived_by: null, deleted_at: null,
        pending_purge_at: null, previous_status: null, task_type: null, sort_order: Number.MAX_SAFE_INTEGER,
        created_at: now, updated_at: now, updated_by: actorMemberId, completed_by: null,
      };
    });
    for (const todo of createdTodos) transaction.create(familyRef.collection("todos").doc(todo.id), todo);
    transaction.create(activityRef, transitionActivity({
      action: ".todoCreated",
      familyId,
      actorMemberId,
      actor: actorSnap.data(),
      targetTodoIds: createdTodos.map((todo) => todo.id),
      before: [],
      after: createdTodos,
      now,
      operationId,
      extra: { updated_at: now },
    }));
    return { ok: true, createdTodos: createdTodos.map(callableTodoSnapshot), updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(), activityId: activityRef.id, replayed: false };
  });
}
async function applyCriticalGuideUpgrade(databaseId, guideId, guideData, toVersion, now = new Date(), scope = null) {
  const db = dbFor(databaseId);
  let subscriptionQuery = scope?.familyId
    ? db.collection("family").doc(scope.familyId).collection("guideSubscriptions")
    : db.collectionGroup("guideSubscriptions");
  subscriptionQuery = subscriptionQuery
    .where("guide_id", "==", guideId)
    .where("guide_version", "<", toVersion);
  const subscriptionSnapshot = await subscriptionQuery.get();
  const scopedSubscriptions = scope?.subjectMemberId
    ? subscriptionSnapshot.docs.filter((doc) => doc.data()?.subject_member_id === scope.subjectMemberId)
    : subscriptionSnapshot.docs;
  const familyGroups = new Map();
  for (const subscriptionSnap of scopedSubscriptions) {
    const familyRef = subscriptionSnap.ref.parent.parent;
    if (!familyRef) continue;
    const key = familyRef.id;
    if (!familyGroups.has(key)) familyGroups.set(key, { familyRef, subscriptions: [] });
    familyGroups.get(key).subscriptions.push(dataWithId(subscriptionSnap));
  }

  const results = [];
  for (const { familyRef, subscriptions } of familyGroups.values()) {
    const memberIds = [...new Set(subscriptions.map((row) => row.subject_member_id).filter(Boolean))];
    const [memberSnaps, todoSnapsBySubscription] = await Promise.all([
      Promise.all(memberIds.map((memberId) => familyRef.collection("members").doc(memberId).get())),
      Promise.all(subscriptions.map(async (subscription) => ({
        subscriptionId: subscription.id,
        snapshot: await familyRef.collection("todos").where("subscription_id", "==", subscription.id).get(),
      }))),
    ]);
    const members = memberSnaps.filter((snap) => snap.exists).map(dataWithId);
    const membersById = new Map(members.map((member) => [member.id, member]));
    const subscriptionsById = new Map(subscriptions.map((subscription) => [subscription.id, subscription]));
    const rawTodos = todoSnapsBySubscription.flatMap(({ snapshot }) =>
      snapshot.docs.map((doc) => ({ ref: doc.ref, ...dataWithId(doc) })),
    );
    const rawTodosById = new Map(rawTodos.map((todo) => [todo.id, todo]));
    const todoItemIdsBySubscription = new Map();
    for (const todo of rawTodos) {
      if (!todoItemIdsBySubscription.has(todo.subscription_id)) {
        todoItemIdsBySubscription.set(todo.subscription_id, new Set());
      }
      todoItemIdsBySubscription.get(todo.subscription_id).add(todo.source_guide_item_id);
    }
    const operationType = `guide-upgrade-${guideId}-${toVersion}`;
    const payloadHash = digest({
      guideId,
      toVersion,
      publicationHash: guideData.hash || guideData.guide_hash ||
        digest({ guideId, version: toVersion, items: guideData.items || [] }),
      clientOperationId: scope?.operationId || null,
    });
    const expectedOperationId = deterministicOperationId(
      operationType,
      familyRef.id,
      guideId,
      toVersion,
      guideData.hash || guideData.guide_hash ||
        digest({ guideId, version: toVersion, items: guideData.items || [] }),
      payloadHash
    );
    const todos = rawTodos.map((todo) => {
      const subscription = subscriptionsById.get(todo.subscription_id);
      const staged = todo.pending_generation;
      const stagedIsCurrent = subscription?.active !== false
        && subscription?.unsubscribed_at == null
        && staged?.operation_id != null
        && (staged.operation_id === expectedOperationId
          || staged.operation_id === subscription?.pending_generation?.operation_id);
      return stagedIsCurrent && staged?.payload ? { ...todo, ...staged.payload } : todo;
    });
    const publicationHash = guideData.hash || guideData.guide_hash ||
      digest({ guideId, version: toVersion, items: guideData.items || [] });
    const plan = planCriticalGuideUpgrade({
      subscriptions,
      todos,
      members,
      guide: { id: guideId, ...guideData, hash: publicationHash },
      toVersion,
      now,
    });
    const targetUpdates = plan.todoUpdates.map((update) => {
      const raw = rawTodosById.get(update.id);
      const subscription = subscriptionsById.get(raw?.subscription_id);
      const stagedIsCurrent = raw?.pending_generation?.payload
        && subscription?.active !== false
        && subscription?.unsubscribed_at == null
        && raw.pending_generation.operation_id != null
        && (raw.pending_generation.operation_id === expectedOperationId
          || raw.pending_generation.operation_id === subscription?.pending_generation?.operation_id);
      if (!stagedIsCurrent) return update;
      const stagedPayload = raw.pending_generation.payload;
      return {
        ...update,
        fields: {
          ...stagedPayload,
          generation_operation_id: raw.pending_generation.operation_id || null,
          ...update.fields,
          pending_generation: {
            ...update.fields.pending_generation,
            payload: stagedPayload,
          },
        },
      };
    });
    for (const subscription of subscriptions) {
      const memberId = subscription.subject_member_id;
      const member = membersById.get(memberId);
      if (!member) throw new Error("incomplete_guide_anchor");
      const existingItemIds = todoItemIdsBySubscription.get(subscription.id) || new Set();
      for (const item of guideData.items || []) {
        if (existingItemIds.has(item.id)) continue;
        const id = deterministicTodoId(subscription.id, item.id);
        const payload = canonicalGuideTodo({
          item,
          guideId,
          subscriptionId: subscription.id,
          memberId,
          member,
          approved: { version: toVersion, hash: publicationHash },
          now,
          actorMemberId: "system",
        });
        const payloadHash = digest(payload);
        targetUpdates.push({
          id,
          before: null,
          fields: {
            guide_id: guideId,
            subscription_id: subscription.id,
            source_guide_item_id: item.id,
            subject_member_id: memberId,
            subject_kind: "member",
            pending_generation: {
              operation_id: null,
              version: toVersion,
              hash: payloadHash,
              status: "hidden",
              payload,
            },
            updated_at: now,
            updated_by: "system",
          },
        });
      }
    }
    targetUpdates.sort((left, right) => left.id.localeCompare(right.id));
    const pendingSubscriptionFields = Object.fromEntries(plan.subscriptionUpdates.map((row) => [row.id, {
      ...row.fields,
      pending_upgrade_to: toVersion,
      pending_upgrade_hash: publicationHash,
    }]));
    const existingOperation = await familyRef.collection("lifecycleOperations").doc(expectedOperationId).get();
    const persistedTargetHashes = existingOperation.data()?.target_hashes || null;
    const currentGuideItemIds = new Set((guideData.items || []).map((item) => item.id));
    if (persistedTargetHashes) {
      const knownIds = new Set(targetUpdates.map((row) => row.id));
      const missingTodoIds = Object.keys(persistedTargetHashes)
        .filter((targetId) => !targetId.startsWith("subscription:") && !knownIds.has(targetId));
      const missingSnaps = await Promise.all(
        missingTodoIds.map((targetId) => familyRef.collection("todos").doc(targetId).get())
      );
      for (const missingSnap of missingSnaps) {
        if (!missingSnap.exists) throw new Error("guide_target_missing");
        const before = dataWithId(missingSnap);
        if (currentGuideItemIds.has(before.source_guide_item_id)) continue;
        targetUpdates.push({
          id: missingSnap.id,
          before,
          fields: {
            pending_generation: {
              operation_id: expectedOperationId,
              version: toVersion,
              hash: persistedTargetHashes[missingSnap.id],
              status: "hidden",
              removed: true,
            },
          },
        });
      }
      targetUpdates.sort((left, right) => left.id.localeCompare(right.id));
    }
    const targetUpdatesById = new Map(targetUpdates.map((update) => [update.id, update]));
    const todoTargetIds = targetUpdates.map((row) => row.id);
    const targetIds = (persistedTargetHashes
      ? Object.keys(persistedTargetHashes)
      : [...todoTargetIds, ...subscriptions.map((row) => `subscription:${row.id}`)]).sort();
    const targetHashes = persistedTargetHashes || Object.fromEntries([
      ...targetUpdates.map((row) => [row.id, row.fields.pending_generation.hash]),
      ...subscriptions.map((row) => [`subscription:${row.id}`, pendingSubscriptionFields[row.id].pending_generation.hash]),
    ]);
    if (!targetIds.length) continue;
    const operation = await createLifecycleOperation(
      databaseId,
      familyRef.id,
      operationType,
      targetIds,
      targetHashes,
      now,
      {
        subject: guideId,
        guideVersion: toVersion,
        publicationHash,
        payloadHash,
      },
    );
    const operationRef = familyRef.collection("lifecycleOperations").doc(operation.operationId);
    await operationRef.set({
      guide_id: guideId,
      to_version: toVersion,
      subscription_ids: subscriptions.map((row) => row.id).sort(),
      target_hashes: targetHashes,
    }, { merge: true });

    let chunk;
    do {
      chunk = await claimLifecycleOperationChunk(databaseId, familyRef.id, operation.operationId, "guide-upgrade", async (transaction, target, familyRoot) => {
        if (target.targetId.startsWith("subscription:")) {
          const subscriptionId = target.targetId.slice("subscription:".length);
          transaction.update(familyRoot.collection("guideSubscriptions").doc(subscriptionId), { ...pendingSubscriptionFields[subscriptionId], pending_generation: { ...pendingSubscriptionFields[subscriptionId].pending_generation, operation_id: operation.operationId } });
          return 1;
        }
        const update = targetUpdatesById.get(target.targetId);
        if (!update) throw new Error("guide_target_missing");
        transaction.set(
          familyRoot.collection("todos").doc(update.id),
          {
            ...update.fields,
            pending_generation: {
              ...update.fields.pending_generation,
              operation_id: operation.operationId,
            },
          },
          { merge: true },
        );
        return 1;
      }, now);
    } while (chunk.state !== "finalizing" && chunk.state !== "completed" && chunk.state !== "failedPermanent" && chunk.reason !== "marker_mismatch");

    if (chunk.state === "finalizing") {
      results.push(await finalizeLifecycleOperation(databaseId, familyRef.id, operation.operationId, async (transaction, familyRoot, op) => {
        const activeGeneration = {
          operation_id: operation.operationId,
          version: toVersion,
          hash: publicationHash,
        };
        const cursor = Number(op.finalize_cursor || 0);
        const entries = targetIds.map((targetId) => targetId.startsWith("subscription:")
          ? { kind: "subscription", id: targetId.slice("subscription:".length) }
          : { kind: "todo", id: targetId });
        const page = entries.slice(cursor, cursor + MAX_WRITES - 2);
        if (anchorRecalcHooks.guideFinalizerPage) {
          await anchorRecalcHooks.guideFinalizerPage({
            cursor,
            pageSize: page.length,
            totalEntries: entries.length,
          });
        }
        const subscriptionSnapshots = new Map();
        for (const entry of page.filter((candidate) => candidate.kind === "subscription")) {
          const snapshot = await transaction.get(
            familyRoot.collection("guideSubscriptions").doc(entry.id)
          );
          subscriptionSnapshots.set(entry.id, snapshot);
        }
        for (const entry of page) {
          if (entry.kind === "subscription") {
            const subscription = subscriptionSnapshots.get(entry.id)?.data();
            if (!subscription
              || subscription.active === false
              || subscription.unsubscribed_at != null
              || subscription.pending_generation?.operation_id !== operation.operationId) {
              throw new Error("guide_upgrade_superseded");
            }
            transaction.update(familyRoot.collection("guideSubscriptions").doc(entry.id), {
              active_generation: activeGeneration,
              active: true,
              guide_version: toVersion,
              guide_hash: publicationHash,
              pending_generation: null,
              pending_upgrade_to: null,
              pending_upgrade_hash: null,
              updated_at: now,
            });
            continue;
          }
          const update = targetUpdatesById.get(entry.id);
          if (!update) continue;
          const payload = update.fields.pending_generation?.payload;
          if (payload) {
            transaction.set(familyRoot.collection("todos").doc(update.id), {
              ...payload,
              generation_operation_id: operation.operationId,
              pending_generation: null,
              updated_at: now,
            }, { merge: true });
          }
          if (update.fields.pending_generation?.removed) {
            transaction.update(familyRoot.collection("todos").doc(update.id), {
              status: "archived",
              previous_status: update.before?.status || "pending",
              subscription_id: null,
              archived_at: now,
              archived_by: "system",
              pending_generation: null,
              updated_at: now,
              updated_by: "system",
            });
          }
        }
        const nextCursor = cursor + page.length;
        if (nextCursor >= entries.length) {
          const activityId = deterministicActivityId(operation.operationId, "finalize");
          transaction.create(
            familyRoot.collection("activities").doc(activityId),
            transitionActivity({
              action: ".guideUpgradeApplied",
              familyId: familyRoot.id,
              targetTodoIds: targetUpdates.slice(0, 100).map((update) => update.id).sort(),
              before: targetUpdates.filter((update) => update.before).slice(0, 20).map((update) => update.before),
              after: targetUpdates.slice(0, 20).map((update) => update.fields.pending_generation.removed ? {
                ...(update.before || {}),
                status: "archived",
                previous_status: update.before?.status || "pending",
                subscription_id: null,
                archived_at: now,
                archived_by: "system",
                pending_generation: null,
                updated_at: now,
                updated_by: "system",
              } : {
                ...(update.before || {}),
                ...(update.fields.pending_generation.payload || {}),
              }),
              now,
              operationId: operation.operationId,
            })
          );
        }
        return nextCursor < entries.length ? { done: false, nextCursor } : undefined;
      }, now));
    } else {
      results.push({ operationId: operation.operationId, state: chunk.state, retryable: true });
    }
  }
  return { ok: true, results, updatedAt: now.toISOString(), acknowledgedAt: now.toISOString() };
}

async function upgradeGuide(
  databaseId,
  {
    uid, familyId, actorMemberId, operationId, guideId, subjectMemberId, toVersion,
    expectedSubscriptionUpdatedAt,
  },
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const guideRef = db.collection("guides").doc(guideId);
  const subscriptionRef = db.collection("family").doc(familyId).collection("guideSubscriptions").doc(
    deterministicSubscriptionId(guideId, subjectMemberId),
  );
  const checked = await db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [guideSnap, memberSnap, subscriptionSnap] = await Promise.all([
      transaction.get(guideRef),
      transaction.get(db.collection("family").doc(familyId).collection("members").doc(subjectMemberId)),
      transaction.get(subscriptionRef),
    ]);
    if (!guideSnap.exists) throw new Error("guide_not_found");
    if (!memberSnap.exists || memberSnap.data()?.role !== "child" || memberSnap.data()?.deleted_at != null) {
      throw new Error("member_not_found");
    }
    if (!subscriptionSnap.exists) throw new Error("subscription_not_found");
    const subscription = subscriptionSnap.data() || {};
    const approved = approvedGuideVersion(guideSnap.data() || {});
    if (Number(toVersion) !== approved.version || !approved.hash) throw new Error("guide_version_not_approved");
    const expected = normalizeDate(expectedSubscriptionUpdatedAt);
    const actual = normalizeDate(subscription.updated_at);
    const payloadHash = digest({
      guideId,
      toVersion: Number(toVersion),
      publicationHash: approved.hash,
      clientOperationId: operationId,
    });
    const resumableOperationId = deterministicOperationId(
      `guide-upgrade-${guideId}-${Number(toVersion)}`,
      familyId,
      guideId,
      Number(toVersion),
      approved.hash,
      payloadHash
    );
    const operationSnap = await transaction.get(
      db.collection("family").doc(familyId).collection("lifecycleOperations").doc(resumableOperationId)
    );
    if (subscription.guide_id !== guideId || subscription.subject_member_id !== subjectMemberId) {
      throw new Error("subscription_scope_mismatch");
    }
    if (operationSnap.exists && operationSnap.data()?.state === "completed") {
      const receipt = operationSnap.data();
      const acknowledgedAt = normalizeDate(receipt.finalizedAt || receipt.updatedAt || receipt.updated_at);
      if (receipt.type !== `guide-upgrade-${guideId}-${Number(toVersion)}` || !acknowledgedAt) {
        throw new Error("invalid_idempotency_receipt");
      }
      return {
        guide: guideSnap.data() || {},
        subscription,
        replay: {
          operationId: resumableOperationId,
          subscriptionId: subscriptionRef.id,
          updatedAt: acknowledgedAt.toISOString(),
          acknowledgedAt: acknowledgedAt.toISOString(),
        },
      };
    }
    const isResuming = subscription.pending_generation?.operation_id === resumableOperationId
      && subscription.active !== false
      && subscription.unsubscribed_at == null;
    if ((!expected || !actual || expected.getTime() !== actual.getTime()) && !isResuming) {
      throw new Error("stale_subscription_updated_at");
    }
    return { guide: guideSnap.data() || {}, subscription };
  });
  if (checked.replay) return { ok: true, idempotent: true, ...checked.replay };
  const current = checked.subscription;
  const active = current.active_generation;
  if (Number(current.guide_version) === Number(toVersion)
    && current.guide_hash === (checked.guide.active_hash || checked.guide.hash || checked.guide.guide_hash)
    && active?.operation_id) {
    return {
      ok: true,
      operationId: active.operation_id,
      idempotent: true,
      subscriptionId: subscriptionRef.id,
      updatedAt: normalizeDate(current.updated_at)?.toISOString(),
      acknowledgedAt: normalizeDate(current.updated_at)?.toISOString(),
    };
  }
  return applyCriticalGuideUpgrade(
    databaseId,
    guideId,
    checked.guide,
    Number(toVersion),
    now,
    { familyId, subjectMemberId, operationId },
  );
}
async function resolveAuthContext(databaseId, uid) {
  const db = dbFor(databaseId);
  const userSnap = await db.collection("users").doc(uid).get();
  const user = userSnap.data() || {};
  if (!userSnap.exists || !user.family_id) throw new Error("not_family_member");
  const familyRef = db.collection("family").doc(user.family_id);
  const familySnap = await familyRef.get();
  const family = familySnap.data() || {};
  if (!familySnap.exists || family.deleted_at != null) throw new Error("family_not_found");
  if (!family.active_parent_user_ids?.includes(uid) || family.archived_parent_user_ids?.includes(uid)) throw new Error("not_active_parent");
  const memberSnap = await familyRef.collection("members").doc(user.member_id).get();
  if (!memberSnap.exists || memberSnap.data()?.role !== "parent" || memberSnap.data()?.user_id !== uid) throw new Error("actor_member_mismatch");
  return { familyId: user.family_id, actorMemberId: user.member_id };
}
async function transitionTodoStatus(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  targetStatus,
  expectedUpdatedAt,
  operationId,
  occurredOn,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const canonicalOccurredOn = occurredOn == null ? null : occurredOn;
  if (canonicalOccurredOn !== null && !isStrictCivilDate(canonicalOccurredOn)) {
    throw new Error("invalid_occurred_on");
  }
  const activityId = deterministicActivityId(operationId, "status");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snapshot, activitySnap] = await Promise.all([
      transaction.get(ref),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
        todoId,
        status: targetStatus,
        occurredOn: targetStatus === "done" ? canonicalOccurredOn : null,
      });
      return {
        ok: true,
        todoId,
        status: targetStatus,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snapshot.exists) throw new Error("todo_not_found");
    const todo = snapshot.data();
    const actual = normalizeDate(todo.updated_at);
    if (!actual || actual.getTime() !== expected.getTime()) throw new Error("stale_updated_at");
    if (!((todo.status === "pending" && targetStatus === "done") ||
        (todo.status === "done" && targetStatus === "pending"))) {
      throw new Error("invalid_status_transition");
    }
    const fields = {
      status: targetStatus,
      completed_at: targetStatus === "done" ? now : null,
      completed_by: targetStatus === "done" ? actorMemberId : null,
      occurred_on: targetStatus === "done" ? canonicalOccurredOn : null,
      updated_at: now,
      updated_by: actorMemberId,
    };
    const actor = authority.actorSnap.data();
    let subjectName = null;
    if (todo.subject_member_id === actorMemberId) {
      subjectName = actor.name || null;
    } else if (todo.subject_member_id) {
      const subjectSnap = await transaction.get(
        familyRef.collection("members").doc(todo.subject_member_id)
      );
      subjectName = subjectSnap.exists ? subjectSnap.data()?.name || null : null;
    }
    const before = {
      ...dataWithId(snapshot),
      subject_name: subjectName,
      completer_name: todo.completed_by === actorMemberId ? actor.name || null : null,
    };
    const after = {
      id: todoId,
      ...todo,
      ...fields,
      subject_name: subjectName,
      completer_name: targetStatus === "done" ? actor.name || null : null,
    };
    transaction.update(ref, fields);
    transaction.create(activityRef, transitionActivity({
      action: targetStatus === "done" ? ".todoDone" : ".todoUndone",
      familyId,
      actorMemberId,
      actor,
      targetTodoIds: [todoId],
      before: [before],
      after: [after],
      previousStatus: todo.status,
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: targetStatus,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}
async function archiveTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(operationId, "archive");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(todoRef),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: ".todoArchived",
        todoId,
        status: "archived",
      });
      return {
        ok: true,
        todoId,
        status: "archived",
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!["pending", "done", "skipped"].includes(todo.status)) throw new Error("invalid_archive_transition");
    const fields = { ...archiveFields(todo.status, now, todo, actorMemberId) };
    transaction.update(todoRef, fields);
    transaction.create(activityRef, transitionActivity({
      action: ".todoArchived",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [todoId],
      before: [todo],
      after: [{ ...todo, ...fields }],
      previousStatus: todo.status,
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: "archived",
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}

async function restoreTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const expected = normalizeDate(expectedUpdatedAt);
  if (!expected) throw new Error("expected_updated_at_required");
  const activityId = deterministicActivityId(operationId, "restore");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(todoRef),
      transaction.get(activityRef),
    ]);
    if (activitySnap.exists) {
      const { after, updatedAt } = validateLifecycleReceipt(activitySnap.data() || {}, {
        action: ".todoRestored",
        todoId,
      });
      if (!["pending", "done", "skipped"].includes(after.status)) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        todoId,
        status: after.status,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: normalizeDate(activitySnap.data()?.acknowledged_at || activitySnap.data()?.created_at)?.toISOString(),
        activityId,
        replayed: true,
      };
    }
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const actual = normalizeDate(todo.updated_at);
    if (!actual || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (todo.status !== "archived" ||
        !["pending", "done", "skipped"].includes(todo.previous_status)) {
      throw new Error("invalid_restore_transition");
    }
    const provenance = todo.completion_provenance;
    const fields = {
      status: todo.previous_status,
      previous_status: null,
      pending_purge_at: null,
      completed_at: provenance?.status === "done" ? provenance.completed_at : null,
      completed_by: provenance?.status === "done" ? provenance.completed_by : null,
      completion_provenance: null,
      updated_at: now,
      updated_by: actorMemberId,
    };
    transaction.update(todoRef, fields);
    transaction.create(activityRef, transitionActivity({
      action: ".todoRestored",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [todoId],
      before: [todo],
      after: [{ ...todo, ...fields }],
      previousStatus: "archived",
      now,
      operationId,
    }));
    return {
      ok: true,
      todoId,
      status: fields.status,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      activityId,
      replayed: false,
    };
  });
}

async function hardDeleteExpiredTodo(
  databaseId,
  uid,
  familyId,
  actorMemberId,
  todoId,
  expectedUpdatedAt,
  operationId,
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const familyRef = db.collection("family").doc(familyId);
  const todoRef = familyRef.collection("todos").doc(todoId);
  const receiptRef = familyRef.collection("operationReceipts").doc(operationId);
  return db.runTransaction(async (transaction) => {
    await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const receiptSnap = await transaction.get(receiptRef);
    if (receiptSnap.exists) {
      const receipt = receiptSnap.data() || {};
      if (receipt.type !== "permanentlyDeleteTodo" || receipt.todo_id !== todoId) {
        throw new Error("invalid_idempotency_receipt");
      }
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at);
      if (!acknowledgedAt) throw new Error("invalid_idempotency_receipt");
      return {
        ok: true,
        todoId,
        deletedActivityCount: Number(receipt.deleted_activity_count || 0),
        updatedAt: acknowledgedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
        replayed: true,
      };
    }
    const snap = await transaction.get(todoRef);
    if (!snap.exists) throw new Error("todo_not_found");
    const todo = dataWithId(snap);
    const expected = new Date(expectedUpdatedAt);
    const actual = typeof todo.updated_at?.toDate === "function" ? todo.updated_at.toDate() : new Date(todo.updated_at);
    if (Number.isNaN(expected.getTime()) || expected.getTime() !== actual.getTime()) throw new Error("stale_updated_at");
    if (!isExpiredArchivedTodo(todo, now)) throw new Error("todo_not_expired");
    const activities = await transaction.get(
      familyRef.collection("activities").where("target_todo_ids", "array-contains", todoId).limit(MAX_WRITES - 1),
    );
    if (activities.size >= MAX_WRITES - 1) throw new Error("too_many_activity_references");
    transaction.delete(todoRef);
    activities.docs.forEach((activity) => transaction.delete(activity.ref));
    transaction.create(receiptRef, {
      type: "permanentlyDeleteTodo",
      todo_id: todoId,
      deleted_activity_count: activities.size,
      acknowledged_at: now,
      updated_at: now,
    });
    return {
      ok: true,
      todoId,
      deletedActivityCount: activities.size,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
      replayed: false,
    };
  });
}

function deterministicSubscriptionId(guideId, memberId) {
  if (typeof guideId !== "string" || typeof memberId !== "string" || !guideId || !memberId || guideId.includes("/") || memberId.includes("/")) {
    throw new Error("invalid_subscription_id");
  }
  return `${guideId}__${memberId}`;
}
function deterministicTodoId(subscriptionId, itemId) {
  if (typeof subscriptionId !== "string" || typeof itemId !== "string" || !subscriptionId || !itemId || itemId.includes("/")) throw new Error("invalid_todo_id");
  return `${subscriptionId}__${itemId}`;
}
function approvedGuideVersion(guide) {
  const version = Number(guide.active_version ?? guide.version ?? guide.guide_version ?? 0);
  if (!Number.isInteger(version) || version < 1) throw new Error("guide_not_approved");
  return { version, hash: guide.active_hash ?? guide.hash ?? guide.guide_hash ?? null };
}
function canonicalGuideTodo({ item, guideId, subscriptionId, memberId, member, approved, now, actorMemberId }) {
  const scheduleRule = item.schedule_rule || item.scheduleRule;
  if (!item.id || !scheduleRule) throw new Error("guide_item_incomplete");
  const anchorKind = item.anchor_ref?.kind || item.anchor_kind || "birth_date";
  const anchorDate = resolveMemberAnchorDate(member, anchorKind, memberId);
  if (!anchorDate) throw new Error("member_anchor_missing");
  const window = resolveWindow(anchorDate, scheduleRule, 0);
  const actor = actorMemberId || "system";
  return {
    guide_id: guideId, source_guide_id: guideId, subscription_id: subscriptionId,
    source_guide_item_id: item.id, subject_member_id: memberId, subject_kind: "member",
    title: item.title || "", task_type: item.task_type ?? item.taskType ?? null,
    schedule_rule: scheduleRule,
    sort_order: Number(item.sort_order ?? item.sortOrder ?? 0),
    window_start: window.window_start, window_end: window.window_end, precision: window.precision,
    shift_intent: { kind: "none" },
    anchor_ref: { kind: anchorKind, owner_member_id: memberId },
    anchor_offset: Object.keys(item.anchor_offset || {}).length ? item.anchor_offset : null,
    guide_version: approved.version,
    status: "pending", created_at: now, updated_at: now, updated_by: actor,
    archived_at: null, archived_by: null, previous_status: null,
    deleted_at: null, pending_purge_at: null, completed_at: null, completed_by: null,
  };
}
async function unsubscribeGuide(
  databaseId,
  {
    uid, familyId, operationId, guideId, subjectMemberId, expectedSubscriptionUpdatedAt, actorMemberId,
  },
  now = new Date(),
) {
  const db = dbFor(databaseId);
  requireOperationId(operationId);
  const id = deterministicSubscriptionId(guideId, subjectMemberId);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("guideSubscriptions").doc(id);
  const activityId = deterministicActivityId(operationId, "unsubscribe");
  const activityRef = familyRef.collection("activities").doc(activityId);
  return db.runTransaction(async (transaction) => {
    const authority = await assertTransactionAuthority(transaction, db, uid, familyId, actorMemberId);
    const [snap, activitySnap] = await Promise.all([
      transaction.get(ref),
      transaction.get(activityRef),
    ]);
    if (!snap.exists) throw new Error("subscription_not_found");
    const current = snap.data() || {};
    if (activitySnap.exists) {
      const receipt = activitySnap.data() || {};
      const acknowledgedAt = normalizeDate(receipt.acknowledged_at);
      const updatedAt = normalizeDate(receipt.updated_at);
      if (receipt.action !== ".subscriptionUnsubscribed"
        || receipt.operation_id !== operationId
        || receipt.subscription_id !== id
        || !acknowledgedAt
        || !updatedAt) {
        throw new Error("invalid_idempotency_receipt");
      }
      return {
        subscriptionId: id,
        unsubscribed: true,
        revision: Number(receipt.revision),
        idempotent: true,
        updatedAt: updatedAt.toISOString(),
        acknowledgedAt: acknowledgedAt.toISOString(),
      };
    }
    if (expectedSubscriptionUpdatedAt != null) {
      const expected = normalizeDate(expectedSubscriptionUpdatedAt);
      const actual = normalizeDate(current.updated_at);
      if (!expected || !actual || expected.getTime() !== actual.getTime()) throw new Error("stale_subscription_updated_at");
    }
    const pendingOperationId = current.pending_generation?.operation_id;
    const pendingOperationRef = pendingOperationId
      ? familyRef.collection("lifecycleOperations").doc(pendingOperationId)
      : null;
    const pendingOperationSnap = pendingOperationRef
      ? await transaction.get(pendingOperationRef)
      : null;
    const currentRevision = Number(current.revision || 0);
    const revision = currentRevision + 1;
    transaction.update(ref, {
      active: false,
      unsubscribed_at: now,
      unsubscribed_by: actorMemberId || "system",
      pending_generation: null,
      pending_upgrade_to: null,
      pending_upgrade_hash: null,
      updated_at: now,
      revision,
    });
    if (pendingOperationRef && pendingOperationSnap?.exists
      && !["completed", "superseded", "failedPermanent"].includes(pendingOperationSnap.data()?.state)) {
      transaction.update(pendingOperationRef, {
        state: "superseded",
        terminal_reason: "subscription_unsubscribed",
        lease: null,
        updatedAt: now,
        updated_at: now,
      });
    }
    transaction.create(activityRef, transitionActivity({
      action: ".subscriptionUnsubscribed",
      familyId,
      actorMemberId,
      actor: authority.actorSnap.data(),
      targetTodoIds: [],
      before: [],
      after: [],
      now,
      operationId,
      extra: {
        subscription_id: id,
        revision,
        updated_at: now,
      },
    }));
    return {
      subscriptionId: id,
      unsubscribed: true,
      revision,
      updatedAt: now.toISOString(),
      acknowledgedAt: now.toISOString(),
    };
  });
}
async function createLifecycleOperation(databaseId, familyId, type, targetIds, targetHashes = {}, now = new Date(), identity = {}) {
  const db = dbFor(databaseId);
  const operationId = deterministicOperationId(type, familyId, identity.subject || targetIds, identity.guideVersion || null, identity.publicationHash || null, identity.payloadHash || null);
  const familyRef = db.collection("family").doc(familyId);
  const ref = familyRef.collection("lifecycleOperations").doc(operationId);
  const manifest = operationManifest({ operationId, type, targets: targetIds, targetHashes, createdAt: now, revision: identity.revision || null, payloadHash: identity.payloadHash || null });
  const existingSnap = await ref.get();
  if (existingSnap.exists) {
    const existing = existingSnap.data() || {};
    if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
  }
  const rows = targetRows({ operationId, targets: targetIds, targetHashes });
  const items = familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items");
  for (let offset = 0; offset < rows.length; offset += MAX_WRITES) {
    const batch = db.batch();
    rows.slice(offset, offset + MAX_WRITES).forEach((row) => batch.set(items.doc(targetOrdinal(row.ordinal)), row));
    await batch.commit();
  }
  await db.runTransaction(async (transaction) => {
    const snap = await transaction.get(ref);
    if (snap.exists) {
      const existing = snap.data() || {};
      if (existing.targetCount !== manifest.targetCount || existing.manifestDigest !== manifest.manifestDigest || existing.payloadHash !== manifest.payloadHash) throw new Error("operation_identity_mismatch");
      return;
    }
    transaction.create(ref, { ...manifest, state: "prepared" });
  });
  return { operationId, manifest: { ...manifest, state: "prepared" } };
}
async function claimLifecycleOperationChunk(
  databaseId,
  familyId,
  operationId,
  owner,
  targetEffect,
  now = new Date(),
) {
  const db = dbFor(databaseId); const familyRef = db.collection("family").doc(familyId); const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const opSnap = await transaction.get(opRef); if (!opSnap.exists) throw new Error("operation_not_found");
    const operation = opSnap.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") return { state: operation.state, cursor: operation.cursor || 0, writes: 0 };
    if (operation.lease && operation.lease.owner !== owner && !leaseAvailable(operation.lease, now)) throw new Error("operation_leased");
    const cursor = Number(operation.cursor || 0);
    const capacity = Math.floor((MAX_WRITES - 2) / 3);
    const requested = Math.max(0, Math.min(capacity, Number(operation.targetCount || 0) - cursor));
    const items = familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items");
    const targetSnap = requested ? await transaction.get(items.orderBy("__name__").startAt(targetOrdinal(cursor)).limit(requested)) : { docs: [] };
    const targets = targetSnap.docs.map((doc) => doc.data());
    const markerRefs = targets.map((target) => familyRef.collection("lifecycleMarkers").doc(target.markerId));
    const markerSnaps = markerRefs.length ? await transaction.getAll(...markerRefs) : [];
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete" && marker.data()?.hash !== (target.hash || null)) {
        transaction.update(opRef, { state: "failedPermanent", failure: { reason: "marker_mismatch", targetId: target.targetId }, lease: null, updatedAt: now });
        return { state: "failedPermanent", reason: "marker_mismatch", cursor, writes: 1 };
      }
    }
    const stagedWrites = [];
    const stagedTransaction = {
      get: (...args) => transaction.get(...args),
      getAll: (...args) => transaction.getAll(...args),
      create: (...args) => stagedWrites.push({ method: "create", args }),
      set: (...args) => stagedWrites.push({ method: "set", args }),
      update: (...args) => stagedWrites.push({ method: "update", args }),
      delete: (...args) => stagedWrites.push({ method: "delete", args }),
    };
    let writes = 1; let effects = 0; let markers = 0; let skipped = 0;
    const effectWritesByTarget = await Promise.all(targets.map(async (target, index) => {
      const marker = markerSnaps[index];
      if (marker.exists && marker.data()?.status === "complete") return null;
      return Number((await targetEffect(stagedTransaction, target, familyRef)) ?? 1);
    }));
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index]; const markerRef = markerRefs[index];
      const effectWrites = effectWritesByTarget[index];
      if (effectWrites == null) { skipped += 1; continue; }
      stagedWrites.push({ method: "create", args: [markerRef, { operation_id: operationId, target_id: target.targetId, hash: target.hash || null, status: "complete", completed_at: now, effect_writes: effectWrites }] });
      effects += effectWrites; markers += 1; writes += effectWrites + 1;
    }
    for (const write of stagedWrites) transaction[write.method](...write.args);
    const nextCursor = cursor + targets.length;
    const state = nextCursor >= Number(operation.targetCount || 0) ? "finalizing" : "running";
    transaction.update(opRef, { state, cursor: nextCursor, completed_count: nextCursor, target_count: operation.targetCount, lease: null, attempt: Number(operation.attempt || 0), updatedAt: now, failure: null, counters: { ...(operation.counters || {}), completed: nextCursor, skipped: Number(operation.counters?.skipped || 0) + skipped, effects: Number(operation.counters?.effects || 0) + effects, markers: Number(operation.counters?.markers || 0) + markers, writes: Number(operation.counters?.writes || 1) + writes } });
    return { state, cursor: nextCursor, completedCount: nextCursor, writes };
  });
}
async function retryLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  const opRef = db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId);
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(opRef);
    if (!snapshot.exists) throw new Error("operation_not_found");
    const operation = snapshot.data() || {};
    if (operation.state === "completed" || operation.state === "failedPermanent") {
      return { operationId, state: operation.state, attempt: Number(operation.attempt || 0) };
    }
    const attempt = Number(operation.attempt || 0) + 1;
    const failure = { message: String(error?.message || error), attempt, at: now };
    const state = attempt >= 5 ? "failedPermanent" : "running";
    transaction.update(opRef, { state, attempt, failure, lease: null, updatedAt: now });
    return { operationId, state, attempt };
  });
}
async function finalizeLifecycleOperation(databaseId, familyId, operationId, finalizer, now = new Date()) {
  const db = dbFor(databaseId);
  const familyRef = db.collection("family").doc(familyId);
  const opRef = familyRef.collection("lifecycleOperations").doc(operationId);
  let result;
  do {
    result = await db.runTransaction(async (transaction) => {
      const opSnap = await transaction.get(opRef);
      if (!opSnap.exists) throw new Error("operation_not_found");
      const operation = opSnap.data();
      if (operation.state === "completed") return { operationId, state: "completed", completedCount: operation.targetCount };
      if (operation.state !== "finalizing" || Number(operation.cursor || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_not_finalizable");
      }
      if (!operation.manifestDigest || operation.counters?.manifestDigest !== operation.manifestDigest
        || Number(operation.counters?.completed || 0) !== Number(operation.targetCount || 0)) {
        throw new Error("operation_counters_unverified");
      }
      const continuation = await finalizer(transaction, familyRef, operation);
      if (continuation && continuation.done === false) {
        transaction.update(opRef, { state: "finalizing", finalize_cursor: continuation.nextCursor, lease: null, updatedAt: now });
        return { operationId, state: "finalizing", cursor: continuation.nextCursor };
      }
      transaction.update(opRef, { state: "completed", lease: null, finalizedAt: now, updatedAt: now });
      return { operationId, state: "completed", completedCount: operation.targetCount };
    });
  } while (result.state === "finalizing");
  return result;
}
async function permanentlyFailLifecycleOperation(databaseId, familyId, operationId, error, now = new Date()) {
  const db = dbFor(databaseId);
  await db.collection("family").doc(familyId).collection("lifecycleOperations").doc(operationId).set({ state: "failedPermanent", lease: null, failure: { message: String(error?.message || error), permanent: true, at: now }, updatedAt: now }, { merge: true });
  return { operationId, state: "failedPermanent" };
}
function serverTimestamp() {
  return FieldValue.serverTimestamp();
}

module.exports = {
  dbFor,
  purgeExpiredArchivedTodos,
  purgeExpiredDeletedFamilies,
  purgeExpiredTerminalOperations,
  createFamilyInvite,
  lookupFamilyInvite,
  consumeInviteLookupQuota,
  acceptJoinFamily,
  recalculateMemberAnchors,
  resumeAnchorRecalculation,
  discoverAnchorRecalculations,
  purgeExpiredAnchorRecalculations,
  setAnchorRecalculationHooks,
  runAnchorRecalculationPhase,
  anchorRecalcPermanentError,
  cascadeMemberHardDelete,
  activityTodoSnapshot,
  activityActorFields,
  transitionActivity,
  cascadeMemberArchive,
  validateChainShiftActor,
  createCustomTodos,
  commitChainShift,
  resolveAuthContext,
  transitionTodoStatus,
  archiveTodo,
  restoreTodo,
  archiveMember,
  restoreMember,
  hardDeleteExpiredTodo,
  applyCriticalGuideUpgrade,
  upgradeGuide,
  deterministicSubscriptionId,
  deterministicTodoId,
  unsubscribeGuide,
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  retryLifecycleOperation,
  finalizeLifecycleOperation,
  permanentlyFailLifecycleOperation,
  approvedGuideVersion,
  serverTimestamp,
};
function validateLifecycleReceipt(receipt, { action, todoId, status, occurredOn }) {
  if (!receipt || receipt.action !== action
    || !Array.isArray(receipt.target_todo_ids)
    || receipt.target_todo_ids.length !== 1
    || receipt.target_todo_ids[0] !== todoId) {
    throw new Error("invalid_idempotency_receipt");
  }
  const after = receipt.after_snapshot?.[0];
  const updatedAt = normalizeDate(after?.updated_at);
  const createdAt = normalizeDate(receipt.created_at);
  if (!after || after.id !== todoId
    || (status !== undefined && after.status !== status)
    || (occurredOn !== undefined && (after.occurred_on ?? null) !== occurredOn)
    || !updatedAt || !createdAt) {
    throw new Error("invalid_idempotency_receipt");
  }
  return { after, updatedAt };
}
