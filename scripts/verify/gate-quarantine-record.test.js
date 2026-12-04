"use strict";
// #159: a malformed quarantine registry is not evidence to warn about. It decides which script tests every gate kind
// would run, so the gate must write no tier record at all. This mirrors the t0 docs case of run-merge-gate.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { lane, git } = require("./run-merge-gate.fixture.js");

const stamp = (repo) => git(repo, "for-each-ref", "--format=%(refname)", "refs/gates/");

test("a malformed quarantine registry closes the gate record for a t0 docs landing", (t) => {
  const l = lane(t, [], {}, { extra: { "scripts/verify/run-checks.sh": "#!/bin/bash\nexit 0\n" } });
  const base = git(l.repo, "rev-parse", "dev/build");
  git(l.repo, "update-ref", "refs/remotes/origin/dev/build", base);
  git(l.repo, "checkout", "-q", "dev/build");
  fs.mkdirSync(path.join(l.repo, "scripts/verify"), { recursive: true });
  fs.writeFileSync(path.join(l.repo, "scripts/verify/flaky-quarantine.txt"), "this is not a registry line\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "chore: a malformed registry");
  fs.mkdirSync(path.join(l.repo, "docs"));
  fs.writeFileSync(path.join(l.repo, "docs/note.md"), "a note\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "docs: a direct note");
  const env = { ...l.env, PARENTODO_DEV_LOCK_PATH: path.join(l.dir, "dev-build.lock") };
  const run = spawnSync("scripts/verify/run-merge-gate.sh", ["--base", "HEAD~1"], { cwd: l.repo, env, encoding: "utf8" });
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.match(run.stderr, /the quarantine registry could not be read \(FLAKY-QUARANTINE: does not hold four non-empty tab-separated fields/);
  assert.equal(stamp(l.repo), "", "a malformed registry must not record a tier stamp");
});
