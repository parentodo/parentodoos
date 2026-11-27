"use strict";
// Replays seed traces of the AccountDeletion model (.agents/skills/formal-account-deletion/AccountDeletion.tla)
// through the real callable body, runner, sweeper, cascades and lifecycle store on the emulators. After every
// step the deletionHooks.afterStep seam reaches, a projection of the Firestore and Auth state is compared with
// the model's state. The seeds are written by hand from the model's actions; they are not TLC output
// (reach-*.cfg in the skill folder let TLC confirm their states).
const test = require("node:test");
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const { getFirestore } = require("firebase-admin/firestore");
const { MINUTE, DAY, manualClock, ts, familyFields, parentMember, childMember, pendingTodo, inventory, uniqueId } = require("./account-deletion-fixtures");
const { requestAccountDeletion, sweepAccountDeletions } = require("../src/account-deletion");
const { acceptJoinFamily, consumeInviteLookupQuota, createFamilyInvite } = require("../src/invites");
const { archiveMember } = require("../src/members");
const { cascadeMemberArchive } = require("../src/member-cascade");
const { createLifecycleOperation } = require("../src/lifecycle-operations-store");
const deletionHooks = require("../src/deletion-hooks");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
for (const name of ["FIRESTORE_EMULATOR_HOST", "FIREBASE_AUTH_EMULATOR_HOST"]) {
  if (!process.env[name]) throw new Error("Emulator integration prerequisites missing: " + name + ". Run scripts/verify/run-functions-emulator-suite.sh.");
}
admin.initializeApp({ projectId: PROJECT_ID });
const db = getFirestore();
// The prod record lives in its own emulator database here: sweepAccountDeletions reads every due record, and
// account-deletion.integration.test.js sweeps the "(default)" one from another process at the same time.
const recordDb = getFirestore("replay-records");
const replayDbFor = (databaseId) => (databaseId === "parentodo-prod" ? recordDb : db);
const auth = admin.auth();
const NOW = new Date("2026-01-05T09:00:00Z");
const DATABASE = "(default)";
const LEASE_MS = 10 * MINUTE;
// Hook names with no model action: step 4 writes nothing, a cascade chunk is inside StepCascadeWrite, and step 5's
// seam after purgeFamily (a kill point for the family ID reuse test) is inside StepPurge.
const UNMODELLED_HOOKS = new Set(["sharedContent", "archiveCascadeChunk", "purgeLastParentFamilies:purged"]);
const ALL_REFS = "op,archivedBy,invite";

// The model's WaitCoversCascades: real Member triggers run in the Functions emulator, and the model assumes
// they have finished writing when final_pass_after arrives. The manual clock jumps there at once, so the
// replay gives them this much real time first.
const settleTriggers = () => new Promise((resolve) => setTimeout(resolve, 2500));

// One family f1 whose active parents are the given roles ("a", "b"); a is the creator, so its Member id is its uid.
// Each parent gets what the model's Init gives it: a Member, pending Todos, and one document of each kind that
// names its uid (an operation, an invite, a child Member it archived).
async function seed(roles) {
  const uids = {};
  for (const role of roles) uids[role] = (await auth.createUser({ email: uniqueId("replay-" + role) + "@parentodo.test", password: "test1234" })).uid;
  const familyRef = db.collection("family").doc(uniqueId("replay"));
  const parents = roles.map((role) => uids[role]);
  await familyRef.set(familyFields({ createdBy: uids.a, activeParents: parents, now: NOW }));
  const members = {};
  for (const role of roles) {
    const uid = uids[role];
    const memberId = role === "a" ? uid : uniqueId("member");
    members[role] = memberId;
    const code = uniqueId("code");
    const batch = db.batch();
    batch.set(familyRef.collection("members").doc(memberId), parentMember({ uid, now: NOW }));
    for (const index of [0, 1]) batch.set(familyRef.collection("todos").doc(memberId + "-todo-" + index), pendingTodo({ subject: memberId, now: NOW }));
    batch.set(familyRef.collection("operations").doc("op-" + memberId), { actor_uid: uid, state: "completed", updated_at: ts(NOW) });
    batch.set(familyRef.collection("invites").doc("invite-" + memberId), {
      token: "invite-" + memberId, family_id: familyRef.id, created_by: uid, short_code: code, used: false, used_by: null,
      expires_at: ts(new Date(NOW.getTime() + 7 * DAY)), created_at: ts(NOW),
    });
    batch.set(db.collection("inviteShortCodes").doc(code), { family_id: familyRef.id, invite_token: "invite-" + memberId, created_at: ts(NOW) });
    batch.set(familyRef.collection("members").doc("archived-by-" + role), { ...childMember({ now: NOW }), archived_at: ts(NOW), archived_by: uid });
    batch.set(db.collection("users").doc(uid), { uid, family_id: familyRef.id, member_id: memberId, created_at: ts(NOW), updated_at: ts(NOW) });
    await batch.commit();
  }
  await familyRef.collection("members").doc("child").set(childMember({ now: NOW }));
  await familyRef.collection("todos").doc("child-todo").set(pendingTodo({ subject: "child", now: NOW }));
  return { familyRef, uids, members, roles, roleOf: Object.fromEntries(roles.map((role) => [uids[role], role])) };
}

// The model state of the world: fam, residue, and per role the Member / its Todos / the refs, the users
// document and Auth user, the fence, and the record (state against the clock, final_pass_after against the clock).
async function project(world, clock) {
  const { familyRef, uids, members, roles, roleOf } = world;
  const now = clock.read().getTime();
  const family = await familyRef.get();
  const state = {};
  if (family.exists) {
    const data = family.data();
    const names = (list) => list.map((uid) => roleOf[uid] || "?").sort().join("");
    const scheduled = data.scheduled_hard_delete_at?.toDate().getTime() ?? null;
    state.fam = [
      "A:" + names(data.active_parent_user_ids), "R:" + names(data.archived_parent_user_ids),
      data.deleted_at ? "deleted" : "live", scheduled != null && scheduled <= now ? "due" : "notdue",
      "by:" + (data.created_by == null ? "none" : roleOf[data.created_by] || "?"),
    ].join("/");
  } else {
    state.fam = "gone";
  }
  state.residue = !family.exists && (await inventory(familyRef)).length > 0;
  for (const role of roles) {
    const uid = uids[role];
    const member = (await familyRef.collection("members").doc(members[role]).get()).data();
    const mem = !member ? "none" : member.deletion_reason === "accountDeleted" ? "anon"
      : member.user_id !== uid ? "?" : member.archived_at ? "left" : "linked";
    const statuses = [...new Set((await familyRef.collection("todos").where("subject_member_id", "==", members[role]).get()).docs.map((doc) => doc.data().status))];
    const todo = statuses.length === 0 ? "none" : statuses.length === 1 ? statuses[0] : "mixed";
    const count = async (collection, field) => (await familyRef.collection(collection).where(field, "==", uid).get()).size;
    const refs = [
      (await count("operations", "actor_uid")) ? "op" : null,
      (await count("members", "archived_by")) ? "archivedBy" : null,
      (await count("invites", "created_by")) + (await count("invites", "used_by")) ? "invite" : null,
    ].filter(Boolean).join(",");
    state[role] = [mem, todo, refs].join("/");
    const authUser = await auth.getUser(uid).then(() => "auth", () => "noauth");
    state[role + "Docs"] = ((await db.collection("users").doc(uid).get()).exists ? "user" : "nouser") + "/" + authUser;
    const fence = (await db.collection("accountDeletions").doc(uid).get()).data();
    state[role + "Fence"] = !fence ? "none" : (fence.database_done ? "done:" : "open:") + "{"
      + Object.values(fence.families).map((entry) => "f1=" + (entry.purged ? "purged" : entry.case)).join(",") + "}";
    const record = (await recordDb.collection("accountDeletionRequests").doc(uid).get()).data();
    if (!record) {
      state[role + "Rec"] = "none";
    } else {
      const next = record.next_attempt_at.toDate().getTime();
      const finalPassAfter = record.final_pass_after?.toDate().getTime() ?? null;
      const queue = record.completed_at ? "completed" : next <= now ? "due" : next - now === LEASE_MS ? "held"
        : next === finalPassAfter ? "waiting" : "backoff";
      state[role + "Rec"] = queue + "/" + (finalPassAfter == null ? "null" : finalPassAfter > now ? "pending" : "elapsed");
    }
  }
  return state;
}

// Runs one seed trace. steps is [[at, model actions, delta]]: at names the checkpoint (a hook as "<role>:<step>", or
// a driver label), delta the fields the model changes there (an array lists the values the model allows, where
// a real trigger may or may not have run). drive performs the trace and calls checkpoint for the driver labels.
async function replay({ roles, steps, drive }) {
  const world = await seed(roles);
  const clock = manualClock(NOW);
  const expected = {};
  const interleave = {};
  let cursor = 0;
  // The runner catches what a hook throws (it counts as a failed step), so the first mismatch is kept and
  // thrown again at the next checkpoint and at the end.
  let mismatch = null;
  const compare = async (at) => {
    const step = steps[cursor];
    assert.ok(step, "the code reached " + at + " after the trace ended");
    const [expectedAt, model, delta] = step;
    assert.equal(at, expectedAt, "step " + cursor + ": the code is at " + at + ", the trace says " + expectedAt + " (" + model + ")");
    Object.assign(expected, delta);
    const actual = await project(world, clock);
    for (const [field, value] of Object.entries(expected)) {
      const allowed = Array.isArray(value) ? value : [value];
      assert.ok(allowed.includes(actual[field]), "step " + cursor + " " + at + " (" + model + "): " + field + " is "
        + JSON.stringify(actual[field]) + ", the model says " + JSON.stringify(value));
    }
    assert.deepEqual(Object.keys(actual).sort(), Object.keys(expected).sort(), "the trace's first step states every field");
    cursor += 1;
  };
  const checkpoint = async (at) => {
    if (mismatch) throw mismatch;
    try {
      await compare(at);
    } catch (error) {
      mismatch = error;
      throw error;
    }
    if (interleave[at]) await interleave[at]();
  };
  deletionHooks.set({
    async afterStep(name, { uid } = {}) {
      const role = world.roleOf[uid];
      if (role && !UNMODELLED_HOOKS.has(name)) await checkpoint(role + ":" + name);
    },
  });
  const deps = (extra = {}) => ({ clock: clock.read, auth, databases: [DATABASE], dbFor: replayDbFor, sleep: async () => {}, ...extra });
  const tools = {
    world, clock, checkpoint, interleave,
    request: (role, extra) => requestAccountDeletion({
      uid: world.uids[role],
      token: { auth_time: Math.floor(clock.read().getTime() / 1000), firebase: { sign_in_provider: "password" } },
      data: { databaseId: DATABASE, appleRevocation: "notApple" },
    }, deps(extra)),
    sweep: () => sweepAccountDeletions(deps()),
    // The first write of cascadeMemberArchive after its S0 guard read, for a cascade that read the guard
    // before the purge. The code has no seam between the two, so the replay calls the store directly.
    lateCascadeWrite: () => createLifecycleOperation(DATABASE, world.familyRef.id, "member-archive-cascade", [], {}, clock.read(), { subject: "child@" + NOW.getTime() }),
  };
  try {
    await checkpoint("seed");
    await drive(tools);
  } catch (error) {
    throw mismatch || error;
  } finally {
    deletionHooks.set({});
  }
  if (mismatch) throw mismatch;
  assert.equal(cursor, steps.length, "the code stopped at step " + cursor + " of " + steps.length + ": " + (steps[cursor] || [])[0]);
}

const parentInit = (role) => ({ [role]: "linked/pending/" + ALL_REFS, [role + "Docs"]: "user/auth", [role + "Fence"]: "none", [role + "Rec"]: "none" });
// Steps 0-6 of a later run that find nothing left to do.
const idleSteps = (role, names) => names.map((name) => [role + ":" + name, "the step replays and writes nothing", {}]);
const BEFORE_PURGE = ["detachFamilies", "archiveCascade", "deleteOperations", "scrubArchivedBy", "deleteInvites"];

test("seed race (reach-race.cfg): two parents delete at once; one is the shared case, the other purges the family", async () => {
  await replay({
    roles: ["a", "b"],
    steps: [
      ["seed", "Init, scenario shared", { fam: "A:ab/R:/live/notdue/by:a", residue: false, ...parentInit("a"), ...parentInit("b") }],
      ["a:enqueueRecord", "Request(a)", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null", aFence: "open:{}" }],
      ["a:detachFamilies", "StepDetach(a): shared", {
        fam: "A:b/R:/live/notdue/by:none", a: ["anon/pending/" + ALL_REFS, "anon/mixed/" + ALL_REFS, "anon/archived/" + ALL_REFS], aFence: "open:{f1=shared}",
      }],
      ["b:enqueueRecord", "Request(b)", { bRec: "due/null" }],
      ["b:ensureFence", "Claim(b), StepFence(b)", { bRec: "held/null", bFence: "open:{}" }],
      ["b:detachFamilies", "StepDetach(b): lastParent", { fam: "A:/R:/deleted/due/by:none", bFence: "open:{f1=lastParent}" }],
      ["b:archiveCascade", "StepCascadeGuard(b), StepCascadeWrite(b): no target", {}],
      ["b:deleteOperations", "StepOps(b): not for lastParent", {}],
      ["b:scrubArchivedBy", "StepScrub(b): not for lastParent", {}],
      ["b:deleteInvites", "StepInvites(b)", { b: "linked/pending/op,archivedBy" }],
      ["b:purgeLastParentFamilies", "StepPurge(b), StepPurgeFlag(b), StepPurgeWait(b)", {
        fam: "gone", a: "none/none/", b: "none/none/", bFence: "open:{f1=purged}", bRec: "held/pending", residue: [false, true],
      }],
      ["b:deleteUserDocuments", "StepUserDocs(b)", { bDocs: "nouser/auth" }],
      ["b:returns", "StepFinal(b): waits for final_pass_after", { bRec: "waiting/pending" }],
      ["a:archiveCascade", "StepCascadeGuard(a): the family is gone, no target", {}],
      ...idleSteps("a", ["deleteOperations", "scrubArchivedBy", "deleteInvites", "purgeLastParentFamilies"]),
      ["a:deleteUserDocuments", "StepUserDocs(a)", { aDocs: "nouser/auth" }],
      ["a:finalPass", "StepFinal(a): no wait, nothing purged by a", { aFence: "done:{}" }],
      ["a:deleteAuth", "StepDeleteAuth(a)", { aDocs: "nouser/noauth" }],
      ["a:returns", "StepComplete(a)", { aRec: "completed/null" }],
      ["clock:finalPassAfter", "WaitElapses(b)", { bRec: "due/elapsed" }],
      ["b:ensureFence", "Claim(b), StepFence(b)", { bRec: "held/elapsed" }],
      ...idleSteps("b", [...BEFORE_PURGE, "purgeLastParentFamilies", "deleteUserDocuments"]),
      ["b:finalPass", "StepFinal(b): recursiveDelete of the purged path", { bFence: "done:{}", residue: false }],
      ["b:deleteAuth", "StepDeleteAuth(b)", { bDocs: "nouser/noauth" }],
      ["sweep:returns", "StepComplete(b)", { bRec: "completed/elapsed" }],
    ],
    async drive({ clock, checkpoint, interleave, request, sweep }) {
      interleave["a:detachFamilies"] = async () => {
        assert.deepEqual(await request("b"), { state: "inProgress", family_cases: ["lastParent"] });
        await checkpoint("b:returns");
      };
      assert.deepEqual(await request("a"), { state: "completed", family_cases: ["shared"] });
      await checkpoint("a:returns");
      await settleTriggers();
      clock.advance(5 * MINUTE);
      await checkpoint("clock:finalPassAfter");
      await sweep();
      await checkpoint("sweep:returns");
    },
  });
});

test("seed resume (reach-resume.cfg): a run killed after step 1 is resumed by the sweeper from the fence's family map", async () => {
  await replay({
    roles: ["a", "b"],
    steps: [
      ["seed", "Init, scenario shared", { fam: "A:ab/R:/live/notdue/by:a", residue: false, ...parentInit("a"), ...parentInit("b") }],
      ["a:enqueueRecord", "Request(a)", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null", aFence: "open:{}" }],
      ["a:detachFamilies", "StepDetach(a): shared", {
        fam: "A:b/R:/live/notdue/by:none", a: ["anon/pending/" + ALL_REFS, "anon/mixed/" + ALL_REFS, "anon/archived/" + ALL_REFS], aFence: "open:{f1=shared}",
      }],
      ["a:returns", "Yield(a): the step threw, the record is due after the backoff", { aRec: "backoff/null" }],
      ["clock:backoff", "the backoff passes", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null" }],
      ["a:detachFamilies", "StepDetach(a): no family names the uid", {}],
      ["a:archiveCascade", "StepCascadeGuard(a), StepCascadeWrite(a)", { a: "anon/archived/" + ALL_REFS }],
      ["a:deleteOperations", "StepOps(a)", { a: "anon/archived/archivedBy,invite" }],
      ["a:scrubArchivedBy", "StepScrub(a)", { a: "anon/archived/invite" }],
      ["a:deleteInvites", "StepInvites(a)", { a: "anon/archived/" }],
      ["a:purgeLastParentFamilies", "StepPurge(a): nothing pending", {}],
      ["a:deleteUserDocuments", "StepUserDocs(a)", { aDocs: "nouser/auth" }],
      ["a:finalPass", "StepFinal(a)", { aFence: "done:{}" }],
      ["a:deleteAuth", "StepDeleteAuth(a)", { aDocs: "nouser/noauth" }],
      ["sweep:returns", "StepComplete(a)", { aRec: "completed/null" }],
    ],
    async drive({ clock, checkpoint, interleave, request, sweep }) {
      let killed = false;
      interleave["a:detachFamilies"] = async () => {
        if (killed) return;
        killed = true;
        throw new Error("killed");
      };
      assert.deepEqual(await request("a"), { state: "inProgress", family_cases: ["shared"] });
      await checkpoint("a:returns");
      clock.advance(MINUTE);
      await checkpoint("clock:backoff");
      await sweep();
      await checkpoint("sweep:returns");
    },
  });
});

test("seed stray (reach-stray.cfg): the S0 window; a late cascade write lands during the wait and the final pass removes it", async () => {
  await replay({
    roles: ["a"],
    steps: [
      ["seed", "Init, scenario sole", { fam: "A:a/R:/live/notdue/by:a", residue: false, ...parentInit("a") }],
      ["a:enqueueRecord", "Request(a)", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null", aFence: "open:{}" }],
      ["device:archiveMember", "DeviceRef(a, f1, archivedBy): works until the detach commits", {}],
      ["a:detachFamilies", "StepDetach(a): lastParent", { fam: "A:/R:/deleted/due/by:a", aFence: "open:{f1=lastParent}" }],
      ["device:refused", "DeviceRef, Join and DeviceUserDoc are disabled", {}],
      ["a:archiveCascade", "StepCascadeGuard(a), StepCascadeWrite(a): no target", {}],
      ["a:deleteOperations", "StepOps(a): not for lastParent", {}],
      ["a:scrubArchivedBy", "StepScrub(a): not for lastParent", {}],
      ["a:deleteInvites", "StepInvites(a)", { a: "linked/pending/op,archivedBy" }],
      ["a:purgeLastParentFamilies", "StepPurge(a), StepPurgeFlag(a), StepPurgeWait(a)", {
        fam: "gone", a: "none/none/", aFence: "open:{f1=purged}", aRec: "held/pending", residue: [false, true],
      }],
      ["a:deleteUserDocuments", "StepUserDocs(a)", { aDocs: "nouser/auth" }],
      ["a:returns", "StepFinal(a): waits for final_pass_after", { aRec: "waiting/pending" }],
      ["cascade:lateWrite", "TriggerWrite: a cascade that passed its guard before the purge", { residue: true }],
      ["cascade:guardSkips", "TriggerGuard after the purge: skipped", {}],
      ["clock:finalPassAfter", "WaitElapses(a)", { aRec: "due/elapsed" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/elapsed" }],
      ...idleSteps("a", [...BEFORE_PURGE, "purgeLastParentFamilies", "deleteUserDocuments"]),
      ["a:finalPass", "StepFinal(a): recursiveDelete of the purged path", { aFence: "done:{}", residue: false }],
      ["a:deleteAuth", "StepDeleteAuth(a)", { aDocs: "nouser/noauth" }],
      ["sweep:returns", "StepComplete(a)", { aRec: "completed/elapsed" }],
    ],
    async drive({ world, clock, checkpoint, interleave, request, sweep, lateCascadeWrite }) {
      const { familyRef, uids, members } = world;
      await familyRef.collection("members").doc("child-2").set(childMember({ now: NOW }));
      interleave["a:ensureFence"] = async () => {
        if (interleave.done) return;
        interleave.done = true;
        const archived = await archiveMember(DATABASE, uids.a, familyRef.id, members.a, "child-2", "other", clock.read());
        assert.equal(archived.replayed, false, "the second device's archiveMember still works before the detach");
        await checkpoint("device:archiveMember");
      };
      interleave["a:detachFamilies"] = async () => {
        if (interleave.refused) return;
        interleave.refused = true;
        await assert.rejects(archiveMember(DATABASE, uids.a, familyRef.id, members.a, "child", "other", clock.read()), /not_family_member/);
        await assert.rejects(createFamilyInvite(DATABASE, { uid: uids.a, familyId: familyRef.id }, clock.read()), /not_family_member/);
        await assert.rejects(acceptJoinFamily(DATABASE, { uid: uids.a, userId: uids.a, familyId: familyRef.id, inviteToken: "invite-" + members.a }, clock.read()), /account_deletion_requested/);
        await assert.rejects(consumeInviteLookupQuota(DATABASE, uids.a, clock.read()), /account_deletion_requested/);
        await checkpoint("device:refused");
      };
      assert.deepEqual(await request("a"), { state: "inProgress", family_cases: ["lastParent"] });
      await checkpoint("a:returns");
      await settleTriggers();
      await lateCascadeWrite();
      await checkpoint("cascade:lateWrite");
      assert.equal((await cascadeMemberArchive(DATABASE, familyRef.id, "child", clock.read())).state, "skipped");
      await checkpoint("cascade:guardSkips");
      clock.advance(5 * MINUTE);
      await checkpoint("clock:finalPassAfter");
      await sweep();
      await checkpoint("sweep:returns");
    },
  });
});

// Step 5's write order (SKILL.md "Finding"): final_pass_after is written before families[fid].purged, so a run
// that fails between the purge and those writes purges again on the next run and still waits for the final pass.
test("step 5 order (race.cfg, WaitBeforeFlag): a failed final_pass_after write makes the next run purge again and wait, so the final pass removes a late cascade write", async () => {
  let failed = false;
  const failingRecordDatabase = {
    collection: (name) => ({
      doc: (id) => {
        const ref = recordDb.collection(name).doc(id);
        const update = ref.update.bind(ref);
        ref.update = async (fields, ...rest) => {
          if (!failed && fields && "final_pass_after" in fields) {
            failed = true;
            throw Object.assign(new Error("unavailable"), { code: "unavailable" });
          }
          return update(fields, ...rest);
        };
        return ref;
      },
    }),
  };
  await replay({
    roles: ["a"],
    steps: [
      ["seed", "Init, scenario sole", { fam: "A:a/R:/live/notdue/by:a", residue: false, ...parentInit("a") }],
      ["a:enqueueRecord", "Request(a)", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null", aFence: "open:{}" }],
      ["a:detachFamilies", "StepDetach(a): lastParent", { fam: "A:/R:/deleted/due/by:a", aFence: "open:{f1=lastParent}" }],
      ...idleSteps("a", ["archiveCascade", "deleteOperations", "scrubArchivedBy"]),
      ["a:deleteInvites", "StepInvites(a)", { a: "linked/pending/op,archivedBy" }],
      ["a:returns", "StepPurge(a), then Yield(a): the final_pass_after write threw, so purged is not set", {
        fam: "gone", a: "none/none/", aRec: "backoff/null",
      }],
      ["clock:backoff", "the backoff passes", { aRec: "due/null" }],
      ["a:ensureFence", "Claim(a), StepFence(a)", { aRec: "held/null" }],
      ...idleSteps("a", BEFORE_PURGE),
      ["a:purgeLastParentFamilies", "StepPurge(a) again, StepPurgeWait(a), StepPurgeFlag(a)", { aFence: "open:{f1=purged}", aRec: "held/pending" }],
      ["a:deleteUserDocuments", "StepUserDocs(a)", { aDocs: "nouser/auth" }],
      ["a:returns", "StepFinal(a) waits for final_pass_after", { aRec: "waiting/pending" }],
      ["cascade:lateWrite", "TriggerWrite during the wait", { residue: true }],
      ["a:ensureFence", "WaitElapses, Claim(a), StepFence(a)", { aRec: "held/elapsed" }],
      ...idleSteps("a", [...BEFORE_PURGE, "purgeLastParentFamilies", "deleteUserDocuments"]),
      ["a:finalPass", "StepFinal(a): the final pass removes the late write", { residue: false, aFence: "done:{}" }],
      ["a:deleteAuth", "StepDeleteAuth(a)", { aDocs: "nouser/noauth" }],
      ["sweep:returns", "StepComplete(a)", { aRec: "completed/elapsed" }],
    ],
    async drive({ clock, checkpoint, request, sweep, lateCascadeWrite }) {
      const recordDatabase = (databaseId) => (databaseId === "parentodo-prod" ? failingRecordDatabase : replayDbFor(databaseId));
      assert.deepEqual(await request("a", { dbFor: recordDatabase }), { state: "inProgress", family_cases: ["lastParent"] });
      assert.equal(failed, true, "the final_pass_after write failed once");
      await checkpoint("a:returns");
      clock.advance(MINUTE);
      await checkpoint("clock:backoff");
      assert.deepEqual(await request("a"), { state: "inProgress", family_cases: ["lastParent"] });
      await checkpoint("a:returns");
      await lateCascadeWrite();
      await checkpoint("cascade:lateWrite");
      clock.advance(5 * MINUTE);
      await sweep();
      await checkpoint("sweep:returns");
    },
  });
});
