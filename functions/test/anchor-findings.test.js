// M-ANCHOR step 3 finding pins (design-manchor-v2.md section 2). Each test drives the real server code (the member and
// Todo triggers of member-triggers.js and todo-triggers.js, restoreMember, resumeAnchorRecalculation, commitChainShift)
// on the shared memoryDb and asserts the result the code gives TODAY: a Todo left on a stale schedule, or a shift
// accepted that the decided rule refuses. Each assertion names the anchor rule (AR-*) whose fix turns it. When that fix
// lands, the test fails and is rewritten to the decided result in the same commit (build plan step 9).
//
// Client writes (Complete, Revert, per-Todo archive and restore, Guide subscribe) have no server path: the test writes
// the document as the client transaction would and then runs every server trigger that exists for that write
// (todoCreatedHandler on create; todoUpdatedHandler on update once seam S3 adds it, none today).
const test = require("node:test");
const assert = require("node:assert/strict");
const { Timestamp } = require("firebase-admin/firestore");

const { memoryDb, realModulesOn } = require("./formal-replay-harness");
const { resolveWindow, civilNoon } = require("../src/lifecycle-dates");

const DATABASE = "parentodo-dev";
const FAMILY = "family-1";
const UID = "uid-1";
const PARENT = "parent-1";
const CHILD = "child-1";
const SUB = "sub-1";
const CONFLICT_SUB = "sub-conflict";
const RECALC_TYPE = "member-anchor-recalc-v2";
const B1 = "2031-01-20";
const B2 = "2031-02-03";
const REVISION = "2030-12-01T00:00:00.000Z";
const NOW = new Date("2031-01-05T12:00:00Z");
// R1 of the design (section 3.1): distance 30 days, a 7-day window.
const R1 = { calendar: "gregorian", distance: { day: 30 }, windowDuration: { day: 7 } };
const family = (rest) => `family/${FAMILY}/${rest}`;
const noonOf = (civil) => Timestamp.fromDate(civilNoon(civil));

// The Table: the window AR-05 says a pending, rule-based, unpinned Todo with offset 0 has under a civil anchor.
const table = (civil) => {
  const { window_start: start, window_end: end } = resolveWindow(civilNoon(civil), R1, {});
  return [start, end];
};

function guideTodo(id, civil, extra = {}) {
  const [start, end] = table(civil);
  return {
    title: id, status: "pending", subject_kind: "member", subject_member_id: CHILD, subscription_id: SUB,
    guide_id: "guide-1", source_guide_item_id: `item-${id}`, sort_order: 1, window_start: start, window_end: end,
    precision: "period", anchor_ref: { member_id: CHILD, owner_member_id: CHILD, kind: "birth_date" },
    schedule_rule: R1, shift_intent: { kind: "none" }, updated_at: REVISION, ...extra,
  };
}

function seed() {
  const docs = new Map();
  docs.set(`users/${UID}`, { family_id: FAMILY, member_id: PARENT });
  docs.set(`family/${FAMILY}`, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(family(`members/${PARENT}`), { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  docs.set(family(`members/${CHILD}`), {
    role: "child", birth_date: noonOf(B1), birth_civil_date: B1, archived_at: null, deleted_at: null, revision: 1,
  });
  docs.set(family(`guideSubscriptions/${SUB}`), {
    subject_member_id: CHILD, guide_id: "guide-1", anchor: { kind: "birth_date", date: B1 },
  });
  docs.set(family("todos/t1"), guideTodo("t1", B1));
  return docs;
}

function harness(docs = seed()) {
  const db = memoryDb(docs);
  const modules = realModulesOn(db, ["member-triggers", "todo-triggers", "anchor-recalculation", "members", "chain-shift"]);
  const memberTrigger = modules["member-triggers"].memberUpdatedHandler(DATABASE);
  const todoTriggers = modules["todo-triggers"];
  const recalc = modules["anchor-recalculation"];
  let eventCount = 0;
  const memberPath = family(`members/${CHILD}`);

  // A member document write as Firestore commits it, then the onMemberUpdated trigger for it.
  async function fireMember(before, after) {
    eventCount += 1;
    return memberTrigger({
      id: `event-${eventCount}`,
      params: { familyId: FAMILY, memberId: CHILD },
      data: { before: { data: () => before }, after: { data: () => after } },
    });
  }
  async function writeMember(patch) {
    const before = { ...docs.get(memberPath) };
    const after = { ...before, ...patch };
    docs.set(memberPath, after);
    return fireMember(before, after);
  }
  const editBirth = (civil) => writeMember({ birth_civil_date: civil, birth_date: noonOf(civil) });
  // A pre-civil iOS build writes the Timestamp only (F1); here one on another UTC day than the civil date.
  const writeTimestampOnly = (iso) => writeMember({ birth_date: Timestamp.fromDate(new Date(iso)) });
  const archiveMember = () => writeMember({ archived_at: Timestamp.fromDate(NOW), archived_by: UID, revision: 3 });
  async function restoreMember() {
    const before = { ...docs.get(memberPath) };
    const result = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, 3, NOW);
    assert.equal(result.state, "completed", JSON.stringify(result));
    return fireMember(before, { ...docs.get(memberPath) });
  }

  // A client write of a Todo (Complete, Revert, archive, restore), then every server trigger that exists for it.
  async function clientTodoUpdate(id, patch) {
    const ref = db.doc(family(`todos/${id}`));
    const before = await ref.get();
    await ref.update(patch);
    const after = await ref.get();
    if (typeof todoTriggers.todoUpdatedHandler === "function") {
      await todoTriggers.todoUpdatedHandler(DATABASE)({
        id: `todo-event-${id}-${++eventCount}`, params: { familyId: FAMILY, todoId: id }, data: { before, after },
      });
    }
  }
  async function clientTodoCreate(id, data) {
    const ref = db.doc(family(`todos/${id}`));
    await ref.create(data);
    const snapshot = await ref.get();
    await todoTriggers.todoCreatedHandler(DATABASE)({
      id: `todo-create-${id}`, params: { familyId: FAMILY, todoId: id }, data: snapshot,
    });
  }

  const recalcOps = () => [...docs.entries()]
    .filter(([key, doc]) => key.startsWith(family("lifecycleOperations/")) && doc.type === RECALC_TYPE)
    .map(([key, doc]) => ({ id: key.slice(key.lastIndexOf("/") + 1), ...doc }));
  const liveOps = () => recalcOps().filter((op) => !["completed", "superseded", "failedPermanent"].includes(op.state));
  // One resume pass over every live recalc op (the 5-minute resumer, by explicit id).
  async function resumeOnce() {
    for (const op of liveOps()) await recalc.resumeAnchorRecalculation(DATABASE, FAMILY, op.id, NOW);
  }
  // The resumer runs until no recalc op is live: the quiescent state the A5 invariant speaks about.
  async function drain() {
    for (let round = 0; round < 20 && liveOps().length; round += 1) await resumeOnce();
    assert.deepEqual(liveOps(), [], "the resumer drains every recalc op");
  }
  const windowOf = (id) => [docs.get(family(`todos/${id}`)).window_start, docs.get(family(`todos/${id}`)).window_end];

  return {
    docs, db, modules, editBirth, writeTimestampOnly, archiveMember, restoreMember, clientTodoUpdate, clientTodoCreate,
    recalcOps, liveOps, resumeOnce, drain, windowOf,
  };
}

test("the Table differs between B1 and B2, so a stranded Todo is visible", () => {
  assert.deepEqual(table(B1), ["2031-02-19", "2031-02-25"]);
  assert.deepEqual(table(B2), ["2031-03-05", "2031-03-11"]);
});

test("control: a birth edit alone recalculates the Todo to the new anchor", async () => {
  const h = harness();
  await h.editBirth(B2);
  await h.drain();
  assert.deepEqual(h.recalcOps().map((op) => op.state), ["completed"]);
  assert.deepEqual(h.windowOf("t1"), table(B2));
});

test("F1 [AR-07]: a Timestamp-only write supersedes the live op and nothing replaces it (Todo stays on B1)", async () => {
  const h = harness();
  const edit = await h.editBirth(B2);
  assert.equal(edit.recalc.state, "generatingTargets");
  const tsOnly = await h.writeTimestampOnly(`${B2}T23:30:00.000Z`);
  assert.deepEqual(tsOnly.recalc, { state: "skipped", reason: "birth_civil_date_stale" }, "the gate skips the Timestamp-only write");
  await h.drain();
  assert.deepEqual(h.recalcOps().map((op) => [op.state, op.terminal_reason]), [["superseded", "anchor_changed"]],
    "AR-07 (F1) today: the op is superseded and no successor op exists");
  assert.equal(h.docs.get(family(`members/${CHILD}`)).birth_civil_date, B2);
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-07 (F1) today: the Todo stays on the B1 window although the civil date is B2");
});

test("N1a [AR-08]: edit, archive the member before the resume, restore: the op is superseded and restore runs no recalc", async () => {
  const h = harness();
  await h.editBirth(B2);
  const archived = await h.archiveMember();
  assert.equal(archived.recalc.state, "ignored");
  assert.equal(h.docs.get(family("todos/t1")).status, "archived");
  await h.drain();
  assert.deepEqual(h.recalcOps().map((op) => [op.state, op.terminal_reason]), [["superseded", "member_archived"]]);
  const restored = await h.restoreMember();
  assert.equal(h.docs.get(family("todos/t1")).status, "pending");
  assert.deepEqual(restored.recalc, { state: "ignored" }, "AR-08 (N1a) today: the gate ignores the restore (civil date unchanged)");
  await h.drain();
  assert.equal(h.recalcOps().length, 1, "AR-08 (N1a) today: no op runs on member restore");
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-08 (N1a) today: the restored pending Todo stays on the B1 window");
});

test("N1b [AR-08]: a birth edit on an archived member is ignored, and the restore later is ignored too", async () => {
  const h = harness();
  await h.archiveMember();
  const edit = await h.editBirth(B2);
  assert.deepEqual(edit.recalc, { state: "ignored" }, "AR-08 (N1b) today: recalculateMemberAnchors returns before any write");
  assert.equal(h.docs.get(family(`guideSubscriptions/${SUB}`)).anchor.date, B1,
    "AR-08 (N1b) today: the subscription anchor keeps B1 after the edit");
  const restored = await h.restoreMember();
  assert.deepEqual(restored.recalc, { state: "ignored" });
  await h.drain();
  assert.deepEqual(h.recalcOps(), [], "AR-08 (N1b) today: no recalc op was ever created");
  assert.equal(h.docs.get(family("todos/t1")).status, "pending");
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-08 (N1b) today: the restored pending Todo stays on the B1 window");
  assert.equal(h.docs.get(family(`guideSubscriptions/${SUB}`)).anchor.date, B1);
});

test("F2 [AR-09]: complete, edit, the recalc skips the done Todo, revert keeps the B1 window", async () => {
  const h = harness();
  await h.clientTodoUpdate("t1", { status: "done", completed_at: Timestamp.fromDate(NOW) });
  await h.editBirth(B2);
  await h.drain();
  assert.equal(h.recalcOps()[0].state, "completed");
  assert.deepEqual(h.recalcOps()[0].counters, { changed: 0, noop: 0, skipped: 1 }, "the done Todo is skipped (AR-05)");
  await h.clientTodoUpdate("t1", { status: "pending", completed_at: null });
  await h.drain();
  assert.equal(h.docs.get(family("todos/t1")).status, "pending");
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-09 (F2) today: the reverted pending Todo stays on the B1 window");
});

test("F3 [AR-09]: archive a Todo, edit, the recalc skips it, restore keeps the B1 window", async () => {
  const h = harness();
  await h.clientTodoUpdate("t1", { status: "archived", previous_status: "pending", archived_at: Timestamp.fromDate(NOW), archived_by: UID });
  await h.editBirth(B2);
  await h.drain();
  assert.deepEqual(h.recalcOps()[0].counters, { changed: 0, noop: 0, skipped: 1 }, "the archived Todo is skipped (AR-05)");
  await h.clientTodoUpdate("t1", { status: "pending", previous_status: null, archived_at: null, archived_by: null });
  await h.drain();
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-09 (F3) today: the restored pending Todo stays on the B1 window");
});

// O8: the device that subscribes still holds the member snapshot with B1 and resolves the new Todos from it
// (TodoRepositoryGuides.swift:211-229). A Todo the generation pages never see is not in the manifest.
for (const [label, when] of [
  ["after the op sealed", async (h) => { await h.resumeOnce(); assert.equal(h.liveOps()[0].state, "running"); }],
  ["after the op completed", async (h) => { await h.drain(); }],
]) {
  test(`O8 [AR-10]: a stale-cache Guide subscribe ${label} creates a Todo on the B1 window and nothing moves it`, async () => {
    const h = harness();
    await h.editBirth(B2);
    await when(h);
    await h.clientTodoCreate("t2", guideTodo("t2", B1, { source_guide_item_id: "item-t2", sort_order: 2 }));
    await h.drain();
    assert.deepEqual(h.recalcOps().map((op) => op.state), ["completed"]);
    const items = [...h.docs.keys()].filter((key) => key.includes("/lifecycleOperationTargets/") && key.includes("/items/"));
    assert.deepEqual(items.map((key) => h.docs.get(key).targetId), ["t1"], "t2 is not in the manifest");
    assert.deepEqual(h.windowOf("t1"), table(B2));
    assert.deepEqual(h.windowOf("t2"), table(B1), "AR-10 (O8) today: the new Guide Todo stays on the B1 window");
  });
}

test("F7 [AR-11]: a chain shift whose scope holds a Todo of a conflict subscription without schedule_rule is accepted", async () => {
  const docs = seed();
  docs.set(family(`guideSubscriptions/${CONFLICT_SUB}`), {
    subject_member_id: CHILD, guide_id: "guide-2", anchor_backfill: "conflict", anchor: { kind: "birth_date", date: B1 },
  });
  // A pinned Guide Todo with no schedule_rule (legal: SR-022 keeps a pinned window without a rule).
  docs.set(family("todos/t3"), {
    title: "t3", status: "pending", subject_kind: "member", subject_member_id: CHILD, subscription_id: CONFLICT_SUB,
    guide_id: "guide-2", sort_order: 1, window_start: "2031-04-01", window_end: "2031-04-01", precision: "day",
    anchor_ref: { member_id: CHILD, owner_member_id: CHILD, kind: "birth_date" },
    shift_intent: { kind: "pinned", start: "2031-04-01", end: "2031-04-01", precision: "day" }, updated_at: REVISION,
  });
  const h = harness(docs);
  const { commitChainShift } = h.modules["chain-shift"];
  for (const mode of ["chain", "soloRelative"]) {
    const before = { ...docs.get(family("todos/t3")) };
    const result = await commitChainShift(DATABASE, UID, "t3", { kind: "relativeOffset", offset: { day: 1 } },
      { t3: docs.get(family("todos/t3")).updated_at }, `op-f7-${mode}`, mode, NOW);
    assert.equal(result.ok, true, `AR-11 (F7) today: ${mode} is accepted, not refused with guide_anchor_conflict: ${JSON.stringify(result)}`);
    assert.deepEqual(result.updatedTodoIds, ["t3"]);
    assert.notEqual(docs.get(family("todos/t3")).window_start, before.window_start, `AR-11 (F7) today: ${mode} moves the conflict Todo`);
  }
});

// F8 is a hazard of the AR-07 fix, not of today's code: a successor id derived from the fingerprint alone repeats
// once a fingerprint repeats, and a create of an existing op id is a no-op. The sequence below repeats the
// fingerprint (B2, T3) at a supersede. Today every op of it is superseded (F1), so the Todo ends on B1 while the
// member holds B2. AR-07's id rule (superseded op id + fingerprint) ends it on B2; a fingerprint-only successor
// id does not (it collides with the first successor, already completed).
test("F8 shape [AR-07 id rule]: edit, Timestamp-only, back, Timestamp-only, edit again, the same Timestamp-only", async () => {
  const h = harness();
  const T3 = `${B2}T23:30:00.000Z`;
  await h.editBirth(B2);
  await h.writeTimestampOnly(T3);
  await h.drain();
  await h.editBirth(B1);
  await h.writeTimestampOnly(`${B1}T23:30:00.000Z`);
  await h.drain();
  await h.editBirth(B2);
  await h.writeTimestampOnly(T3);
  await h.drain();
  const member = h.docs.get(family(`members/${CHILD}`));
  assert.equal(member.birth_civil_date, B2);
  assert.equal(member.birth_date.toDate().toISOString(), T3);
  // Only the end state is pinned, so that the pin tells the two successor id rules apart: it fails under AR-07's
  // rule and keeps passing under a fingerprint-only id (the third supersede collides with the first successor).
  assert.deepEqual(h.windowOf("t1"), table(B1), "AR-07 (F8 shape) today: the Todo ends on the B1 window while the member holds B2");
});

test("F8 mechanism: creating the op of an already completed (member, event, fingerprint) is a no-op", async () => {
  const h = harness();
  const recalc = h.modules["anchor-recalculation"];
  const before = { ...h.docs.get(family(`members/${CHILD}`)) };
  const after = { ...before, birth_civil_date: B2, birth_date: noonOf(B2) };
  h.docs.set(family(`members/${CHILD}`), after);
  const first = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, before, after, "same-key", NOW);
  await h.drain();
  h.docs.set(family("todos/t1"), guideTodo("t1", B1));
  const again = await recalc.recalculateMemberAnchors(DATABASE, FAMILY, CHILD, before, after, "same-key", NOW);
  assert.deepEqual(again, { operationId: first.operationId, state: "completed" });
  assert.equal(h.recalcOps().length, 1);
  assert.deepEqual(h.windowOf("t1"), table(B1), "a repeated op id moves nothing: an id must be unique per supersede (AR-07)");
});
