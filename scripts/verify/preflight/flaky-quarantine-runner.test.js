"use strict";
// check_script_tests reads the quarantine registry from the tree under check: an active entry is skipped (and never
// retried), an expired entry runs normally, a malformed line refuses the run, and the digest key carries the active set.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../../build/lib/test-env");

const REPO = path.resolve(__dirname, "../../..");
const CHECKS = path.join(REPO, "scripts/verify/preflight/checks-scripts.sh");
const PASS = 'require("node:test")("passes", () => {});\n';
const FAIL = 'require("node:fs").writeFileSync(process.env.RAN, "ran\\n", { flag: "a" });\nrequire("node:test")("fails", () => { throw new Error("boom"); });\n';
const REGISTRY = "scripts/verify/flaky-quarantine.txt";

// The helpers checks-scripts.sh expects from preflight-doctor.sh, with err also on stderr for a finding.
const SCRIPT = [
  "set -euo pipefail",
  'root="$1"; checks="$2"; report="$3"',
  'ok(){ printf "ok %s\\n" "$*" >> "$report"; }',
  'info(){ printf "info %s\\n" "$*" >> "$report"; }',
  'warn(){ printf "warn %s\\n" "$*" >> "$report"; printf "%s\\n" "$*" >&2; }',
  'err(){ printf "err %s\\n" "$*" >> "$report"; printf "%s\\n" "$*" >&2; }',
  'record(){ printf "record %s\\n" "$*" >> "$report"; }',
  'export REPO_TOPLEVEL="$root"',
  'source "$checks"',
  "check_script_tests",
].join("\n");
const KEY_SCRIPT = [
  "set -euo pipefail",
  'root="$1"; checks="$2"',
  'ok(){ :; }; info(){ :; }; warn(){ :; }; err(){ :; }; record(){ :; }',
  'export REPO_TOPLEVEL="$root"',
  'source "$checks"',
  'quarantine_key "$root"',
].join("\n");
const DIGEST_SCRIPT = [
  "set -euo pipefail",
  'root="$1"; checks="$2"',
  'ok(){ :; }; info(){ :; }; warn(){ :; }; err(){ :; }; record(){ :; }',
  'export REPO_TOPLEVEL="$root"',
  'source "$checks"',
  'script_tests_digest "$root"',
].join("\n");

function fixture(t, registry, tests) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "flaky-runner-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts/verify/lib"), { recursive: true });
  fs.copyFileSync(path.join(REPO, "scripts/verify/lib/flaky-quarantine.js"), path.join(root, "scripts/verify/lib/flaky-quarantine.js"));
  for (const [rel, body] of Object.entries(tests)) fs.writeFileSync(path.join(root, rel), body);
  if (registry !== null) fs.writeFileSync(path.join(root, REGISTRY), registry);
  return root;
}

function run(t, root) {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), "flaky-state-"));
  t.after(() => fs.rmSync(work, { recursive: true, force: true }));
  const report = path.join(work, "report.txt");
  fs.writeFileSync(report, "");
  const ran = path.join(work, "ran.txt");
  const result = spawnSync("bash", ["-c", SCRIPT, "quarantine-runner", root, CHECKS, report], { encoding: "utf8", env: sealedEnv({ RAN: ran }) });
  return { result, report: fs.readFileSync(report, "utf8"), ran: fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").split("\n").filter(Boolean).length : 0 };
}

const entry = (id, expiry = "2099-12-31", owner = "human:test", reason = "known flaky") => [id, owner, expiry, reason].join("\t");

test("an active entry is skipped, the suite passes, and the skip is printed and recorded", (t) => {
  const root = fixture(t, entry("scripts/b.test.js") + "\n", { "scripts/a.test.js": PASS, "scripts/b.test.js": FAIL });
  const { result, report, ran } = run(t, root);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /^FLAKY-QUARANTINE: scripts\/b\.test\.js skipped until 2099-12-31, owner human:test: known flaky$/m);
  assert.equal(ran, 0, "the quarantined test ran");
  assert.match(report, /^record script_tests warn true false .*quarantined scripts\/b\.test\.js/m);
});

test("an expired entry runs the test normally, and its failure still fails the suite", (t) => {
  const root = fixture(t, entry("scripts/b.test.js", "2000-01-01") + "\n", { "scripts/a.test.js": PASS, "scripts/b.test.js": FAIL });
  const { result, report, ran } = run(t, root);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /script tests failed: scripts\/b\.test\.js/);
  assert.ok(ran > 0, "the expired test never ran");
  assert.match(report, /^record script_tests refuse false false/m);
});

test("a malformed registry refuses the run before a test starts", (t) => {
  const root = fixture(t, "scripts/b.test.js\thuman:test\t2099-12-31\n", { "scripts/a.test.js": PASS, "scripts/b.test.js": FAIL });
  const { result, report, ran } = run(t, root);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /^FLAKY-QUARANTINE: .+ at scripts\/verify\/flaky-quarantine\.txt:1\. Fix: /m);
  assert.equal(ran, 0, "the suite ran on a malformed registry");
  assert.match(report, /^record script_tests refuse false false/m);
});

test("the digest key carries the active set (id and expiry, sorted) and is empty with no active entries", (t) => {
  const root = fixture(t, entry("scripts/b.test.js", "2099-12-31") + "\n" + entry("scripts/a.test.js", "2098-01-01") + "\n", { "scripts/a.test.js": PASS, "scripts/b.test.js": PASS });
  const key = spawnSync("bash", ["-c", KEY_SCRIPT, "quarantine-key", root, CHECKS], { encoding: "utf8", env: sealedEnv() });
  assert.equal(key.status, 0, key.stderr);
  assert.equal(key.stdout, "scripts/a.test.js\t2098-01-01\nscripts/b.test.js\t2099-12-31\n");
  const empty = fixture(t, null, { "scripts/a.test.js": PASS });
  assert.equal(spawnSync("bash", ["-c", KEY_SCRIPT, "quarantine-key", empty, CHECKS], { encoding: "utf8", env: sealedEnv() }).stdout, "");
  const source = fs.readFileSync(CHECKS, "utf8");
  assert.match(source, /key="\$\(node --version\)" \|\| return 0\n[^]*quarantine_key "\$root"/, "script_tests_digest does not mix the active quarantine set into its key");
});

test("a registry that quarantines every discovered test refuses instead of passing", (t) => {
  const root = fixture(t, entry("scripts/a.test.js") + "\n" + entry("scripts/b.test.js") + "\n", { "scripts/a.test.js": PASS, "scripts/b.test.js": PASS });
  const { result, report, ran } = run(t, root);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(ran, 0);
  assert.match(report, /^record script_tests refuse false false FLAKY-QUARANTINE: every discovered test is quarantined \(2\)/m);
});

function digestFixture(t, registry) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "flaky-digest-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts/verify/lib"), { recursive: true });
  fs.copyFileSync(path.join(REPO, "scripts/verify/lib/flaky-quarantine.js"), path.join(root, "scripts/verify/lib/flaky-quarantine.js"));
  fs.writeFileSync(path.join(root, "scripts/a.test.js"), PASS);
  fs.writeFileSync(path.join(root, "scripts/b.test.js"), PASS);
  fs.writeFileSync(path.join(root, REGISTRY), registry);
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: root, env: sealedEnv(), encoding: "utf8" }).status, 0, args.join(" "));
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  return root;
}
const digestAt = (root, today) => spawnSync("bash", ["-c", DIGEST_SCRIPT, "digest", root, CHECKS], { encoding: "utf8", env: sealedEnv({ PARENTODO_QUARANTINE_TODAY: today }) }).stdout.trim();

test("the digest changes when an active entry crosses its expiry, and is constant with none", (t) => {
  const root = digestFixture(t, entry("scripts/b.test.js", "2026-12-10") + "\n");
  const before = digestAt(root, "2026-12-05");
  const after = digestAt(root, "2026-12-11");
  assert.match(before, /^[0-9a-f]{40}$/);
  assert.notEqual(before, after, "the digest did not change when the entry expired");
  const none = digestFixture(t, "# no entries\n");
  assert.equal(digestAt(none, "2026-12-05"), digestAt(none, "2026-12-11"));
});
