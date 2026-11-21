const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const repo = path.join(__dirname, "..", "..");
const gate = path.join(repo, ".claude", "hooks", "axiom-routing-gate.sh");

function runGate(payload, env = {}) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "axiom-gate-"));
  return spawnSync("/bin/bash", [gate], {
    input: typeof payload === "string" ? payload : JSON.stringify(payload),
    encoding: "utf8",
    env: { PATH: process.env.PATH, HOME: home, CLAUDE_PROJECT_DIR: repo, ...env },
  });
}

const swiftEdit = {
  hook_event_name: "PreToolUse",
  tool_name: "Edit",
  session_id: "s1",
  cwd: repo,
  tool_input: { file_path: path.join(repo, "parentodo-ios/Parentodo/Sources/App/X.swift") },
};

test("the off switch from 4151e0b4 (PARENTODO_AXIOM_GATE=off) no longer opens the gate", () => {
  const result = runGate(swiftEdit, { PARENTODO_AXIOM_GATE: "off" });
  assert.equal(result.status, 2, result.stderr);
  assert.doesNotMatch(result.stderr, /PARENTODO_AXIOM_GATE|=off/);
  assert.match(result.stderr, /axiom-swift\/SKILL\.md/);
});

test("fails closed when jq is missing (the 4151e0b4 gate exited 0 here)", () => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "axiom-gate-bin-"));
  for (const tool of ["cat", "grep", "ls", "sed", "head", "paste", "tr", "mkdir"]) {
    const found = spawnSync("/usr/bin/which", [tool], { encoding: "utf8" }).stdout.trim();
    if (found) fs.symlinkSync(found, path.join(bin, tool));
  }
  const result = runGate(swiftEdit, { PATH: bin });
  assert.equal(result.status, 2);
  assert.match(result.stderr, /could not run: jq is not installed.*Fix: install it/);
});

test("fails closed on a payload it cannot read", () => {
  const result = runGate("not json");
  assert.equal(result.status, 2);
  assert.match(result.stderr, /could not run/);
});

test("lets the edit through after an axiom skill was read in the same session", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "axiom-gate-"));
  const env = { PATH: process.env.PATH, HOME: home, CLAUDE_PROJECT_DIR: repo };
  const read = spawnSync("/bin/bash", [gate], {
    input: JSON.stringify({ hook_event_name: "PostToolUse", tool_name: "Read", session_id: "s1", cwd: repo, tool_input: { file_path: path.join(repo, ".agents/skills/axiom-swift/SKILL.md") } }),
    encoding: "utf8",
    env,
  });
  assert.equal(read.status, 0, read.stderr);
  const edit = spawnSync("/bin/bash", [gate], { input: JSON.stringify(swiftEdit), encoding: "utf8", env });
  assert.equal(edit.status, 0, edit.stderr);
});

test("counts a read through the tracked .claude/skills link as routing evidence", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "axiom-gate-"));
  const env = { PATH: process.env.PATH, HOME: home, CLAUDE_PROJECT_DIR: repo };
  const read = spawnSync("/bin/bash", [gate], {
    input: JSON.stringify({ hook_event_name: "PostToolUse", tool_name: "Read", session_id: "s2", cwd: repo, tool_input: { file_path: path.join(repo, ".claude/skills/axiom-swiftui/SKILL.md") } }),
    encoding: "utf8",
    env,
  });
  assert.equal(read.status, 0, read.stderr);
  const edit = spawnSync("/bin/bash", [gate], { input: JSON.stringify({ ...swiftEdit, session_id: "s2" }), encoding: "utf8", env });
  assert.equal(edit.status, 0, edit.stderr);
});

test("does not gate non-Swift files", () => {
  const result = runGate({ ...swiftEdit, tool_input: { file_path: path.join(repo, "docs/x.md") } });
  assert.equal(result.status, 0, result.stderr);
});
