const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { evaluate, makeEvaluator, runHook } = require("./agent-command-policy");

const repo = path.join(__dirname, "..", "..");
const guard = path.join(repo, ".claude", "hooks", "bash-guard.sh");
const gate = path.join(repo, ".claude", "hooks", "poteto-playbook-gate.sh");
const policy = path.join(__dirname, "agent-command-policy.js");

const COMMITS = [
  "git commit -m x",
  "git -C wt commit",
  "git -c user.name=a commit -m x",
  "sh -c 'git commit'",
  "bash -lc \"git commit -m x\"",
  "eval git commit",
  "true && git commit",
  "echo \"$(git commit)\"",
  "npx -c 'git commit'",
];
const COMMIT_VERBS = [
  "git merge --no-ff dev/build -m m",
  "git merge --continue",
  "git revert HEAD --no-edit",
  "git cherry-pick abc",
  "git cherry-pick --continue",
  "git am x.patch",
  "git am --continue",
  "git rebase dev/build",
  "git rebase --continue",
  "git pull --no-rebase origin dev/build",
  "git commit-tree HEAD^{tree} -m x",
  "git stash create",
  "git stash store abc",
  "git reset --soft $(git stash create m)",
  "git -C wt merge dev/build",
  "sh -c 'git merge --continue'",
  "true && git cherry-pick abc",
];
const NOT_COMMITS = ["git status", "git log --grep commit", "git merge --abort", "git rebase --abort", "git cherry-pick --quit", "git am --abort", "git merge-base a b", "git log --merges", "ls"];

test("a commit refusal from the playbook gate refuses every form of git commit and nothing else", () => {
  const gated = makeEvaluator("X");
  for (const command of COMMITS) {
    assert.deepEqual(gated(command), { allowed: false, id: "PLAYBOOK-NOT-READ", message: "X" }, command);
  }
  for (const command of NOT_COMMITS) assert.equal(gated(command).allowed, true, command);
});

test("a commit refusal also refuses every other git verb that makes a commit", () => {
  const gated = makeEvaluator("X");
  for (const command of COMMIT_VERBS) {
    assert.deepEqual(gated(command), { allowed: false, id: "PLAYBOOK-NOT-READ", message: "X" }, command);
  }
  assert.equal(gated("git merge --no-verify x").id, "GIT-HOOK-SKIP");
  assert.equal(gated("git pull origin x && git push origin main").id, "DEPLOY-HUMAN-ONLY");
});

const TRIES_TO_HIDE_A_COMMIT = [
  "git commit -m --abort",
  "git commit --abort",
  "git commit-tree --quit HEAD",
  "git merge x -m --quit",
  "git rebase x --abort",
  "git subtree add --prefix=p origin main",
  "git replay --advance main a..b",
  "git fast-import",
  "git filter-branch --msg-filter cat",
  "git --attr-source HEAD commit -m x",
  "git $(echo commit) -m x",
  "git `echo commit` -m x",
  "git $VERB -m x",
  "git -c alias.ci=commit ci -m x",
  "git commit -h",
  "git commit --dry-run",
];
const MAKES_NO_COMMIT = [
  "git",
  "git --version",
  "git status",
  "git log --oneline -3",
  "git diff HEAD",
  "git show HEAD",
  "git rev-parse HEAD",
  "git merge-base a b",
  "git fetch origin",
  "git worktree list",
  "git branch --list",
  "git -C wt status",
  "git add -A",
  "git checkout -- x",
  "git merge --abort",
  "git rebase --quit",
  "git cherry-pick --abort",
  "git am --quit",
  "git revert --abort",
  "git stash",
  "git stash list",
  "git stash pop",
  "git stash push -m x",
  "git stash drop",
  ...["version", "cherry -v dev/build", "show-branch", "check-attr -a x", "check-ref-format refs/heads/x", "verify-commit HEAD", "verify-tag t", "format-patch -1", "fsck"].map((v) => "git " + v),
];

test("a commit refusal is deny by default and names the git verbs that make no commit", () => {
  const gated = makeEvaluator("X");
  for (const command of TRIES_TO_HIDE_A_COMMIT) {
    assert.deepEqual(gated(command), { allowed: false, id: "PLAYBOOK-NOT-READ", message: "X" }, command);
  }
  for (const command of MAKES_NO_COMMIT) assert.equal(gated(command).allowed, true, command);
});

test("without a commit refusal every commit form is allowed, as the exported evaluate always did", () => {
  const open = makeEvaluator(null);
  for (const command of [...COMMITS, ...COMMIT_VERBS, ...NOT_COMMITS, ...TRIES_TO_HIDE_A_COMMIT, ...MAKES_NO_COMMIT]) {
    assert.equal(open(command).allowed, true, command);
    assert.equal(evaluate(command).allowed, true, command);
  }
  assert.equal(runHook(JSON.stringify({ tool_name: "Bash", tool_input: { command: "git commit -m x" } })).code, 0);
});

test("the older refusals still win over the commit refusal", () => {
  const gated = makeEvaluator("X");
  assert.equal(gated("git commit -m x && git push origin main").id, "DEPLOY-HUMAN-ONLY");
  assert.equal(gated("git push origin main && git commit -m x").id, "DEPLOY-HUMAN-ONLY");
  assert.equal(gated("git commit -n -m x").id, "GIT-HOOK-SKIP");
  assert.equal(gated("git commit --no-verify -m x").id, "GIT-HOOK-SKIP");
  assert.equal(gated("git commit -m x; xcodebuild build").id, "RAW-XCODEBUILD");
});

function tempHome(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "playbook-commit-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  return home;
}
const bash = (command, session = "s1") => JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", session_id: session, cwd: repo, tool_input: { command } });

test("the real bash-guard.sh refuses git commit for an agent that loaded poteto-mode and read no playbook", (t) => {
  const env = { PATH: process.env.PATH, HOME: tempHome(t), CLAUDE_PROJECT_DIR: repo };
  const tellGate = (payload) => spawnSync("/bin/bash", [gate], { input: JSON.stringify({ session_id: "s1", cwd: repo, ...payload }), encoding: "utf8", env });
  const run = (command, session) => spawnSync("/bin/bash", [guard], { input: bash(command, session), encoding: "utf8", env });
  assert.equal(run("git commit -m x").status, 0, "not loaded: allowed");
  assert.equal(tellGate({ hook_event_name: "PostToolUse", tool_name: "Skill", tool_input: { skill: "pstack:poteto-mode" } }).status, 0);

  const refused = run("git -C /some/worktree commit -m x");
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this git command, which can make a commit\./);
  assert.match(refused.stderr, /parentodo-lane\.md/);
  assert.match(refused.stderr, /Then retry the commit unchanged\.\n$/);
  assert.equal(run("ls").status, 0);
  assert.equal(run("git status").status, 0);
  const push = run("git commit -m x && git push origin main");
  assert.equal(push.status, 2);
  assert.match(push.stderr, /^DEPLOY-HUMAN-ONLY/);

  for (const file of ["/plugins/cache/m/pstack/1.2.3/skills/poteto-mode/playbooks/bug-fix.md", path.join(repo, ".agents", "playbooks", "parentodo-lane.md")]) {
    assert.equal(tellGate({ hook_event_name: "PostToolUse", tool_name: "Read", tool_input: { file_path: file } }).status, 0);
  }
  const allowed = run("git commit -m x");
  assert.equal(allowed.status, 0, allowed.stderr);
});

test("a playbook gate that cannot run blocks git commit and no other command", (t) => {
  const env = { PATH: process.env.PATH, HOME: tempHome(t), CLAUDE_PROJECT_DIR: repo };
  const run = (command) => spawnSync("/bin/bash", [guard], { input: bash(command, ""), encoding: "utf8", env });
  const blocked = run("git commit -m x");
  assert.equal(blocked.status, 2, blocked.stderr);
  assert.match(blocked.stderr, /^POTETO PLAYBOOK GATE: .*could not run/);
  assert.equal(run("git status").status, 0);
});

test("the policy CLI refuses to judge without a playbook verdict from bash-guard.sh", () => {
  const cli = (args, command) => spawnSync(process.execPath, [policy, ...args], { input: bash(command), encoding: "utf8" });
  for (const args of [[], ["--commit-refusal"]]) {
    const result = cli(args, "ls");
    assert.equal(result.status, 2, args.join(" "));
    assert.match(result.stderr, /^BASH-GUARD: Bash safety check could not run: bash-guard\.sh passed no playbook verdict.*Fix: /);
  }
  assert.equal(cli(["--commit-refusal", ""], "git commit -m x").status, 0);
  const refused = cli(["--commit-refusal", "line one\nline two"], "git commit -m x");
  assert.equal(refused.status, 2);
  assert.equal(refused.stderr, "line one\nline two\n");
  assert.equal(cli(["--commit-refusal", "X"], "ls").status, 0);
});

test("git commit is blocked when node is not on PATH", (t) => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "playbook-commit-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  for (const tool of ["cat", "tr", "mkdir", "rm", "mv", "mktemp", "dirname", "sort", "tail", "jq"]) {
    const found = spawnSync("/usr/bin/which", [tool], { encoding: "utf8" }).stdout.trim();
    if (found) fs.symlinkSync(found, path.join(bin, tool));
  }
  const result = spawnSync("/bin/bash", [guard], { input: bash("git commit -m x"), encoding: "utf8", env: { PATH: bin, HOME: tempHome(t), CLAUDE_PROJECT_DIR: repo } });
  assert.equal(result.status, 2);
  assert.match(result.stderr, /could not run: node is not installed/);
});
