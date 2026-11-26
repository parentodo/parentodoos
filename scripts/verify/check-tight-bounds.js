#!/usr/bin/env node
"use strict";
// TIGHT_BOUND: a gated test or script must not set a time bound so low that a slow but working run fails.
// Owner order 2026-11-26: build servers are finite and slow is normal; a slow run that passes beats a load failure
// and a rerun. A bound below its floor is refused, so a new tight bound cannot come back.
//
//   node scripts/verify/check-tight-bounds.js --staged | --all
//
// Files: test files (scripts/verify/test-hygiene-lib.js isTestFile: Swift tests, *.test.js, functions/test, the
// xctestplan) and the scripts under scripts/ (*.sh, *.js, *.mjs, *.cjs), fixtures excepted.
// The check reads deadline sites (the SITES table below), not every number: a parameter or argument named timeout...,
// a variable named ...deadline..., a clock's now plus a Duration, DispatchTime .now() + N, Date.now() + N (JavaScript),
// SECONDS + N (shell), .timeLimit, the test plan allowance, and the default of an environment variable whose name holds
// TIMEOUT, SECONDS or _MS. The unit comes from the Duration wrapper or the name (...Ms / _MS / Milliseconds = ms,
// ...Nanoseconds = ns, ...Seconds = s); a plain JavaScript timeout is ms, a plain Swift one s. A product of literals
// (30 * 60) is multiplied out. Floors: Swift waits and deadlines 60 s, .timeLimit 10 min, everything else 300 s.
// A line that must stay below its floor says why in a comment on that line: "bound-ok: <reason>". Use it for a
// negative wait (success means absence, so it always runs to its end), a value that drives the timeout path of the
// test itself, fixture text, and a poll interval, grace or minimum age that limits no work.
//
// Limits (the check passes these; write a bound as a literal at a deadline site so it is seen):
// - a named constant or variable (const TIMEOUT_MS = 5000 ... { timeout: TIMEOUT_MS }; timeout: kShort), shorthand
//   ({ timeout }), arithmetic other than a product of literals;
// - a deadline whose variable is not named ...deadline... (let end = Date().addingTimeInterval(5)), a run-loop spin
//   (RunLoop.main.run(until: Date().addingTimeInterval(1))), Task.sleep;
// - shell timeout N, curl --max-time N, seq/until loop counts, printf limits, positional limits (run(cmd, 1500000));
// - an environment variable whose name holds none of TIMEOUT, SECONDS, _MS (${FOO_WAIT:-15});
// - an environment value set as a string or a shell prefix, not as a default (a test's env object
//   { BUILD_SLOT_WAIT_SECONDS: "10" }, FOO_TIMEOUT=5 bash x.sh; review r2 found one at build-slot.test.js:1280);
// - loop counts that stand for time (0..<600 with a sleep inside).
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const lib = require("./test-hygiene-lib.js");
const { changedPaths } = require("./lib/changed-paths");

const ROOT = lib.REPO_ROOT;
const SCRIPT_PATH = /^scripts\/(?:.*\/)?[^/]+\.(?:sh|[mc]?js)$/;
const MARK = /bound-ok:\s*\S/;
const git = (args) => execFileSync("git", ["-c", "core.quotePath=false", ...args], { cwd: ROOT, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });

// A literal: digits with _ separators, an optional fraction or exponent, and an optional product (30 * 60).
// Swift adds a Duration wrapper: .seconds(N), .milliseconds(N), .minutes(N), .nanoseconds(N).
const SWIFT_SCALE = { seconds: 1, milliseconds: 1e-3, minutes: 60, nanoseconds: 1e-9 };
const num = (s) => String(s).split("*").reduce((p, f) => p * Number(f.trim().replace(/_/g, "")), 1);
// The unit a name states: ...Ms / ..._MS / ...Milliseconds -> ms, ...Nanoseconds -> ns, ...Seconds -> s.
function nameScale(name, fallback) {
  if (/(?:Ms|_MS|Milliseconds)$/.test(name || "")) return 1e-3;
  if (/Nanoseconds$/.test(name || "")) return 1e-9;
  if (/(?:Seconds|_SECONDS|Secs?)$/.test(name || "")) return 1;
  return fallback;
}
const swiftSeconds = (unit, lit, fallback) => (unit ? SWIFT_SCALE[unit] : fallback) * num(lit);

// A deadline site is a place where a literal is a time bound: a parameter or argument named timeout..., a variable
// named ...deadline..., a deadline built from a clock's now, a Swift Testing time limit, the test plan allowance, a
// default of a TIMEOUT / SECONDS / _MS environment variable. One table; each row names its files, its floor in seconds
// and how its match turns into seconds.
const SITES = [
  { id: "SWIFT_TIMEOUT", files: /\.swift$/, floor: 60,
    re: /\b(timeout\w*)\s*:\s*(?:[\w.]+\s*=\s*)?(?:\.(seconds|milliseconds|minutes|nanoseconds)\(\s*)?(-?[\d_]+(?:\.\d+)?(?:e\d+)?(?:\s*\*\s*[\d_]+(?:\.\d+)?)*)(?![\w.])/g,
    seconds: (m) => swiftSeconds(m[2], m[3], nameScale(m[1], 1)) },
  { id: "SWIFT_DEADLINE", files: /\.swift$/, floor: 60,
    re: /\b(?:\w*[dD]eadline\w*)\s*(?::\s*[\w.]+\s*)?=\s*[^=\n]*?(?:advanced\(by:\s*|\+\s*|addingTimeInterval\(\s*)(?:\.(seconds|milliseconds|minutes|nanoseconds)\(\s*)?(-?[\d_]+(?:\.\d+)?(?:e\d+)?(?:\s*\*\s*[\d_]+(?:\.\d+)?)*)(?![\w.])/g,
    seconds: (m) => swiftSeconds(m[1], m[2], 1) },
  { id: "SWIFT_CLOCK_NOW", files: /\.swift$/, floor: 60,
    re: /\bnow(?:\(\))?(?:\s*\+\s*|\.advanced\(by:\s*)\.(seconds|milliseconds|minutes|nanoseconds)\(\s*(-?[\d_]+(?:\.\d+)?(?:\s*\*\s*[\d_]+)*)|\.now\(\)\s*\+\s*(?:\.(seconds|milliseconds)\(\s*)?(-?[\d_]+(?:\.\d+)?(?:\s*\*\s*[\d_]+)*)/g,
    seconds: (m) => (m[2] !== undefined ? swiftSeconds(m[1], m[2], 1) : swiftSeconds(m[3], m[4], 1)) },
  { id: "SWIFT_TIMELIMIT", files: /\.swift$/, floor: 600,
    re: /\.timeLimit\(\s*\.minutes\(\s*(\d+)\s*\)/g, seconds: (m) => 60 * num(m[1]) },
  { id: "PLAN_ALLOWANCE", files: /\.xctestplan$/, floor: 300,
    re: /"(?:default|maximum)TestExecutionTimeAllowance"\s*:\s*(\d+)/g, seconds: (m) => num(m[1]) },
  { id: "JS_TIMEOUT", files: /\.[mc]?js$/, floor: 300, skipZero: true,
    re: /\b(\w*[tT]imeout\w*)\s*(?::|=(?!=))\s*(-?[\d_]+(?:\.\d+)?(?:e\d+)?(?:\s*\*\s*[\d_]+(?:\.\d+)?)*)(?![\w.\/])|\.timeout\(\s*([\d_]+(?:e\d+)?(?:\s*\*\s*[\d_]+)*)/g,
    seconds: (m) => (m[3] !== undefined ? num(m[3]) / 1000 : nameScale(m[1], 1e-3) * num(m[2])) },
  { id: "JS_DEADLINE", files: /\.[mc]?js$/, floor: 300,
    re: /\bDate\.now\(\)\s*\+\s*([\d_]+(?:e\d+)?(?:\s*\*\s*[\d_]+)*)(?![\w.])/g, seconds: (m) => num(m[1]) / 1000 },
  { id: "ENV_DEFAULT", files: /\.(?:sh|[mc]?js)$/, floor: 300,
    re: /\$\{([A-Z_]*(?:TIMEOUT|SECONDS|_MS)[A-Z_]*):[-=]([\d_]+)\}|process\.env\.([A-Z_]*(?:TIMEOUT|SECONDS|_MS)[A-Z_]*)\s*(?:\|\||\?\?)\s*([\d_]+(?:e\d+)?(?:\s*\*\s*[\d_]+)*)/g,
    seconds: (m) => (m[1] ? nameScale(m[1], 1) * num(m[2]) : nameScale(m[3], 1) * num(m[4])) },
  { id: "SHELL_DEADLINE", files: /\.sh$/, floor: 300,
    re: /\bSECONDS\s*\+\s*(\d+)(?![\w.])/g, seconds: (m) => num(m[1]) },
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
  for (const site of SITES) {
    if (!site.files.test(file)) continue;
    code.forEach((line, i) => {
      if (MARK.test(raw[i] || "")) return;
      for (const m of line.matchAll(site.re)) {
        const seconds = site.seconds(m);
        if (site.skipZero && seconds === 0) continue;
        if (Math.abs(seconds) < site.floor) out.push({ file, line: i + 1, form: site.id, text: m[0].trim(), seconds, floor: site.floor });
      }
    });
  }
  return out;
}

function listFiles(mode) {
  const names = mode === "staged"
    ? changedPaths({ root: ROOT, staged: true, side: "present" })
    : git(["ls-files", "-z"]).split("\x00").filter(Boolean);
  return names.filter(inScope).map((file) => ({
    file,
    read: () => (mode === "staged" ? git(["show", ":" + file]) : fs.readFileSync(path.join(ROOT, file), "utf8")),
  })).filter((f) => mode === "staged" || fs.existsSync(path.join(ROOT, f.file)));
}

const say = (s) => (s >= 60 && s % 60 === 0 ? s / 60 + " min" : +s.toPrecision(6) + " s");
function message(f) {
  return "TIGHT_BOUND: " + f.form + " " + JSON.stringify(f.text) + " is " + say(f.seconds) + ", below the floor of " + say(f.floor)
    + " (owner order 2026-11-26: the build Macs are shared and slow is normal), at " + f.file + ":" + f.line
    + ". Fix: raise it to at least " + say(f.floor) + " (5 times the old value is the usual step), or wait by a stall"
    + " check that fails only when output stops. If the number is a negative wait, drives the timeout path of the test,"
    + " or is a poll interval, grace or minimum age, end the line with a comment \"bound-ok: <reason>\".";
}

module.exports = { scan, inScope, SITES, message };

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
