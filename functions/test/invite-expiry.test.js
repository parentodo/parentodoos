"use strict";
// purgeExpiredInvites (L69 part 2) against a fake Firestore: an invite whose expires_at has passed is deleted with the
// short code that points at it, in one batch. A live invite, and a code that points at another invite, stay.
const test = require("node:test");
const assert = require("node:assert/strict");
const { purgeExpiredInvitesInDb } = require("../src/maintenance");

const DAY = 24 * 60 * 60 * 1000;
const NOW = new Date("2026-11-27T09:00:00Z");
const ago = (days) => new Date(NOW.getTime() - days * DAY);
const later = (days) => new Date(NOW.getTime() + days * DAY);

function fakeDb(seed) {
  const docs = new Map();
  const versions = new Map();
  let clock = 0;
  const put = (path, data) => { docs.set(path, data); versions.set(path, (clock += 1)); };
  Object.entries(seed).forEach(([path, data]) => put(path, data));
  const commits = { count: 0, attempts: 0, failNext: false, failAt: null, beforeCommit: null };
  const ref = (path) => ({
    path,
    id: path.split("/").pop(),
    collection: (name) => collection(path + "/" + name),
  });
  const snap = (r) => {
    const data = docs.get(r.path);
    const updateTime = data === undefined ? undefined : { version: versions.get(r.path) };
    return { id: r.id, ref: r, exists: data !== undefined, data: () => data, updateTime };
  };
  const query = (prefix, filters, order, limit, after) => ({
    where: (field, op, value) => {
      assert.equal(op, "<=", "the fake supports only <=");
      return query(prefix, [...filters, { field, value }], order, limit, after);
    },
    orderBy: (field) => query(prefix, filters, field, limit, after),
    limit: (n) => query(prefix, filters, order, n, after),
    startAfter: (doc) => query(prefix, filters, order, limit, doc),
    get: async () => {
      let rows = [...docs.keys()]
        .filter((path) => path.startsWith(prefix + "/") && !path.slice(prefix.length + 1).includes("/"))
        .map((path) => snap(ref(path)))
        .filter((s) => filters.every(({ field, value }) => s.data()[field] instanceof Date && s.data()[field] <= value));
      if (order) rows.sort((a, b) => a.data()[order] - b.data()[order] || a.id.localeCompare(b.id));
      if (after) {
        const key = after.data()[order];
        rows = rows.filter((s) => s.data()[order] > key || (s.data()[order] - key === 0 && s.id > after.id));
      }
      if (limit != null) rows = rows.slice(0, limit);
      return { docs: rows, size: rows.length, empty: rows.length === 0 };
    },
  });
  const collection = (path) => ({ ...query(path, [], null, null, null), doc: (id) => ref(path + "/" + id) });
  const db = {
    collection,
    getAll: async (...refs) => refs.map(snap),
    batch() {
      const deletes = [];
      return {
        delete: (r, precondition) => { deletes.push({ path: r.path, precondition }); },
        commit: async () => {
          assert.ok(deletes.length <= 500, "a batch holds at most 500 writes");
          commits.attempts += 1;
          if (commits.beforeCommit) { const hook = commits.beforeCommit; commits.beforeCommit = null; hook(); }
          if (commits.failNext || commits.attempts === commits.failAt) { commits.failNext = false; throw new Error("commit_failed"); }
          const stale = deletes.find(({ path, precondition }) => precondition?.lastUpdateTime
            && (!docs.has(path) || versions.get(path) !== precondition.lastUpdateTime.version));
          if (stale) throw Object.assign(new Error("FAILED_PRECONDITION: " + stale.path), { code: 9 });
          commits.count += 1;
          deletes.forEach(({ path }) => docs.delete(path));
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
    ...invite("f1", "old", "111111", ago(8)), ...shortCode("111111", "f1", "old", ago(15)),
    ...invite("f1", "live", "222222", later(5)), ...shortCode("222222", "f1", "live", ago(2)),
  };
}

test("an invite expired 8 days ago is deleted with its short code; a live invite and its code stay", async () => {
  const { db, docs } = fakeDb(seedExpiredAndLive());
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("family/f1/invites/old"), "the expired invite is deleted");
  assert.ok(!docs.has("inviteShortCodes/111111"), "its short code is freed");
  assert.ok(docs.has("family/f1/invites/live"), "the live invite stays");
  assert.ok(docs.has("inviteShortCodes/222222"), "the live code stays");
});

test("an expired invite that was used is deleted too", async () => {
  const { db, docs } = fakeDb({
    ...invite("f1", "used", "333333", ago(1), { used: true, used_by: "u2" }), ...shortCode("333333", "f1", "used", ago(8)),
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
    ...invite("f1", "old", "444444", ago(8)),
    ...invite("f2", "new", "444444", later(6)), ...shortCode("444444", "f2", "new", ago(9)),
  });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("inviteShortCodes/444444"), "the code still points at f2's live invite");
  assert.ok(docs.has("family/f2/invites/new"));
});

test("an old short code whose invite is gone is deleted", async () => {
  const { db, docs } = fakeDb({ ...shortCode("555555", "f1", "gone", ago(10)) });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(!docs.has("inviteShortCodes/555555"));
});

test("an invite without expires_at is kept, because acceptJoinFamily still accepts it", async () => {
  const { db, docs } = fakeDb({
    "family/f1/invites/noexp": { token: "noexp", family_id: "f1", short_code: "666666", used: false },
    ...shortCode("666666", "f1", "noexp", ago(30)),
  });
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("family/f1/invites/noexp"));
  assert.ok(docs.has("inviteShortCodes/666666"));
});

test("kept old codes at the head of the order do not starve later expired pairs", async () => {
  const { db, docs } = fakeDb({
    "family/f1/invites/noexp": { token: "noexp", family_id: "f1", short_code: "000001", used: false },
    ...shortCode("000001", "f1", "noexp", ago(30)),
    ...invite("f1", "old", "000002", ago(8)), ...shortCode("000002", "f1", "old", ago(15)),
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
    ...invite("f1", "old", "777777", ago(1)), ...shortCode("777777", "f1", "old", ago(9)),
    ...invite("f1", "old2", "888888", ago(1)), ...shortCode("888888", "f1", "old2", ago(8)),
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
  const { db, docs, commits, put } = fakeDb({ ...shortCode("555555", "f1", "gone", ago(10)) });
  commits.beforeCommit = () => Object.entries({ ...invite("f2", "new", "555555", later(7)), ...shortCode("555555", "f2", "new", NOW) })
    .forEach(([path, data]) => put(path, data));
  await purgeExpiredInvitesInDb(db, NOW);
  assert.ok(docs.has("inviteShortCodes/555555"), "the re-created code stays");
});

test("a pair deleted by account deletion before the commit fails only its page, and later pages still run", async () => {
  const { db, docs, commits } = fakeDb({
    ...invite("f1", "old", "777777", ago(1)), ...shortCode("777777", "f1", "old", ago(9)),
    ...invite("f1", "old2", "888888", ago(1)), ...shortCode("888888", "f1", "old2", ago(8)),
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
