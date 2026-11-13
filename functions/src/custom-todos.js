const { digest } = require("./lifecycle-operations");
const { resolveCustomWindow } = require("./lifecycle-selection");
const { dbFor, normalizeDate, callableTodoSnapshot } = require("./adapter-core");

// Receipts let the client write custom Todos under Rules. The server owns only the
// fuzzy window resolution; the receipt proves which window the server picked.
const RECEIPT_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_SUBJECTS = 50;

function customTodoId(operationId, subjectMemberId) {
  return `custom-${digest({ operationId, subjectMemberId }).slice(0, 40)}`;
}

function customTodoSubjects({ operationId, subjects }) {
  if (subjects == null) return [{ todoId: customTodoId(operationId, null), subjectMemberId: null }];
  if (!Array.isArray(subjects) || subjects.length < 1 || subjects.length > MAX_SUBJECTS) {
    throw new Error("invalid_subject_members");
  }
  const rows = subjects.map((row) => {
    const subjectMemberId = row && typeof row === "object" ? row.subject_member_id : null;
    if (typeof subjectMemberId !== "string" || !subjectMemberId) throw new Error("invalid_subject_members");
    const todoId = row.todo_id;
    if (todoId !== customTodoId(operationId, subjectMemberId)) throw new Error("invalid_custom_todo_id");
    return { todoId, subjectMemberId };
  });
  if (new Set(rows.map((row) => row.todoId)).size !== rows.length) throw new Error("invalid_subject_members");
  return rows;
}

function buildCustomTodoReceipt({ actorMemberId, subjectMemberId, window, dueAt, createdAt }) {
  return {
    actor_member_id: actorMemberId,
    subject_kind: subjectMemberId == null ? "family" : "member",
    subject_member_id: subjectMemberId,
    window_start: window.window_start,
    window_end: window.window_end,
    precision: window.precision,
    due_at: dueAt,
    created_at: createdAt,
    expires_at: new Date(createdAt.getTime() + RECEIPT_TTL_MS),
  };
}

function planCustomTodoResolution(payload, now = new Date()) {
  if (!payload || typeof payload !== "object") throw new Error("invalid_custom_payload");
  const { operationId, selection, today, firstWeekday, dueAt = null } = payload;
  if (selection == null) throw new Error("invalid_selection");
  if (typeof operationId !== "string" || operationId.length < 1 || operationId.length > 128
    || !/^[A-Za-z0-9._:-]+$/.test(operationId)) throw new Error("invalid_operation_id");
  const parsedDueAt = dueAt == null ? null : normalizeDate(dueAt);
  if (dueAt != null && !parsedDueAt) throw new Error("invalid_due_at");
  const subjects = customTodoSubjects({ operationId, subjects: payload.subjects });
  const window = resolveCustomWindow({
    selection, today, firstWeekday, windowStart: null, windowEnd: null, precision: null,
    hasDueAt: parsedDueAt != null, now,
  });
  return { operationId, subjects, window, dueAt: parsedDueAt, now };
}

async function resolveCustomTodoWindow(databaseId, uid, payload, now = new Date()) {
  const db = dbFor(databaseId);
  const plan = planCustomTodoResolution(payload, now);
  return db.runTransaction(async (transaction) => {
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
    const memberIds = plan.subjects.map((row) => row.subjectMemberId).filter((id) => id != null);
    const memberRefs = memberIds.map((memberId) => familyRef.collection("members").doc(memberId));
    const memberSnaps = memberRefs.length ? await transaction.getAll(...memberRefs) : [];
    if (memberSnaps.some((snap) => !snap.exists || snap.data()?.archived_at != null || snap.data()?.deleted_at != null)) {
      throw new Error("invalid_subject_members");
    }
    let expiresAt = null;
    for (const subject of plan.subjects) {
      const receipt = buildCustomTodoReceipt({
        actorMemberId, subjectMemberId: subject.subjectMemberId, window: plan.window,
        dueAt: plan.dueAt, createdAt: now,
      });
      transaction.set(familyRef.collection("customTodoReceipts").doc(subject.todoId), receipt);
      expiresAt = receipt.expires_at;
    }
    return {
      window_start: plan.window.window_start,
      window_end: plan.window.window_end,
      precision: plan.window.precision,
      due_at: plan.dueAt ? plan.dueAt.toISOString() : null,
      expires_at: expiresAt.toISOString(),
    };
  });
}

module.exports = {
  resolveCustomTodoWindow,
  planCustomTodoResolution,
  buildCustomTodoReceipt,
  customTodoId,
  RECEIPT_TTL_MS,
};
