"use strict";
// Corpus pin: the first-parent merges on dev/build since 2026-11-15, frozen in fixtures/risk-tier-corpus.json with the
// tier diff-risk.js gave each one (regenerate: node scripts/verify/risk-tier.fixture.js --freeze-corpus). The tool
// judges each first_parent..merge range from git. An old full or design merge stays T3 with the same gate, an old docs
// merge becomes T0, and the only merges that leave the full gate are those whose every file is docs, a free script
// test or a functions unit test.
const assert = require("node:assert/strict");
const test = require("node:test");
const { REPO, corpus } = require("./risk-tier.fixture.js");
const tool = require("./risk-tier.js");

const T1_RULES = ["docs", "script-test", "fn-unit-test"];

test("every frozen merge keeps its gate, except docs (T0) and test-only merges (T1)", (t) => {
  const merges = corpus();
  const count = {};
  const wrong = [];
  for (const { merge, parent, old } of merges) {
    const changes = tool.changesOf(parent, merge, REPO);
    assert.ok(changes, parent + " is the first parent of " + merge);
    const v = tool.judge(changes, tool.factsFor(merge, changes, REPO));
    const key = old + " -> " + v.tier + " " + v.gate;
    count[key] = (count[key] || 0) + 1;
    const testsOnly = v.hits.every((hit) => T1_RULES.includes(hit.rule)) && v.hits.some((hit) => hit.rule !== "docs");
    // A calendar path takes the calendar gate (full plus calendar oracle tier B), a reason the frozen old tier could not
    // name: the calendar tier landed after the freeze. Only a merge whose diff hits the calendar rule may be calendar.
    const calendar = v.hits.some((hit) => hit.rule === "calendar");
    const want = { docs: "T0 t0", design: "T3 design", full: calendar ? "T3 calendar" : testsOnly ? "T1 t1" : "T3 full" }[old];
    if (v.tier + " " + v.gate !== want) wrong.push(merge.slice(0, 12) + ": old " + old + ", want " + want + ", got " + v.tier + " " + v.gate);
    if (old === "full" && testsOnly) t.diagnostic("leaves the full gate: " + merge.slice(0, 12) + " " + v.hits.map((hit) => hit.path).join(" "));
  }
  t.diagnostic(merges.length + " merges: " + Object.entries(count).sort().map(([key, n]) => n + " " + key).join("; "));
  assert.deepEqual(wrong, []);
  assert.ok(merges.length > 0);
  assert.ok(!Object.keys(count).some((key) => key.includes("T2")), "T2_PATHS is empty, so no merge is T2");
});
