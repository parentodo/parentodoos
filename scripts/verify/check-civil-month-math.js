#!/usr/bin/env node
"use strict";
// CIVIL_MONTH_MATH: app code adds years and months only through parentodo-ios/Parentodo/Sources/Models/CivilMonthMath.swift.
// Foundation's date(byAdding:) clamps Feb 29 after the year and again after the month, one day earlier than the
// server (F-1). So in Sources a date(byAdding:) call may name only a literal day, week or time unit; .month, .year,
// a DateComponents value or a unit held in a variable is refused, because the check cannot see what it holds.
//   node scripts/verify/check-civil-month-math.js --staged|--all

const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const SOURCES = "parentodo-ios/Parentodo/Sources/";
const HELPER = SOURCES + "Models/CivilMonthMath.swift";
const ALLOWED_UNITS = new Set(["day", "weekOfYear", "weekOfMonth", "weekday", "hour", "minute", "second", "nanosecond"]);
const CALL = /\bdate\(\s*byAdding:\s*([^,]+?)\s*,/g;

function findViolations(text) {
  const found = [];
  for (const match of text.matchAll(CALL)) {
    const argument = match[1].replace(/\s+/g, " ");
    const unit = /^\.([A-Za-z]+)$/.exec(argument);
    if (unit && ALLOWED_UNITS.has(unit[1])) continue;
    const line = text.slice(0, match.index).split("\n").length;
    found.push({ line, argument });
  }
  return found;
}

function report(file, violations) {
  return violations.map(({ line, argument }) =>
    `CIVIL_MONTH_MATH: date(byAdding: ${argument}) adds months or years with Foundation, or a unit this check cannot see, `
    + `at ${file}:${line}. Fix: call Calendar.civilDate(byAdding:to:) or Calendar.addingCivilMonths(_:to:) from ${HELPER}; `
    + "for days or weeks write the unit itself, as in date(byAdding: .day, value: n, to: date).");
}

function sourceFiles(mode, root) {
  const args = mode === "--staged"
    ? ["diff", "--cached", "--name-only", "-z", "--diff-filter=d"]
    : ["ls-files", "-z"];
  const out = execFileSync("git", args, { cwd: root, encoding: "utf8" });
  return out.split("\0").filter((file) => file.startsWith(SOURCES) && file.endsWith(".swift") && file !== HELPER);
}

function main(argv, root) {
  const mode = argv[0];
  if (mode !== "--staged" && mode !== "--all") {
    console.error("usage: check-civil-month-math.js --staged|--all");
    return 2;
  }
  const lines = [];
  for (const file of sourceFiles(mode, root)) {
    lines.push(...report(file, findViolations(fs.readFileSync(path.join(root, file), "utf8"))));
  }
  for (const line of lines) console.log(line);
  return lines.length ? 1 : 0;
}

if (require.main === module) {
  const root = process.env.PARENTODO_CHECK_ROOT
    || execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
  process.exit(main(process.argv.slice(2), root));
}

module.exports = { findViolations, main, HELPER };
