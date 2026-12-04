// Fixtures shared by the hook-check tests: a small repo with one check and the modules it reads, a PATH with only the
// named commands, and the base environment (the runner's variables deleted). Split out so each domain file fits the
// 600-line scripts-js budget.
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const assert = require("node:assert/strict");


const root = path.join(__dirname, "..", "..");
// A check run by hand finds its tree from its own path; the runner's variable must not leak in from an outer hook.
const baseEnv = { ...process.env };
for (const name of ["PARENTODO_CHECK_ROOT", "GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete baseEnv[name];

// A PATH that holds only the named commands, to show what a check says on a machine without the others.
function pathWith(t, commands) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  for (const command of commands) {
    const found = spawnSync("bash", ["-c", `command -v ${command}`], { encoding: "utf8" }).stdout.trim();
    assert.ok(found.startsWith("/"), `${command} is not on this machine`);
    fs.symlinkSync(found, path.join(bin, command));
  }
  return bin;
}

// A small git repo with the layout the checks expect and a copy of one check, so a fixture can be staged without
// touching this repo's index. files: path -> content.
function sandbox(t, check, files, copies = []) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8" });
  git("init", "-q", "-b", "lane");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  for (const file of [`scripts/verify/checks.d/${check}`, "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/run-check.sh", "scripts/verify/lib/tree-bytes.js", ...copies]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(root, file), path.join(repo, file));
  }
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
  }
  git("add", "-A");
  const run = (mode, env = {}) => spawnSync("bash", [path.join(repo, "scripts/verify/checks.d", check), mode], { cwd: repo, encoding: "utf8", env: { ...baseEnv, ...env } });
  return { repo, git, run };
}

module.exports = { root, baseEnv, pathWith, sandbox };
