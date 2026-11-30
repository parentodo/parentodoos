#!/usr/bin/env node
"use strict";
// LOCK_HERMETIC: a test must never read this Mac's dev/build lock (/tmp/parentodo-dev-build.lock).
// A merge gate holds that lock while it runs the script tests, so a test that reads it fails the gate on a
// correct tree (K7, 2026-11-29). Two shapes did it: a test ran the shipped gate-hold-check.sh or gate-running.sh,
// which always ends in lock_checked (one line per lock, the lock of this Mac named first), and a test copied a lock
// script into a scratch tree without re-pointing its DEV_LOCK_OF_THIS_MAC line. The fix is always the same: run the
// copies that scripts/build/lib/lock-fixture.js makes (scratchLockScripts, scratchWorld, setLockOfThisMac,
// anchorEntryPoint), so the lock a test asks is a file of its own.
//
//   node scripts/verify/check-lock-hermeticity.js --staged | --all
//
// Rules over every test file under scripts/ and the two lock fixtures:
//   R1 REAL_LOCK        the literal /tmp/parentodo-dev-build.lock in a file that is not a reviewed exception.
//   R2 SHIPPED_READER   a path to gate-hold-check.sh or gate-running.sh built from a shipped root (__dirname,
//                       scriptsRoot, BUILD, VERIFY, SCRIPTS). lock-fixture.js is the one file that may name it,
//                       because it reads the text to anchor a copy and never runs the shipped script.
//   R3 UNREPOINTED_COPY a copy site (the array or copy call that names a lock script) whose function or test calls
//                       no re-point helper. A helper in another function of the same file does not excuse it.
// Limits: the scan reads lines, not values. A shipped root held in another variable, a reader name built by
// concatenation, or a copy of a lock script under a name this file does not spell is not seen. A lock script listed
// in a multi-line array, whose copy site names no script on its own line, is not seen. A test that runs the shipped
// gate-hold.sh (the process that takes the lock, not a reader) with no PARENTODO_DEV_LOCK_PATH, or a copy made
// inside a shared harness, is not seen. The scan sees the two shapes that
// made K7 and every file a person would write by copying those lines.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const lib = require("./test-hygiene-lib.js");
const { changedPaths } = require("./lib/changed-paths");

const ROOT = lib.REPO_ROOT;
const REAL_LOCK = /parentodo-dev-build\.lock/;
const READERS = ["gate-hold-check.sh", "gate-running.sh"];
const COPY_SCRIPTS = ["flock-unit.sh", "gate-hold-check.sh", "gate-hold.sh"];
const SHIPPED_ROOT = "(?:__dirname|scriptsRoot|BUILD|VERIFY|SCRIPTS)";

// A file whose only use of the real path is as a string: a classifier input, or an assertion that a helper avoids
// it. The value never becomes a path this file opens. Keyed by exact path (built with AT, so this file names no repo
// path as a bare string that the closure of 76-gate-no-skip would then follow).
const AT = (...parts) => parts.join("/");
const LOCK_FIXTURE = AT("scripts", "build", "lib", "lock-fixture.js");
const REAL_LOCK_EXCEPTIONS = {
  [LOCK_FIXTURE]: "it names the lock of this Mac as the constant that a copy's lock line is replaced with",
  [AT("scripts", "build", "lib", "flock-unit.test.js")]: "it asserts the lock of this Mac is one line lock_checked prints, and opens no path",
  [AT("scripts", "build", "lib", "test-env.test.js")]: "it asserts sealedEnv never hands a child the real path",
  [AT("scripts", "verify", "agent-command-lock.test.js")]: "the string input of the DEV-LOCK-TAMPER classifier",
  [AT("scripts", "verify", "agent-command-lock-settings.test.js")]: "the string input of the DEV-LOCK-TAMPER classifier",
};
// lock-fixture.js reads the shipped reader as text, to anchor a copy to its world. It runs no shipped script.
const READS_READER_TEXT = new Set([LOCK_FIXTURE]);
// The fixtures that hand out re-pointed copies; a copy in them is re-pointed by the helpers they call.
const FIXTURES = new Set([LOCK_FIXTURE, AT("scripts", "build", "git-hooks.fixture.js")]);
const REPOINTED = /setLockOfThisMac|asLockOfThisMac|anchorEntryPoint/;
const COPY_CALL = /(?:copyFileSync|cpSync|linkScript|linkBody)\s*\(/;
const ARRAY = /\[[^\]]*\]/;
// The start of a function, a test or an arrow: a copy is judged by the body that holds it, so a helper in another
// function of the same file does not excuse it.
const FUNCTION_START = /^\s*(?:async\s+)?function\b|^\s*(?:const|let|var)\s+[\w$]+\s*=\s*(?:async\s*)?(?:function\b|\([^)]*\)\s*=>|[\w$]+\s*=>)|^\s*(?:test|it)\(/;

const inScope = (file) => /^scripts\/.*\.test\.js$/.test(file) || FIXTURES.has(file);

// The function or test that holds each line: [start, end] pairs, a body ending at the first line that starts with "}".
function bodies(lines) {
  const out = [];
  lines.forEach((line, start) => {
    if (!FUNCTION_START.test(line)) return;
    let end = lines.length - 1;
    for (let i = start + 1; i < lines.length; i++) if (/^\}/.test(lines[i])) { end = i; break; }
    out.push([start, end]);
  });
  return out;
}

// Findings for one file's text: { file, line, rule }.
function scan(file, text) {
  const code = lib.stripComments(text);
  const lines = code.split("\n");
  const consts = {};
  for (const line of lines) {
    const m = /^\s*(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*["']([^"'\n]*)["']/.exec(line);
    if (m) consts[m[1]] = m[2];
  }
  const out = [];
  lines.forEach((line, i) => {
    const at = i + 1;
    if (REAL_LOCK.test(line) && !REAL_LOCK_EXCEPTIONS[file]) out.push({ file, line: at, rule: "REAL_LOCK" });
    if (!READS_READER_TEXT.has(file)) for (const reader of READERS) {
      if (builtFromShippedRoot(line, reader, consts)) { out.push({ file, line: at, rule: "SHIPPED_READER", reader }); break; }
    }
  });
  // A copy site that calls no re-point helper leaves the copy naming this Mac's lock. The site is the array or the
  // copy call that names a lock script, judged by the function or test that holds it: 845ecb78's
  // run-merge-gate.test.js lane() copied in a function with none, while a helper in another test excused it before.
  const spans = bodies(lines);
  lines.forEach((line, i) => {
    const script = COPY_SCRIPTS.find((name) => line.includes(name));
    if (!script || (!COPY_CALL.test(line) && !ARRAY.test(line))) return;
    const holding = spans.filter(([start, end]) => start <= i && i <= end).sort((a, b) => b[0] - a[0])[0];
    const scope = holding ? lines.slice(holding[0], holding[1] + 1).join("\n") : code;
    if (!COPY_CALL.test(scope) || REPOINTED.test(scope)) return;
    out.push({ file, line: i + 1, rule: "UNREPOINTED_COPY", script });
  });
  return out;
}

// A path to a shipped lock reader: path.join(<shipped root>, ..., "<reader>"), or path.join(<shipped root>, <ident>)
// where <ident> is a const of this file that holds the reader's relative path.
function builtFromShippedRoot(line, reader, consts) {
  const escaped = reader.replace(".", "\\.");
  if (new RegExp("path\\.(?:join|resolve)\\(\\s*" + SHIPPED_ROOT + "\\b[^)]*\"" + escaped + "\"").test(line)) return true;
  const viaIdent = new RegExp("path\\.(?:join|resolve)\\(\\s*" + SHIPPED_ROOT + "\\s*,\\s*([A-Za-z_$][\\w$]*)\\s*\\)").exec(line);
  return Boolean(viaIdent && (consts[viaIdent[1]] || "").includes(reader));
}

function message(f) {
  if (f.rule === "REAL_LOCK") {
    return "LOCK_HERMETIC: a test names this Mac's dev/build lock /tmp/parentodo-dev-build.lock at " + f.file + ":" + f.line
      + ". Fix: take a lock of the test's own with scripts/build/lib/lock-fixture.js (scratchLockScripts, scratchWorld), so a merge gate that holds the real lock does not fail the test.";
  }
  if (f.rule === "SHIPPED_READER") {
    return "LOCK_HERMETIC: a test runs the shipped " + f.reader + ", which always reads this Mac's dev/build lock, at " + f.file + ":" + f.line
      + ". Fix: run the copy that scripts/build/lib/lock-fixture.js makes (scratchWorld or scratchLockScripts), whose lock line names a scratch file, so a merge gate that holds the real lock does not fail the test.";
  }
  return "LOCK_HERMETIC: a test copies " + f.script + " without re-pointing its DEV_LOCK_OF_THIS_MAC line, so the copy reads this Mac's dev/build lock, at " + f.file + ":" + f.line
    + ". Fix: call setLockOfThisMac on the copy (and anchorEntryPoint on gate-hold-check.sh), or use scratchWorld or scratchLockScripts from scripts/build/lib/lock-fixture.js.";
}

function listFiles(mode) {
  const names = mode === "staged"
    ? changedPaths({ root: ROOT, staged: true, side: "present" })
    : execFileSync("git", ["-c", "core.quotePath=false", "ls-files", "-z"], { cwd: ROOT, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 }).split("\x00").filter(Boolean);
  return names.filter(inScope).map((file) => ({
    file,
    read: () => (mode === "staged"
      ? execFileSync("git", ["show", ":" + file], { cwd: ROOT, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 })
      : fs.readFileSync(path.join(ROOT, file), "utf8")),
  }));
}

module.exports = { scan, message, inScope, REAL_LOCK_EXCEPTIONS };

if (require.main === module) {
  const mode = process.argv[2];
  if (mode !== "--staged" && mode !== "--all") {
    console.error("usage: check-lock-hermeticity.js --staged | --all");
    process.exit(2);
  }
  const findings = listFiles(mode.slice(2)).flatMap((f) => scan(f.file, f.read()));
  for (const f of findings) console.error(message(f));
  if (findings.length) console.error("LOCK_HERMETIC: " + findings.length + " test(s) read this Mac's dev/build lock.");
  process.exitCode = findings.length ? 1 : 0;
}
