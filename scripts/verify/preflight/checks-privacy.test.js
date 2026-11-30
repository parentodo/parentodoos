// check_privacy_code (checks-privacy.sh) runs whatever the script-test stamp says: the privacy scan reads app Sources,
// and a skipped script-test pass must never stand in for it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../../build/lib/test-env");
const { checksScriptsPath, writeFile, gitRepo } = require("../preflight-doctor.fixture");

test("after a stamped script-test pass, a Sources-only tracking change skips the script tests and the privacy check still refuses", (t) => {
  const root = gitRepo(t, "parentodo-privacy-stamp-");
  const stamp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-privacy-stamp-")), "stamp");
  t.after(() => fs.rmSync(path.dirname(stamp), { recursive: true, force: true }));
  writeFile(root, "scripts/ok.test.js", 'require("node:test")("ok", () => {});\n');
  for (const name of ["privacy-code-scan.js", "privacy-files.js"]) writeFile(root, "scripts/verify/" + name, fs.readFileSync(path.join(__dirname, "..", name), "utf8"));
  writeFile(root, "parentodo-ios/project.yml", "name: Parentodo\ntargets:\n  Parentodo:\n    type: application\n    platform: iOS\n    sources:\n      - path: Parentodo/Sources\n");
  writeFile(root, "parentodo-ios/Parentodo/Sources/App/Clean.swift", "struct Clean {}\n");
  const privacyChecks = path.join(__dirname, "checks-privacy.sh");
  const run = () => spawnSync("bash", ["-c", [
    "set -euo pipefail",
    "refused=0",
    'info() { echo "info: $*"; }',
    'ok() { echo "ok: $*"; }',
    'warn() { echo "warn: $*"; }',
    'err() { echo "err: $*"; }',
    'record() { echo "record: $*"; if [ "$2" = refuse ] && [ "$3" = false ]; then refused=1; fi; }',
    `source "${checksScriptsPath}"`,
    `if [ -f "${privacyChecks}" ]; then source "${privacyChecks}"; fi`,
    "check_script_tests",
    "if declare -F check_privacy_code >/dev/null; then check_privacy_code; fi",
    '[ "$refused" = 1 ] && exit 2 || exit 0',
  ].join("\n")], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, PARENTODO_SCRIPT_TESTS_STAMP: stamp }) });

  const first = run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.ok(fs.existsSync(stamp), "the first pass left no stamp");
  writeFile(root, "parentodo-ios/Parentodo/Sources/App/W.swift", "import CoreLocation\n");
  const second = run();
  assert.equal(second.status, 2, "a Sources change is a script-test digest input, so it reruns the tests once: " + second.stdout + second.stderr);
  // Sources is a digest input (418a9a08b), so the change reruns the tests once and stamps the new tree; the third run
  // is the one that skips. The privacy scan must refuse there too: it never rides that stamp.
  const third = run();
  assert.match(third.stdout, /record: script_tests info true false skipped: inputs unchanged since the last pass/, "the Sources-only change reran the script tests, so this case proves nothing about the stamp");
  assert.match(third.stdout, /record: privacy_code refuse false false/, "the privacy check rode the script-test stamp: " + third.stdout);
  assert.equal(third.status, 2, third.stdout + third.stderr);
});

test("check_privacy_code runs the xcodegen PREFLIGHT_XCODEGEN names, as check_xcodegen_sources does", (t) => {
  const root = gitRepo(t, "parentodo-privacy-xcodegen-");
  for (const name of ["privacy-code-scan.js", "privacy-files.js"]) writeFile(root, "scripts/verify/" + name, fs.readFileSync(path.join(__dirname, "..", name), "utf8"));
  writeFile(root, "parentodo-ios/project.yml", "name: Parentodo\ntargets:\n  Parentodo:\n    type: application\n    platform: iOS\n    sources:\n      - path: Parentodo/Sources\n");
  writeFile(root, "parentodo-ios/Parentodo/Sources/App/Clean.swift", "struct Clean {}\n");
  const run = spawnSync("bash", ["-c", [
    'ok() { echo "ok: $*"; }',
    'err() { echo "err: $*"; }',
    'record() { echo "record: $*"; }',
    `source "${path.join(__dirname, "checks-privacy.sh")}"`,
    "check_privacy_code",
  ].join("\n")], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, PREFLIGHT_XCODEGEN: path.join(root, "no-such-xcodegen") }) });
  assert.match(run.stdout, /record: privacy_code refuse false false/, "the scan ran the xcodegen on PATH, not the one PREFLIGHT_XCODEGEN names: " + run.stdout + run.stderr);
  assert.match(run.stderr, /no-such-xcodegen/, run.stderr);
  assert.match(run.stderr, /brew install xcodegen/, run.stderr);
});
