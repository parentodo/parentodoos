const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const script = path.join(__dirname, "check-session-home.sh");
const git = (cwd, ...args) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@t", ...args], { cwd, encoding: "utf8" });

const settings = (hook) => JSON.stringify({ hooks: { PreToolUse: [{ matcher: "Bash", hooks: [{ type: "command", command: '"$CLAUDE_PROJECT_DIR"/.claude/hooks/' + hook }] }] } });

function write(root, rel, text) {
  fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
  fs.writeFileSync(path.join(root, rel), text);
}

function repoWithDevBuild() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "session-home-"));
  const main = path.join(root, "main");
  fs.mkdirSync(main);
  git(main, "init", "-q", "-b", "dev/build");
  write(main, ".claude/settings.json", settings("guard.sh"));
  write(main, ".claude/hooks/guard.sh", "#!/bin/bash\nexit 0\n");
  git(main, "add", "-A");
  git(main, "commit", "-q", "-m", "init");
  return { root, main };
}

const run = (dir, env = {}) => execFileSync("bash", [script, dir], { encoding: "utf8", env: { ...process.env, ...env } });

test("stays silent when settings and hooks match dev/build", () => {
  const { main } = repoWithDevBuild();
  assert.equal(run(main), "");
});

test("warns per differing file and names the lane home", () => {
  const { root, main } = repoWithDevBuild();
  const lane = path.join(root, "lane");
  git(main, "worktree", "add", "-q", "-b", "lane", lane);
  write(lane, ".claude/hooks/guard.sh", "#!/bin/bash\nexit 1\n");
  write(lane, ".claude/settings.json", settings("old.sh"));
  const out = run(lane);
  assert.match(out, /^SESSION-HOME: \.claude\/settings\.json differs from dev\/build/m);
  assert.match(out, /^SESSION-HOME: \.claude\/hooks\/guard\.sh differs from dev\/build/m);
  assert.match(out, /start lanes in \/Volumes\/Build\/Worktrees\/lane-home \(M4\) or ~\/lane-home \(imac\)/);
  assert.equal(out.split("\n").filter((l) => l.startsWith("SESSION-HOME:")).length, 3);
});

test("warns when a hook dev/build names is missing in the folder", () => {
  const { root, main } = repoWithDevBuild();
  const lane = path.join(root, "lane");
  git(main, "worktree", "add", "-q", "-b", "lane", lane);
  fs.rmSync(path.join(lane, ".claude", "hooks", "guard.sh"));
  assert.match(run(lane), /\.claude\/hooks\/guard\.sh is missing/);
});

test("works from a worktree of a bare repo and exits 0", () => {
  const { root, main } = repoWithDevBuild();
  const bare = path.join(root, "bare.git");
  git(root, "clone", "-q", "--bare", main, bare);
  const lane = path.join(root, "bare-lane");
  git(bare, "worktree", "add", "-q", "-b", "lane", lane, "dev/build");
  write(lane, ".claude/hooks/guard.sh", "changed\n");
  assert.match(run(lane), /guard\.sh differs/);
});

test("says so when dev/build is missing and still exits 0", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "session-home-"));
  git(root, "init", "-q", "-b", "other");
  write(root, "x", "1");
  git(root, "add", "-A");
  git(root, "commit", "-q", "-m", "x");
  assert.match(run(root), /^SESSION-HOME: no dev\/build ref/m);
});

test("runs from stdin with the folder as argument, as the user-level install does", () => {
  const { main } = repoWithDevBuild();
  write(main, ".claude/settings.json", "{}");
  const out = execFileSync("bash", ["-s", "--", main], { input: fs.readFileSync(script), encoding: "utf8" });
  assert.match(out, /settings\.json differs/);
});
