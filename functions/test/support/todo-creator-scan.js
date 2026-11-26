"use strict";

// todo-created-by round 2 (review 2026-11-26): a behaviour backstop for OQ2 that does not care how a Todo payload is
// built. It records every write to family/<id>/todos/<id> (any call shape: transaction, batch, a passed ref) and who
// made it, functions/src or the test. After each test it fails when functions/src made the first write to a Todo
// document in that test, so the document did not exist before (a test seed's first write is the test's), and the
// document has no created_by_member_id key. The failure names the test and the documents.
const path = require("node:path");
const { WriteBatch } = require("firebase-admin/firestore");

const SRC = path.resolve(__dirname, "../../src") + path.sep;
const TODO_PATH = /^family\/[^/]+\/todos\/[^/]+$/;

function installTodoCreatorScan(test, getDb) {
  const firstWriter = new Map();
  // The test's start, as the emulator's own commit time (no device clock): a marker write before each test.
  let testStartedAt = null;
  for (const method of ["set", "create"]) {
    const original = WriteBatch.prototype[method];
    if (original.__todoCreatorScan) continue;
    const wrapped = function (ref, ...rest) {
      if (ref && TODO_PATH.test(ref.path || "") && !firstWriter.has(ref.path)) {
        firstWriter.set(ref.path, String(new Error().stack).includes(SRC) ? "src" : "test");
      }
      return original.call(this, ref, ...rest);
    };
    wrapped.__todoCreatorScan = true;
    WriteBatch.prototype[method] = wrapped;
  }
  test.beforeEach(async () => {
    firstWriter.clear();
    testStartedAt = (await getDb().collection("zzTodoCreatorScan").doc("start").set({ at: "test start" })).writeTime;
  });
  test.afterEach(async (t) => {
    const missing = [];
    for (const [docPath, writer] of firstWriter) {
      if (writer !== "src") continue;
      const snap = await getDb().doc(docPath).get();
      if (!snap.exists || (testStartedAt && snap.createTime.toMillis() < testStartedAt.toMillis())) continue;
      if (!Object.prototype.hasOwnProperty.call(snap.data(), "created_by_member_id")) missing.push(docPath);
    }
    firstWriter.clear();
    if (missing.length) {
      throw new Error(`OQ2: functions/src created Todo documents without created_by_member_id in "${t.name}": ${missing.join(", ")}`);
    }
  });
}

module.exports = { installTodoCreatorScan };
