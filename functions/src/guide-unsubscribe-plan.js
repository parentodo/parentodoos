"use strict";

const { releasedStageFields } = require("./guide-upgrade-finalize");

const TERMINAL_OPERATION_STATES = ["completed", "superseded", "failedPermanent"];

// Same reading as adapter-core.normalizeDate, which cannot be required here: adapter-core loads firebase-admin and this
// module must stay loadable without it. guide-unsubscribe-plan.test.js pins the two together.
function normalizeDate(value) {
  if (!value) return null;
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value;
  if (typeof value.toDate === "function") return normalizeDate(value.toDate());
  if (typeof value === "string" || typeof value === "number") {
    const parsed = new Date(value);
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }
  return null;
}

function isUnsubscribed(subscription) {
  return subscription?.active === false && normalizeDate(subscription.unsubscribed_at) !== null;
}

function pendingOperationId(subscription) {
  return subscription?.pending_generation?.operation_id || null;
}

// The writes that end one Guide subscription, relative to its family document, in the order they are applied:
// the subscription, each staged Todo, then the upgrade operation still running. A Todo without a stage, and a
// Todo that is done, pending or archived by a parent, is never in the list.
function planGuideUnsubscribe({ subscription, todos, pendingOperation, now, actor }) {
  if (isUnsubscribed(subscription.data)) return [];
  const intents = [{
    op: "update",
    collection: "guideSubscriptions",
    id: subscription.id,
    fields: {
      active: false,
      unsubscribed_at: now,
      unsubscribed_by: actor || "system",
      pending_generation: null,
      pending_upgrade_to: null,
      pending_upgrade_hash: null,
      updated_at: now,
      revision: Number(subscription.data.revision || 0) + 1,
    },
  }];
  for (const { id, data } of todos) {
    if (data.pending_generation == null) continue;
    intents.push(data.status == null
      ? { op: "delete", collection: "todos", id }
      : { op: "update", collection: "todos", id, fields: { ...releasedStageFields(data), updated_at: now } });
  }
  if (pendingOperation && !TERMINAL_OPERATION_STATES.includes(pendingOperation.data?.state)) {
    intents.push({
      op: "update",
      collection: "lifecycleOperations",
      id: pendingOperation.id,
      fields: {
        state: "superseded",
        terminal_reason: "subscription_unsubscribed",
        lease: null,
        updatedAt: now,
        updated_at: now,
      },
    });
  }
  return intents;
}

module.exports = { isUnsubscribed, normalizeDate, pendingOperationId, planGuideUnsubscribe };
