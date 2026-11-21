#!/usr/bin/env node
// RAW-XCODEBUILD: tracked scripts, tasks and project skills outside scripts/build/ must not run
// xcodebuild directly. The scripts/build wrappers copy GoogleService-Info.plist, isolate
// DerivedData and check schemes; raw calls crashed five sessions on launch. Files that still
// need a raw call are listed with a count and a reason in raw-xcodebuild-baseline.json.
//   node scripts/verify/check-raw-xcodebuild.js [--root <dir>] [--files a b ...]
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { evaluate, splitCommands } = require("./agent-command-policy");

const BASELINE = "scripts/verify/raw-xcodebuild-baseline.json";
const SCRIPT = /\.(sh|bash|zsh|rb|js|mjs|cjs|py)$|(^|\/)(Fastfile|Makefile)$/;
const SHELL = /\.(sh|bash|zsh|md)$|(^|\/)Makefile$/;
// A program call in JS, Ruby or Python: spawnSync("xcodebuild", ...), sh("xcodebuild ..."), subprocess.run(["xcodebuild", ...]).
const LANGUAGE_CALL = /\b(spawnSync|spawn|execFileSync|execFile|execSync|exec|sh|system|run|Popen|check_call|check_output)\(\s*\[?\s*["'`]xcodebuild\b/;
const ACTIONS = new Set(["build", "test", "build-for-testing", "test-without-building", "archive", "analyze", "clean"]);
// Inside a regex (awk ~ /(^|[[:space:]\/])xcodebuild(.../) the word is a pattern, not a call.
const PATTERN_WORD = /[)\]|]xcodebuild|xcodebuild[(\[]/g;

function shellHit(line) {
  const text = line.replace(PATTERN_WORD, " ");
  if (!/xcodebuild/.test(text)) return false;
  const verdict = evaluate(text);
  if (!verdict.allowed && verdict.id === "RAW-XCODEBUILD") return true;
  return splitCommands(text).some(({ tokens }) =>
    tokens.some((t, k) => k > 0 && t.split("/").pop() === "xcodebuild" && tokens.slice(k + 1).some((a) => ACTIONS.has(a))));
}

function inScope(rel) {
  if (rel.startsWith("scripts/build/") || rel.startsWith("scripts/verify/fixtures/") || /\.test\.(js|rb|sh)$/.test(rel)) return false;
  if (/^\.agents\/skills\/(verify|formal|local)-[^/]+\/.+\.md$/.test(rel)) return true;
  if (rel.startsWith(".agents/skills/") && !/^\.agents\/skills\/(verify|formal|local)-/.test(rel)) return false;
  if (rel.startsWith("docs/") || rel.startsWith(".ouroboros/") || rel.includes("/node_modules/")) return false;
  return SCRIPT.test(rel) || rel === ".vscode/tasks.json";
}

function commandsOf(rel, text) {
  const found = [];
  if (rel.endsWith(".json")) {
    let tasks = [];
    try { tasks = JSON.parse(text).tasks || []; } catch { return found; }
    for (const task of tasks) {
      const command = [task.command, ...(task.args || [])].filter(Boolean).map((a) => "'" + String(a).replace(/'/g, "") + "'").join(" ");
      if (!evaluate(command).allowed && evaluate(command).id === "RAW-XCODEBUILD") found.push(text.split("\n").findIndex((l) => l.includes('"label": ' + JSON.stringify(task.label))) + 1 || 1);
    }
    return found;
  }
  const lines = text.split("\n");
  let fenced = !rel.endsWith(".md");
  for (let i = 0; i < lines.length; i++) {
    if (rel.endsWith(".md") && /^\s*```/.test(lines[i])) { fenced = !fenced; continue; }
    if (!fenced || !/xcodebuild/.test(lines[i])) continue;
    let logical = lines[i];
    for (let j = i; /\\\s*$/.test(lines[j]) && j + 1 < lines.length; j++) logical = logical.replace(/\\\s*$/, " ") + lines[j + 1];
    if (/^\s*(#|\/\/)/.test(logical)) continue;
    const hit = SHELL.test(rel) ? shellHit(logical) : LANGUAGE_CALL.test(logical);
    if (hit) found.push(i + 1);
  }
  return found;
}

function trackedFiles(root) {
  const result = spawnSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) throw new Error("git ls-files failed in " + root);
  return result.stdout.split("\0").filter(Boolean);
}

function check(root, files) {
  const out = [];
  const baselinePath = path.join(root, BASELINE);
  const baseline = fs.existsSync(baselinePath) ? JSON.parse(fs.readFileSync(baselinePath, "utf8")).files || {} : {};
  const list = (files || trackedFiles(root)).filter(inScope);
  const counted = {};
  for (const rel of list) {
    const full = path.join(root, rel);
    if (!fs.existsSync(full) || fs.lstatSync(full).isSymbolicLink()) continue;
    const hits = commandsOf(rel, fs.readFileSync(full, "utf8"));
    counted[rel] = hits.length;
    const allowed = baseline[rel] ? baseline[rel].count : 0;
    if (hits.length > allowed) {
      out.push("RAW-XCODEBUILD: " + rel + " runs raw xcodebuild " + hits.length + " time(s), baseline " + allowed + " at " + rel + ":" + hits[0] + ". Fix: call scripts/build/xcodebuild-test.sh (named tests), scripts/build/xcodebuild-isolated.sh (a build) or scripts/local-build.sh (the gate) instead.");
    }
  }
  for (const [rel, entry] of Object.entries(baseline)) {
    if (files && !files.includes(rel)) continue;
    const now = counted[rel] || 0;
    if (now < entry.count) {
      out.push("RAW-XCODEBUILD: " + rel + " now has " + now + " raw xcodebuild call(s), below its baseline " + entry.count + " at " + BASELINE + ":1. Fix: lower files[\"" + rel + "\"].count to " + now + (now === 0 ? " (or delete the entry)" : "") + " in " + BASELINE + ".");
    }
  }
  return out;
}

module.exports = { check, commandsOf, inScope };

if (require.main === module) {
  const argv = process.argv.slice(2);
  const at = argv.indexOf("--root");
  const root = at === -1 ? path.join(__dirname, "..", "..") : path.resolve(argv[at + 1]);
  const filesAt = argv.indexOf("--files");
  const files = filesAt === -1 ? null : argv.slice(filesAt + 1);
  const violations = check(root, files);
  for (const v of violations) console.error(v);
  process.exit(violations.length ? 1 : 0);
}
