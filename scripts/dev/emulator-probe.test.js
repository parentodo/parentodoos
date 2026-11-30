const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const libSource = path.join(__dirname, "emulator-lib.sh");

// suite: null (no state), or { offset, repo: "self" | "other" } for a live suite recorded in the state dir.
// listener: a port the fake lsof reports as held by a stranger. lockAge: seconds a live holder has held the lock.
// logAge: seconds since the suite's log last changed (null: no log). The stall window is 90 s in these cases.
// holder: false leaves the lock dir with no holder file (a start KILLed between its mkdir and its holder write).
function probe(t, { suite = null, listener = null, lockAge = null, logAge = null, holder = true, offset = "10" } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-probe-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  // The state dir name comes from the repo basename and offset only, so the basename must be unique per fixture.
  const repo = path.join(root, path.basename(root));
  const binDir = path.join(root, "bin");
  fs.mkdirSync(repo);
  fs.mkdirSync(binDir);
  fs.writeFileSync(path.join(repo, "firebase.json"), "{}\n");
  fs.writeFileSync(path.join(repo, ".firebaserc"), "{}\n");
  fs.writeFileSync(path.join(binDir, "lsof"), `#!/bin/bash
for arg in "$@"; do [ "$arg" = "-tiTCP:${listener}" ] && { echo 4242; exit 0; }; done
exit 1
`, { mode: 0o755 });
  const harness = path.join(root, "harness.sh");
  fs.writeFileSync(harness, `#!/bin/bash
set -euo pipefail
LOG_PREFIX="[probe-test]"
source "$1"
require_live_lease() { return 0; }
emulator_pid_is_owned() { return 0; }
REPO="$(cd "$2" && pwd -P)"
( _emu_init_scope "$REPO"
  rm -rf "$EMU_STATE_DIR" "$EMU_LOCK_DIR"
  if [ -n "$SUITE_OFFSET" ]; then
    mkdir -p "$EMU_STATE_DIR"
    printf '%s\\n' "$$" > "$EMU_PID_FILE"
    printf '%s\\n' "$SUITE_OFFSET" > "$EMU_STATE_DIR/offset"
    if [ "$SUITE_REPO" = self ]; then printf '%s\\n' "$REPO" > "$EMU_REPO_FILE"; else printf '/elsewhere\\n' > "$EMU_REPO_FILE"; fi
    _emu_config_identity "$REPO" > "$EMU_CONFIG_FILE"
  fi
  if [ -n "$LOCK_AGE" ]; then
    mkdir -p "$EMU_LOCK_DIR"
    [ -n "$NO_HOLDER" ] || printf '%s\\n' "$$" > "$EMU_LOCK_DIR/holder"
    touch -t "$(date -r $(( $(date +%s) - LOCK_AGE )) +%Y%m%d%H%M.%S)" "$EMU_LOCK_DIR"
  fi
  if [ -n "$LOG_AGE" ]; then
    mkdir -p "$EMU_STATE_DIR"
    echo "i  functions: Loading functions definitions" > "$EMU_LOG_FILE"
    touch -t "$(date -r $(( $(date +%s) - LOG_AGE )) +%Y%m%d%H%M.%S)" "$EMU_LOG_FILE"
  fi
  printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR"
)
if (emulator_probe "$REPO"); then echo RESULT=pass; else echo RESULT=refused; fi
printf 'SCOPE_READY=%s\\n' "$_EMU_SCOPE_READY"
`, { mode: 0o755 });
  const env = {
    ...process.env,
    PATH: `${binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_EMULATOR_LEASE_DIR: root,
    PARENTODO_EMULATOR_PORT_OFFSET: offset,
    SUITE_OFFSET: suite ? String(suite.offset) : "",
    SUITE_REPO: suite ? suite.repo : "",
    LOCK_AGE: lockAge === null ? "" : String(lockAge),
    LOG_AGE: logAge === null ? "" : String(logAge),
    NO_HOLDER: holder ? "" : "1",
    PARENTODO_EMULATOR_STALL_SECONDS: "90",
  };
  const result = spawnSync("bash", [harness, libSource, repo], { encoding: "utf8", env });
  const stateDir = (result.stdout.match(/^STATE_DIR=(.*)$/m) || [])[1];
  if (stateDir) t.after(() => fs.rmSync(stateDir, { recursive: true, force: true }));
  if (stateDir) t.after(() => fs.rmSync(`${stateDir}.lock`, { recursive: true, force: true }));
  return { ...result, output: result.stdout + result.stderr, stateDir };
}

test("emulator probe passes with free ports and no suite, and creates no state", (t) => {
  const result = probe(t);
  assert.match(result.stdout, /RESULT=pass/, result.output);
  assert.equal(fs.existsSync(result.stateDir), false, "the probe created the state dir");
  assert.equal(fs.existsSync(`${result.stateDir}.lock`), false, "the probe took the emulator lock");
});

test("emulator probe runs in a subshell and leaves the caller's scope unset", (t) => {
  const result = probe(t);
  assert.match(result.stdout, /SCOPE_READY=false/, result.output);
});

test("emulator probe refuses a stranger listening on an emulator port", (t) => {
  const result = probe(t, { listener: 9109 });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /port 9109 PID 4242/);
});

test("emulator probe accepts this worktree's live suite at the run's offset", (t) => {
  const result = probe(t, { suite: { offset: 10, repo: "self" }, listener: 9109 });
  assert.match(result.stdout, /RESULT=pass/, result.output);
});

test("emulator probe refuses a live suite at another offset", (t) => {
  const result = probe(t, { suite: { offset: 20, repo: "self" } });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /port offset 20, but this run needs offset 10/);
  assert.match(result.output, /scripts\/local-dev\.sh --stop/);
});

test("emulator probe refuses a live suite recorded for another worktree", (t) => {
  const result = probe(t, { suite: { offset: 10, repo: "other" } });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /not owned by this worktree/);
});

test("emulator probe waits out a lock a live start holds briefly", (t) => {
  const result = probe(t, { lockAge: 5 });
  assert.match(result.stdout, /RESULT=pass/, result.output);
});

test("emulator probe refuses a lock a live process has held past the start's 90s wait", (t) => {
  const result = probe(t, { lockAge: 300 });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /emulator lock .* held by live PID \d+ for \d+s and the last line of \S+ has not changed for 90s/);
});

test("emulator probe waits for a lock a live start has held long while its suite log still changes", (t) => {
  const result = probe(t, { lockAge: 300, logAge: 5 });
  assert.match(result.stdout, /RESULT=pass/, result.output);
});

test("emulator probe refuses a lock a live start has held long when its suite log stopped changing", (t) => {
  const result = probe(t, { lockAge: 300, logAge: 200 });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /has not changed for 90s, so the start it guards is stalled/);
});

test("emulator probe refuses a lock dir with no holder file once it and the suite log are quiet, as the start does", (t) => {
  const result = probe(t, { lockAge: 300, holder: false });
  assert.match(result.stdout, /RESULT=refused/, result.output);
  assert.match(result.output, /emulator lock .* held by no recorded holder for \d+s and the last line of \S+ has not changed for 90s/);
});

test("emulator probe waits out a lock dir with no holder file that is younger than the stall window", (t) => {
  const result = probe(t, { lockAge: 5, holder: false });
  assert.match(result.stdout, /RESULT=pass/, result.output);
});

// Parity: emulator_probe is a hand-written twin of the refusals in start_or_reuse_emulators. Both run
// on one fixture, so a refusal added to or changed in one of them fails here. Lock cases stay in the
// probe tests above: start_or_reuse_emulators waits on a held lock until the start it guards stalls (_emu_lock_stalled).
// suite.ready: the suite's log says ready and its ports listen, so the start takes its reuse path.
function probeAndStart(t, { suite = null, listener = null, offset = "10" } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-parity-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  // The state dir name comes from the repo basename and offset only, so the basename must be unique per fixture.
  const repo = path.join(root, path.basename(root));
  const binDir = path.join(root, "bin");
  fs.mkdirSync(repo);
  fs.mkdirSync(binDir);
  fs.writeFileSync(path.join(repo, "firebase.json"), "{}\n");
  fs.writeFileSync(path.join(repo, ".firebaserc"), "{}\n");
  fs.writeFileSync(path.join(binDir, "lsof"), `#!/bin/bash
for arg in "$@"; do
  case "$arg" in -tiTCP:*) { [ -n "$SUITE_READY" ] || [ "$arg" = "-tiTCP:${listener}" ]; } && { echo 4242; exit 0; } ;; esac
done
exit 1
`, { mode: 0o755 });
  const harness = path.join(root, "harness.sh");
  fs.writeFileSync(harness, `#!/bin/bash
set -euo pipefail
LOG_PREFIX="[parity-test]"
source "$1"
require_live_lease() { return 0; }
emulator_pid_is_owned() { return 0; }
emulator_rules_enforced() { return 0; }
stop_emulator_pid() { echo "stub stop $1"; }
_emu_ensure_function_deps() { :; }
# The start passed every refusal once it writes its config; stop there instead of launching firebase.
_emu_write_config() { echo REACHED_LAUNCH; return 1; }
REPO="$(cd "$2" && pwd -P)"
( _emu_init_scope "$REPO"
  rm -rf "$EMU_STATE_DIR" "$EMU_LOCK_DIR"
  if [ -n "$SUITE_OFFSET" ]; then
    mkdir -p "$EMU_STATE_DIR"
    printf '%s\\n' "$$" > "$EMU_PID_FILE"
    printf '%s\\n' "$SUITE_OFFSET" > "$EMU_STATE_DIR/offset"
    if [ "$SUITE_REPO" = self ]; then printf '%s\\n' "$REPO" > "$EMU_REPO_FILE"; else printf '/elsewhere\\n' > "$EMU_REPO_FILE"; fi
    _emu_config_identity "$REPO" > "$EMU_CONFIG_FILE"
    [ -z "$SUITE_READY" ] || echo 'All emulators ready' > "$EMU_LOG_FILE"
  fi
  printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR"
)
if (emulator_probe "$REPO") > "$3/probe.log" 2>&1; then echo PROBE=pass; else echo PROBE=refused; fi
if (start_or_reuse_emulators "$REPO") > "$3/start.log" 2>&1; then echo START=pass
elif grep -q REACHED_LAUNCH "$3/start.log"; then echo START=pass; else echo START=refused; fi
`, { mode: 0o755 });
  const env = {
    ...process.env,
    PATH: `${binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_EMULATOR_LEASE_DIR: root,
    PARENTODO_EMULATOR_PORT_OFFSET: offset,
    SUITE_OFFSET: suite ? String(suite.offset) : "",
    SUITE_REPO: suite ? suite.repo : "",
    SUITE_READY: suite && suite.ready ? "1" : "",
  };
  const result = spawnSync("bash", [harness, libSource, repo, root], { encoding: "utf8", env, timeout: 300000 });
  const stateDir = (result.stdout.match(/^STATE_DIR=(.*)$/m) || [])[1];
  if (stateDir) t.after(() => fs.rmSync(stateDir, { recursive: true, force: true }));
  if (stateDir) t.after(() => fs.rmSync(`${stateDir}.lock`, { recursive: true, force: true }));
  const read = (name) => (fs.existsSync(path.join(root, name)) ? fs.readFileSync(path.join(root, name), "utf8") : "");
  return {
    probe: (result.stdout.match(/^PROBE=(\w+)$/m) || [])[1],
    start: (result.stdout.match(/^START=(\w+)$/m) || [])[1],
    probeLog: read("probe.log"),
    startLog: read("start.log"),
    output: result.stdout + result.stderr,
  };
}

// phrase: text both refusals must print. null where the two messages already differ (verdict only).
const parityCases = [
  { name: "free ports and no suite", fixture: {}, verdict: "pass" },
  { name: "a stranger on an emulator port", fixture: { listener: 9109 }, verdict: "refused", phrase: /port 9109 PID 4242/ },
  { name: "this worktree's ready suite at the run's offset", fixture: { suite: { offset: 10, repo: "self", ready: true } }, verdict: "pass" },
  { name: "this worktree's partial suite at the run's offset", fixture: { suite: { offset: 10, repo: "self", ready: false } }, verdict: "pass" },
  { name: "a ready suite at another offset", fixture: { suite: { offset: 20, repo: "self", ready: true } }, verdict: "refused", phrase: /port offset 20, but this run needs offset 10\. Stop it with scripts\/local-dev\.sh --stop and retry/ },
  { name: "a partial suite at another offset", fixture: { suite: { offset: 20, repo: "self", ready: false } }, verdict: "refused", phrase: /port offset 20, but this run needs offset 10\. Stop it with scripts\/local-dev\.sh --stop and retry/ },
  { name: "a ready suite recorded for another worktree", fixture: { suite: { offset: 10, repo: "other", ready: true } }, verdict: "refused", phrase: /not owned by this worktree/ },
  { name: "a partial suite recorded for another worktree", fixture: { suite: { offset: 10, repo: "other", ready: false } }, verdict: "refused", phrase: null },
];

for (const { name, fixture, verdict, phrase } of parityCases) {
  test(`emulator probe and start_or_reuse_emulators agree: ${name}`, (t) => {
    const result = probeAndStart(t, fixture);
    const logs = `probe:\n${result.probeLog}\nstart:\n${result.startLog}\n${result.output}`;
    assert.equal(result.start, verdict, `the start disagrees with this table\n${logs}`);
    assert.equal(result.probe, result.start, `the probe drifted from the start\n${logs}`);
    if (phrase) {
      assert.match(result.probeLog, phrase, logs);
      assert.match(result.startLog, phrase, logs);
    }
  });
}
