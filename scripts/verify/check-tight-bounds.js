#!/usr/bin/env node
"use strict";
// TIGHT_BOUND: a gated test or script must not set a time bound so low that a slow but working run fails.
// Owner order 2026-11-26: build servers are finite and slow is normal; a slow run that passes beats a load failure
// and a rerun. A bound below its floor is refused, so a new tight bound cannot come back.
//
//   node scripts/verify/check-tight-bounds.js --staged | --all
//
// Files: test files (scripts/verify/test-hygiene-lib.js isTestFile: Swift tests, *.test.js, functions/test, the
// xctestplan) and the scripts under scripts/ (*.sh, *.js), fixtures excepted. The check sees these forms only:
//   SWIFT_TIMEOUT   Swift test "timeout: N" or "timeout: TimeInterval = N" (seconds)        floor 60 s
//   SWIFT_TIMELIMIT Swift Testing .timeLimit(.minutes(N))                                   floor 10 min
//   PLAN_ALLOWANCE  xctestplan "defaultTestExecutionTimeAllowance" / "maximum..." (seconds) floor 300 s
//   JS_TIMEOUT      JavaScript "timeout: N" or "timeoutMs = N" (milliseconds)                floor 300000 ms
//   ENV_SECONDS     a default in ${NAME:-N} (shell) or process.env.NAME || N (JavaScript), where NAME holds
//                   TIMEOUT or SECONDS (seconds)                                             floor 300 s
// A line that must stay below its floor says why in a comment on that line: "bound-ok: <reason>". Use it for a
// negative wait (success means absence, so it always runs to its end), a value that drives the timeout path of the
// test itself, and a poll interval, grace or minimum age that limits no work.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const lib = require("./test-hygiene-lib.js");

const ROOT = lib.REPO_ROOT;
const SCRIPT_PATH = /^scripts\/(?:.*\/)?[^/]+\.(?:sh|js)$/;
const MARK = /bound-ok:\s*\S/;
const git = (args) => execFileSync("git", ["-c", "core.quotePath=false", ...args], { cwd: ROOT, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });

const FORMS = [
  { id: "SWIFT_TIMEOUT", files: /\.swift$/, re: /\btimeout:\s*(?:TimeInterval\s*=\s*)?(\d+(?:\.\d+)?)(?![\w.])/g, floor: 60, unit: "s" },
  { id: "SWIFT_TIMELIMIT", files: /\.swift$/, re: /\.timeLimit\(\s*\.minutes\(\s*(\d+)\s*\)/g, floor: 10, unit: " min" },
  { id: "PLAN_ALLOWANCE", files: /\.xctestplan$/, re: /"(?:default|maximum)TestExecutionTimeAllowance"\s*:\s*(\d+)/g, floor: 300, unit: "s" },
  { id: "JS_TIMEOUT", files: /\.js$/, re: /\b(?:timeout:|timeoutMs\s*=)\s*([\d_]+)(?![\w.])/g, floor: 300000, unit: " ms" },
  { id: "ENV_SECONDS", files: /\.(?:sh|js)$/, re: /\$\{[A-Z_]*(?:TIMEOUT|SECONDS)[A-Z_]*:-(\d+)\}|process\.env\.[A-Z_]*(?:TIMEOUT|SECONDS)[A-Z_]*\s*\|\|\s*(\d+)/g, floor: 300, unit: "s" },
];

function inScope(file) {
  if (file.includes("node_modules/") || file.includes("/fixtures/")) return false;
  return lib.isTestFile(file) || SCRIPT_PATH.test(file);
}

// One finding per bound below its floor: { file, line, form, value, floor, unit }.
function scan(file, text) {
  const raw = text.split("\n");
  const code = file.endsWith(".xctestplan") ? raw : lib.stripComments(text).split("\n");
  const out = [];
  for (const form of FORMS) {
    if (!form.files.test(file)) continue;
    code.forEach((line, i) => {
      if (MARK.test(raw[i] || "")) return;
      for (const m of line.matchAll(form.re)) {
        const value = Number(String(m[1] ?? m[2]).replace(/_/g, ""));
        if (value < form.floor) out.push({ file, line: i + 1, form: form.id, value, floor: form.floor, unit: form.unit });
      }
    });
  }
  return out;
}

function listFiles(mode) {
  const names = mode === "staged"
    ? git(["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR"]).split("\x00").filter(Boolean)
    : git(["ls-files", "-z"]).split("\x00").filter(Boolean);
  return names.filter(inScope).map((file) => ({
    file,
    read: () => (mode === "staged" ? git(["show", ":" + file]) : fs.readFileSync(path.join(ROOT, file), "utf8")),
  })).filter((f) => mode === "staged" || fs.existsSync(path.join(ROOT, f.file)));
}

function message(f) {
  return "TIGHT_BOUND: " + f.form + " is " + f.value + f.unit + ", below the floor of " + f.floor + f.unit
    + " (owner order 2026-11-26: the build Macs are shared and slow is normal), at " + f.file + ":" + f.line
    + ". Fix: raise it to at least " + f.floor + f.unit + " (5 times the old value is the usual step), or wait by a stall"
    + " check that fails only when output stops. If the number is a negative wait, drives the timeout path of the test,"
    + " or is a poll interval, grace or minimum age, end the line with a comment \"bound-ok: <reason>\".";
}

module.exports = { scan, inScope, FORMS, message };

if (require.main === module) {
  const mode = process.argv[2];
  if (mode !== "--staged" && mode !== "--all") {
    console.error("usage: check-tight-bounds.js --staged | --all");
    process.exit(2);
  }
  const findings = listFiles(mode.slice(2)).flatMap((f) => scan(f.file, f.read()));
  for (const f of findings) console.error(message(f));
  if (findings.length) console.error("TIGHT_BOUND: " + findings.length + " bound(s) below their floor.");
  process.exitCode = findings.length ? 1 : 0;
}
