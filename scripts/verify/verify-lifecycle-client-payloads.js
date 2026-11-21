#!/usr/bin/env node
// Compares the payload the client transaction writes with the payload the server callable
// writes, for identical fixtures. The server side is executed, not copied. Status transitions
// have no server writer since 4526b3b4, so only archive and restore are compared.
//
// Run through scripts/verify/run-lifecycle-equivalence.sh (starts its own Firestore emulator).
// The Swift side is produced by TodoLifecycleClientMutationTests.equivalenceFixtureMatchesServerInputs.

const fs = require("fs");
const admin = require("../../functions/node_modules/firebase-admin");

const PROJECT_ID = process.env.GCLOUD_PROJECT || "parentodo-4e4c6";
const CLIENT_PAYLOAD_PATH = "/tmp/lifecycle-client-payloads.json";
const NOW = new Date(1_700_000_000_000);
const EXPECTED_UPDATED_AT = new Date(1_699_000_000_000);
const FAMILY_ID = "equivalence-family";
const UID = "equivalence-user";
const ACTOR_MEMBER_ID = "parent-1";
const TODO_ID = "equivalence-todo";

admin.initializeApp({ projectId: PROJECT_ID });
const db = admin.firestore();
const { archiveTodo, restoreTodo } = require("../../functions/src/todo-lifecycle");

const todoPath = `family/${FAMILY_ID}/todos/${TODO_ID}`;

const LEGACY_TIME = admin.firestore.Timestamp.fromDate(new Date(1_610_000_000_000));

function pendingFixture() {
  return {
    title: "Equivalence Todo",
    window_start: "2026-11-01",
    window_end: "2026-11-07",
    precision: "day",
    status: "pending",
    completed_at: LEGACY_TIME,
    completed_by: "legacy-member",
    archived_at: LEGACY_TIME,
    archived_by: "legacy-member",
    deleted_at: LEGACY_TIME,
    completion_provenance: { status: "pending" },
    pending_purge_at: LEGACY_TIME,
    previous_status: "done",
    occurred_on: "2020-01-01",
    updated_at: admin.firestore.Timestamp.fromDate(EXPECTED_UPDATED_AT),
    updated_by: "legacy-updater",
    created_at: admin.firestore.Timestamp.fromDate(NOW),
  };
}

function archivedFixture() {
  return {
    ...pendingFixture(),
    status: "archived",
    previous_status: "pending",
  };
}

function doneFixture() {
  return {
    ...pendingFixture(),
    status: "done",
    completed_at: admin.firestore.Timestamp.fromDate(new Date(1_698_000_000_000)),
    completed_by: "parent-2",
    previous_status: "skipped",
  };
}

function restoreDoneFixture() {
  return {
    ...archivedFixture(),
    previous_status: "done",
    completion_provenance: {
      status: "done",
      completed_at: admin.firestore.Timestamp.fromDate(new Date(1_698_000_000_000)),
      completed_by: "parent-2",
    },
  };
}

function iso(value) {
  if (value == null) return null;
  if (value instanceof admin.firestore.Timestamp) {
    const millis = value.seconds * 1000 + Math.floor(value.nanoseconds / 1e6);
    return new Date(millis).toISOString();
  }
  if (Array.isArray(value)) return value.map(iso);
  if (typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([key, entry]) => [key, iso(entry)]));
  }
  return value;
}

function resolveClientTimestamps(value) {
  if (value == null) return value;
  if (Array.isArray(value)) return value.map(resolveClientTimestamps);
  if (typeof value === "object") {
    if (value.$serverTimestamp === true) return NOW.toISOString();
    return Object.fromEntries(
      Object.entries(value).map(([key, entry]) => [key, resolveClientTimestamps(entry)])
    );
  }
  return value;
}

function diff(serverFields, clientFields) {
  const lines = [];
  for (const key of [...new Set([...Object.keys(serverFields), ...Object.keys(clientFields)])].sort()) {
    const server = JSON.stringify(stable(serverFields[key]));
    const client = JSON.stringify(stable(clientFields[key]));
    if (server !== client) lines.push(`  ${key}: server=${server} client=${client}`);
  }
  return lines;
}

async function seedAuthority() {
  await db.doc(`users/${UID}`).set({ family_id: FAMILY_ID, member_id: ACTOR_MEMBER_ID });
  await db.doc(`family/${FAMILY_ID}`).set({
    created_by: UID,
    user_ids: [UID],
    active_parent_user_ids: [UID],
    archived_parent_user_ids: [],
    deleted_at: null,
    created_at: admin.firestore.Timestamp.fromDate(NOW),
    updated_at: admin.firestore.Timestamp.fromDate(NOW),
  });
  await db.doc(`family/${FAMILY_ID}/members/${ACTOR_MEMBER_ID}`).set({
    name: "Parent",
    role: "parent",
    gender: "unknown",
    user_id: UID,
    archived_at: null,
    deleted_at: null,
    created_at: admin.firestore.Timestamp.fromDate(NOW),
    updated_at: admin.firestore.Timestamp.fromDate(NOW),
  });
}

function stable(value) {
  if (Array.isArray(value)) return value.map(stable);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map((key) => [key, stable(value[key])]));
  }
  return value;
}

function sameValue(left, right) {
  if (left == null && right == null) return true;
  return JSON.stringify(stable(iso(left))) === JSON.stringify(stable(iso(right)));
}

function changedKeys(before, after) {
  const keys = new Set([...Object.keys(before), ...Object.keys(after)]);
  return [...keys].filter((key) => !sameValue(before[key], after[key])).sort();
}

async function serverFieldsAfter(fixture, operation) {
  await db.doc(todoPath).set(fixture);
  await operation();
  const after = (await db.doc(todoPath).get()).data();
  return { before: fixture, after };
}

async function main() {
  if (!fs.existsSync(CLIENT_PAYLOAD_PATH)) {
    throw new Error(`${CLIENT_PAYLOAD_PATH} is missing. Fix: run ParentodoTests/TodoLifecycleClientMutationTests through scripts/build/xcodebuild-test.sh on this machine first; it writes the client payloads.`);
  }
  const client = JSON.parse(fs.readFileSync(CLIENT_PAYLOAD_PATH, "utf8"));
  if (client.now !== NOW.toISOString()) {
    throw new Error(`client now mismatch: ${client.now} != ${NOW.toISOString()}`);
  }
  await seedAuthority();

  const serverArchive = await serverFieldsAfter(pendingFixture(), () => archiveTodo(
    "parentodo-dev", UID, FAMILY_ID, ACTOR_MEMBER_ID, TODO_ID,
    EXPECTED_UPDATED_AT.toISOString(), "op-archive", NOW,
  ));
  const serverRestore = await serverFieldsAfter(archivedFixture(), () => restoreTodo(
    "parentodo-dev", UID, FAMILY_ID, ACTOR_MEMBER_ID, TODO_ID,
    EXPECTED_UPDATED_AT.toISOString(), "op-restore", NOW,
  ));
  const serverArchiveDone = await serverFieldsAfter(doneFixture(), () => archiveTodo(
    "parentodo-dev", UID, FAMILY_ID, ACTOR_MEMBER_ID, TODO_ID,
    EXPECTED_UPDATED_AT.toISOString(), "op-archive-done", NOW,
  ));
  const serverRestoreDone = await serverFieldsAfter(restoreDoneFixture(), () => restoreTodo(
    "parentodo-dev", UID, FAMILY_ID, ACTOR_MEMBER_ID, TODO_ID,
    EXPECTED_UPDATED_AT.toISOString(), "op-restore-done", NOW,
  ));

  if (serverRestore.after.archived_at == null) {
    throw new Error("server restore cleared archived_at; the client must mirror the server, not fix it");
  }

  let failed = false;
  for (const [name, server] of [
    ["archive", serverArchive],
    ["restore", serverRestore],
    ["archiveDone", serverArchiveDone],
    ["restoreDone", serverRestoreDone],
  ]) {
    const clientFields = resolveClientTimestamps(client[name]);
    const clientKeys = Object.keys(clientFields).sort();
    const serverKeys = changedKeys(server.before, server.after);
    console.log(`\n[${name}] server changed keys: ${JSON.stringify(serverKeys)}`);
    console.log(`[${name}] client keys:         ${JSON.stringify(clientKeys)}`);
    if (JSON.stringify(serverKeys) !== JSON.stringify(clientKeys)) {
      failed = true;
      console.log(`[${name}] KEY SET DIFF server=${JSON.stringify(serverKeys)} client=${JSON.stringify(clientKeys)}`);
    }
    const normalizedServer = iso(
      Object.fromEntries(serverKeys.map((key) => [key, server.after[key]]))
    );
    const differences = diff(normalizedServer, clientFields);
    console.log(`\n[${name}] server=`);
    console.log(JSON.stringify(normalizedServer, null, 2));
    console.log(`[${name}] client=`);
    console.log(JSON.stringify(clientFields, null, 2));
    if (differences.length > 0) {
      failed = true;
      console.log(`[${name}] DIFF`);
      for (const line of differences) console.log(line);
    } else if (JSON.stringify(serverKeys) === JSON.stringify(clientKeys)) {
      console.log(`[${name}] IDENTICAL`);
    }
  }
  console.log(`\nrestore keeps stale archived_at: ${iso(serverRestore.after.archived_at)}`);
  await admin.app().delete();
  if (failed) process.exitCode = 1;
}

main().catch(async (error) => {
  console.error(error);
  process.exitCode = 1;
  await admin.app().delete();
});
