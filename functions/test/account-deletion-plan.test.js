"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const { planFamilyDetach, retryBackoffMs, reauthRequired } = require("../src/account-deletion-plan");

const NOW = new Date("2026-01-05T09:00:00Z");
const EARLIER = new Date("2025-12-01T00:00:00Z");

function family(fields) {
  return { id: "f1", created_by: "a", user_ids: [], active_parent_user_ids: [], archived_parent_user_ids: [], deleted_at: null, ...fields };
}

test("planFamilyDetach: another active parent remains, so the case is shared and the Member is anonymized", () => {
  const plan = planFamilyDetach(
    family({ user_ids: ["a", "b"], active_parent_user_ids: ["a", "b"] }), "a",
    [{ id: "a", name: "Mom", user_id: "a", archived_at: null, revision: 2 }], NOW,
  );
  assert.equal(plan.familyCase, "shared");
  assert.deepEqual(plan.familyUpdate, {
    user_ids: ["b"], active_parent_user_ids: ["b"], archived_parent_user_ids: [], created_by: null, updated_at: NOW,
  });
  assert.deepEqual(plan.memberUpdates, [{
    id: "a",
    fields: {
      name: "", user_id: null, archived_at: NOW, archived_by: "system", deletion_reason: "accountDeleted", revision: 3, updated_at: NOW,
    },
  }]);
  assert.deepEqual(plan.memberIds, ["a"]);
});

test("planFamilyDetach: an invited parent keeps created_by and the Member id", () => {
  const plan = planFamilyDetach(
    family({ created_by: "b", user_ids: ["a", "b"], active_parent_user_ids: ["a", "b"] }), "a",
    [{ id: "random-member", user_id: "a" }], NOW,
  );
  assert.equal(plan.familyUpdate.created_by, undefined, "created_by is untouched when it is not the uid");
  assert.deepEqual(plan.memberIds, ["random-member"]);
});

test("planFamilyDetach: a parent who left earlier keeps the leave-time archived_at as formerMember", () => {
  const plan = planFamilyDetach(
    family({ user_ids: ["a", "b"], active_parent_user_ids: ["b"], archived_parent_user_ids: ["a"] }), "a",
    [{ id: "a", user_id: "a", archived_at: EARLIER }], NOW,
  );
  assert.equal(plan.familyCase, "formerMember");
  assert.equal(plan.memberUpdates[0].fields.archived_at, EARLIER);
  assert.deepEqual(plan.familyUpdate.archived_parent_user_ids, []);
});

test("planFamilyDetach: the last parent schedules the purge now and writes no Member", () => {
  const plan = planFamilyDetach(family({ user_ids: ["a"], active_parent_user_ids: ["a"] }), "a", [{ id: "a", user_id: "a" }], NOW);
  assert.equal(plan.familyCase, "lastParent");
  assert.deepEqual(plan.familyUpdate, {
    user_ids: [], active_parent_user_ids: [], archived_parent_user_ids: [],
    deleted_at: NOW, scheduled_hard_delete_at: NOW, deletion_requested_by: "system", updated_at: NOW,
  });
  assert.deepEqual(plan.memberUpdates, []);
});

test("planFamilyDetach: a sole parent who left earlier is a lastParent and keeps the earlier deleted_at", () => {
  const plan = planFamilyDetach(
    family({ user_ids: ["a"], archived_parent_user_ids: ["a"], deleted_at: EARLIER, scheduled_hard_delete_at: new Date("2026-02-01T00:00:00Z") }),
    "a", [{ id: "a", user_id: "a", archived_at: EARLIER }], NOW,
  );
  assert.equal(plan.familyCase, "lastParent");
  assert.equal(plan.familyUpdate.deleted_at, EARLIER);
  assert.equal(plan.familyUpdate.scheduled_hard_delete_at, NOW, "the purge moves to now (Q2)");
});

test("planFamilyDetach: a family that no longer names the uid needs no write", () => {
  assert.equal(planFamilyDetach(family({ user_ids: ["b"], active_parent_user_ids: ["b"] }), "a", [], NOW), null);
});

test("retryBackoffMs doubles from one minute and stops at one hour", () => {
  assert.deepEqual([1, 2, 3, 6, 7, 20].map(retryBackoffMs), [60000, 120000, 240000, 1920000, 3600000, 3600000]);
});

test("reauthRequired: auth_time older than 300 s needs a fresh login", () => {
  const seconds = NOW.getTime() / 1000;
  assert.equal(reauthRequired(seconds - 300, NOW), false);
  assert.equal(reauthRequired(seconds - 301, NOW), true);
  assert.equal(reauthRequired(undefined, NOW), true);
});
