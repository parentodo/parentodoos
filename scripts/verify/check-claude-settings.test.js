const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check } = require("./check-claude-settings");

const repo = path.join(__dirname, "..", "..");
const fixtures = path.join(__dirname, "fixtures", "agentguard");

// settings.json as of 531a63e8: its allow list came from f3080ca7 and 9f469d2f (Enjay, 2026-05-27/28),
// and the axiom gate with its PARENTODO_AXIOM_GATE=off switch came from 4151e0b4.
function pastTree() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "claude-settings-"));
  fs.mkdirSync(path.join(root, ".claude", "hooks"), { recursive: true });
  fs.copyFileSync(path.join(fixtures, "settings-531a63e8.json.fixture"), path.join(root, ".claude", "settings.json"));
  const gate = path.join(root, ".claude", "hooks", "axiom-routing-gate.sh");
  fs.copyFileSync(path.join(fixtures, "axiom-routing-gate-4151e0b4.sh.fixture"), gate);
  fs.chmodSync(gate, 0o755);
  return root;
}

test("fails on the committed allow list and off switch of 531a63e8", () => {
  const violations = check(pastTree()).join("\n");
  assert.match(violations, /"Bash\(python3 -c ' \*\)" pre-approves inline interpreter code, which can run anything at \.claude\/settings\.json:\d+\. Fix: delete that line/);
  assert.match(violations, /"Bash\(gh pr \*\)" pre-approves gh commands/);
  assert.match(violations, /"Bash\(git commit -m ' \*\)" pre-approves a git write/);
  assert.match(violations, /wt-phase10b-day2 build\)" pre-approves raw xcodebuild/);
  assert.match(violations, /\/Users\/enjay\/.*one person's home folder/);
  assert.match(violations, /additionalDirectories names "\/Users\/enjay\/\.claude"/);
  assert.match(violations, /PreToolUse Bash no longer runs \.claude\/hooks\/bash-guard\.sh/);
  assert.match(violations, /\.claude\/hooks\/axiom-routing-gate\.sh:\d+\. Fix: delete the switch/);
  for (const line of violations.split("\n")) assert.match(line, /^CLAUDE-SETTINGS: .+ at \S+:\d+\. Fix: .+\.$/);
});

test("fails when a wired hook script is missing or not executable", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "claude-settings-"));
  fs.mkdirSync(path.join(root, ".claude", "hooks"), { recursive: true });
  fs.copyFileSync(path.join(repo, ".claude", "settings.json"), path.join(root, ".claude", "settings.json"));
  fs.writeFileSync(path.join(root, ".claude", "hooks", "axiom-routing-gate.sh"), "#!/bin/bash\nexit 2\n", { mode: 0o644 });
  const violations = check(root).join("\n");
  assert.match(violations, /runs \.claude\/hooks\/bash-guard\.sh, which does not exist/);
  assert.match(violations, /axiom-routing-gate\.sh:1\. Fix: chmod \+x/);
});

test("fails on invalid JSON, which made Claude Code load no hooks before 4151e0b4", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "claude-settings-"));
  fs.mkdirSync(path.join(root, ".claude"));
  fs.writeFileSync(path.join(root, ".claude", "settings.json"), '{"permissions": {"allow": ["Bash(bun ds *)" "x"]}}');
  assert.match(check(root).join("\n"), /not valid JSON/);
});

test("passes on today's tree", () => {
  assert.deepEqual(check(repo), []);
});
