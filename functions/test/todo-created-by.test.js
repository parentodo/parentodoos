"use strict";

// OQ2 (account deletion, owner 2026-11-25): every new Todo records the Member that created it
// (created_by_member_id), so a later "delete the Todos this parent made" step has data. On the server the only
// Todo creator is the Guide upgrade's add, built by canonicalGuideTodo; a system add has no creator (null).

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { canonicalGuideTodo } = require("../src/subscriptions");

const item = { id: "i1", title: "t", schedule_rule: { calendar: "gregorian", distance: { day: 1 }, windowDuration: { day: 7 } } };
const base = {
  item, guideId: "g", subscriptionId: "g__child", memberId: "child",
  member: { birth_civil_date: "2020-01-01" }, subscription: {}, approved: { version: 2, hash: "v2" },
  now: new Date("2026-11-25T00:00:00Z"), actorMemberId: "system",
};

test("canonicalGuideTodo refuses to build a Todo without an explicit creator", () => {
  assert.throws(() => canonicalGuideTodo(base), /created_by_member_id_required/);
});

test("canonicalGuideTodo records the creator it is given, null for a system add", () => {
  assert.equal(canonicalGuideTodo({ ...base, createdByMemberId: null }).created_by_member_id, null);
  assert.equal(canonicalGuideTodo({ ...base, createdByMemberId: "parent-1" }).created_by_member_id, "parent-1");
});

// Every server file that calls .set( or .create( (a Firestore write, or a Map), found recursively, whatever it targets:
// a Todo written through a passed ref or a single-quoted path is caught here too. Each entry says what it writes; a
// new file that writes must name itself, and a new Todo create must go through canonicalGuideTodo with
// createdByMemberId. The behaviour backstop (support/todo-creator-scan.js, in the emulator suites) catches the rest.
const SRC_WRITERS = {
  "account-deletion-steps.js": "the account deletion fence document; never a Todo",
  "account-deletion.js": "the account deletion record and its step markers, created once; never a Todo",
  "anchor-recalculation-writes.js": "recalculation operation documents; Todos are updated, never created",
  "anchor-recalculation.js": "recalculation operation and marker documents; Todos are updated",
  "custom-todos.js": "the custom Todo window receipt; the app creates the Todo",
  "family-purge.js": "the purgedFamilies marker; never a Todo",
  "guide-upgrade-apply.js": "the staged Guide upgrade add (canonicalGuideTodo, createdByMemberId null) and the operation",
  "guide-upgrade-finalize.js": "the Guide upgrade add itself (the staged canonicalGuideTodo payload), keeping an earlier creator",
  "invites.js": "invites, short codes, the invite lookup rate limit, and the joining parent's Member and users link",
  "lifecycle-operations-store.js": "lifecycle operation, target and marker documents",
  "todo-lifecycle.js": "the hard-delete receipt; Todos are updated or deleted",
};

test("every server file that writes is listed with what it writes", () => {
  const dir = path.join(__dirname, "..", "src");
  const found = [];
  const walk = (current) => {
    for (const entry of fs.readdirSync(current, { withFileTypes: true })) {
      const full = path.join(current, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".js") && /\.(set|create)\(/.test(fs.readFileSync(full, "utf8"))) found.push(path.relative(dir, full));
    }
  };
  walk(dir);
  assert.deepEqual(found.sort(), Object.keys(SRC_WRITERS).sort(),
    "a server file now writes: if it creates a Todo, build it with canonicalGuideTodo and createdByMemberId, then list the file here with what it writes");
});
