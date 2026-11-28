"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { walk, format, LIST } = require("./hook-loads");

const repo = path.resolve(__dirname, "../../..");

// Review r1 of session-home: the compared set must come from what the hooks load, and stay in step with it.
test("the committed list is the hook-load graph the walk computes, and the walk reads every load site", () => {
  const { paths, problems, stale } = walk(repo);
  assert.deepEqual(problems, []);
  assert.deepEqual(stale, [], "every reviewed exception still matches a load site");
  const tracked = new Set(spawnSync("git", ["ls-files", "-z"], { cwd: repo, encoding: "utf8" }).stdout.split("\0"));
  assert.deepEqual(paths.filter((rel) => !rel.endsWith("/") && !tracked.has(rel) && rel !== LIST), [], "every listed file is tracked, so the list is the same on every machine");
  assert.equal(fs.readFileSync(path.join(repo, LIST), "utf8"), format(paths), LIST + " is stale. Fix: node scripts/verify/lib/hook-loads.js --write && git add " + LIST);
});

test("the walk reaches the modules the hook bodies load", () => {
  const { paths } = walk(repo);
  const covered = (rel) => paths.includes(rel) || paths.some((entry) => entry.endsWith("/") && rel.startsWith(entry));
  for (const rel of [".claude/settings.json", ".claude/hooks/bash-guard.sh", "scripts/build/git-hooks/pre-commit", "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh",
    "scripts/verify/check-session-home.sh", LIST, "scripts/verify/agent-command-policy.js", "scripts/verify/agent-command-rules.js", "scripts/verify/agent-command-shell.js",
    "scripts/verify/run-checks.sh", "scripts/verify/merge-gate.js", "scripts/verify/check-stamps.js", "scripts/verify/diff-risk.js", "scripts/verify/lib/changed-paths.js",
    "scripts/verify/nightly-status.sh", "scripts/verify/checks.d/72-claude-settings.sh", "scripts/verify/check-claude-settings.js", "scripts/review/review-receipt.sh",
    "scripts/review/lib/self-eligible.sh", "scripts/review/check-review-receipts.sh"]) {
    assert.ok(covered(rel), "the walk no longer reaches " + rel);
  }
  assert.ok(paths.includes("scripts/verify/checks.d/"), "checks.d is a folder node: run-checks.sh runs every file in it");
  assert.ok(!paths.some((rel) => rel.endsWith(".test.js")), "no hook runs a test file");
});

function fixture(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "hook-loads-"));
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), text);
  }
  return root;
}
const hookSettings = JSON.stringify({ hooks: { PreToolUse: [{ matcher: "Bash", hooks: [{ type: "command", command: '"$CLAUDE_PROJECT_DIR"/.claude/hooks/a.sh' }] }] } });

test("follows source, runs, requires, spawns, data paths and a looped folder, and fails closed on a path it cannot read", () => {
  const root = fixture({
    ".claude/settings.json": hookSettings,
    ".claude/hooks/a.sh": '#!/bin/bash\nhere="$(cd "$(dirname "$0")" && pwd)"\nsource "$here/lib.sh"\nnode "$here/../../tools/b.js"\nfor c in "$here"/../../checks/*; do "$c"; done\n"$unknown/x.sh"\n',
    ".claude/hooks/lib.sh": "x=1\n",
    "tools/b.js": 'const c = require("./c");\nconst fs = require("fs");\nrequire(name);\nspawnSync("bash", [path.join(__dirname, "d.sh")]);\nconst data = "scripts/base.json";\n',
    "tools/c.js": "module.exports = 1;\n",
    "tools/d.sh": "#!/bin/bash\n",
    "checks/10-one.sh": "#!/bin/bash\n",
    "scripts/base.json": "{}\n",
    "tools/unused.js": "\n",
  });
  const { paths, problems } = walk(root);
  for (const rel of [".claude/hooks/", "tools/b.js", "tools/c.js", "tools/d.sh", "checks/", "scripts/base.json"]) assert.ok(paths.includes(rel), rel + " in " + paths.join(" "));
  assert.ok(!paths.includes("tools/unused.js"));
  assert.ok(problems.some((p) => p.includes(".claude/hooks/a.sh") && p.includes("$unknown/x.sh")), problems.join("\n"));
  assert.ok(problems.some((p) => p.includes("tools/b.js") && p.includes("require(name)")), problems.join("\n"));
  assert.ok(problems.some((p) => p.includes("$c")), "a loop item run as a command is a site the walk cannot read: " + problems.join("\n"));
});

test("reads case patterns, tests, arrays and redirections as words, not as scripts", () => {
  const root = fixture({
    ".claude/settings.json": hookSettings,
    ".claude/hooks/a.sh": '#!/bin/bash\ncase "$x" in\n  refs/heads/main|prod/build) : ;;\nesac\n[[ -n "$y" && "$z" == a ]] || true\nfiles+=("$f")\necho hi > "$out/log" 2>/dev/null\nn=$(( $(date +%s) - 1 ))\n',
  });
  assert.deepEqual(walk(root).problems, []);
});

test("a flag after the script and an array word as a command still count as load sites", () => {
  const root = fixture({
    ".claude/settings.json": hookSettings,
    ".claude/hooks/a.sh": '#!/bin/bash\nnode tools/b.js -e x\nbash tools/c.sh run -s\n"${tool[@]}" --version\n',
    "tools/b.js": "\n",
    "tools/c.sh": "#!/bin/bash\n",
  });
  const { paths, problems } = walk(root);
  assert.ok(paths.includes("tools/b.js"), paths.join(" "));
  assert.ok(paths.includes("tools/c.sh"), paths.join(" "));
  assert.ok(problems.some((p) => p.includes("${tool[@]}")), problems.join("\n"));
});
