const assert = require("node:assert/strict");
const test = require("node:test");
const { parsePlan } = require("./gate-runner");

// The plan parser is pure, and it is what the AFTER order in a gate plan is read by; it lives apart so the runner's
// own test file stays inside the 600-line scripts-js budget.
test("parsePlan reads an AFTER line as the order of the STEP line above it", () => {
  const plan = parsePlan("TIER=full\nSTEP=a\nSTEP=b\nAFTER=a\nSTEP=c\n");
  assert.deepEqual(plan.steps, ["a", "b", "c"]);
  assert.deepEqual(plan.after, { b: "a" });
  assert.throws(() => parsePlan("AFTER=a\nSTEP=a\n"), /AFTER line before any STEP/);
});

test("parsePlan reads the base plan's TRACK line", () => {
  assert.equal(parsePlan("TIER=full\nTRACK=B\nSTEP=a\n").track, "B");
  assert.equal(parsePlan("TIER=full\nTRACK=A\n").track, "A");
  assert.equal(parsePlan("TIER=full\n").track, null, "a base before TRACK");
});
