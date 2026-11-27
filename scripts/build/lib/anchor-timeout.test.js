// The merge gate's anchor shards are the FormalAnchorGraphReplayRest row of build/replay-suites.txt (merge-gate=only).
// Their limit is that row's timeout column; lib/anchor-timeout.sh, which held it before, is gone. Owner rule: never
// shorten a limit, so the row keeps the old values.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("./test-env");

const lib = __dirname;
const ROW = "FormalAnchorGraphReplayRest";

// Loads the real table the way local-build.sh --gate does and prints "<limit> <env>" of the anchor row, or of the
// unit pass with "unit".
function limit(what, environment, tier = "gate") {
  const env = sealedEnv({ MERGE_GATE: "true", ...environment });
  for (const key of ["TEST_TIMEOUT", "PARENTODO_CPU_ARCH"]) if (!env[key]) delete env[key];
  const script = [
    'SCRIPT_DIR="$1/.."; log() { echo "$*" >&2; }',
    'source "$1/unit-timeout.sh"; source "$1/replay-table.sh"',
    'if [ "$2" = unit ]; then unit_pass_timeout_seconds; exit 0; fi',
    'replay_load_runs "$3"',
    'for i in "${!REPLAY_RUN_NAMES[@]}"; do [ "${REPLAY_RUN_NAMES[$i]}" != "$2" ] || echo "${REPLAY_RUN_LIMITS[$i]} ${REPLAY_RUN_ENVS[$i]}"; done',
  ].join("\n");
  const result = spawnSync("bash", ["-c", script, "bash", lib, what, tier], { env, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

test("the anchor row keeps the old anchor pass limits: 13500 s on Apple silicon and 30000 s on Intel", () => {
  assert.equal(limit(ROW, { PARENTODO_CPU_ARCH: "arm64" }), "13500 TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest");
  assert.equal(limit(ROW, { PARENTODO_CPU_ARCH: "x86_64" }), "30000 TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest");
  assert.equal(limit(ROW + "-part1", { PARENTODO_CPU_ARCH: "arm64" }, "nightly").split(" ")[0], "13500", "the nightly run keeps it too");
  assert.equal(limit(ROW + "-part2", { PARENTODO_CPU_ARCH: "x86_64" }, "nightly").split(" ")[0], "30000");
});

test("the anchor row's limit is its own: the unit pass keeps 9000 s on Apple silicon", () => {
  assert.equal(limit("unit", { PARENTODO_CPU_ARCH: "arm64" }), "9000");
});

test("TEST_TIMEOUT overrides the anchor row's limit, as for every replay run", () => {
  // run_test_pass (test-pass.sh) reads a row's limit from REPLAY_PASS_TIMEOUT only when TEST_TIMEOUT is not set;
  // local-build-replay.test.js runs that rule ("a row's timeout column limits its run, per CPU, and TEST_TIMEOUT still
  // overrides it").
  const pass = fs.readFileSync(path.join(lib, "test-pass.sh"), "utf8");
  assert.match(pass, /\[ -n "\$\{TEST_TIMEOUT:-\}" \] \|\| \[ -z "\$\{REPLAY_PASS_TIMEOUT:-\}" \] \|\| pass_timeout="\$REPLAY_PASS_TIMEOUT"/);
});

test("the anchor limit lives only in its row's timeout column: test-pass.sh and test-passes.sh name no anchor limit", () => {
  const passes = fs.readFileSync(path.join(lib, "test-passes.sh"), "utf8");
  const pass = fs.readFileSync(path.join(lib, "test-pass.sh"), "utf8");
  for (const text of [passes, pass]) {
    assert.doesNotMatch(text, /\b13500\b|anchor_pass_timeout|anchor-timeout\.sh/);
    assert.doesNotMatch(text, /PARENTODO_ANCHOR_REPLAY/, "the anchor env reaches only the row's run");
  }
  assert.ok(!fs.existsSync(path.join(lib, "anchor-timeout.sh")));
});
