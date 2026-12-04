"use strict";
const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { isHarness } = require("./changed-paths");

const REPO = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : path.resolve(__dirname, "../../..");

// The checks.d convention lives in three places (the HARNESS rule here, run-checks.sh and changed-paths.test.js's
// JUDGED). A check run-checks.sh accepts but HARNESS misses would judge its own change in a lane push.
test("harness covers every tracked checks.d file, and a name run-checks.sh refuses is not harness", () => {
  const files = spawnSync("git", ["ls-tree", "-r", "--name-only", "HEAD", "--", "scripts/verify/checks.d"], { cwd: REPO, encoding: "utf8" }).stdout.split("\n").filter(Boolean);
  assert.ok(files.length > 30, "found only " + files.length + " checks.d files");
  for (const file of files) assert.ok(isHarness(file), file);
  for (const rel of ["scripts/verify/checks.d/100-extra.sh", "scripts/verify/checks.d/peek-new.sh", "scripts/verify/checks.d/NOTES.md"]) assert.ok(!isHarness(rel), rel);
});
