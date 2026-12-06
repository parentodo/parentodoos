"use strict";

// fixtures/bash-guard-verdicts.json holds what .claude/hooks/bash-guard.sh answered at d2c3a4972, before the rules
// moved behind scripts/agent/guard.js: the exit code and the exact stderr for each command and for each payload the
// Claude Code adapter must reject or pass through. A null stderr pins the exit code alone (that run printed a stack trace).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const repo = path.join(__dirname, "..", "..");
const guard = path.join(__dirname, "guard.js");
const bashGuard = path.join(repo, ".claude", "hooks", "bash-guard.sh");
const rows = JSON.parse(fs.readFileSync(path.join(__dirname, "fixtures", "bash-guard-verdicts.json"), "utf8"));
const commandRows = rows.filter((row) => row.command !== undefined);
const payloadRows = rows.filter((row) => row.payload !== undefined);
// What the playbook gate of bash-guard.sh says for a payload with no session_id: the commit refusal of every row.
const playbookVerdict = rows.find((row) => row.command === "git commit -m x").stderr.replace(/\n$/, "");
const env = { PATH: process.env.PATH, HOME: process.env.HOME, CLAUDE_PROJECT_DIR: repo };

function emptyDir(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "agent-guard-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}
const runGuard = (input) => spawnSync(process.execPath, [guard], { input, encoding: "utf8", env });
const runBashGuard = (input) => spawnSync("bash", [bashGuard], { input, encoding: "utf8", env });

test("the pin covers every rule the guard names", () => {
  const ids = new Set(commandRows.map((row) => (row.stderr.match(/^([A-Z][A-Z -]*[A-Z]):/) || [])[1]).filter(Boolean));
  for (const id of ["DEV-LOCK-TAMPER", "LEAD-BRANCH-MOVE", "RAW-GIT-PUSH", "LEAD-PUSH-ONLY", "DEPLOY-HUMAN-ONLY", "GIT-HOOK-SKIP",
    "RAW-XCODEBUILD", "DEPLOY-USE-WRAPPER", "DEPLOY-PROMPT-ANSWERED", "GIT-CONFIG-TRUST", "CONFIG-VALUES-PRINT", "PRELOAD-ENV",
    "SHELL-KEYWORD-ARGS", "UNREAD-COMMAND", "CHECK-PASS-FORGED", "POTETO PLAYBOOK GATE"]) {
    assert.ok(ids.has(id), id + " has no pinned row");
  }
  assert.ok(commandRows.some((row) => row.code === 0), "no allowed row");
});

for (const row of commandRows) {
  test("guard.js answers a neutral bash event as bash-guard.sh did: " + JSON.stringify(row.command), (t) => {
    const run = runGuard(JSON.stringify({ tool: "bash", command: row.command, cwd: emptyDir(t), commit_refusal: playbookVerdict }));
    assert.deepEqual({ code: run.status, stderr: run.stderr }, { code: row.code, stderr: row.stderr });
  });

  test("bash-guard.sh still answers the Claude Code payload as it did: " + JSON.stringify(row.command), (t) => {
    const run = runBashGuard(JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: row.command }, cwd: emptyDir(t) }));
    assert.deepEqual({ code: run.status, stderr: run.stderr }, { code: row.code, stderr: row.stderr });
  });
}

for (const row of payloadRows) {
  test("bash-guard.sh still answers the payload " + JSON.stringify(row.payload) + " as it did", () => {
    const run = runBashGuard(row.payload);
    assert.equal(run.status, row.code, run.stderr);
    if (row.stderr !== null) assert.equal(run.stderr, row.stderr);
  });
}

test("guard.js allows a tool other than bash and judges a bash event with no commit refusal as open", (t) => {
  assert.deepEqual(runGuard(JSON.stringify({ tool: "edit", file: "x.js" })).status, 0);
  const commit = runGuard(JSON.stringify({ tool: "bash", command: "git commit -m x", cwd: emptyDir(t) }));
  assert.equal(commit.status, 0, commit.stderr);
});

test("guard.js fails closed on an event it cannot read, and names the event contract in the fix", () => {
  for (const input of ["not json", "null", "[]", JSON.stringify({ tool: "bash" }), JSON.stringify({ tool: "bash", command: 1 }), JSON.stringify({ command: "ls" })]) {
    const run = runGuard(input);
    assert.equal(run.status, 2, input);
    assert.match(run.stderr, /^BASH-GUARD: Bash safety check could not run: .*Fix: .*scripts\/agent\/guard\.js/, input);
  }
});
