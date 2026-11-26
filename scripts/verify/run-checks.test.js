const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT"]) delete env[name];

// FORBIDDEN in data.txt is the stand-in for any mistake a real check finds in a file.
const CONTENT_CHECK = 'if grep -q FORBIDDEN "$PARENTODO_CHECK_ROOT/data.txt"; then echo "DEMO: forbidden text at data.txt:1. Fix: remove it."; exit 1; fi';

// A git repo that holds a copy of the runner and a checks.d of its own, all committed. A check reports through the
// file $RAN, because the tree it runs in can be a temporary one.
function sandbox(t, checks, { commit = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-run-checks-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = fs.realpathSync(dir);
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "run-checks.sh"), path.join(verify, "run-checks.sh"));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, { body, mode = 0o755 }] of Object.entries(checks)) {
    fs.writeFileSync(path.join(verify, "checks.d", name), `#!/usr/bin/env bash\n${body}\n`, { mode });
  }
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, `git ${args.join(" ")}: ${result.stderr}`);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  if (commit) git("commit", "-q", "-m", "chore: seed");
  const run = (...args) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran } });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { repo, git, run, lines, checksDir: path.join(verify, "checks.d") };
}

test("every check runs with the mode, and the count of checks is printed", (t) => {
  const { run, lines } = sandbox(t, {
    "10-first.sh": { body: 'echo "first $1" >> "$RAN"' },
    "20-second.sh": { body: 'echo "second $1" >> "$RAN"' },
  });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 2 checks passed \(--staged on the staged content\)/);
  const all = run("--all");
  assert.equal(all.status, 0, all.stderr);
  assert.match(all.stdout, /run-checks: 2 checks passed \(--all on the files on disk\)/);
  assert.deepEqual(lines(), ["first --staged", "second --staged", "first --all", "second --all"]);
});

test("a violation blocks, shows the check's message, and later checks still run", (t) => {
  const { run } = sandbox(t, {
    "10-bad.sh": { body: 'echo "DEMO: wrong thing at a/b.txt:3. Fix: do the right thing."; exit 1' },
    "20-also-bad.sh": { body: 'echo "DEMO2: second at c.txt:1. Fix: x."; exit 1' },
    "30-good.sh": { body: "exit 0" },
  });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /DEMO: wrong thing at a\/b\.txt:3\. Fix: do the right thing\./);
  assert.match(result.stderr, /DEMO2: second/);
  assert.match(result.stderr, /FAILED 10-bad\.sh 20-also-bad\.sh \(3 checks ran, --all on the files on disk\)/);
});

test("a passing check stays quiet", (t) => {
  const { run } = sandbox(t, { "10-chatty.sh": { body: 'echo "all good here"' } });
  const result = run("--all");
  assert.equal(result.status, 0);
  assert.doesNotMatch(result.stdout + result.stderr, /all good here/);
});

test("zero checks is a failure, not a green run", (t) => {
  const { run } = sandbox(t, {});
  for (const mode of ["--all", "--staged"]) {
    const result = run(mode);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /RUN-CHECKS: no check ran.*Fix: restore the checks/);
  }
});

test("a check without the executable bit fails the run", (t) => {
  const { run } = sandbox(t, { "10-noexec.sh": { body: "exit 0", mode: 0o644 } });
  const result = run("--staged");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-noexec\.sh is not executable.*Fix: chmod \+x scripts\/verify\/checks\.d\/10-noexec\.sh/);
});

test("a misnamed check fails the run instead of being skipped", (t) => {
  const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" }, "helper.sh": { body: "exit 0" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /helper\.sh is not a check named <NN>-<name>\.sh/);
});

// The first review of this runner (2026-11-21, probe B3) put 35-x.SH and 36-x into checks.d: both exited 1 and both
// were skipped without a word, because the runner only looked at *.sh.
test("every file in checks.d except README has to be a check: another extension, no extension, a dot file and a folder fail the run", (t) => {
  for (const name of ["35-x.SH", "36-x", "60-tests.bash", ".61-hidden.sh"]) {
    const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" }, [name]: { body: "exit 1" } });
    for (const mode of ["--all", "--staged"]) {
      const result = run(mode);
      assert.equal(result.status, 1, `${name} ${mode}`);
      assert.ok(result.stderr.includes(`RUN-CHECKS: ${name} is not a check named <NN>-<name>.sh`), result.stderr);
      assert.match(result.stderr, /Fix: rename it to that form, or move it out of checks\.d/);
    }
  }
  const { run, checksDir } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  fs.mkdirSync(path.join(checksDir, "20-folder.sh"));
  const folder = run("--all");
  assert.equal(folder.status, 1);
  assert.match(folder.stderr, /RUN-CHECKS: 20-folder\.sh is not a check/);
});

test("a check that crashes (exit other than 0 or 1) fails the run and is named as broken", (t) => {
  const { run } = sandbox(t, { "10-crash.sh": { body: "exit 2" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-crash\.sh ended with exit 2, which is a broken check/);
});

// Review probe B1: with node absent three checks printed "exit 127 ... repair the check". The fix is to install node.
test("a check that needs a command the machine lacks is reported as a missing tool, with the command named above", (t) => {
  const { run } = sandbox(t, { "10-needs-tool.sh": { body: "no-such-tool-parentodo --version" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /no-such-tool-parentodo: command not found/);
  assert.match(result.stderr, /RUN-CHECKS: 10-needs-tool\.sh needs a command that is not installed on this machine.*Fix: install that command/);
  assert.doesNotMatch(result.stderr, /broken check/);
});

test("a check that fails without a message is named, with the command that shows why", (t) => {
  const { run } = sandbox(t, { "10-silent.sh": { body: "exit 1" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /RUN-CHECKS: 10-silent\.sh failed and printed no reason.*Fix: run scripts\/verify\/checks\.d\/10-silent\.sh --all/);
});

test("a missing checks.d fails with a fix, on disk and in the staged content", (t) => {
  const { run, git, checksDir } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  git("rm", "-r", "-q", "--cached", "scripts/verify/checks.d");
  const staged = run("--staged");
  assert.equal(staged.status, 1);
  assert.match(staged.stderr, /RUN-CHECKS: the staged content has no scripts\/verify\/checks\.d folder.*Fix: /);
  fs.rmSync(checksDir, { recursive: true });
  const onDisk = run("--all");
  assert.equal(onDisk.status, 1);
  assert.match(onDisk.stderr, /RUN-CHECKS: this checkout has no scripts\/verify\/checks\.d folder.*Fix: git checkout -- scripts\/verify\/checks\.d/);
});

test("a missing or unknown mode is a usage error", (t) => {
  const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  assert.equal(run().status, 2);
  assert.equal(run("--everything").status, 2);
  assert.equal(run("--all", "--staged").status, 2);
  assert.equal(run("--commit").status, 2);
  assert.equal(run("--commit-msg", "no-such-file").status, 2);
});

// Review probes A3 and A-commit (2026-11-21, head 353ccee8): a staged 'const { b } = require("./probe-mod")' over a
// clean file on disk printed "8 checks passed" and was committed, because the checks read the files on disk.
test("--staged checks the index: a bad staged file fails although the file on disk is clean", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  const result = run("--staged");
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stderr, /DEMO: forbidden text at data\.txt:1/);
  assert.match(result.stderr, /--staged on the staged content/);
});

// Review probes A4 and A5: an unstaged edit blocked a clean commit.
test("--staged checks the index: a clean staged file passes although the file on disk is bad", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  fs.writeFileSync(path.join(repo, "data.txt"), "clean, second version\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(run("--all").status, 1, "--all reads the files on disk");
});

// Review probe D3: "git push origin other" ran the checks on the checked-out tree.
test("--commit checks the content of that commit, whatever is checked out or edited on disk", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  git("checkout", "-q", "-b", "other");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("commit", "-q", "-am", "feat: bad");
  git("checkout", "-q", "lane");
  const other = run("--commit", "other");
  assert.equal(other.status, 1);
  assert.match(other.stderr, /DEMO: forbidden text at data\.txt:1/);
  assert.match(other.stderr, new RegExp(`--commit on commit ${git("rev-parse", "other").slice(0, 12)}`));
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  const lane = run("--commit", "lane");
  assert.equal(lane.status, 0, lane.stderr);
  const unknown = run("--commit", "no-such-branch");
  assert.equal(unknown.status, 1);
  assert.match(unknown.stderr, /RUN-CHECKS: no-such-branch is not a commit in this clone.*Fix: git fetch/);
});

test("a check finds the tree under check through PARENTODO_CHECK_ROOT, its own path and git alike, and git lists the staged files there", (t) => {
  const { repo, run, git, lines } = sandbox(t, {
    "10-where.sh": { body: 'echo "$PARENTODO_CHECK_ROOT|$(cd "$(dirname "$0")/../../.." && pwd -P)|$(git rev-parse --show-toplevel)|$(pwd -P)|$(git diff --cached --name-only | tr "\\n" " ")|$(cat data.txt)" >> "$RAN"' },
  });
  fs.writeFileSync(path.join(repo, "data.txt"), "staged version\n");
  fs.writeFileSync(path.join(repo, "new.txt"), "new\n");
  git("add", "data.txt", "new.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "disk version\n");
  assert.equal(run("--staged").status, 0);
  const [envRoot, ownPath, toplevel, cwd, staged, data] = lines()[0].split("|");
  assert.notEqual(envRoot, repo);
  assert.deepEqual([ownPath, toplevel, cwd], [envRoot, envRoot, envRoot]);
  assert.equal(staged, "data.txt new.txt ");
  assert.equal(data, "staged version");
  assert.equal(fs.existsSync(envRoot), false, "the temporary tree is removed");

  assert.equal(run("--all").status, 0);
  assert.equal(lines()[1].split("|")[0], repo, "--all runs in the checkout itself");
});

test("a run leaves the index, the files on disk and the worktree list as they were, and no message names the temporary folder", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: 'echo "DEMO: bad at $PARENTODO_CHECK_ROOT/data.txt:1. Fix: x."; exit 1' } });
  fs.writeFileSync(path.join(repo, "data.txt"), "staged\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "disk\n");
  fs.writeFileSync(path.join(repo, "untracked.txt"), "u\n");
  const before = [git("status", "--porcelain"), git("write-tree"), git("worktree", "list"), git("stash", "list")];
  for (const args of [["--staged"], ["--commit", "HEAD"]]) {
    const result = run(...args);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /DEMO: bad at data\.txt:1\./);
    assert.doesNotMatch(result.stdout + result.stderr, /parentodo-checks\./);
  }
  assert.deepEqual([git("status", "--porcelain"), git("write-tree"), git("worktree", "list"), git("stash", "list")], before);
  assert.equal(fs.readFileSync(path.join(repo, "data.txt"), "utf8"), "disk\n");
  assert.equal(git("worktree", "prune", "--dry-run", "-v"), "");
});

test("--staged works for the first commit of a repo, where every file is staged and new", (t) => {
  const { run, lines } = sandbox(t, { "10-staged.sh": { body: 'git diff --cached --name-only >> "$RAN"' } }, { commit: false });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["data.txt", "scripts/verify/checks.d/10-staged.sh", "scripts/verify/checks.d/README", "scripts/verify/run-checks.sh"]);
});

test("--commit-msg runs only the checks that declare it, hands them the message file, and fails when none declares it", (t) => {
  const { repo, run, lines } = sandbox(t, {
    "10-content.sh": { body: 'echo "content $1" >> "$RAN"' },
    "80-message.sh": { body: '# run-checks: commit-msg\necho "message $1 $(cat "$2")" >> "$RAN"\ngrep -q "^ok" "$2" || { echo "DEMO-MSG: bad message at $(basename "$2"):1. Fix: start with ok."; exit 1; }' },
  });
  const message = path.join(repo, ".git", "COMMIT_EDITMSG");
  fs.writeFileSync(message, "ok then\n");
  const good = spawnSync("bash", ["scripts/verify/run-checks.sh", "--commit-msg", ".git/COMMIT_EDITMSG"], { cwd: repo, encoding: "utf8", env: { ...env, RAN: path.join(repo, "..", "ran.txt") } });
  assert.equal(good.status, 0, good.stderr);
  assert.match(good.stdout, /run-checks: 1 checks passed \(--commit-msg on the staged content\)/);
  assert.deepEqual(lines(), ["message --commit-msg ok then"]);
  fs.writeFileSync(message, "nope\n");
  const bad = run("--commit-msg", message);
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /DEMO-MSG: bad message at COMMIT_EDITMSG:1/);

  const none = sandbox(t, { "10-content.sh": { body: "exit 0" } });
  fs.writeFileSync(path.join(none.repo, "msg.txt"), "ok\n");
  const refused = none.run("--commit-msg", "msg.txt");
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /RUN-CHECKS: no check read the commit message.*Fix: restore the message checks/);
});

test("a path printed without /private (the /var form) is still shown from the top of the repo", (t) => {
  const { run } = sandbox(t, { "10-path.sh": { body: 'echo "DEMO: bad at ${PWD#/private}/data.txt:1. Fix: edit ${PWD}/data.txt."; exit 1' } });
  const result = run("--staged");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /DEMO: bad at data\.txt:1\. Fix: edit data\.txt\./);
  assert.doesNotMatch(result.stderr, /parentodo-checks|\/var\/|\/private\//);
});

test("a progress line that a check writes to descriptor 3 reaches the terminal although the check passes", (t) => {
  const { run } = sandbox(t, { "10-slow.sh": { body: 'echo "DEMO: building once, about 5 minutes." >&3\necho "quiet detail"' } });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /DEMO: building once, about 5 minutes\./);
  assert.doesNotMatch(result.stdout + result.stderr, /quiet detail/);
});

test("every check in the real checks.d is executable in git and named <NN>-<name>.sh", () => {
  const root = path.join(__dirname, "..", "..");
  const listed = spawnSync("git", ["ls-files", "-s", "scripts/verify/checks.d"], { cwd: root, encoding: "utf8" });
  assert.equal(listed.status, 0, listed.stderr);
  const entries = listed.stdout.trim().split("\n").map((line) => ({ mode: line.split(" ")[0], name: path.basename(line.split("\t")[1]) }));
  const checks = entries.filter((entry) => entry.name !== "README");
  assert.ok(checks.length > 0, "checks.d holds no check");
  for (const { mode, name } of checks) {
    assert.match(name, /^[0-9][0-9]-[a-z0-9-]+\.sh$/);
    assert.equal(mode, "100755", `${name} is committed without the executable bit`);
  }
});

// Review fsched-pins r7 finding 1: a passing check's POLICY lines (a weakened formal-model policy, printed by
// check-formal-model.js through gen-cfgs.js) must reach the hook output; the runner used to drop a pass's output.
test("a passing check's POLICY lines are printed, and its other output is not", (t) => {
  const { run } = sandbox(t, {
    "10-policy.sh": { body: 'echo "noise"; echo "FORMAL_RECONCILER POLICY: K_Core loses mutant M1 (NoDuplicateChannel) (weaker)"; echo "POLICY: plain line"' },
  });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  const out = result.stdout + result.stderr;
  assert.match(out, /^FORMAL_RECONCILER POLICY: K_Core loses mutant M1 \(NoDuplicateChannel\) \(weaker\)$/m);
  assert.match(out, /^POLICY: plain line$/m);
  assert.doesNotMatch(out, /noise/);
});
