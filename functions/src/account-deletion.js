// The account deletion runner, the callable's body and the sweeper (design 3.2, 3.3, 2.1).
// accountDeletionRequests/{uid} in parentodo-prod is the queue, the lease and the audit record;
// accountDeletions/{uid} in each database is the fence the Rules and the invite callables read.
const logger = require("firebase-functions/logger");
const { HttpsError } = require("firebase-functions/v2/https");
const { getAuth } = require("firebase-admin/auth");
const { dbFor } = require("./adapter-core");
const { CALLABLE_DATABASES } = require("./index-shared");
const deletionHooks = require("./deletion-hooks");
const { runDatabaseSteps } = require("./account-deletion-steps");
const {
  RECORD_DATABASE, APPLE_REVOCATIONS, REAUTH_MAX_AGE_SECONDS, INLINE_RUN_MS, SWEEP_RUN_MS, LEASE_MS,
  AUDIT_RETENTION_MS, STUCK_ATTEMPT, COMPLETED_SENTINEL, retryBackoffMs, reauthRequired,
} = require("./account-deletion-plan");

const SWEEP_LIMIT = 50;

function accountDeletionDeps(overrides = {}) {
  return {
    clock: () => new Date(),
    dbFor,
    databases: CALLABLE_DATABASES,
    auth: getAuth(),
    sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
    ...overrides,
  };
}

const recordRefFor = (deps, uid) => deps.dbFor(RECORD_DATABASE).collection("accountDeletionRequests").doc(uid);
const fenceRefFor = (deps, databaseId, uid) => deps.dbFor(databaseId).collection("accountDeletions").doc(uid);
const toDate = (value) => (value?.toDate ? value.toDate() : value ?? null);
const errorCode = (error) => {
  const code = error?.code ?? error?.message;
  return typeof code === "string" && /^[a-z0-9_/-]+$/i.test(code) ? code : "unknown";
};

// Claims the record when next_attempt_at <= now by moving next_attempt_at to now + LEASE_MS (2.1).
async function claimRecord(deps, recordRef, now) {
  return recordRef.firestore.runTransaction(async (transaction) => {
    const snap = await transaction.get(recordRef);
    if (!snap.exists) return { status: "missing" };
    const record = snap.data();
    if (record.completed_at) return { status: "completed", record };
    if (toDate(record.next_attempt_at).getTime() > now.getTime()) return { status: "leaseHeld", record };
    transaction.update(recordRef, { next_attempt_at: new Date(now.getTime() + LEASE_MS) });
    return { status: "claimed", record };
  });
}

async function deleteAuthUser(deps, uid) {
  try {
    await deps.auth.deleteUser(uid);
  } catch (error) {
    if (error?.code !== "auth/user-not-found") throw error;
  }
}

async function runClaimed(deps, uid, recordRef, now, deadline) {
  const afterStep = (name, context = {}) => deletionHooks.afterStep(name, { ...context, uid });
  for (const databaseId of deps.databases) {
    const db = deps.dbFor(databaseId);
    const ctx = {
      uid, databaseId, db, now, deadline, clock: deps.clock, recordRef, afterStep,
      fenceRef: fenceRefFor(deps, databaseId, uid),
    };
    const outcome = await runDatabaseSteps(ctx);
    if (outcome) return outcome;
  }
  await deleteAuthUser(deps, uid);
  await afterStep("deleteAuth");
  await recordRef.update({
    completed_at: now,
    purge_after: new Date(now.getTime() + AUDIT_RETENTION_MS),
    next_attempt_at: COMPLETED_SENTINEL,
    last_error_code: null,
  });
  return { state: "completed" };
}

// Runs the deletion for uid until it completes, the deadline passes, or a step throws.
// Returns { state: "completed" | "inProgress" | "leaseHeld" | "failed" | "missing", family_cases }.
async function runAccountDeletion(uid, { deadline = null, ...overrides } = {}) {
  const deps = accountDeletionDeps(overrides);
  const now = deps.clock();
  const recordRef = recordRefFor(deps, uid);
  const claim = await claimRecord(deps, recordRef, now);
  if (claim.status !== "claimed") return { state: claim.status, family_cases: claim.record?.family_cases || [] };
  let result;
  try {
    const outcome = await runClaimed(deps, uid, recordRef, now, deadline);
    if (outcome.state === "inProgress") await recordRef.update({ next_attempt_at: outcome.dueAt });
    result = { state: outcome.state };
  } catch (error) {
    const attempt = Number(claim.record.attempt || 0) + 1;
    const code = errorCode(error);
    await recordRef.update({ attempt, last_error_code: code, next_attempt_at: new Date(now.getTime() + retryBackoffMs(attempt)) });
    if (attempt >= STUCK_ATTEMPT) logger.error("account_deletion_stuck", { uid, attempt, errorCode: code });
    else logger.warn("Account deletion attempt failed", { uid, attempt, errorCode: code });
    result = { state: "failed", errorCode: code };
  }
  const record = (await recordRef.get()).data() || {};
  return { ...result, family_cases: record.family_cases || [] };
}

async function createIgnoringExisting(ref, fields) {
  try {
    await ref.create(fields);
  } catch (error) {
    if (error?.code !== 6) throw error;
  }
}

// The deleteAccount callable's body (3.2). token is request.auth.token.
async function requestAccountDeletion({ uid, token = {}, data = {} }, overrides = {}) {
  const deps = accountDeletionDeps(overrides);
  const now = deps.clock();
  const { databaseId = "parentodo-dev", appleRevocation } = data;
  if (!deps.databases.includes(databaseId) || !APPLE_REVOCATIONS.includes(appleRevocation)) {
    throw new HttpsError("invalid-argument", "appleRevocation must be revoked, failed or notApple.");
  }
  const recordRef = recordRefFor(deps, uid);
  if (!(await recordRef.get()).exists) {
    if (reauthRequired(token.auth_time, now)) {
      throw new HttpsError("failed-precondition", "reauth_required", { maxAgeSeconds: REAUTH_MAX_AGE_SECONDS });
    }
    await createIgnoringExisting(recordRef, {
      source: "app",
      requested_at: now,
      requested_from: databaseId,
      sign_in_provider: token.firebase?.sign_in_provider ?? null,
      apple_revocation: appleRevocation,
      next_attempt_at: now,
      attempt: 0,
      last_error_code: null,
      final_pass_after: null,
      family_cases: [],
      completed_at: null,
      purge_after: null,
    });
    await deletionHooks.afterStep("enqueueRecord", { uid });
    for (const fenceDatabase of deps.databases) {
      await createIgnoringExisting(fenceRefFor(deps, fenceDatabase, uid), { created_at: now, families: {}, database_done: false });
    }
    await deps.auth.revokeRefreshTokens(uid);
  }
  const deadline = new Date(now.getTime() + INLINE_RUN_MS);
  let result = await runAccountDeletion(uid, { ...overrides, deadline });
  while (result.state === "leaseHeld" && deps.clock().getTime() < deadline.getTime()) {
    await deps.sleep(1000);
    const record = (await recordRef.get()).data() || {};
    result = { state: record.completed_at ? "completed" : "leaseHeld", family_cases: record.family_cases || [] };
  }
  return { state: result.state === "completed" ? "completed" : "inProgress", family_cases: result.family_cases };
}

// The sweeper (every 5 minutes): runs due records, then deletes records and fences past purge_after (Q6).
async function sweepAccountDeletions(overrides = {}) {
  const deps = accountDeletionDeps(overrides);
  const now = deps.clock();
  const requests = deps.dbFor(RECORD_DATABASE).collection("accountDeletionRequests");
  const due = await requests.where("next_attempt_at", "<=", now).limit(SWEEP_LIMIT).get();
  const runs = [];
  for (const doc of due.docs) {
    const result = await runAccountDeletion(doc.id, { ...overrides, deadline: new Date(now.getTime() + SWEEP_RUN_MS) });
    runs.push({ uid: doc.id, state: result.state });
  }
  const expired = await requests.where("purge_after", "<=", now).limit(SWEEP_LIMIT).get();
  for (const doc of expired.docs) {
    for (const databaseId of deps.databases) await fenceRefFor(deps, databaseId, doc.id).delete();
    await doc.ref.delete();
  }
  return { runs, purgedRecordCount: expired.size };
}

module.exports = {
  runAccountDeletion,
  requestAccountDeletion,
  sweepAccountDeletions,
};
