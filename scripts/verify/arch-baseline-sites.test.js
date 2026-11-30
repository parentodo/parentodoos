"use strict";

const test = require("node:test");
const assert = require("node:assert");
const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const ENTRY = path.join(__dirname, "checks.d", "32-arch-baseline-sites.sh");
const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const ARCH = "scripts/verify/checks.d/11-architecture.sh";
const cleanEnv = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_")));

/** A scratch repo with a baseline and a stand-in 11-architecture.sh that records its argument and fails. */
function scratchRepo(t, { withArch = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "baseline-sites-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) =>
    execFileSync("git", ["-c", "core.hooksPath=/dev/null", "-c", "user.name=t", "-c", "user.email=t@t", ...args], {
      cwd: root,
      env: cleanEnv,
    });
  fs.mkdirSync(path.join(root, "scripts/verify/checks.d"), { recursive: true });
  fs.mkdirSync(path.join(root, "scripts/verify/lib"));
  for (const lib of ["changed-paths.js", "select.js", "select.sh"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(root, "scripts/verify/lib", lib));
  fs.writeFileSync(path.join(root, BASELINE), '{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 2, "reason": "old"}}}}\n');
  if (withArch) {
    fs.writeFileSync(path.join(root, ARCH), '#!/usr/bin/env bash\necho "ran 11 $1"\nexit 1\n', { mode: 0o755 });
  }
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  return { root, git };
}

function run(root, mode) {
  const result = spawnSync("bash", [ENTRY, mode], { env: { ...cleanEnv, PARENTODO_CHECK_ROOT: root }, encoding: "utf8" });
  return { status: result.status, out: result.stdout + result.stderr };
}

const lowerCount = (root) =>
  fs.writeFileSync(path.join(root, BASELINE), '{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "reason": "old"}}}}\n');

// Review of 6d489a6d: a commit that only lowered a count skipped the architecture check (11 filters on Swift files).
test("a staged baseline-only change runs the architecture check on the whole tree", (t) => {
  const repo = scratchRepo(t);
  lowerCount(repo.root);
  repo.git("add", BASELINE);
  const result = run(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /^ran 11 --all$/m);
});

test("nothing staged in the baseline, and --all, leave it to 11-architecture.sh", (t) => {
  const repo = scratchRepo(t);
  assert.strictEqual(run(repo.root, "--staged").status, 0);
  assert.strictEqual(run(repo.root, "--all").status, 0);
});

test("a missing 11-architecture.sh fails with the merge fix", (t) => {
  const repo = scratchRepo(t, { withArch: false });
  lowerCount(repo.root);
  repo.git("add", BASELINE);
  const result = run(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /^ARCH_BASELINE_SITES: .* at scripts\/verify\/arch-ratchet-baseline\.json:1\. Fix: merge dev\/build/m);
});
