const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "clean-derived-data.sh");

function createCache(root, name, ageHours) {
  const cache = path.join(root, name);
  const logs = path.join(cache, "Logs", "Build");
  fs.mkdirSync(logs, { recursive: true });
  fs.writeFileSync(path.join(logs, "build.xcactivitylog"), Buffer.alloc(1024));
  const modified = new Date(Date.now() - ageHours * 60 * 60 * 1000);
  fs.utimesSync(path.join(logs, "build.xcactivitylog"), modified, modified);
  fs.utimesSync(logs, modified, modified);
  fs.utimesSync(cache, modified, modified);
  return cache;
}

function runCleanup(fixture, args, extraEnv = {}) {
  return spawnSync("bash", [scriptPath, ...args], {
    encoding: "utf8",
    env: {
      ...process.env,
      CLEAN_DERIVED_DATA_DIR: fixture.global,
      CLEAN_ARCHIVES_DIR: fixture.archives,
      CLEAN_WORKTREE_DERIVED_DATA_ROOT: fixture.worktrees,
      ...extraEnv,
    },
  });
}

function createFixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "clean-derived-data-test-"));
  const fixture = {
    root,
    global: path.join(root, "global"),
    archives: path.join(root, "archives"),
    worktrees: path.join(root, "worktrees"),
  };
  fs.mkdirSync(fixture.global);
  fs.mkdirSync(fixture.archives);
  fs.mkdirSync(fixture.worktrees);
  return fixture;
}

test("worktree cleanup removes only inactive caches older than the retention window", () => {
  const fixture = createFixture();
  try {
    const stale = createCache(fixture.worktrees, "wt-stale", 12);
    const active = createCache(fixture.worktrees, "wt-active", 12);
    const recent = createCache(fixture.worktrees, "wt-recent", 1);

    const result = runCleanup(fixture, ["--worktrees", "6", "--force"], {
      CLEAN_ACTIVE_DERIVED_DATA_PATHS: active,
    });

    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.existsSync(stale), false);
    assert.equal(fs.existsSync(active), true);
    assert.equal(fs.existsSync(recent), true);
    assert.match(result.stdout, /Removing worktree cache wt-stale/);
    assert.match(result.stdout, /Active worktree caches \(keeping\)/);
    assert.match(result.stdout, /Recent worktree caches under 6h \(keeping\)/);
  } finally {
    fs.rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("worktree cleanup remains opt-in and dry-run by default", () => {
  const fixture = createFixture();
  try {
    const stale = createCache(fixture.worktrees, "wt-stale", 12);

    const defaultResult = runCleanup(fixture, ["--force"]);
    assert.equal(defaultResult.status, 0, defaultResult.stderr);
    assert.equal(fs.existsSync(stale), true);

    const dryRunResult = runCleanup(fixture, ["--worktrees", "6"]);
    assert.equal(dryRunResult.status, 0, dryRunResult.stderr);
    assert.equal(fs.existsSync(stale), true);
    assert.match(dryRunResult.stdout, /DRY RUN/);
  } finally {
    fs.rmSync(fixture.root, { recursive: true, force: true });
  }
});
