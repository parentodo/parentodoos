const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");

const repo = path.join(__dirname, "..", "..");
const entries = ["70-skill-references.sh", "71-skill-links.sh", "72-claude-settings.sh", "73-raw-xcodebuild.sh", "74-merge-gate.sh"];

for (const entry of entries) {
  const script = path.join(__dirname, "checks.d", entry);

  test(entry + " is executable and passes --all on today's tree", () => {
    assert.ok(fs.statSync(script).mode & 0o111, entry + " is not executable");
    // No wall-clock bound (owner order 2026-11-26): 70-skill-references.sh and 73-raw-xcodebuild.sh passed in
    // well under 5 s alone and failed the gate at load 35. The pass on today's tree is the behavior under test.
    const result = spawnSync(script, ["--all"], { cwd: repo, encoding: "utf8", env: sealedEnv() });
    assert.equal(result.status, 0, result.stderr);
  });

  test(entry + " refuses an unknown mode with the contract message", () => {
    const result = spawnSync(script, ["--bogus"], { cwd: repo, encoding: "utf8", env: sealedEnv() });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /^[A-Z-]+: unknown mode '--bogus' at scripts\/verify\/checks\.d\/\S+:1\. Fix: pass --staged or --all\.$/m);
  });
}

const ID = { "70-skill-references.sh": "SKILL-REFS", "71-skill-links.sh": "SKILLS-LINKED", "72-claude-settings.sh": "CLAUDE-SETTINGS", "73-raw-xcodebuild.sh": "RAW-XCODEBUILD", "74-merge-gate.sh": "MERGE-GATE" };

function sh(cwd, cmd, args, input) {
  const env = sealedEnv();
  for (const key of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete env[key];
  return spawnSync(cmd, args, { cwd, env, input, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}
function git(cwd, ...args) {
  const result = sh(cwd, "git", args);
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout;
}

// A clone of this checkout (with its uncommitted edits) whose checks.d holds only this lane's checks, so the run is
// fast and judges only them. The runner then builds its own snapshot, as the git hooks do.
// App images, fonts and the design file are 91 MB of the 112 MB tree, and each runner call below writes a snapshot of
// the whole tree; on the Intel build Macs those writes stalled the disk for every other script test. No check here
// reads their bytes, so they stay at their paths as empty files.
const HEAVY = /^(designs|parentodo-ios\/Parentodo\/Resources)\//;
function laneClone(t) {
  const tmp = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "agentguard-runner-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  git(tmp, "clone", "-q", "--shared", "--no-checkout", repo, "clone");
  const clone = path.join(tmp, "clone");
  // The clone starts on whatever branch the source repo's HEAD names. On dev/build the runner's merge-gate check would
  // judge this setup commit (it empties HEAVY files) as a direct dev/build commit, so the result would depend on which
  // branch the user's main checkout is on. A lane commits on its own branch.
  git(clone, "update-ref", "refs/heads/agentguard-lane", git(clone, "rev-parse", "HEAD").trim());
  git(clone, "symbolic-ref", "HEAD", "refs/heads/agentguard-lane");
  git(clone, "reset", "-q");
  const tracked = git(clone, "ls-files", "-z").split("\0").filter(Boolean);
  const checkout = sh(clone, "git", ["checkout-index", "-z", "--stdin"], tracked.filter((rel) => !HEAVY.test(rel)).join("\0"));
  assert.equal(checkout.status, 0, checkout.stderr);
  for (const rel of tracked.filter((rel) => HEAVY.test(rel))) {
    fs.mkdirSync(path.dirname(path.join(clone, rel)), { recursive: true });
    fs.writeFileSync(path.join(clone, rel), "");
  }
  const changed = (git(repo, "diff", "--name-only", "-z", "--diff-filter=d", "HEAD") + git(repo, "ls-files", "-z", "--others", "--exclude-standard")).split("\0").filter(Boolean);
  for (const rel of changed) {
    fs.mkdirSync(path.dirname(path.join(clone, rel)), { recursive: true });
    fs.copyFileSync(path.join(repo, rel), path.join(clone, rel));
    fs.chmodSync(path.join(clone, rel), fs.statSync(path.join(repo, rel)).mode & 0o777);
  }
  for (const name of fs.readdirSync(path.join(clone, "scripts/verify/checks.d"))) {
    if (name !== "README" && !entries.includes(name)) fs.rmSync(path.join(clone, "scripts/verify/checks.d", name));
  }
  // check-tiers.txt names checks this clone no longer has, and run-checks.sh refuses a stale list.
  fs.rmSync(path.join(clone, "scripts/verify/check-tiers.txt"), { force: true });
  git(clone, "add", "-A");
  git(clone, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "-m", "lane checks only");
  return clone;
}

// Past mistakes from 531a63e8, each staged where it was committed.
const pastMistakes = [
  ["70-skill-references.sh", ".agents/skills/verify-custom-todo/SKILL.md", "verify-custom-todo-SKILL-531a63e8.md.fixture"],
  ["72-claude-settings.sh", ".claude/settings.json", "settings-531a63e8.json.fixture"],
  ["73-raw-xcodebuild.sh", ".agents/skills/verify-onboarding/SKILL.md", "verify-onboarding-SKILL-531a63e8.md.fixture"],
];

test("through run-checks.sh, the path of the git hooks: today's tree passes, and each past mistake staged or committed is refused", (t) => {
  const clone = laneClone(t);
  const runner = (...args) => sh(clone, "scripts/verify/run-checks.sh", args);
  const clean = runner("--commit", "HEAD");
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.stdout, /5 checks passed/);

  const staged = (entry, rel, write) => {
    write(path.join(clone, rel));
    git(clone, "add", "-A");
    const result = runner("--staged");
    assert.equal(result.status, 1, entry + " let a staged mistake through: " + result.stdout + result.stderr);
    assert.match(result.stderr, new RegExp("^" + ID[entry] + ": .+ at [^ ]+:\\d+\\. Fix: ", "m"), entry);
    git(clone, "reset", "-q", "--hard", "HEAD");
  };
  for (const [entry, rel, fixture] of pastMistakes) {
    staged(entry, rel, (target) => fs.copyFileSync(path.join(__dirname, "fixtures", "agentguard", fixture), target));
  }
  staged("71-skill-links.sh", ".claude/skills/local-dev", (target) => fs.unlinkSync(target));

  fs.copyFileSync(path.join(__dirname, "fixtures", "agentguard", "settings-531a63e8.json.fixture"), path.join(clone, ".claude/settings.json"));
  git(clone, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "-am", "past settings");
  const pushed = runner("--commit", "HEAD");
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stderr, /^CLAUDE-SETTINGS: /m);
});
