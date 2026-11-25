// Q-06 (SR-090): occurred_on is never after today. Rules know only request.time, so the bound is
// the latest civil date on Earth, today in UTC+14. Before 10:00 UTC that date equals the UTC date, so
// the accept side can tell +14 h from +0 h only from 10:00 to 24:00 UTC. The emulator has no way to set
// request.time, so RULES_LATEST_TODAY in check-repo-guards.js pins the +14 h at every hour.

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
  const now = Date.now();
  const latest = now + UTC_PLUS_14_MS;
  return {
    utcHour: new Date(now).getUTCHours(),
    utcToday: civilDate(now),
    today: civilDate(latest),
    tomorrow: civilDate(latest + DAY_MS),
  };
}

// A UTC+14 midnight crossing between the clock read and the request turns "tomorrow" into today.
// Retry once with fresh dates and fresh document ids when the date moved; any other failure stands.
async function withLatestCivilDates(check) {
  const dates = latestCivilDates();
  try {
    await check(dates, "a");
    return dates;
  } catch (error) {
    if (latestCivilDates().today === dates.today) throw error;
    const retry = latestCivilDates();
    await check(retry, "b");
    return retry;
  }
}

// From 10:00 UTC the UTC+14 date is the day after the UTC date, so an accepted write proves the +14 h.
function reportAcceptEdge(label, dates) {
  if (dates.utcHour >= 10 && dates.today === dates.utcToday) {
    throw new Error(`${label}: at ${dates.utcHour}:00 UTC the accepted date must be the day after the UTC date ${dates.utcToday}, got ${dates.today}`);
  }
  console.log(dates.today === dates.utcToday
    ? `  ${label}: accept edge not provable at ${dates.utcHour}:00 UTC (UTC+14 date ${dates.today} equals the UTC date); RULES_LATEST_TODAY pins the +14 h`
    : `  ${label}: accept edge proven, accepted ${dates.today}, the day after the UTC date ${dates.utcToday}`);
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

function guideTodoCreate(root, guideId, extraFields) {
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
        ...extraFields,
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
    const completionDates = await withLatestCivilDates(async (dates, attempt) => {
      const path = `${root}/todos/q06-complete-${day}-${attempt}`;
      await seedAdmin(path, validTodo());
      await expect(
        `Q-06 client completion with occurred_on ${label} (${dates[day]}, UTC date ${dates.utcToday})`,
        commit([completion(path, dates[day])], owner.idToken),
      );
    });

    const operationDates = await withLatestCivilDates((dates, attempt) => expect(
      `Q-06 statusTransition operation with occurred_on ${label} (${dates[day]}, UTC date ${dates.utcToday})`,
      firestore(
        "PATCH",
        `${root}/operations/q06-status-${day}-${attempt}`,
        owner.idToken,
        statusTransitionOperation(owner, dates[day]),
      ),
    ));

    if (day === "today") {
      reportAcceptEdge("Q-06 client completion", completionDates);
      reportAcceptEdge("Q-06 statusTransition operation", operationDates);
    }
  }

  const { today } = latestCivilDates();
  await expectDenied(
    `Q-06 Guide Todo create carrying occurred_on is denied; a pending Todo has no occurrence (${today})`,
    commit(guideTodoCreate(root, "q06_guide_denied", { occurred_on: s(today) }), owner.idToken),
  );
  await expectAllowed(
    "Q-06 the same Guide Todo create without occurred_on is allowed, so the denial above is the occurred_on key",
    commit(guideTodoCreate(root, "q06_guide_allowed", {}), owner.idToken),
  );
}

module.exports = { run };
