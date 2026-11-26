const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const lib = __dirname;

function limit(fn, environment) {
  const env = { ...process.env, ...environment };
  for (const key of ["TEST_TIMEOUT", "PARENTODO_CPU_ARCH"]) if (!env[key]) delete env[key];
  const script = 'source "$1/unit-timeout.sh"; source "$1/anchor-timeout.sh"; "$2"';
  const result = spawnSync("bash", ["-c", script, "bash", lib, fn], { env, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

test("the anchor pass gets 13500 s on Apple silicon and 30000 s on Intel", () => {
  assert.equal(limit("anchor_pass_timeout_seconds", { PARENTODO_CPU_ARCH: "arm64" }), "13500");
  assert.equal(limit("anchor_pass_timeout_seconds", { PARENTODO_CPU_ARCH: "x86_64" }), "30000");
});

test("the anchor pass limit is its own: the unit pass keeps 9000 s on Apple silicon", () => {
  assert.equal(limit("unit_pass_timeout_seconds", { PARENTODO_CPU_ARCH: "arm64" }), "9000");
});

test("TEST_TIMEOUT overrides the anchor pass limit", () => {
  assert.equal(limit("anchor_pass_timeout_seconds", { PARENTODO_CPU_ARCH: "arm64", TEST_TIMEOUT: "30" }), "30");
});

test("test-passes.sh gives the anchor pass its limit from this helper, with no literal limit", () => {
  const passes = fs.readFileSync(path.join(lib, "test-passes.sh"), "utf8");
  // run_test_pass, which picks each pass's limit, lives in test-pass.sh, which test-passes.sh sources.
  const pass = fs.readFileSync(path.join(lib, "test-pass.sh"), "utf8");
  assert.match(passes, /source "\$SCRIPT_DIR\/lib\/anchor-timeout\.sh"/);
  assert.match(passes, /source "\$SCRIPT_DIR\/lib\/test-pass\.sh"/);
  assert.match(pass, /"\$label" = anchor \]; then pass_timeout=\$\(anchor_pass_timeout_seconds\); fi/);
  assert.doesNotMatch(passes, /\b13500\b/);
  assert.doesNotMatch(pass, /\b13500\b/);
});
