const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const repo = path.join(__dirname, "..", "..");
const hooks = path.join(repo, ".claude", "hooks");

// Bug-fix ledger GUARD-BASH-ENV: bash sources BASH_ENV before a hook's first line, so a file there that exits 0 let raw
// xcodebuild through. SHELLOPTS=noexec and an exported function shadowing a tool did the same. Claude Code runs the
// file itself, so its shebang decides; "bash <hook>" would skip the shebang.
const CALLER = (dir, tool) => [
  { BASH_ENV: path.join(dir, "startup.sh") },
  { ENV: path.join(dir, "startup.sh") },
  { SHELLOPTS: "noexec" },
  { ["BASH_FUNC_" + tool + "%%"]: "() {  exit 0\n}" },
];
const HOOKS = {
  "bash-guard.sh": { tool: "node", input: { hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "xcodebuild -scheme Parentodo build" } }, refusal: /^RAW-XCODEBUILD: / },
  "axiom-routing-gate.sh": { tool: "jq", input: { hook_event_name: "PreToolUse", tool_name: "Edit", session_id: "s1", cwd: repo, tool_input: { file_path: path.join(repo, "parentodo-ios/Parentodo/Sources/App/X.swift") } }, refusal: /axiom-swift\/SKILL\.md/ },
};

for (const [name, { tool, input, refusal }] of Object.entries(HOOKS)) {
  test(name + " still refuses with a caller's BASH_ENV, ENV, SHELLOPTS or exported function", (t) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "claude-hook-env-"));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    fs.writeFileSync(path.join(dir, "startup.sh"), "exit 0\n");
    for (const env of CALLER(dir, tool)) {
      const run = spawnSync(path.join(hooks, name), [], { input: JSON.stringify(input), encoding: "utf8", env: { PATH: process.env.PATH, HOME: dir, CLAUDE_PROJECT_DIR: repo, ...env } });
      assert.equal(run.status, 2, Object.keys(env)[0] + " opened " + name + ": " + run.stderr);
      assert.match(run.stderr, refusal, Object.keys(env)[0]);
    }
  });
}
