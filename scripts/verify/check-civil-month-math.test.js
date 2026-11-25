const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const path = require("node:path");

const { findViolations } = require("./check-civil-month-math.js");

// Copies of the Sources files at aeabffbf, before the F-1 fix (fix/app-civil-month-math). HardcodedData.swift.txt is
// lines 136-150 of that file (categorize), so its line numbers start there.
const FIXTURES = path.join(__dirname, "fixtures", "civil-month-aeabffbf");
const lines = (name) => findViolations(fs.readFileSync(path.join(FIXTURES, name), "utf8")).map((v) => v.line);

test("aeabffbf: the three F-1 sites are refused at their lines", () => {
  assert.deepEqual(lines("DataModelSchedulePolicy.swift.txt"), [177]);
  assert.deepEqual(lines("ScheduleResolver.swift.txt"), [28]);
  assert.deepEqual(lines("ScheduleResolver+Resolution.swift.txt"), [69]);
});

test("aeabffbf: DateComponents and a unit held in a variable are refused", () => {
  assert.deepEqual(lines("ScheduleShiftReplay.swift.txt"), [45, 55, 56]);
  assert.deepEqual(lines("HardcodedData.swift.txt"), [11]);
});

test(".month and .year are refused, literal day, week and time units are not", () => {
  const text = [
    "let a = calendar.date(byAdding: .month, value: 1, to: start)",
    "let b = calendar.date(",
    "    byAdding: .year,",
    "    value: 1, to: start)",
    "let c = calendar.date(byAdding: .day, value: 1, to: start)",
    "let d = cal.date(byAdding: .weekOfYear, value: 1, to: start)",
    "let e = calendar.date(byAdding: .second, value: -1, to: start)",
    "let f = calendar.civilDate(byAdding: offset, to: start)",
  ].join("\n");
  assert.deepEqual(findViolations(text), [{ line: 1, argument: ".month" }, { line: 2, argument: ".year" }]);
});
