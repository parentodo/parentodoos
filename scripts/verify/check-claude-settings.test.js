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
  assert.match(violations, /SessionStart startup\|resume no longer runs scripts\/install-git-hooks\.sh at \.claude\/settings\.json:\d+\. Fix: add .*install-git-hooks\.sh --ensure \|\| exit 2"\}\]\} under hooks\.SessionStart\.$/m);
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

// Synthetic edits of today's settings.json (no past commit set these): each switches every guard off (review r2 finding 3).
function todayWith(change, prepare = () => {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "claude-settings-"));
  fs.cpSync(path.join(repo, ".claude"), path.join(root, ".claude"), { recursive: true });
  fs.cpSync(path.join(repo, ".agents", "playbooks"), path.join(root, ".agents", "playbooks"), { recursive: true });
  fs.cpSync(path.join(repo, "scripts", "install-git-hooks.sh"), path.join(root, "scripts", "install-git-hooks.sh"));
  prepare(root);
  const settings = JSON.parse(fs.readFileSync(path.join(repo, ".claude", "settings.json"), "utf8"));
  change(settings);
  fs.writeFileSync(path.join(root, ".claude", "settings.json"), JSON.stringify(settings, null, 2) + "\n");
  return check(root);
}

test("refuses disableAllHooks, bypassPermissions and a removed git-hook install, each with a fix line", () => {
  assert.deepEqual(todayWith(() => {}), [], "the copy of today's settings passes");
  const off = todayWith((s) => { s.disableAllHooks = true; });
  assert.equal(off.length, 1, off.join("\n"));
  assert.match(off[0], /^CLAUDE-SETTINGS: disableAllHooks turns off every hook .* at \.claude\/settings\.json:\d+\. Fix: delete the "disableAllHooks" line\.$/);
  const bypass = todayWith((s) => { s.permissions.defaultMode = "bypassPermissions"; });
  assert.equal(bypass.length, 1, bypass.join("\n"));
  assert.match(bypass[0], /^CLAUDE-SETTINGS: permissions\.defaultMode bypassPermissions .* at \.claude\/settings\.json:\d+\. Fix: delete the "defaultMode" line/);
  assert.deepEqual(todayWith((s) => { s.permissions.defaultMode = "acceptEdits"; }), []);
  const noInstall = todayWith((s) => { s.hooks.SessionStart = s.hooks.SessionStart.filter((g) => g.matcher !== "startup|resume"); });
  assert.equal(noInstall.length, 1, noInstall.join("\n"));
  assert.match(noInstall[0], /^CLAUDE-SETTINGS: SessionStart startup\|resume no longer runs scripts\/install-git-hooks\.sh at .* Fix: add .*install-git-hooks\.sh --ensure \|\| exit 2/);
});

test("refuses a playbook gate that lost one of its four hook rows, each with exactly one finding", () => {
  const playbookGate = ".claude/hooks/poteto-playbook-gate.sh";
  for (const [event, matcher] of [["PostToolUse", "Skill"], ["PostToolUse", "Read"], ["PreToolUse", "Write|Edit|MultiEdit|NotebookEdit"], ["SessionStart", "compact"]]) {
    const unwired = todayWith((s) => {
      for (const group of s.hooks[event]) {
        if (group.matcher === matcher) group.hooks = group.hooks.filter((h) => !h.command.includes(playbookGate));
      }
      s.hooks[event] = s.hooks[event].filter((group) => group.hooks.length);
    });
    assert.equal(unwired.length, 1, event + " " + matcher + "\n" + unwired.join("\n"));
    assert.ok(unwired[0].startsWith("CLAUDE-SETTINGS: " + event + " " + matcher + " no longer runs " + playbookGate + " at .claude/settings.json:"), unwired[0]);
    assert.match(unwired[0], /\. Fix: add .+\.$/);
  }
});

test("refuses a playbook gate that no longer guards the Agent call, with exactly one finding", () => {
  const unwired = todayWith((s) => { s.hooks.PreToolUse = s.hooks.PreToolUse.filter((group) => group.matcher !== "Agent|Task|SendMessage"); });
  assert.equal(unwired.length, 1, unwired.join("\n"));
  assert.ok(unwired[0].startsWith("CLAUDE-SETTINGS: PreToolUse Agent|Task|SendMessage no longer runs .claude/hooks/poteto-playbook-gate.sh at .claude/settings.json:"), unwired[0]);
});

test("refuses a playbook gate that demands a read of a project playbook the tree does not have", () => {
  const gone = todayWith(() => {}, (root) => fs.rmSync(path.join(root, ".agents", "playbooks", "parentodo-lane.md")));
  assert.equal(gone.length, 1, gone.join("\n"));
  assert.match(gone[0], /^CLAUDE-SETTINGS: the playbook gate demands a read of \.agents\/playbooks\/parentodo-lane\.md, which does not exist, so every agent that loaded poteto-mode is locked out at \.claude\/hooks\/poteto-playbook-gate\.sh:\d+\. Fix: .+\.$/);
});
