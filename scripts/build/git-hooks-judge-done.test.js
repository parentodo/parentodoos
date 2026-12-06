// A judge hook (pre-push, the merge branch of pre-commit, pre-merge-commit) ends 0 only when it reached its last step.
// macOS /bin/bash 3.2 enters an EXIT trap with $? = 0 after a set -u death (#139), so each case below kills a real
// hook with an unbound variable at a chosen point and expects a refusal (#188, #190 B2).
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { armedRepo, gitIn, linkBody, prePush, output, scriptsRoot, ZERO } = require("./git-hooks.fixture.js");
const { REVIEWER, AUTHOR, stampReport, laneReport, gitEnv } = require("../review/review-receipt.fixture.js");

const realHook = (name) => fs.readFileSync(path.join(scriptsRoot, "build/git-hooks", name), "utf8");

// The text with line inserted before the anchor (or after it), the anchor found by content.
function insertAt(text, anchor, line, { after = false, from = 0 } = {}) {
  const at = text.indexOf(anchor, from);
  assert.ok(at >= 0, `anchor not found: ${JSON.stringify(anchor)}`);
  const cut = after ? at + anchor.length : at;
  return text.slice(0, cut) + line + text.slice(cut);
}
// The start of the line that holds the last command before `exit 0` of the merge branch of pre-commit.
function beforeMergeExit(text) {
  const verdict = text.indexOf("judge_tools HEAD\n");
  assert.ok(verdict >= 0, "pre-commit has no judge_tools HEAD line");
  const exit = text.indexOf("\n  exit 0\n", verdict);
  assert.ok(exit >= 0, "the merge branch of pre-commit has no exit 0");
  return text.lastIndexOf("\n", exit - 1) + 1;
}
// The start of the last non-empty line.
function lastLine(text) {
  const body = text.trimEnd();
  return body.lastIndexOf("\n") + 1;
}

function replaceHook(repo, name, body) {
  const file = path.join(repo, "scripts/build/git-hooks", name);
  fs.rmSync(file);
  linkBody(file, body);
}

// The armed clone with a docs commit on dev/build that only the judge path lets through: it needs no receipt, and it
// is not on the remote dev/build, so a push of it to main or prod/build is judged.
function docsCommit(t) {
  const fixture = armedRepo(t);
  fs.mkdirSync(path.join(fixture.repo, "docs"));
  fs.writeFileSync(path.join(fixture.repo, "docs/note.md"), "a note\n");
  fixture.ok("add", "docs/note.md");
  fixture.ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "docs: a note");
  return { ...fixture, sha: fixture.ok("rev-parse", "HEAD") };
}
const pushLine = (sha, ref) => `refs/heads/dev/build ${sha} refs/heads/${ref} ${ZERO}\n`;

test("pre-push of a judged docs commit to prod/build passes when nothing dies", (t) => {
  const { repo, sha } = docsCommit(t);
  const pushed = prePush(path.join(repo, "scripts/build/git-hooks"), repo, pushLine(sha, "prod/build"));
  assert.equal(pushed.status, 0, output(pushed));
});

test("pre-push that dies of set -u in the checks after its verdict exits non-zero", (t) => {
  const { repo, sha } = docsCommit(t);
  fs.writeFileSync(path.join(repo, "scripts/build/lib/hook-slots.sh"), ': "$tail_unbound"\n');
  const pushed = prePush(path.join(repo, "scripts/build/git-hooks"), repo, pushLine(sha, "prod/build"));
  assert.match(output(pushed), /tail_unbound: unbound variable/);
  assert.notEqual(pushed.status, 0, output(pushed));
});

// The death fires on the second call of judge_tools only, the one for the second pushed ref.
// The test before the death succeeds: bash 3.2 enters the trap with the status of the last command, so a failed test
// there would hand the trap a 1 by itself.
const SECOND_CALL_DIES = '  judge_calls=$(( ${judge_calls:-0} + 1 )); if [ "$judge_calls" -ge 2 ]; then : "$second_ref_unbound"; fi\n';
for (const [where, place] of [
  ["at its start", (text) => insertAt(text, "judge_tools() {\n", SECOND_CALL_DIES, { after: true })],
  ["at its end", (text) => insertAt(text, "\n}\n", "\n" + SECOND_CALL_DIES.trimEnd(), { from: text.indexOf("judge_tools() {\n") })],
]) {
  test(`pre-push of two judged refs that dies of set -u ${where} of the second ref's judge_tools exits non-zero`, (t) => {
    const { repo, sha } = docsCommit(t);
    replaceHook(repo, "judge-tools.sh", place(realHook("judge-tools.sh")));
    const pushed = prePush(path.join(repo, "scripts/build/git-hooks"), repo, pushLine(sha, "main") + pushLine(sha, "prod/build"));
    assert.match(output(pushed), /second_ref_unbound: unbound variable/);
    assert.notEqual(pushed.status, 0, output(pushed));
  });
}

// The armed clone on main with a receipted lane, ready to merge.
function receiptedLane(t) {
  const fixture = armedRepo(t);
  const { repo, wt, ok } = fixture;
  const start = ok("rev-parse", "HEAD");
  const head = gitIn(wt).commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  fs.appendFileSync(path.join(repo, ".git/info/exclude"), "/report.md\n/lane-*.md\n");
  fs.writeFileSync(path.join(repo, "report.md"), "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n");
  stampReport(repo, head);
  const receipt = spawnSync("bash", ["scripts/review/review-receipt.sh", "record", "--range", `${start}..${head}`, "--allow-non-head",
    "--reviewer", REVIEWER, "--author", AUTHOR, "--evidence", laneReport(repo, head), "--verdict", "APPROVE", "--report", path.join(repo, "report.md")],
    { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.equal(receipt.status, 0, receipt.stderr);
  ok("checkout", "-q", "-b", "main");
  return { ...fixture, before: ok("rev-parse", "HEAD") };
}

const UNBOUND = ': "$unbound_before_done"\n';
const MERGES = {
  "pre-commit": {
    places: {
      "after its verdict copy": (text) => insertAt(text, "  judge_tools HEAD\n", "  " + UNBOUND, { after: true }),
      "before its last step": (text) => { const at = beforeMergeExit(text); return text.slice(0, at) + "  " + UNBOUND + text.slice(at); },
    },
    merge: ({ git, ok }) => {
      ok("merge", "-q", "--no-commit", "--no-ff", "fix/lane");
      return git("commit", "--no-edit");
    },
  },
  "pre-merge-commit": {
    places: {
      "after its verdict copy": (text) => insertAt(text, "judge_tools HEAD\n", UNBOUND, { after: true }),
      "before its last step": (text) => { const at = lastLine(text); return text.slice(0, at) + UNBOUND + text.slice(at); },
    },
    merge: ({ git }) => git("merge", "--no-ff", "-m", "Merge fix/lane", "fix/lane"),
  },
};

for (const [hook, { places, merge }] of Object.entries(MERGES)) {
  test(`${hook} concludes a receipted merge when nothing dies`, (t) => {
    const fixture = receiptedLane(t);
    const merged = merge(fixture);
    assert.equal(merged.status, 0, output(merged));
    assert.notEqual(fixture.ok("rev-parse", "HEAD"), fixture.before, "the merge commit exists");
  });
  for (const [where, place] of Object.entries(places)) {
    test(`${hook} that dies of set -u ${where} exits non-zero and concludes no merge`, (t) => {
      const fixture = receiptedLane(t);
      replaceHook(fixture.repo, hook, place(realHook(hook)));
      const merged = merge(fixture);
      assert.match(output(merged), /unbound_before_done: unbound variable/);
      assert.notEqual(merged.status, 0, output(merged));
      assert.equal(fixture.ok("rev-parse", "HEAD"), fixture.before, "no merge commit");
      assert.equal(fixture.git("rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "the merge is still in progress");
    });
  }
}
