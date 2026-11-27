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
const { git, commitFiles, record, recordSelf, mergeThroughHook, sh, checkRange, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// A train lands several lanes on integ/train one after another; dev/build fast-forwards to it only at the end.
const HOOKLESS = ["-c", "core.hooksPath=/dev/null"];
const short = (sha) => sha.slice(0, 12);

function train(t, { setup, lanes }) {
  const repo = integrationRepo(t, "dev/build");
  if (setup) commitFiles(repo, "setup", setup);
  const start = git(repo, "rev-parse", "HEAD");
  for (const [name, files, kind] of lanes) {
    git(repo, "checkout", "-q", "-b", name, start);
    const head = commitFiles(repo, name, files);
    if (kind) assert.equal((kind === "self" ? recordSelf : record)(repo, `${start}..${head}`).status, 0);
  }
  git(repo, "checkout", "-q", "-b", "integ/train", start);
  return { repo, start };
}

function land(repo, name) {
  const merged = mergeThroughHook(repo, name);
  assert.equal(merged.status, 0, outputOf(merged));
  return git(repo, "rev-parse", "HEAD");
}

// The verdict on start..train must not depend on whether dev/build has fast-forwarded to the train yet.
function checkBeforeAndAfterFastForward(repo, start) {
  const range = `${start}..integ/train`;
  const before = checkRange(repo, range);
  git(repo, "update-ref", "refs/heads/dev/build", git(repo, "rev-parse", "integ/train"));
  const after = checkRange(repo, range);
  git(repo, "update-ref", "refs/heads/dev/build", start);
  return { before, after };
}

test("range mode accepts a train of receipted lanes before dev/build moves to it", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["tests-lane", { "scripts/review/one.test.js": 'test("one", () => {});\n' }, "self"],
    ["code-lane", { "functions/src/b.js": "module.exports = 2;\n" }, "independent"],
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
  ] });
  for (const name of ["tests-lane", "code-lane", "docs-lane"]) land(repo, name);
  const { before, after } = checkBeforeAndAfterFastForward(repo, start);
  assert.equal(after.status, 0, outputOf(after));
  assert.equal(before.status, 0, outputOf(before));
});

test("range mode refuses a train whose second lane has no receipt", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
    ["bare-lane", { "functions/src/b.js": "module.exports = 2;\n" }, null],
  ] });
  land(repo, "docs-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge bare-lane", "bare-lane").status, 0);
  const bare = git(repo, "rev-parse", "HEAD");
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: bare-lane has no receipt`);
    assert.ok(outputOf(checked).includes(short(bare)), `${when}: ${outputOf(checked)}`);
  }
});

test("range mode refuses a train's second merge that adds content of its own", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
    ["tests-lane", { "scripts/review/one.test.js": 'test("one", () => {});\n' }, "self"],
  ] });
  land(repo, "docs-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-commit", "--no-ff", "tests-lane").status, 0);
  fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(repo, "functions/src/a.js"), "module.exports = 1;\n");
  git(repo, "add", "-A");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "-m", "merge tests-lane").status, 0);
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: the merge adds code of its own`);
    assert.match(outputOf(checked), /functions\/src\/a\.js/, when);
    assert.match(outputOf(checked), /resolve the conflict on the lane/, when);
  }
});

test("range mode refuses a train's self-receipted docs lane whose merge takes the lane's copy of a code file (A1)", (t) => {
  const { repo, start } = train(t, { setup: { "functions/src/c.js": "module.exports = 1;\n" }, lanes: [
    ["code-lane", { "functions/src/c.js": "module.exports = 2;\n" }, "independent"],
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
  ] });
  land(repo, "code-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-commit", "--no-ff", "docs-lane").status, 0);
  git(repo, "checkout", "docs-lane", "--", "functions/src/c.js");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "-m", "merge docs-lane").status, 0);
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: the merge lands a code revert`);
    assert.match(outputOf(checked), /independent receipt is required/, `${when}: ${outputOf(checked)}`);
    assert.ok(outputOf(checked).includes("functions/src/c.js"), `${when}: ${outputOf(checked)}`);
  }
});
