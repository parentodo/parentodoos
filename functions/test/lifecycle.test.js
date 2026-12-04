const test = require("node:test");
const assert = require("node:assert/strict");
const {
  addDays,
  archiveFields,
  planExpiredTodoPurge,
  planTerminalOperationCleanup,
  familyHardDeleteEligibility,
  planMemberHardDeleteCascade,
  planMemberAnchorRecalculation,
  planFamilyHardDelete,
  planCriticalGuideUpgrade,
  canonicalAnchorSource,
  anchorFingerprint,
  anchorChanged,
  isTerminalMember,
  terminalMemberReason,
  resolveWindow,
} = require("../src/lifecycle");
const {
  planChainShiftCommit,
  selectShiftScope,
  scopedRevisions,
  sortChainCandidates,
  anchorConflictTodoIds,
} = require("../src/lifecycle-shift");
const {
  operationManifest,
  operationChunk,
  targetRows,
  targetOrdinal,
  OPERATION_STATES,
  deterministicOperationId,
  retryBackoff,
  retryableOperation,
  canClaimLease,
  leaseFor,
} = require("../src/lifecycle-operations");
const { anchorRecalcPermanentError } = require("../src/firestore-adapter");

test("retryable operations back off, fence active leases, and preserve terminal failure", () => {
  const now = new Date("2026-06-01T12:00:00.000Z");
  assert.equal(retryBackoff(0, now).toISOString(), "2026-06-01T12:00:01.000Z");
  assert.equal(retryBackoff(99, now).toISOString(), "2026-06-01T12:05:00.000Z");
  assert.equal(retryableOperation(new Error("boom"), 0, now).state, OPERATION_STATES.RETRYABLE);
  assert.equal(retryableOperation(new Error("boom"), 4, now).state, OPERATION_STATES.FAILED_PERMANENT);
  const lease = leaseFor("operation-1", "worker-a", now, 60000);
  assert.equal(canClaimLease({ lease }, "worker-b", now), false);
  assert.equal(canClaimLease({ lease }, "worker-b", new Date(now.getTime() + 60000)), true);
});
test("anchor recalc failure classification keeps transient retries separate from permanent protocol errors", () => {
  assert.equal(anchorRecalcPermanentError(new Error("marker_mismatch")), true);
  assert.equal(anchorRecalcPermanentError(new Error("network unavailable")), false);
});
test("anchor fingerprint ignores non-anchor edits and terminal guards are explicit", () => {
  const baseline = {
    birth_date: "2020-01-01T00:00:00.000Z", is_born: true,
    anchors: { school: { day: "2030-03-02" } }, name: "Before", updated_at: "2026-01-01T00:00:00.000Z",
  };
  const auditOnly = { ...baseline, name: "After", updated_at: "2026-01-02T00:00:00.000Z" };
  assert.deepEqual(Object.keys(canonicalAnchorSource(baseline)), ["birth_date", "birth_civil_date"]);
  assert.equal(anchorChanged(baseline, auditOnly), false);
  assert.equal(anchorChanged(baseline, { ...baseline, birth_date: "2020-01-02T00:00:00.000Z" }), true);
  assert.equal(isTerminalMember({ archived_at: "2026-01-01T00:00:00.000Z" }), true);
  assert.equal(terminalMemberReason({ deleted_at: "2026-01-01T00:00:00.000Z" }), "member_deleted");
  assert.equal(terminalMemberReason(null), "member_missing");
});

test("anchor operation event identity is deterministic across retries", () => {
  const fingerprint = anchorFingerprint({ birth_date: "2020-01-02T00:00:00.000Z", is_born: true, anchors: null });
  const first = deterministicOperationId("member-anchor-recalc-v2", "family-1", "member-1", "event-1", fingerprint, "parentodo-dev");
  assert.equal(first, deterministicOperationId("member-anchor-recalc-v2", "family-1", "member-1", "event-1", fingerprint, "parentodo-dev"));
  assert.notEqual(first, deterministicOperationId("member-anchor-recalc-v2", "family-1", "member-1", "event-2", fingerprint, "parentodo-dev"));
});
test("operation manifest is frozen, deterministic, and bounded to 400 writes", () => {
  const operationId = deterministicOperationId("cascade", "family-a", "member-a", 1, "pub-hash");
  const targets = Array.from({ length: 501 }, (_, index) => `todo-${String(index).padStart(3, "0")}`);
  const rows = targetRows({ operationId, targets });
  const manifest = operationManifest({ operationId, type: "cascade", targets });
  assert.equal(manifest.state, OPERATION_STATES.PREPARED);
  assert.equal(manifest.targetCount, 501);
  assert.equal("targetManifest" in manifest, false);
  assert.match(manifest.manifestDigest, /^[a-f0-9]{64}$/);
  assert.equal(targetOrdinal(2), "000000000002");
  const chunk = operationChunk({ manifest, targets: rows, requested: 501 });
  assert.equal(chunk.targets.length, 399);
  assert.equal(chunk.withinLimit, true);
  assert.equal(chunk.writes, 400);
  const resumed = operationChunk({
    manifest,
    targets: rows,
    cursor: chunk.nextCursor,
    requested: 501,
  });
  assert.equal(resumed.targets.length, 102);
  assert.equal(resumed.complete, true);
});
test("anchor target paging preserves every target across protocol boundary sizes", () => {
  for (const count of [0, 1, 100, 101, 499, 500, 1001]) {
    const operationId = `anchor-${count}`;
    const targets = Array.from({ length: count }, (_, index) => `todo-${String(index).padStart(4, "0")}`);
    const rows = targetRows({ operationId, targets });
    const visited = [];
    for (let cursor = 0; cursor < rows.length; cursor += 100) {
      visited.push(...rows.slice(cursor, cursor + 100).map((row) => row.targetId));
    }
    assert.deepEqual(visited, targets);
    assert.equal(new Set(visited).size, count);
    assert.equal(rows.at(-1)?.ordinal ?? null, count ? count - 1 : null);
  }
});

const now = new Date("2026-06-01T12:00:00.000Z");
test("Gregorian component resolution clamps month ends and preserves full relative offsets", () => {
  const { resolveWindow } = require("../src/lifecycle");
  const window = resolveWindow(
    new Date("2024-01-31T12:00:00.000Z"),
    { distance: { month: 1, day: 2 }, windowDuration: { weekOfMonth: 1 } },
  );
  assert.equal(window.window_start, "2024-03-02");
  assert.equal(window.window_end, "2024-03-08");
});

test("archiveFields uses archived status with pending_purge_at 30 days later", () => {
  const fields = archiveFields("pending", now);
  assert.equal(fields.status, "archived");
  assert.equal(fields.archived_at.toISOString(), now.toISOString());
  assert.equal(fields.archived_by, "system");
  assert.equal(fields.updated_by, "system");
  assert.equal(fields.deleted_at, null);
  assert.equal(fields.previous_status, "pending");
  assert.equal(fields.pending_purge_at.toISOString(), addDays(now, 30).toISOString());
});

test("expired purge selects archived todos whose retention window ended", () => {
  const plan = planExpiredTodoPurge({
    todos: [
      { id: "expired", status: "archived", pending_purge_at: "2026-05-01T00:00:00.000Z" },
      { id: "future", status: "archived", pending_purge_at: "2026-07-01T00:00:00.000Z" },
      { id: "pending", status: "pending", pending_purge_at: "2026-05-01T00:00:00.000Z" },
    ],
  }, now);
  assert.deepEqual(plan.todoIds, ["expired"]);
});
test("REQ-012 terminal operation cleanup plans only terminal operations older than seven days", () => {
  const cleanupNow = new Date("2026-06-01T12:00:00.000Z");
  const operations = [
    { id: "ack-old", state: "acknowledged", updated_at: "2026-05-24T12:00:00.000Z" },
    { id: "ack-second", state: "acknowledged", updated_at: "2026-05-23T12:00:00.000Z" },
    { id: "rejected-old", state: "rejected", updated_at: "2026-05-24T12:00:00.000Z" },
    { id: "queued-old", state: "queued", updated_at: "2026-05-01T12:00:00.000Z" },
    { id: "terminal-boundary", state: "acknowledged", updated_at: "2026-05-25T12:00:00.000Z" },
    { id: "terminal-fresh", state: "rejected", updated_at: "2026-05-31T12:00:00.000Z" },
  ];

  const fullPlan = planTerminalOperationCleanup({ operations }, cleanupNow, 10);
  assert.equal(fullPlan.cutoff.toISOString(), "2026-05-25T12:00:00.000Z");
  assert.deepEqual(fullPlan.operationIds, ["ack-old", "ack-second", "rejected-old"]);
  assert.equal(fullPlan.remainingOperationCount, 0);

  const chunkPlan = planTerminalOperationCleanup({ operations }, cleanupNow, 2);
  assert.deepEqual(chunkPlan.operationIds, ["ack-old", "ack-second"]);
  assert.equal(chunkPlan.remainingOperationCount, 1);
});

test("member hard delete archives pending todos and preserves completed history", () => {
  const plan = planMemberHardDeleteCascade({
    todos: [
      { id: "todo-1", subject_member_id: "child-3", status: "pending" },
      { id: "todo-2", subject_member_id: "child-3", status: "done", completed_at: now, completed_by: "parent-1" },
      { id: "todo-3", subject_member_id: "child-2", status: "pending" },
      { id: "todo-4", subject_member_id: "child-3", status: "archived" },
    ],
    subscriptions: [
      { id: "guide-a__child-3", subject_member_id: "child-3" },
      { id: "guide-a__child-2", subject_member_id: "child-2" },
    ],
  }, "child-3", now);
  assert.deepEqual(plan.todoUpdates.map((row) => row.id), ["todo-1"]);
  assert.deepEqual(plan.subscriptionIds, ["guide-a__child-3"]);
  assert.equal(plan.todoUpdates[0].fields.status, "archived");
  assert.equal(plan.todoUpdates[0].fields.pending_purge_at.toISOString(), "2026-07-01T12:00:00.000Z");
  assert.equal(plan.todoUpdates.some((row) => row.id === "todo-2"), false);
});

test("family hard delete is eligible only when deleted and scheduled time expired", () => {
  assert.deepEqual(
    familyHardDeleteEligibility({
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
      user_ids: ["u1"],
      active_parent_user_ids: [],
      archived_parent_user_ids: ["u1"],
    }, now),
    { eligible: true, reason: "eligible", userIds: ["u1"] },
  );
  assert.deepEqual(
    familyHardDeleteEligibility({
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
      active_parent_user_ids: ["u1"],
    }, now),
    { eligible: false, reason: "active_parents_remaining" },
  );
  assert.deepEqual(
    familyHardDeleteEligibility({
      id: "fam",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
    }, now),
    { eligible: false, reason: "missing_deleted_at" },
  );
  assert.deepEqual(
    familyHardDeleteEligibility({
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-07-01T00:00:00.000Z",
    }, now),
    { eligible: false, reason: "not_due" },
  );
});

test("family hard delete plans stale user cleanup only for matching family links", () => {
  const plan = planFamilyHardDelete({
    family: {
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
      user_ids: ["u1", "u2"],
      active_parent_user_ids: [],
      archived_parent_user_ids: ["u1", "u3"],
      deletion_requested_by: "u4",
    },
    users: {
      u1: { family_id: "fam" },
      u2: { family_id: "other" },
      u3: { family_id: null },
      u4: { family_id: "fam" },
    },
    subcollectionCounts: {},
  }, now);
  assert.equal(plan.ok, true);
  assert.deepEqual(plan.userIds, ["u1", "u2", "u3", "u4"]);
  assert.deepEqual(plan.userIdsToClear, ["u1", "u4"]);
  assert.equal(plan.deleteFamily, true);
});

test("family hard delete chunks subcollection deletes and leaves family until empty", () => {
  const plan = planFamilyHardDelete({
    family: {
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
    },
    subcollectionCounts: {
      todos: 350,
      guides: 100,
      members: 2,
    },
  }, now, 400);
  assert.equal(plan.ok, true);
  assert.equal(plan.reason, "partial");
  assert.equal(plan.deleteFamily, false);
  assert.equal(plan.remainingDocs, 52);
  assert.equal(Object.values(plan.subcollectionDeletes).reduce((sum, count) => sum + count, 0), 400);

  const rerun = planFamilyHardDelete({
    family: {
      id: "fam",
      deleted_at: "2026-05-01T00:00:00.000Z",
      scheduled_hard_delete_at: "2026-05-31T00:00:00.000Z",
    },
    subcollectionCounts: {},
  }, now, 400);
  assert.equal(rerun.reason, "complete");
  assert.equal(rerun.deleteFamily, true);
});

test("member anchor recalculation updates only affected member pending todos", () => {
  const updates = planMemberAnchorRecalculation({
    todos: [
      {
        id: "affected",
        status: "pending",
        anchor_ref: { member_id: "child-1", kind: "birth_date" },
        schedule_rule: { calendar: "gregorian", distance: { month: 1 }, windowDuration: { day: 7 } },
        shift_intent: { kind: "none" },
      },
      {
        id: "sibling",
        status: "pending",
        anchor_ref: { member_id: "child-2", kind: "birth_date" },
        schedule_rule: { calendar: "gregorian", distance: { month: 1 } },
        shift_intent: { kind: "none" },
      },
      {
        id: "done",
        status: "done",
        anchor_ref: { member_id: "child-1", kind: "birth_date" },
        schedule_rule: { calendar: "gregorian", distance: { month: 1 } },
        shift_intent: { kind: "none" },
      },
    ],
  }, "child-1", { birth_date: "2026-04-28T12:00:00.000Z", birth_civil_date: "2026-04-28" }, now);
  assert.equal(updates.length, 1);
  assert.equal(updates[0].id, "affected");
  assert.deepEqual(updates[0].fields.window_start, "2026-05-28");
  assert.deepEqual(updates[0].fields.window_end, "2026-06-03");
  assert.deepEqual(updates[0].fields.precision, "week");
});

test("school_entry_date anchor recalculation starts from the subscription anchor, not a birth-year default", () => {
  const updates = planMemberAnchorRecalculation({
    todos: [{
      id: "school",
      status: "pending",
      subscription_id: "jp_middle_school_1__child-1",
      anchor_ref: { member_id: "child-1", kind: "school_entry_date" },
      schedule_rule: { calendar: "gregorian", distance: { month: 1 }, target: { day: 1 } },
      shift_intent: { kind: "none" },
    }],
    subscriptions: [{
      id: "jp_middle_school_1__child-1",
      anchor: {
        kind: "school_entry_date",
        date: "2036-04-01",
        school_system: { entry_month: 4, entry_day: 1, birth_year_offset: 13 },
        entry_year: 2036,
      },
    }],
  }, "child-1", { birth_date: "2023-01-10T12:00:00.000Z", birth_civil_date: "2023-01-10" }, now);
  assert.equal(updates[0].fields.window_start, "2036-05-01");
});


test("chain shift commit rejects stale updated_at and reports the conflicting ids", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [
      {
        id: "t1", status: "pending", sort_order: 1,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-01", window_end: "2026-06-01",
      },
      {
        id: "t2", status: "pending", sort_order: 2,
        updated_at: "2026-06-02T00:00:00.000Z",
        window_start: "2026-06-15", window_end: "2026-06-15",
      },
    ],
    expectedUpdatedAtByTodoId: {
      t1: "2026-06-01T00:00:00.000Z",
      t2: "2026-06-01T00:00:00.000Z",
    },
  });
  assert.equal(result.ok, false);
  assert.equal(result.reason, "stale_updated_at");
  assert.deepEqual(result.conflictTodoIds, ["t2"]);
});

test("chain shift commit permits a min-interval violation while preserving window validation", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "hep-a",
    chainIntent: {
      kind: "pinned",
      window_start: "2026-05-23",
      window_end: "2026-05-23",
    },
    beforeTodos: [
      {
        id: "bcg", status: "pending", sort_order: 1,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-04-28", window_end: "2026-04-28",
        schedule_rule: { distance: { day: 0 } },
      },
      {
        id: "hep-a", status: "pending", sort_order: 2,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-05-26", window_end: "2026-05-26",
        schedule_rule: {
          distance: { day: 28 },
          minIntervalFromPrevious: { day: 28 },
        },
      },
    ],
    expectedUpdatedAtByTodoId: {
      bcg: "2026-06-01T00:00:00.000Z",
      "hep-a": "2026-06-01T00:00:00.000Z",
    },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2026-05-23");
});

test("critical guide upgrade planner stages a hidden generation", () => {
  const plan = planCriticalGuideUpgrade({
    toVersion: 2,
    now,
    guide: {
      id: "infant",
      items: [{
        id: "visit-1",
        title: "Updated visit",
        schedule_rule: { calendar: "gregorian", distance: { month: 1 }, windowDuration: { day: 7 } },
        task_type: "deadline",
        sort_order: 4,
      }],
    },
    subscriptions: [{
      id: "infant__child-1",
      guide_id: "infant",
      guide_version: 1,
      anchor_ref: { member_id: "child-1", kind: "birth_date" },
      subject_member_id: "child-1",
    }],
    members: [{
      id: "child-1",
      birth_date: "2026-01-15T12:00:00.000Z",
      birth_civil_date: "2026-01-15",
    }],
    todos: [{
      id: "todo-1",
      ref: "ref",
      subscription_id: "infant__child-1",
      source_guide_item_id: "visit-1",
      subject_member_id: "child-1",
      status: "pending",
      title: "Old visit",
      window_start: "2026-02-10",
      window_end: "2026-02-10",
      sort_order: 1,
      schedule_rule: { calendar: "gregorian", distance: { day: 25 } },
      shift_intent: { kind: "none" },
      guide_version: 1,
    }],
  });
  const stagedSubscription = plan.subscriptionUpdates[0];
  assert.equal(stagedSubscription.id, "infant__child-1");
  assert.equal(stagedSubscription.fields.pending_generation.operation_id, null);
  assert.equal(stagedSubscription.fields.pending_generation.version, 2);
  assert.equal(stagedSubscription.fields.pending_generation.status, "hidden");
  assert.deepEqual(stagedSubscription.fields.pending_generation.payload, {
    guide_version: 2,
    guide_hash: null,
  });
  assert.match(stagedSubscription.fields.pending_generation.hash, /^[a-f0-9]{64}$/);
  assert.equal(stagedSubscription.fields.updated_at, now);
  assert.equal(plan.todoUpdates.length, 1);
  const stagedPayload = plan.todoUpdates[0].fields.pending_generation.payload;
  assert.equal(stagedPayload.title, "Updated visit");
  assert.match(plan.todoUpdates[0].fields.pending_generation.hash, /^[a-f0-9]{64}$/);
  assert.equal(plan.todoUpdates[0].fields.guide_version, undefined);
  assert.equal(plan.todoUpdates[0].fields.title, undefined);
  assert.equal(stagedPayload.window_start, "2026-02-15");
  assert.equal(stagedPayload.window_end, "2026-02-21");
});
test("chain shift requires exact revision map and rejects caller-authored fields", () => {
  const beforeTodos = [{
    id: "t1",
    status: "pending",
    sort_order: 1,
    updated_at: now,
    window_start: "2026-01-31",
    window_end: "2026-01-31",
  }];
  assert.throws(() => planChainShiftCommit({
    beforeTodos,
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { month: 1 } },
    expectedUpdatedAtByTodoId: {},
  }), /incomplete_chain_scope/);
  assert.throws(() => planChainShiftCommit({
    beforeTodos,
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { month: 1 } },
    expectedUpdatedAtByTodoId: { t1: now },
    updates: [{ id: "t1", fields: { schedule_rule: {} } }],
  }), /raw_shift_fields_rejected/);
});

test("calendar components clamp January 31 and preserve leap-day behavior", () => {
  const result = planChainShiftCommit({
    beforeTodos: [{
      id: "t1",
      status: "pending",
      sort_order: 1,
      updated_at: now,
      window_start: "2024-01-31",
      window_end: "2024-01-31",
    }],
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { month: 1 } },
    expectedUpdatedAtByTodoId: { t1: now },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2024-02-29");
});

test("chain conflict receipts are deterministic", () => {
  const input = {
    beforeTodos: [{
      id: "t1",
      status: "pending",
      sort_order: 1,
      updated_at: now,
      window_start: "2026-06-01",
      window_end: "2026-06-01",
    }],
    targetTodoId: "t1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } },
    expectedUpdatedAtByTodoId: { t1: "2026-05-01T00:00:00.000Z" },
    actorMemberId: "parent-1",
    now,
  };
  assert.deepEqual(planChainShiftCommit(input), planChainShiftCommit(input));
});

test("operation target rows preserve hashes and deterministic ordinals", () => {
  const operationId = deterministicOperationId("cascade", "family", "member", 2, "publication");
  const targets = Array.from({ length: 501 }, (_, index) => `target-${String(index).padStart(3, "0")}`);
  const hashes = Object.fromEntries(targets.map((target) => [target, `hash-${target}`]));
  const rows = targetRows({ operationId, targets, targetHashes: hashes });
  assert.equal(rows.length, 501);
  assert.equal(rows[0].ordinal, 0);
  assert.equal(rows[500].ordinal, 500);
  assert.equal(rows[500].hash, hashes[rows[500].targetId]);
  assert.equal(new Set(rows.map((row) => row.markerId)).size, 501);
});

test("chain shift keeps a pinned successor pinned and moves its dates", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "chain",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [
      {
        id: "t1", status: "pending", sort_order: 1,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-01", window_end: "2026-06-01",
        shift_intent: { kind: "none" },
      },
      {
        id: "t2", status: "pending", sort_order: 2,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-15", window_end: "2026-06-16",
        precision: "week",
        shift_intent: { kind: "pinned", start: "2026-06-15", end: "2026-06-16", precision: "week" },
      },
    ],
    expectedUpdatedAtByTodoId: {
      t1: "2026-06-01T00:00:00.000Z",
      t2: "2026-06-01T00:00:00.000Z",
    },
  });
  assert.equal(result.ok, true);
  const successor = result.todoUpdates.find((update) => update.id === "t2");
  assert.deepEqual(successor.fields.shift_intent, {
    kind: "pinned", start: "2026-06-17", end: "2026-06-18", precision: "week",
  });
  assert.equal(successor.fields.window_start, "2026-06-17");
  assert.equal(successor.fields.window_end, "2026-06-18");
});

test("chain shift accumulates an existing relativeOffset", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "chain",
    chainIntent: { kind: "relativeOffset", offset: { day: 2, month: 1 } },
    beforeTodos: [
      {
        id: "t1", status: "pending", sort_order: 1,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-01", window_end: "2026-06-01",
        shift_intent: { kind: "none" },
      },
      {
        id: "t2", status: "pending", sort_order: 2,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-15", window_end: "2026-06-15",
        shift_intent: { kind: "relativeOffset", offset: { day: 5, week_of_year: 1 } },
      },
    ],
    expectedUpdatedAtByTodoId: {
      t1: "2026-06-01T00:00:00.000Z",
      t2: "2026-06-01T00:00:00.000Z",
    },
  });
  assert.equal(result.ok, true);
  const successor = result.todoUpdates.find((update) => update.id === "t2");
  assert.deepEqual(successor.fields.shift_intent, {
    kind: "relativeOffset",
    offset: { year: 0, month: 1, week_of_year: 1, day: 7 },
  });
});

test("solo relative shift accumulates an existing relativeOffset", () => {
  const firstShift = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloRelative",
    chainIntent: { kind: "relativeOffset", offset: { day: 3 } },
    beforeTodos: [{
      id: "t1", status: "pending", sort_order: 1,
      updated_at: "2026-04-01T00:00:00.000Z",
      window_start: "2026-04-10", window_end: "2026-04-10",
      guide_id: "guide-1", subscription_id: "guide-1__member-1",
      shift_intent: { kind: "none" },
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-04-01T00:00:00.000Z" },
  });
  assert.equal(firstShift.ok, true);
  assert.equal(firstShift.todoUpdates[0].fields.window_start, "2026-04-13");

  const secondShift = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloRelative",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [{
      id: "t1", status: "pending", sort_order: 1,
      updated_at: now.toISOString(),
      window_start: firstShift.todoUpdates[0].fields.window_start,
      window_end: firstShift.todoUpdates[0].fields.window_end,
      guide_id: "guide-1", subscription_id: "guide-1__member-1",
      shift_intent: firstShift.todoUpdates[0].fields.shift_intent,
    }],
    expectedUpdatedAtByTodoId: { t1: now.toISOString() },
  });
  assert.equal(secondShift.ok, true);
  const fields = secondShift.todoUpdates[0].fields;
  assert.equal(fields.window_start, "2026-04-15");
  assert.deepEqual(fields.shift_intent, {
    kind: "relativeOffset", offset: { year: 0, month: 0, week_of_year: 0, day: 5 },
  });
  assert.deepEqual(fields.anchor_offset, { year: 0, month: 0, week_of_year: 0, day: 5 });
});

test("solo shift commits for a non-last Todo and pins a pinned mode target", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloPinned",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [
      {
        id: "t1", status: "pending", sort_order: 1,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-01", window_end: "2026-06-01",
        shift_intent: { kind: "none" },
      },
      {
        id: "t2", status: "pending", sort_order: 2,
        updated_at: "2026-06-01T00:00:00.000Z",
        window_start: "2026-06-15", window_end: "2026-06-15",
      },
    ],
    expectedUpdatedAtByTodoId: { t1: "2026-06-01T00:00:00.000Z" },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates.length, 1);
  assert.equal(result.todoUpdates[0].id, "t1");
  assert.deepEqual(result.todoUpdates[0].fields.shift_intent, {
    kind: "pinned", start: "2026-06-03", end: "2026-06-03", precision: "day",
  });
  assert.equal(result.todoUpdates[0].fields.window_start, "2026-06-03");
});

test("solo pinned shift of a custom Todo writes a null anchor_offset", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloPinned",
    chainIntent: { kind: "relativeOffset", offset: { day: 30 } },
    beforeTodos: [{
      id: "t1",
      status: "pending",
      sort_order: 1,
      updated_at: "2026-11-12T08:39:36.000Z",
      window_start: "2026-11-01",
      window_end: "2026-11-10",
      precision: "monthPortion",
      anchor_offset: null,
      shift_intent: {
        kind: "pinned", start: "2026-11-01", end: "2026-11-10", precision: "monthPortion",
      },
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-11-12T08:39:36.000Z" },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2026-12-01");
  assert.equal(result.todoUpdates[0].fields.window_end, "2026-12-10");
  assert.equal(result.todoUpdates[0].fields.anchor_offset, null);
});

function customMonthShift(mode, extra = {}, offset = { month: 1 }) {
  return planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode,
    chainIntent: { kind: "relativeOffset", offset },
    beforeTodos: [{
      id: "t1",
      status: "pending",
      sort_order: 1,
      updated_at: "2026-11-12T08:39:36.000Z",
      window_start: "2026-07-31",
      window_end: "2026-08-30",
      precision: "day",
      shift_intent: null,
      ...extra,
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-11-12T08:39:36.000Z" },
  });
}

for (const mode of ["soloRelative", "soloPinned"]) {
  test(`${mode} month shift of a custom Todo moves the start by the month rule and keeps the length in days`, () => {
    const result = customMonthShift(mode);
    assert.equal(result.ok, true);
    const fields = result.todoUpdates[0].fields;
    assert.equal(fields.window_start, "2026-08-31");
    assert.equal(fields.window_end, "2026-09-30");
    assert.deepEqual(fields.shift_intent, { kind: "pinned", start: "2026-08-31", end: "2026-09-30", precision: "day" });
  });
}

function customShift(offset, windowStart, windowEnd) {
  return planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloPinned",
    chainIntent: { kind: "relativeOffset", offset },
    beforeTodos: [{
      id: "t1", status: "pending", sort_order: 1, updated_at: "2026-11-12T08:39:36.000Z",
      window_start: windowStart, window_end: windowEnd, precision: "day", shift_intent: null,
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-11-12T08:39:36.000Z" },
  }).todoUpdates[0].fields;
}

test("a whole-month custom Todo shifted back by a month into February stays a whole month", () => {
  const fields = customShift({ month: -1 }, "2027-03-01", "2027-03-31");
  assert.equal(fields.window_start, "2027-02-01");
  assert.equal(fields.window_end, "2027-02-28");
});

test("a whole-month custom Todo shifted by a year stays a whole month", () => {
  const fields = customShift({ year: 1 }, "2028-02-01", "2028-02-29");
  assert.equal(fields.window_start, "2029-02-01");
  assert.equal(fields.window_end, "2029-02-28");
});

test("a custom Todo window that is not a whole month keeps its length in days on a month shift", () => {
  const fields = customShift({ month: 1 }, "2027-02-01", "2027-02-27");
  assert.equal(fields.window_start, "2027-03-01");
  assert.equal(fields.window_end, "2027-03-27");
});

test("a whole-month custom Todo shifted by a month and a day keeps its length in days", () => {
  const fields = customShift({ month: 1, day: 1 }, "2027-02-01", "2027-02-28");
  assert.equal(fields.window_start, "2027-03-02");
  assert.equal(fields.window_end, "2027-03-29");
});

// Calendar oracle goldens G18-G22e (design-calendar-v2.md section 7) and OD-2: a whole-calendar-month Custom Todo
// whose new start is a 1st keeps a whole month, whatever the offset form (stepper, date picker, year, or the day
// offset iOS sends on the wire); every other Custom move keeps its day count.
for (const [name, from, to, offset, expected] of [
  ["G18", "2027-01-29", "2027-01-31", { month: 1 }, "2027-02-28..2027-03-02"],
  ["G18 wire", "2027-01-29", "2027-01-31", { day: 30 }, "2027-02-28..2027-03-02"],
  ["G19", "2027-02-01", "2027-02-28", { month: 1 }, "2027-03-01..2027-03-31"],
  ["G19 wire", "2027-02-01", "2027-02-28", { day: 28 }, "2027-03-01..2027-03-31"],
  ["G20", "2028-03-01", "2028-03-31", { month: -1 }, "2028-02-01..2028-02-29"],
  ["G20 wire", "2028-03-01", "2028-03-31", { day: -29 }, "2028-02-01..2028-02-29"],
  ["G21", "2028-02-01", "2028-02-29", { month: 12 }, "2029-02-01..2029-02-28"],
  ["G21 year", "2028-02-01", "2028-02-29", { year: 1 }, "2029-02-01..2029-02-28"],
  ["G21 wire", "2028-02-01", "2028-02-29", { day: 366 }, "2029-02-01..2029-02-28"],
  ["G22", "2027-02-21", "2027-02-28", { month: 1 }, "2027-03-21..2027-03-28"],
  ["G22 wire", "2027-02-21", "2027-02-28", { day: 28 }, "2027-03-21..2027-03-28"],
  ["G22a date picker wire", "2027-02-01", "2027-02-28", { day: 89 }, "2027-05-01..2027-05-31"],
  ["G22b", "2027-02-01", "2027-02-28", { month: 1, day: 1 }, "2027-03-02..2027-03-29"],
  ["G22c", "2027-02-01", "2027-02-27", { month: 1 }, "2027-03-01..2027-03-27"],
  ["G22d date picker wire", "2027-01-01", "2027-01-31", { day: 45 }, "2027-02-15..2027-03-17"],
  ["G22e", "2027-01-01", "2027-02-28", { month: 1 }, "2027-02-01..2027-03-31"],
  ["OD-2 whole month by weeks to a 1st", "2027-02-01", "2027-02-28", { week_of_year: 4 }, "2027-03-01..2027-03-31"],
  ["OD-2 whole month to a 1st of an earlier month", "2027-03-01", "2027-03-31", { day: -59 }, "2027-01-01..2027-01-31"],
  ["OD-2 whole month to a non-1st keeps its days", "2027-02-01", "2027-02-28", { day: 14 }, "2027-02-15..2027-03-14"],
]) {
  test(`${name}: custom ${from}..${to} + ${JSON.stringify(offset)} -> ${expected}`, () => {
    const fields = customShift(offset, from, to);
    assert.equal(`${fields.window_start}..${fields.window_end}`, expected);
    const [start, end] = expected.split("..");
    assert.deepEqual(fields.shift_intent, { kind: "pinned", start, end, precision: "day" });
  });
}

test("G22b as two moves: +1 month keeps the whole month, then +1 day keeps its day count", () => {
  const first = customShift({ month: 1 }, "2027-02-01", "2027-02-28");
  assert.equal(`${first.window_start}..${first.window_end}`, "2027-03-01..2027-03-31");
  const second = customShift({ day: 1 }, first.window_start, first.window_end);
  assert.equal(`${second.window_start}..${second.window_end}`, "2027-03-02..2027-04-01");
});

test("a guide Todo with a whole-month window moved to a 1st by days keeps the guide end rule, not the whole-month rule", () => {
  const result = customMonthShift("soloRelative", {
    guide_id: "guide-1", subscription_id: "sub-1", window_start: "2027-02-01", window_end: "2027-02-28",
  }, { day: 28 });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2027-03-01");
  assert.equal(result.todoUpdates[0].fields.window_end, "2027-03-28");
});

test("a month shift of a guide Todo still applies the month rule to the end", () => {
  const result = customMonthShift("soloRelative", { guide_id: "guide-1", subscription_id: "sub-1" });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2026-08-31");
  assert.equal(result.todoUpdates[0].fields.window_end, "2026-09-29");
});

test("solo pinned shift drops an existing empty anchor_offset instead of re-committing it", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloPinned",
    chainIntent: { kind: "relativeOffset", offset: { day: 30 } },
    beforeTodos: [{
      id: "t1",
      status: "pending",
      sort_order: 1,
      updated_at: "2026-11-12T08:39:36.000Z",
      window_start: "2026-11-01",
      window_end: "2026-11-10",
      precision: "monthPortion",
      anchor_offset: {},
      shift_intent: {
        kind: "pinned", start: "2026-11-01", end: "2026-11-10", precision: "monthPortion",
      },
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-11-12T08:39:36.000Z" },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.anchor_offset, null);
});

test("solo relative shift discards an existing pinned intent", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "t1",
    mode: "soloRelative",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [{
      id: "t1", status: "pending", sort_order: 1,
      updated_at: "2026-06-01T00:00:00.000Z",
      window_start: "2026-06-01", window_end: "2026-06-01",
      guide_id: "guide-1", subscription_id: "guide-1__member-1",
      shift_intent: { kind: "pinned", start: "2026-06-01", end: "2026-06-01", precision: "day" },
    }],
    expectedUpdatedAtByTodoId: { t1: "2026-06-01T00:00:00.000Z" },
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.shift_intent.kind, "relativeOffset");
  assert.equal(result.todoUpdates[0].fields.shift_intent.offset.day, 2);
  assert.equal(result.todoUpdates[0].fields.window_start, "2026-06-03");
  assert.deepEqual(result.todoUpdates[0].fields.anchor_offset, {
    year: 0, month: 0, week_of_year: 0, day: 2,
  });
});

test("selectShiftScope accepts a solo target with later pending Todos", () => {
  const candidates = [
    { id: "t1", window_start: "2026-06-01" },
    { id: "t2", window_start: "2026-06-15" },
  ];
  const scope = selectShiftScope({
    candidates, targetTodoId: "t1", requestedIds: ["t1"], mode: "soloRelative",
  });
  assert.equal(scope.ok, true);
  assert.deepEqual(scope.beforeTodos.map((todo) => todo.id), ["t1"]);
});

test("selectShiftScope rejects a partial chain scope", () => {
  const candidates = [
    { id: "t1", window_start: "2026-06-01" },
    { id: "t2", window_start: "2026-06-15" },
  ];
  const scope = selectShiftScope({
    candidates, targetTodoId: "t1", requestedIds: ["t1"], mode: "chain",
  });
  assert.equal(scope.ok, false);
  assert.equal(scope.reason, "incomplete_chain_scope");
});

test("selectShiftScope accepts the full chronological suffix", () => {
  const candidates = [
    { id: "t1", window_start: "2026-06-01" },
    { id: "t2", window_start: "2026-06-15" },
  ];
  const scope = selectShiftScope({
    candidates, targetTodoId: "t1", requestedIds: ["t1", "t2"], mode: "chain",
  });
  assert.equal(scope.ok, true);
  assert.deepEqual(scope.beforeTodos.map((todo) => todo.id), ["t1", "t2"]);
});

test("scopedRevisions trims a legacy full map to the selected suffix", () => {
  const candidates = [
    { id: "t0", window_start: "2026-05-01" },
    { id: "t1", window_start: "2026-06-01" },
    { id: "t2", window_start: "2026-06-15" },
  ];
  const scope = selectShiftScope({
    candidates, targetTodoId: "t1", requestedIds: ["t0", "t1", "t2"], mode: "chain",
  });
  assert.equal(scope.ok, true);
  assert.deepEqual(
    scopedRevisions(scope.beforeTodos, { t0: "a", t1: "b", t2: "c" }),
    { t1: "b", t2: "c" }
  );
});

test("chain candidates order by sort_order within the same window, not createdAt", () => {
  const sorted = sortChainCandidates([
    { id: "late", window_start: "2026-06-01", sort_order: 3, created_at: "2026-01-01T00:00:00.000Z" },
    { id: "first", window_start: "2026-06-01", sort_order: 1, created_at: "2026-06-01T00:00:00.000Z" },
    { id: "second", window_start: "2026-06-01", sort_order: 2, created_at: "2026-05-01T00:00:00.000Z" },
  ]);
  assert.deepEqual(sorted.map((todo) => todo.id), ["first", "second", "late"]);
});

test("chain candidates sort a missing sort_order last and break ties by id", () => {
  const sorted = sortChainCandidates([
    { id: "b", window_start: "2026-06-01" },
    { id: "a", window_start: "2026-06-01" },
    { id: "c", window_start: "2026-06-01", sort_order: 9 },
  ]);
  assert.deepEqual(sorted.map((todo) => todo.id), ["c", "a", "b"]);
});

test("soloRelative on a custom Todo keeps the pinned intent", () => {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now,
    targetTodoId: "c1",
    mode: "soloRelative",
    chainIntent: { kind: "relativeOffset", offset: { day: 2 } },
    beforeTodos: [{
      id: "c1", status: "pending", sort_order: 1,
      updated_at: "2026-06-01T00:00:00.000Z",
      window_start: "2026-06-01", window_end: "2026-06-01",
      guide_id: null, subscription_id: null,
      shift_intent: { kind: "none" },
    }],
    expectedUpdatedAtByTodoId: { c1: "2026-06-01T00:00:00.000Z" },
  });
  assert.equal(result.ok, true);
  assert.deepEqual(result.todoUpdates[0].fields.shift_intent, {
    kind: "pinned", start: "2026-06-03", end: "2026-06-03", precision: "day",
  });
});


// --- Guide shift replay pins -------------------------------------------------
// Every pending non-pinned guide Todo must satisfy
// resolveWindow(anchor, schedule_rule, shift_intent.offset) == the live window
// after any sequence of shifts.

let shiftClock = Date.parse("2026-07-01T00:00:00.000Z");
function nextShiftNow() {
  shiftClock += 1000;
  return new Date(shiftClock);
}

function shiftAnchorDate(anchorDate, rule) {
  return new Date(`${anchorDate}T12:00:00.000Z`);
}

function shiftOnce(todo, offset, mode, anchorDates, rule) {
  const result = planChainShiftCommit({
    actorMemberId: "parent-1",
    now: nextShiftNow(),
    targetTodoId: todo.id,
    mode,
    chainIntent: { kind: "relativeOffset", offset },
    beforeTodos: [todo],
    expectedUpdatedAtByTodoId: { [todo.id]: todo.updated_at },
    anchorDates,
    anchorRulesByTodoId: rule ? { [todo.id]: rule } : undefined,
  });
  assert.equal(result.ok, true);
  const update = result.todoUpdates[0];
  return { ...todo, ...update.fields, updated_at: update.fields.updated_at };
}

function replayShiftWindow(todo, anchorDate, rule) {
  return resolveWindow(shiftAnchorDate(anchorDate, rule), rule, todo.shift_intent.offset);
}

function guideShiftTodo(overrides = {}) {
  return {
    id: "t1", status: "pending", sort_order: 1,
    updated_at: "2026-07-01T00:00:00.000Z",
    guide_id: "guide-1", subscription_id: "guide-1__member-1",
    anchor_ref: { owner_member_id: "member-1", kind: "birth_date" },
    schedule_rule: { calendar: "gregorian", distance: { day: 0 } },
    shift_intent: { kind: "none" },
    ...overrides,
  };
}

test("pin: relative shift after soloPinned restores the pinned offset into the intent", () => {
  const anchorDate = "2026-03-01";
  const rule = { calendar: "gregorian", distance: { day: 0 } };
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({ window_start: anchorDate, window_end: anchorDate });
  todo = shiftOnce(todo, { day: 10 }, "soloPinned", anchorDates, rule);
  assert.equal(todo.window_start, "2026-03-11");
  todo = shiftOnce(todo, { day: 2 }, "soloRelative", anchorDates, rule);
  assert.equal(todo.window_start, "2026-03-13");
  assert.deepEqual(todo.shift_intent, {
    kind: "relativeOffset",
    offset: { year: 0, month: 0, week_of_year: 0, day: 12 },
  });
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
  assert.equal(replay.window_end, todo.window_end);
});

test("pin: two month shifts keep the summed offset as the source of truth", () => {
  const anchorDate = "2026-01-31";
  const rule = { calendar: "gregorian", distance: { day: 0 } };
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({ window_start: anchorDate, window_end: anchorDate });
  todo = shiftOnce(todo, { month: 1 }, "chain", anchorDates, rule);
  todo = shiftOnce(todo, { month: 1 }, "chain", anchorDates, rule);
  assert.equal(todo.window_start, "2026-03-31");
  assert.deepEqual(todo.shift_intent.offset, { year: 0, month: 2, week_of_year: 0, day: 0 });
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
});

test("pin: a day then a month shift replays the summed components once", () => {
  const anchorDate = "2026-01-30";
  const rule = { calendar: "gregorian", distance: { day: 0 } };
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({ window_start: anchorDate, window_end: anchorDate });
  todo = shiftOnce(todo, { day: 1 }, "chain", anchorDates, rule);
  todo = shiftOnce(todo, { month: 1 }, "chain", anchorDates, rule);
  assert.equal(todo.window_start, "2026-03-01");
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
});

test("pin: month shifts cancel back to the anchor window", () => {
  const anchorDate = "2026-01-31";
  const rule = { calendar: "gregorian", distance: { day: 0 } };
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({ window_start: anchorDate, window_end: anchorDate });
  todo = shiftOnce(todo, { month: 1 }, "chain", anchorDates, rule);
  todo = shiftOnce(todo, { month: -1 }, "chain", anchorDates, rule);
  assert.equal(todo.window_start, "2026-01-31");
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
});

test("pin: a month shift keeps a month-portion window inside its portion", () => {
  const anchorDate = "2026-02-01";
  const rule = { calendar: "gregorian", distance: { day: 20 }, windowDuration: "late" };
  const base = resolveWindow(shiftAnchorDate(anchorDate, rule), rule, {});
  assert.equal(base.window_start, "2026-02-21");
  assert.equal(base.window_end, "2026-02-28");
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({
    window_start: base.window_start, window_end: base.window_end,
    precision: "monthPortion", schedule_rule: rule,
  });
  todo = shiftOnce(todo, { month: 1 }, "chain", anchorDates, rule);
  assert.equal(todo.window_start, "2026-03-21");
  assert.equal(todo.window_end, "2026-03-31");
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
  assert.equal(replay.window_end, todo.window_end);
});

test("pin: chain candidate ties use codepoint id order, not locale collation", () => {
  const sorted = sortChainCandidates([
    { id: "a", window_start: "2026-06-01", sort_order: 1 },
    { id: "B", window_start: "2026-06-01", sort_order: 1 },
  ]);
  assert.deepEqual(sorted.map((todo) => todo.id), ["B", "a"]);
});

test("pin: a pinned chain target does not keep a stale anchor_offset", () => {
  const todo = guideShiftTodo({
    window_start: "2026-03-11", window_end: "2026-03-11",
    anchor_offset: { day: 10 },
    shift_intent: { kind: "pinned", start: "2026-03-11", end: "2026-03-11", precision: "day" },
  });
  const shifted = shiftOnce(todo, { day: 2 }, "chain", {}, null);
  assert.equal(shifted.window_start, "2026-03-13");
  assert.equal(shifted.shift_intent.kind, "pinned");
  assert.equal(shifted.anchor_offset, null);
});

test("pin: solo relative month shifts cancel when the intent is none", () => {
  const anchorDate = "2026-01-31";
  const rule = { calendar: "gregorian", distance: { day: 0 } };
  const anchorDates = { t1: anchorDate };
  let todo = guideShiftTodo({ window_start: anchorDate, window_end: anchorDate });
  todo = shiftOnce(todo, { month: 1 }, "soloRelative", anchorDates, rule);
  assert.equal(todo.window_start, "2026-02-28");
  assert.deepEqual(todo.shift_intent.offset, { year: 0, month: 1, week_of_year: 0, day: 0 });
  todo = shiftOnce(todo, { month: -1 }, "soloRelative", anchorDates, rule);
  assert.equal(todo.window_start, "2026-01-31");
  assert.deepEqual(todo.shift_intent.offset, { year: 0, month: 0, week_of_year: 0, day: 0 });
  const replay = replayShiftWindow(todo, anchorDate, rule);
  assert.equal(replay.window_start, todo.window_start);
});

test("ADR 0002: only a backfill conflict subscription refuses a shift, not an anchor that is not known yet", () => {
  const todos = [
    { id: "school-entry-no-anchor", subscription_id: "s-school", anchor_ref: { owner_member_id: "c", kind: "school_entry_date" } },
    { id: "birth-no-civil-date", subscription_id: "s-birth", anchor_ref: { owner_member_id: "c", kind: "birth_date" } },
    { id: "conflict", subscription_id: "s-conflict", anchor_ref: { owner_member_id: "c", kind: "school_entry_date" } },
  ];
  const subscriptionsById = new Map([
    ["s-school", { anchor_ref: { owner_member_id: "c", kind: "school_entry_date" } }],
    ["s-birth", null],
    ["s-conflict", { anchor: { kind: "school_entry_date", date: "2025-03-01" }, anchor_backfill: "conflict" }],
  ]);
  assert.deepEqual(anchorConflictTodoIds(todos, subscriptionsById), ["conflict"]);
});

