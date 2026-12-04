"use strict";
// The track split: every check declares exactly one track in its first 10 lines, and the three lists below are the
// whole folder. A check that moves between tracks, or a new check, fails here until the list moves with it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

// The supervisor runs this pin from the base copy with PARENTODO_PIN_ROOT set to the head worktree.
const REPO = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : path.resolve(__dirname, "../..");
const DIR = path.join(REPO, "scripts/verify/checks.d");
const A = [
  "10-swiftlint", "11-architecture", "12-project-yml", "15-ios-source-scans", "31-arch-ratchet-raise", "32-arch-baseline-sites",
  "40-formal-sync", "41-tokens", "43-formal-model", "45-project-config", "46-swiftlint-ratchet", "50-functions-tests", "51-functions-static",
];
const B = [
  "20-shell-pipefail", "23-green-paths", "30-verify-arch-parity", "65-lock-hermetic", "70-skill-references", "71-skill-links",
  "72-claude-settings", "73-raw-xcodebuild", "74-merge-gate", "75-simulator-guard", "76-gate-no-skip",
];
const BOTH = [
  "13-doc-source-paths", "14-doc-line-cites", "14-symlinks", "21-modularity", "42-glossary", "52-require-exports", "55-repo-guards",
  "60-test-no-skip", "61-test-hygiene", "62-pinned-test-values", "63-test-renames", "64-tight-bounds", "65-red-fixtures", "80-commit-subject",
];

const ids = fs.readdirSync(DIR).filter((name) => name.endsWith(".sh")).map((name) => name.slice(0, -3)).sort();
const declared = (id) => fs.readFileSync(path.join(DIR, id + ".sh"), "utf8").split("\n").slice(0, 10)
  .filter((line) => line.startsWith("# run-checks: track ")).map((line) => line.slice("# run-checks: track ".length));

// The harness gate row exists to run the script suite, so neither its bare stamp nor its closure record may skip the
// suite. Guard removal is what a lane would try; the base copy of this pin runs against the head tree from the next
// landing, and check 76 pins the bare-stamp line now.
test("the harness gate's script-test skip guards stay in checks-scripts.sh", () => {
  const text = fs.readFileSync(path.join(REPO, "scripts/verify/preflight/checks-scripts.sh"), "utf8");
  const guarded = (tail) => new RegExp('^[ \\t]*if \\[ "\\$\\{PARENTODO_HARNESS_GATE:-\\}" != 1 \\] && [^\\n]*' + tail.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "m").test(text);
  const count = (re) => (text.match(re) || []).length;
  assert.ok(guarded('[ -f "$stamp" ]'), "the bare script-test stamp read lost its PARENTODO_HARNESS_GATE guard");
  assert.ok(guarded("harness_suite_closure_matches"), "the closure-record skip lost its PARENTODO_HARNESS_GATE guard");
  assert.equal(count(/\[ -f "\$stamp" \]/g), 1, "a second bare-stamp read exists, so a dead copy can hide the live guard");
  assert.equal(count(/harness_suite_closure_matches\s+[\\"'$]/g), 1, "a second closure-record read exists, so a dead copy can hide the live guard");
});

test("each check declares exactly one valid track in its first 10 lines", () => {
  for (const id of ids) {
    const tracks = declared(id);
    assert.deepEqual(tracks.length, 1, id + " declares " + tracks.length + " track lines");
    assert.ok(["A", "B", "both"].includes(tracks[0]), id + " declares " + tracks[0]);
  }
});

test("the A, B and both lists are the whole folder, with each check in exactly one", () => {
  assert.deepEqual([...A, ...B, ...BOTH].sort(), ids, "the lists and checks.d disagree");
  assert.equal(new Set([...A, ...B, ...BOTH]).size, ids.length, "a check is in two lists");
  for (const id of A) assert.deepEqual(declared(id), ["A"], id);
  for (const id of B) assert.deepEqual(declared(id), ["B"], id);
  for (const id of BOTH) assert.deepEqual(declared(id), ["both"], id);
});
