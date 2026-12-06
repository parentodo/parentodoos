"use strict";

// Each runtime adapter turns its own input into the neutral event of scripts/agent/guard.js, so for every pinned bash
// command each adapter must answer exactly as guard.js answers that event: the same exit code and the same stderr.
// The playbook commit refusal is Claude Code hook state that pi and prime-agent do not have, so "git commit -m x" (the
// one pinned row it decides) is left out.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { runPrefix, commandOf } = require("./prime-agent");

const repo = path.join(__dirname, "..", "..");
const guard = path.join(__dirname, "guard.js");
const bashGuard = path.join(repo, ".claude", "hooks", "bash-guard.sh");
const piExtension = path.join(__dirname, "pi.js");
const primeAgent = path.join(__dirname, "prime-agent.sh");
const rows = JSON.parse(fs.readFileSync(path.join(__dirname, "fixtures", "bash-guard-verdicts.json"), "utf8"));
const commandRows = rows.filter((row) => row.command !== undefined && row.command !== "git commit -m x");
const env = { PATH: process.env.PATH, HOME: process.env.HOME, CLAUDE_PROJECT_DIR: repo };
const PREFIX = "[ ! -x " + primeAgent + " ] || " + primeAgent + " \"$BASH_EXECUTION_STRING\" || exit 2 # parentodo-guard";
// The script prime-agent 0.10.3 runs for bash(command): its completion fence around "<prefix>\n<command>".
const fenced = (command) => "exec 9>&0 8>&1 0</dev/null\nread -r _prime_agent_gate <&9 || exit 127\n{\n" + PREFIX + "\n" + command +
  "\n} 8>&- 9>&-\n__prime_status=$?\n\\set +x\n'/usr/bin/printf' '%s\\n' \"$__prime_status\" >&9\nexec 8>&- 9>&-\nwait\nexit \"$__prime_status\"\n";

function emptyDir(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "agent-adapters-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const verdict = (run) => ({ code: run.status, stderr: run.stderr });
const viaGuard = (command, cwd) => verdict(spawnSync(process.execPath, [guard], { input: JSON.stringify({ tool: "bash", command, cwd }), encoding: "utf8", env }));
const viaClaudeCode = (command, cwd) => verdict(spawnSync("bash", [bashGuard], {
  input: JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command }, cwd }), encoding: "utf8", env,
}));

async function viaPi(command, cwd) {
  const { judgeBash } = await import(piExtension);
  const result = judgeBash(command, cwd);
  if (result === undefined) return { code: 0, stderr: "" };
  assert.equal(result.block, true);
  return { code: 2, stderr: result.reason };
}

for (const row of commandRows) {
  test("every adapter answers as guard.js: " + JSON.stringify(row.command), async (t) => {
    const cwd = emptyDir(t);
    const expected = viaGuard(row.command, cwd);
    assert.deepEqual(viaClaudeCode(row.command, cwd), expected, "Claude Code");
    assert.deepEqual(await viaPi(row.command, cwd), expected, "pi");
    assert.deepEqual(runPrefix(fenced(row.command), cwd), expected, "prime-agent");
  });
}

// "false &&" keeps the push from running even if the prefix let it through.
test("the prime-agent prefix refuses in bash before the command runs, with the guard's reason", () => {
  const command = "false && git push origin HEAD\necho RAN";
  const run = spawnSync("bash", ["-c", fenced(command)], { cwd: repo, input: "go\n", encoding: "utf8", env });
  const expected = viaGuard(command, repo);
  assert.match(expected.stderr, /^RAW-GIT-PUSH: /);
  assert.deepEqual({ code: run.status, stderr: run.stderr, ran: run.stdout.includes("RAN") }, { code: 2, stderr: expected.stderr, ran: false });
});

test("the pi extension registers one tool_call handler that judges bash in this clone and nothing elsewhere", async (t) => {
  let name;
  let handler;
  const { default: register } = await import(piExtension);
  register({ on: (event, fn) => { name = event; handler = fn; } });
  assert.equal(name, "tool_call");
  const push = { toolName: "bash", toolCallId: "t1", input: { command: "false && git push origin HEAD" } };
  const refused = handler(push, { cwd: repo });
  assert.deepEqual({ block: refused.block, code: refused.reason.split(":")[0] }, { block: true, code: "RAW-GIT-PUSH" });
  assert.equal(handler(push, { cwd: emptyDir(t) }), undefined);
  assert.equal(handler({ toolName: "read", toolCallId: "t2", input: { path: "x" } }, { cwd: repo }), undefined);
});

test("the prime-agent prefix lets a command run outside this clone and when the guard allows it", (t) => {
  const outside = emptyDir(t);
  const run = spawnSync("bash", ["-c", fenced("git push origin HEAD 2>/dev/null; echo RAN")], { cwd: outside, input: "go\n", encoding: "utf8", env });
  assert.match(run.stdout, /RAN/);
  const allowed = spawnSync("bash", ["-c", fenced("echo RAN")], { cwd: repo, input: "go\n", encoding: "utf8", env });
  assert.deepEqual({ code: allowed.status, out: allowed.stdout.trim().split("\n")[0] }, { code: 0, out: "RAN" });
});

test("the prime-agent adapter finds the command with and without the completion fence, and refuses a script without the prefix", () => {
  assert.equal(commandOf(fenced("a\nb")), "a\nb");
  assert.equal(commandOf(PREFIX + "\nls -la"), "ls -la");
  assert.equal(commandOf("{\n" + PREFIX + "\ngit status\n}\n__prime_status=$?\nwait\n"), "git status");
  const run = runPrefix("ls", repo);
  assert.equal(run.code, 2);
  assert.match(run.stderr, /^BASH-GUARD: Bash safety check could not run: .*Fix: /);
});
