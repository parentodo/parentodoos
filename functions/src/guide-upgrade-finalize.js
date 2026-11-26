// A document an upgrade may write an add over: none, a hidden staged add (no status), or a Todo an earlier upgrade's
// removal archived. That removal unlinks it (subscription_id null), and only a later add stage links it again, so a
// linked system archive without a stage (the member cascade before it marked its Todos) is not a slot. A parent's or
// the member cascade's archive is never a slot.
function isAddSlot(todo) {
  return todo == null || todo.status == null
    || (todo.status === "archived" && todo.archived_by === "system" && todo.member_archive_provenance == null
      && (todo.subscription_id == null || todo.pending_generation != null));
}

// The fields that drop a Todo's stage. An archived add slot was linked to the subscription only by its add stage, so
// dropping that stage also unlinks it: a slot that an upgrade staged and did not write stays a slot for the next one.
function releasedStageFields(todo) {
  const linkedSlot = todo.status === "archived" && isAddSlot(todo) && todo.subscription_id != null;
  return { pending_generation: null, ...(linkedSlot ? { subscription_id: null } : {}) };
}

// One Todo entry of a Guide upgrade's finalize page (Round 4 case table, lane-guide-codetoday.md). The outcome depends
// only on the Todo as it is inside the finalize transaction and on the target version, never on a stage:
// - pending: planned again now (SR-026: the target rule and anchor under its current offset; archived when the item
//   is gone). A pinned Todo gets no plan (§2.2).
// - an add slot with an add planned by this call: the add is written (GR-06c already dropped an ended one).
// - anything else (done, skipped, archived by a parent or the cascade, deleted): only its stage goes, and an add
//   slot it held is given back (releasedStageFields). A hidden document that is not added is deleted.
function finalizeGuideUpgradeTodo(transaction, ref, { update, current, operationId, now, planNow }) {
  let planned = null;
  if (current?.status === "pending") planned = planNow(current);
  else if (update?.before === null && isAddSlot(current)) planned = update;
  if (!planned) {
    if (current == null) return;
    if (current.status == null) transaction.delete(ref);
    else if (current.pending_generation != null) transaction.update(ref, { ...releasedStageFields(current), updated_at: now });
    return;
  }
  const payload = planned.fields.pending_generation?.payload;
  if (payload) {
    transaction.set(ref, {
      ...payload,
      // An add over a Todo that already exists (an earlier upgrade's removal) keeps the Member that created it.
      ...(current?.created_by_member_id != null ? { created_by_member_id: current.created_by_member_id } : {}),
      generation_operation_id: operationId,
      pending_generation: null,
      updated_at: now,
    }, { merge: true });
  }
  if (planned.fields.pending_generation?.removed) {
    transaction.update(ref, {
      status: "archived",
      previous_status: current.status,
      subscription_id: null,
      archived_at: now,
      archived_by: "system",
      pending_generation: null,
      updated_at: now,
      updated_by: "system",
    });
  }
}

module.exports = { finalizeGuideUpgradeTodo, isAddSlot, releasedStageFields };
