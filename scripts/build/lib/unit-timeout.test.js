const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const helper = path.join(__dirname, "unit-timeout.sh");
const checks = path.join(__dirname, "..", "..", "verify", "preflight", "checks.sh");

function limit(environment) {
  const env = { ...process.env, TEST_TIMEOUT: "", PARENTODO_CPU_ARCH: "", FSCHED_GRAPH_SHARDS: "", ...environment };
  if (env.TEST_TIMEOUT === "") delete env.TEST_TIMEOUT;
  if (env.FSCHED_GRAPH_SHARDS === "") delete env.FSCHED_GRAPH_SHARDS;
  if (env.PARENTODO_CPU_ARCH === "") delete env.PARENTODO_CPU_ARCH;
  const result = spawnSync("bash", ["-c", 'source "$1"; unit_pass_timeout_seconds', "bash", helper], { env, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

test("an Intel Mac gets 18000 s for the unit pass", () => {
  assert.equal(limit({ PARENTODO_CPU_ARCH: "x86_64" }), "18000");
});

test("an Apple-silicon Mac gets 9000 s for the unit pass", () => {
  assert.equal(limit({ PARENTODO_CPU_ARCH: "arm64" }), "9000");
});

test("the full merge gate's all-shard reconciler replay adds 2400 s; TEST_TIMEOUT still wins", () => {
  assert.equal(limit({ PARENTODO_CPU_ARCH: "x86_64", FSCHED_GRAPH_SHARDS: "all" }), "20400");
  assert.equal(limit({ PARENTODO_CPU_ARCH: "arm64", FSCHED_GRAPH_SHARDS: "all" }), "11400");
  assert.equal(limit({ PARENTODO_CPU_ARCH: "arm64", FSCHED_GRAPH_SHARDS: "16" }), "9000");
  assert.equal(limit({ PARENTODO_CPU_ARCH: "arm64", FSCHED_GRAPH_SHARDS: "all", TEST_TIMEOUT: "60" }), "60");
});

test("TEST_TIMEOUT overrides the architecture default", () => {
  assert.equal(limit({ PARENTODO_CPU_ARCH: "x86_64", TEST_TIMEOUT: "30" }), "30");
  assert.equal(limit({ PARENTODO_CPU_ARCH: "arm64", TEST_TIMEOUT: "7200" }), "7200");
});

test("without an override the helper reads this machine and answers 9000 or 18000", () => {
  assert.match(limit({}), /^(9000|18000)$/);
});

test("the preflight stale-build threshold uses the same helper, with no literal limit", () => {
  const source = fs.readFileSync(checks, "utf8");
  const start = source.indexOf("check_stale_build()");
  const body = source.slice(start, source.indexOf("\n}\n", start));
  assert.match(body, /unit_pass_timeout_seconds/);
  assert.doesNotMatch(body, /\b9000\b/);
});
