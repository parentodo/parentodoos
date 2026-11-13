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
