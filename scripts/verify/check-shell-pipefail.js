#!/usr/bin/env node
// W1-12. A shell script that pipes one command into another reports only the last command's exit code unless it
// sets pipefail, so "xcodebuild test | tail" is green when the tests failed. Every tracked executable sh/bash
// script that runs a pipeline must set pipefail. Sourced libraries (no executable bit) follow their caller.
//
// SHELL-EARLY-EXIT. Under pipefail the other way round fails: a reader that stops early (grep -q, head, sed q, awk exit)
// closes the pipe, the producer dies of SIGPIPE (exit 141), and the pipeline is false although the text was there. On
// 2026-11-25 a lane waited with "while ps ax | grep -q run-merge-gate" and pushed beside a running gate. Every tracked
// shell file, libraries included (their callers set pipefail), is checked line by line; the rule is above
// earlyExits.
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

// SHELL-EARLY-EXIT is a token rule on lines, not a shell parser (lead call 2026-11-25: two review rounds found
// quoting, escapes and prefixes that a parser missed, and each miss fails open). Quoting is ignored and false
// positives are accepted; rewrite one as "cmd | grep x >/dev/null", or capture the output first. A line ending in
// "\", "|", "&&" or "||" goes on in the next one. A line is refused when it has a pipe ("|" or "|&", not "||") and
// - grep, egrep, fgrep or rg as a word (also \grep, /usr/bin/grep, behind command, env or NAME=value) with an option
//   token that stops at the first match anywhere on the line: -q, -l, -L, -m in any short cluster (-Eq, -qE, -m1),
//   --quiet, --silent, --max-count, --files-with-matches, --files-without-match;
// - or head as a word;
// - or sed as a word with a q or Q command (1q, '/x/q', {p;q});
// - or awk as a word with exit as a word.
// The one escape is a comment on the line: "# early-exit-ok: <reason>".
const PIPE = /(?:^|[^|])\|(?!\|)/;
// A reader word: after the start, a space, a pipe, ;, &, (, a quote, a backquote, a backslash (\grep) or a path (/usr/bin/grep).
const BEFORE = "(?:^|[\\s|;&(`'\"\\\\/])";
const AFTER = "(?=$|[\\s;&|)`'\"])";
const word = (names) => new RegExp(BEFORE + "(?:" + names + ")" + AFTER);
const EARLY_OPTION = /(?:^|[\s'"=(])(?:-[A-Za-z0-9]*[qlLm][A-Za-z0-9]*|--(?:quiet|silent|max-count|files-with-matches|files-without-match)(?:=\S*)?)(?=$|[\s;&|)'"])/;
const SED_QUIT = /(?:^|[\s'"\/;{}0-9$])[qQ][0-9]*(?=$|[\s'";}])/;
const READERS = [
  { name: "grep", test: (line) => word("grep|egrep|fgrep|rg").test(line) && EARLY_OPTION.test(line), at: word("grep|egrep|fgrep|rg") },
  { name: "head", test: (line) => word("head").test(line), at: word("head") },
  { name: "sed q", test: (line) => { const m = line.match(word("sed")); return m !== null && SED_QUIT.test(line.slice(m.index + m[0].length)); }, at: word("sed") },
  { name: "awk exit", test: (line) => word("g?awk|mawk|nawk").test(line) && word("exit").test(line), at: word("g?awk|mawk|nawk") },
];
const ESCAPE = /#\s*early-exit-ok:\s*\S/;

// Files the gate-speed lane owns until it lands, with the number of hits each has today. More hits fail the check; the
// test fails when a file has fewer, so the count shrinks when the owner fixes one.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/run-checks.sh", 1],
  ["scripts/verify/checks.d/80-commit-subject.sh", 1],
]);

// The source as logical lines: [{text, lines: [{n, text}]}], a line that ends in "\", "|", "&&" or "||" joined with
// the next.
function logicalLines(source) {
  const units = [];
  let unit = null;
  source.split("\n").forEach((text, index) => {
    unit = unit ?? { text: "", lines: [] };
    unit.lines.push({ n: index + 1, text });
    unit.text += (unit.text ? " " : "") + text;
    if (/(?:\\|\||&&)\s*$/.test(text)) return;
    units.push(unit);
    unit = null;
  });
  if (unit) units.push(unit);
  return units;
}

// [{line, reader}] for each logical line with a pipe into a reader that stops early, at the line of the reader.
function earlyExits(source) {
  const found = [];
  for (const unit of logicalLines(source)) {
    if (!PIPE.test(unit.text) || ESCAPE.test(unit.text)) continue;
    for (const reader of READERS) {
      if (!reader.test(unit.text)) continue;
      const at = unit.lines.find((line) => reader.at.test(line.text)) ?? unit.lines[0];
      found.push({ line: at.n, reader: reader.name });
    }
  }
  return found;
}

function earlyExitMessage(file, line, reader) {
  return `SHELL-EARLY-EXIT: "| ${reader}" stops reading early, so under pipefail the command before it can die of SIGPIPE and the pipeline reads false even when the text is there, at ${file}:${line}. Fix: read everything, as in cmd | grep x >/dev/null, cmd | sed -n 1p, or out="$(cmd)"; grep -q x <<<"$out"; for a running merge gate use scripts/build/gate-running.sh; a line that is safe (a false positive) ends with "# early-exit-ok: <reason>".`;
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
    if (!(library || SHELL_SHEBANG.test(source.split("\n", 1)[0]))) continue;
    const hits = earlyExits(source);
    if (hits.length <= (EARLY_EXIT_PENDING.get(file) ?? 0)) continue;
    for (const hit of hits) {
      console.log(earlyExitMessage(file, hit.line, hit.reader));
      failed += 1;
    }
  }
  return failed > 0 ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { codeOnly, firstPipeLine, violation, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING };
