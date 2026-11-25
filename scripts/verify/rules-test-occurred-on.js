// Q-06 (SR-090): occurred_on is never after today. Rules know only request.time, so the bound is
// the latest civil date on Earth, today in UTC+14. Before 10:00 UTC that date equals the UTC date.

const {
  s,
  map,
  seedAdmin,
  withServerTimestamps,
  commit,
  firestore,
  expectAllowed,
  expectDenied,
  validTodo,
  validGuideTodo,
  guideSubscription,
  operationPayload,
  operationDoc,
} = require("./rules-test-harness");

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const UTC_PLUS_14_MS = 14 * HOUR_MS;

const civilDate = (ms) => new Date(ms).toISOString().slice(0, 10);

function latestCivilDates() {
  const latest = Date.now() + UTC_PLUS_14_MS;
  return { today: civilDate(latest), tomorrow: civilDate(latest + DAY_MS) };
}

// A UTC+14 midnight crossing between the clock read and the request turns "tomorrow" into today.
// Retry once with fresh dates when the date moved; any other failure stands.
async function withLatestCivilDates(check) {
  const dates = latestCivilDates();
  try {
    await check(dates);
  } catch (error) {
    if (latestCivilDates().today === dates.today) throw error;
    await check(latestCivilDates());
  }
}

function completion(path, occurredOn) {
  const { fields, transforms } = withServerTimestamps({
    status: s("done"),
    completed_by: s("parent-1"),
    occurred_on: s(occurredOn),
    updated_by: s("parent-1"),
  }, ["completed_at", "updated_at"]);
  return {
    path,
    fields,
    transforms,
    updateMask: ["status", "completed_at", "completed_by", "occurred_on", "updated_at", "updated_by"],
  };
}

function guideTodoCreate(root, guideId, occurredOn) {
  const subscriptionId = `${guideId}__child-1`;
  return [
    {
      path: `${root}/guideSubscriptions/${subscriptionId}`,
      fields: guideSubscription({ guide_id: s(guideId), guide_document_id: s(guideId) }),
    },
    {
      path: `${root}/todos/${subscriptionId}__q06-item`,
      fields: validGuideTodo({
        guide_id: s(guideId),
        source_guide_id: s(guideId),
        source_guide_item_id: s("q06-item"),
        subscription_id: s(subscriptionId),
        occurred_on: s(occurredOn),
      }),
    },
  ];
}

function statusTransitionOperation(owner, occurredOn) {
  return operationDoc("statusTransition", owner.localId, "parent-1", {
    payload: map({
      ...operationPayload("statusTransition", "parent-1").mapValue.fields,
      from: s("pending"),
      to: s("done"),
      occurred_on: s(occurredOn),
    }),
  });
}

async function run(ctx) {
  const { owner, root } = ctx;

  for (const [label, day, expect] of [
    ["today in UTC+14", "today", expectAllowed],
    ["one day after today in UTC+14", "tomorrow", expectDenied],
  ]) {
    await withLatestCivilDates(async (dates) => {
      await seedAdmin(`${root}/todos/q06-complete-${day}`, validTodo());
      await expect(
        `Q-06 client completion with occurred_on ${label} (${dates[day]})`,
        commit([completion(`${root}/todos/q06-complete-${day}`, dates[day])], owner.idToken),
      );
    });

    await withLatestCivilDates((dates) => expect(
      `Q-06 statusTransition operation with occurred_on ${label} (${dates[day]})`,
      firestore(
        "PATCH",
        `${root}/operations/q06-status-${day}`,
        owner.idToken,
        statusTransitionOperation(owner, dates[day]),
      ),
    ));
  }

  const { today } = latestCivilDates();
  await expectDenied(
    `Q-06 Guide Todo create carrying occurred_on is denied; a pending Todo has no occurrence (${today})`,
    commit(guideTodoCreate(root, "q06_guide", today), owner.idToken),
  );
}

module.exports = { run };
