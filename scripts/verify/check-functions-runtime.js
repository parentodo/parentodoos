#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-functions-runtime.js [root]
//
// Fails unless functions/package.json engines.node is a runtime this repo deploys
// on and firebase.json declares no conflicting functions.*.runtime override.
// Exit codes are read by preflight check 22: 0 = ok, 1 = refuse, 2 = warn.

const fs = require("node:fs");
const path = require("node:path");

const SUPPORTED = ["22", "24"];

function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

function overrideRuntimes(firebase) {
  const block = firebase && firebase.functions;
  const blocks = Array.isArray(block) ? block : block ? [block] : [];
  return blocks
    .map((entry) => (entry && typeof entry === "object" ? entry.runtime : ""))
    .filter(Boolean)
    .map(String);
}

function main() {
  const root = process.argv[2] || process.cwd();
  const pkgPath = path.join(root, "functions", "package.json");
  if (!fs.existsSync(pkgPath)) {
    console.log("skip: no functions/package.json");
    return 0;
  }
  const pkg = readJson(pkgPath);
  if (!pkg) {
    console.error("[functions-runtime] ERROR: functions/package.json is not valid JSON");
    return 1;
  }
  const declared = pkg.engines && pkg.engines.node;
  const runtime = declared === undefined || declared === null ? "" : String(declared).trim();
  if (!runtime) {
    console.log("functions/package.json declares no engines.node — the deploy falls back to a default runtime");
    return 2;
  }
  const major = runtime.replace(/^nodejs/, "");
  if (!SUPPORTED.includes(major)) {
    console.error(
      `[functions-runtime] ERROR: engines.node=${runtime} is not a runtime this repo deploys on (supported: ${SUPPORTED.join(", ")}); Node 20 was decommissioned 2026-10-30`,
    );
    return 1;
  }
  const conflicts = overrideRuntimes(readJson(path.join(root, "firebase.json"))).filter(
    (value) => value.replace(/^nodejs/, "") !== major,
  );
  if (conflicts.length) {
    console.error(
      `[functions-runtime] ERROR: firebase.json declares functions.runtime=${conflicts.join(",")} but functions/package.json runs node${major}`,
    );
    return 1;
  }
  console.log(`node${major} matches the deployed runtime`);
  return 0;
}

process.exit(main());
