"use strict";
// Differential pin: every path dev/build tracked at PIN, changed and deleted, judged by the tier tool and by the three
// classifiers it replaces (diff-risk.js tierOf, self-eligible.sh is_self_path, changed-paths.js isHarness). LISTED is
// the whole set of answers that may differ; any other difference fails.
const assert = require("node:assert/strict");
const test = require("node:test");
const { REPO, PIN, tracked, oldRules, change } = require("./risk-tier.fixture.js");
const tool = require("./risk-tier.js");

const SAME = { design: { tier: "T3", gate: "design" }, full: { tier: "T3", gate: "full" } };
const LISTED = [
  { id: "docs need a t0 stamp (no gate before)", old: "docs", rules: ["docs"], tier: "T0", gate: "t0" },
  { id: "script tests that no other file names leave the full gate", old: "full", rules: ["script-test"], tier: "T1", gate: "t1" },
  { id: "functions unit tests leave the full gate", old: "full", rules: ["fn-unit-test"], tier: "T1", gate: "t1" },
  { id: "T2_PATHS leave the full gate (the list is empty)", old: "full", rules: ["t2-script"], tier: "T2", gate: "t2" },
  { id: "a test inside a skills, hooks, .claude or .agents folder loses the self receipt", old: "full", rules: ["policy"], tier: "T3", gate: "full", selfWas: true, selfNow: false },
  { id: "a docs file with AGENTS or CLAUDE in its name is policy (docs/research/agents/managed-agents-architecture.md)", old: "docs", rules: ["policy"], tier: "T3", gate: "full", selfWas: true, selfNow: false },
  { id: "a calendar test loses the self receipt and needs the calendar gate", old: "full", rules: ["calendar"], tier: "T3", gate: "calendar", selfWas: true, selfNow: false },
  { id: "calendar code, its oracle or its fixtures need the calendar gate", old: "full", rules: ["calendar"], tier: "T3", gate: "calendar" },
  { id: "docs/policies keeps the docs tier on its own rule", old: "docs", rules: ["docs-policy"], tier: "T0", gate: "t0" },
];
// No tracked path is a test inside a policy folder, so the last LISTED row needs made-up paths to show.
const MADE_UP = ["scripts/build/hooks/pre-push.test.js", "functions/test/skills/a.test.js", "parentodo-ios/ParentodoTests/hooks/HookTests.swift"];

test("every tracked path at PIN: the tier tool and the old classifiers differ only as LISTED", (t) => {
  const old = oldRules(t);
  const files = [...tracked(PIN), ...MADE_UP.map((file) => ({ mode: "100644", path: file }))];
  const asked = old.selfAndTest(files.map((f) => f.path));
  const facts = tool.factsFor(PIN, files.map((f) => change("M", f.path, f.mode, f.mode)), REPO);
  const seen = Object.fromEntries(LISTED.map((l) => [l.id, 0]));
  const wrong = [];
  let scriptTests = 0;
  for (const file of files) {
    for (const status of ["M", "D"]) {
      const v = tool.judge([change(status, file.path, file.mode, status === "D" ? "000000" : file.mode)], facts);
      const rule = v.hits[0].rule;
      const was = { gate: old.tierOf(file.path).tier, self: file.mode !== "160000" && asked.get(file.path).self && !(status === "D" && asked.get(file.path).test) };
      const listed = LISTED.find((l) => l.old === was.gate && l.rules.includes(rule) && (l.selfWas === undefined || l.selfWas === was.self));
      const want = { ...(listed || SAME[was.gate] || { tier: "none", gate: "none" }), self: listed && listed.selfNow !== undefined ? listed.selfNow : was.self };
      if (listed && status === "M") seen[listed.id] += 1;
      if (status === "M" && /^scripts\/.*\.test\.js$/.test(file.path) && !MADE_UP.includes(file.path)) scriptTests += 1;
      const problems = [];
      if (v.tier !== want.tier || v.gate !== want.gate) problems.push("old gate " + was.gate + ", now " + v.tier + " " + v.gate);
      if ((v.receipt === "self") !== want.self) problems.push("old self " + was.self + ", now receipt " + v.receipt);
      if (v.tier !== "T3" && old.isHarness(file.path)) problems.push("a check-harness path is " + v.tier);
      if (file.path.startsWith("parentodo-ios/") && !(v.tier === "T3" && v.tokens.includes("ios"))) problems.push("an iOS path is " + v.tier + " " + v.tokens);
      if (problems.length) wrong.push(status + " " + file.path + " (" + rule + "): " + problems.join("; "));
    }
  }
  for (const [id, count] of Object.entries(seen)) t.diagnostic(count + " path(s): " + id);
  t.diagnostic("T1-free script tests: " + seen[LISTED[1].id] + " of " + scriptTests);
  assert.deepEqual(wrong.slice(0, 40), [], wrong.length + " unlisted difference(s)");
  assert.equal(seen[LISTED[4].id], MADE_UP.length, "the made-up policy tests are the only paths of their row");
  for (const l of LISTED.slice(0, 3)) assert.ok(seen[l.id] > 0, "a LISTED row no path uses is dead: " + l.id);
  assert.equal(seen[LISTED[3].id], 0);
  assert.equal(seen[LISTED[5].id], 1, "one tracked docs file has such a name");
});
