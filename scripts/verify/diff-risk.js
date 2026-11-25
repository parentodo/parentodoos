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
const { spawnSync } = require("node:child_process");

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

const GATES = {
  docs: [],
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
    "~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit,integration,app",
    "node --test 'scripts/**/*.test.js'",
    "cd functions && npm test",
    // Offset 450 keeps the emulator suites off the build-slot offsets local-build leases, the default suite and the
    // rules (300) and lifecycle (420) suites; functions-emulator-gate.test.js checks every fixed port (firebase-tools
    // picks a free Firestore websocket port). Two runs at 450 on one Mac take turns on its emulator lease.
    "scripts/verify/run-functions-emulator-suite.sh --port-offset 450",
  ],
};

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
  return { tier, reasons, gate: GATES[tier] };
}

function changedPaths(range, cwd) {
  const result = spawnSync("git", ["diff", "--name-only", "-z", "--no-renames", range], { cwd, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) throw new Error("git diff " + range + " failed: " + result.stderr.trim());
  return result.stdout.split("\0").filter(Boolean);
}

module.exports = { classify, tierOf, changedPaths, GATES, RANK };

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
