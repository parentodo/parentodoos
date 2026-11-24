const {
  civilNoon,
  guideAnchorCivilDate,
  resolveWindow,
  todoAnchorOwner,
} = require("./lifecycle-dates");

// Q-07 (SR-095): restoring an archived Todo to pending recomputes its window from the current anchor, the same
// anchor + rule + offset replay a shift and an anchor recalculation use (SR-023, SR-024). A done or skipped restore,
// a pinned Todo and a Todo whose anchor is unknown keep the stored window. A window that ends before today is
// written as is and shows overdue (SR-015).
function recomputesOnRestore(todo) {
  return todo.previous_status === "pending"
    && todo.schedule_rule && typeof todo.schedule_rule === "object"
    && Boolean(todo.anchor_ref?.kind)
    && Boolean(todoAnchorOwner(todo))
    && todo.shift_intent?.kind !== "pinned";
}

function restoreAnchorDocumentIds(todo) {
  if (!recomputesOnRestore(todo)) return null;
  return { memberId: todoAnchorOwner(todo), subscriptionId: todo.subscription_id || null };
}

function restoredGuideWindow({ todo, member, subscription }) {
  if (!recomputesOnRestore(todo)) return null;
  const civilDate = guideAnchorCivilDate({ kind: todo.anchor_ref.kind, member, subscription });
  if (!civilDate) return null;
  const offset = todo.shift_intent?.kind === "relativeOffset" ? todo.shift_intent.offset || {} : {};
  const { window_start: windowStart, window_end: windowEnd } = resolveWindow(civilNoon(civilDate), todo.schedule_rule, offset);
  return { window_start: windowStart, window_end: windowEnd };
}

// Reads the anchor documents inside the restore transaction and returns the window fields to write, or {}.
async function restoredWindowFields(transaction, familyRef, todo) {
  const ids = restoreAnchorDocumentIds(todo);
  if (!ids) return {};
  const refs = [familyRef.collection("members").doc(ids.memberId)];
  if (ids.subscriptionId) refs.push(familyRef.collection("guideSubscriptions").doc(ids.subscriptionId));
  const [memberSnap, subscriptionSnap] = await transaction.getAll(...refs);
  const window = restoredGuideWindow({
    todo,
    member: memberSnap.exists ? memberSnap.data() : null,
    subscription: subscriptionSnap?.exists ? subscriptionSnap.data() : null,
  });
  return window || {};
}

module.exports = {
  restoreAnchorDocumentIds,
  restoredGuideWindow,
  restoredWindowFields,
};
