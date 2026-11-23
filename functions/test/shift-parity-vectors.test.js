const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");

const { OUT, generateVectors, serialize } = require("../../scripts/tools/generate-shift-parity-vectors");

test("ShiftParity/vectors.json is what the server shift code gives now", () => {
  assert.ok(fs.existsSync(OUT), "vectors.json is missing. Fix: node scripts/tools/generate-shift-parity-vectors.js");
  const current = fs.readFileSync(OUT, "utf8");
  const regenerated = serialize(generateVectors());
  if (current === regenerated) return;
  const currentLines = current.split("\n");
  const firstDiff = regenerated.split("\n").findIndex((line, index) => line !== currentLines[index]);
  assert.fail(`vectors.json is stale from line ${firstDiff + 1} (node ${process.version}, tz ${process.versions.tz}). `
    + "Fix: node scripts/tools/generate-shift-parity-vectors.js and commit the file.");
});
