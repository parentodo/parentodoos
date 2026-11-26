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
  map.set("family/" + FAMILY + "/members/" + LEAVER, {
    role: "parent", user_id: "leaver-uid", archived_at: Timestamp.fromDate(now), archived_by: "leaver-uid",
    deletion_reason: "selfLeft", deleted_at: null, revision: 2,
  });
  return map;
}

for (const restoreTodos of [false, true]) {
  test(`restoreMember refuses a parent's Member (restoreTodos ${restoreTodos}) and writes nothing`, async () => {
    const now = new Date("2031-01-10T12:00:00Z");
    const db = memoryDb(seed(now));
    const { members } = realModulesOn(db, ["members", "member-cascade"]);
    const leaverRef = db.collection("family").doc(FAMILY).collection("members").doc(LEAVER);
    const before = (await leaverRef.get()).data();

    await assert.rejects(
      members.restoreMember(DATABASE, UID, FAMILY, PARENT, LEAVER, restoreTodos, 2, new Date(now.getTime() + 60_000)),
      (error) => error.message === "member_not_restorable",
    );
    assert.deepEqual((await leaverRef.get()).data(), before, "the departed parent's Member stays archived");
  });
}
