"use strict";

// LC-PROV, a known defect pinned by the anchor graph replay (lane anchor-replay, 2026-11-23). The AnchorReplay model
// clears a Todo's member-cascade mark when the user restores that one Todo; the code does not. restoreTodo
// (todo-lifecycle.js, and the iOS client restore that writes the same field set, TodoRepositoryClientLifecycle.swift)
// keeps member_archive_provenance, and archiveTodo keeps it too. So a member restore later revives a Todo the user
// archived by hand (members.js selects archived Todos by provenance alone).
//
// This test runs the steps on the real code and expects today's wrong result. When the fix lands, it fails:
// then flip the expectations to the decided ones (provenance cleared on restore, the hand-archived Todo stays
// archived) and delete LC-PROV from FormalAnchorGraphReplayTests.knownDifferences and from RULES in
// formal-anchor-graph.js.

const test = require("node:test");
const assert = require("node:assert/strict");
const { Timestamp } = require("firebase-admin/firestore");
const { memoryDb, realModulesOn } = require("./formal-replay-harness");

const DATABASE = "(default)";
const FAMILY = "fam-prov";
const UID = "user-1";
const PARENT = "parent-1";
const CHILD = "child-1";
const TODO = "todo-1";
const CASCADE_OP = "member-archive-op-1";

function docs(date) {
  const now = Timestamp.fromDate(date);
  const map = new Map();
  map.set("users/" + UID, { family_id: FAMILY, member_id: PARENT });
  map.set("family/" + FAMILY, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  map.set("family/" + FAMILY + "/members/" + PARENT, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  // The member after a member archive (revision 3 -> 4), and its Todo as member-cascade.js archived it.
  map.set("family/" + FAMILY + "/members/" + CHILD, {
    role: "child", archived_at: now, archived_by: PARENT, deleted_at: null, revision: 4,
  });
  map.set("family/" + FAMILY + "/todos/" + TODO, {
    title: "t", subject_kind: "member", subject_member_id: CHILD,
    window_start: "2031-02-01", window_end: "2031-02-07", precision: "week",
    status: "archived", previous_status: "pending",
    member_archive_provenance: { member_id: CHILD, operation_id: CASCADE_OP },
    updated_at: now,
  });
  return map;
}

test("LC-PROV known defect: a hand-archived Todo comes back on member restore", async () => {
  let now = new Date("2031-01-10T12:00:00Z");
  const db = memoryDb(docs(now));
  const modules = realModulesOn(db, ["todo-lifecycle", "members"]);
  const lifecycle = modules["todo-lifecycle"];
  const read = async () => (await db.collection("family").doc(FAMILY).collection("todos").doc(TODO).get()).data();
  const stamp = (value) => (value?.toDate ? value.toDate() : new Date(value)).toISOString();

  // 1. The user restores the one Todo while the member is still archived.
  let updatedAt = stamp((await read()).updated_at);
  now = new Date(now.getTime() + 60_000);
  await lifecycle.restoreTodo(DATABASE, UID, FAMILY, PARENT, TODO, updatedAt, "op-restore-1", now);
  let todo = await read();
  assert.equal(todo.status, "pending");
  assert.deepEqual(todo.member_archive_provenance, { member_id: CHILD, operation_id: CASCADE_OP },
    "LC-PROV fixed? restore now clears the cascade mark: flip this test (see the header)");

  // 2. The user archives it by hand.
  updatedAt = stamp(todo.updated_at);
  now = new Date(now.getTime() + 60_000);
  await lifecycle.archiveTodo(DATABASE, UID, FAMILY, PARENT, TODO, updatedAt, "op-archive-1", now);
  todo = await read();
  assert.equal(todo.status, "archived");
  assert.equal(todo.previous_status, "pending");

  // 3. The member is restored with its Todos: the hand-archived Todo is revived.
  now = new Date(now.getTime() + 60_000);
  const restored = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, now);
  assert.equal(restored.ok, true, JSON.stringify(restored));
  todo = await read();
  assert.equal(todo.status, "pending",
    "LC-PROV fixed? the member restore left the hand-archived Todo archived: flip this test (see the header)");
});
