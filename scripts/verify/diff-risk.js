#!/usr/bin/env node
// The rows of the design and the full merge gate, and the order between them. Which gate a diff needs is the tier
// tool's answer (scripts/verify/risk-tier.js, which merge-gate.js runs as the base of the range holds it); the
// rows of the short gates t0 to t2 live in that tool too, so the base decides them. These rows come from the lane's
// copy: a lane that adds a full-gate row needs its new row to run.
// CLI:
//   node scripts/verify/diff-risk.js --range <base>..<head>   print the plan of the range and its gate rows (for a
//                                                             person; MERGE-GATE asks merge-gate.js)
//   node scripts/verify/diff-risk.js --paths a b ...           same, for a path list taken as modified at HEAD
"use strict";
const { spawnSync } = require("node:child_process");
const path = require("node:path");

// --gate adds the anchor pass (local-build.sh): the anchor graph shards the unit pass leaves out.
const FULL_LOCAL_BUILD_ROW = "~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit,integration,app";
// Offset 450 keeps the emulator suites off the build-slot offsets local-build leases, the default suite and the
// rules (300) and lifecycle (420) suites; functions-emulator-gate.test.js checks every fixed port (firebase-tools
// picks a free Firestore websocket port). Two runs at 450 on one Mac take turns on its emulator lease.
const FUNCTIONS_EMULATOR_ROW = "scripts/verify/run-functions-emulator-suite.sh --port-offset 450";

const GATES = {
  design: [
    "node scripts/tools/generate-tokens.js --check",
    "scripts/verify/check-ds-catalog.sh",
    "node scripts/verify/check-localization-tables.js",
    "scripts/verify/verify-arch.sh",
    "~/.local/bin/buildslot scripts/local-build.sh --phase unit",
  ],
  full: [
    "scripts/verify/verify-arch.sh",
    "node scripts/verify/check-formal-model.js --gate",
    FULL_LOCAL_BUILD_ROW,
    FUNCTIONS_EMULATOR_ROW,
  ],
};

// A row that starts only once another row of its gate has passed (gate-runner.js); every other row starts at once.
// The emulator suite's fixed waits fail beside the unit pass's CPU load (full gates on 48d5cf18 and eb40f848).
const AFTER = {
  [FUNCTIONS_EMULATOR_ROW]: FULL_LOCAL_BUILD_ROW,
};

// The AFTER entries for one gate (none for a short gate, whose rows are not in GATES). A misspelt entry would drop its
// order without a word, so an entry whose row is in no gate, or whose awaited row is missing from a gate its row is
// in, throws.
function afterFor(kind, gates = GATES, after = AFTER) {
  for (const [row, awaited] of Object.entries(after)) {
    if (!Object.values(gates).some((rows) => rows.includes(row))) {
      throw new Error("diff-risk.js AFTER: '" + row + "' is not a GATES row. Fix: name the row exactly as GATES lists it.");
    }
    for (const [name, rows] of Object.entries(gates)) {
      if (rows.includes(row) && !rows.includes(awaited)) {
        throw new Error("diff-risk.js AFTER: '" + row + "' waits for '" + awaited + "', which GATES." + name + " lacks. Fix: name a row of GATES." + name + " exactly.");
      }
    }
  }
  return Object.fromEntries(Object.entries(after).filter(([row]) => (gates[kind] || []).includes(row)));
}

module.exports = { afterFor, GATES };

if (require.main === module) {
  const argv = process.argv.slice(2);
  const range = argv[0] === "--range" && /^(.+?)\.\.\.?(.+)$/.exec(argv[1] || "");
  let run;
  if (range) run = spawnSync("bash", [path.join(__dirname, "../review/lib/risk-tier.sh"), "plan", range[1], range[2]], { encoding: "utf8" });
  else if (argv[0] === "--paths" && argv.length > 1) run = spawnSync("node", [path.join(__dirname, "risk-tier.js"), "--paths", ...argv.slice(1)], { encoding: "utf8" });
  else {
    console.error("usage: diff-risk.js --range <base>..<head> | --paths <file>...");
    process.exit(2);
  }
  process.stdout.write(run.stdout || "");
  const kind = (/^GATE=(.*)$/m.exec(run.stdout || "") || [])[1];
  for (const step of GATES[kind] || []) console.log("STEP=" + step);
  process.exit(run.status === 0 && kind ? 0 : 1);
}
