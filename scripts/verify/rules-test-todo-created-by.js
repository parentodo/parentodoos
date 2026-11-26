// created_by_member_id (account deletion OQ2, owner 2026-11-25), phase 1. A client create may carry the field, and
// when it does it must be the caller's own Member id in that family. A create without it (an app from before the
// field) is still allowed. The field never changes on update. Phase 2 makes it required once old builds are gone.
const {
  seedAdmin,
  s,
  n,
  commit,
  withServerTimestamps,
  expectAllowed,
  expectDenied,
  validGuideTodo,
  guideSubscription,
} = require("./rules-test-harness");
const { customTodo, customReceipt, customTodoId } = require("./rules-test-custom-todos");

async function run(ctx) {
  const { owner, root } = ctx;
  const acceptedFailures = [];
  async function expectTrackedAllowed(label, promise) {
    try {
      await expectAllowed(label, promise);
    } catch (error) {
      acceptedFailures.push(error.message);
    }
  }

  // A Guide create commits the subscription and its Todo together (validGuideTodoCreate reads the subscription after).
  function guideCreate(name, todoOverrides) {
    const guideId = `created-by-${name}`;
    const subscriptionId = `${guideId}__child-1`;
    return commit([
      { path: `${root}/guideSubscriptions/${subscriptionId}`, fields: guideSubscription({ guide_id: s(guideId), guide_document_id: s(guideId) }) },
      {
        path: `${root}/todos/${subscriptionId}__us_ca_g8_01`,
        fields: validGuideTodo({
          guide_id: s(guideId), source_guide_id: s(guideId), source_guide_item_id: s("us_ca_g8_01"),
          subscription_id: s(subscriptionId), ...todoOverrides,
        }),
      },
    ], owner.idToken);
  }
  await expectTrackedAllowed("Guide Todo create without created_by_member_id (an older app) is allowed", guideCreate("legacy", {}));
  await expectTrackedAllowed("Guide Todo create with the caller's own Member id as creator is allowed",
    guideCreate("own", { created_by_member_id: s("parent-1") }));
  await expectDenied("Guide Todo create naming another parent as creator is denied",
    guideCreate("other", { created_by_member_id: s("parent-other") }));
  await expectDenied("Guide Todo create with a null creator is denied", guideCreate("null", { created_by_member_id: n() }));

  async function customCreate(name, overrides) {
    const todoId = customTodoId(`operation-created-by-${name}`, null);
    await seedAdmin(`${root}/customTodoReceipts/${todoId}`, customReceipt());
    return commit([{ path: `${root}/todos/${todoId}`, fields: customTodo({ overrides }) }], owner.idToken);
  }
  await expectTrackedAllowed("custom Todo create without created_by_member_id (an older app) is allowed", await customCreate("legacy", {}));
  await expectTrackedAllowed("custom Todo create with the caller's own Member id as creator is allowed",
    await customCreate("own", { created_by_member_id: s("parent-1") }));
  await expectDenied("custom Todo create naming another parent as creator is denied",
    await customCreate("other", { created_by_member_id: s("parent-other") }));

  // Immutable: no update rule lists the field, so changing it or adding it to a legacy Todo is denied.
  const withCreator = `${root}/todos/created-by-immutable`;
  await seedAdmin(withCreator, validGuideTodo({ created_by_member_id: s("parent-1") }));
  const detailsUpdate = (path, fields) => {
    const literal = withServerTimestamps({ title: s("renamed"), updated_by: s("parent-1"), ...fields }, ["updated_at"]);
    return commit([{
      path, fields: literal.fields, transforms: literal.transforms,
      updateMask: ["title", "updated_by", "updated_at", ...Object.keys(fields)],
    }], owner.idToken);
  };
  await expectDenied("changing created_by_member_id on update is denied", detailsUpdate(withCreator, { created_by_member_id: s("parent-other") }));
  await expectTrackedAllowed("a title update on a Todo with a creator is still allowed", detailsUpdate(withCreator, {}));
  const legacy = `${root}/todos/created-by-legacy`;
  await seedAdmin(legacy, validGuideTodo());
  await expectDenied("adding created_by_member_id to a legacy Todo on update is denied", detailsUpdate(legacy, { created_by_member_id: s("parent-1") }));
  await expectTrackedAllowed("a title update on a legacy Todo without a creator is still allowed", detailsUpdate(legacy, {}));

  if (acceptedFailures.length > 0) throw new Error(acceptedFailures.join("\n"));
}

module.exports = { run };
