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

// The server files that write next to a todos reference. A file that starts creating Todos must go through
// canonicalGuideTodo; adding it here is the review point. Each entry says what it writes.
const TODO_WRITERS = {
  "anchor-recalculation-writes.js": "recalculation operation documents; Todos are updated, never created",
  "anchor-recalculation.js": "recalculation operation and marker documents; Todos are updated",
  "guide-upgrade-apply.js": "the only Todo creator: the staged add from canonicalGuideTodo",
  "todo-lifecycle.js": "the hard-delete receipt; Todos are updated or deleted",
};

test("only the listed server files write next to a todos reference", () => {
  const dir = path.join(__dirname, "..", "src");
  const found = fs.readdirSync(dir).filter((name) => name.endsWith(".js")).filter((name) => {
    const text = fs.readFileSync(path.join(dir, name), "utf8");
    return /collection(Group)?\("todos"\)/.test(text) && /\.(set|create)\(/.test(text);
  }).sort();
  assert.deepEqual(found, Object.keys(TODO_WRITERS).sort(),
    "a server file now writes next to a todos reference: a new Todo create must use canonicalGuideTodo with createdByMemberId, then list the file here");
});
