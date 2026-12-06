const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { git, run, makeRepo, scenario, record } = require("./review-receipt.fixture.js");

// The flag order the scripts parse when they read every metadata value in one git process.
const META_BATCH = ["--git-dir", "--git-common-dir", "--git-path", "info/grafts", "--is-shallow-repository"];
const isMeta = (call) => /--git-common-dir|info\/grafts|is-shallow-repository/.test(call);

// A git first on PATH that appends each call to a log before running the real one, so a flow can be held to a budget.
function countingGit(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-gitcount-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const log = path.join(dir, "calls.log");
  fs.writeFileSync(log, "");
  fs.writeFileSync(path.join(dir, "git"), '#!/bin/sh\nprintf \'%s\\n\' "$*" >> "$GITCALL_LOG"\nexec /usr/bin/git "$@"\n', { mode: 0o755 });
  return {
    env: (extra = {}) => ({ PATH: `${dir}:${process.env.PATH}`, GITCALL_LOG: log, ...extra }),
    calls: () => fs.readFileSync(log, "utf8").split("\n").filter(Boolean),
  };
}

test("the batched metadata rev-parse returns git-dir, common-dir, grafts and shallow in that order", (t) => {
  const repo = makeRepo(t);
  const batched = git(repo, "rev-parse", "--path-format=absolute", ...META_BATCH).split("\n");
  const separate = [
    git(repo, "rev-parse", "--path-format=absolute", "--git-dir"),
    git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"),
    git(repo, "rev-parse", "--path-format=absolute", "--git-path", "info/grafts"),
    git(repo, "rev-parse", "--is-shallow-repository"),
  ];
  assert.deepEqual(batched, separate);
});

test("verify reads the metadata once and stays inside the call budget", (t) => {
  const f = scenario(t, null, { "scripts/review/x.js": "// x\n" });
  const recorded = record(f.repo, `${f.base}..${f.head}`);
  assert.equal(recorded.status, 0, recorded.stderr);
  const counter = countingGit(t);
  const verified = run(f.repo, ["verify", "--base", f.base, f.head], counter.env());
  assert.equal(verified.status, 0, verified.stderr);
  const calls = counter.calls();
  assert.equal(calls.filter(isMeta).length, 1, "one git process reads every metadata value");
  assert.ok(calls.length <= 12, `verify made ${calls.length} git calls, budget 12`);
});

test("a child handed the batch (PARENTODO_GIT_META) reads no metadata from git", (t) => {
  const f = scenario(t, null, { "scripts/review/x.js": "// x\n" });
  assert.equal(record(f.repo, `${f.base}..${f.head}`).status, 0);
  const meta = git(f.repo, "rev-parse", "--path-format=absolute", ...META_BATCH);
  const counter = countingGit(t);
  const verified = run(f.repo, ["verify", "--base", f.base, f.head], counter.env({ PARENTODO_GIT_META: meta }));
  assert.equal(verified.status, 0, verified.stderr);
  assert.equal(counter.calls().filter(isMeta).length, 0, "the parent's metadata is reused, not read again");
});
