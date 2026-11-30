const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "xcodebuild-isolated.sh");

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-dd-"));
  const mainRepo = path.join(root, "parentodoos");
  const worktreeName = `fixture-${process.pid}-${Date.now()}`;
  const worktree = path.join(os.tmpdir(), worktreeName);
  const volume = path.join(root, "build-volume");
  const derivedData = path.join(volume, "DerivedData", `wt-${worktreeName}`);
  fs.mkdirSync(volume, { recursive: true });
  fs.mkdirSync(path.join(mainRepo, "scripts", "build"), { recursive: true });
  fs.copyFileSync(scriptPath, path.join(mainRepo, "scripts", "build", "xcodebuild-isolated.sh"));
  fs.copyFileSync(path.join(__dirname, "build-paths.sh"), path.join(mainRepo, "scripts", "build", "build-paths.sh"));
  fs.writeFileSync(path.join(mainRepo, "README.md"), "fixture\n");

  const git = (...args) =>
    execFileSync("git", args, { cwd: mainRepo, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  git("init", "-q", "-b", "dev/build");
  git("add", "-A");
  git("-c", "user.email=test@example.com", "-c", "user.name=test", "commit", "-q", "-m", "fixture");
  git("worktree", "add", "-b", "feat/fixture", worktree, "dev/build");

  t.after(() => {
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(worktree, { recursive: true, force: true });
    fs.rmSync(derivedData, { recursive: true, force: true });
  });

  return { mainRepo, worktree, volume, derivedData };
}

function printPath(fixture, env = {}) {
  const result = spawnSync("bash", [path.join(fixture.worktree, "scripts", "build", "xcodebuild-isolated.sh"), "--print-derived-data-path"], {
    encoding: "utf8",
    env: { ...process.env, XCODEBUILD_DERIVED_DATA_PATH: "", PARENTODO_BUILD_VOLUME_ROOT: fixture.volume, ...env },
  });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

test("a linked worktree resolves its own DerivedData on the build volume", (t) => {
  const fixture = makeFixture(t);
  assert.equal(printPath(fixture), fixture.derivedData);
});

test("an unavailable build volume falls back to /tmp for a worktree", (t) => {
  const fixture = makeFixture(t);
  const absent = path.join(path.dirname(fixture.volume), "absent-volume");
  assert.equal(printPath(fixture, { PARENTODO_BUILD_VOLUME_ROOT: absent }), `/tmp/wt-${path.basename(fixture.worktree)}`);
  assert.equal(fs.existsSync(absent), false, "the probe created the fallback volume path");
});

test("the main checkout resolves parentodo-ios/.derivedData for the editor index store", (t) => {
  const fixture = makeFixture(t);
  const result = spawnSync("bash", [path.join(fixture.mainRepo, "scripts", "build", "xcodebuild-isolated.sh"), "--print-derived-data-path"], {
    encoding: "utf8",
    env: { ...process.env, XCODEBUILD_DERIVED_DATA_PATH: "" },
  });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.trim(), path.join(fixture.mainRepo, "parentodo-ios", ".derivedData"));
});

test("XCODEBUILD_DERIVED_DATA_PATH overrides the worktree default", (t) => {
  const fixture = makeFixture(t);
  const override = path.join("/tmp", `dd-override-${process.pid}`);
  assert.equal(printPath(fixture, { XCODEBUILD_DERIVED_DATA_PATH: override }), override);
});

test("a live build on the same DerivedData path is refused", async (t) => {
  const fixture = makeFixture(t);
  fs.mkdirSync(fixture.derivedData, { recursive: true });
  const fakeDir = fs.mkdtempSync(path.join(os.tmpdir(), "fake-xcodebuild-"));
  const fakeBin = path.join(fakeDir, "xcodebuild");
  fs.writeFileSync(fakeBin, "#!/bin/bash\nwhile true; do sleep 1; done\n", { mode: 0o755 });
  t.after(() => fs.rmSync(fakeDir, { recursive: true, force: true }));

  const holder = spawn(fakeBin, ["-derivedDataPath", fixture.derivedData], { stdio: "ignore" });
  t.after(() => holder.kill("SIGKILL"));

  let alive = false;
  const deadline = Date.now() + 600000;
  while (!alive && Date.now() < deadline) {
    try {
      process.kill(holder.pid, 0);
      alive = true;
    } catch {
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
  }
  assert.equal(alive, true, "holder process did not start");

  const result = spawnSync("bash", [path.join(fixture.worktree, "scripts", "build", "xcodebuild-isolated.sh"), "build"], {
    encoding: "utf8",
    env: { ...process.env, XCODEBUILD_DERIVED_DATA_PATH: "", PARENTODO_BUILD_VOLUME_ROOT: fixture.volume },
  });
  assert.equal(result.status, 3, result.stdout + result.stderr);
  assert.match(result.stderr, /REFUSED/);
});

// Pre-review attack r4 of gate-no-stamp, N3: a gate build through this wrapper ran the gate-stamp.sh phases over the
// stamps of its DerivedData.
test("under MERGE_GATE the wrapper removes the gate-stamp.sh stamps of its DerivedData before xcodebuild; a lane build keeps them", (t) => {
  const fixture = makeFixture(t);
  const fakeDir = fs.mkdtempSync(path.join(os.tmpdir(), "fake-xcodebuild-"));
  t.after(() => fs.rmSync(fakeDir, { recursive: true, force: true }));
  fs.writeFileSync(path.join(fakeDir, "xcodebuild"), "#!/bin/bash\nfind -H \"$2\" -name 'gate-*.stamp' | wc -l | tr -d ' '\n", { mode: 0o755 });
  const build = path.join(fixture.derivedData, "Build", "Intermediates.noindex", "Parentodo.build");
  const run = (gate) => {
    fs.mkdirSync(build, { recursive: true });
    fs.writeFileSync(path.join(build, "gate-swiftlint.stamp"), "digest\n");
    const env = { ...process.env, XCODEBUILD_DERIVED_DATA_PATH: "", PARENTODO_BUILD_VOLUME_ROOT: fixture.volume, PATH: fakeDir + ":" + process.env.PATH };
    if (gate) env.MERGE_GATE = "true"; else delete env.MERGE_GATE;
    const result = spawnSync("bash", [path.join(fixture.worktree, "scripts", "build", "xcodebuild-isolated.sh"), "build"], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  assert.equal(run(false), "1");
  assert.equal(run(true), "0");
});

// Pre-review attack r2 of gate-no-stamp-2, k3b: "remove_gate_stamps ... || true" in the wrapper passed every test.
test("under MERGE_GATE the wrapper exits 1 and runs no xcodebuild when a gate-stamp.sh stamp cannot be removed", (t) => {
  const fixture = makeFixture(t);
  const fakeDir = fs.mkdtempSync(path.join(os.tmpdir(), "fake-xcodebuild-"));
  t.after(() => fs.rmSync(fakeDir, { recursive: true, force: true }));
  const ran = path.join(fakeDir, "ran");
  fs.writeFileSync(path.join(fakeDir, "xcodebuild"), "#!/bin/bash\ntouch '" + ran + "'\n", { mode: 0o755 });
  const build = path.join(fixture.derivedData, "Build", "Intermediates.noindex", "Parentodo.build");
  fs.mkdirSync(build, { recursive: true });
  fs.writeFileSync(path.join(build, "gate-swiftlint.stamp"), "digest\n");
  fs.chmodSync(build, 0o555);
  const env = { ...process.env, XCODEBUILD_DERIVED_DATA_PATH: "", PARENTODO_BUILD_VOLUME_ROOT: fixture.volume, PATH: fakeDir + ":" + process.env.PATH, MERGE_GATE: "true" };
  const result = spawnSync("bash", [path.join(fixture.worktree, "scripts", "build", "xcodebuild-isolated.sh"), "build"], { encoding: "utf8", env });
  fs.chmodSync(build, 0o755);
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /gate-swiftlint\.stamp/);
  assert.equal(fs.existsSync(ran), false, "xcodebuild ran over a stamp the gate could not remove");
});
