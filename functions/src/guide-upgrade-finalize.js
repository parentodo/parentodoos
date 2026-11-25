// One Todo entry of a Guide upgrade's finalize page. A Todo that was live (pending) when this call planned it is
// planned again as it is inside the finalize transaction (LC-G2), so a write since the plan is not overwritten by the
// staged payload: a Todo completed or pinned during the call keeps its fields (§2.2, F4), and a shift between an
// interrupted call and its resume gets the new window under its current offset (SR-026, F4b). Adds, hidden or over a
// system-archived document, keep their staged payload.
function finalizeGuideUpgradeTodo(transaction, ref, { update, current, live, operationId, now, planNow }) {
  if (!update) {
    if (current?.pending_generation?.operation_id === operationId) {
      if (current.status == null) transaction.delete(ref);
      else transaction.update(ref, { pending_generation: null, updated_at: now });
    }
    return;
  }
  const planned = live && current?.status != null ? planNow(current) : update;
  if (!planned) {
    transaction.update(ref, { pending_generation: null, updated_at: now });
    return;
  }
  const payload = planned.fields.pending_generation?.payload;
  if (payload) {
    transaction.set(ref, {
      ...payload,
      generation_operation_id: operationId,
      pending_generation: null,
      updated_at: now,
    }, { merge: true });
  }
  if (planned.fields.pending_generation?.removed) {
    transaction.update(ref, {
      status: "archived",
      previous_status: current?.status || "pending",
      subscription_id: null,
      archived_at: now,
      archived_by: "system",
      pending_generation: null,
      updated_at: now,
      updated_by: "system",
    });
  }
}

module.exports = { finalizeGuideUpgradeTodo };
