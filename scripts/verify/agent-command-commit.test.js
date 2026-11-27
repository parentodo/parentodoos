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
  "hc --json exec -- git commit -m x",
  "hc --on opti exec -- git commit -m x",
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
  "git verify-tag t",
  "git verify-commit HEAD",
  "git format-patch -1 --output=README.md",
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
  ...["version", "cherry -v dev/build", "show-branch", "check-attr -a x", "check-ref-format refs/heads/x", "fsck"].map((v) => "git " + v),
];

test("a commit refusal is deny by default and names the git verbs that make no commit", () => {
  const gated = makeEvaluator("X");
  for (const command of TRIES_TO_HIDE_A_COMMIT) {
    assert.deepEqual(gated(command), { allowed: false, id: "PLAYBOOK-NOT-READ", message: "X" }, command);
  }
  for (const command of MAKES_NO_COMMIT) assert.equal(gated(command).allowed, true, command);
});

const LAUNCHES = [
  "claude -p 'edit docs/x.md, then git commit -am x'",
  "claude",
  "codex exec 'edit and commit'",
  "codex",
  "/usr/local/bin/claude -p x",
  "env claude -p x",
  "timeout 5 claude -p x",
  "FOO=1 claude -p x",
  "sh -c 'claude -p x'",
  "bash -lc \"codex exec x\"",
  "true && claude -p x",
  "echo \"$(claude -p x)\"",
  "ssh opti claude -p x",
  "hc run --on opti --name opti-x -- claude -p 'edit and commit'",
  "hc run --name x -- ./lane.sh",
  "hc run",
  "env hc run -- true",
  "hc spawn --on imac --name imac-x claude",
  "hc --json spawn x",
  "hc --json run --bg claude",
  "hc --on imac --json run --bg claude",
  "hc --json exec -- claude -p x",
  "hc send opti-x 'go'",
  "hc --json send opti-x go",
  "hc keys opti-x Enter",
  "npx @anthropic-ai/claude-code -p x",
  "npx -y @anthropic-ai/claude-code@latest -p x",
  "bunx @anthropic-ai/claude-code -p x",
  "pnpm dlx @anthropic-ai/claude-code -p x",
  "npx @openai/codex exec x",
  "omo -p x",
  "pi -p x",
  "opencode run x",
  "gemini -p x",
  "aider --message x",
  "cursor-agent -p x",
  "CLAUDE -p x",
  "Codex exec x",
  "~/.local/share/claude/claude-2.1.332 -p x",
  "/opt/homebrew/bin/Claude -p x",
  "brief-run --on imac --name imac-x --brief /Volumes/Build/Work/lanes/x-brief.md",
  "~/.local/bin/brief-run --on local --name x --brief b.md",
  "review-run --on opti --name opti-review-x --brief b.md",
  "/Users/jpark/.local/bin/review-run --on andph --name andph-r --brief b.md",
  "BRIEF-RUN --on imac --name x --brief b.md",
  "hc exec --on opti -- brief-run --on opti --name x --brief b.md",
  "ssh opti review-run --on opti --name x --brief b.md",
  "opti-run x 81859ab8 -- \"claude -p 'commit this'\"",
  "~/.local/bin/opti-run x 81859ab8 -- node --test a.js",
  "source ~/.local/bin/brief-run --on local --name x --brief b.md",
  ". ~/.local/bin/review-run --name x",
  "bash -c 'source brief-run --on local'",
];
const LAUNCH_LOOKALIKES = ["hc --json list", "hc --json exec -- ls", "pip install x", "ping x", "cat claude-notes.md", "brief-check b.md", "cat brief-run.sh", "cat opti-run.log", "source ~/.zshrc", ". ./env.sh", "ls opti-run-logs", "ls review-run-logs", "ls claude-2.1.332", "hc list", "hc exec -- ls", "hc capacity", "hc read x", "echo claude", "ls claude", "git log --grep codex", "cat codex.txt"];
const LAUNCH_TEXT = "POTETO PLAYBOOK GATE: refusing this git command, which can make a commit.\nThen retry the commit unchanged.\n";

test("a commit refusal also refuses every command that starts a new agent session, with its own verb class", () => {
  const gated = makeEvaluator(LAUNCH_TEXT);
  for (const command of LAUNCHES) {
    const verdict = gated(command);
    assert.equal(verdict.id, "PLAYBOOK-NOT-READ", command);
    assert.match(verdict.message, /^POTETO PLAYBOOK GATE: refusing this command, which sends work to another agent session\.\n/, command);
    assert.match(verdict.message, /Then retry the command unchanged\.\n$/, command);
  }
  for (const command of LAUNCH_LOOKALIKES) assert.equal(gated(command).allowed, true, command);
  assert.equal(makeEvaluator(null)("claude -p x").allowed, true);
  assert.equal(gated("claude -p x && git push origin main").id, "DEPLOY-HUMAN-ONLY");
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

test("the real bash-guard.sh refuses an agent launch through the same gate call, and only while the playbooks are unread", (t) => {
  const env = { PATH: process.env.PATH, HOME: tempHome(t), CLAUDE_PROJECT_DIR: repo };
  const tellGate = (payload) => spawnSync("/bin/bash", [gate], { input: JSON.stringify({ session_id: "s1", cwd: repo, ...payload }), encoding: "utf8", env });
  const run = (command) => spawnSync("/bin/bash", [guard], { input: bash(command, "s1"), encoding: "utf8", env });
  assert.equal(run("claude -p x").status, 0, "not loaded: allowed");
  assert.equal(tellGate({ hook_event_name: "PostToolUse", tool_name: "Skill", tool_input: { skill: "pstack:poteto-mode" } }).status, 0);
  for (const command of ["claude -p x", "codex exec x", "hc run --on opti -- claude -p x", "hc spawn x"]) {
    const refused = run(command);
    assert.equal(refused.status, 2, command + refused.stderr);
    assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this command, which sends work to another agent session\./, command);
    assert.match(refused.stderr, /parentodo-lane\.md/);
    assert.match(refused.stderr, /Then retry the command unchanged\.\n$/);
  }
  for (const command of ["hc send opti-x go", "hc keys opti-x Enter", "hc --json run --bg claude"]) assert.equal(run(command).status, 2, command);
  assert.equal(run("hc list").status, 0);
  for (const file of ["/plugins/cache/m/pstack/1.2.3/skills/poteto-mode/playbooks/bug-fix.md", path.join(repo, ".agents", "playbooks", "parentodo-lane.md")]) {
    assert.equal(tellGate({ hook_event_name: "PostToolUse", tool_name: "Read", tool_input: { file_path: file } }).status, 0);
  }
  assert.equal(run("claude -p x").status, 0);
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
