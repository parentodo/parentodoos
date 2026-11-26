// todo-created-by round 2: every iOS integration suite runs the OQ2 behaviour backstop
// (ParentodoTests/Integration/TodoCreatorScan.swift), so a Todo created without created_by_member_id fails the test
// that created it. A new suite without the trait fails here.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const DIR = path.resolve(__dirname, "../../parentodo-ios/ParentodoTests/Integration");

test("every integration @Suite carries .todoCreatorScan", () => {
  const missing = [];
  for (const name of fs.readdirSync(DIR).filter((entry) => entry.endsWith(".swift"))) {
    const text = fs.readFileSync(path.join(DIR, name), "utf8");
    const suites = text.match(/@Suite\([^\n]*/g) || [];
    if (/@Test\b/.test(text) && suites.length === 0) missing.push(`${name}: @Test without @Suite`);
    for (const suite of suites) if (!suite.includes(".todoCreatorScan")) missing.push(`${name}: ${suite.slice(0, 80)}`);
  }
  assert.deepEqual(missing, [], "add .todoCreatorScan to the @Suite traits");
});
