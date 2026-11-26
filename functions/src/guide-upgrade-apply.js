const {
  deterministicOperationId,
  digest,
  MAX_WRITES,
} = require("./lifecycle-operations");
const { planCriticalGuideUpgrade, subscriptionsWithGuideAnchor } = require("./lifecycle");
const anchorHooks = require("./anchor-hooks");
const { finalizeGuideUpgradeTodo, isAddSlot } = require("./guide-upgrade-finalize");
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
  // F10 (owner 2026-11-25): an unsubscribed subscription is skipped and nothing is written to it; it stays on its version.
  const scopedSubscriptions = subscriptionSnapshot.docs.filter((doc) => doc.data()?.active !== false
    && doc.data()?.unsubscribed_at == null
    && (!scope?.subjectMemberId || doc.data()?.subject_member_id === scope.subjectMemberId));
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
    const rawTodos = todoSnapsBySubscription.flatMap(({ snapshot }) =>
      snapshot.docs.map((doc) => ({ ref: doc.ref, ...dataWithId(doc) })),
    );
    const todoItemIdsBySubscription = new Map();
    for (const todo of rawTodos) {
      if (isAddSlot(todo)) continue;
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
    const plan = planCriticalGuideUpgrade({
      subscriptions,
      todos: rawTodos,
      members,
      guide: { id: guideId, ...guideData, hash: publicationHash },
      toVersion,
      now,
    });
    // F16: an upgrade, resumed ones included, judges "ended" on its own day and never adds an ended item. That day is
    // the app's civil today the callable accepted (Q-03), or the earliest civil today for the trigger, which has none.
    const today = scope?.today ?? earliestCivilToday(now);
    const endedBeforeToday = (payload) => typeof payload?.window_end === "string" && payload.window_end < today;
    const targetUpdates = [...plan.todoUpdates];
    for (const subscription of subscriptions) {
      const memberId = subscription.subject_member_id;
      const member = membersById.get(memberId);
      if (!member) throw new Error("incomplete_guide_anchor");
      const existingItemIds = todoItemIdsBySubscription.get(subscription.id) || new Set();
      for (const item of guideData.items || []) {
        if (existingItemIds.has(item.id)) continue;
        const id = deterministicTodoId(subscription.id, item.id);
        // An unlinked document at the add's id: a slot, or a Todo the parent restored after an upgrade removed its
        // item (pending, so finalize plans it again). A done, skipped or parent-archived one is left alone.
        const existing = (await familyRef.collection("todos").doc(id).get()).data();
        if (!isAddSlot(existing) && existing.status !== "pending") continue;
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
          createdByMemberId: null,                     // a Guide upgrade's add: no parent created it
        });
        if (endedBeforeToday(payload)) continue;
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
            // OQ2: the key is on the document from its first write, also on a hidden staged add that is never
            // finalized. An existing document (an add slot) keeps the creator it has.
            created_by_member_id: existing?.created_by_member_id ?? null,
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
    // A Todo that still carries a stage of another operation (an interrupted call for an older version) is a target
    // too, so finalize decides it from its current state: it clears that stage, or deletes a hidden add never made.
    const plannedIds = new Set(targetUpdates.map((row) => row.id));
    const foreignStages = rawTodos.filter((todo) => todo.pending_generation != null
      && todo.pending_generation.operation_id !== expectedOperationId && !plannedIds.has(todo.id));
    const targetUpdatesById = new Map(targetUpdates.map((update) => [update.id, update]));
    const todoTargetIds = [...targetUpdates.map((row) => row.id), ...foreignStages.map((todo) => todo.id)];
    const targetIds = (persistedTargetHashes
      ? Object.keys(persistedTargetHashes)
      : [...todoTargetIds, ...subscriptions.map((row) => `subscription:${row.id}`)]).sort();
    const targetHashes = persistedTargetHashes || Object.fromEntries([
      ...targetUpdates.map((row) => [row.id, row.fields.pending_generation.hash]),
      ...foreignStages.map((todo) => [todo.id, digest({ clearStage: todo.id, operationId: todo.pending_generation.operation_id })]),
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
        if (!update) return 0;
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
        const todoSnapshots = new Map();
        for (const entry of page.filter((candidate) => candidate.kind === "todo")) {
          todoSnapshots.set(entry.id, await transaction.get(familyRoot.collection("todos").doc(entry.id)));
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
          finalizeGuideUpgradeTodo(transaction, familyRoot.collection("todos").doc(entry.id), {
            update: targetUpdatesById.get(entry.id),
            current: todoSnapshots.get(entry.id)?.data(),
            operationId: operation.operationId,
            now,
            planNow: (todo) => planCriticalGuideUpgrade({
              subscriptions,
              todos: [{ ...todo, id: entry.id }],
              members,
              guide: { id: guideId, ...guideData, hash: publicationHash },
              toVersion,
              now,
            }).todoUpdates[0] ?? null,
          });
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
