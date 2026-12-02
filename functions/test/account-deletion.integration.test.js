"use strict";
// Account deletion (design v3.1 section 7) against the Auth, Firestore and Functions emulators. The runner,
// the callable body and the sweeper run in this process with an injected clock and the deletionHooks seam;
// the HTTP tests at the end prove the deployed callable's wiring.
const test = require("node:test");
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const { getFirestore } = require("firebase-admin/firestore");
const {
  MINUTE, DAY, manualClock, steppingClock, ts, familyFields, parentMember, childMember, pendingTodo,
  inventory, fieldPathsWithValue, uniqueId,
} = require("./account-deletion-fixtures");
const { requestAccountDeletion, runAccountDeletion, sweepAccountDeletions } = require("../src/account-deletion");
const { STEP_NAMES } = require("../src/account-deletion-steps");
const { acceptJoinFamily, consumeInviteLookupQuota } = require("../src/invites");
const { restoreMember } = require("../src/members");
const deletionHooks = require("../src/deletion-hooks");
const logger = require("firebase-functions/logger");
const { assertEmulatorEnforcesRules } = require("./emulator-rules-probe");
const { unlinkedClient, commitBootstrap, linkedToMissingFamily } = require("./client-bootstrap");
const { createLifecycleOperation } = require("../src/lifecycle-operations-store");

const { waitQuiet } = require("../../scripts/verify/wait-emulator-quiet.js");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
// Each test's seeds fire emulator triggers that may still run when the next test starts; a deletion that meets one
// then defers to the sweeper and returns inProgress where the test expects completed (row 5 flake of 2026-12-01 and
// 2026-12-02). The suite hands over its copy of the emulator log, and each test waits for the log to go quiet first.
const EMULATOR_LOG = process.env.PARENTODO_EMULATOR_LOG || null;
test.beforeEach(async () => {
  if (EMULATOR_LOG) await waitQuiet(EMULATOR_LOG, 2000, 120000);
});
for (const name of ["FIRESTORE_EMULATOR_HOST", "FIREBASE_AUTH_EMULATOR_HOST", "FUNCTIONS_EMULATOR_HOST"]) {
  if (!process.env[name]) throw new Error(`Emulator integration prerequisites missing: ${name}. Run scripts/verify/run-functions-emulator-suite.sh.`);
}
admin.initializeApp({ projectId: PROJECT_ID });
const db = getFirestore();
const auth = admin.auth();
const NOW = new Date("2026-01-05T09:00:00Z");
const DATABASES = ["parentodo-dev", "parentodo-prod", "(default)"];

// Q3: the creator's Member id is the uid, so these Todo, receipt and cascade-mark fields may hold it.
const MEMBER_ID_FIELDS = new Set(["subject_member_id", "member_id", "member_archive_provenance.member_id", "subscribed_by"]);

// Stall checks, counted in steps and never in wall-clock time: a loop that keeps going without changing
// what it reads fails with the state it is stuck on instead of hanging the gate.
const STALL_SLEEPS = 100;
const STALL_CHUNKS = 20;
const STALL_STEPS = 50;
const STALL_SWEEPS = 3;

// requestAccountDeletion sleeps only while the record's lease is held, and the manual clock does not move,
// so past STALL_SLEEPS the lease will never run out.
function stallingSleep() {
  let sleeps = 0;
  return async () => {
    sleeps += 1;
    if (sleeps > STALL_SLEEPS) throw new Error(`stall: ${sleeps} sleeps waiting on a held lease`);
  };
}

function deps(clock, extra = {}) {
  return { clock: clock.read, auth, databases: DATABASES, sleep: stallingSleep(), ...extra };
}

async function newUser(label) {
  const user = await auth.createUser({ email: `${uniqueId(label)}@parentodo.test`, password: "test1234" });
  return user.uid;
}

// A family whose parents are uids; memberIds maps uid to its Member id (the creator's is the uid).
async function seedFamily({ label, parents, active = parents, creator = parents[0], memberIds = {}, now = NOW, family = {}, todoCount = 2 }) {
  const familyId = uniqueId(label);
  const familyRef = db.collection("family").doc(familyId);
  const archived = parents.filter((uid) => !active.includes(uid));
  await familyRef.set(familyFields({ createdBy: creator, activeParents: active, archivedParents: archived, now, ...family }));
  const members = {};
  for (const uid of parents) {
    const memberId = memberIds[uid] || (uid === creator ? uid : uniqueId("member"));
    members[uid] = memberId;
    await familyRef.collection("members").doc(memberId).set(parentMember({ uid, now, archivedAt: active.includes(uid) ? null : now }));
    const batch = db.batch();
    for (let index = 0; index < todoCount; index += 1) {
      batch.set(familyRef.collection("todos").doc(`${memberId}-todo-${index}`), pendingTodo({ subject: memberId, now }));
    }
    batch.set(familyRef.collection("operations").doc(`op-${memberId}`), { actor_uid: uid, state: "completed", updated_at: ts(now) });
    const code = uniqueId("code");
    batch.set(familyRef.collection("invites").doc(`invite-${memberId}`), {
      token: `invite-${memberId}`, family_id: familyId, created_by: uid, short_code: code, used: false, used_by: null,
      expires_at: ts(new Date(now.getTime() + 7 * DAY)), created_at: ts(now),
    });
    batch.set(db.collection("inviteShortCodes").doc(code), { family_id: familyId, invite_token: `invite-${memberId}`, created_at: ts(now) });
    if (active.includes(uid)) {
      batch.set(db.collection("users").doc(uid), { uid, family_id: familyId, member_id: memberId, created_at: ts(now), updated_at: ts(now) });
    }
    await batch.commit();
  }
  await familyRef.collection("members").doc("child").set(childMember({ now }));
  await familyRef.collection("todos").doc("child-todo").set(pendingTodo({ subject: "child", now }));
  return { familyId, familyRef, members };
}

function token(clock, ageSeconds = 0) {
  return { auth_time: Math.floor(clock.read().getTime() / 1000) - ageSeconds, firebase: { sign_in_provider: "password" } };
}

async function request(uid, clock, { ageSeconds = 0, appleRevocation = "notApple", extra = {} } = {}) {
  return requestAccountDeletion({ uid, token: token(clock, ageSeconds), data: { databaseId: "(default)", appleRevocation } }, deps(clock, extra));
}

const plain = (value) => JSON.parse(JSON.stringify(value ?? null, (key, field) => (field?.toDate ? field.toDate().toISOString() : field)));

// What a stalled deletion is stuck on: the record, the fences, and each fence family with its unfinished operations.
async function deletionState(uid, dbFor = () => db) {
  const record = (await db.collection("accountDeletionRequests").doc(uid).get()).data();
  const fences = {};
  const families = {};
  for (const databaseId of DATABASES) {
    const database = dbFor(databaseId);
    const fence = (await database.collection("accountDeletions").doc(uid).get()).data();
    fences[databaseId] = fence ?? null;
    for (const familyId of Object.keys(fence?.families || {})) {
      const familyRef = database.collection("family").doc(familyId);
      const operations = (await familyRef.collection("lifecycleOperations").get()).docs
        .filter((doc) => !["completed", "superseded"].includes(doc.data().state))
        .map((doc) => ({ id: doc.id, ...doc.data() }));
      families[`${databaseId}/${familyId}`] = { family: (await familyRef.get()).data() ?? null, operations };
    }
  }
  return plain({ record, fences, families });
}

const progressKey = async (uid, dbFor) => {
  const { record, fences } = await deletionState(uid, dbFor);
  return JSON.stringify([record?.next_attempt_at, record?.attempt, record?.completed_at, fences]);
};

// Sweeps until uid's record completes, moving the clock past each wait. Returns the number of sweeps.
async function sweepUntilCompleted(uid, clock, extra = {}) {
  let last = null;
  let still = 0;
  for (let sweep = 1; sweep <= 8; sweep += 1) {
    const record = (await db.collection("accountDeletionRequests").doc(uid).get()).data();
    if (record.completed_at) return sweep - 1;
    const key = await progressKey(uid, extra.dbFor);
    still = key === last ? still + 1 : 0;
    last = key;
    if (still >= STALL_SWEEPS) {
      assert.fail(`stall: ${still} sweeps of ${uid} changed nothing: ${JSON.stringify(await deletionState(uid, extra.dbFor))}`);
    }
    const due = record.next_attempt_at.toDate();
    if (due > clock.read()) clock.set(due);
    await sweepAccountDeletions(deps(clock, extra));
  }
  assert.fail(`account deletion of ${uid} did not complete in 8 sweeps: ${JSON.stringify(await deletionState(uid, extra.dbFor))}`);
}

// Default hooks for every test: an archive cascade chunk that leaves its operation's cursor and state as they
// were STALL_CHUNKS times in a row, or a step a run replays STALL_STEPS times, is a stall. The hook throws
// and records it, and afterEach fails the test with the state even when the run swallowed the throw.
const stalls = [];
// createLifecycleOperation's pause points carry no uid and run once per create; they are not deletion steps.
const CREATE_PAUSE_POINTS = new Set(["lifecycleOperationChecked", "lifecycleTargetsWritten"]);
function stallHooks(dbFor = () => db) {
  const chunks = new Map();
  const steps = new Map();
  return {
    async afterStep(name, context = {}) {
      if (name === "archiveCascadeChunk") {
        const database = dbFor(context.databaseId);
        const operationRef = database.collection("family").doc(context.familyId).collection("lifecycleOperations").doc(context.operationId);
        const operation = (await operationRef.get()).data() ?? null;
        const key = JSON.stringify([operation?.state, operation?.cursor]);
        const seen = chunks.get(context.operationId);
        const count = seen?.key === key ? seen.count + 1 : 1;
        chunks.set(context.operationId, { key, count });
        if (count >= STALL_CHUNKS) {
          const items = await database.collection("family").doc(context.familyId).collection("lifecycleOperationTargets")
            .doc(operation?.target_rows_id ?? context.operationId).collection("items").get();
          const family = (await database.collection("family").doc(context.familyId).get()).data() ?? null;
          const stall = { kind: "archiveCascadeChunk", count, context, operation, itemCount: items.size, family };
          stalls.push(plain(stall));
          throw new Error(`stall: ${JSON.stringify(plain(stall))}`);
        }
        return;
      }
      if (CREATE_PAUSE_POINTS.has(name)) return;
      const key = `${context.uid}/${name}`;
      const count = (steps.get(key) || 0) + 1;
      steps.set(key, count);
      if (count >= STALL_STEPS) {
        const stall = { kind: "step", name, count, state: await deletionState(context.uid, dbFor) };
        stalls.push(plain(stall));
        throw new Error(`stall: ${JSON.stringify(plain(stall))}`);
      }
    },
  };
}

// A test that needs its own hook keeps the stall checks: its hook runs first, then the checks.
function withStallHooks(afterStep, dbFor) {
  const stall = stallHooks(dbFor);
  return {
    async afterStep(name, context = {}) {
      await afterStep(name, context);
      await stall.afterStep(name, context);
    },
  };
}

async function userGone(uid) {
  await assert.rejects(auth.getUser(uid), (error) => error.code === "auth/user-not-found");
}

// Every document in the database whose fields hold the uid. Only when the uid's Member id is the uid
// (the family's creator, Q3) may the Member id fields hold it.
async function leftovers(uid, memberIdIsUid) {
  const rows = await inventory(db);
  return rows.filter((row) => row.exists).flatMap((row) => fieldPathsWithValue(row.data, uid)
    .filter((field) => !(memberIdIsUid && MEMBER_ID_FIELDS.has(field)))
    .map((field) => `${row.path}#${field}`));
}

async function underPath(ref) {
  const self = await ref.get();
  return [...(self.exists ? [ref.path] : []), ...(await inventory(ref)).map((row) => row.path)];
}

async function assertCompleted(uid, { cases, memberIdIsUid = false }) {
  const record = (await db.collection("accountDeletionRequests").doc(uid).get()).data();
  assert.ok(record.completed_at, "the record is completed");
  assert.deepEqual([...record.family_cases].sort(), [...cases].sort(), "the record holds the family cases");
  assert.equal(record.purge_after.toDate().getTime() - record.completed_at.toDate().getTime(), 30 * DAY);
  const fence = (await db.collection("accountDeletions").doc(uid).get()).data();
  assert.deepEqual(fence.families, {}, "V3-1: the fence's family map is cleared");
  assert.equal(fence.database_done, true, "V3-1: the database is done");
  assert.equal((await db.collection("users").doc(uid).get()).exists, false);
  assert.equal((await db.collection("inviteLookupRateLimits").doc(uid).get()).exists, false);
  await userGone(uid);
  assert.deepEqual(await leftovers(uid, memberIdIsUid), [], "inventory scan: no document names the uid");
}

test.beforeEach(() => {
  stalls.length = 0;
  deletionHooks.set(stallHooks());
});
test.afterEach(() => {
  deletionHooks.set({});
  assert.deepEqual(stalls, [], "no stall");
});

test("a user with no family is deleted inside the call", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("nofamily");
  await db.collection("users").doc(uid).set({ uid, family_id: null, member_id: null, created_at: ts(NOW) });
  await db.collection("inviteLookupRateLimits").doc(uid).set({ attempt_count: 1, window_started_at: ts(NOW) });
  const result = await request(uid, clock);
  assert.deepEqual(result, { state: "completed", family_cases: [] });
  await assertCompleted(uid, { cases: [] });
});

for (const variant of ["creator", "invited"]) {
  test(`sole parent (${variant}): the family is purged at once, and the final pass waits one sweeper interval`, async () => {
    const clock = manualClock(NOW);
    const uid = await newUser("sole");
    const memberIds = variant === "invited" ? { [uid]: uniqueId("member") } : {};
    const { familyRef } = await seedFamily({ label: "sole", parents: [uid], memberIds });
    const result = await request(uid, clock);
    assert.deepEqual(result, { state: "inProgress", family_cases: ["lastParent"] });
    assert.deepEqual(await underPath(familyRef), [], "Q2: the family's data is gone at once");

    await familyRef.collection("todos").doc("stray").set({ subject_member_id: "child", status: "pending" });
    clock.advance(4 * MINUTE);
    await sweepAccountDeletions(deps(clock));
    assert.equal((await db.collection("accountDeletionRequests").doc(uid).get()).data().completed_at, null, "not before final_pass_after");
    clock.advance(MINUTE);
    await sweepAccountDeletions(deps(clock));
    assert.deepEqual(await underPath(familyRef), [], "the final pass removed the write that landed after the purge");
    await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: variant === "creator" });
  });

  test(`shared family (${variant}): the family stays, the Member is anonymized and the uid's own data goes`, async () => {
    const clock = manualClock(NOW);
    const [uid, other] = [await newUser("shared"), await newUser("other")];
    const creator = variant === "creator" ? uid : other;
    const { familyId, familyRef, members } = await seedFamily({ label: "shared", parents: [uid, other], creator });
    await familyRef.collection("invites").doc(`invite-${members[other]}`).update({ used: true, used_by: uid });
    const result = await request(uid, clock);
    assert.deepEqual(result, { state: "completed", family_cases: ["shared"] });

    const family = (await familyRef.get()).data();
    assert.deepEqual([family.user_ids, family.active_parent_user_ids, family.archived_parent_user_ids], [[other], [other], []]);
    assert.equal(family.created_by, variant === "creator" ? null : other);
    const member = (await familyRef.collection("members").doc(members[uid]).get()).data();
    assert.deepEqual(
      [member.name, member.user_id, member.archived_by, member.deletion_reason, member.archived_at.toDate().toISOString()],
      ["", null, "system", "accountDeleted", NOW.toISOString()],
    );
    const todos = Object.fromEntries((await familyRef.collection("todos").get()).docs.map((doc) => [doc.id, doc.data().status]));
    assert.equal(todos[`${members[uid]}-todo-0`], "archived", "1b: the parent's pending Todos are archived");
    assert.equal(todos[`${members[other]}-todo-0`], "pending", "Q1: the other Todos stay");
    assert.equal(todos["child-todo"], "pending");
    assert.equal((await familyRef.collection("operations").doc(`op-${members[uid]}`).get()).exists, false, "S7: the uid's operations are deleted");
    assert.equal((await familyRef.collection("operations").doc(`op-${members[other]}`).get()).exists, true);
    const invites = (await familyRef.collection("invites").get()).docs.map((doc) => doc.id);
    assert.deepEqual(invites, [], "S7: invites the uid created or used are deleted");
    const codes = (await db.collection("inviteShortCodes").where("invite_token", "==", `invite-${members[uid]}`).get()).docs;
    assert.equal(codes.length, 1, "#140: the short code of the uid's invite stays taken");
    assert.ok(codes[0].data().reusable_after?.toDate() > NOW, "#140: it is quarantined with reusable_after");
    assert.equal((await db.collection("users").doc(other).get()).data().family_id, familyId);
    await assertCompleted(uid, { cases: ["shared"], memberIdIsUid: variant === "creator" });
  });

  test(`formerMember (${variant}): a parent who left earlier keeps the leave-time archive`, async () => {
    const clock = manualClock(NOW);
    const [uid, other] = [await newUser("former"), await newUser("other")];
    const leftAt = new Date(NOW.getTime() - 3 * DAY);
    const { familyRef, members } = await seedFamily({
      label: "former", parents: [uid, other], active: [other], creator: variant === "creator" ? uid : other, now: leftAt,
    });
    const result = await request(uid, clock);
    assert.deepEqual(result, { state: "completed", family_cases: ["formerMember"] });
    const member = (await familyRef.collection("members").doc(members[uid]).get()).data();
    assert.equal(member.archived_at.toDate().toISOString(), leftAt.toISOString());
    assert.equal(member.deletion_reason, "accountDeleted");
    assert.deepEqual((await familyRef.get()).data().archived_parent_user_ids, []);
    await assertCompleted(uid, { cases: ["formerMember"], memberIdIsUid: variant === "creator" });
  });
}

test("a child Member the deleting parent archived loses archived_by = uid (author link cut, Q1/OQ4)", async () => {
  const clock = manualClock(NOW);
  const [uid, other] = [await newUser("archiver"), await newUser("other")];
  const { familyRef } = await seedFamily({ label: "archiver", parents: [uid, other], creator: other });
  await familyRef.collection("members").doc("archived-child").set({ ...childMember({ now: NOW }), archived_at: ts(NOW), archived_by: uid });
  const result = await request(uid, clock);
  assert.deepEqual(result, { state: "completed", family_cases: ["shared"] });
  assert.equal((await familyRef.collection("members").doc("archived-child").get()).data().archived_by, "system");
  await assertCompleted(uid, { cases: ["shared"], memberIdIsUid: false });
});

test("step 1b reads the S0 guard at the step, not at the run's start (r1 B1)", async () => {
  const clock = manualClock(NOW);
  const [a, b] = [await newUser("guard-a"), await newUser("guard-b")];
  const { familyRef, members } = await seedFamily({ label: "guard", parents: [a, b] });
  // Due a second after b's run starts (inside the inline run's deadline). The emulator's own archive trigger reads the real clock, so it always
  // finds the family due and skips; only step 1b can write the cascade.
  await familyRef.update({ scheduled_hard_delete_at: ts(new Date(NOW.getTime() + 1000)) });
  let chunks = 0;
  deletionHooks.set(withStallHooks(async (name, context) => {
    if (name === "detachFamilies" && context.uid === b) clock.advance(1000);
    if (name === "archiveCascadeChunk" && context.familyId === familyRef.id && context.memberId === members[b]) chunks += 1;
  }));
  await request(b, clock);
  assert.equal(chunks, 0, "S0: step 1b writes no cascade into a family that is due for purge when the step runs");
});

test("a sole parent who left earlier: the family in its 30-day wait is purged now", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("left");
  const { familyRef } = await seedFamily({
    label: "left", parents: [uid], active: [],
    family: { deletedAt: new Date(NOW.getTime() - DAY), scheduledHardDeleteAt: new Date(NOW.getTime() + 29 * DAY) },
  });
  const result = await request(uid, clock);
  assert.deepEqual(result, { state: "inProgress", family_cases: ["lastParent"] });
  assert.deepEqual(await underPath(familyRef), []);
  await sweepUntilCompleted(uid, clock);
  await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: true });
});

test("two parents deleting at once serialize on the family, and neither run backs off (N2)", async () => {
  const clock = manualClock(NOW);
  const [a, b] = [await newUser("race-a"), await newUser("race-b")];
  const { familyRef } = await seedFamily({ label: "race", parents: [a, b] });
  const results = await Promise.all([request(a, clock), request(b, clock)]);
  const cases = results.map((result) => result.family_cases[0]).sort();
  assert.deepEqual(cases, ["lastParent", "shared"], "one is the shared case, the other the last parent");
  for (const uid of [a, b]) await sweepUntilCompleted(uid, clock);
  assert.deepEqual(await underPath(familyRef), []);
  for (const uid of [a, b]) {
    assert.equal((await db.collection("accountDeletionRequests").doc(uid).get()).data().attempt, 0, "no failed attempt");
  }
  for (const [index, uid] of [a, b].entries()) await assertCompleted(uid, { cases: results[index].family_cases, memberIdIsUid: uid === a });
});

test("a deletion racing the other parent's leave converges", async () => {
  const clock = manualClock(NOW);
  const [uid, other] = [await newUser("leave-race"), await newUser("leaver")];
  const { familyRef } = await seedFamily({ label: "leave-race", parents: [uid, other] });
  const leave = db.runTransaction(async (transaction) => {
    const family = (await transaction.get(familyRef)).data();
    transaction.update(familyRef, {
      active_parent_user_ids: family.active_parent_user_ids.filter((id) => id !== other),
      archived_parent_user_ids: [...family.archived_parent_user_ids, other],
    });
  });
  const [result] = await Promise.all([request(uid, clock), leave]);
  await sweepUntilCompleted(uid, clock);
  await assertCompleted(uid, { cases: result.family_cases, memberIdIsUid: true });
  const family = await familyRef.get();
  if (family.exists) assert.equal(family.data().user_ids.includes(uid), false);
});

test("re-auth gate: an old sign-in is refused, a repeat call skips the gate, a bad apple_revocation is refused", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("gate");
  await assert.rejects(request(uid, clock, { ageSeconds: 301 }), (error) => error.code === "failed-precondition"
    && error.message === "reauth_required" && error.details?.maxAgeSeconds === 300);
  assert.equal((await db.collection("accountDeletionRequests").doc(uid).get()).exists, false, "nothing is written");
  assert.equal((await db.collection("accountDeletions").doc(uid).get()).exists, false);
  await assert.rejects(request(uid, clock, { appleRevocation: "maybe" }), (error) => error.code === "invalid-argument");

  deletionHooks.set(withStallHooks((name) => { if (name === "detachFamilies") throw new Error("killed"); }));
  assert.equal((await request(uid, clock)).state, "inProgress");
  deletionHooks.set(stallHooks());
  clock.advance(2 * MINUTE);
  const repeat = await request(uid, clock, { ageSeconds: 3600 });
  assert.equal(repeat.state, "completed", "a repeat call with an old sign-in finishes the job");
});

test("the fence refuses acceptJoinFamily, the invite lookup quota and restoreMember of a deleted account", async () => {
  const clock = manualClock(NOW);
  const [uid, other] = [await newUser("fence"), await newUser("fence-other")];
  const { familyId, familyRef, members } = await seedFamily({ label: "fence", parents: [uid, other] });
  deletionHooks.set(withStallHooks((name) => { if (name === "detachFamilies") throw new Error("killed"); }));
  await request(uid, clock);
  deletionHooks.set(stallHooks());
  await assert.rejects(consumeInviteLookupQuota("(default)", uid, NOW), /account_deletion_requested/);
  await assert.rejects(acceptJoinFamily("(default)", {
    uid, userId: uid, familyId, inviteToken: `invite-${members[other]}`,
  }, NOW), /account_deletion_requested/);
  const member = (await familyRef.collection("members").doc(members[uid]).get()).data();
  for (const restoreTodos of [false, true]) {
    await assert.rejects(restoreMember("(default)", other, familyId, members[other], members[uid], restoreTodos, Number(member.revision || 0), NOW),
      /member_account_deleted/);
  }
  await sweepUntilCompleted(uid, clock);
});

test("audit (Q6): the sweeper deletes the record and the fence 30 days after completion", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("audit");
  assert.equal((await request(uid, clock)).state, "completed");
  clock.advance(30 * DAY - MINUTE);
  await sweepAccountDeletions(deps(clock));
  assert.equal((await db.collection("accountDeletionRequests").doc(uid).get()).exists, true);
  clock.advance(MINUTE);
  await sweepAccountDeletions(deps(clock));
  assert.equal((await db.collection("accountDeletionRequests").doc(uid).get()).exists, false);
  assert.equal((await db.collection("accountDeletions").doc(uid).get()).exists, false);
});

// One uid in two families: shared in one, the last parent (left earlier) of another, so every step has work.
async function twoFamilyAccount(label) {
  const [uid, other] = [await newUser(label), await newUser(`${label}-other`)];
  const shared = await seedFamily({ label: `${label}-shared`, parents: [uid, other], creator: uid });
  const sole = await seedFamily({
    label: `${label}-sole`, parents: [uid], active: [],
    family: { deletedAt: NOW, scheduledHardDeleteAt: new Date(NOW.getTime() + 30 * DAY) },
  });
  return { uid, shared, sole };
}

async function accountSnapshot(uid, { shared, sole }) {
  const docs = [
    db.collection("accountDeletionRequests").doc(uid), db.collection("accountDeletions").doc(uid),
    db.collection("users").doc(uid), db.collection("inviteLookupRateLimits").doc(uid),
  ];
  const rows = [];
  for (const ref of docs) rows.push({ path: ref.path, data: (await ref.get()).data() ?? null });
  for (const familyRef of [shared.familyRef, sole.familyRef]) {
    const self = await familyRef.get();
    rows.push({ path: familyRef.path, data: self.data() ?? null }, ...await inventory(familyRef));
  }
  return rows;
}

async function assertTwoFamilyEndState(uid, account) {
  await assertCompleted(uid, { cases: ["lastParent", "shared"], memberIdIsUid: true });
  assert.deepEqual(await underPath(account.sole.familyRef), [], "no orphan under the purged family");
  const shared = account.shared.familyRef;
  const memberId = account.shared.members[uid];
  assert.equal((await shared.collection("todos").doc(`${memberId}-todo-0`).get()).data().status, "archived");
  const archiveOperations = (await shared.collection("lifecycleOperations").get()).docs.filter((doc) => doc.data().type === "member-archive-cascade");
  assert.equal(archiveOperations.length, 1, "one archive cascade, no double effect");
  assert.equal((await shared.collection("operations").where("actor_uid", "==", uid).get()).size, 0);
  assert.equal((await shared.collection("invites").where("created_by", "==", uid).get()).size, 0);
}

for (const step of [...STEP_NAMES, "enqueueRecord", "deleteAuth"]) {
  test(`kill after ${step}: the sweeper reaches the same end state, and a second sweep writes nothing`, async () => {
    const clock = manualClock(NOW);
    const account = await twoFamilyAccount(`kill-${step}`);
    let killed = false;
    deletionHooks.set(withStallHooks((name) => { if (name === step && !killed) { killed = true; throw new Error(`killed after ${step}`); } }));
    const first = request(account.uid, clock);
    if (step === "enqueueRecord") await assert.rejects(first, /killed/);
    else assert.equal((await first).state, "inProgress");

    await sweepUntilCompleted(account.uid, clock);
    assert.equal(killed, true, `the kill after ${step} happened`);
    await assertTwoFamilyEndState(account.uid, account);
    const before = await accountSnapshot(account.uid, account);
    clock.advance(10 * MINUTE);
    const again = await sweepAccountDeletions(deps(clock));
    assert.equal(again.runs.some((run) => run.uid === account.uid), false);
    assert.deepEqual(await accountSnapshot(account.uid, account), before, "the second sweep wrote nothing");
  });
}

test("D1: the deadline passes mid-purge, and the next sweep finishes the purge, not the daily job", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("deadline");
  const { familyRef } = await seedFamily({ label: "deadline", parents: [uid], todoCount: 3000 });
  // Each clock read moves 3 s, so the 45 s deadline passes after a few purge chunks of the 3000 Todos.
  const stepping = steppingClock(NOW, 3000);
  const result = await request(uid, { read: stepping }, {});
  assert.equal(result.state, "inProgress");
  assert.equal((await familyRef.get()).exists, true, "the deadline stopped the purge part-way");
  const record = (await db.collection("accountDeletionRequests").doc(uid).get()).data();
  assert.ok(record.next_attempt_at.toDate() <= clock.advance(5 * MINUTE), "due again within one sweeper interval");
  await sweepAccountDeletions(deps(clock));
  assert.deepEqual(await underPath(familyRef), [], "one sweep finished the purge");
  await sweepUntilCompleted(uid, clock);
  await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: true });
});

test("deleteUser failing backs off, and the sweeper completes the deletion", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("authfail");
  const failing = { ...auth, deleteUser: async () => { throw Object.assign(new Error("unavailable"), { code: "auth/internal-error" }); }, revokeRefreshTokens: (id) => auth.revokeRefreshTokens(id) };
  assert.equal((await request(uid, clock, { extra: { auth: failing } })).state, "inProgress");
  const record = (await db.collection("accountDeletionRequests").doc(uid).get()).data();
  assert.deepEqual([record.attempt, record.last_error_code], [1, "auth/internal-error"]);
  await sweepUntilCompleted(uid, clock);
  await assertCompleted(uid, { cases: [] });
});

test("a stale claim is picked up once its lease runs out", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("stale");
  deletionHooks.set(withStallHooks((name) => { if (name === "enqueueRecord") throw new Error("crash before the run"); }));
  await assert.rejects(request(uid, clock), /crash/);
  deletionHooks.set(stallHooks());
  await db.collection("accountDeletionRequests").doc(uid).update({ next_attempt_at: new Date(NOW.getTime() + 10 * MINUTE) });
  clock.advance(5 * MINUTE);
  const early = await sweepAccountDeletions(deps(clock));
  assert.equal(early.runs.some((run) => run.uid === uid), false, "the lease is still held");
  assert.equal((await runAccountDeletion(uid, deps(clock))).state, "leaseHeld");
  clock.advance(5 * MINUTE);
  await sweepAccountDeletions(deps(clock));
  await assertCompleted(uid, { cases: [] });
});

test("D1: a dev-database family is deleted through the prod record, with its map in the dev fence", async () => {
  const clock = manualClock(NOW);
  const dev = getFirestore(admin.app(), "parentodo-dev");
  const resolve = (databaseId) => (databaseId === "parentodo-dev" ? dev : db);
  const extra = { dbFor: resolve, databases: ["parentodo-dev", "parentodo-prod"] };
  deletionHooks.set(stallHooks(resolve));
  const uid = await newUser("devfamily");
  const familyRef = dev.collection("family").doc(uniqueId("dev"));
  await familyRef.set(familyFields({ createdBy: uid, activeParents: [uid], now: NOW }));
  await familyRef.collection("members").doc(uid).set(parentMember({ uid, now: NOW }));
  await dev.collection("users").doc(uid).set({ uid, family_id: familyRef.id, member_id: uid });

  const result = await requestAccountDeletion({ uid, token: token(clock), data: { databaseId: "parentodo-dev", appleRevocation: "notApple" } }, deps(clock, extra));
  assert.deepEqual(result, { state: "inProgress", family_cases: ["lastParent"] });
  const devFence = (await dev.collection("accountDeletions").doc(uid).get()).data();
  assert.deepEqual(devFence.families[familyRef.id], { member_ids: [uid], case: "lastParent", purged: true });
  assert.equal((await dev.collection("accountDeletionRequests").doc(uid).get()).exists, false, "the record lives in prod only");
  await sweepUntilCompleted(uid, clock, extra);
  assert.deepEqual((await dev.collection("accountDeletions").doc(uid).get()).data().families, {});
  assert.deepEqual(await underPath(familyRef), []);
  assert.equal((await dev.collection("users").doc(uid).get()).exists, false);
});

async function assertDefaultEnforcesRules() {
  await assertEmulatorEnforcesRules({ firestoreHost: process.env.FIRESTORE_EMULATOR_HOST, projectId: PROJECT_ID, databaseId: "(default)" });
}

test("family ID reuse: a former Member's create at the purged ID is refused during the final-pass wait", async () => {
  await assertDefaultEnforcesRules();
  const clock = manualClock(NOW);
  const uid = await newUser("reuse");
  const { familyId } = await seedFamily({ label: "reuse", parents: [uid] });
  const [former, control] = [await unlinkedClient(auth, db, "reuse-former"), await unlinkedClient(auth, db, "reuse-control")];
  assert.deepEqual(await request(uid, clock), { state: "inProgress", family_cases: ["lastParent"] });

  const fresh = await commitBootstrap(db, control, uniqueId("reuse-fresh"));
  assert.equal(fresh.status, 200, `control: the same batch at a fresh ID is allowed: ${fresh.body}`);
  const forged = await commitBootstrap(db, former, familyId);
  await sweepUntilCompleted(uid, clock);

  assert.deepEqual(await linkedToMissingFamily(db, [former.uid, control.uid]), [], "no users doc links to a missing family");
  assert.equal(forged.status, 403, `the create at the purged ID is refused: ${forged.body}`);
  await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: true });
});

test("family ID reuse: a run that dies after the purge and before its flag completes, and the purged ID stays refused", async () => {
  await assertDefaultEnforcesRules();
  const clock = manualClock(NOW);
  const uid = await newUser("reuse-killed");
  const { familyId } = await seedFamily({ label: "reuse-killed", parents: [uid] });
  const former = await unlinkedClient(auth, db, "reuse-killed-former");
  let forged = null;
  deletionHooks.set(withStallHooks(async (name, context) => {
    if (name !== "purgeLastParentFamilies:purged" || context.familyId !== familyId || forged) return;
    forged = await commitBootstrap(db, former, familyId);
    throw new Error("killed after the purge");
  }));
  assert.equal((await request(uid, clock)).state, "inProgress");
  deletionHooks.set(stallHooks());
  assert.ok(forged, "the run reached the seam after the purge");

  await sweepUntilCompleted(uid, clock);
  assert.deepEqual(await linkedToMissingFamily(db, [former.uid]), [], "no users doc links to a missing family");
  assert.equal(forged.status, 403, `the create at the purged ID is refused: ${forged.body}`);
  await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: true });
});

test("tripwire: the final pass logs final_pass_family_present when the purged family exists again, and still sweeps it", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("tripwire");
  const { familyId, familyRef } = await seedFamily({ label: "tripwire", parents: [uid] });
  const errors = [];
  const original = logger.error;
  logger.error = (...args) => { errors.push(args); };
  try {
    assert.deepEqual(await request(uid, clock), { state: "inProgress", family_cases: ["lastParent"] });
    await familyRef.set(familyFields({ createdBy: "someone-else", activeParents: ["someone-else"], now: NOW }));
    await sweepUntilCompleted(uid, clock);
  } finally {
    logger.error = original;
  }
  const tripped = errors.filter(([code]) => code === "final_pass_family_present");
  assert.equal(tripped.length, 1, "one error with a stable code");
  assert.deepEqual(Object.keys(tripped[0][1]), ["databaseId"], "the payload names the database only");
  assert.equal(JSON.stringify(tripped).includes(familyId) || JSON.stringify(tripped).includes(uid), false, "no family ID or uid in the log");
  assert.deepEqual(await underPath(familyRef), [], "no behaviour change: the final pass still sweeps the path");
  await assertCompleted(uid, { cases: ["lastParent"], memberIdIsUid: true });
});

test("tripwire control: a final pass over a family that stays gone logs nothing", async () => {
  const clock = manualClock(NOW);
  const uid = await newUser("tripwire-quiet");
  await seedFamily({ label: "tripwire-quiet", parents: [uid] });
  const errors = [];
  const original = logger.error;
  logger.error = (...args) => { errors.push(args); };
  try {
    await request(uid, clock);
    await sweepUntilCompleted(uid, clock);
  } finally {
    logger.error = original;
  }
  assert.deepEqual(errors.filter(([code]) => code === "final_pass_family_present"), []);
});

test("stall check: more than STALL_STEPS lifecycle operation creates in one test are not a stalled step", async () => {
  const familyId = uniqueId("stall-creates");
  for (let index = 0; index <= STALL_STEPS; index += 1) {
    await createLifecycleOperation("(default)", familyId, "member-archive-cascade", [`todo:${index}`], {}, NOW, { subject: `parent-${index}` });
  }
  const control = stallHooks();
  const uid = uniqueId("stall-control");
  for (let count = 1; count < STALL_STEPS; count += 1) await control.afterStep(STEP_NAMES[0], { uid });
  await assert.rejects(control.afterStep(STEP_NAMES[0], { uid }), /stall:/, "a deletion step replayed STALL_STEPS times is still a stall");
  stalls.length = 0;
});

test("stall check: a stalled archive chunk reports the rows under the operation's target_rows_id", async () => {
  const familyId = uniqueId("stall-rows");
  const { operationId } = await createLifecycleOperation("(default)", familyId, "member-archive-cascade", ["todo:a", "todo:b", "todo:c"], {}, NOW, { subject: "parent-rows" });
  const probe = stallHooks();
  const context = { databaseId: "(default)", familyId, operationId };
  for (let count = 1; count < STALL_CHUNKS; count += 1) await probe.afterStep("archiveCascadeChunk", context);
  await assert.rejects(probe.afterStep("archiveCascadeChunk", context), /stall:/);
  assert.equal(stalls.length, 1);
  assert.equal(stalls[0].itemCount, 3, "the stall report counts the operation's three target rows");
  stalls.length = 0;
});

const FUNCTIONS_BASE = `http://${process.env.FUNCTIONS_EMULATOR_HOST}/${PROJECT_ID}/us-central1`;
async function callDeleteAccount(idToken, data) {
  const response = await fetch(`${FUNCTIONS_BASE}/deleteAccount`, {
    method: "POST",
    headers: { "content-type": "application/json", ...(idToken ? { authorization: `Bearer ${idToken}` } : {}) },
    body: JSON.stringify({ data }),
  });
  return { status: response.status, body: await response.json() };
}

test("HTTP: deleteAccount refuses an unauthenticated call and deletes a fresh sign-in", async () => {
  const email = `${uniqueId("http")}@parentodo.test`;
  const user = await auth.createUser({ email, password: "test1234" });
  const signIn = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ email, password: "test1234", returnSecureToken: true }),
  });
  const { idToken } = await signIn.json();
  const anonymous = await callDeleteAccount(null, { databaseId: "(default)", appleRevocation: "notApple" });
  assert.equal(anonymous.body.error?.status, "UNAUTHENTICATED");
  const invalid = await callDeleteAccount(idToken, { databaseId: "(default)", appleRevocation: "yes" });
  assert.equal(invalid.body.error?.status, "INVALID_ARGUMENT");
  const deleted = await callDeleteAccount(idToken, { databaseId: "(default)", appleRevocation: "notApple" });
  assert.deepEqual(deleted.body.result, { state: "completed", family_cases: [] });
  await userGone(user.uid);
});
