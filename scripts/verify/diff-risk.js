#!/usr/bin/env node
// Classifies a diff by risk so the merge gate scales with it. Nobody is stopped from editing
// any path; the tier only decides which gate must pass before the change merges.
//   docs    docs/** outside the policy folders: no build gate (receipt rules still apply)
//   design  only screens, design system, tokens, strings, assets, render tests, Figma notes
//   full    anything else (logic, server, rules, config, scripts, policy)
// CLI:
//   node scripts/verify/diff-risk.js --range <base>..<head>   print tier, reasons and gate
//   node scripts/verify/diff-risk.js --paths a b ...           same, for a path list
"use strict";
const lister = require("./lib/changed-paths");

const DESIGN = [
  [/^parentodo-ios\/Parentodo\/Sources\/Views\//, "screen code (Views)"],
  [/^parentodo-ios\/Parentodo\/Sources\/DesignSystem\//, "design system"],
  [/^tokens\/tokens\.json$/, "design tokens"],
  [/\.xcstrings$/, "localized strings"],
  [/(^|\/)Assets\.xcassets\//, "image and color assets"],
  [/^parentodo-ios\/ParentodoTests\/RenderTests\//, "render tests"],
  [/^parentodo-ios\/ParentodoTests\/(DS[A-Za-z]*|DesignSystem[A-Za-z]*|DesignToken[A-Za-z]*)Tests\.swift$/, "design system metric tests"],
  [/^docs\/figma-(sync|screenshot)\//, "Figma notes and screenshots"],
];
const POLICY_DOCS = /^docs\/(agents|\.obsidian)\/|(^|\/)(skills|hooks|\.claude|\.agents)\/|(^|\/)(AGENTS|CLAUDE)\.md$/;
const RANK = { docs: 0, design: 1, full: 2 };

// --gate adds the merge-gate=only replay row FormalAnchorGraphReplayRest (the anchor graph shards the unit pass leaves
// out), while GATE_ANCHOR_REPLAY_PASS in scripts/build/local-build.sh is on; off by owner order 2026-11-26.
const FULL_LOCAL_BUILD_ROW = "~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit,integration,app";
// Offset 450 keeps the emulator suites off the build-slot offsets local-build leases, the default suite and the
// rules (300) and lifecycle (420) suites; functions-emulator-gate.test.js checks every fixed port (firebase-tools
// picks a free Firestore websocket port). Two runs at 450 on one Mac take turns on its emulator lease.
const FUNCTIONS_EMULATOR_ROW = "scripts/verify/run-functions-emulator-suite.sh --port-offset 450";
const CALENDAR_TIER_B_ROW = "cd functions && node test/calendar-oracle/tier-b.js";
// The functions/src files tier-b.js loads (through oracle.js), and the oracle's own code, fixtures and ledger.
const CALENDAR_PATHS = [
  /^functions\/src\/lifecycle-(dates|shift|selection|operations|retention)\.js$/,
  /^functions\/test\/calendar-oracle\//,
  /^functions\/test\/calendar-oracle-known\.json$/,
  /^parentodo-ios\/ParentodoTests\/Fixtures\/CalendarOracle\//,
  /^scripts\/tools\/calendar-oracle\//,
];
const calendarRelevant = (file) => CALENDAR_PATHS.some((pattern) => pattern.test(file));

const GATES = {
  docs: [],
  design: [
    "node scripts/tools/generate-tokens.js --check",
    "scripts/verify/check-ds-catalog.sh",
    "node scripts/verify/check-localization-tables.js",
    "scripts/verify/verify-arch.sh",
    "~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit",
  ],
  full: [
    "scripts/verify/verify-arch.sh",
    "node scripts/verify/check-formal-model.js --gate",
    FULL_LOCAL_BUILD_ROW,
    FUNCTIONS_EMULATOR_ROW,
  ],
};

// [row, selects(file)]: a row classify() adds to its tier's gate when a changed file selects it.
const SELECTED = {
  full: [[CALENDAR_TIER_B_ROW, calendarRelevant]],
};
const TIER_ROWS = Object.fromEntries(Object.entries(GATES).map(([tier, rows]) => [tier, [...rows, ...(SELECTED[tier] || []).map(([row]) => row)]]));

// A row that starts only once another row of its tier has passed (gate-runner.js); every other row starts at once.
// The emulator suite's fixed waits fail beside the unit pass's CPU load (full gates on 48d5cf18 and eb40f848).
const AFTER = {
  [FUNCTIONS_EMULATOR_ROW]: FULL_LOCAL_BUILD_ROW,
  // Tier B takes every CPU for about 11 minutes.
  [CALENDAR_TIER_B_ROW]: FUNCTIONS_EMULATOR_ROW,
};

// The AFTER entries for the rows of one gate (classify().gate). A misspelt entry would drop its order without a word, so
// an entry whose row is in no tier, or whose awaited row is missing from a tier its row is in, throws.
function afterFor(gate, gates = TIER_ROWS, after = AFTER) {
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
  return Object.fromEntries(Object.entries(after).filter(([row]) => gate.includes(row)));
}

function tierOf(file) {
  if (POLICY_DOCS.test(file)) return { tier: "full", why: "policy or agent configuration" };
  const design = DESIGN.find(([pattern]) => pattern.test(file));
  if (design) return { tier: "design", why: design[1] };
  if (file.startsWith("docs/")) return { tier: "docs", why: "documentation" };
  return { tier: "full", why: "logic, server, rules, scripts or configuration" };
}

function classify(paths) {
  let tier = "docs";
  const reasons = [];
  for (const file of paths) {
    const result = tierOf(file);
    if (result.tier === "full") reasons.push(file + ": " + result.why);
    if (RANK[result.tier] > RANK[tier]) tier = result.tier;
  }
  const selected = (SELECTED[tier] || []).filter(([, selects]) => paths.some(selects)).map(([row]) => row);
  return { tier, reasons, gate: [...GATES[tier], ...selected] };
}

function changedPaths(range, cwd) {
  return lister.changedPaths({ root: cwd, from: range });
}

module.exports = { classify, tierOf, changedPaths, afterFor, calendarRelevant, GATES, CALENDAR_TIER_B_ROW, RANK };

if (require.main === module) {
  const argv = process.argv.slice(2);
  let paths;
  if (argv[0] === "--range" && argv[1]) paths = changedPaths(argv[1].includes("...") ? argv[1] : argv[1].replace("..", "..."), process.cwd());
  else if (argv[0] === "--paths") paths = argv.slice(1);
  else {
    console.error("usage: diff-risk.js --range <base>..<head> | --paths <file>...");
    process.exit(2);
  }
  const { tier, reasons, gate } = classify(paths);
  console.log("DIFF-RISK tier=" + tier + " files=" + paths.length);
  for (const reason of reasons.slice(0, 10)) console.log("  needs the full gate: " + reason);
  for (const step of gate) console.log("  gate: " + step);
}
