"use strict";
// Issue #137: the Macs check out on a file system that ignores letter case, so docs/y/agents.md is docs/y/AGENTS.md
// there. Every classifier that names policy files must judge a case variant as the policy file it opens as.
const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { tierOf } = require("./diff-risk.js");
const { deltaForbidden } = require("./merge-gate.js");
const { isTrustPath } = require("./lib/train-manifest.js");
const { TRUST } = require("../autopilot/lib/pr-conditions.js");

const SELF_ELIGIBLE = path.join(__dirname, "..", "review", "lib", "self-eligible.sh");
const VARIANTS = ["docs/y/agents.md", "docs/Agents/x.md", "docs/x/Claude.md", ".Claude/settings.json"];
const EXACT = ["docs/c/AGENTS.md", "docs/agents/x.md", "docs/x/CLAUDE.md", ".claude/settings.json"];
const DOCS = ["docs/a.md", "docs/plans/agentsetup.md"];

function selfPaths(paths) {
  const loop = 'source "$1"; shift; for p in "$@"; do if is_self_path "$p"; then echo 1; else echo 0; fi; done';
  const r = spawnSync("bash", ["-c", loop, "case-test", SELF_ELIGIBLE, ...paths], { encoding: "utf8" });
  assert.equal(r.status, 0, r.stderr);
  const lines = r.stdout.split("\n");
  return new Map(paths.map((p, i) => [p, lines[i] === "1"]));
}

test("diff-risk gives a case variant of a policy name the full tier, and plain docs keep the docs tier", () => {
  for (const file of [...VARIANTS, ...EXACT]) assert.equal(tierOf(file).tier, "full", file);
  for (const file of DOCS) assert.equal(tierOf(file).tier, "docs", file);
});

test("is_self_path refuses a case variant of a policy name, and plain docs stay self-eligible", () => {
  const self = selfPaths([...VARIANTS, ...EXACT, ...DOCS]);
  for (const file of [...VARIANTS, ...EXACT]) assert.equal(self.get(file), false, file);
  for (const file of DOCS) assert.equal(self.get(file), true, file);
});

test("a merge-gate delta may not change a case variant of a policy name", () => {
  for (const file of [...VARIANTS, ...EXACT, "readme.md", "Glossary.md"]) {
    assert.match(deltaForbidden({ paths: [file] }) || "", /policy or agent configuration: /, file);
  }
  for (const file of DOCS) assert.equal(deltaForbidden({ paths: [file] }), null, file);
});

test("the train and the autopilot count a case variant of a trust name as a trust path", () => {
  const autopilot = (file) => TRUST.some((re) => re.test(file));
  for (const file of [...VARIANTS, ...EXACT, "readme.md", "Glossary.md", "Docs/Policies/x.md", "Scripts/x.sh", ".Agents/x.md"]) {
    assert.equal(isTrustPath(file), true, "train: " + file);
    assert.equal(autopilot(file), true, "autopilot: " + file);
  }
  for (const file of DOCS) {
    assert.equal(isTrustPath(file), false, "train: " + file);
    assert.equal(autopilot(file), false, "autopilot: " + file);
  }
});
