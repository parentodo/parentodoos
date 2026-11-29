const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const childProcess = require("node:child_process");

// Each fixture process gets the next second as its commit date, as in review-receipt-merge.test.js.
const realSpawnSync = childProcess.spawnSync;
let fixtureSecond = 1_700_000_000;
childProcess.spawnSync = (command, args, options = {}) => {
  fixtureSecond += 1;
  const date = `@${fixtureSecond} +0000`;
  return realSpawnSync(command, args, { ...options, env: { ...(options.env ?? process.env), GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date } });
};

const test = require("node:test");
const { git, commitFiles, record, sh, checkerPath, gitEnv, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// Range mode on a lane cut at the range start that merges a local dev/build ahead of origin and resolves the conflict.
const HOOKLESS = ["-c", "core.hooksPath=/dev/null"];
const short = (sha) => sha.slice(0, 12);
const checkRange = (repo, range) => childProcess.spawnSync("bash", [checkerPath, range], { cwd: repo, encoding: "utf8", env: gitEnv() });

// code-lane changes a, b and c of one file and lands on local dev/build by a fast-forward; the lane, cut at the range
// start, changes a too, merges dev/build and resolves the conflict on a by hand.
const THREE = (a, b, c) => `const a = ${a};\n// 1\n// 2\n// 3\nconst b = ${b};\n// 4\n// 5\n// 6\nconst c = ${c};\n`;
function laneResolvesDevBuildConflict(t, file, resolved, { mode, codeLaneExec } = {}) {
  const repo = integrationRepo(t, "dev/build");
  // Keep a decomposed (NFD) path as written, as a commit made on Linux would.
  git(repo, "config", "core.precomposeunicode", "false");
  const start = commitFiles(repo, "setup", { [file]: THREE(1, 1, 1) });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "checkout", "-q", "-b", "code-lane");
  commitFiles(repo, "code-lane", { [file]: THREE(2, 2, 2) });
  if (codeLaneExec) {
    fs.chmodSync(path.join(repo, file), 0o755);
    git(repo, "add", file);
    assert.equal(sh(repo, ...HOOKLESS, "commit", "-q", "--amend", "--no-edit").status, 0);
  }
  const reviewed = git(repo, "rev-parse", "HEAD");
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  git(repo, "checkout", "-q", "-b", "lane", start);
  const own = commitFiles(repo, "lane", { [file]: THREE(3, 1, 1) });
  assert.equal(record(repo, `${start}..${own}`, "APPROVE", ["--allow-non-head"]).status, 0);
  assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge dev/build into lane", "dev/build").status, 0, "the lane conflicts on a");
  fs.writeFileSync(path.join(repo, file), resolved);
  fs.chmodSync(path.join(repo, file), mode ?? 0o644);
  git(repo, "add", file);
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  const states = { "dev/build ahead of origin": reviewed, "dev/build at origin": start, "dev/build at the merge": merge };
  return Object.entries(states).map(([when, devBuild]) => {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    return [when, checkRange(repo, `${start}..lane`), merge];
  });
}

test("range mode refuses a lane merge of dev/build that keeps the conflict but drops a clean hunk or adds a mode", (t) => {
  const rows = {
    "code-lane's clean hunk b reverted": ["functions/src/c.js", THREE(3, 1, 2), {}],
    "an exec bit no parent has": ["functions/src/c.js", THREE(3, 2, 2), { mode: 0o755 }],
    "code-lane's exec bit, which git's merge keeps, dropped": ["functions/src/c.js", THREE(3, 2, 2), { codeLaneExec: true }],
    "the lane's copy whole in a decomposed (NFD) path": [`functions/src/${"가".normalize("NFD")}.js`, THREE(3, 1, 1), {}],
  };
  const problems = [];
  for (const [how, [file, resolved, options]] of Object.entries(rows)) {
    for (const [when, checked, merge] of laneResolvesDevBuildConflict(t, file, resolved, options)) {
      if (checked.status === 0 || !outputOf(checked).includes(short(merge))) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

test("range mode accepts a lane merge of dev/build that resolves the conflict with the conflict block's lines", (t) => {
  const rows = {
    "the lane's side of the block": ["functions/src/c.js", THREE(3, 2, 2)],
    "both sides' lines": ["functions/src/c.js", THREE(2, 2, 2).replace("const a = 2;\n", "const a = 2;\nconst a = 3;\n")],
    "both sides' lines in a non-ASCII path": ["docs/안내.md", THREE(2, 2, 2).replace("const a = 2;\n", "const a = 2;\nconst a = 3;\n")],
  };
  const problems = [];
  for (const [how, [file, resolved]] of Object.entries(rows)) {
    for (const [when, checked] of laneResolvesDevBuildConflict(t, file, resolved)) {
      if (checked.status !== 0) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});
