"use strict";
// The tools a land-ff fixture repo carries: land-ff.sh and the gate scripts it runs. fixture-copy-lists.test.js walks
// their relative requires, so a module the gate loads at start must join this map too.
const path = require("node:path");

const here = (...parts) => path.join(__dirname, ...parts);
const TOOLS = {
  "scripts/verify/land-ff.sh": here("land-ff.sh"),
  "scripts/verify/merge-gate.js": here("merge-gate.js"),
  "scripts/verify/diff-risk.js": here("diff-risk.js"),
  "scripts/verify/risk-tier.js": here("risk-tier.js"),
  "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js"),
  "scripts/verify/lib/gate-stamp.js": here("lib", "gate-stamp.js"),
  "scripts/verify/lib/impact-manifest.js": here("lib", "impact-manifest.js"),
  "scripts/verify/lib/flaky-quarantine.js": here("lib", "flaky-quarantine.js"),
};

module.exports = { TOOLS };
