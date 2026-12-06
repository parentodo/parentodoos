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
const { git, commitFiles, record, recordSelf, sh, checkerPath, gitEnv, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// Range mode on a lane cut at the range start that merges a local dev/build ahead of origin and resolves the conflict.
const HOOKLESS = ["-c", "core.hooksPath=/dev/null"];
const short = (sha) => sha.slice(0, 12);
const checkRange = (repo, range, env = {}, flags = []) => childProcess.spawnSync("bash", [checkerPath, ...flags, range], { cwd: repo, encoding: "utf8", env: gitEnv(env) });

// code-lane changes one file (a, b and c by default) and lands on local dev/build by a fast-forward; the lane, cut at
// the range start, changes a too (or deletes the file), merges dev/build and resolves the conflict by hand, or merges it
// with -s ours. resolved null deletes the file. ownReceipt records an independent receipt of the merge itself.
const THREE = (a, b, c) => `const a = ${a};\n// 1\n// 2\n// 3\nconst b = ${b};\n// 4\n// 5\n// 6\nconst c = ${c};\n`;
function laneResolvesDevBuildConflict(t, file, resolved, { mode, codeLaneExec, codeLane = THREE(2, 2, 2), lane = THREE(3, 1, 1), ours, ownReceipt } = {}) {
  const repo = integrationRepo(t, "dev/build");
  // Keep a decomposed (NFD) path as written, as a commit made on Linux would.
  git(repo, "config", "core.precomposeunicode", "false");
  const start = commitFiles(repo, "setup", { [file]: THREE(1, 1, 1) });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "checkout", "-q", "-b", "code-lane");
  commitFiles(repo, "code-lane", { [file]: codeLane });
  if (codeLaneExec) {
    fs.chmodSync(path.join(repo, file), 0o755);
    git(repo, "add", file);
    assert.equal(sh(repo, ...HOOKLESS, "commit", "-q", "--amend", "--no-edit").status, 0);
  }
  const reviewed = git(repo, "rev-parse", "HEAD");
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  git(repo, "checkout", "-q", "-b", "fix/lane", start);
  const own = commitFiles(repo, "lane", { [file]: lane });
  assert.equal(record(repo, `${start}..${own}`, "APPROVE", ["--allow-non-head"]).status, 0);
  if (ours) {
    assert.equal(sh(repo, ...HOOKLESS, "merge", "-q", "-s", "ours", "-m", "merge dev/build into lane", "dev/build").status, 0);
  } else {
    assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge dev/build into lane", "dev/build").status, 0, "the lane conflicts on a");
    if (resolved === null) {
      fs.rmSync(path.join(repo, file), { force: true });
    } else {
      fs.writeFileSync(path.join(repo, file), resolved);
      fs.chmodSync(path.join(repo, file), mode ?? 0o644);
    }
    git(repo, "add", "-A");
    assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  }
  const merge = git(repo, "rev-parse", "HEAD");
  if (ownReceipt) assert.equal(record(repo, `${start}..${merge}`).status, 0);
  const states = { "dev/build ahead of origin": reviewed, "dev/build at origin": start, "dev/build at the merge": merge };
  return Object.entries(states).map(([when, devBuild]) => {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    return [when, checkRange(repo, `${start}..fix/lane`), merge];
  });
}

test("range mode refuses a lane merge of dev/build that keeps the conflict but drops a clean hunk or adds a mode", (t) => {
  const rows = {
    "code-lane's clean hunk b reverted": ["functions/src/c.js", THREE(3, 1, 2), {}],
    "an exec bit no parent has": ["functions/src/c.js", THREE(3, 2, 2), { mode: 0o755 }],
    "both sides' lines but an exec bit no parent has": ["functions/src/c.js", THREE(2, 2, 2).replace("const a = 2;\n", "const a = 3;\nconst a = 2;\n"), { mode: 0o755 }],
    "code-lane's exec bit, which git's merge keeps, dropped": ["functions/src/c.js", THREE(3, 2, 2), { codeLaneExec: true }],
    "the lane\'s copy whole in a decomposed (NFD) path": [`functions/src/${"가".normalize("NFD")}.js`, THREE(3, 1, 1), {}],
  };
  const problems = [];
  for (const [how, [file, resolved, options]] of Object.entries(rows)) {
    for (const [when, checked, merge] of laneResolvesDevBuildConflict(t, file, resolved, options)) {
      if (checked.status === 0 || !outputOf(checked).includes(short(merge))) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

// A merge into dev/build may resolve a conflict only by keeping every line of both sides of each conflict block.
const keepBothRefusal = (merge) => new RegExp(`must keep both sides, but ${short(merge)}`);
const ONE_SIDE_ROWS = {
  "-s ours with every dev/build change inside the conflict block": [THREE(3, 1, 1), { codeLane: THREE(2, 1, 1), ours: true }],
  "the lane's side of the block only": [THREE(3, 2, 2), {}],
  "dev/build's side of the block only": [THREE(2, 2, 2), {}],
  "a modify/delete conflict resolved with dev/build's copy": [THREE(2, 2, 2), { lane: null }],
  "a modify/delete conflict resolved by the lane's delete": [null, { lane: null }],
  "-s ours over dev/build's delete of the line the lane changes": [THREE(3, 1, 1), { codeLane: THREE(1, 1, 1).replace("const a = 1;\n", ""), ours: true }],
  "the lane's line kept over dev/build's delete of it": [THREE(3, 1, 1), { codeLane: THREE(1, 1, 1).replace("const a = 1;\n", "") }],
};

test("range mode refuses a lane merge of dev/build that keeps one side of a conflict, or a conflict with no conflict block", (t) => {
  const problems = [];
  for (const [how, [resolved, options]] of Object.entries(ONE_SIDE_ROWS)) {
    for (const [when, checked, merge] of laneResolvesDevBuildConflict(t, "functions/src/c.js", resolved, options)) {
      if (checked.status === 0 || !keepBothRefusal(merge).test(outputOf(checked))) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

test("range mode accepts a lane merge of dev/build that resolves the conflict with the conflict block's lines", (t) => {
  const both = THREE(2, 2, 2).replace("const a = 2;\n", "const a = 2;\nconst a = 3;\n");
  const rows = {
    "both sides' lines": ["functions/src/c.js", both],
    "both sides' lines, the lane's first": ["functions/src/c.js", THREE(2, 2, 2).replace("const a = 2;\n", "const a = 3;\nconst a = 2;\n")],
    "both sides' lines in a non-ASCII path": ["docs/안내.md", both],
  };
  const problems = [];
  for (const [how, [file, resolved]] of Object.entries(rows)) {
    for (const [when, checked] of laneResolvesDevBuildConflict(t, file, resolved)) {
      if (checked.status !== 0) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

// The keep-both rule only stops a lane merge from inheriting the receipt of dev/build; a receipt of the merge itself
// covers any resolution.
test("range mode accepts a lane merge of dev/build that a receipt of the merge itself covers, however it resolves the conflict", (t) => {
  const rows = { ...ONE_SIDE_ROWS, "a hand edit in the conflict block": [THREE(4, 2, 2), {}] };
  const problems = [];
  for (const [how, [resolved, options]] of Object.entries(rows)) {
    for (const [when, checked] of laneResolvesDevBuildConflict(t, "functions/src/c.js", resolved, { ...options, ownReceipt: true })) {
      if (checked.status !== 0) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

test("range mode refuses a lane merge of dev/build with a hand edit in the conflict block and no receipt of its own", (t) => {
  const problems = [];
  for (const [when, checked, merge] of laneResolvesDevBuildConflict(t, "functions/src/c.js", THREE(4, 2, 2))) {
    if (checked.status === 0 || !outputOf(checked).includes(short(merge))) problems.push(`${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
  }
  assert.deepEqual(problems, []);
});

// No single receipt covers the lane: d0..a and a..c only cover it together, as a chain of receipts would. The keep-both
// rule must refuse the merge before any receipt lookup, so no cover path can land a merge that drops dev/build's fix.
test("range mode refuses a dev/build merge that drops a dev/build fix with the keep-both reason when no single receipt covers the lane", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const d0 = commitFiles(repo, "setup", { "functions/src/z.js": THREE(1, 1, 1) });
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const a = commitFiles(repo, "lane a", { "functions/src/z.js": THREE(2, 1, 1) });
  assert.equal(record(repo, `${d0}..${a}`, "APPROVE", ["--allow-non-head"]).status, 0);
  const c = commitFiles(repo, "lane c", { "functions/src/z.js": THREE(2, 1, 2) });
  assert.equal(record(repo, `${a}..${c}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const fix = commitFiles(repo, "dev/build fixes b", { "functions/src/z.js": THREE(1, 3, 1) });
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-ff", "--no-commit", "fix/lane").status, 0, "the lane merges cleanly");
  git(repo, "checkout", "fix/lane", "--", "functions/src/z.js");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  const checked = checkRange(repo, `${fix}..dev/build`);
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), keepBothRefusal(merge));
});

// macOS sed and grep under a UTF-8 locale stop at a byte that is not UTF-8, so a path name with one must not hide a
// side the merge drops. APFS refuses such a name, so the commits are built from trees.
test("range mode refuses a lane merge of dev/build that drops a change to a path name that is not UTF-8, under a UTF-8 locale", (t) => {
  const repo = integrationRepo(t, "dev/build");
  git(repo, "checkout", "-q", "--detach");
  const plumb = (script) => {
    const result = childProcess.spawnSync("bash", ["-c", `tree() { { printf '100644 blob %s\\t%s\\n' "$(printf "$1" | git hash-object -w --stdin)" $'z\\xff.js'; [ -z "\${2:-}" ] || printf '100644 blob %s\\tb.md\\n' "$(printf "$2" | git hash-object -w --stdin)"; } | git mktree; }; ${script}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
    assert.equal(result.status, 0, `${script}: ${result.stderr}`);
    return result.stdout.trim();
  };
  const start = plumb(`git commit-tree "$(tree 'v1\\n')" -p HEAD -m setup`);
  const reviewed = plumb(`git commit-tree "$(tree 'v2\\n')" -p ${start} -m code-lane`);
  const own = plumb(`git commit-tree "$(tree 'v1\\n' 'b\\n')" -p ${start} -m lane`);
  const merge = plumb(`git commit-tree "$(tree 'v1\\n' 'b\\n')" -p ${own} -p ${reviewed} -m 'merge -s ours dev/build into lane'`);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "update-ref", "refs/heads/fix/lane", merge);
  assert.equal(record(repo, `${start}..${reviewed}`, "APPROVE", ["--allow-non-head"]).status, 0);
  assert.equal(record(repo, `${start}..${own}`, "APPROVE", ["--allow-non-head"]).status, 0);
  const problems = [];
  for (const [when, devBuild] of Object.entries({ "dev/build ahead of origin": reviewed, "dev/build at origin": start, "dev/build at the merge": merge })) {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    const checked = checkRange(repo, `${start}..fix/lane`, { LC_ALL: "en_US.UTF-8" });
    if (checked.status === 0 || !keepBothRefusal(merge).test(outputOf(checked))) problems.push(`${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
  }
  assert.deepEqual(problems, []);
});

// A modify/delete conflict keeps one side only. A marker-like line in the kept content (seven '<', not the pinned marker
// size) must not read as a conflict block and certify the merge.
test("range mode refuses a lane merge that keeps dev/build's copy of a file the lane deleted though its content holds a marker-like line", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const body = (v) => `x = ${v}\n<<<<<<< sample marker\n`;
  const start = commitFiles(repo, "setup", { "functions/src/m.js": body(1) });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "checkout", "-q", "-b", "code-lane");
  const reviewed = commitFiles(repo, "code-lane", { "functions/src/m.js": body(2) });
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  git(repo, "checkout", "-q", "-b", "fix/lane", start);
  commitFiles(repo, "lane", { "functions/src/m.js": null, "docs/b.md": "b\n" });
  assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge dev/build into lane", "dev/build").status, 0, "modify/delete conflicts");
  fs.writeFileSync(path.join(repo, "functions/src/m.js"), body(2));
  git(repo, "add", "-A");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  for (const devBuild of [reviewed, start, merge]) {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    const checked = checkRange(repo, `${start}..fix/lane`, {}, ["--explain"]);
    assert.notEqual(checked.status, 0, outputOf(checked));
    assert.ok(outputOf(checked).includes(short(merge)), outputOf(checked));
  }
});

// A CRLF file writes merge-file's separator with a trailing CR, so the pinned parse cannot read its blocks: the merge is
// refused rather than mis-certified.
test("range mode refuses a CRLF conflict rather than certify its keep-both", (t) => {
  const repo = integrationRepo(t, "dev/build");
  git(repo, "config", "core.autocrlf", "false");
  const start = commitFiles(repo, "setup", { "docs/w.txt": "a\r\nold\r\nz\r\n" });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "checkout", "-q", "-b", "code-lane");
  const reviewed = commitFiles(repo, "code-lane", { "docs/w.txt": "a\r\ncode\r\nz\r\n" });
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  git(repo, "checkout", "-q", "-b", "fix/lane", start);
  commitFiles(repo, "lane", { "docs/w.txt": "a\r\nlane\r\nz\r\n" });
  assert.equal(record(repo, `${start}..${git(repo, "rev-parse", "HEAD")}`, "APPROVE", ["--allow-non-head"]).status, 0);
  assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge dev/build into lane", "dev/build").status, 0, "the lanes conflict");
  fs.writeFileSync(path.join(repo, "docs/w.txt"), "a\r\nlane\r\ncode\r\nz\r\n");
  git(repo, "add", "-A");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  for (const devBuild of [reviewed, start, merge]) {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    const checked = checkRange(repo, `${start}..fix/lane`);
    assert.notEqual(checked.status, 0, outputOf(checked));
    assert.ok(outputOf(checked).includes(short(merge)), outputOf(checked));
  }
});

// A train merges lanes one after another on fix/train; dev/build fast-forwards to it only at the end.
function trainLanes(t, setup, lanes) {
  const repo = integrationRepo(t, "dev/build");
  if (setup) commitFiles(repo, "setup", setup);
  const start = git(repo, "rev-parse", "HEAD");
  for (const [name, files, kind] of lanes) {
    git(repo, "checkout", "-q", "-b", name, start);
    const head = commitFiles(repo, name, files);
    if (kind) assert.equal((kind === "self" ? recordSelf : record)(repo, `${start}..${head}`).status, 0);
  }
  git(repo, "checkout", "-q", "-b", "fix/train", start);
  return { repo, start };
}
function landLane(repo, name) {
  const merged = sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", `merge ${name}`, name);
  assert.equal(merged.status, 0, outputOf(merged));
}
// The verdict on start..fix/train must not depend on whether dev/build has fast-forwarded to it yet.
function trainVerdicts(repo, start) {
  const range = `${start}..fix/train`;
  const before = checkRange(repo, range);
  git(repo, "update-ref", "refs/heads/dev/build", git(repo, "rev-parse", "fix/train"));
  const after = checkRange(repo, range);
  git(repo, "update-ref", "refs/heads/dev/build", start);
  return { before, after };
}

// Two lanes each append a whole test() to one file. Git folds their shared closing "});" below the conflict block; the
// natural keep-both (both whole tests, two "});" lines) is right, so reading merge-file's diff3 sides must accept it.
test("range mode accepts a train whose two lanes append to one test file and git folds their shared closing line", (t) => {
  const base = 'const test = require("node:test");\n';
  const tx = 'test("x", () => {\n  run("x");\n});\n';
  const ty = 'test("y", () => {\n  run("y");\n});\n';
  const file = "functions/test/a.test.js";
  const { repo, start } = trainLanes(t, { [file]: base }, [
    ["lane1", { [file]: base + tx }, "independent"],
    ["lane2", { [file]: base + ty }, "independent"],
  ]);
  landLane(repo, "lane1");
  assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge lane2", "lane2").status, 0, "the lanes conflict");
  fs.writeFileSync(path.join(repo, file), base + tx + ty);
  git(repo, "add", "-A");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  for (const [when, checked] of Object.entries(trainVerdicts(repo, start))) {
    assert.equal(checked.status, 0, `${when}: ${outputOf(checked)}`);
  }
});

// Both sides hold the lane's line: git's default style trims it out of the lane side, so the diff3 side must be read.
// Every line lane2 added is in the first parent's copy, so keeping it keeps both (the d17a1f58 shape).
test("range mode accepts a train merge that keeps a lane line both sides added when git's default style trims the lane side", (t) => {
  const file = "functions/src/f.js";
  const { repo, start } = trainLanes(t, { [file]: "h\nf\n" }, [
    ["lane1", { [file]: "h\nX\nS\nf\n" }, "independent"],
    ["lane2", { [file]: "h\nS\nf\n" }, "independent"],
  ]);
  landLane(repo, "lane1");
  assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge lane2", "lane2").status, 0, "the lanes conflict");
  git(repo, "checkout", "HEAD", "--", file);
  assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
  for (const [when, checked] of Object.entries(trainVerdicts(repo, start))) {
    assert.equal(checked.status, 0, `${when}: ${outputOf(checked)}`);
  }
});

// A self receipt cannot cover a line merge that keeps_both_sides refused: its own range reads docs-only while the merge
// drops the merged lane's code change against the first parent's copy.
test("range mode refuses a self receipt of a train merge that drops the merged lane's code change (A1-self)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n", "docs/d.md": "d\n" });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
  git(repo, "checkout", "-q", "-b", "code-lane");
  const reviewed = commitFiles(repo, "code-lane", { "functions/src/c.js": "module.exports = 2;\n", "docs/d.md": "d2\n" });
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  git(repo, "checkout", "-q", "-b", "fix/lane", start);
  commitFiles(repo, "lane", { "docs/b.md": "b\n" });
  assert.equal(sh(repo, ...HOOKLESS, "merge", "-q", "--no-ff", "--no-commit", "dev/build").status, 0, "clean merge");
  git(repo, "checkout", "HEAD", "--", "functions/src/c.js");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "-m", "merge dev/build into lane").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  const self = recordSelf(repo, `${start}..${merge}`, ["--allow-non-head"]);
  assert.equal(self.status, 0, outputOf(self));
  for (const [when, devBuild] of Object.entries({ "dev/build ahead of origin": reviewed, "dev/build at origin": start, "dev/build at the merge": merge })) {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    const checked = checkRange(repo, `${start}..fix/lane`);
    assert.notEqual(checked.status, 0, `${when}: a self receipt covers a dropped code change: ${outputOf(checked)}`);
    assert.match(outputOf(checked), new RegExp(`must keep both sides, but [0-9a-f]{12} does not at functions/src/c\\.js`), `${when}: ${outputOf(checked)}`);
  }
});
