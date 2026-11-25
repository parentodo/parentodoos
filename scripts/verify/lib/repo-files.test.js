// readFile("staged") answers with the content of the index. It reads the file on disk only when git says that file is
// the indexed content: one "git show" per file made check-repo-guards.js take 14 s of a 22 s docs commit.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { readFile, listFiles } = require("./repo-files");

test("staged content comes from the index: an edit on disk, a deleted file, an untracked file and a symlink do not change it", (t) => {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-repo-files-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: repo, encoding: "utf8" }).status, 0, args.join(" "));
  const put = (file, text) => fs.writeFileSync(path.join(repo, file), text);
  git("init", "-q");
  for (const file of ["same.txt", "edited.txt", "restaged.txt", "deleted.txt"]) put(file, "committed " + file + "\n");
  fs.symlinkSync("same.txt", path.join(repo, "link.txt"));
  git("add", "-A");
  git("-c", "user.name=t", "-c", "user.email=t@example.test", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "chore: seed");
  put("restaged.txt", "staged\n");
  git("add", "restaged.txt");
  put("restaged.txt", "on disk after staging\n");
  put("edited.txt", "on disk only\n");
  put("untracked.txt", "never added\n");
  fs.rmSync(path.join(repo, "deleted.txt"));

  const staged = (file) => readFile("staged", file, repo);
  assert.equal(staged("same.txt"), "committed same.txt\n");
  assert.equal(staged("edited.txt"), "committed edited.txt\n");
  assert.equal(staged("restaged.txt"), "staged\n");
  assert.equal(staged("deleted.txt"), "committed deleted.txt\n");
  assert.equal(staged("link.txt"), "same.txt");
  assert.equal(staged("untracked.txt"), null);
  assert.equal(staged("no-such-file.txt"), null);
  assert.equal(readFile("all", "edited.txt", repo), "on disk only\n");
  assert.deepEqual(listFiles("staged", repo), ["restaged.txt"]);
});
