const test = require("node:test");
const assert = require("node:assert/strict");
const fixture = require("./fixtures/guide-window-fixture.json");
const {
  planMemberAnchorRecalculation,
  planCriticalGuideUpgrade,
  memberAnchorRecalculationGate,
  recalculatedSubscriptionAnchor,
  guideAnchorCivilDate,
  guideAnchorDatesForTodos,
  subscriptionsWithGuideAnchor,
} = require("../src/lifecycle");
const { planChainShiftCommit } = require("../src/lifecycle-shift");
const { canonicalGuideTodo } = require("../src/subscriptions");

const now = new Date("2026-11-15T00:00:00.000Z");
const memberId = "child-1";
const ts = (iso) => ({ toDate: () => new Date(iso) });
const fixtureRow = (source) => fixture.cases.find((row) => row.source === source);
const US_SCHOOL = { entry_month: 9, entry_day: 1, birth_year_offset: 6 };

function schoolSubscription(guideId, date, extra = {}) {
  return {
    id: `${guideId}__${memberId}`,
    guide_id: guideId,
    subject_member_id: memberId,
    anchor_ref: { owner_member_id: memberId, kind: "school_entry_date" },
    anchor: { kind: "school_entry_date", date, school_system: US_SCHOOL, entry_year: Number(date.slice(0, 4)) },
    ...extra,
  };
}

function guideTodo(id, subscriptionId, kind, rule, extra = {}) {
  return {
    id,
    status: "pending",
    subscription_id: subscriptionId,
    anchor_ref: { owner_member_id: memberId, kind },
    schedule_rule: rule,
    shift_intent: { kind: "none" },
    ...extra,
  };
}

test("F1a: a Seoul birth-date edit recalculates from the civil birth day, not the Timestamp's UTC day", () => {
  // Seoul 2025-03-11 08:30 KST is 2025-03-10T23:30Z; the UTC day used to move the window a day early.
  const rule = fixtureRow("bundle:us_ca_baby_first_year/us_ca_bfy_03").rule;
  const after = { role: "child", birth_date: ts("2025-03-10T23:30:00Z"), birth_civil_date: "2025-03-11" };
  const [update] = planMemberAnchorRecalculation(
    { todos: [guideTodo("bfy_03", `us_ca_baby_first_year__${memberId}`, "birth_date", rule)] },
    memberId, after, now,
  );
  assert.equal(update.fields.window_start, "2025-04-01");
  assert.equal(update.fields.window_end, "2025-04-14");
});

test("F1b: a school-entry Todo recalculates from its subscription's anchor, not a Korean default", () => {
  const row = fixtureRow("bundle:us_ca_kindergarten_launch/us_ca_kg_01");
  const subscription = schoolSubscription("us_ca_kindergarten_launch", row.anchor);
  const after = { birth_date: ts("2025-03-11T12:00:00Z"), birth_civil_date: "2025-03-11" };
  const [update] = planMemberAnchorRecalculation(
    { todos: [guideTodo("kg_01", subscription.id, "school_entry_date", row.rule)], subscriptions: [subscription] },
    memberId, after, now,
  );
  assert.equal(update.fields.window_start, row.window_start);
  assert.equal(update.fields.window_end, row.window_end);
});

test("a school-entry Todo without a usable subscription anchor is left alone", () => {
  const rule = fixtureRow("bundle:us_ca_kindergarten_launch/us_ca_kg_01").rule;
  const after = { birth_civil_date: "2025-03-11" };
  const legacy = { ...schoolSubscription("us_ca_kindergarten_launch", "2031-09-01"), anchor: undefined };
  const conflict = schoolSubscription("us_ny_kindergarten_launch", "2031-09-01", { anchor_backfill: "conflict" });
  const updates = planMemberAnchorRecalculation({
    todos: [
      guideTodo("legacy", legacy.id, "school_entry_date", rule),
      guideTodo("conflict", conflict.id, "school_entry_date", rule),
      guideTodo("orphan", "missing__child-1", "school_entry_date", rule),
    ],
    subscriptions: [legacy, conflict],
  }, memberId, after, now);
  assert.deepEqual(updates, []);
});

test("a birth-date Todo is left alone when the Member has no civil birth date", () => {
  const rule = fixtureRow("bundle:us_ca_baby_first_year/us_ca_bfy_03").rule;
  const updates = planMemberAnchorRecalculation(
    { todos: [guideTodo("bfy_03", "g__child-1", "birth_date", rule)] },
    memberId, { birth_date: ts("2025-03-10T23:30:00Z") }, now,
  );
  assert.deepEqual(updates, []);
});

test("recalculation runs only on a civil birth-date change", () => {
  const before = { birth_date: ts("2025-03-10T03:00:00Z"), birth_civil_date: "2025-03-10" };
  assert.deepEqual(
    memberAnchorRecalculationGate(before, { ...before, birth_date: ts("2025-03-11T03:00:00Z"), birth_civil_date: "2025-03-11" }),
    { state: "run" },
  );
  assert.deepEqual(memberAnchorRecalculationGate(before, { ...before, name: "Renamed" }), { state: "ignored" });
  assert.deepEqual(
    memberAnchorRecalculationGate({ birth_date: before.birth_date }, before),
    { state: "ignored", reason: "birth_civil_date_backfilled" },
    "the app writing a missing civil date is not an edit and must not rewrite windows",
  );
  assert.deepEqual(
    memberAnchorRecalculationGate({ birth_date: before.birth_date }, { birth_date: ts("2025-03-12T03:00:00Z") }),
    { state: "skipped", reason: "birth_civil_date_missing" },
  );
  assert.deepEqual(
    memberAnchorRecalculationGate(before, { ...before, birth_date: ts("2025-03-12T03:00:00Z") }),
    { state: "skipped", reason: "birth_civil_date_stale" },
  );
});

test("a birth-year change moves a school-entry anchor by the same years and keeps the user's adjustment", () => {
  // The user picked one year later than the US default (2031) for a 2025 birth.
  const subscription = schoolSubscription("us_ca_kindergarten_launch", "2032-09-01");
  const before = { birth_civil_date: "2025-03-10" };
  assert.deepEqual(recalculatedSubscriptionAnchor(subscription, before, { birth_civil_date: "2026-01-05" }), {
    kind: "school_entry_date", date: "2033-09-01", school_system: US_SCHOOL, entry_year: 2033,
  });
  assert.equal(recalculatedSubscriptionAnchor(subscription, before, { birth_civil_date: "2025-12-31" }), null);
  assert.equal(recalculatedSubscriptionAnchor({ ...subscription, anchor_backfill: "conflict" }, before, { birth_civil_date: "2026-01-05" }), null);
  assert.equal(recalculatedSubscriptionAnchor(subscription, {}, { birth_civil_date: "2026-01-05" }), null);
  const birthSubscription = {
    id: `us_ca_baby_first_year__${memberId}`,
    anchor: { kind: "birth_date", date: "2025-03-10" },
  };
  assert.deepEqual(
    recalculatedSubscriptionAnchor(birthSubscription, before, { birth_civil_date: "2025-03-11" }),
    { kind: "birth_date", date: "2025-03-11" },
  );
});

test("Guide anchors resolve from the Member's civil birth date or the subscription anchor only", () => {
  const member = { birth_date: ts("2025-03-10T23:30:00Z"), birth_civil_date: "2025-03-11" };
  const subscription = schoolSubscription("us_ca_grade_8", "2031-09-01");
  assert.equal(guideAnchorCivilDate({ kind: "birth_date", member }), "2025-03-11");
  assert.equal(guideAnchorCivilDate({ kind: "due_date", member }), "2025-03-11");
  assert.equal(guideAnchorCivilDate({ kind: "birth_date", member: { birth_date: member.birth_date } }), null);
  assert.equal(guideAnchorCivilDate({ kind: "school_entry_date", member, subscription }), "2031-09-01");
  assert.equal(guideAnchorCivilDate({ kind: "school_entry_date", member, subscription: { ...subscription, anchor: undefined } }), null);
  assert.equal(guideAnchorCivilDate({ kind: "school_entry_date", member, subscription: { ...subscription, anchor_backfill: "conflict" } }), null);
  assert.equal(guideAnchorCivilDate({ kind: "school_entry_date", member, subscription: { ...subscription, anchor: { ...subscription.anchor, date: "2031-02-30" } } }), null);
});

test("F12: shifting a US kindergarten Todo by one day replays from the subscription anchor", () => {
  const row = fixtureRow("bundle:us_ca_kindergarten_launch/us_ca_kg_01");
  const subscription = schoolSubscription("us_ca_kindergarten_launch", row.anchor);
  const todo = guideTodo("kg_01", subscription.id, "school_entry_date", row.rule, {
    sort_order: 1,
    window_start: row.window_start,
    window_end: row.window_end,
    updated_at: "2026-11-01T00:00:00.000Z",
  });
  const member = { id: memberId, birth_date: ts("2025-03-10T12:00:00Z"), birth_civil_date: "2025-03-10" };
  const anchorDates = guideAnchorDatesForTodos({
    todos: [todo],
    membersById: new Map([[memberId, member]]),
    subscriptionsById: new Map([[subscription.id, subscription]]),
  });
  assert.deepEqual(anchorDates, { kg_01: "2031-09-01" });
  const result = planChainShiftCommit({
    beforeTodos: [todo],
    targetTodoId: "kg_01",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } },
    expectedUpdatedAtByTodoId: { kg_01: todo.updated_at },
    anchorDates,
    now,
  });
  assert.equal(result.ok, true);
  assert.equal(result.todoUpdates[0].fields.window_start, "2031-01-02");
  assert.equal(result.todoUpdates[0].fields.window_end, "2031-02-01");
});

test("a Guide upgrade regenerates school-entry windows from the subscription anchor", () => {
  const row = fixtureRow("bundle:us_ca_grade_8/us_ca_g8_10");
  const subscription = { ...schoolSubscription("us_ca_grade_8", row.anchor), guide_version: 1 };
  const plan = planCriticalGuideUpgrade({
    toVersion: 2,
    now,
    guide: { id: "us_ca_grade_8", items: [{ id: "us_ca_g8_10", title: "Spring", schedule_rule: row.rule }] },
    subscriptions: [subscription],
    members: [{ id: memberId, birth_civil_date: "2025-03-10" }],
    todos: [guideTodo("g8_10", subscription.id, "school_entry_date", row.rule, { source_guide_item_id: "us_ca_g8_10" })],
  });
  const payload = plan.todoUpdates[0].fields.pending_generation.payload;
  assert.equal(payload.window_start, row.window_start);
  assert.equal(payload.window_end, row.window_end);
});

test("a Guide upgrade leaves out subscriptions whose anchor is unknown", () => {
  const school = schoolSubscription("us_ca_grade_8", "2031-09-01");
  const legacySchool = { ...schoolSubscription("us_ny_back_to_school", "2031-09-01"), anchor: undefined };
  const birth = {
    id: `us_ca_baby_first_year__${memberId}`,
    subject_member_id: memberId,
    anchor_ref: { owner_member_id: memberId, kind: "birth_date" },
  };
  const membersById = new Map([[memberId, { id: memberId, birth_date: ts("2025-03-10T12:00:00Z") }]]);
  assert.deepEqual(subscriptionsWithGuideAnchor([school, legacySchool, birth], membersById).map((row) => row.id), [school.id]);
  const civilMembers = new Map([[memberId, { id: memberId, birth_civil_date: "2025-03-10" }]]);
  const noRef = { id: `us_ca_baby_first_year__${memberId}`, subject_member_id: memberId };
  assert.deepEqual(subscriptionsWithGuideAnchor([noRef], civilMembers).map((row) => row.id), [noRef.id],
    "a subscription without anchor_ref resolves as birth_date, as the upgrade planner does");
});

test("a Guide Todo added by an upgrade starts from the subscription's anchor kind and date", () => {
  const row = fixtureRow("bundle:us_ca_grade_8/us_ca_g8_10");
  const subscription = schoolSubscription("us_ca_grade_8", row.anchor);
  const todo = canonicalGuideTodo({
    item: { id: "us_ca_g8_10", title: "Spring", schedule_rule: row.rule },
    guideId: "us_ca_grade_8",
    subscriptionId: subscription.id,
    memberId,
    member: { birth_civil_date: "2025-03-10" },
    subscription,
    approved: { version: 2 },
    now,
  });
  assert.deepEqual(todo.anchor_ref, { kind: "school_entry_date", owner_member_id: memberId });
  assert.equal(todo.window_start, row.window_start);
  assert.equal(todo.window_end, row.window_end);
});
