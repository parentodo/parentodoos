const test = require("node:test");
const assert = require("node:assert/strict");
const admin = require("firebase-admin");

const { resumeAnchorRecalculation, setAnchorRecalculationHooks } = require("../src/firestore-adapter");

// Discovery reads Firestore only after the injected hook, so an emulator host keeps
// the client constructible without a running emulator or real credentials.
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || "127.0.0.1:8080";
if (admin.apps.length === 0) admin.initializeApp({ projectId: "demo-anchor-discovery" });

const NOW = new Date("2026-01-01T00:00:00Z");
const INDEX_MESSAGE = "9 FAILED_PRECONDITION: The query requires an index. You can create it here: "
  + "https://console.firebase.google.com/v1/r/project/parentodo-4e4c6/firestore/databases/parentodo-prod/indexes";

function captureConsoleError() {
  const lines = [];
  const original = console.error;
  console.error = (line) => lines.push(String(line));
  return { lines, restore: () => { console.error = original; } };
}

test("discovery failure names the database, the index and the console link", async () => {
  const captured = captureConsoleError();
  setAnchorRecalculationHooks({
    discovery: async () => {
      const error = new Error(INDEX_MESSAGE);
      error.code = 9;
      throw error;
    },
  });
  try {
    await assert.rejects(
      resumeAnchorRecalculation("parentodo-prod", null, null, NOW),
      (error) => {
        assert.equal(error.code, "anchor_recalculation_discovery_failed");
        assert.equal(error.retryable, false);
        assert.equal(error.discoveryFailures.length, 4);
        for (const failure of error.discoveryFailures) {
          assert.equal(failure.databaseId, "parentodo-prod");
          assert.equal(failure.code, "failed-precondition");
          assert.equal(failure.reason, "missing_index");
          assert.ok(["generatingTargets", "running", "retryable", "finalizing"].includes(failure.state));
        }
        return true;
      },
    );
  } finally {
    setAnchorRecalculationHooks();
    captured.restore();
  }
  assert.equal(captured.lines.length, 4);
  const record = JSON.parse(captured.lines[0]);
  assert.equal(record.event, "resumer_discovery_index_error");
  assert.equal(record.databaseId, "parentodo-prod");
  assert.equal(record.code, "failed-precondition");
  assert.equal(record.reason, "missing_index");
  assert.equal(record.retryable, false);
  assert.match(record.message, /requires an index/);
  assert.match(record.message, /console\.firebase\.google\.com/);
});

test("discovery failure keeps a transient numeric code retryable", async () => {
  const captured = captureConsoleError();
  setAnchorRecalculationHooks({
    discovery: async () => {
      const error = new Error("14 UNAVAILABLE: upstream unavailable");
      error.code = 14;
      throw error;
    },
  });
  try {
    await assert.rejects(
      resumeAnchorRecalculation("parentodo-dev", null, null, NOW),
      (error) => {
        assert.equal(error.retryable, true);
        assert.equal(error.discoveryFailures.length, 4);
        assert.ok(error.discoveryFailures.every((failure) => failure.code === "unavailable"
          && failure.reason === "query_failed"
          && failure.databaseId === "parentodo-dev"));
        return true;
      },
    );
  } finally {
    setAnchorRecalculationHooks();
    captured.restore();
  }
  const record = JSON.parse(captured.lines[0]);
  assert.equal(record.retryable, true);
  assert.equal(record.reason, "query_failed");
  assert.match(record.message, /UNAVAILABLE/);
});
