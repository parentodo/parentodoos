"use strict";
// The family purge (recursiveDelete, chunked with a deadline), the cascade guard for purged families (S0),
// ensureMemberArchiveCascade (S0b, D3) and the daily purge's re-check marker (D6), against the Firestore emulator.
const test = require("node:test");
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const { getFirestore } = require("firebase-admin/firestore");
const {
  MINUTE, DAY, steppingClock, ts, familyFields, parentMember, childMember, pendingTodo, seedTodos, inventory, uniqueId,
} = require("./account-deletion-fixtures");
const { purgeFamily } = require("../src/family-purge");
const {
  cascadeMemberArchive, cascadeMemberHardDelete, ensureMemberArchiveCascade, archiveCascadeOperationId,
} = require("../src/member-cascade");
const { createLifecycleOperation, permanentlyFailLifecycleOperation } = require("../src/lifecycle-operations-store");
const { operationManifest, targetRows, targetOrdinal } = require("../src/lifecycle-operations");
const { purgeExpiredDeletedFamilies } = require("../src/maintenance");
const { memberUpdatedHandler, memberDeletedHandler } = require("../src/member-triggers");
const { archiveMember, restoreMember } = require("../src/members");
const deletionHooks = require("../src/deletion-hooks");
const { assertEmulatorEnforcesRules } = require("./emulator-rules-probe");
const { unlinkedClient, commitBootstrap, linkedToMissingFamily } = require("./client-bootstrap");

if (!process.env.FIRESTORE_EMULATOR_HOST) {
  throw new Error("Emulator integration prerequisites missing: run scripts/verify/run-functions-emulator-suite.sh.");
}
const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
admin.initializeApp({ projectId: PROJECT_ID });
const db = getFirestore();
const DATABASE = "(default)";
const NOW = new Date("2026-01-05T09:00:00Z");

// The parent Member is created already archived when parentArchivedAt is given, so no update trigger runs.
async function seedFamily({ label, uid = uniqueId("uid"), family = {}, todoCount = 3, parentArchivedAt = null }) {
  const familyId = uniqueId(label);
  const familyRef = db.collection("family").doc(familyId);
  await familyRef.set(familyFields({ createdBy: uid, activeParents: [uid], now: NOW, ...family }));
  await familyRef.collection("members").doc("parent").set(parentMember({ uid, now: NOW, archivedAt: parentArchivedAt }));
  await familyRef.collection("members").doc("child").set(childMember({ now: NOW }));
  await seedTodos(familyRef, todoCount, () => pendingTodo({ subject: "parent", now: NOW }));
  await db.collection("users").doc(uid).set({ uid, family_id: familyId, member_id: "parent", created_at: ts(NOW), updated_at: ts(NOW) });
  return { uid, familyId, familyRef };
}

async function underFamily(familyRef) {
  const self = await familyRef.get();
  return [...(self.exists ? [familyRef.path] : []), ...(await inventory(familyRef)).map((row) => row.path)];
}

function deletedFamily(now = NOW) {
  return { activeParents: [], deletedAt: now, scheduledHardDeleteAt: now };
}

test("purgeFamily deletes every subcollection, the receipts and operation targets, and quarantines the invite short codes", async () => {
  const { uid, familyId, familyRef } = await seedFamily({ label: "purge-all", family: deletedFamily() });
  await familyRef.update({ archived_parent_user_ids: [uid], user_ids: [uid] });
  const code = String(Math.floor(Math.random() * 1e6)).padStart(6, "0") + uniqueId("c");
  await familyRef.collection("invites").doc("invite-token").set({ token: "invite-token", short_code: code, family_id: familyId, created_by: uid, used: false });
  await db.collection("inviteShortCodes").doc(code).set({ family_id: familyId, invite_token: "invite-token" });
  await familyRef.collection("customTodoReceipts").doc("r1").set({ todo_id: "todo-00000" });
  await familyRef.collection("operationReceipts").doc("r2").set({ operation_id: "op" });
  await familyRef.collection("lifecycleOperationTargets").doc("op-1").collection("items").doc("000000000000").set({ targetId: "todo:x" });
  await familyRef.collection("operations").doc("op").set({ actor_uid: uid, state: "completed" });

  const result = await purgeFamily(db, familyRef, NOW);

  assert.equal(result.state, "purged");
  assert.deepEqual(await underFamily(familyRef), [], "nothing is left under the family path");
  const codeDoc = (await db.collection("inviteShortCodes").doc(code).get()).data();
  assert.equal(codeDoc?.reusable_after?.toDate().getTime(), NOW.getTime() + 30 * DAY, "the invite short code stays taken for 30 days (#140)");
  const user = (await db.collection("users").doc(uid).get()).data();
  assert.equal(user.family_id, null, "the user's family link is cleared");
});

test("purgeFamily refuses a family that still has an active parent", async () => {
  const { familyRef } = await seedFamily({ label: "purge-active" });
  const result = await purgeFamily(db, familyRef, NOW);
  assert.equal(result.state, "notEligible");
  assert.equal((await familyRef.get()).exists, true);
});

test("purgeFamily stops at the deadline between chunks and a later run finishes it", async () => {
  const { familyRef } = await seedFamily({ label: "purge-deadline", family: deletedFamily(), todoCount: 2000 });
  const clock = steppingClock(NOW, 1000);
  const partial = await purgeFamily(db, familyRef, NOW, { deadline: new Date(NOW.getTime() + 2500), clock });
  assert.equal(partial.state, "deadline");
  assert.ok(partial.deletedCount > 0 && partial.deletedCount < 2000, `deleted ${partial.deletedCount} of 2000 before the deadline`);
  assert.equal((await familyRef.get()).exists, true, "the family document waits for the last chunk");

  const finished = await purgeFamily(db, familyRef, NOW);
  assert.equal(finished.state, "purged");
  assert.deepEqual(await underFamily(familyRef), []);
});

function memberEvent(familyId, memberId, before, after) {
  return {
    id: uniqueId("event"),
    params: { familyId, memberId },
    data: { before: { data: () => before }, after: { data: () => after } },
  };
}

test("S0: the member cascade handlers write nothing under a purged family", async () => {
  const { uid, familyId, familyRef } = await seedFamily({ label: "s0-handlers", family: deletedFamily() });
  const member = parentMember({ uid, now: NOW });
  assert.equal((await purgeFamily(db, familyRef, NOW)).state, "purged");

  await memberUpdatedHandler(DATABASE)(memberEvent(familyId, "parent", member, { ...member, archived_at: ts(NOW) }));
  await memberUpdatedHandler(DATABASE)(memberEvent(familyId, "parent", member, { ...member, deleted_at: ts(NOW) }));
  await memberDeletedHandler(DATABASE)(memberEvent(familyId, "child", childMember({ now: NOW }), undefined));

  assert.deepEqual(await underFamily(familyRef), [], "no orphan document under the purged family");
});

test("S0: both cascades skip a family due for purge and still run during the 30-day wait", async () => {
  const due = await seedFamily({ label: "s0-due", family: deletedFamily() });
  const archive = await cascadeMemberArchive(DATABASE, due.familyId, "parent", NOW);
  const hardDelete = await cascadeMemberHardDelete(DATABASE, due.familyId, "parent", NOW);
  assert.equal(archive.state, "skipped");
  assert.equal(hardDelete.state, "skipped");
  assert.equal((await due.familyRef.collection("lifecycleOperations").get()).size, 0, "no operation under a family due for purge");

  const waiting = await seedFamily({ label: "s0-wait", family: { activeParents: [], deletedAt: NOW, scheduledHardDeleteAt: new Date(NOW.getTime() + 30 * DAY) } });
  const waitArchive = await cascadeMemberArchive(DATABASE, waiting.familyId, "parent", NOW);
  assert.equal(waitArchive.state, "completed");
  const statuses = (await waiting.familyRef.collection("todos").get()).docs.map((doc) => doc.data().status);
  assert.deepEqual([...new Set(statuses)], ["archived"], "the 30-day wait keeps today's archive cascade");
});

async function archivedParentFamily(label, todoCount = 3) {
  return seedFamily({ label, todoCount, parentArchivedAt: NOW });
}

async function todoStatuses(familyRef) {
  return [...new Set((await familyRef.collection("todos").get()).docs.map((doc) => doc.data().status))].sort();
}

test("S0b: ensureMemberArchiveCascade archives the Todos when the archive trigger never ran", async () => {
  const { familyId, familyRef } = await archivedParentFamily("s0b-none");
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "completed");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

test("S0b: ensureMemberArchiveCascade is a no-op after the cascade completed", async () => {
  const { familyId, familyRef } = await archivedParentFamily("s0b-done");
  const first = await cascadeMemberArchive(DATABASE, familyId, "parent", NOW, false, { epoch: NOW.getTime() });
  assert.equal(first.state, "completed");
  await familyRef.collection("todos").doc("late").set(pendingTodo({ subject: "parent", now: NOW }));
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "completed");
  assert.equal(result.operationId, first.operationId, "the completed operation is reused, no operation_identity_mismatch");
  assert.equal((await familyRef.collection("todos").doc("late").get()).data().status, "pending", "no second cascade ran");
});

test("S0b: ensureMemberArchiveCascade resumes an operation killed mid-chunk", async () => {
  const { familyId, familyRef } = await archivedParentFamily("s0b-killed", 400);
  deletionHooks.set({ afterStep(name) { if (name === "archiveCascadeChunk") throw new Error("killed"); } });
  await assert.rejects(ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW), /killed/);
  deletionHooks.set({});
  assert.deepEqual(await todoStatuses(familyRef), ["archived", "pending"], "the kill left part of the Todos pending");

  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "completed");
  assert.equal(result.operationId, archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 0), "the same operation resumed");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

// The target row set an operation reads, wherever its creator wrote it.
async function operationTargets(familyRef, operationId) {
  const operation = (await familyRef.collection("lifecycleOperations").doc(operationId).get()).data();
  return familyRef.collection("lifecycleOperationTargets").doc(operation.target_rows_id);
}

// N2: a purge that lands between createLifecycleOperation's target write and its operation create leaves an
// operation whose targets are gone. Each chunk then read no targets and moved no cursor, so the trigger ran
// until the emulator killed it after 60 s and step 1b never returned (train A gate, row 4).
test("N2: an archive operation whose targets are gone fails permanently, and its successor archives the Todos", async () => {
  const { familyId, familyRef } = await archivedParentFamily("n2-targets-gone");
  const epoch = NOW.getTime();
  const todoIds = (await familyRef.collection("todos").get()).docs.map((doc) => `todo:${doc.id}`);
  const stranded = await createLifecycleOperation(DATABASE, familyId, "member-archive-cascade", todoIds, {}, NOW,
    { subject: archiveCascadeOperationId.subject("parent", epoch) });
  await db.recursiveDelete(await operationTargets(familyRef, stranded.operationId));
  let chunks = 0;
  deletionHooks.set({
    afterStep(name, context) {
      if (name !== "archiveCascadeChunk" || context.operationId !== stranded.operationId) return;
      chunks += 1;
      if (chunks >= 20) throw new Error(`stall: ${chunks} chunks of ${stranded.operationId} moved no cursor`);
    },
  });
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal((await familyRef.collection("lifecycleOperations").doc(stranded.operationId).get()).data().state, "failedPermanent");
  assert.deepEqual(result, { operationId: archiveCascadeOperationId(familyId, "parent", epoch, 1), state: "completed" });
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

// N2, partial: a purge can take some of an operation's targets, not all. A chunk that finds fewer targets than
// it asked for must fail the operation too, or it archives the ones it found and the rest stay pending.
test("N2: an archive operation missing one of its three targets fails permanently, and its successor archives all three Todos", async () => {
  const { familyId, familyRef } = await archivedParentFamily("n2-one-target-gone", 3);
  const epoch = NOW.getTime();
  const todoIds = (await familyRef.collection("todos").get()).docs.map((doc) => `todo:${doc.id}`);
  assert.equal(todoIds.length, 3);
  const stranded = await createLifecycleOperation(DATABASE, familyId, "member-archive-cascade", todoIds, {}, NOW,
    { subject: archiveCascadeOperationId.subject("parent", epoch) });
  const items = (await operationTargets(familyRef, stranded.operationId)).collection("items");
  await items.doc(targetOrdinal(0)).delete();
  assert.equal((await items.get()).size, 2, "two of the three targets remain");
  let chunks = 0;
  deletionHooks.set({
    afterStep(name, context) {
      if (name !== "archiveCascadeChunk" || context.operationId !== stranded.operationId) return;
      chunks += 1;
      if (chunks >= 20) throw new Error(`stall: ${chunks} chunks of ${stranded.operationId} moved no cursor`);
    },
  });
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  deletionHooks.set({});
  const operation = (await familyRef.collection("lifecycleOperations").doc(stranded.operationId).get()).data();
  assert.equal(operation.state, "failedPermanent");
  assert.equal(operation.failure.reason, "targets_missing");
  assert.deepEqual(result, { operationId: archiveCascadeOperationId(familyId, "parent", epoch, 1), state: "completed" });
  const statuses = (await familyRef.collection("todos").get()).docs.map((doc) => doc.data().status);
  assert.deepEqual(statuses, ["archived", "archived", "archived"]);
});

test("D3: a parent restored and archived again gets a new epoch operation", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-epoch");
  const earlier = new Date(NOW.getTime() - 10 * DAY);
  const old = await cascadeMemberArchive(DATABASE, familyId, "parent", earlier, false, { epoch: earlier.getTime() });
  assert.equal(old.state, "completed", "the leave-time archive completed under the earlier epoch");
  await familyRef.collection("todos").doc("after-restore").set(pendingTodo({ subject: "parent", now: NOW }));

  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.notEqual(result.operationId, old.operationId);
  assert.equal(result.operationId, archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 0));
  assert.equal((await familyRef.collection("todos").doc("after-restore").get()).data().status, "archived");
});

function archiveEvent(uid, familyId) {
  const member = parentMember({ uid, now: NOW });
  return memberEvent(familyId, "parent", member, { ...member, archived_at: ts(NOW), archived_by: uid });
}

test("D3: the archive trigger that runs after step 1b archived the Todos drives step 1b's operation", async () => {
  const { uid, familyId, familyRef } = await archivedParentFamily("d3-trigger-late");
  const stepOneB = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(stepOneB.state, "completed");

  const { cascade } = await memberUpdatedHandler(DATABASE)(archiveEvent(uid, familyId));
  assert.equal(cascade.operationId, stepOneB.operationId, "the trigger acts on the operation step 1b created");
  assert.equal(cascade.state, "completed");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

test("D3: a second delivery of the archive trigger finishes the operation the first delivery left mid-chunk", async () => {
  const { uid, familyId, familyRef } = await archivedParentFamily("d3-trigger-redelivered", 400);
  const event = archiveEvent(uid, familyId);
  deletionHooks.set({ afterStep(name) { if (name === "archiveCascadeChunk") throw new Error("killed"); } });
  await assert.rejects(memberUpdatedHandler(DATABASE)(event), /killed/);
  deletionHooks.set({});
  assert.deepEqual(await todoStatuses(familyRef), ["archived", "pending"], "the kill left part of the Todos pending");

  const { cascade } = await memberUpdatedHandler(DATABASE)(event);
  assert.equal(cascade.operationId, archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 0));
  assert.equal(cascade.state, "completed");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

test("D3: an archive operation id held by another operation type still fails with operation_identity_mismatch", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-foreign-id");
  const operationId = archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 0);
  await familyRef.collection("lifecycleOperations").doc(operationId)
    .set({ operationId, type: "member-cascade", state: "completed", targetCount: 1, manifestDigest: "foreign", payloadHash: null });
  await assert.rejects(cascadeMemberArchive(DATABASE, familyId, "parent", NOW, false, { epoch: NOW.getTime() }), /operation_identity_mismatch/);
  assert.deepEqual(await todoStatuses(familyRef), ["pending"], "nothing ran under the foreign operation");
});

test("an operation created before target_rows_id existed still reads its rows under the operation id", async () => {
  const { familyId, familyRef } = await archivedParentFamily("legacy-rows");
  const operationId = archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 0);
  const targets = (await familyRef.collection("todos").get()).docs.map((doc) => `todo:${doc.id}`);
  const items = familyRef.collection("lifecycleOperationTargets").doc(operationId).collection("items");
  for (const row of targetRows({ operationId, targets })) await items.doc(targetOrdinal(row.ordinal)).set(row);
  await familyRef.collection("lifecycleOperations").doc(operationId)
    .set({ ...operationManifest({ operationId, type: "member-archive-cascade", targets, createdAt: NOW }), state: "prepared" });

  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.operationId, operationId);
  assert.equal(result.state, "completed");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

test("D3: an archive cascade without an epoch still fails on a completed operation for other Todos", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-no-epoch");
  assert.equal((await cascadeMemberArchive(DATABASE, familyId, "parent", NOW)).state, "completed");
  await familyRef.collection("todos").doc("after-restore").set(pendingTodo({ subject: "parent", now: NOW }));
  await assert.rejects(cascadeMemberArchive(DATABASE, familyId, "parent", NOW), /operation_identity_mismatch/);
});

// Two creators of one archive operation: A read 3 pending Todos, B read 2 after one was completed.
async function racingCreators(label) {
  const { familyId, familyRef } = await archivedParentFamily(label);
  const ids = (await familyRef.collection("todos").get()).docs.map((doc) => doc.id).sort();
  await familyRef.collection("todos").doc(ids[0]).update({ status: "done" });
  const subject = archiveCascadeOperationId.subject("parent", NOW.getTime());
  const create = (targetIds) => createLifecycleOperation(DATABASE, familyId, "member-archive-cascade", targetIds, {}, NOW, { subject });
  return { familyId, familyRef, ids, createA: () => create(ids.map((id) => `todo:${id}`)), createB: () => create(ids.slice(1).map((id) => `todo:${id}`)) };
}

function gate() {
  let open;
  const opened = new Promise((resolve) => { open = resolve; });
  return { open, opened };
}

async function assertBothPendingArchived(familyId, familyRef, ids) {
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "completed");
  const statuses = Object.fromEntries((await familyRef.collection("todos").get()).docs.map((doc) => [doc.id, doc.data().status]));
  assert.deepEqual([statuses[ids[1]], statuses[ids[2]]], ["archived", "archived"], "every Todo pending at both reads is archived");
}

test("D3: rows a losing creator writes after the winner's operation commit do not change the winner's targets", async () => {
  const { familyId, familyRef, ids, createA, createB } = await racingCreators("d3-rows-after-commit");
  const aChecked = gate(); const bCommitted = gate();
  deletionHooks.set({ async afterStep(name, context) {
    if (name === "lifecycleOperationChecked" && context.targetCount === 3) { aChecked.open(); await bCommitted.opened; }
  } });
  try {
    const a = createA();
    await aChecked.opened;
    await createB();
    bCommitted.open();
    await assert.rejects(a, /operation_identity_mismatch/);
  } finally {
    bCommitted.open();
    deletionHooks.set({});
  }
  await assertBothPendingArchived(familyId, familyRef, ids);
});

test("D3: rows a losing creator writes between the winner's rows and its commit do not change the winner's targets", async () => {
  const { familyId, familyRef, ids, createA, createB } = await racingCreators("d3-rows-before-commit");
  const bRows = gate(); const aRows = gate(); const bCommitted = gate();
  deletionHooks.set({ async afterStep(name, context) {
    if (name !== "lifecycleTargetsWritten") return;
    if (context.targetCount === 2) { bRows.open(); await aRows.opened; }
    if (context.targetCount === 3) { aRows.open(); await bCommitted.opened; }
  } });
  try {
    const b = createB();
    await bRows.opened;
    const a = createA();
    await b;
    bCommitted.open();
    await assert.rejects(a, /operation_identity_mismatch/);
  } finally {
    aRows.open();
    bCommitted.open();
    deletionHooks.set({});
  }
  await assertBothPendingArchived(familyId, familyRef, ids);
});

async function failedOperation(familyId, retry) {
  const operationId = archiveCascadeOperationId(familyId, "parent", NOW.getTime(), retry);
  const created = await createLifecycleOperation(DATABASE, familyId, "member-archive-cascade", [], {}, NOW,
    { subject: archiveCascadeOperationId.subject("parent", NOW.getTime(), retry) });
  assert.equal(created.operationId, operationId);
  await permanentlyFailLifecycleOperation(DATABASE, familyId, operationId, new Error("marker_mismatch"), NOW);
}

test("D3: a failedPermanent archive operation leads to a successor, not to done", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-successor");
  await failedOperation(familyId, 0);
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  const successorId = archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 1);
  assert.equal(result.operationId, successorId);
  assert.equal(result.state, "completed");
  const successor = (await familyRef.collection("lifecycleOperations").doc(successorId).get()).data();
  assert.equal(successor.last_error_code, "archive_cascade_retry");
  assert.deepEqual(await todoStatuses(familyRef), ["archived"]);
});

test("V3-3: after three failed successors no fourth is created and the Todos stay as they are", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-cap");
  for (const retry of [0, 1, 2, 3]) await failedOperation(familyId, retry);
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "stuck");
  const fourth = archiveCascadeOperationId(familyId, "parent", NOW.getTime(), 4);
  assert.equal((await familyRef.collection("lifecycleOperations").doc(fourth).get()).exists, false);
  assert.deepEqual(await todoStatuses(familyRef), ["pending"]);
});

test("D3: ensureMemberArchiveCascade writes nothing under a family due for purge", async () => {
  const { familyId, familyRef } = await archivedParentFamily("d3-guard");
  await familyRef.update({ active_parent_user_ids: [], deleted_at: ts(NOW), scheduled_hard_delete_at: ts(NOW) });
  const result = await ensureMemberArchiveCascade(DATABASE, familyId, "parent", NOW);
  assert.equal(result.state, "skipped");
  assert.equal((await familyRef.collection("lifecycleOperations").get()).size, 0);
  assert.deepEqual(await todoStatuses(familyRef), ["pending"]);
});

test("S3: the daily purge purges a family that carries a pre-change family-purge operation", async () => {
  const { familyId, familyRef } = await seedFamily({ label: "s3-deploy", family: deletedFamily(new Date(NOW.getTime() - 31 * DAY)) });
  await createLifecycleOperation(DATABASE, familyId, "family-purge", ["family/x/members"], {}, NOW, { subject: familyId });
  const result = await purgeExpiredDeletedFamilies(DATABASE, NOW, 500);
  const row = result.results.find((entry) => entry.familyId === familyId);
  assert.equal(row?.ok, true, JSON.stringify(row));
  assert.deepEqual(await underFamily(familyRef), []);
  const marker = (await db.collection("purgedFamilies").doc(familyId).get()).data();
  assert.equal(marker.recheck_after.toDate().toISOString(), new Date(NOW.getTime() + DAY).toISOString());
});

test("D6: the daily purge's re-check removes a write that landed after the purge", async () => {
  const { familyId, familyRef } = await seedFamily({ label: "d6-recheck", family: deletedFamily(new Date(NOW.getTime() - 31 * DAY)) });
  await purgeExpiredDeletedFamilies(DATABASE, NOW, 500);
  await familyRef.collection("lifecycleMarkers").doc("stray").set({ status: "complete" });

  await purgeExpiredDeletedFamilies(DATABASE, new Date(NOW.getTime() + 2 * MINUTE), 500);
  assert.equal((await familyRef.collection("lifecycleMarkers").doc("stray").get()).exists, true, "the marker is not due yet");

  await purgeExpiredDeletedFamilies(DATABASE, new Date(NOW.getTime() + DAY), 500);
  assert.deepEqual(await underFamily(familyRef), []);
  const tombstone = await db.collection("purgedFamilies").doc(familyId).get();
  assert.equal(tombstone.exists, true, "the tombstone stays after the re-check");
  assert.equal(tombstone.data().recheck_after, undefined, "and leaves the re-check queue");
});

test("family ID reuse: the daily purge's ID stays refused before and after its re-check, which keeps the tombstone", async () => {
  await assertEmulatorEnforcesRules({ firestoreHost: process.env.FIRESTORE_EMULATOR_HOST, projectId: PROJECT_ID, databaseId: DATABASE });
  const { recheckPurgedFamilies } = require("../src/family-purge");
  const auth = admin.auth();
  const { familyId, familyRef } = await seedFamily({ label: "reuse-daily", family: deletedFamily() });
  const [former, control] = [await unlinkedClient(auth, db, "reuse-daily-former"), await unlinkedClient(auth, db, "reuse-daily-control")];
  assert.equal((await purgeFamily(db, familyRef, NOW, { markRecheck: true })).state, "purged");

  const fresh = await commitBootstrap(db, control, uniqueId("reuse-daily-fresh"));
  assert.equal(fresh.status, 200, `control: the same batch at a fresh ID is allowed: ${fresh.body}`);
  const before = await commitBootstrap(db, former, familyId);
  await recheckPurgedFamilies(db, new Date(NOW.getTime() + DAY));
  assert.deepEqual(await linkedToMissingFamily(db, [former.uid, control.uid]), [], "no users doc links to a missing family");
  assert.equal(before.status, 403, `the create before the re-check is refused: ${before.body}`);

  assert.equal((await db.collection("purgedFamilies").doc(familyId).get()).exists, true, "the re-check keeps the tombstone");
  const due = await db.collection("purgedFamilies").where("recheck_after", "<=", new Date(NOW.getTime() + 2 * DAY)).get();
  assert.equal(due.docs.some((doc) => doc.id === familyId), false, "the next day's re-check does not return it");
  const after = await commitBootstrap(db, former, familyId);
  assert.equal(after.status, 403, `the create after the re-check is refused: ${after.body}`);
  assert.equal((await familyRef.get()).exists, false);
});


test("D6 order (r1 B2): a daily purge that fails at its marker write leaves no purged family without a marker", async () => {
  const { DocumentReference } = require("firebase-admin/firestore");
  const { familyId, familyRef } = await seedFamily({ label: "d6-order", family: deletedFamily(new Date(NOW.getTime() - 31 * DAY)) });
  const set = DocumentReference.prototype.set;
  let failed = false;
  DocumentReference.prototype.set = function (...args) {
    if (!failed && this.path === "purgedFamilies/" + familyId) {
      failed = true;
      return Promise.reject(Object.assign(new Error("unavailable"), { code: 14 }));
    }
    return set.apply(this, args);
  };
  try {
    await purgeExpiredDeletedFamilies(DATABASE, NOW, 500);
  } finally {
    DocumentReference.prototype.set = set;
  }
  assert.equal(failed, true, "the marker write failed once");
  await purgeExpiredDeletedFamilies(DATABASE, new Date(NOW.getTime() + MINUTE), 500);
  assert.deepEqual(await underFamily(familyRef), [], "the family is purged by the next run");
  assert.equal((await db.collection("purgedFamilies").doc(familyId).get()).exists, true, "and it carries its re-check marker");
});

test("r2 B3: a purge that dies after its marker is not swept by the re-check; the next daily purge finishes it", async () => {
  const { DocumentReference, WriteBatch } = require("firebase-admin/firestore");
  const { recheckPurgedFamilies } = require("../src/family-purge");
  const { uid, familyId, familyRef } = await seedFamily({ label: "b3-recheck", family: deletedFamily(new Date(NOW.getTime() - 31 * DAY)) });
  await familyRef.update({ archived_parent_user_ids: [uid], user_ids: [uid] });
  const set = DocumentReference.prototype.set;
  const commit = WriteBatch.prototype.commit;
  let marked = false;
  let died = false;
  DocumentReference.prototype.set = async function (...args) {
    const result = await set.apply(this, args);
    if (this.path === "purgedFamilies/" + familyId) marked = true;
    return result;
  };
  WriteBatch.prototype.commit = function (...args) {
    if (marked && !died) {
      died = true;
      return Promise.reject(Object.assign(new Error("unavailable"), { code: 14 }));
    }
    return commit.apply(this, args);
  };
  try {
    await purgeExpiredDeletedFamilies(DATABASE, NOW, 500);
  } finally {
    DocumentReference.prototype.set = set;
    WriteBatch.prototype.commit = commit;
  }
  assert.equal(died, true, "the purge died at its first batch after the marker");
  // The next day's run reaches its re-checks without re-marking this family (its re-mark failed too).
  await recheckPurgedFamilies(db, new Date(NOW.getTime() + DAY));
  assert.equal((await familyRef.get()).exists, true, "the re-check leaves a family whose purge did not finish");
  assert.equal((await db.collection("users").doc(uid).get()).data().family_id, familyId, "and its user link");
  assert.equal((await db.collection("purgedFamilies").doc(familyId).get()).exists, true, "and keeps the marker");

  await purgeExpiredDeletedFamilies(DATABASE, new Date(NOW.getTime() + DAY + MINUTE), 500);
  assert.deepEqual(await underFamily(familyRef), [], "the next daily purge finishes the family");
});

async function childTodoFamily(label, todoCount) {
  const { uid, familyId, familyRef } = await seedFamily({ label, todoCount: 0 });
  const ids = [];
  for (let index = 0; index < todoCount; index += 1) ids.push(await addChildTodo(familyRef, index));
  return { uid, familyId, familyRef, ids, memberRef: familyRef.collection("members").doc("child") };
}

async function addChildTodo(familyRef, index) {
  const id = `child-todo-${index}`;
  await familyRef.collection("todos").doc(id).set(pendingTodo({ subject: "child", now: NOW }));
  return id;
}

async function archiveChild({ uid, familyId }, at) {
  const archived = await archiveMember(DATABASE, uid, familyId, "parent", "child", "test", at);
  await cascadeMemberArchive(DATABASE, familyId, "child", at, false, { epoch: at.getTime() });
  return archived;
}

const restoreChild = ({ uid, familyId }, expectedRevision, at) => restoreMember(DATABASE, uid, familyId, "parent", "child", true, expectedRevision, at);

async function childStatuses(familyRef, ids) {
  return Promise.all(ids.map(async (id) => (await familyRef.collection("todos").doc(id).get()).data().status));
}

const minutes = (count) => new Date(NOW.getTime() + count * MINUTE);

test("#123: a second archive then restore of one Member restores the Member and the Todos the second archive took", async () => {
  const family = await childTodoFamily("restore-twice", 2);
  const first = await archiveChild(family, minutes(1));
  assert.equal((await restoreChild(family, first.revision, minutes(2))).state, "completed");
  assert.deepEqual(await childStatuses(family.familyRef, family.ids), ["pending", "pending"], "the first restore brings the Todos back");
  const ids = [...family.ids, await addChildTodo(family.familyRef, 2)];

  const second = await archiveChild(family, minutes(3));
  assert.deepEqual(await childStatuses(family.familyRef, ids), ["archived", "archived", "archived"], "the second archive takes all three Todos");
  const restored = await restoreChild(family, second.revision, minutes(4));
  assert.equal(restored.replayed, false, "the second restore is a new restore, not a replay of the first");
  assert.equal(restored.state, "completed");
  assert.deepEqual(restored.restoredTodoIds, [...ids].sort());
  const member = (await family.memberRef.get()).data();
  assert.equal(member.archived_at, null, "the Member is restored");
  assert.equal(member.revision, second.revision + 1);
  assert.deepEqual(await childStatuses(family.familyRef, ids), ["pending", "pending", "pending"], "the second restore brings every Todo back");
});

test("#123: a retry of a completed restore, sent later, replays it and leaves the Member restored", async () => {
  const family = await childTodoFamily("restore-retry", 2);
  const archived = await archiveChild(family, minutes(1));
  const restored = await restoreChild(family, archived.revision, minutes(2));
  assert.equal(restored.replayed, false);
  const retry = await restoreChild(family, archived.revision, minutes(30));
  assert.equal(retry.replayed, true, "the retry is a replay");
  assert.equal(retry.state, "completed");
  assert.equal(retry.operationId, restored.operationId, "the retry names the operation the restore ran");
  assert.equal(retry.revision, restored.revision, "the retry reports the revision the restore wrote");
  assert.equal((await family.memberRef.get()).data().revision, archived.revision + 1, "the retry writes no new revision");
  assert.deepEqual(await childStatuses(family.familyRef, family.ids), ["pending", "pending"]);
});

test("#123: a late retry of the first restore after the second archive replays and leaves the Member archived", async () => {
  const family = await childTodoFamily("restore-late-retry", 2);
  const first = await archiveChild(family, minutes(1));
  const restored = await restoreChild(family, first.revision, minutes(2));
  const second = await archiveChild(family, minutes(3));
  const late = await restoreChild(family, first.revision, minutes(4));
  assert.equal(late.replayed, true, "the late retry replays the first restore");
  assert.equal(late.operationId, restored.operationId);
  const member = (await family.memberRef.get()).data();
  assert.notEqual(member.archived_at, null, "the late retry does not undo the second archive");
  assert.equal(member.revision, second.revision);
  assert.deepEqual(await childStatuses(family.familyRef, family.ids), ["archived", "archived"]);
});

test("#123: a restore sent with the revision before the archive and retries naming either revision share one operation", async () => {
  const family = await childTodoFamily("restore-revision-tolerance", 1);
  const archived = await archiveChild(family, minutes(1));
  const restored = await restoreChild(family, archived.revision - 1, minutes(2));
  assert.equal(restored.replayed, false);
  assert.equal(restored.state, "completed");
  for (const [expected, at] of [[archived.revision - 1, 3], [archived.revision, 4]]) {
    const retry = await restoreChild(family, expected, minutes(at));
    assert.equal(retry.replayed, true, `a retry naming revision ${expected} replays the restore`);
    assert.equal(retry.operationId, restored.operationId);
  }
});

test("#123: a restore of the second archive that names the revision before it is a new restore, not a replay of the first", async () => {
  const family = await childTodoFamily("restore-second-stale-by-one", 2);
  const first = await archiveChild(family, minutes(1));
  const restored = await restoreChild(family, first.revision, minutes(2));
  const second = await archiveChild(family, minutes(3));
  const again = await restoreChild(family, second.revision - 1, minutes(4));
  assert.equal(again.replayed, false, "the revision before the second archive does not replay the first restore");
  assert.notEqual(again.operationId, restored.operationId);
  assert.equal((await family.memberRef.get()).data().archived_at, null, "the Member is restored");
  assert.deepEqual(await childStatuses(family.familyRef, family.ids), ["pending", "pending"]);
});

test("#123: a retry of a restore cut off after its operation was prepared resumes that operation and restores the Member", async () => {
  const family = await childTodoFamily("restore-cut-off", 2);
  const archived = await archiveChild(family, minutes(1));
  const prepared = await createLifecycleOperation(DATABASE, family.familyId, "member-restore", family.ids.map((id) => `todo:${id}`), {}, minutes(2), { subject: `child:archived-revision:${archived.revision}`, revision: archived.revision });
  const retry = await restoreChild(family, archived.revision - 1, minutes(3));
  assert.equal(retry.replayed, false, "a prepared operation is not a replay");
  assert.equal(retry.operationId, prepared.operationId, "the retry resumes the cut-off operation");
  assert.equal((await family.familyRef.collection("lifecycleOperations").doc(prepared.operationId).get()).data().state, "completed");
  assert.equal((await family.memberRef.get()).data().archived_at, null, "the Member is restored");
  assert.deepEqual(await childStatuses(family.familyRef, family.ids), ["pending", "pending"]);
});
