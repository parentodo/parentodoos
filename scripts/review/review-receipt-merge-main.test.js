const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { hooksPath, git, commit, record, commitFiles, recordSelf, sh, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// --- a merge on the integration line may not add content of its own ---

for (const integration of ["main"]) {
  for (const kind of ["self", "independent"]) {
    test(`hook: code added inside a merge of a ${kind}-receipted lane is refused on ${integration}`, (t) => {
      const repo = integrationRepo(t, integration);
      const base = git(repo, "rev-parse", "HEAD");
      git(repo, "checkout", "-q", "-b", "fix/lane");
      const laneHead = commitFiles(repo, "lane", { "docs/x.md": "# x\n" });
      assert.equal((kind === "self" ? recordSelf : record)(repo, `${base}..${laneHead}`).status, 0);
      git(repo, "checkout", "-q", integration);
      commit(repo, "integration work");
      const before = git(repo, "rev-parse", "HEAD");
      git(repo, "config", "core.hooksPath", hooksPath);

      assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
      fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
      fs.writeFileSync(path.join(repo, "functions/src/a.js"), "module.exports = 1;\n");
      git(repo, "add", "-A");
      const committed = sh(repo, "commit", "-m", "merge lane");
      assert.notEqual(committed.status, 0, "pre-commit must refuse code the merge itself adds");
      assert.match(outputOf(committed), /functions\/src\/a\.js/);
      assert.match(outputOf(committed), /resolve the conflict on the lane/);

      assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge lane").status, 0);
      const checked = checkRange(repo, `${before}..HEAD`);
      assert.notEqual(checked.status, 0, "CI check must refuse the same merge");
      assert.match(outputOf(checked), /functions\/src\/a\.js/);
    });
  }

  function conflictingLanes(t) {
    const repo = integrationRepo(t, integration);
    commitFiles(repo, "shared", { "shared.txt": "line\n" });
    const base = git(repo, "rev-parse", "HEAD");
    for (const name of ["A", "B"]) {
      git(repo, "checkout", "-q", "-b", `lane-${name}`, base);
      const head = commitFiles(repo, `lane ${name}`, { "shared.txt": `line ${name}\n` });
      assert.equal(record(repo, `${base}..${head}`).status, 0);
    }
    git(repo, "checkout", "-q", integration);
    git(repo, "config", "core.hooksPath", hooksPath);
    const mergedA = sh(repo, "merge", "--no-ff", "-m", "merge A", "lane-A");
    assert.equal(mergedA.status, 0, outputOf(mergedA));
    const before = git(repo, "rev-parse", "HEAD");
    assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge B", "lane-B").status, 0, "conflict");
    return { repo, before };
  }

  test(`hook: a conflict resolved by keeping lines from both receipted lanes passes on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line A\nline B\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.equal(committed.status, 0, outputOf(committed));
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.equal(checked.status, 0, outputOf(checked));
  });

  test(`hook: a conflict resolved with new text is refused on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line AB, rewritten\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.notEqual(committed.status, 0);
    assert.match(outputOf(committed), /shared\.txt/);
    assert.equal(sh(repo, "commit", "--no-verify", "--no-edit").status, 0);
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.notEqual(checked.status, 0);
    assert.match(outputOf(checked), /shared\.txt/);
  });
}
