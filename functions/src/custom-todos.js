const { deterministicActivityId, digest } = require("./lifecycle-operations");
const { isStrictCivilDate } = require("./lifecycle");
const { dbFor, normalizeDate, transitionActivity, callableTodoSnapshot } = require("./adapter-core");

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

module.exports = {
  createCustomTodos,
};
