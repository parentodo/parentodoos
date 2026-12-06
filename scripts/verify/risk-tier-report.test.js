"use strict";
// risk-tier.js --report: the class of every tracked path under CLASS_TABLE, which no verdict reads yet, what the pin
// walk reaches, and the move candidates where the class and the walk disagree (issue #202).
const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { TOOL, gitEnv, scratch, fields } = require("./risk-tier.fixture.js");

const REACH = path.join(__dirname, "lib/pin-walk-reach.js");
// The documented pipe: node scripts/verify/lib/pin-walk-reach.js | node scripts/verify/risk-tier.js --report
function report(dir) {
  const reach = spawnSync(process.execPath, [REACH], { cwd: dir, env: gitEnv(), encoding: "utf8" });
  assert.equal(reach.status, 0, reach.stderr);
  return spawnSync(process.execPath, [TOOL, "--report"], { cwd: dir, env: gitEnv(), encoding: "utf8", input: reach.stdout });
}

const FILES = {
  "scripts/verify/run-checks.sh": "#!/usr/bin/env bash\nnode scripts/verify/judge.js\nbash scripts/tools/helper.sh\nbash scripts/dev/emulator-x.sh\n",
  "scripts/verify/checks.d/README": "checks\n",
  "scripts/verify/judge.js": "console.log(1);\n",
  "scripts/verify/orphan.js": "console.log(2);\n",
  "scripts/verify/judge.test.js": "require('./judge');\n",
  "scripts/verify/judge.fixture.js": "module.exports = {};\n",
  "scripts/release/ship.test.sh": "echo test\n",
  "scripts/tools/helper.sh": "echo help\n",
  "scripts/dev/emulator-x.sh": "echo emulator\n",
  "scripts/dev/work.sh": "echo work\n",
  "scripts/release/ship.sh": "echo ship\n",
  "scripts/AGENTS.md": "rules\n",
  "scripts/setup.sh": "echo setup\n",
  "AGENTS.md": "rules\n",
  "docs/a.md": "a\n",
  "docs/agents/claude-notes.md": "a\n",
  "functions/src/a.js": "a\n",
  ".agents/skills/formal-x/model.tla": "a\n",
  ".agents/skills/formal-x/SKILL.md": "a\n",
  ".gitattributes": "* text=auto\n",
  "package.json": "{}\n",
  "tools/x.py": "a\n",
  "weird/top.txt": "a\n",
};

test("--report gives each tracked path its class, the walk's reach and the move candidates", (t) => {
  const repo = scratch(t);
  repo.commit(FILES);
  const run = report(repo.dir);
  assert.equal(run.status, 0, run.stderr);
  const got = fields(run.stdout);
  assert.deepEqual(got.FORMAT, ["report/1"]);
  assert.deepEqual(got.PATHS, ["23"]);
  assert.deepEqual(got.PATH.sort(), [
    "app\t.agents/skills/formal-x/model.tla", "app\tfunctions/src/a.js",
    "harness\t.gitattributes", "harness\tscripts/setup.sh", "harness\tscripts/verify/checks.d/README", "harness\tscripts/verify/judge.fixture.js", "harness\tscripts/verify/judge.js",
    "harness\tscripts/verify/judge.test.js", "harness\tscripts/verify/orphan.js", "harness\tscripts/verify/run-checks.sh",
    "none\t.agents/skills/formal-x/SKILL.md", "none\tAGENTS.md", "none\tdocs/a.md", "none\tdocs/agents/claude-notes.md", "none\tpackage.json",
    "none\tscripts/AGENTS.md", "none\tscripts/dev/emulator-x.sh", "none\tscripts/dev/work.sh", "none\ttools/x.py",
    "unknown\tscripts/release/ship.sh", "unknown\tscripts/release/ship.test.sh", "unknown\tscripts/tools/helper.sh", "unknown\tweird/top.txt",
  ]);
  assert.deepEqual(got.CLASS, ["app 2", "harness 8", "none 9", "unknown 4"]);
  assert.deepEqual(got.REACHED, ["4"]);
  assert.deepEqual(got.REACHED_CLASS, ["app 0", "harness 2", "none 1", "unknown 1"]);
  assert.deepEqual(got.MOVE_PENDING, [
    "in\tnone\tscripts/dev/emulator-x.sh", "in\tunknown\tscripts/tools/helper.sh",
    "out\tharness\tscripts/setup.sh", "out\tharness\tscripts/verify/orphan.js", "out\tunknown\tscripts/release/ship.sh",
  ]);
});

test("--report puts a symlink and a letter-case clash in unknown before any folder row", (t) => {
  const repo = scratch(t);
  repo.commit({ "docs/a.md": "a\n", "scripts/verify/checks.d/README": "checks\n", "scripts/verify/run-checks.sh": "true\n" });
  const blob = repo.git("hash-object", "-w", "docs/a.md").trim();
  repo.git("update-index", "--add", "--cacheinfo", "100644," + blob + ",docs/A.md");
  repo.git("update-index", "--add", "--cacheinfo", "120000," + blob + ",docs/link.md");
  const run = report(repo.dir);
  assert.equal(run.status, 0, run.stderr);
  assert.deepEqual(fields(run.stdout).PATH.sort(), ["harness\tscripts/verify/checks.d/README", "harness\tscripts/verify/run-checks.sh", "unknown\tdocs/A.md", "unknown\tdocs/a.md", "unknown\tdocs/link.md"]);
});
