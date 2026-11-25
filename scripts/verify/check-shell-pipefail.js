#!/usr/bin/env node
// W1-12. A shell script that pipes one command into another reports only the last command's exit code unless it
// sets pipefail, so "xcodebuild test | tail" is green when the tests failed. Every tracked executable sh/bash
// script that runs a pipeline must set pipefail. Sourced libraries (no executable bit) follow their caller.
//
// SHELL-EARLY-EXIT. Under pipefail the other way round fails: a reader that stops early (grep -q, grep -m, head) closes
// the pipe, the producer dies of SIGPIPE (exit 141), and the pipeline is false although the text was there. On
// 2026-11-25 a lane waited with "while ps ax | grep -q run-merge-gate" and pushed beside a running gate. Every tracked
// shell file, libraries included (their callers set pipefail), is refused a grep/rg that stops early after a "|", and
// a "| head" at the top of a command whose status is read (if, while, until, !, && or ||; "|| true" reads nothing).
//
//   --staged   the staged executable scripts, read from the index
//   --all      every tracked executable script, read from the files of PARENTODO_CHECK_ROOT

const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

// run-checks.sh names the tree under check; by hand it is the checkout that holds this file.
const ROOT = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
const SHELL_SHEBANG = /^#!\s*(?:\/usr\/bin\/env\s+)?(?:\S*\/)?(?:ba|z)?sh\b/;
const SETS_PIPEFAIL = /(?:^|[;&(\s])set\s+(?:-[A-Za-z]*o|-[A-Za-z]+\s+-o|[^\n;]*\s-o)\s+pipefail\b/m;
const CASE_PATTERN = /(^|;;|\bin\b)\s*\(?[^\s()|;]*(?:\s*\|\s*[^\s()|;]*)+\)/g;

// Blanks comments, quoted text and here-documents, and keeps code inside $( ) even when it sits in double quotes.
// Line breaks stay, so a position in the result is the same line as in the source. A here-document start is read from
// the raw characters at the "<<" in code, so a quoted delimiter (<<'EOF', <<"EOF", <<\EOF) opens it too.
function codeOnly(source) {
  let out = "";
  const stack = [];
  const lines = source.split("\n");
  let heredocEnd = null;
  for (let n = 0; n < lines.length; n += 1) {
    const line = lines[n];
    if (heredocEnd !== null) {
      if (line.replace(/^\t+/, "") === heredocEnd) heredocEnd = null;
      out += "\n";
      continue;
    }
    let kept = "";
    let pending = null;
    for (let i = 0; i < line.length; i += 1) {
      const ch = line[i];
      const state = stack[stack.length - 1];
      if (state === "'") {
        if (ch === "'") stack.pop();
        continue;
      }
      if (ch === "\\") { i += 1; continue; }
      if (state === '"') {
        if (ch === '"') stack.pop();
        else if (ch === "$" && line[i + 1] === "(" && line[i + 2] !== "(") { stack.push("("); kept += "$("; i += 1; }
        continue;
      }
      if (ch === "'" || ch === '"') { stack.push(ch); continue; }
      if (ch === "#" && (i === 0 || /[\s;(]/.test(line[i - 1]))) break;
      if (ch === "<" && line[i + 1] === "<") {
        if (line[i + 2] === "<") { kept += "<<<"; i += 2; continue; }
        const start = line.slice(i).match(/^<<-?\s*(?:'([^']+)'|"([^"]+)"|\\?([A-Za-z_][A-Za-z0-9_]*))/);
        if (start) {
          if (pending === null) pending = start[1] ?? start[2] ?? start[3];
          kept += "<<";
          i += start[0].length - 1;
          continue;
        }
      }
      if (ch === "(") stack.push("(");
      if (ch === ")" && state === "(") stack.pop();
      kept += ch;
    }
    heredocEnd = pending;
    out += kept + "\n";
  }
  return out;
}

// The 1-based line of the first pipeline, or 0. "||", "|&" counts as a pipe, a case pattern "a|b)" does not.
function firstPipeLine(source) {
  const lines = codeOnly(source).split("\n");
  for (let n = 0; n < lines.length; n += 1) {
    const line = lines[n].replace(CASE_PATTERN, "$1").replace(/\|\|/g, "  ");
    if (line.includes("|")) return n + 1;
  }
  return 0;
}

// {line} when the script needs pipefail and lacks it, else null.
function violation(source) {
  const firstLine = source.split("\n", 1)[0];
  if (!SHELL_SHEBANG.test(firstLine)) return null;
  const line = firstPipeLine(source);
  if (line === 0 || SETS_PIPEFAIL.test(codeOnly(source))) return null;
  return { line };
}

const EARLY_GREP = /\|&?\s*(?:grep|egrep|fgrep|rg)\b([^|;&)]*)/g;
const QUIET_OPTION = /^(?:-[A-Za-z0-9]*[qm][A-Za-z0-9]*|--quiet|--silent|--max-count(?:=\S*)?)$/;
const STATUS_READ = /^\s*(?:if|elif|while|until|!)\s|&&|\|\|(?!\s*(?:true|:)\s*(?:$|[;)&|]))/;
const OR = "\x00\x00";

// Files the gate-speed lane owns until it lands; each hit there is listed in the report of fix/gate-running-helper.
const EARLY_EXIT_PENDING = new Set([
  "scripts/verify/run-checks.sh",
  "scripts/verify/checks.d/80-commit-subject.sh",
]);

function stopsEarly(args) {
  for (const word of args.trim().split(/\s+/)) {
    if (word === "--" || !word.startsWith("-")) return false;
    if (QUIET_OPTION.test(word)) return true;
  }
  return false;
}

// Parentheses open before index i of a code line, so a "| head" inside $( ) is not at the top of its command.
function depthAt(line, i) {
  let depth = 0;
  for (let k = 0; k < i; k += 1) {
    if (line[k] === "(") depth += 1;
    if (line[k] === ")" && depth > 0) depth -= 1;
  }
  return depth;
}

// [{line, reader}] for each pipe into a reader that stops early whose status the script reads.
function earlyExits(source) {
  const found = [];
  const lines = codeOnly(source).split("\n");
  let continued = false;
  for (let n = 0; n < lines.length; n += 1) {
    const line = (continued ? "| " : "") + lines[n].replace(CASE_PATTERN, "$1").split("||").join(OR);
    continued = /\|\s*$/.test(line.split(OR).join("  "));
    for (const match of line.matchAll(EARLY_GREP)) {
      if (stopsEarly(match[1])) found.push({ line: n + 1, reader: match[0].replace(/^\|&?\s*/, "").trim().split(/\s+/).slice(0, 2).join(" ") });
    }
    for (const command of line.split(/;|\bthen\b|\bdo\b|\belse\b/)) {
      const at = command.search(/\|&?\s*head\b/);
      if (at < 0 || depthAt(command, at) > 0) continue;
      if (STATUS_READ.test(command.split(OR).join("||"))) found.push({ line: n + 1, reader: "head" });
    }
  }
  return found;
}

function earlyExitMessage(file, line, reader) {
  return `SHELL-EARLY-EXIT: "| ${reader}" stops reading early, so under pipefail the command before it can die of SIGPIPE and the pipeline reads false even when the text is there, at ${file}:${line}. Fix: capture the output first and test that, as in out="$(ps ax)"; grep -q pattern <<<"$out", or [ -n "$(cmd | grep pattern)" ]; for a running merge gate use scripts/build/gate-running.sh.`;
}

function git(args) {
  return execFileSync("git", args, { cwd: ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

function trackedFiles(mode) {
  const tracked = git(["ls-files", "-s", "-z"]).split("\0").filter(Boolean)
    .filter((entry) => entry.startsWith("100"))
    .map((entry) => ({ executable: entry.startsWith("100755 "), file: entry.slice(entry.indexOf("\t") + 1) }));
  if (mode === "--all") return tracked;
  const staged = new Set(git(["diff", "--cached", "--name-only", "-z", "--diff-filter=d"]).split("\0").filter(Boolean));
  return tracked.filter((entry) => staged.has(entry.file));
}

function read(mode, file) {
  if (mode === "--staged") return git(["show", `:${file}`]);
  const full = path.join(ROOT, file);
  return fs.existsSync(full) ? fs.readFileSync(full, "utf8") : "";
}

function message(file, line) {
  return `SHELL-PIPEFAIL: the script pipes commands without pipefail, so a command that fails before the "|" still counts as success, at ${file}:${line}. Fix: add the line "set -euo pipefail" below the first line of ${file} (in a #!/bin/sh script add "set -o pipefail").`;
}

function main(argv) {
  const mode = argv[0];
  if (argv.length !== 1 || (mode !== "--staged" && mode !== "--all")) {
    console.error("usage: check-shell-pipefail.js --staged|--all");
    return 2;
  }
  let failed = 0;
  for (const { executable, file } of trackedFiles(mode)) {
    const library = /\.(?:sh|bash)$/.test(file);
    if (!executable && !library) continue;
    const source = read(mode, file);
    const found = executable ? violation(source) : null;
    if (found) {
      console.log(message(file, found.line));
      failed += 1;
    }
    if (!(library || SHELL_SHEBANG.test(source.split("\n", 1)[0])) || EARLY_EXIT_PENDING.has(file)) continue;
    for (const hit of earlyExits(source)) {
      console.log(earlyExitMessage(file, hit.line, hit.reader));
      failed += 1;
    }
  }
  return failed > 0 ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { codeOnly, firstPipeLine, violation, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING };
