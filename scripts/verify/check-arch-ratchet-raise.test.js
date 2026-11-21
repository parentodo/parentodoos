"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { raised } = require("./check-arch-ratchet-raise");

const today = fs.readFileSync(path.join(__dirname, "..", "..", "scripts/verify/arch-ratchet-baseline.json"), "utf8");
const entry = (count) => ({ count, reason: "old" });
const doc = (rules) => JSON.stringify({ rules });

// No past instance: the baseline is new in this lane. The fixtures are the two ways to cheat it.
test("a raised count fails and names the old number", () => {
  const problems = raised(doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }), doc({ NO_RAW_NOW: { "Models/A.swift": entry(3) } }));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /^ARCH_RATCHET_RAISED: .*raises Models\/A\.swift from 2 to 3.* at scripts\/verify\/arch-ratchet-baseline\.json:1\. Fix: set the count back to 2/);
});

test("a new entry fails", () => {
  const problems = raised(doc({}), doc({ CONCURRENCY_ESCAPE_HATCH: { "Models/B.swift": entry(1) } }));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /adds a new entry for Models\/B\.swift.*Fix: delete the entry/);
});

test("lowering and deleting pass", () => {
  const base = doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/C.swift": entry(1) } });
  assert.deepStrictEqual(raised(base, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } })), []);
});

test("today's baseline compared with itself passes", () => {
  assert.deepStrictEqual(raised(today, today), []);
});
