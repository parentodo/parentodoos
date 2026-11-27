"use strict";
// Seeding and inspection helpers for the account deletion and family purge emulator suites.
const crypto = require("node:crypto");
const { Timestamp } = require("firebase-admin/firestore");

const MINUTE = 60 * 1000;
const DAY = 24 * 60 * MINUTE;

// A clock the test moves by hand; read() returns a fresh Date each call.
function manualClock(start) {
  let at = start.getTime();
  return {
    read: () => new Date(at),
    advance(ms) { at += ms; return new Date(at); },
    set(date) { at = date.getTime(); },
  };
}

// A clock that moves forward on every read, so a deadline passes after a known number of chunks.
function steppingClock(start, stepMs) {
  let at = start.getTime();
  return () => {
    const value = new Date(at);
    at += stepMs;
    return value;
  };
}

const ts = (date) => Timestamp.fromDate(date);

function familyFields({ createdBy, activeParents = [], archivedParents = [], now, deletedAt = null, scheduledHardDeleteAt = null }) {
  return {
    created_by: createdBy,
    user_ids: [...new Set([...activeParents, ...archivedParents])],
    active_parent_user_ids: activeParents,
    archived_parent_user_ids: archivedParents,
    deleted_at: deletedAt ? ts(deletedAt) : null,
    scheduled_hard_delete_at: scheduledHardDeleteAt ? ts(scheduledHardDeleteAt) : null,
    created_at: ts(now),
    updated_at: ts(now),
  };
}

function parentMember({ uid, name = "Parent", now, archivedAt = null }) {
  return {
    name, role: "parent", gender: "unknown", user_id: uid, birth_date: null,
    archived_at: archivedAt ? ts(archivedAt) : null, archived_by: archivedAt ? uid : null,
    deleted_at: null, created_at: ts(now), updated_at: ts(now),
  };
}

function childMember({ now, name = "Child" }) {
  return {
    name, role: "child", user_id: null, birth_date: ts(new Date("2020-01-01T00:00:00Z")), birth_civil_date: "2020-01-01",
    archived_at: null, deleted_at: null, created_at: ts(now), updated_at: ts(now),
  };
}

function pendingTodo({ subject, now, title = "Todo" }) {
  return {
    title, status: "pending", subject_member_id: subject, member_id: subject, subscription_id: null,
    window_start: "2027-07-01", window_end: "2027-07-01", precision: "day", schedule_rule: null,
    shift_intent: { kind: "pinned", window_start: "2027-07-01", window_end: "2027-07-01" },
    created_at: ts(now), updated_at: ts(now),
  };
}

async function seedTodos(familyRef, count, fields) {
  const ids = [];
  for (let offset = 0; offset < count; offset += 400) {
    const batch = familyRef.firestore.batch();
    for (let index = offset; index < Math.min(count, offset + 400); index += 1) {
      const id = `todo-${String(index).padStart(5, "0")}`;
      batch.set(familyRef.collection("todos").doc(id), fields(index));
      ids.push(id);
    }
    await batch.commit();
  }
  return ids;
}

// Every document under ref (a DocumentReference or the database root), including documents
// that only exist as parents of subcollections, with the data of those that exist.
async function inventory(refOrDb) {
  const collections = await refOrDb.listCollections();
  const levels = await Promise.all(collections.map(async (collection) => {
    const [refs, snapshot] = await Promise.all([collection.listDocuments(), collection.get()]);
    const data = new Map(snapshot.docs.map((doc) => [doc.ref.path, doc.data()]));
    const rows = await Promise.all(refs.map(async (doc) => [
      { path: doc.path, exists: data.has(doc.path), data: data.get(doc.path) ?? null },
      ...await inventory(doc),
    ]));
    return rows.flat();
  }));
  return levels.flat();
}

// Field paths whose value equals needle, in a document's data.
function fieldPathsWithValue(data, needle, prefix = "") {
  if (data == null) return [];
  if (data === needle) return [prefix];
  if (data instanceof Timestamp) return [];
  if (Array.isArray(data)) return data.flatMap((item, index) => fieldPathsWithValue(item, needle, `${prefix}[${index}]`));
  if (typeof data === "object") {
    return Object.entries(data).flatMap(([key, value]) => fieldPathsWithValue(value, needle, prefix ? `${prefix}.${key}` : key));
  }
  return [];
}

const runId = crypto.randomUUID().slice(0, 8);
const uniqueId = (label) => `${label}-${runId}-${crypto.randomUUID().slice(0, 6)}`;

module.exports = {
  MINUTE, DAY, manualClock, steppingClock, ts, familyFields, parentMember, childMember, pendingTodo,
  seedTodos, inventory, fieldPathsWithValue, uniqueId,
};
