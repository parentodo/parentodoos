const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");

const { OUT, generateVectors, serialize } = require("../../scripts/tools/generate-civil-month-vectors");

test("CivilMonth/vectors.json is what the server date code gives now", () => {
  assert.ok(fs.existsSync(OUT), "vectors.json is missing. Fix: node scripts/tools/generate-civil-month-vectors.js");
  assert.equal(fs.readFileSync(OUT, "utf8"), serialize(generateVectors()),
    "vectors.json is stale. Fix: node scripts/tools/generate-civil-month-vectors.js and commit the file.");
});
