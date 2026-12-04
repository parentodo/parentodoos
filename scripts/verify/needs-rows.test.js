// The NEEDS table is what lets merge-gate.js drop the emulator and formal rows. The drop is safe only if the table
// names every path those rows read, so each pattern is pinned by a path it must keep the row for.
const assert = require("node:assert/strict");
const test = require("node:test");
const { GATES, neededRows } = require("./diff-risk");

const EMULATOR_ROW = GATES.full.find((row) => /scripts\/verify\/run-functions-emulator-suite\.sh /.test(row));
const FORMAL_ROW = GATES.full.find((row) => /check-formal-model\.js --gate/.test(row));
const BOTH = [EMULATOR_ROW, FORMAL_ROW];

const NEEDS_SAMPLES = [
  ["functions/src/index.js", [EMULATOR_ROW]],
  ["parentodo-ios/firestore.rules", [EMULATOR_ROW]],
  ["parentodo-ios/storage.rules", [EMULATOR_ROW]],
  ["firestore.indexes.json", [EMULATOR_ROW]],
  ["parentodo-ios/firebase.json", [EMULATOR_ROW]],
  [".firebaserc", [EMULATOR_ROW]],
  ["scripts/verify/run-functions-emulator-suite.sh", [EMULATOR_ROW]],
  ["scripts/verify/lib/emulator-lease.sh", [EMULATOR_ROW]],
  ["scripts/verify/warm-emulator-triggers.js", [EMULATOR_ROW]],
  ["scripts/dev/emulator-discovery-timeout.sh", [EMULATOR_ROW]],
  [".agents/skills/formal-scheduler/coverage.txt", [FORMAL_ROW]],
  ["functions/src/lifecycle-shift.js", [EMULATOR_ROW, FORMAL_ROW]],
  ["scripts/verify/check-formal-model.js", [FORMAL_ROW]],
  ["scripts/verify/check-formal-sync.js", [FORMAL_ROW]],
  ["scripts/verify/lib/tla-toolchain.sh", [FORMAL_ROW]],
  ["scripts/verify/lib/mutation-runs.sh", [FORMAL_ROW]],
  ["parentodo-ios/ParentodoTests/Fixtures/FormalTraces/t/a.json", [FORMAL_ROW]],
  ["parentodo-ios/ParentodoTests/FormalReconciler/x.swift", [FORMAL_ROW]],
  ["docs/plans/x.md", []],
  ["parentodo-ios/Parentodo/Sources/Models/ScheduleShift.swift", []],
];

test("NEEDS keeps each gated row for every path it names and drops both for an unrelated change", () => {
  for (const [file, keeps] of NEEDS_SAMPLES) assert.deepEqual(neededRows(BOTH, [file]), keeps, file);
});
