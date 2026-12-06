const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { fixture, lane, startTrain, approve, attestation, run, git } = require("./train.fixture.js");

// The counts this flow made once issue #184 read each value once per command, so a step that adds a git query fails
// here. Before #184 the same flow made add 48, gate 97, review 230, land 555 and close 157 calls.
const BUDGET = { add: 16, gate: 45, review: 36, land: 73, close: 70 };

// A git first on PATH that appends each call to a log before running the real one.
function countingGit(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "train-gitcount-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const log = path.join(dir, "calls.log");
  fs.writeFileSync(path.join(dir, "git"), '#!/bin/sh\nprintf \'%s\\n\' "$*" >> "$GITCALL_LOG"\nexec /usr/bin/git "$@"\n', { mode: 0o755 });
  return (f, cwd, ...argv) => {
    fs.writeFileSync(log, "");
    const result = run(cwd, argv, { ...f.env(), PATH: `${dir}:${process.env.PATH}`, GITCALL_LOG: log });
    return { ...result, calls: fs.readFileSync(log, "utf8").split("\n").filter(Boolean) };
  };
}

test("the add, gate, review, land and close flow stays inside its git call budget", (t) => {
  const f = fixture(t);
  const counted = countingGit(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  const used = {};
  const step = (name, ...argv) => {
    const r = counted(f, wt, name, ...argv);
    assert.equal(r.status, 0, name + ": " + r.stderr);
    used[name] = r.calls.length;
  };
  step("add", one.ref, "--issue", "42");
  step("gate");
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  step("review");
  step("land", "--attestation", attestation(f));
  git(f.repo, "fetch", "-q", "origin");
  git(f.repo, "merge", "--no-ff", "-q", "integ/train-T1", "-m", "chore(train): land T1");
  git(f.repo, "push", "-q", "origin", "dev/build");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: git(f.repo, "rev-parse", "HEAD") } }));
  step("close", "--pr", "7");
  for (const name of Object.keys(BUDGET)) {
    assert.ok(used[name] <= BUDGET[name], `${name} made ${used[name]} git calls, budget ${BUDGET[name]} (all: ${JSON.stringify(used)})`);
  }
});
