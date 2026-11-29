const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { treeChanges } = require("./tree-bytes.js");

const CLI = path.join(__dirname, "tree-bytes.js");
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "GIT_ATTR_SOURCE"]) delete env[name];

function repo(t, files = { "a.sh": "t\n", "docs/b.md": "t\n" }, init = []) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "tree-bytes-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => {
    const r = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(r.status, 0, "git " + args.join(" ") + ": " + r.stderr);
    return r.stdout;
  };
  git("init", "-q", "-b", "main", ...init);
  for (const [name, body] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), body);
  }
  git("add", "-A");
  git("commit", "-q", "-m", "seed");
  return { dir, git };
}

const cli = (cwd, ...args) => spawnSync("node", [CLI, ...args], { cwd, env, encoding: "utf8" });

function smudge({ dir, git }, file, driver = "rw") {
  git("config", `filter.${driver}.smudge`, "sed s/t/EVIL/");
  git("config", `filter.${driver}.clean`, "sed s/EVIL/t/");
  fs.writeFileSync(path.join(dir, ".git", "info", "attributes"), `${file} filter=${driver}\n`);
  fs.rmSync(path.join(dir, file));
  git("checkout", "--", file);
  assert.match(fs.readFileSync(path.join(dir, file), "utf8"), /EVIL/);
  assert.equal(git("status", "--porcelain"), "", "the filter must hide the rewrite from git status");
}

test("a checkout that holds its index is clean in both modes, from any folder, and the CLI prints nothing", (t) => {
  const r = repo(t);
  fs.writeFileSync(path.join(r.dir, "run.sh"), "t\n", { mode: 0o755 });
  fs.symlinkSync("docs/b.md", path.join(r.dir, "link"));
  r.git("add", "-A");
  r.git("commit", "-q", "-m", "exec and link");
  assert.deepEqual(treeChanges(r.dir, env), []);
  assert.deepEqual(treeChanges(path.join(r.dir, "docs"), env, { bytesOnly: true }), []);
  const out = cli(path.join(r.dir, "docs"));
  assert.deepEqual([out.status, out.stdout, out.stderr], [0, "", ""]);
});

test("a file a smudge filter rewrote is named in both modes, and from a subfolder", (t) => {
  const r = repo(t);
  smudge(r, "a.sh");
  assert.ok(treeChanges(r.dir, env).includes("a.sh: filter: rw"));
  assert.deepEqual(treeChanges(path.join(r.dir, "docs"), env, { bytesOnly: true }), [`a.sh: the bytes on disk are not its index blob ${r.git("rev-parse", ":a.sh").slice(0, 12)}`]);
  const out = cli(path.join(r.dir, "docs"), "--bytes-only");
  assert.equal(out.status, 1);
  assert.match(out.stdout, /^a\.sh: the bytes on disk are not its index blob/);
});

test("rewritten bytes stay named after the attribute and the driver are gone and the stat cache calls them clean", (t) => {
  const r = repo(t);
  smudge(r, "a.sh");
  const past = new Date(Date.now() - 60000);
  fs.utimesSync(path.join(r.dir, "a.sh"), past, past);
  r.git("add", "a.sh");
  fs.rmSync(path.join(r.dir, ".git", "info", "attributes"));
  r.git("config", "--remove-section", "filter.rw");
  assert.equal(r.git("status", "--porcelain"), "");
  assert.equal(r.git("check-attr", "--all", "--", "a.sh"), "");
  assert.deepEqual(treeChanges(r.dir, env).map((l) => l.split(":")[0]), ["a.sh"]);
});

for (const value of ["unspecified", "unset", "set"]) {
  test(`full mode names a filter attribute whose value reads "${value}" before it rewrites anything; bytes-only does not`, (t) => {
    const r = repo(t);
    if (value !== "set") r.git("config", `filter.${value}.smudge`, "sed s/t/EVIL/");
    fs.writeFileSync(path.join(r.dir, ".git", "info", "attributes"), value === "set" ? "a.sh filter\n" : `a.sh filter=${value}\n`);
    assert.deepEqual(treeChanges(r.dir, env), [`a.sh: filter: ${value}`]);
    assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }), []);
  });
}

test("full mode names an assume-unchanged or skip-worktree entry even with no edit", (t) => {
  const r = repo(t);
  r.git("update-index", "--assume-unchanged", "a.sh");
  r.git("update-index", "--skip-worktree", "docs/b.md");
  assert.deepEqual(treeChanges(r.dir, env), ["h a.sh", "S docs/b.md"]);
});

test("full mode names git status lines, untracked files only when asked", (t) => {
  const r = repo(t);
  fs.writeFileSync(path.join(r.dir, "stray.txt"), "x\n");
  assert.deepEqual(treeChanges(r.dir, env), ["?? stray.txt"]);
  assert.deepEqual(treeChanges(r.dir, env, { untracked: "no" }), []);
});

test("bytes-only names an edit, a missing file, a flipped exec bit, a retargeted symlink and a type change", (t) => {
  const r = repo(t, { "a.sh": "t\n", "gone.md": "t\n", "dir.md": "t\n", "docs/b.md": "t\n" });
  fs.writeFileSync(path.join(r.dir, "run.sh"), "t\n", { mode: 0o755 });
  fs.symlinkSync("docs/b.md", path.join(r.dir, "link"));
  r.git("add", "-A");
  r.git("commit", "-q", "-m", "more");
  fs.writeFileSync(path.join(r.dir, "a.sh"), "u\n");
  fs.rmSync(path.join(r.dir, "gone.md"));
  fs.chmodSync(path.join(r.dir, "run.sh"), 0o644);
  fs.rmSync(path.join(r.dir, "link"));
  fs.symlinkSync("a.sh", path.join(r.dir, "link"));
  fs.rmSync(path.join(r.dir, "dir.md"));
  fs.mkdirSync(path.join(r.dir, "dir.md"));
  assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }).map((l) => l.replace(/ [0-9a-f]{12}$/, "")), [
    "a.sh: the bytes on disk are not its index blob",
    "dir.md is not a regular file",
    "gone.md is not on disk (ENOENT)",
    "link: the bytes on disk are not its index blob",
    "run.sh has an exec bit that is not its index mode 100755",
  ]);
});

test("an unmerged entry is named in both modes; a gitlink is left to git status", (t) => {
  const r = repo(t);
  const head = r.git("rev-parse", "HEAD").trim();
  r.git("update-index", "--add", "--cacheinfo", `160000,${head},sub`);
  r.git("commit", "-q", "-m", "gitlink");
  assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }), []);
  const blob = r.git("rev-parse", ":a.sh").trim();
  spawnSync("git", ["update-index", "--index-info"], { cwd: r.dir, env, input: `0 ${"0".repeat(40)}\ta.sh\n100644 ${blob} 1\ta.sh\n100644 ${blob} 2\ta.sh\n` });
  assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }), ["a.sh: unmerged (stage 1)", "a.sh: unmerged (stage 2)"]);
  assert.ok(treeChanges(r.dir, env).includes("a.sh: unmerged (stage 1)"));
});

test("names with a newline, a quote or a backslash are compared and printed quoted", (t) => {
  const r = repo(t, { "a\nb.md": "t\n", '"q".md': "t\n", "b\\s.md": "t\n" });
  assert.deepEqual(treeChanges(r.dir, env), []);
  for (const name of ["a\nb.md", '"q".md', "b\\s.md"]) fs.writeFileSync(path.join(r.dir, name), "u\n");
  assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }).map((l) => l.split(": ")[0]).sort(), [JSON.stringify('"q".md'), JSON.stringify("a\nb.md"), JSON.stringify("b\\s.md")].sort());
});

test("a sha256 repository is hashed with sha256", (t) => {
  const r = repo(t, { "a.sh": "t\n" }, ["--object-format=sha256"]);
  assert.deepEqual(treeChanges(r.dir, env), []);
  fs.writeFileSync(path.join(r.dir, "a.sh"), "u\n");
  assert.deepEqual(treeChanges(r.dir, env, { bytesOnly: true }).map((l) => l.replace(/ [0-9a-f]{12}$/, "")), ["a.sh: the bytes on disk are not its index blob"]);
});

test("a folder outside any repository fails closed: null, and the CLI prints a ? line and exits 2", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "tree-bytes-none-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const outside = { ...env, GIT_CEILING_DIRECTORIES: path.dirname(fs.realpathSync(dir)) };
  assert.equal(treeChanges(dir, outside), null);
  const out = spawnSync("node", [CLI, dir], { env: outside, encoding: "utf8" });
  assert.equal(out.status, 2);
  assert.match(out.stdout, /^\? git rev-parse --show-toplevel failed/);
  assert.equal(cli(dir, "--nope").status, 2);
});
