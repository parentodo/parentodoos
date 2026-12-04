#!/usr/bin/env node
// SIMULATOR-GUARD: a tracked script that boots, installs on, launches on, records or builds for a simulator calls the
// M4 guard itself (scripts/build/lib/m4-simulator.sh or .js). A call through another guarded script does not count: the
// reader of each picker sees the guard. The check is per file, not per pick: one guard call clears every pick in the
// file, so it catches a script that never calls the guard, not a new pick added beside a guarded one.
//   node scripts/verify/check-simulator-guard.js [--root <dir>] [--files a b ...]
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const SHELL = /\.(sh|bash|zsh)$/;
const CODE = /\.(js|mjs|cjs|py|rb)$/;
const VERBS = "(boot|bootstatus|install|launch|io|spawn|openurl)";
// A simctl verb is a command only outside quotes (echo "boot one: xcrun simctl boot <udid>" is advice); a -destination
// flag counts quoted too, since wrappers compare and pass it as a string.
const QUOTED = /'[^']*'|"(?:[^"\\]|\\.)*"/g;
// Simulator.app opened with -CurrentDeviceUDID boots that device.
const SHELL_PICKS = [(line) => new RegExp(`\\bsimctl\\s+${VERBS}\\b`).test(line.replace(QUOTED, '""')), (line) => /(^|[\s"'(])-destination(["'\s=]|$)/.test(line), (line) => /-CurrentDeviceUDID\b/.test(line)];
const CODE_PICKS = [new RegExp(`simctl["'\`,\\s]+${VERBS}\\b`), /["'\`]-destination["'\`]/, /platform=iOS Simulator/, /-CurrentDeviceUDID\b/].map((re) => (line) => re.test(line));
const GUARD = /\bm4_simulator\s|\bm4_destination\s|\bm4Simulator\(|\bm4Destination\(/;

function inScope(rel) {
  if (!SHELL.test(rel) && !CODE.test(rel)) return false;
  if (/\.(test|fixture)\.[a-z]+$/.test(rel) || rel.includes("/node_modules/") || rel.startsWith("scripts/verify/fixtures/")) return false;
  if (rel.startsWith("docs/") || rel.startsWith(".ouroboros/")) return false;
  return !/^scripts\/build\/lib\/m4-simulator\.(sh|js)$/.test(rel);
}

// The 1-based line of the first simulator pick and whether a non-comment line calls the guard.
function scan(rel, text) {
  const picks = SHELL.test(rel) ? SHELL_PICKS : CODE_PICKS;
  let pick = 0;
  let guarded = false;
  text.split("\n").forEach((line, i) => {
    if (/^\s*(#|\/\/|\*)/.test(line)) return;
    if (GUARD.test(line)) guarded = true;
    if (!pick && !/generic\/platform=/.test(line) && picks.some((matches) => matches(line))) pick = i + 1;
  });
  return { pick, guarded };
}

function trackedFiles(root) {
  const result = spawnSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) throw new Error("git ls-files failed in " + root);
  return result.stdout.split("\0").filter(Boolean);
}

function check(root, files) {
  const out = [];
  for (const rel of (files || trackedFiles(root)).filter(inScope)) {
    const full = path.join(root, rel);
    if (!fs.existsSync(full) || fs.lstatSync(full).isSymbolicLink()) continue;
    const { pick, guarded } = scan(rel, fs.readFileSync(full, "utf8"));
    if (pick && !guarded) {
      out.push(`SIMULATOR-GUARD: ${rel} picks a simulator without the M4 guard, so on the M4 it could boot or test on a device other than the iPhone Duo, at ${rel}:${pick}. Fix: in shell, source scripts/build/lib/m4-simulator.sh and pass the UDID through "m4_simulator <label> <udid>" (an empty UDID becomes the Duo on the M4) or check a destination with "m4_destination <label> <destination>"; in node, use m4Simulator or m4Destination from scripts/build/lib/m4-simulator.js.`);
    }
  }
  return out;
}

module.exports = { check, scan, inScope };

if (require.main === module) {
  const args = process.argv.slice(2);
  let root = path.resolve(__dirname, "../..");
  let files = null;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--root") root = path.resolve(args[++i]);
    else if (args[i] === "--files") { files = args.slice(i + 1); break; }
    else { console.error(`SIMULATOR-GUARD: unknown argument '${args[i]}' at scripts/verify/check-simulator-guard.js:1. Fix: pass --root <dir> or --files <paths>.`); process.exit(2); }
  }
  const findings = check(root, files);
  for (const line of findings) console.error(line);
  process.exit(findings.length ? 1 : 0);
}
