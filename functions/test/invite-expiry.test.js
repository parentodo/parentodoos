"use strict";
// purgeExpiredInvites (L69 part 2) against a fake Firestore: an invite whose expires_at passed 30 days ago (the code
// quarantine) is deleted with the short code that points at it, in one batch. A live invite, an invite inside the
// quarantine, and a code that points at another invite, stay. The quarantine tests drive the real invites.js.
const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const adapterCore = require("../src/adapter-core");
const { purgeExpiredInvitesInDb } = require("../src/maintenance");
const { quarantineInviteShortCodes } = require("../src/family-purge");

let currentDb = null;
adapterCore.dbFor = () => currentDb;
const { createFamilyInvite, lookupFamilyInvite, acceptJoinFamily } = require("../src/invites");

const DAY = 24 * 60 * 60 * 1000;
const NOW = new Date("2026-11-27T09:00:00Z");
const ago = (days) => new Date(NOW.getTime() - days * DAY);
const later = (days) => new Date(NOW.getTime() + days * DAY);
const QUARANTINE_DAYS = 30;

function fakeDb(seed) {
  const docs = new Map();
  const versions = new Map();
  let clock = 0;
  const put = (path, data) => { docs.set(path, data); versions.set(path, (clock += 1)); };
  Object.entries(seed).forEach(([path, data]) => put(path, data));
  const commits = { count: 0, attempts: 0, failNext: false, failAt: null, beforeCommit: null, beforeTransactionCommit: null };
  const ref = (path) => ({
    path,
    id: path.split("/").pop(),
    collection: (name) => collection(path + "/" + name),
    get: async () => snap(ref(path)),
  });
  const snap = (r) => {
    const data = docs.get(r.path);
    const updateTime = data === undefined ? undefined : { version: versions.get(r.path) };
    return { id: r.id, ref: r, exists: data !== undefined, data: () => data, updateTime };
  };
  const matches = (data, { field, op, value }) => (op === "=="
    ? data[field] === value
    : data[field] instanceof Date && data[field] <= value);
  const query = (inScope, filters, order, limit, after) => ({
    where: (field, op, value) => {
      assert.ok(["<=", "=="].includes(op), "the fake supports only <= and ==");
      return query(inScope, [...filters, { field, op, value }], order, limit, after);
    },
    orderBy: (field) => query(inScope, filters, field, limit, after),
    limit: (n) => query(inScope, filters, order, n, after),
    startAfter: (doc) => query(inScope, filters, order, limit, doc),
    get: async () => {
      let rows = [...docs.keys()]
        .filter(inScope)
        .map((path) => snap(ref(path)))
        .filter((s) => filters.every((filter) => matches(s.data(), filter)));
      if (order) rows.sort((a, b) => a.data()[order] - b.data()[order] || a.id.localeCompare(b.id));
      if (after) {
        const key = after.data()[order];
        rows = rows.filter((s) => s.data()[order] > key || (s.data()[order] - key === 0 && s.id > after.id));
      }
      if (limit != null) rows = rows.slice(0, limit);
      return { docs: rows, size: rows.length, empty: rows.length === 0 };
    },
  });
  const collection = (path) => ({
    ...query((p) => p.startsWith(path + "/") && !p.slice(path.length + 1).includes("/"), [], null, null, null),
    doc: (id) => ref(path + "/" + id),
  });
  const collectionGroup = (name) => query((p) => p.split("/").slice(-2)[0] === name, [], null, null, null);
  // A transaction reads the live state and applies its writes at the end; a create of an existing document fails, and
  // so does an update of a missing one. commits.beforeTransactionCommit is a concurrent writer between the callback and
  // the commit: when it changed a document the transaction read, the callback runs again, as a Firestore retry does.
  const versionOf = (path) => (docs.has(path) ? versions.get(path) : null);
  const runTransaction = async (fn) => {
    for (;;) {
      const writes = [];
      const read = new Map();
      const record = (s) => { if (s?.ref && "exists" in s) read.set(s.ref.path, versionOf(s.ref.path)); return s; };
      const transaction = {
        get: async (target) => record(await target.get()),
        getAll: async (...refs) => (await db.getAll(...refs)).map(record),
        create: (r, data) => writes.push(() => {
          if (docs.has(r.path)) throw Object.assign(new Error("ALREADY_EXISTS: " + r.path), { code: 6 });
          put(r.path, data);
        }),
        set: (r, data) => writes.push(() => put(r.path, data)),
        update: (r, data) => writes.push(() => {
          if (!docs.has(r.path)) throw Object.assign(new Error("NOT_FOUND: " + r.path), { code: 5 });
          put(r.path, { ...docs.get(r.path), ...data });
        }),
      };
      const result = await fn(transaction);
      if (commits.beforeTransactionCommit) { const hook = commits.beforeTransactionCommit; commits.beforeTransactionCommit = null; await hook(); }
      if ([...read].some(([path, version]) => versionOf(path) !== version)) continue;
      writes.forEach((write) => write());
      return result;
    }
  };

  const db = {
    collection,
    collectionGroup,
    runTransaction,
    getAll: async (...refs) => refs.map(snap),
    batch() {
      const writes = [];
      return {
        delete: (r, precondition) => { writes.push({ path: r.path, precondition }); },
        update: (r, data, precondition) => { writes.push({ path: r.path, data, precondition }); },
        commit: async () => {
          assert.ok(writes.length <= 500, "a batch holds at most 500 writes");
          commits.attempts += 1;
          if (commits.beforeCommit) { const hook = commits.beforeCommit; commits.beforeCommit = null; hook(); }
          if (commits.failNext || commits.attempts === commits.failAt) { commits.failNext = false; throw new Error("commit_failed"); }
          const stale = writes.find(({ path, precondition }) => precondition?.lastUpdateTime
            && (!docs.has(path) || versions.get(path) !== precondition.lastUpdateTime.version));
          if (stale) throw Object.assign(new Error("FAILED_PRECONDITION: " + stale.path), { code: 9 });
          const missing = writes.find(({ path, data }) => data && !docs.has(path));
          if (missing) throw Object.assign(new Error("NOT_FOUND: " + missing.path), { code: 5 });
          commits.count += 1;
          writes.forEach(({ path, data }) => (data ? put(path, { ...docs.get(path), ...data }) : docs.delete(path)));
        },
      };
    },
  };
  return { db, docs, commits, put };
}

const invite = (familyId, token, code, expiresAt, extra = {}) => ({
  ["family/" + familyId + "/invites/" + token]: {
    token, family_id: familyId, short_code: code, expires_at: expiresAt, used: false, created_at: new Date(expiresAt.getTime() - 7 * DAY), ...extra,
  },
});
const shortCode = (code, familyId, token, createdAt) => ({
  ["inviteShortCodes/" + code]: { family_id: familyId, invite_token: token, created_at: createdAt },
});

function seedExpiredAndLive() {
  return {
    ...invite("f1", "old", "111111", ago(38)), ...shortCode("111111", "f1", "old", ago(45)),
    ...invite("f1", "live", "222222", later(5)), ...shortCode("222222", "f1", "live", ago(2)),
  };
}

test("an invite expired 38 days ago is deleted with its short code; a live invite and its code stay", async () => {
  const { db, docs } = fakeDb(seedExpiredAndLive());
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("family/f1/invites/old"), "the expired invite is deleted");
  assert.ok(!docs.has("inviteShortCodes/111111"), "its short code is freed");
  assert.ok(docs.has("family/f1/invites/live"), "the live invite stays");
  assert.ok(docs.has("inviteShortCodes/222222"), "the live code stays");
});

test("an expired invite that was used is deleted too", async () => {
  const { db, docs } = fakeDb({
    ...invite("f1", "used", "333333", ago(31), { used: true, used_by: "u2" }), ...shortCode("333333", "f1", "used", ago(38)),
  });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("family/f1/invites/used"));
  assert.ok(!docs.has("inviteShortCodes/333333"));
});

test("a rerun is a no-op", async () => {
  const { db, docs, commits } = fakeDb(seedExpiredAndLive());
  await purgeExpiredInvitesInDb(db, NOW);
  const left = [...docs.keys()].sort();
  const committed = commits.count;
  await purgeExpiredInvitesInDb(db, NOW);
  assert.deepEqual([...docs.keys()].sort(), left, "the second run deletes nothing");
  assert.equal(commits.count, committed, "the second run commits nothing");
});

test("a short code that points at another, live invite is not deleted with the expired invite that once held it", async () => {
  const { db, docs } = fakeDb({
    ...invite("f1", "old", "444444", ago(38)),
    ...invite("f2", "new", "444444", later(6)), ...shortCode("444444", "f2", "new", ago(40)),
  });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("inviteShortCodes/444444"), "the code still points at f2's live invite");
  assert.ok(docs.has("family/f2/invites/new"));
});

test("an old short code whose invite is gone is deleted", async () => {
  const { db, docs } = fakeDb({ ...shortCode("555555", "f1", "gone", ago(40)) });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("inviteShortCodes/555555"));
});

test("an invite without expires_at is kept, because acceptJoinFamily still accepts it", async () => {
  const { db, docs } = fakeDb({
    "family/f1/invites/noexp": { token: "noexp", family_id: "f1", short_code: "666666", used: false },
    ...shortCode("666666", "f1", "noexp", ago(60)),
  });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("family/f1/invites/noexp"));
  assert.ok(docs.has("inviteShortCodes/666666"));
});

test("kept old codes at the head of the order do not starve later expired pairs", async () => {
  const { db, docs } = fakeDb({
    "family/f1/invites/noexp": { token: "noexp", family_id: "f1", short_code: "000001", used: false },
    ...shortCode("000001", "f1", "noexp", ago(60)),
    ...invite("f1", "old", "000002", ago(38)), ...shortCode("000002", "f1", "old", ago(45)),
  });
  await purgeExpiredInvitesInDb(db, NOW, { pageSize: 1 });
  assert.ok(docs.has("inviteShortCodes/000001"), "the kept code stays");
  assert.ok(!docs.has("family/f1/invites/old"), "the later expired invite is reached");
  assert.ok(!docs.has("inviteShortCodes/000002"));
});

test("a failed commit leaves the pair whole, and the next run deletes it", async () => {
  const { db, docs, commits } = fakeDb(seedExpiredAndLive());
  commits.failNext = true;
  await assert.rejects(purgeExpiredInvitesInDb(db, NOW), /commit_failed/);
  assert.ok(docs.has("family/f1/invites/old") && docs.has("inviteShortCodes/111111"), "no code is left without its invite");
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("family/f1/invites/old") && !docs.has("inviteShortCodes/111111"));
});

test("one page is one commit, so a commit failing after the first cannot split a pair", async () => {
  const { db, docs, commits } = fakeDb(seedExpiredAndLive());
  commits.failAt = 2;
  await purgeExpiredInvitesInDb(db, NOW);
  assert.equal(commits.count, 1, "a single-page run commits once");
  assert.ok(!docs.has("family/f1/invites/old") && !docs.has("inviteShortCodes/111111"));
});

test("a code freed by account deletion and reused for a live invite before the commit is not deleted, and later pages still run", async () => {
  const { db, docs, commits, put } = fakeDb({
    ...invite("f1", "old", "777777", ago(31)), ...shortCode("777777", "f1", "old", ago(39)),
    ...invite("f1", "old2", "888888", ago(31)), ...shortCode("888888", "f1", "old2", ago(38)),
  });
  commits.beforeCommit = () => {
    docs.delete("inviteShortCodes/777777");
    docs.delete("family/f1/invites/old");
    Object.entries({ ...invite("f2", "new", "777777", later(7)), ...shortCode("777777", "f2", "new", NOW) })
      .forEach(([path, data]) => put(path, data));
  };
  const result = await purgeExpiredInvitesInDb(db, NOW, { pageSize: 1 });
  assert.equal(result.racedPageCount, 1);
  assert.ok(docs.has("inviteShortCodes/777777"), "the live invite's code stays");
  assert.ok(docs.has("family/f2/invites/new"));
  assert.ok(!docs.has("family/f1/invites/old2") && !docs.has("inviteShortCodes/888888"), "the next page is purged");
});

test("an orphan code re-created for a live invite before the commit is not deleted", async () => {
  const { db, docs, commits, put } = fakeDb({ ...shortCode("555555", "f1", "gone", ago(40)) });
  commits.beforeCommit = () => Object.entries({ ...invite("f2", "new", "555555", later(7)), ...shortCode("555555", "f2", "new", NOW) })
    .forEach(([path, data]) => put(path, data));
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("inviteShortCodes/555555"), "the re-created code stays");
});

test("a pair deleted by account deletion before the commit fails only its page, and later pages still run", async () => {
  const { db, docs, commits } = fakeDb({
    ...invite("f1", "old", "777777", ago(31)), ...shortCode("777777", "f1", "old", ago(39)),
    ...invite("f1", "old2", "888888", ago(31)), ...shortCode("888888", "f1", "old2", ago(38)),
  });
  commits.beforeCommit = () => { docs.delete("inviteShortCodes/777777"); docs.delete("family/f1/invites/old"); };
  const result = await purgeExpiredInvitesInDb(db, NOW, { pageSize: 1 });
  assert.equal(result.racedPageCount, 1);
  assert.equal(result.deletedCodeCount, 1);
  assert.ok(!docs.has("family/f1/invites/old2") && !docs.has("inviteShortCodes/888888"), "the next page is purged");
});

test("an invite whose expires_at is extended before the commit is not deleted", async () => {
  const { db, docs, commits, put } = fakeDb(seedExpiredAndLive());
  commits.beforeCommit = () => put("family/f1/invites/old", { ...docs.get("family/f1/invites/old"), expires_at: later(7) });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("family/f1/invites/old"), "the extended invite stays");
  assert.ok(docs.has("inviteShortCodes/111111"), "its code stays with it");
});

// The quarantine (F6): a code whose invite expired less than 30 days ago stays, so createFamilyInvite treats it as
// taken and a lookup by it still reports invite_expired. These run the real invites.js against the fake.
function seedFamily(familyId, uid) {
  return {
    ["users/" + uid]: { family_id: familyId, member_id: "m-" + uid },
    ["family/" + familyId]: { active_parent_user_ids: [uid], archived_parent_user_ids: [] },
    ["family/" + familyId + "/members/m-" + uid]: { role: "parent", user_id: uid },
  };
}

function seedQuarantined(expiredDaysAgo) {
  const expiresAt = new Date(NOW.getTime() - expiredDaysAgo * DAY);
  return {
    ...seedFamily("f1", "u1"), ...seedFamily("f2", "u2"),
    ...invite("f1", "old", "424242", expiresAt, { created_by: "u1" }),
    ...shortCode("424242", "f1", "old", new Date(expiresAt.getTime() - 7 * DAY)),
  };
}

function pinShortCode(t, code) {
  t.mock.method(crypto, "randomInt", () => Number(code));
}

test("a code whose invite expired 30 days minus 1 ms ago is not reused for another family", async (t) => {
  const { db, docs } = fakeDb(seedQuarantined(QUARANTINE_DAYS - 1 / DAY));
  currentDb = db;
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("inviteShortCodes/424242") && docs.has("family/f1/invites/old"), "the purge keeps the pair");
  pinShortCode(t, "424242");
  await assert.rejects(createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW), /invite_short_code_exhausted/);
  assert.equal(docs.get("inviteShortCodes/424242").family_id, "f1", "the code still points at the expired invite");
});

test("a code whose invite expired exactly 30 days ago is freed and can be reused", async (t) => {
  const { db, docs } = fakeDb(seedQuarantined(QUARANTINE_DAYS));
  currentDb = db;
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("inviteShortCodes/424242") && !docs.has("family/f1/invites/old"), "the purge frees the pair");
  pinShortCode(t, "424242");
  const created = await createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW);
  assert.equal(created.shortCode, "424242");
  assert.equal(docs.get("inviteShortCodes/424242").family_id, "f2");
});

test("inside the quarantine a lookup and an accept of the old code report invite_expired, never a live invite", async () => {
  for (const days of [1 / DAY, 1, 2, 7, 29, QUARANTINE_DAYS - 1 / DAY]) {
    const { db } = fakeDb(seedQuarantined(days));
    currentDb = db;
    await purgeExpiredInvitesInDb(db, NOW);
    await assert.rejects(lookupFamilyInvite("db", { shortCode: "424242" }, NOW), /invite_expired/, "lookup, " + days + " days");
    await assert.rejects(
      acceptJoinFamily("db", { uid: "u3", userId: "u3", familyId: "f1", inviteToken: "old" }, NOW),
      /invite_expired/,
      "accept, " + days + " days",
    );
  }
});

test("an orphan code is kept until 37 days after it was written, the latest its invite could leave the quarantine", async () => {
  const keep = fakeDb({ ...shortCode("515151", "f1", "gone", new Date(NOW.getTime() - (37 * DAY - 1))) });
  await purgeExpiredInvitesInDb(keep.db, NOW);
  assert.ok(keep.docs.has("inviteShortCodes/515151"), "the orphan code stays inside the quarantine");
  const free = fakeDb({ ...shortCode("515151", "f1", "gone", ago(37)) });
  await purgeExpiredInvitesInDb(free.db, NOW);
  assert.ok(!free.docs.has("inviteShortCodes/515151"));
});

test("the purge never deletes a live invite or its code, whatever the code's age", async () => {
  for (const expires of [later(7), later(1), new Date(NOW.getTime() + 1)]) {
    for (const codeAge of [0, 8, 37, 60, 400]) {
      const { db, docs } = fakeDb({ ...invite("f1", "live", "616161", expires), ...shortCode("616161", "f1", "live", ago(codeAge)) });
      await purgeExpiredInvitesInDb(db, NOW);
      assert.ok(docs.has("family/f1/invites/live") && docs.has("inviteShortCodes/616161"), expires.toISOString() + " " + codeAge);
    }
  }
});

// Account deletion step 3 and purgeFamily (issue #140) free a family's invites through quarantineInviteShortCodes:
// the invites go, the code documents stay marked with reusable_after, server time plus the quarantine.
async function deleteInvitesLikeAccountDeletion(db, familyId, tokens, now, { afterInviteRead = async () => {} } = {}) {
  const inviteSnaps = await db.getAll(...tokens.map((token) => db.collection("family").doc(familyId).collection("invites").doc(token)));
  await afterInviteRead();
  await quarantineInviteShortCodes(db, inviteSnaps, familyId, now);
  for (const snap of inviteSnaps) currentDocs.delete(snap.ref.path);
}
let currentDocs = null;

function seedAccountDeletion(expiresAt) {
  return {
    ...seedFamily("f1", "u1"), ...seedFamily("f2", "u2"),
    ...invite("f1", "byu1", "434343", expiresAt, { created_by: "u1" }),
    ...shortCode("434343", "f1", "byu1", new Date(expiresAt.getTime() - 7 * DAY)),
  };
}

for (const [label, expiresAt] of [["a live invite", later(6)], ["an invite expired 29 days ago", ago(29)]]) {
  test(`after an account deletion frees ${label}, its code is not handed out inside 30 days and a lookup gets invite_expired`, async (t) => {
    const { db, docs } = fakeDb(seedAccountDeletion(expiresAt));
    currentDb = db;
    currentDocs = docs;
    await deleteInvitesLikeAccountDeletion(db, "f1", ["byu1"], NOW);
    assert.ok(!docs.has("family/f1/invites/byu1"), "the invite itself is deleted");
    await assert.rejects(lookupFamilyInvite("db", { shortCode: "434343" }, NOW), /invite_expired/);
    pinShortCode(t, "434343");
    const justBefore = new Date(later(QUARANTINE_DAYS).getTime() - 1);
    for (const at of [NOW, later(1), justBefore]) {
      await purgeExpiredInvitesInDb(db, at);
      assert.ok(docs.has("inviteShortCodes/434343"), "the purge keeps the code at " + at.toISOString());
      await assert.rejects(createFamilyInvite("db", { uid: "u2", familyId: "f2" }, at), /invite_short_code_exhausted/, at.toISOString());
      await assert.rejects(lookupFamilyInvite("db", { shortCode: "434343" }, at), /invite_expired/, at.toISOString());
    }
    assert.equal(docs.get("inviteShortCodes/434343").family_id, "f1");
  });
}

test("a code quarantined by account deletion is freed by the purge once reusable_after and the scan cutoff have passed", async (t) => {
  const { db, docs } = fakeDb(seedAccountDeletion(ago(29)));
  currentDb = db;
  currentDocs = docs;
  await deleteInvitesLikeAccountDeletion(db, "f1", ["byu1"], NOW);
  await purgeExpiredInvitesInDb(db, later(QUARANTINE_DAYS));
  assert.ok(!docs.has("inviteShortCodes/434343"), "the purge frees the code");
  pinShortCode(t, "434343");
  const created = await createFamilyInvite("db", { uid: "u2", familyId: "f2" }, later(QUARANTINE_DAYS));
  assert.equal(created.shortCode, "434343");
});

test("account deletion does not mark a code that the purge freed and another family took after the invite read", async (t) => {
  const { db, docs } = fakeDb(seedAccountDeletion(ago(31)));
  currentDb = db;
  currentDocs = docs;
  await deleteInvitesLikeAccountDeletion(db, "f1", ["byu1"], NOW, {
    afterInviteRead: async () => {
      assert.equal((await purgeExpiredInvitesInDb(db, NOW)).deletedCodeCount, 1, "the purge frees the old code");
      pinShortCode(t, "434343");
      assert.equal((await createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW)).shortCode, "434343");
    },
  });
  assert.equal(docs.get("inviteShortCodes/434343").reusable_after, undefined, "f2's live code is not quarantined");
  assert.equal((await lookupFamilyInvite("db", { shortCode: "434343" }, NOW)).familyId, "f2");
});

test("account deletion still deletes the invites when the purge deletes one of their codes while they are marked", async () => {
  const { db, docs, commits } = fakeDb({
    ...seedAccountDeletion(ago(31)),
    ...invite("f1", "live", "222222", later(5), { created_by: "u1" }), ...shortCode("222222", "f1", "live", ago(2)),
  });
  currentDocs = docs;
  let raced = false;
  const purgeOldPair = () => {
    if (raced) return;
    raced = true;
    docs.delete("inviteShortCodes/434343");
    docs.delete("family/f1/invites/byu1");
  };
  commits.beforeCommit = purgeOldPair;
  commits.beforeTransactionCommit = purgeOldPair;
  await deleteInvitesLikeAccountDeletion(db, "f1", ["byu1", "live"], NOW);
  assert.ok(raced, "the purge ran between the read of the codes and their commit");
  assert.ok(!docs.has("family/f1/invites/live") && !docs.has("family/f1/invites/byu1"), "both invites are deleted");
  assert.ok(docs.get("inviteShortCodes/222222").reusable_after > NOW, "the live code is quarantined");
});

test("account deletion does not mark a code that another family took between the read of the codes and their commit", async (t) => {
  const { db, docs, commits, put } = fakeDb(seedAccountDeletion(ago(31)));
  currentDb = db;
  currentDocs = docs;
  let raced = false;
  const reassign = () => {
    if (raced) return;
    raced = true;
    docs.delete("inviteShortCodes/434343");
    Object.entries({ ...invite("f2", "new", "434343", later(7)), ...shortCode("434343", "f2", "new", NOW) })
      .forEach(([path, data]) => put(path, data));
  };
  commits.beforeCommit = reassign;
  commits.beforeTransactionCommit = reassign;
  await deleteInvitesLikeAccountDeletion(db, "f1", ["byu1"], NOW).catch(() => {});
  assert.ok(raced, "the code was reassigned between the read and the commit");
  assert.equal(docs.get("inviteShortCodes/434343").family_id, "f2");
  assert.equal(docs.get("inviteShortCodes/434343").reusable_after, undefined, "f2's live code is not quarantined");
});

// Each createFamilyInvite collision check alone (review finding 2), and the retry past a held code (finding 3).
test("createFamilyInvite refuses an orphan code inside its 37 days by the code document alone", async (t) => {
  const { db, docs } = fakeDb({
    ...seedFamily("f2", "u2"),
    ...shortCode("515151", "f1", "gone", new Date(NOW.getTime() - (37 * DAY - 1))),
  });
  currentDb = db;
  await purgeExpiredInvitesInDb(db, NOW);
  pinShortCode(t, "515151");
  await assert.rejects(createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW), /invite_short_code_exhausted/);
  assert.equal(docs.get("inviteShortCodes/515151").family_id, "f1");
});

test("createFamilyInvite refuses a code that an invite holds without a code document, by the invite query alone", async (t) => {
  const { db, docs } = fakeDb({ ...seedFamily("f2", "u2"), ...invite("f1", "nocode", "626262", later(3)) });
  currentDb = db;
  pinShortCode(t, "626262");
  await assert.rejects(createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW), /invite_short_code_exhausted/);
  assert.ok(!docs.has("inviteShortCodes/626262"), "no code document is written for the held code");
});

test("createFamilyInvite retries past a held code and returns the next free one", async (t) => {
  const { db, docs } = fakeDb(seedQuarantined(1));
  currentDb = db;
  const draws = ["424242", "737373"];
  t.mock.method(crypto, "randomInt", () => Number(draws.shift()));
  const created = await createFamilyInvite("db", { uid: "u2", familyId: "f2" }, NOW);
  assert.equal(created.shortCode, "737373");
  assert.equal(draws.length, 0, "the held code was drawn first");
  assert.equal(docs.get("inviteShortCodes/424242").family_id, "f1", "the held code is untouched");
  assert.equal(docs.get("inviteShortCodes/737373").family_id, "f2");
});
