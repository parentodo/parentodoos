"use strict";

// restoreMember restores only a Member that archiveMember could archive: a child. A parent's Member is archived
// only by departParent (the parent leaves) or account deletion, and restoring it from another parent's device
// would give it back an active Member while its users doc no longer points at the family, the state that let the
// LC5 sweep skip a departed parent's op docs (review lc5-deact F1). The Rules refuse that client write; this is
// the callable path.

const test = require("node:test");
const assert = require("node:assert/strict");
const { Timestamp } = require("firebase-admin/firestore");
const { memoryDb, realModulesOn } = require("./formal-replay-harness");

const DATABASE = "(default)";
const FAMILY = "fam-restore-role";
const UID = "stayer-uid";
const PARENT = "stayer";
const LEAVER = "leaver";

function seed(now) {
  const map = new Map();
  map.set("users/" + UID, { family_id: FAMILY, member_id: PARENT });
  map.set("users/leaver-uid", { family_id: null, member_id: null });
  map.set("family/" + FAMILY, {
    user_ids: [UID], active_parent_user_ids: [UID], archived_parent_user_ids: ["leaver-uid"], deleted_at: null,
  });
  map.set("family/" + FAMILY + "/members/" + PARENT, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  // A Todo the member cascade archived when the parent left, so a restoreTodos run has something to write.
  map.set("family/" + FAMILY + "/todos/leaver-todo", {
    title: "t", subject_kind: "member", subject_member_id: LEAVER, status: "archived", previous_status: "pending",
    member_archive_provenance: { member_id: LEAVER, operation_id: "member-archive-op" },
    window_start: "2031-02-01", window_end: "2031-02-07", precision: "week", updated_at: Timestamp.fromDate(now),
  });
  map.set("family/" + FAMILY + "/members/" + LEAVER, {
    role: "parent", user_id: "leaver-uid", archived_at: Timestamp.fromDate(now), archived_by: "leaver-uid",
    deletion_reason: "selfLeft", deleted_at: null, revision: 2,
  });
  return map;
}

// Every document of the in-memory database, Timestamps as millis, so the test sees any write the callable makes.
function snapshot(db) {
  const plain = (value) => JSON.parse(JSON.stringify(value, (key, item) => (
    item && typeof item.toMillis === "function" ? { millis: item.toMillis() } : item
  )));
  return Object.fromEntries([...db.docs.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([path, data]) => [path, plain(data)]));
}

for (const restoreTodos of [false, true]) {
  test(`restoreMember refuses a parent's Member (restoreTodos ${restoreTodos}) and writes nothing`, async () => {
    const now = new Date("2031-01-10T12:00:00Z");
    const db = memoryDb(seed(now));
    const { members } = realModulesOn(db, ["members", "member-cascade"]);
    const before = snapshot(db);

    await assert.rejects(
      members.restoreMember(DATABASE, UID, FAMILY, PARENT, LEAVER, restoreTodos, 2, new Date(now.getTime() + 60_000)),
      (error) => error.message === "member_not_restorable",
    );
    assert.deepEqual(snapshot(db), before, "no document changed: no Member, Todo, lifecycle operation or receipt");
  });
}
