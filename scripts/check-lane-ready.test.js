const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");

const scripts = ["check-lane-ready.sh", "review-receipt.sh"];

function git(cwd, ...args) {
  return execFileSync("git", args, { cwd, encoding: "utf8" }).trim();
}

function setup(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "check-lane-ready-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  fs.mkdirSync(repo);
  git(repo, "init", "-q", "-b", "dev/build");
  git(repo, "config", "user.email", "test@example.com");
  git(repo, "config", "user.name", "Test");
  fs.writeFileSync(path.join(repo, ".keep"), "seed\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "seed");

  fs.mkdirSync(path.join(repo, "scripts"));
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  for (const name of scripts) fs.copyFileSync(path.join(__dirname, name), path.join(repo, "scripts", name));
  fs.copyFileSync(
    path.join(__dirname, "build", "build-paths.sh"),
    path.join(repo, "scripts", "build", "build-paths.sh")
  );

  const worktrees = path.join(root, "Worktrees");
  const lane = "alpha";
  const worktree = path.join(worktrees, lane);
  git(repo, "worktree", "add", "-q", "-b", lane, worktree, "dev/build");
  const head = git(worktree, "rev-parse", "HEAD");

  const reports = path.join(root, "report.md");
  fs.writeFileSync(reports, "# report\n\n## DONE-VERIFIED\n\n✔ Test run with 3 tests in 1 suite passed after 0.100 seconds.\n");

  const receipts = path.join(root, "receipts");
  fs.mkdirSync(receipts);
  fs.writeFileSync(
    path.join(receipts, `${head}.json`),
    JSON.stringify({
      baseSha: head,
      headSha: head,
      range: `${head}..${head}`,
      reviewer: "fixture-reviewer",
      verdict: "APPROVE",
      reportPath: reports,
      recordedAt: "2026-11-13T00:00:00Z",
    }),
  );

  return {
    root,
    repo,
    lane,
    worktree,
    head,
    report: reports,
    receipts,
    marker: path.join(worktree, ".omo", "lanes", `${lane}.ready`),
    writeMarker(startSha) {
      fs.mkdirSync(path.dirname(this.marker), { recursive: true });
      fs.writeFileSync(this.marker, `handle=term_fixture\nstart_sha=${startSha}\nstarted_at=2026-11-13T00:00:00Z\n`);
    },
  };
}

function run(fixture, extraEnv = {}) {
  return spawnSync("bash", [path.join(fixture.repo, "scripts", "check-lane-ready.sh"), fixture.lane, "--report", fixture.report], {
    cwd: fixture.repo,
    encoding: "utf8",
    env: {
      ...process.env,
      PARENTODO_BUILD_VOLUME_ROOT: fixture.root,
      PARENTODO_REVIEW_RECEIPTS_DIR: fixture.receipts,
      ...extraEnv,
    },
  });
}

test("a lane without a ready marker is refused", (t) => {
  const fixture = setup(t);
  const result = run(fixture);
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /MISSING-READY-MARKER/);
  assert.match(result.stdout, /NOT-READY alpha/);
});

test("a marker whose start SHA is not on the lane is refused as stale", (t) => {
  const fixture = setup(t);
  const tree = git(fixture.repo, "write-tree");
  const orphan = git(fixture.repo, "commit-tree", tree, "-m", "not on this lane");
  fixture.writeMarker(orphan);

  const result = run(fixture);
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /MISSING-READY-MARKER stale/);
});

test("a marker with no start SHA is refused as stale", (t) => {
  const fixture = setup(t);
  fixture.writeMarker("");

  const result = run(fixture);
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /MISSING-READY-MARKER stale/);
});

test("an ancestor start SHA passes the marker gate and the rest of the checks", (t) => {
  const fixture = setup(t);
  fixture.writeMarker(fixture.head);

  const result = run(fixture);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /marker    /);
  assert.match(result.stdout, /READY alpha /);
});

test("the receipt check still refuses a lane with a valid marker but no receipt", (t) => {
  const fixture = setup(t);
  fixture.writeMarker(fixture.head);
  fs.rmSync(fixture.receipts, { recursive: true, force: true });

  const result = run(fixture);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /FAIL receipt/);
  assert.doesNotMatch(result.stderr, /MISSING-READY-MARKER/);
});
