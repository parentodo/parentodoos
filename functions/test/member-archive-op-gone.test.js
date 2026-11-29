"use strict";

// #116: a purge (account deletion step 5 or the daily purge) deletes the family's lifecycleOperations, so a Member
// archive trigger still driving its cascade reads no operation. In a family being purged the trigger ends quietly,
// because the purge deletes the Todos too. In a live family the vanished operation still fails loud, because its
// pending Todos would otherwise stay pending with nobody to finish them.

const test = require("node:test");
const assert = require("node:assert/strict");
const { Timestamp } = require("firebase-admin/firestore");
const { memoryDb, realModulesOn } = require("./formal-replay-harness");

const DATABASE = "(default)";
const FAMILY = "fam-op-gone";
const UID = "user-1";
const PARENT = "parent-1";
const CHILD = "child-1";
const NOW = new Date("2031-01-10T12:00:00Z");
const EPOCH = NOW.getTime();

// restore: the Member is back and its Todos are as the archive cascade left them, for the restore direction.
function seed(todoCount, restore = false) {
  const at = Timestamp.fromDate(NOW);
  const docs = new Map();
  docs.set("users/" + UID, { family_id: FAMILY, member_id: PARENT });
  docs.set("family/" + FAMILY, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null, scheduled_hard_delete_at: null });
  docs.set("family/" + FAMILY + "/members/" + PARENT, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  docs.set("family/" + FAMILY + "/members/" + CHILD, { role: "child", archived_at: restore ? null : at, archived_by: restore ? null : PARENT, deleted_at: null });
  for (let index = 0; index < todoCount; index += 1) {
    docs.set("family/" + FAMILY + "/todos/todo-" + String(index).padStart(4, "0"), {
      title: "t", status: "pending", subject_kind: "member", subject_member_id: CHILD,
      window_start: "2031-02-01", window_end: "2031-02-07", precision: "week", updated_at: at,
      ...(restore ? { status: "archived", previous_status: "pending", member_archive_provenance: { member_id: CHILD, operation_id: "archive-op" } } : {}),
    });
  }
  return docs;
}

const operationPaths = (docs) => [...docs.keys()].filter((key) => key.startsWith("family/" + FAMILY + "/lifecycleOperations/"));
const pendingTodos = (docs) => [...docs.entries()]
  .filter(([key, data]) => key.startsWith("family/" + FAMILY + "/todos/") && data.status === "pending").length;
const archivedTodos = (docs) => [...docs.entries()]
  .filter(([key, data]) => key.startsWith("family/" + FAMILY + "/todos/") && data.status === "archived").length;

// What the purge leaves at the moment it has deleted the operations: the family document is due (eligible), or the
// purge has finished and nothing under the family is left.
const beingPurged = (scheduledAt) => (docs) => {
  const family = docs.get("family/" + FAMILY);
  family.deleted_at = Timestamp.fromDate(scheduledAt);
  family.scheduled_hard_delete_at = Timestamp.fromDate(scheduledAt);
  family.active_parent_user_ids = [];
  operationPaths(docs).forEach((key) => docs.delete(key));
};
const BEING_PURGED = beingPurged(NOW);
const PURGED = (docs) => {
  [...docs.keys()].filter((key) => key === "family/" + FAMILY || key.startsWith("family/" + FAMILY + "/"))
    .forEach((key) => docs.delete(key));
};
const OPERATION_DELETED_IN_LIVE_FAMILY = (docs) => operationPaths(docs).forEach((key) => docs.delete(key));
// The family is due and its operation is still there, but another owner holds an unexpired lease on it.
const DUE_AND_LEASED_ELSEWHERE = (docs) => {
  const family = docs.get("family/" + FAMILY);
  family.scheduled_hard_delete_at = Timestamp.fromDate(NOW);
  operationPaths(docs).forEach((key) => {
    docs.get(key).lease = { owner: "another-run", expiresAt: new Date(NOW.getTime() + 3_600_000).toISOString() };
  });
};

// Runs the archive trigger's entry point with the given deletion applied after its first chunk.
async function archiveWithDeletion(todoCount, deletion, restore = false) {
  const docs = seed(todoCount, restore);
  const db = memoryDb(docs);
  const modules = realModulesOn(db, ["member-cascade", "deletion-hooks"]);
  let chunks = 0;
  modules["deletion-hooks"].set({
    afterStep: async (name) => {
      if (name !== "archiveCascadeChunk") return;
      chunks += 1;
      if (chunks === 1) deletion(docs);
    },
  });
  try {
    const outcome = await modules["member-cascade"].cascadeMemberArchive(DATABASE, FAMILY, CHILD, NOW, restore, { epoch: restore ? null : EPOCH })
      .then((result) => ({ result }), (error) => ({ error }));
    return { ...outcome, docs, chunks };
  } finally {
    modules["deletion-hooks"].set({});
  }
}

for (const [shape, todoCount, site] of [["running", 200, "claim"], ["finalizing", 1, "finalize"]]) {
  test(`#116: the archive trigger ends cleanly when the purge deletes its ${shape} operation (${site})`, async () => {
    const { result, error, chunks } = await archiveWithDeletion(todoCount, BEING_PURGED);
    assert.equal(error?.message, undefined, "the trigger entry does not reject while the family is being purged");
    assert.equal(chunks, 1, "the drive stops at the vanished operation instead of looping");
    assert.equal(result.state, "skipped");
  });

  test(`#116: the archive trigger ends cleanly when the purge has finished under its ${shape} operation (${site})`, async () => {
    const { result, error, chunks } = await archiveWithDeletion(todoCount, PURGED);
    assert.equal(error?.message, undefined, "the trigger entry does not reject once the family is purged");
    assert.equal(chunks, 1);
    assert.equal(result.state, "skipped");
  });

  test(`#116: a vanished ${shape} operation in a live family still fails loud (${site})`, async () => {
    const { error, docs } = await archiveWithDeletion(todoCount, OPERATION_DELETED_IN_LIVE_FAMILY);
    assert.equal(error?.message, "operation_not_found", "a live family's lost operation is not swallowed");
    assert.ok(docs.has("family/" + FAMILY), "the family is live");
    if (todoCount > 1) assert.ok(pendingTodos(docs) > 0, "its unfinished Todos stay pending, which is why it must fail loud");
  });
}

test("#116: a trigger that started before the deletion plan scheduled the purge still ends cleanly", async (t) => {
  const scheduledAt = new Date(NOW.getTime() + 60_000);
  t.mock.timers.enable({ apis: ["Date"], now: scheduledAt });
  const { result, error } = await archiveWithDeletion(200, beingPurged(scheduledAt));
  assert.equal(error?.message, undefined, "the purge's later clock, not the trigger's start, decides that the family is due");
  assert.equal(result.state, "skipped");
});

test("#116: in a family due for purge, an error other than operation_not_found still propagates", async () => {
  const { error, chunks } = await archiveWithDeletion(200, DUE_AND_LEASED_ELSEWHERE);
  assert.equal(chunks, 1);
  assert.equal(error?.message, "operation_leased", "only the purge's removed operation is absorbed");
});

test("#116: the restore drive ends cleanly when the purge deletes its running operation", async () => {
  const { result, error, chunks, docs } = await archiveWithDeletion(200, BEING_PURGED, true);
  assert.equal(error?.message, undefined, "the restore entry does not reject while the family is being purged");
  assert.equal(chunks, 1);
  assert.equal(result.state, "skipped");
  assert.equal(result.restore, true);
  assert.ok(archivedTodos(docs) > 0, "the drive stopped with Todos left archived, which the purge deletes");
});

test("#116: a vanished restore operation in a live family still fails loud", async () => {
  const { error, docs } = await archiveWithDeletion(200, OPERATION_DELETED_IN_LIVE_FAMILY, true);
  assert.equal(error?.message, "operation_not_found");
  assert.ok(archivedTodos(docs) > 0, "its unfinished Todos stay archived, which is why it must fail loud");
});
