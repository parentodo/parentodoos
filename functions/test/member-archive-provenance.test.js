"use strict";

// LC-PROV (issue #103, owner decision 2026-11-24): a manual restore or a manual archive of one Todo clears its
// member-cascade mark (member_archive_provenance), so a member restore brings back only the Todos the member cascade
// itself archived. A system action keeps the mark: the cascade writes it and the member restore reads and clears it.
// The AnchorReplay model's RestoreTodo and ArchiveTodo clear byCascade the same way.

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
const MARK = { member_id: CHILD, operation_id: CASCADE_OP };

function docs(date, { member, todo }) {
  const now = Timestamp.fromDate(date);
  const map = new Map();
  map.set("users/" + UID, { family_id: FAMILY, member_id: PARENT });
  map.set("family/" + FAMILY, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  map.set("family/" + FAMILY + "/members/" + PARENT, { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  map.set("family/" + FAMILY + "/members/" + CHILD, { role: "child", deleted_at: null, ...member(now) });
  map.set("family/" + FAMILY + "/todos/" + TODO, {
    title: "t", subject_kind: "member", subject_member_id: CHILD,
    window_start: "2031-02-01", window_end: "2031-02-07", precision: "week",
    updated_at: now, ...todo,
  });
  return map;
}

// The member after a member archive (revision 3 -> 4).
const archivedMember = (now) => ({ archived_at: now, archived_by: PARENT, revision: 4 });
// A Todo as member-cascade.js archived it.
const cascadeArchived = { status: "archived", previous_status: "pending", member_archive_provenance: MARK };

function harness(seed, start) {
  const db = memoryDb(seed);
  const modules = realModulesOn(db, ["todo-lifecycle", "members", "member-cascade"]);
  const todoRef = db.collection("family").doc(FAMILY).collection("todos").doc(TODO);
  const read = async () => (await todoRef.get()).data();
  let now = start;
  const tick = () => { now = new Date(now.getTime() + 60_000); return now; };
  const stamp = async () => {
    const value = (await read()).updated_at;
    return (value?.toDate ? value.toDate() : new Date(value)).toISOString();
  };
  return { db, modules, read, tick, stamp };
}

test("LC-PROV (#103): a hand restore clears the cascade mark, so a later hand archive survives the member restore", async () => {
  const start = new Date("2031-01-10T12:00:00Z");
  const { modules, read, tick, stamp } = harness(docs(start, { member: archivedMember, todo: cascadeArchived }), start);
  const lifecycle = modules["todo-lifecycle"];

  await lifecycle.restoreTodo(DATABASE, UID, FAMILY, PARENT, TODO, await stamp(), "op-restore-1", tick());
  let todo = await read();
  assert.equal(todo.status, "pending");
  assert.equal(todo.member_archive_provenance, null, "a hand restore clears the member-cascade mark");

  await lifecycle.archiveTodo(DATABASE, UID, FAMILY, PARENT, TODO, await stamp(), "op-archive-1", tick());
  todo = await read();
  assert.equal(todo.status, "archived");
  assert.equal(todo.member_archive_provenance, null);

  const restored = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, tick());
  assert.equal(restored.ok, true, JSON.stringify(restored));
  todo = await read();
  assert.equal(todo.status, "archived", "the member restore leaves a Todo the user archived by hand archived");
  assert.equal(todo.previous_status, "pending");
});

test("LC-PROV (#103): a hand archive of a pending Todo that still carries a cascade mark clears it", async () => {
  // A Todo restored by hand before this fix kept its mark while pending.
  const start = new Date("2031-01-10T12:00:00Z");
  const { modules, read, tick, stamp } = harness(
    docs(start, { member: archivedMember, todo: { status: "pending", previous_status: null, member_archive_provenance: MARK } }),
    start,
  );

  await modules["todo-lifecycle"].archiveTodo(DATABASE, UID, FAMILY, PARENT, TODO, await stamp(), "op-archive-1", tick());
  let todo = await read();
  assert.equal(todo.status, "archived");
  assert.equal(todo.member_archive_provenance, null, "a hand archive clears the member-cascade mark");

  const restored = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, tick());
  assert.equal(restored.ok, true, JSON.stringify(restored));
  todo = await read();
  assert.equal(todo.status, "archived");
});

test("LC-PROV (#103): the member cascade writes the mark and the member restore brings that Todo back and clears it", async () => {
  const start = new Date("2031-01-10T12:00:00Z");
  const { db, modules, read, tick } = harness(
    docs(start, { member: () => ({ archived_at: null, revision: 3 }), todo: { status: "pending", previous_status: null } }),
    start,
  );

  await modules["member-cascade"].cascadeMemberArchive(DATABASE, FAMILY, CHILD, tick());
  let todo = await read();
  assert.equal(todo.status, "archived");
  assert.equal(todo.member_archive_provenance?.member_id, CHILD, "the member cascade marks the Todo it archived");

  const archivedAt = Timestamp.fromDate(tick());
  await db.collection("family").doc(FAMILY).collection("members").doc(CHILD)
    .update({ archived_at: archivedAt, archived_by: PARENT, revision: 4 });
  const restored = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, tick());
  assert.equal(restored.ok, true, JSON.stringify(restored));
  todo = await read();
  assert.equal(todo.status, "pending", "the member restore brings back the Todo its cascade archived");
  assert.equal(todo.member_archive_provenance, null);
});
