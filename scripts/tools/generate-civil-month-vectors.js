#!/usr/bin/env node
"use strict";
// Writes parentodo-ios/ParentodoTests/Fixtures/CivilMonth/vectors.json: year and month additions from Feb 29 and
// month ends, with what the real server code (functions/src/lifecycle-dates.js) returns for each. The iOS side
// (CivilMonthVectorTests) runs the same inputs through the three app sites that add years and months.
//
//   node scripts/tools/generate-civil-month-vectors.js            # write the file
//   node scripts/tools/generate-civil-month-vectors.js --check    # exit 1 when the file is not what the code gives

const fs = require("node:fs");
const path = require("node:path");
const { addCalendarComponents, civilNoon, isoDateString, resolveWindow } = require("../../functions/src/lifecycle-dates");

const REPO = path.join(__dirname, "..", "..");
const OUT = path.join(REPO, "parentodo-ios", "ParentodoTests", "Fixtures", "CivilMonth", "vectors.json");
const DATES = ["2024-02-29", "2028-02-29", "2027-01-31", "2028-03-31"];
const YEARS = [-4, -1, 0, 1, 3];
const MONTHS = [-13, -1, 0, 1, 11, 12];
const DURATION_YEARS = [0, 1, 3];
const DURATION_MONTHS = [0, 1, 11];

function generateVectors() {
  const offset = [];
  const distance = [];
  const duration = [];
  for (const date of DATES) {
    for (const year of YEARS) {
      for (const month of MONTHS) {
        if (year === 0 && month === 0) continue;
        offset.push({ date, year, month, day: 3, expect: isoDateString(addCalendarComponents(civilNoon(date), { year, month, day: 3 })) });
        const window = resolveWindow(civilNoon(date), { distance: { year, month } });
        distance.push({ anchor: date, year, month, expect: window.window_start });
      }
    }
    for (const year of DURATION_YEARS) {
      for (const month of DURATION_MONTHS) {
        if (year === 0 && month === 0) continue;
        const window = resolveWindow(civilNoon(date), { distance: {}, windowDuration: { year, month } });
        duration.push({ anchor: date, year, month, expectStart: window.window_start, expectEnd: window.window_end });
      }
    }
  }
  return { offset, distance, duration };
}

function serialize({ offset, distance, duration }) {
  const rows = (list) => list.map((row) => `    ${JSON.stringify(row)}`).join(",\n");
  return [
    "{",
    '  "version": 1,',
    '  "generator": "scripts/tools/generate-civil-month-vectors.js",',
    '  "server": "functions/src/lifecycle-dates.js addCalendarComponents and resolveWindow",',
    '  "offset": [',
    rows(offset),
    "  ],",
    '  "distance": [',
    rows(distance),
    "  ],",
    '  "duration": [',
    rows(duration),
    "  ]",
    "}",
    "",
  ].join("\n");
}

if (require.main === module) {
  const text = serialize(generateVectors());
  if (process.argv.includes("--check")) {
    const current = fs.existsSync(OUT) ? fs.readFileSync(OUT, "utf8") : "";
    if (current !== text) {
      console.error(`${path.relative(REPO, OUT)} is stale. Fix: node scripts/tools/generate-civil-month-vectors.js`);
      process.exit(1);
    }
  } else {
    fs.mkdirSync(path.dirname(OUT), { recursive: true });
    fs.writeFileSync(OUT, text);
  }
}

module.exports = { OUT, generateVectors, serialize };
