const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "dispatch-lane.sh");
const pathsPath = path.join(__dirname, "build", "build-paths.sh");
const AGENT = "pi";

const fakeOrca = `#!/bin/bash
set -u
state="\${FAKE_ORCA_STATE:?}"
printf '%s %s\\n' "$1" "$2" >>"$state/log"
command="$1 $2"
shift 2
case "$command" in
  "terminal create")
    worktree=""
    while [ $# -gt 0 ]; do
      case "$1" in --worktree) worktree="$2"; shift 2 ;; *) shift ;; esac
    done
    printf '%s\\n' "$worktree" >"$state/worktree"
    printf '{"ok":true,"result":{"terminal":{"handle":"term_fake_1"}}}\\n'
    ;;
  "terminal show")
    if [ -f "$state/agent" ]; then
      printf '{"ok":true,"result":{"terminal":{"handle":"term_fake_1","agentIdentity":"pi"}}}\\n'
    else
      printf '{"ok":true,"result":{"terminal":{"handle":"term_fake_1"}}}\\n'
    fi
    ;;
  "terminal send")
    text=""
    while [ $# -gt 0 ]; do
      case "$1" in --text) text="$2"; shift 2 ;; *) shift ;; esac
    done
    printf 'send %s\\n' "$(printf '%s' "$text" | tr '\\n' ' ')" >>"$state/sends"
    if [ "\${FAKE_FAIL_SEND:-}" = "agent" ] && [ "$text" = "$FAKE_AGENT_CMD" ]; then
      printf '{"ok":false,"error":"send failed"}\\n'
      exit 3
    fi
    if [ "\${FAKE_FAIL_SEND:-}" = "spec" ] && [ "$text" != "$FAKE_AGENT_CMD" ]; then
      printf '{"ok":false,"error":"send failed"}\\n'
      exit 3
    fi
    if [ "$text" = "$FAKE_AGENT_CMD" ] && [ "$FAKE_MODE" = "late" ]; then
      touch "$state/agent"
    fi
    printf '{"ok":true}\\n'
    ;;
  "terminal read")
    printf 'fake-shell$ last line of the pane\\n'
    ;;
  *)
    printf '{"ok":true}\\n'
    ;;
esac
`;

function git(cwd, ...args) {
  return execFileSync("git", args, { cwd, encoding: "utf8" }).trim();
}

function setup(t, mode) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "dispatch-lane-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const state = path.join(root, "state");
  fs.mkdirSync(repo);
  fs.mkdirSync(state);
  git(repo, "init", "-q", "-b", "dev/build");
  git(repo, "config", "user.email", "test@example.com");
  git(repo, "config", "user.name", "Test");
  fs.writeFileSync(path.join(repo, ".keep"), "seed\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "seed");
  fs.mkdirSync(path.join(repo, "scripts"));
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  fs.copyFileSync(scriptPath, path.join(repo, "scripts", "dispatch-lane.sh"));
  fs.copyFileSync(pathsPath, path.join(repo, "scripts", "build", "build-paths.sh"));
  const orca = path.join(root, "orca");
  fs.writeFileSync(orca, fakeOrca);
  fs.chmodSync(orca, 0o755);
  if (mode === "agent") fs.writeFileSync(path.join(state, "agent"), "");
  const spec = path.join(root, "spec.md");
  fs.writeFileSync(spec, "# TASK\n\nMake the lane prove its agent started.\n");
  return {
    root,
    repo,
    state,
    orca,
    spec,
    worktrees: path.join(root, "Worktrees"),
    marker: path.join(root, "Worktrees", "alpha", ".omo", "lanes", "alpha.ready"),
  };
}

function run(fixture, args, mode = "never", extraEnv = {}) {
  return spawnSync("bash", [path.join(fixture.repo, "scripts", "dispatch-lane.sh"), ...args], {
    cwd: fixture.repo,
    encoding: "utf8",
    env: {
      ...process.env,
      PARENTODO_BUILD_VOLUME_ROOT: fixture.root,
      PARENTODO_LANE_AGENT: AGENT,
      PARENTODO_LANE_VERIFY_ATTEMPTS: "1",
      PARENTODO_LANE_VERIFY_DELAY: "0",
      ORCA_BIN: fixture.orca,
      FAKE_ORCA_STATE: fixture.state,
      FAKE_AGENT_CMD: AGENT,
      FAKE_MODE: mode,
      ...extraEnv,
    },
  });
}

function sends(fixture) {
  const file = path.join(fixture.state, "sends");
  return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n") : [];
}

test("an agent pane dispatches the spec once and writes the ready marker", (t) => {
  const fixture = setup(t, "agent");
  const result = run(fixture, ["alpha", "--spec", fixture.spec], "agent");
  assert.equal(result.status, 0, result.stderr);

  const marker = fs.readFileSync(fixture.marker, "utf8");
  assert.match(marker, /^handle=term_fake_1$/m);
  assert.match(marker, new RegExp(`^start_sha=${git(fixture.repo, "rev-parse", "dev/build")}$`, "m"));
  assert.match(marker, /^started_at=\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/m);

  assert.equal(fs.readFileSync(path.join(fixture.state, "worktree"), "utf8").trim(), `path:${path.join(fixture.worktrees, "alpha")}`);
  assert.equal(git(fixture.repo, "worktree", "list", "--porcelain").includes(path.join(fixture.worktrees, "alpha")), true);
  assert.equal(git(fixture.worktrees + "/alpha", "rev-parse", "--abbrev-ref", "HEAD"), "alpha");
  assert.equal(git(fixture.worktrees + "/alpha", "rev-parse", "HEAD"), git(fixture.repo, "rev-parse", "dev/build"));

  const sent = sends(fixture);
  assert.equal(sent.length, 1, `expected the spec once, got ${JSON.stringify(sent)}`);
  assert.match(sent[0], /^send # TASK/);
});

test("a shell pane is started once, the spec re-sent once, then the marker is written", (t) => {
  const fixture = setup(t, "late");
  const result = run(fixture, ["alpha", "--spec", fixture.spec], "late");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.existsSync(fixture.marker), true, "marker missing after the agent finally started");

  const sent = sends(fixture);
  assert.deepEqual(sent.filter((line) => line === `send ${AGENT}`), [`send ${AGENT}`]);
  assert.equal(sent.filter((line) => line.startsWith("send # TASK")).length, 2);
});

test("a pane that never reaches an agent is refused with its last lines and no marker", (t) => {
  const fixture = setup(t, "never");
  const result = run(fixture, ["alpha", "--spec", fixture.spec], "never");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /never reached an agent prompt/);
  assert.match(result.stderr, /last line of the pane/);
  assert.equal(fs.existsSync(fixture.marker), false);

  const sent = sends(fixture);
  assert.equal(sent.filter((line) => line.startsWith("send # TASK")).length, 2);
  assert.equal(sent.filter((line) => line === `send ${AGENT}`).length, 1);
});

test("a send failure is refused with the pane last lines and no marker", (t) => {
  const fixture = setup(t, "never");
  const result = run(fixture, ["alpha", "--spec", fixture.spec], "never", { FAKE_FAIL_SEND: "agent" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /could not start pi in pane term_fake_1/);
  assert.match(result.stderr, /last line of the pane/);
  assert.equal(fs.existsSync(fixture.marker), false);
});

test("an existing lane worktree is refused before any terminal opens", (t) => {
  const fixture = setup(t, "agent");
  fs.mkdirSync(path.join(fixture.worktrees, "alpha"), { recursive: true });
  const result = run(fixture, ["alpha", "--spec", fixture.spec], "agent");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /worktree already exists/);
  assert.equal(fs.existsSync(path.join(fixture.state, "log")), false);
});

test("a missing spec file is a usage error", (t) => {
  const fixture = setup(t, "agent");
  const result = run(fixture, ["alpha", "--spec", path.join(fixture.root, "absent.md")], "agent");
  assert.equal(result.status, 2);
  assert.match(result.stderr, /spec file not found/);
  assert.equal(fs.existsSync(fixture.marker), false);
});
