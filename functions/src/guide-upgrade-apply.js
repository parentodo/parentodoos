const {
  deterministicOperationId,
  digest,
  MAX_WRITES,
} = require("./lifecycle-operations");
const { planCriticalGuideUpgrade, subscriptionsWithGuideAnchor } = require("./lifecycle");
const anchorHooks = require("./anchor-hooks");
const { earliestCivilToday } = require("./lifecycle-shift");
const {
  deterministicTodoId,
  canonicalGuideTodo,
} = require("./subscriptions");
const {
  createLifecycleOperation,
  claimLifecycleOperationChunk,
  finalizeLifecycleOperation,
} = require("./lifecycle-operations-store");
const {
  dbFor,
  dataWithId,
} = require("./adapter-core");

async function resolveGuideUpgradeOperation(readOperation, { familyId, guideId, toVersion, publicationHash, clientOperationId }) {
  let predecessorOperationId = null;
  for (;;) {
    const payloadHash = digest({
      guideId,
      toVersion,
      publicationHash,
      clientOperationId,
      ...(predecessorOperationId ? { predecessorOperationId } : {}),
    });
    const operationId = deterministicOperationId(
      `guide-upgrade-${guideId}-${toVersion}`,
      familyId,
      guideId,
      toVersion,
      publicationHash,
      payloadHash,
    );
    const snapshot = await readOperation(operationId);
    if (snapshot.data()?.state !== "superseded") return { operationId, payloadHash, snapshot };
    predecessorOperationId = operationId;
  }
}

async function applyCriticalGuideUpgrade(databaseId, guideId, guideData, toVersion, now = new Date(), scope = null) {
  const db = dbFor(databaseId);
  let subscriptionQuery = scope?.familyId
    ? db.collection("family").doc(scope.familyId).collection("guideSubscriptions")
    : db.collectionGroup("guideSubscriptions");
  subscriptionQuery = subscriptionQuery
    .where("guide_id", "==", guideId)
    .where("guide_version", "<", toVersion);
  const subscriptionSnapshot = await subscriptionQuery.get();
  const scopedSubscriptions = scope?.subjectMemberId
    ? subscriptionSnapshot.docs.filter((doc) => doc.data()?.subject_member_id === scope.subjectMemberId)
    : subscriptionSnapshot.docs;
  const familyGroups = new Map();
  for (const subscriptionSnap of scopedSubscriptions) {
    const familyRef = subscriptionSnap.ref.parent.parent;
    if (!familyRef) continue;
    const key = familyRef.id;
    if (!familyGroups.has(key)) familyGroups.set(key, { familyRef, subscriptions: [] });
    familyGroups.get(key).subscriptions.push(dataWithId(subscriptionSnap));
  }

  const results = [];
  for (const { familyRef, subscriptions: candidateSubscriptions } of familyGroups.values()) {
    const memberIds = [...new Set(candidateSubscriptions.map((row) => row.subject_member_id).filter(Boolean))];
    const memberSnaps = await Promise.all(memberIds.map((memberId) => familyRef.collection("members").doc(memberId).get()));
    const members = memberSnaps.filter((snap) => snap.exists).map(dataWithId);
    const membersById = new Map(members.map((member) => [member.id, member]));
    const subscriptions = subscriptionsWithGuideAnchor(candidateSubscriptions, membersById);
    if (subscriptions.length < candidateSubscriptions.length) {
      console.warn(JSON.stringify({
        event: "guide_upgrade_anchor_missing",
        databaseId,
        familyId: familyRef.id,
        guideId,
        subscriptionIds: candidateSubscriptions.filter((row) => !subscriptions.includes(row)).map((row) => row.id).sort(),
      }));
    }
    if (!subscriptions.length) continue;
    const todoSnapsBySubscription = await Promise.all(subscriptions.map(async (subscription) => ({
      subscriptionId: subscription.id,
      snapshot: await familyRef.collection("todos").where("subscription_id", "==", subscription.id).get(),
    })));
    const subscriptionsById = new Map(subscriptions.map((subscription) => [subscription.id, subscription]));
    const rawTodos = todoSnapsBySubscription.flatMap(({ snapshot }) =>
      snapshot.docs.map((doc) => ({ ref: doc.ref, ...dataWithId(doc) })),
    );
    const rawTodosById = new Map(rawTodos.map((todo) => [todo.id, todo]));
    const todoItemIdsBySubscription = new Map();
    for (const todo of rawTodos) {
      if (!todoItemIdsBySubscription.has(todo.subscription_id)) {
        todoItemIdsBySubscription.set(todo.subscription_id, new Set());
      }
      todoItemIdsBySubscription.get(todo.subscription_id).add(todo.source_guide_item_id);
    }
    const operationType = `guide-upgrade-${guideId}-${toVersion}`;
    const publicationHash = guideData.hash || guideData.guide_hash ||
      digest({ guideId, version: toVersion, items: guideData.items || [] });
    const {
      operationId: expectedOperationId,
      payloadHash,
      snapshot: existingOperation,
    } = await resolveGuideUpgradeOperation(
      (operationId) => familyRef.collection("lifecycleOperations").doc(operationId).get(),
      { familyId: familyRef.id, guideId, toVersion, publicationHash, clientOperationId: scope?.operationId || null },
    );
    const todos = rawTodos.map((todo) => {
      const subscription = subscriptionsById.get(todo.subscription_id);
      const staged = todo.pending_generation;
      const stagedIsCurrent = subscription?.active !== false
        && subscription?.unsubscribed_at == null
        && staged?.operation_id != null
        && (staged.operation_id === expectedOperationId
          || staged.operation_id === subscription?.pending_generation?.operation_id);
      return stagedIsCurrent && staged?.payload ? { ...todo, ...staged.payload } : todo;
    });
    const plan = planCriticalGuideUpgrade({
      subscriptions,
      todos,
      members,
      guide: { id: guideId, ...guideData, hash: publicationHash },
      toVersion,
      now,
    });
    const today = scope?.today ?? earliestCivilToday(now);
    const endedBeforeToday = (payload) => typeof payload?.window_end === "string" && payload.window_end < today;
    const droppedTodoIds = new Set();
    const plannedUpdates = plan.todoUpdates.map((update) => {
      const raw = rawTodosById.get(update.id);
      const subscription = subscriptionsById.get(raw?.subscription_id);
      const stagedIsCurrent = raw?.pending_generation?.payload
        && subscription?.active !== false
        && subscription?.unsubscribed_at == null
        && raw.pending_generation.operation_id != null
        && (raw.pending_generation.operation_id === expectedOperationId
          || raw.pending_generation.operation_id === subscription?.pending_generation?.operation_id);
      if (!stagedIsCurrent) return update;
      const stagedPayload = raw.pending_generation.payload;
      return {
        ...update,
        fields: {
          ...stagedPayload,
          generation_operation_id: raw.pending_generation.operation_id || null,
          ...update.fields,
          pending_generation: {
            ...update.fields.pending_generation,
            payload: stagedPayload,
          },
        },
      };
    });
    // F16: an upgrade, resumed ones included, judges "ended" on its own day and never adds an ended item. That day is
    // the app's civil today the callable accepted (Q-03), or the earliest civil today for the trigger, which has none.
    const targetUpdates = plannedUpdates.filter((update) => {
      const hiddenAdd = rawTodosById.get(update.id)?.status == null;
      if (!hiddenAdd || !endedBeforeToday(update.fields.pending_generation?.payload)) return true;
      droppedTodoIds.add(update.id);
      return false;
    });
    for (const subscription of subscriptions) {
      const memberId = subscription.subject_member_id;
      const member = membersById.get(memberId);
      if (!member) throw new Error("incomplete_guide_anchor");
      const existingItemIds = todoItemIdsBySubscription.get(subscription.id) || new Set();
      for (const item of guideData.items || []) {
        if (existingItemIds.has(item.id)) continue;
        const id = deterministicTodoId(subscription.id, item.id);
        const payload = canonicalGuideTodo({
          item,
          guideId,
          subscriptionId: subscription.id,
          memberId,
          member,
          subscription,
          approved: { version: toVersion, hash: publicationHash },
          now,
          actorMemberId: "system",
        });
        if (endedBeforeToday(payload)) {
          droppedTodoIds.add(id);
          continue;
        }
        const payloadHash = digest(payload);
        targetUpdates.push({
          id,
          before: null,
          fields: {
            guide_id: guideId,
            subscription_id: subscription.id,
            source_guide_item_id: item.id,
            subject_member_id: memberId,
            subject_kind: "member",
            pending_generation: {
              operation_id: null,
              version: toVersion,
              hash: payloadHash,
              status: "hidden",
              payload,
            },
            updated_at: now,
            updated_by: "system",
          },
        });
      }
    }
    targetUpdates.sort((left, right) => left.id.localeCompare(right.id));
    const pendingSubscriptionFields = Object.fromEntries(plan.subscriptionUpdates.map((row) => [row.id, {
      ...row.fields,
      pending_upgrade_to: toVersion,
      pending_upgrade_hash: publicationHash,
    }]));
    const persistedTargetHashes = existingOperation.data()?.target_hashes || null;
    const currentGuideItemIds = new Set((guideData.items || []).map((item) => item.id));
    if (persistedTargetHashes) {
      const knownIds = new Set(targetUpdates.map((row) => row.id));
      const missingTodoIds = Object.keys(persistedTargetHashes)
        .filter((targetId) => !targetId.startsWith("subscription:") && !knownIds.has(targetId) && !droppedTodoIds.has(targetId));
      const missingSnaps = await Promise.all(
        missingTodoIds.map((targetId) => familyRef.collection("todos").doc(targetId).get())
      );
      for (const missingSnap of missingSnaps) {
        if (!missingSnap.exists) throw new Error("guide_target_missing");
        const before = dataWithId(missingSnap);
        if (currentGuideItemIds.has(before.source_guide_item_id)) continue;
        targetUpdates.push({
          id: missingSnap.id,
          before,
          fields: {
            pending_generation: {
              operation_id: expectedOperationId,
              version: toVersion,
              hash: persistedTargetHashes[missingSnap.id],
              status: "hidden",
              removed: true,
            },
          },
        });
      }
      targetUpdates.sort((left, right) => left.id.localeCompare(right.id));
    }
    const targetUpdatesById = new Map(targetUpdates.map((update) => [update.id, update]));
    const todoTargetIds = targetUpdates.map((row) => row.id);
    const targetIds = (persistedTargetHashes
      ? Object.keys(persistedTargetHashes)
      : [...todoTargetIds, ...subscriptions.map((row) => `subscription:${row.id}`)]).sort();
    const targetHashes = persistedTargetHashes || Object.fromEntries([
      ...targetUpdates.map((row) => [row.id, row.fields.pending_generation.hash]),
      ...subscriptions.map((row) => [`subscription:${row.id}`, pendingSubscriptionFields[row.id].pending_generation.hash]),
    ]);
    if (!targetIds.length) continue;
    const operation = await createLifecycleOperation(
      databaseId,
      familyRef.id,
      operationType,
      targetIds,
      targetHashes,
      now,
      {
        subject: guideId,
        guideVersion: toVersion,
        publicationHash,
        payloadHash,
      },
    );
    const operationRef = familyRef.collection("lifecycleOperations").doc(operation.operationId);
    await operationRef.set({
      guide_id: guideId,
      to_version: toVersion,
      subscription_ids: subscriptions.map((row) => row.id).sort(),
      target_hashes: targetHashes,
    }, { merge: true });

    let chunk;
    do {
      chunk = await claimLifecycleOperationChunk(databaseId, familyRef.id, operation.operationId, "guide-upgrade", async (transaction, target, familyRoot) => {
        if (target.targetId.startsWith("subscription:")) {
          const subscriptionId = target.targetId.slice("subscription:".length);
          transaction.update(familyRoot.collection("guideSubscriptions").doc(subscriptionId), { ...pendingSubscriptionFields[subscriptionId], pending_generation: { ...pendingSubscriptionFields[subscriptionId].pending_generation, operation_id: operation.operationId } });
          return 1;
        }
        const update = targetUpdatesById.get(target.targetId);
        if (!update && droppedTodoIds.has(target.targetId)) return 0;
        if (!update) throw new Error("guide_target_missing");
        transaction.set(
          familyRoot.collection("todos").doc(update.id),
          {
            ...update.fields,
            pending_generation: {
              ...update.fields.pending_generation,
              operation_id: operation.operationId,
            },
          },
          { merge: true },
        );
        return 1;
      }, now);
    } while (chunk.state !== "finalizing" && chunk.state !== "completed" && chunk.state !== "failedPermanent" && chunk.state !== "superseded" && chunk.reason !== "marker_mismatch");

    if (chunk.state === "finalizing") {
      results.push(await finalizeLifecycleOperation(databaseId, familyRef.id, operation.operationId, async (transaction, familyRoot, op) => {
        const activeGeneration = {
          operation_id: operation.operationId,
          version: toVersion,
          hash: publicationHash,
        };
        const cursor = Number(op.finalize_cursor || 0);
        const entries = targetIds.map((targetId) => targetId.startsWith("subscription:")
          ? { kind: "subscription", id: targetId.slice("subscription:".length) }
          : { kind: "todo", id: targetId });
        const page = entries.slice(cursor, cursor + MAX_WRITES - 2);
        if (anchorHooks.get().guideFinalizerPage) {
          await anchorHooks.get().guideFinalizerPage({
            cursor,
            pageSize: page.length,
            totalEntries: entries.length,
          });
        }
        const unplannedTodoSnapshots = new Map();
        for (const entry of page.filter((candidate) => candidate.kind === "todo" && !targetUpdatesById.has(candidate.id))) {
          unplannedTodoSnapshots.set(entry.id, await transaction.get(familyRoot.collection("todos").doc(entry.id)));
        }
        const subscriptionSnapshots = new Map();
        for (const entry of page.filter((candidate) => candidate.kind === "subscription")) {
          const snapshot = await transaction.get(
            familyRoot.collection("guideSubscriptions").doc(entry.id)
          );
          subscriptionSnapshots.set(entry.id, snapshot);
        }
        for (const entry of page) {
          if (entry.kind === "subscription") {
            const subscription = subscriptionSnapshots.get(entry.id)?.data();
            if (!subscription
              || subscription.active === false
              || subscription.unsubscribed_at != null
              || subscription.pending_generation?.operation_id !== operation.operationId) {
              throw new Error("guide_upgrade_superseded");
            }
            transaction.update(familyRoot.collection("guideSubscriptions").doc(entry.id), {
              active_generation: activeGeneration,
              active: true,
              guide_version: toVersion,
              guide_hash: publicationHash,
              pending_generation: null,
              pending_upgrade_to: null,
              pending_upgrade_hash: null,
              updated_at: now,
            });
            continue;
          }
          const update = targetUpdatesById.get(entry.id);
          if (!update) {
            const unplanned = unplannedTodoSnapshots.get(entry.id)?.data();
            if (unplanned?.pending_generation?.operation_id === operation.operationId) {
              const ref = familyRoot.collection("todos").doc(entry.id);
              const hiddenStagedAdd = unplanned.status == null;
              if (hiddenStagedAdd) transaction.delete(ref);
              else transaction.update(ref, { pending_generation: null, updated_at: now });
            }
            continue;
          }
          const payload = update.fields.pending_generation?.payload;
          if (payload) {
            transaction.set(familyRoot.collection("todos").doc(update.id), {
              ...payload,
              generation_operation_id: operation.operationId,
              pending_generation: null,
              updated_at: now,
            }, { merge: true });
          }
          if (update.fields.pending_generation?.removed) {
            transaction.update(familyRoot.collection("todos").doc(update.id), {
              status: "archived",
              previous_status: update.before?.status || "pending",
              subscription_id: null,
              archived_at: now,
              archived_by: "system",
              pending_generation: null,
              updated_at: now,
              updated_by: "system",
            });
          }
        }
        const nextCursor = cursor + page.length;
        return nextCursor < entries.length ? { done: false, nextCursor } : undefined;
      }, now));
    } else {
      results.push({ operationId: operation.operationId, state: chunk.state, retryable: chunk.state !== "superseded" });
    }
  }
  return { ok: true, results, updatedAt: now.toISOString(), acknowledgedAt: now.toISOString() };
}

module.exports = { applyCriticalGuideUpgrade, resolveGuideUpgradeOperation };
