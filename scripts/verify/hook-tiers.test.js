// The hook tiers: the commit hook (run-checks.sh --staged and --commit-msg) leaves the checks that
// scripts/verify/check-tiers.txt lists to pre-push; --commit, --range and --all run every check.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const TIERS = "scripts/verify/check-tiers.txt";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_HOOK", "PARENTODO_CHECK_JOBS"]) delete env[name];

const CONTENT_CHECK = 'if grep -q FORBIDDEN "$PARENTODO_CHECK_ROOT/data.txt"; then echo "DEMO: forbidden text at data.txt:1. Fix: remove it."; exit 1; fi';
const MARK = (name) => 'echo "' + name + ' $1" >> "$RAN"';

// A git repo with a copy of the runner, a checks.d of its own and the given files, all committed.
function sandbox(t, checks, files = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-tiers-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"));
  for (const file of ["run-checks.sh", "lib/changed-paths.js"]) fs.copyFileSync(path.join(__dirname, file), path.join(verify, file));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, body] of Object.entries(checks)) fs.writeFileSync(path.join(verify, "checks.d", name), "#!/usr/bin/env bash\n" + body + "\n", { mode: 0o755 });
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.writeFileSync(path.join(repo, rel), text);
  };
  for (const [rel, text] of Object.entries(files)) put(rel, text);
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (args, extra = {}) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran, ...extra } });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { root, repo, git, run, lines, put };
}

const listed = (text) => text.split("\n").filter((line) => line && !line.startsWith("#")).map((line) => line.split("\t")[0]);

// A check that moves to the push tier no longer stops a commit, so the set is pinned here, apart from the file.
test("check-tiers.txt leaves exactly the build, checker, model and test checks to pre-push", () => {
  const ids = listed(fs.readFileSync(path.join(__dirname, "check-tiers.txt"), "utf8"));
  assert.deepEqual(ids.sort(), ["11-architecture", "32-arch-baseline-sites", "43-formal-model", "50-functions-tests"]);
  for (const id of ids) assert.ok(fs.existsSync(path.join(__dirname, "checks.d", id + ".sh")), id);
});

test("--staged refuses a staged violation of a commit-tier check, leaves a listed check to pre-push and names it; --commit and --range run it", (t) => {
  const { repo, git, run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") }, { [TIERS]: "# id<TAB>reason\n50-slow\truns tests\n" });
  const base = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  const refused = run(["--staged"]);
  assert.equal(refused.status, 1, refused.stdout);
  assert.match(refused.stderr, /DEMO: forbidden text at data\.txt:1/);

  fs.writeFileSync(path.join(repo, "data.txt"), "second\n");
  git("add", "data.txt");
  const staged = run(["--staged"]);
  assert.equal(staged.status, 0, staged.stderr);
  assert.equal(staged.stdout, "run-checks: pre-push runs 50-slow (scripts/verify/check-tiers.txt)\nrun-checks: 1 checks passed (--staged on the staged content)\n");
  assert.deepEqual(lines(), [], "the listed check ran at --staged");

  git("commit", "-q", "-m", "feat: second");
  const commit = run(["--commit", "HEAD"]);
  assert.equal(commit.status, 0, commit.stderr);
  assert.match(commit.stdout, /run-checks: 2 checks passed \(--commit on commit /);
  assert.doesNotMatch(commit.stdout, /pre-push runs/);
  const range = run(["--range", base, "HEAD"]);
  assert.equal(range.status, 0, range.stderr);
  assert.match(range.stdout, /run-checks: 2 checks passed \(--range on range /);
  assert.deepEqual(lines(), ["slow --all", "slow --all"]);
});

test("--commit-msg leaves a listed check to pre-push too", (t) => {
  const reads = (name) => "# run-checks: commit-msg\n" + MARK(name);
  const { repo, run, lines } = sandbox(t, { "50-slow.sh": reads("slow"), "80-message.sh": reads("message") }, { [TIERS]: "50-slow\truns tests\n" });
  fs.writeFileSync(path.join(repo, "msg.txt"), "feat: a\n");
  const result = run(["--commit-msg", "msg.txt"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["message --commit-msg"]);
});

test("a tree without check-tiers.txt runs every check at --staged", (t) => {
  const { run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") });
  const result = run(["--staged"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["slow --staged"]);
});

test("check-tiers.txt that names no check, or holds a line of another form, fails every run with the line to fix", (t) => {
  const bad = {
    "10-content\treads data\n99-gone\truns tests\n": /^RUN-CHECKS: check-tiers\.txt names 99-gone, but .* has no scripts\/verify\/checks\.d\/99-gone\.sh.* at scripts\/verify\/check-tiers\.txt:2\. Fix: /m,
    "# why\n\n10-content reads data\n": /^RUN-CHECKS: .*"<check-id><TAB><reason>".* at scripts\/verify\/check-tiers\.txt:3\. Fix: /m,
    "10-content\t\n": /^RUN-CHECKS: .* at scripts\/verify\/check-tiers\.txt:1\. Fix: /m,
  };
  for (const [text, message] of Object.entries(bad)) {
    const { run } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "20-other.sh": "exit 0" }, { [TIERS]: text });
    for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"], ["--all"]]) {
      const result = run(args);
      assert.equal(result.status, 1, JSON.stringify(text) + " " + args[0] + ": " + result.stdout);
      assert.match(result.stderr, message, args[0]);
      assert.doesNotMatch(result.stdout, /checks passed/);
    }
  }
});

test("--except runs every check but the named ones, and an id with no check fails the run", (t) => {
  const { run, lines } = sandbox(t, { "10-a.sh": MARK("a"), "20-b.sh": MARK("b"), "30-c.sh": MARK("c") });
  const one = run(["--all", "--except", "20-b"]);
  assert.equal(one.status, 0, one.stderr);
  assert.match(one.stdout, /run-checks: 2 checks passed/);
  const two = run(["--commit", "HEAD", "--except", "10-a,30-c"]);
  assert.equal(two.status, 0, two.stderr);
  assert.match(two.stdout, /run-checks: 1 checks passed \(--commit on commit /);
  assert.deepEqual(lines(), ["a --all", "c --all", "b --all"]);
  const gone = run(["--commit", "HEAD", "--except", "10-a,99-gone"]);
  assert.equal(gone.status, 1);
  assert.match(gone.stderr, /^RUN-CHECKS: --except names 99-gone, but .* has no scripts\/verify\/checks\.d\/99-gone\.sh.* Fix: /m);
  assert.equal(run(["--commit-msg", "data.txt", "--except", "10-a"]).status, 2);
  assert.equal(run(["--all", "--except"]).status, 2);
  assert.deepEqual(lines(), ["a --all", "c --all", "b --all"]);
});

// The gate set: what the rows of a merge gate tier run through run-checks.sh, whatever the row text is.
const { GATES } = require("./diff-risk");
const ROOT = path.resolve(__dirname, "../..");
const CHECKS_DIR = path.join(__dirname, "checks.d");
const everyCheck = () => fs.readdirSync(CHECKS_DIR).filter((name) => name !== "README").map((name) => name.replace(/\.sh$/, "")).sort();
const shellCode = (rel) => (fs.existsSync(path.join(ROOT, rel)) ? fs.readFileSync(path.join(ROOT, rel), "utf8").split("\n").filter((line) => !/^\s*#/.test(line)) : []);
const RUNNER_CALL = /run-checks\.sh"?\s+(--.*)$/;
const LOCAL_BUILD_PHASES = ["rules", "functions", "unit", "integration", "ui", "app"];

// The checks one run-checks.sh call runs on a whole tree: --all and --commit run every check, less --only and --except.
// --staged, --commit-msg and --range are a commit or a push, which judge a change, so they count for nothing here.
function called(args, all) {
  if (!/^--(all|commit)(\s|$)/.test(args)) return [];
  const list = (flag) => (new RegExp("(^|\\s)" + flag + "\\s+([0-9a-z,-]+)").exec(args) || [])[2];
  const only = list("--only");
  const except = (list("--except") || "").split(",");
  return (only ? only.split(",") : all).filter((id) => !except.includes(id));
}

// A script with every file it sources or runs through "$SCRIPT_DIR/..." put after the line that names it, as
// gate-coverage.test.js reads local-build.sh.
function inlined(rel, seen = new Set()) {
  if (seen.has(rel)) return [];
  seen.add(rel);
  return shellCode(rel).flatMap((line) => {
    const named = /"\$SCRIPT_DIR\/([A-Za-z0-9_./-]+\.sh)"/.exec(line);
    const target = named && path.posix.normalize(path.posix.join(path.posix.dirname(rel), named[1]));
    return target && target !== "scripts/verify/run-checks.sh" ? [line, ...inlined(target, seen)] : [line];
  });
}

// The run-checks.sh calls of a script that a run with these local-build phases reaches. A call inside a shell function
// counts where a line calls that function, and a line that tests "phase_selected <name>" runs only with that phase.
function callsOf(rel, phases) {
  const lines = inlined(rel);
  const fns = [];
  lines.forEach((line, start) => {
    const m = /^(\s*)([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{\s*$/.exec(line);
    const end = m ? lines.findIndex((other, i) => i > start && other === m[1] + "}") : -1;
    if (end !== -1) fns.push({ name: m[2], start, end });
  });
  const runs = (line) => {
    const phase = /phase_selected\s+([a-z]+)/.exec(line);
    return !phase || phases.includes(phase[1]);
  };
  return lines.flatMap((line, i) => {
    const call = RUNNER_CALL.exec(line);
    if (!call) return [];
    const fn = fns.find((f) => f.start < i && i < f.end);
    if (!fn) return runs(line) ? [call[1]] : [];
    const used = new RegExp("(^|[^A-Za-z0-9_-])" + fn.name + "([^A-Za-z0-9_(-]|$)");
    return lines.some((other, j) => (j < fn.start || j > fn.end) && used.test(other) && runs(other)) ? [call[1]] : [];
  });
}

function gateSet(rows, all = everyCheck()) {
  const reached = new Set();
  for (const row of rows) {
    const direct = /(^|\s)scripts\/verify\/run-checks\.sh\s+(--.*)$/.exec(row);
    const script = /(^|\s)(scripts\/[A-Za-z0-9_./-]+\.sh)(\s|$)/.exec(row);
    let calls = [];
    if (direct) calls = [direct[2]];
    else if (script && script[2] === "scripts/local-build.sh") {
      const list = /--phase\s+(\S+)/.exec(row);
      calls = /--skip-tests\b/.test(row) ? [] : callsOf("scripts/build/local-build.sh", list ? list[1].split(",") : LOCAL_BUILD_PHASES);
    } else if (script) calls = callsOf(script[2], []);
    for (const args of calls) for (const id of called(args, all)) reached.add(id);
  }
  return [...reached].sort();
}

test("the design and the full merge gate each run every check in checks.d", () => {
  assert.ok(everyCheck().length >= 35, "checks.d lost checks");
  for (const tier of ["design", "full", "calendar"]) assert.deepEqual(gateSet(GATES[tier]), everyCheck(), "GATES." + tier);
});

test("the gate set reads what each row runs: verify-arch.sh, local-build's functions phase, --only and --except", () => {
  const all = everyCheck();
  assert.deepEqual(gateSet(["scripts/verify/verify-arch.sh"]), ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans"]);
  assert.deepEqual(gateSet(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit"]), ["50-functions-tests"]);
  assert.deepEqual(gateSet(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit"]), []);
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,50-functions-tests"]), all.filter((id) => id !== "10-swiftlint" && id !== "50-functions-tests"));
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --all --only 12-project-yml"]), ["12-project-yml"]);
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --staged", "scripts/verify/run-checks.sh --range a b"]), []);
  for (const tier of ["design", "full", "calendar"]) {
    const without = GATES[tier].filter((row) => !/run-checks\.sh/.test(row));
    assert.ok(!gateSet(without).includes("55-repo-guards"), "GATES." + tier + " reaches check 55 without a run-checks.sh row");
  }
});
