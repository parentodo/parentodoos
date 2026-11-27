const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "build-paths.sh");

function read(kind, env = {}) {
  const result = spawnSync("bash", [scriptPath, kind], {
    encoding: "utf8",
    env: { ...process.env, PARENTODO_BUILD_VOLUME_ROOT: "", ...env },
  });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

test("a writable build volume supplies both roots", (t) => {
  const volume = fs.mkdtempSync(path.join(os.tmpdir(), "build-paths-volume-"));
  t.after(() => fs.rmSync(volume, { recursive: true, force: true }));

  assert.equal(read("derived-data-root", { PARENTODO_BUILD_VOLUME_ROOT: volume }), path.join(volume, "DerivedData"));
  assert.equal(read("worktree-root", { PARENTODO_BUILD_VOLUME_ROOT: volume }), path.join(volume, "Worktrees"));
});

test("a missing build volume falls back to /tmp and ~/parentodo-wt", (t) => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "build-paths-home-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const absent = path.join(home, "no-volume");

  assert.equal(read("derived-data-root", { PARENTODO_BUILD_VOLUME_ROOT: absent, HOME: home }), "/tmp");
  assert.equal(read("worktree-root", { PARENTODO_BUILD_VOLUME_ROOT: absent, HOME: home }), path.join(home, "parentodo-wt"));
  assert.equal(fs.existsSync(absent), false, "resolving a missing volume created it");
});

test("the default volume must be a separate mount, not the internal disk", () => {
  const probe = spawnSync("bash", ["-c", 'source "$1"; build_path_volume_usable "$HOME" && echo usable || echo unusable', "_", scriptPath], {
    encoding: "utf8",
    env: { ...process.env, PARENTODO_BUILD_VOLUME_ROOT: "" },
  });
  assert.equal(probe.stdout.trim(), "unusable");
});

test("an unknown command is a usage error", () => {
  const result = spawnSync("bash", [scriptPath, "worktre-root"], { encoding: "utf8" });
  assert.equal(result.status, 4);
  assert.match(result.stderr, /derived-data-root or worktree-root/);
});

function stampTree(t) {
  const dd = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-stamps-"));
  t.after(() => {
    spawnSync("chmod", ["-R", "u+rwx", dd]);
    fs.rmSync(dd, { recursive: true, force: true });
  });
  const build = path.join(dd, "Build", "Intermediates.noindex", "Parentodo.build");
  fs.mkdirSync(build, { recursive: true });
  return { dd, build };
}

function removeStamps(dd) {
  return spawnSync("bash", ["-c", 'set -euo pipefail; source "$1"; remove_gate_stamps "$2"; echo continued', "x", scriptPath, dd], { encoding: "utf8" });
}

// Pre-review attack r4 of gate-no-stamp, N2: gate-stamp.sh reads a stamp through a symlink, and find -type f skipped it.
test("remove_gate_stamps removes a stamp that is a symlink and leaves what it points to", (t) => {
  const { dd, build } = stampTree(t);
  const target = path.join(dd, "kept");
  fs.writeFileSync(target, "digest\n");
  fs.symlinkSync(target, path.join(build, "gate-swiftlint.stamp"));
  fs.writeFileSync(path.join(build, "gate-plain.stamp"), "digest\n");
  const result = removeStamps(dd);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(fs.readdirSync(build), []);
  assert.equal(fs.existsSync(target), true);
});

// Pre-review attack r2 of gate-no-stamp-2, k2c: a second find for regular files only did not see the symlink left behind.
test("remove_gate_stamps fails and names a symlink stamp it cannot delete", (t) => {
  const { dd, build } = stampTree(t);
  fs.symlinkSync(path.join(dd, "kept"), path.join(build, "gate-swiftlint.stamp"));
  fs.chmodSync(build, 0o555);
  const result = removeStamps(dd);
  assert.notEqual(result.status, 0, "removal reported success with a symlink stamp left");
  assert.doesNotMatch(result.stdout, /continued/);
  assert.match(result.stderr, /gate-swiftlint\.stamp/);
});

// Pre-review attack r2 of gate-no-stamp-2, Q7: called as "remove_gate_stamps || exit 1" (xcodebuild-isolated.sh), set -e
// is off inside the function, so a folder find could not list kept its stamp and the function returned 0.
test("remove_gate_stamps fails when find cannot list a folder, also when its caller tests the result", (t) => {
  const { dd, build } = stampTree(t);
  fs.writeFileSync(path.join(build, "gate-swiftlint.stamp"), "digest\n");
  fs.chmodSync(build, 0o311);
  const result = spawnSync("bash", ["-c", 'source "$1"; remove_gate_stamps "$2" || exit 1; echo continued', "x", scriptPath, dd], { encoding: "utf8" });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.doesNotMatch(result.stdout, /continued/);
  assert.match(result.stderr, /remove_gate_stamps: /);
});

test("remove_gate_stamps fails and names a stamp it cannot delete", (t) => {
  const { dd, build } = stampTree(t);
  fs.writeFileSync(path.join(build, "gate-swiftlint.stamp"), "digest\n");
  fs.chmodSync(build, 0o555);
  const result = removeStamps(dd);
  assert.notEqual(result.status, 0, "removal reported success with a stamp left");
  assert.doesNotMatch(result.stdout, /continued/);
  assert.match(result.stderr, /gate-swiftlint\.stamp/);
});
