const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const libSource = path.join(__dirname, "emulator-lib.sh");

// suite: null (no state), or { offset, repo: "self" | "other" } for a live suite recorded in the state dir.
// listener: a port the fake lsof reports as held by a stranger. lockAge: seconds a live holder has held the lock.
function probe(t, { suite = null, listener = null, lockAge = null, offset = "10" } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-probe-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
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
    printf '%s\\n' "$$" > "$EMU_LOCK_DIR/holder"
    touch -t "$(date -r $(( $(date +%s) - LOCK_AGE )) +%Y%m%d%H%M.%S)" "$EMU_LOCK_DIR"
  fi
  printf 'STATE_DIR=%s\\n' "$EMU_STATE_DIR"
)
if (emulator_probe "$REPO"); then echo RESULT=pass; else echo RESULT=refused; fi
printf 'SCOPE_READY=%s\\n' "$_EMU_SCOPE_READY"
`, { mode: 0o755 });
  const env = {
    ...process.env,
    PATH: `${binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_EMULATOR_PORT_OFFSET: offset,
    SUITE_OFFSET: suite ? String(suite.offset) : "",
    SUITE_REPO: suite ? suite.repo : "",
    LOCK_AGE: lockAge === null ? "" : String(lockAge),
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
  assert.match(result.output, /emulator lock .* held by live PID \d+ for \d+s/);
});
