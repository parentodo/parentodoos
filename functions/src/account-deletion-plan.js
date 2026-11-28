// Pure decisions of the account deletion flow (design section 3). No Firestore and no clock reads here.

const MINUTE_MS = 60 * 1000;
const DAY_MS = 24 * 60 * MINUTE_MS;

const RECORD_DATABASE = "parentodo-prod";
const APPLE_REVOCATIONS = ["revoked", "failed", "notApple"];
const REAUTH_MAX_AGE_SECONDS = 300;
const INLINE_RUN_MS = 45 * 1000;
const SWEEP_RUN_MS = 8 * MINUTE_MS;
const LEASE_MS = 10 * MINUTE_MS;
const FINAL_PASS_WAIT_MS = 5 * MINUTE_MS;
const AUDIT_RETENTION_MS = 30 * DAY_MS;
const MAX_BACKOFF_MS = 60 * MINUTE_MS;
const STUCK_ATTEMPT = 5;
const COMPLETED_SENTINEL = new Date("9999-12-31T00:00:00Z");
// Q1 seam: the uid's shared content (Todos it made) stays with the family.
const SHARED_CONTENT_POLICY = "keep";

const without = (values, uid) => (Array.isArray(values) ? values.filter((value) => value !== uid) : []);

// Q1, Q2, Q3, OQ4: what detaching uid from the family writes, decided by who remains. Returns null when
// the family no longer names the uid.
function planFamilyDetach(family, uid, members, now) {
  const named = ["user_ids", "active_parent_user_ids", "archived_parent_user_ids"]
    .some((field) => Array.isArray(family[field]) && family[field].includes(uid));
  if (!named) return null;
  const remainingActive = without(family.active_parent_user_ids, uid);
  const uidActive = (family.active_parent_user_ids || []).includes(uid);
  const familyCase = remainingActive.length === 0 ? "lastParent" : (uidActive ? "shared" : "formerMember");
  const arrays = {
    user_ids: without(family.user_ids, uid),
    active_parent_user_ids: remainingActive,
    archived_parent_user_ids: without(family.archived_parent_user_ids, uid),
  };
  const memberIds = members.map((member) => member.id).sort();
  if (familyCase === "lastParent") {
    return {
      familyCase,
      memberIds,
      familyUpdate: {
        ...arrays,
        deleted_at: family.deleted_at ?? now,
        scheduled_hard_delete_at: now,
        deletion_requested_by: "system",
        updated_at: now,
      },
      memberUpdates: [],
    };
  }
  return {
    familyCase,
    memberIds,
    familyUpdate: { ...arrays, ...(family.created_by === uid ? { created_by: null } : {}), updated_at: now },
    memberUpdates: members.map((member) => ({
      id: member.id,
      fields: {
        name: "",
        user_id: null,
        archived_at: member.archived_at ?? now,
        archived_by: "system",
        deletion_reason: "accountDeleted",
        revision: Number(member.revision || 0) + 1,
        updated_at: now,
      },
    })),
  };
}

function retryBackoffMs(attempt) {
  return Math.min(MAX_BACKOFF_MS, MINUTE_MS * 2 ** Math.max(0, attempt - 1));
}

// Q4, OQ1: authTimeSeconds is the ID token's auth_time claim.
function reauthRequired(authTimeSeconds, now) {
  if (typeof authTimeSeconds !== "number") return true;
  return now.getTime() / 1000 - authTimeSeconds > REAUTH_MAX_AGE_SECONDS;
}

module.exports = {
  RECORD_DATABASE,
  APPLE_REVOCATIONS,
  REAUTH_MAX_AGE_SECONDS,
  INLINE_RUN_MS,
  SWEEP_RUN_MS,
  LEASE_MS,
  FINAL_PASS_WAIT_MS,
  AUDIT_RETENTION_MS,
  STUCK_ATTEMPT,
  COMPLETED_SENTINEL,
  SHARED_CONTENT_POLICY,
  planFamilyDetach,
  retryBackoffMs,
  reauthRequired,
};
