// check_firebase_project reads `firebase use`. Under gate load that read can fail (a transient auth/config miss;
// the one observed printed 'login?'), and the switch that follows can fail the same way. The check must retry a
// bounded number of times before it refuses, and a persistent failure must still refuse.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../../build/lib/test-env");

// checks-firebase.sh arrives with the fix; before it, the check lives in checks.sh.
const checkSources = [path.join(__dirname, "checks.sh"), path.join(__dirname, "checks-firebase.sh")];

// Each fake counts its own read and switch calls, so a test can assert attempts ran, not just that the check refused.
// A failed read exits nonzero, as the real CLI does on an auth failure.
const FLAKY = `
state="$FAKE_FIREBASE_STATE"
if [ "\${1:-}" = use ] && [ "$#" -eq 1 ]; then
  n=$(( $(cat "$state/read" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/read"
  if [ "$n" -eq 1 ]; then printf '%s\\n' 'login?'; exit 1; fi
  printf '%s\\n' 'parentodo-4e4c6 (current)'
elif [ "\${1:-}" = use ]; then
  n=$(( $(cat "$state/switch" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/switch"
  if [ "$n" -eq 1 ]; then printf '%s\\n' 'login?' >&2; exit 1; fi
  printf '%s\\n' 'parentodo-4e4c6 (current)'
fi
`;

// A different auth-error wording than the observed 'login?'. Its last token is 'login', which the old text-only
// retry accepted as a project id; the exit status must drive the retry instead.
const AUTH_ERROR_RECOVERS = `
state="$FAKE_FIREBASE_STATE"
if [ "\${1:-}" = use ] && [ "$#" -eq 1 ]; then
  n=$(( $(cat "$state/read" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/read"
  if [ "$n" -eq 1 ]; then printf '%s\\n' 'Command requires authentication, please run firebase login'; exit 1; fi
  printf '%s\\n' 'parentodo-4e4c6 (current)'
fi
`;

const ALWAYS_FAILS = `
state="$FAKE_FIREBASE_STATE"
if [ "\${1:-}" = use ] && [ "$#" -eq 1 ]; then
  n=$(( $(cat "$state/read" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/read"
  printf '%s\\n' 'login?'; exit 1
fi
if [ "\${1:-}" = use ]; then
  n=$(( $(cat "$state/switch" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/switch"
  printf '%s\\n' 'login?'; exit 1
fi
`;

const SWITCH_FLAKY = `
state="$FAKE_FIREBASE_STATE"
if [ "\${1:-}" = use ] && [ "$#" -eq 1 ]; then
  n=$(( $(cat "$state/read" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/read"
  printf '%s\\n' 'login?'; exit 1
fi
if [ "\${1:-}" = use ]; then
  n=$(( $(cat "$state/switch" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/switch"
  if [ "$n" -eq 1 ]; then printf '%s\\n' 'login?' >&2; exit 1; fi
  printf '%s\\n' 'parentodo-4e4c6 (current)'
fi
`;

// Records the XDG_CONFIG_HOME the CLI runs under. The read reports a wrong project and the switch the right one, so a
// test sees both invocations take the caller's config.
const RECORDS_XDG = `
state="$FAKE_FIREBASE_STATE"
printf '%s\\n' "\${XDG_CONFIG_HOME-unset}" >> "$state/xdg_seen"
if [ "\${1:-}" = use ] && [ "$#" -eq 1 ]; then printf '%s\\n' 'parentodo-wrong (current)'; exit 0; fi
if [ "\${1:-}" = use ]; then printf '%s\\n' 'parentodo-4e4c6 (current)'; exit 0; fi
`;

function runCheck(t, { firebaseBody, noFix = false, withCli = true, xdgConfigHome }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-firebase-retry-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const binDir = path.join(root, "bin");
  const stateDir = path.join(root, "state");
  fs.mkdirSync(binDir);
  fs.mkdirSync(stateDir);
  if (withCli) fs.writeFileSync(path.join(binDir, "firebase"), `#!/bin/bash\n${firebaseBody}\n`, { mode: 0o755 });

  const script = [
    "set -uo pipefail",
    "REFUSALS=()",
    "refused=0",
    'info() { :; }; ok() { echo "ok: $*"; }; warn() { echo "warn: $*"; }; err() { echo "err: $*"; }; say() { :; }',
    'record() { echo "record: $*"; if [ "$2" = refuse ] && [ "$3" = false ]; then refused=1; fi; }',
    `REPO_TOPLEVEL="${root}"`,
    "EXPECTED_FIREBASE_PROJECT=parentodo-4e4c6",
    `NO_FIX=${noFix ? "true" : "false"}`,
    `source "${checkSources[0]}"`,
    `if [ -f "${checkSources[1]}" ]; then source "${checkSources[1]}"; fi`,
    "check_firebase_project",
    'echo "SURVIVED refused=$refused"',
    '[ "$refused" = 1 ] && exit 2 || exit 0',
  ].join("\n");

  const env = sealedEnv({
    PATH: withCli ? `${binDir}${path.delimiter}/bin${path.delimiter}/usr/bin` : binDir,
    FAKE_FIREBASE_STATE: stateDir,
    // A real transient is seconds apart; a test that waits for it is a test no one runs.
    PREFLIGHT_FIREBASE_ATTEMPTS: "3",
    PREFLIGHT_FIREBASE_RETRY_DELAY: "0",
    ...(xdgConfigHome ? { XDG_CONFIG_HOME: xdgConfigHome } : {}),
  });
  const result = spawnSync("/bin/bash", ["-c", script], { encoding: "utf8", timeout: 300000, env });
  const count = (name) => (fs.existsSync(path.join(stateDir, name)) ? Number(fs.readFileSync(path.join(stateDir, name), "utf8")) : 0);
  const lines = (name) => (fs.existsSync(path.join(stateDir, name)) ? fs.readFileSync(path.join(stateDir, name), "utf8").split("\n").filter(Boolean) : []);
  return { result, readCalls: count("read"), switchCalls: count("switch"), xdgSeen: lines("xdg_seen") };
}

test("a transient 'login?' on the read recovers on the next attempt and the check passes", (t) => {
  const { result, readCalls, switchCalls } = runCheck(t, { firebaseBody: FLAKY });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /record: firebase_project refuse true false firebase project=parentodo-4e4c6/, result.stdout);
  assert.equal(readCalls, 2, "the read failed once and retried");
  assert.equal(switchCalls, 0, "the recovered read did not need a switch");
});

test("a different auth-error wording on the read retries on exit status, not on the text 'login?'", (t) => {
  const { result, readCalls } = runCheck(t, { firebaseBody: AUTH_ERROR_RECOVERS });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /record: firebase_project refuse true false firebase project=parentodo-4e4c6/, result.stdout);
  assert.equal(readCalls, 2, "a nonzero read was retried even though its text did not say 'login?'");
});

test("a failed switch retries and a later switch fixes the project", (t) => {
  const { result, readCalls, switchCalls } = runCheck(t, { firebaseBody: SWITCH_FLAKY });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /record: firebase_project refuse true true switched firebase to parentodo-4e4c6/, result.stdout);
  assert.equal(readCalls, 3, "the read used its whole bound before the switch");
  assert.equal(switchCalls, 2, "the switch ran once, failed, and recovered on the next attempt");
});

test("a persistent failure still refuses and the message names the attempts", (t) => {
  const { result, readCalls, switchCalls } = runCheck(t, { firebaseBody: ALWAYS_FAILS });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout, /SURVIVED refused=1/, result.stdout);
  assert.match(result.stdout, /record: firebase_project refuse false false .*after 3 attempts/, result.stdout);
  assert.equal(readCalls, 3, "the read is bounded at three attempts");
  assert.equal(switchCalls, 3, "the switch is bounded at three attempts");
});

test("a missing firebase CLI warns without refusing", (t) => {
  const { result } = runCheck(t, { withCli: false });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /record: firebase_project warn false false firebase CLI missing manual/, result.stdout);
  assert.match(result.stdout, /SURVIVED refused=0/, result.stdout);
});

test("--no-fix refuses a failing read without switching the project", (t) => {
  const { result, readCalls, switchCalls } = runCheck(t, { firebaseBody: ALWAYS_FAILS, noFix: true });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout, /SURVIVED refused=1/, result.stdout);
  assert.match(result.stdout, /rerun without --no-fix/, result.stdout);
  assert.equal(readCalls, 3, "the read is bounded at three attempts");
  assert.equal(switchCalls, 0, "--no-fix must not run the switch");
});

// The merge gate fences a row by pointing XDG_CONFIG_HOME at a temp dir (gate-runner.js rowEnv). The firebase login
// lives under the caller's real config, so a fenced read authenticates as nobody and the check refuses. The read and the
// switch must run with the caller's config even when the gate has fenced XDG_CONFIG_HOME.
test("the read and switch ignore the gate's fenced XDG_CONFIG_HOME and use the caller's config", (t) => {
  const gateXdg = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-xdg-"));
  t.after(() => fs.rmSync(gateXdg, { recursive: true, force: true }));
  const { result, xdgSeen } = runCheck(t, { firebaseBody: RECORDS_XDG, xdgConfigHome: gateXdg });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.ok(xdgSeen.length >= 2, `the read and the switch both ran (saw ${xdgSeen.length})`);
  for (const seen of xdgSeen) {
    assert.notEqual(seen, gateXdg, "the gate's fenced XDG_CONFIG_HOME must not reach firebase");
  }
});

// The K9b gate race: row 4 (local-build) and row 6 (run-checks --all) both run preflight, and two `firebase use` calls
// share one configstore, so one sees the other's partial write. The check must retry that contention, not report a
// failed switch.
const CONTENDED = `
lock="$FAKE_FIREBASE_LOCK"
state="$FAKE_FIREBASE_STATE"
if [ "\${1:-}" = use ]; then
  if ! mkdir "$lock" 2>/dev/null; then
    n=$(( $(cat "$state/contended" 2>/dev/null || echo 0) + 1 )); printf '%s\\n' "$n" > "$state/contended"
    printf '%s\\n' 'login?'; exit 1
  fi
  trap 'rmdir "$lock" 2>/dev/null' EXIT
  sleep 0.05
  rmdir "$lock" 2>/dev/null
  trap - EXIT
  printf '%s\\n' 'parentodo-4e4c6 (current)'
fi
`;

async function runTwoAtOnce(t, attempts) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-firebase-both-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const binDir = path.join(root, "bin");
  const stateDir = path.join(root, "state");
  fs.mkdirSync(binDir);
  fs.mkdirSync(stateDir);
  fs.writeFileSync(path.join(binDir, "firebase"), `#!/bin/bash\n${CONTENDED}\n`, { mode: 0o755 });
  const script = [
    "set -uo pipefail",
    "refused=0",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { echo "err: $*"; }; say() { :; }',
    'record() { if [ "$2" = refuse ] && [ "$3" = false ]; then refused=1; fi; }',
    `REPO_TOPLEVEL="${root}"`,
    "EXPECTED_FIREBASE_PROJECT=parentodo-4e4c6",
    "NO_FIX=false",
    `source "${checkSources[0]}"`,
    `if [ -f "${checkSources[1]}" ]; then source "${checkSources[1]}"; fi`,
    "check_firebase_project",
    '[ "$refused" = 1 ] && exit 2 || exit 0',
  ].join("\n");
  const env = sealedEnv({
    PATH: `${binDir}${path.delimiter}/bin${path.delimiter}/usr/bin`,
    FAKE_FIREBASE_STATE: stateDir,
    FAKE_FIREBASE_LOCK: path.join(root, "lock"),
    PREFLIGHT_FIREBASE_ATTEMPTS: String(attempts),
    PREFLIGHT_FIREBASE_RETRY_DELAY: "0.1",
  });
  const spawn = require("node:child_process").spawn;
  const one = () => new Promise((resolve) => {
    const child = spawn("/bin/bash", ["-c", script], { env });
    let out = "";
    child.stdout.on("data", (d) => { out += d; });
    child.stderr.on("data", (d) => { out += d; });
    child.on("close", (status) => resolve({ status, out }));
  });
  const [a, b] = await Promise.all([one(), one()]);
  const contended = fs.existsSync(path.join(stateDir, "contended")) ? Number(fs.readFileSync(path.join(stateDir, "contended"), "utf8")) : 0;
  return { a, b, contended };
}

test("two gate rows that use firebase at once both pass, and one attempt each does not", async (t) => {
  const both = await runTwoAtOnce(t, 3);
  assert.equal(both.a.status, 0, both.a.out);
  assert.equal(both.b.status, 0, both.b.out);
  assert.ok(both.contended >= 1, "the fixture must have made the calls contend");
  const one = await runTwoAtOnce(t, 1);
  assert.ok(one.a.status !== 0 || one.b.status !== 0, "with no retry the contention refuses one row");
});
