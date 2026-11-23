const test = require("node:test");
const assert = require("node:assert/strict");
const fixture = require("./fixtures/restore-window.json");
const { restoreAnchorDocumentIds, restoredGuideWindow } = require("../src/restore-window");
const { planMemberAnchorRecalculation } = require("../src/lifecycle");

for (const row of fixture.cases) {
  test(`restore window: ${row.name}`, () => {
    const window = restoredGuideWindow({ todo: row.todo, member: row.member, subscription: row.subscription });
    assert.deepEqual(window, row.expected);
  });
}

// SR-024: a pending twin recalculated for the same anchor gets the same window, so restoring later and
// recalculating while pending cannot disagree.
for (const row of fixture.cases.filter((candidate) => candidate.expected)) {
  test(`restore window equals the anchor recalculation of a pending twin: ${row.name}`, () => {
    const twin = { ...row.todo, id: "twin", status: "pending", previous_status: null };
    const subscriptions = row.subscription ? [{ id: twin.subscription_id, ...row.subscription }] : [];
    const [planned] = planMemberAnchorRecalculation(
      { todos: [twin], subscriptions }, twin.anchor_ref.owner_member_id, row.member, new Date("2026-11-22T00:00:00Z"),
    );
    assert.deepEqual(
      { window_start: planned.fields.window_start, window_end: planned.fields.window_end },
      row.expected,
    );
  });
}

test("restore reads the anchor owner and subscription only for a pending, unpinned Guide Todo", () => {
  const byName = Object.fromEntries(fixture.cases.map((row) => [row.name, row.todo]));
  assert.deepEqual(
    restoreAnchorDocumentIds(byName["a pending Guide Todo is recomputed from the changed birth date"]),
    { memberId: "child-1", subscriptionId: "sub-1" },
  );
  assert.equal(restoreAnchorDocumentIds(byName["a pinned Todo keeps its window"]), null);
  assert.equal(restoreAnchorDocumentIds(byName["a done restore keeps its window"]), null);
  assert.equal(restoreAnchorDocumentIds(byName["a custom Todo keeps its window"]), null);
});
