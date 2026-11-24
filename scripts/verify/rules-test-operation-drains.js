// Drain-time writes the app makes after a queued operation was accepted.
const {
  s,
  arr,
  map,
  ts,
  n,
  commit,
  firestore,
  expectAllowed,
  expectDenied,
  readAdmin,
  validGuideTodo,
  guideSubscription,
  guideOperationTodoCreate,
  operationDoc,
} = require("./rules-test-harness");

const acknowledge = (path) => ({
  path,
  fields: { state: s("acknowledged"), last_error_code: n() },
  updateMask: ["state", "last_error_code"],
  transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
});

function guideCreateOperation(ownerUid, guideId, itemIds) {
  const subscriptionId = `${guideId}__child-1`;
  return operationDoc("guideCreate", ownerUid, "parent-1", {
    payload: map({
      guide_id: s(guideId),
      guide_version: { integerValue: "1" },
      subject_member_id: s("child-1"),
      anchor_date: ts("2026-06-01T00:00:00.000Z"),
      subscription_id: s(subscriptionId),
      activity_id: s(`${subscriptionId}__subscribed`),
      todo_creates: arr(itemIds.map((itemId) => map(guideOperationTodoCreate({
        id: s(`${subscriptionId}__${itemId}`),
        guide_id: s(guideId),
        source_guide_id: s(guideId),
        source_guide_item_id: s(itemId),
        subscription_id: s(subscriptionId),
      })))),
    }),
  });
}

async function run(ctx) {
  const { owner, root } = ctx;

  // SR-029 (Q-11): the drain re-filters todo_creates with the device today, so it can leave out
  // todo_creates[0], the only entry the operation create rule checks.
  const subsetGuide = "drain-subset-guide";
  const subsetSubscription = `${subsetGuide}__child-1`;
  await expectAllowed(
    "SR-029 actor queues a guideCreate operation with an ended first item",
    firestore("PATCH", `${root}/operations/drain-subset`, owner.idToken,
      guideCreateOperation(owner.localId, subsetGuide, ["ended-item", "open-item"]))
  );
  await expectAllowed(
    "SR-029 a drain that writes only the unended items, without todo_creates[0], is accepted",
    commit([
      {
        path: `${root}/guideSubscriptions/${subsetSubscription}`,
        fields: guideSubscription({ guide_id: s(subsetGuide), guide_document_id: s(subsetGuide) }),
      },
      {
        path: `${root}/todos/${subsetSubscription}__open-item`,
        fields: validGuideTodo({
          guide_id: s(subsetGuide),
          source_guide_id: s(subsetGuide),
          source_guide_item_id: s("open-item"),
          subscription_id: s(subsetSubscription),
        }),
      },
      acknowledge(`${root}/operations/drain-subset`),
    ], owner.idToken)
  );
  if (await readAdmin(`${root}/todos/${subsetSubscription}__ended-item`) != null) {
    throw new Error("SR-029 subset drain: the ended item was written");
  }
  if ((await readAdmin(`${root}/operations/drain-subset`))?.state !== "acknowledged") {
    throw new Error("SR-029 subset drain: the operation was not acknowledged");
  }

  // Every item ended before the drain: the operation is settled with no subscription and no Todo.
  const endedGuide = "drain-all-ended-guide";
  await expectAllowed(
    "SR-029 actor queues a guideCreate operation whose items all end before the drain",
    firestore("PATCH", `${root}/operations/drain-all-ended`, owner.idToken,
      guideCreateOperation(owner.localId, endedGuide, ["ended-item"]))
  );
  await expectAllowed(
    "SR-029 an acknowledgement with no subscription and no Todo write is accepted",
    commit([acknowledge(`${root}/operations/drain-all-ended`)], owner.idToken)
  );
  if (await readAdmin(`${root}/guideSubscriptions/${endedGuide}__child-1`) != null) {
    throw new Error("SR-029 all-ended drain: a subscription was written");
  }

  // SR-083 (Q-09): a refusal of a late shift into the past is stored as schedule_in_past.
  const reject = (path, code) => ({
    path,
    fields: { state: s("rejected"), last_error_code: s(code) },
    updateMask: ["state", "last_error_code"],
    transforms: [{ fieldPath: "updated_at", setToServerValue: "REQUEST_TIME" }],
  });
  for (const id of ["reject-past", "reject-unknown"]) {
    await expectAllowed(
      `SR-083 actor queues a scheduleShift operation (${id})`,
      firestore("PATCH", `${root}/operations/${id}`, owner.idToken, operationDoc("scheduleShift", owner.localId))
    );
  }
  await expectAllowed(
    "SR-083 SR-102 a rejection with schedule_in_past is accepted",
    commit([reject(`${root}/operations/reject-past`, "schedule_in_past")], owner.idToken)
  );
  await expectDenied(
    "SR-083 a rejection with a code outside the list is denied",
    commit([reject(`${root}/operations/reject-unknown`, "window_end_before_today")], owner.idToken)
  );
}

module.exports = { run };
