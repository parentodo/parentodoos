// A lane build skips the anchor shards (row FormalAnchorGraphReplayRest of build/replay-suites.txt) when their key
// matches a recorded pass; the merge gate reads none. The key must change when a file the shards read changes, the
// graph fixtures above all, and must not change for a file they do not read. Proven on the real row and the real cache code, in a sandbox checkout
// that holds one file per in= path of the row.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");

const repo = path.resolve(__dirname, "../../..");
const ROW = "FormalAnchorGraphReplayRest";
const HARNESS = ["scripts/build/lib/replay-pass.sh", "scripts/build/lib/replay-table.sh", "scripts/build/lib/replay-cache.sh",
  "scripts/build/lib/test-pass.sh", "scripts/build/lib/input-digest.sh", "scripts/build/replay-inputs.js",
  "scripts/build/lib/unit-timeout.sh", "scripts/build/replay-suites.txt"];
const FIXTURE = "parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/shift/graph.json";

function sandbox(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "anchor-row-key-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const file of HARNESS) {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.copyFileSync(path.join(repo, file), path.join(root, file));
  }
  const table = fs.readFileSync(path.join(repo, "scripts/build/replay-suites.txt"), "utf8").replace(/\\\n/g, " ");
  const row = table.split("\n").find((line) => line.startsWith(ROW + " "));
  assert.ok(row, "the real table has the anchor row");
  for (const spec of row.split(/\s+/).filter((token) => token.startsWith("in=")).map((token) => token.slice(3))) {
    const file = path.extname(spec) ? spec : path.join(spec, "Placeholder.swift");
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), spec + "\n");
  }
  fs.mkdirSync(path.dirname(path.join(root, FIXTURE)), { recursive: true });
  fs.writeFileSync(path.join(root, FIXTURE), "{}\n");
  fs.mkdirSync(path.join(root, "functions", "src"), { recursive: true });
  fs.writeFileSync(path.join(root, "functions", "src", "unread.js"), "1\n");
  execFileSync("git", ["init", "-q"], { cwd: root });
  return root;
}

function digest(root) {
  const script = [
    'SCRIPT_DIR="$1/scripts/build"; REPO_DIR="$1"; LOG_PREFIX=test; log() { echo "$*" >&2; }',
    'source "$SCRIPT_DIR/lib/unit-timeout.sh"; source "$SCRIPT_DIR/lib/replay-table.sh"; source "$SCRIPT_DIR/lib/replay-cache.sh"',
    'MERGE_GATE=true replay_load_runs gate; REPLAY_TOOLCHAIN="Xcode test"',
    'for i in "${!REPLAY_RUN_NAMES[@]}"; do [ "${REPLAY_RUN_NAMES[$i]}" != "$2" ] || replay_digest "$i"; done',
  ].join("\n");
  const env = { ...process.env };
  for (const key of Object.keys(env)) if (key.startsWith("TEST_RUNNER_")) delete env[key];
  const result = spawnSync("bash", ["-c", script, "bash", root, ROW], { env, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout.trim(), /^[0-9a-f]{40,64}$/, result.stdout + result.stderr);
  return result.stdout.trim();
}

test("an edit to an anchor graph fixture changes the anchor row's cache key", (t) => {
  const root = sandbox(t);
  const before = digest(root);
  assert.equal(digest(root), before, "the key is stable for the same files");
  fs.writeFileSync(path.join(root, FIXTURE), '{"edges": 1}\n');
  assert.notEqual(digest(root), before);
});

test("an edit to a file the anchor row does not read keeps its cache key", (t) => {
  const root = sandbox(t);
  const before = digest(root);
  fs.writeFileSync(path.join(root, "functions", "src", "unread.js"), "2\n");
  assert.equal(digest(root), before);
});
