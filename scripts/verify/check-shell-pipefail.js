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

// SHELL-EARLY-EXIT is a token rule on pipelines, not a shell parser (lead call 2026-11-25: review rounds found
// quoting, escapes and prefixes that a parser missed, and each miss fails open). The readers ignore quoting and accept
// false positives; rewrite one so it reads all input ("cmd | grep x >/dev/null", "cmd | sed -n 1p", "awk '!f && /x/ {
// print; f = 1 }'", or capture the output first), or end the reader's own line with "# early-exit-ok: <reason>" (a
// comment outside quotes, with no quote in the reason).
// 1. A pipeline is one unit: a line goes on after a trailing \, |, && or || (trailing comment removed), before a line
//    that starts with | or &&, inside an open quote, across blank lines, comment lines and here-document bodies, and
//    through a { } ( ) group or a while, until, for, select, if or case that a pipe feeds, to its close. Quotes and
//    comments are read only to find where a unit ends and which lines are here-document bodies.
// 2. A unit with a pipe ("|" or "|&", not "||") is refused when it has
//    - grep in any spelling (\grep, /usr/bin/grep, ggrep, egrep, fgrep, rg, behind any prefix word) followed, in its
//      own command, by an option token that can stop at the first match: a short cluster holding q, l, L or m in any
//      form (-q, -Eq, -m1, -m$n, -qe^x), or a long option grep reads as --quiet, --silent, --max-count,
//      --files-with-matches or --files-without-match (grep takes any unique prefix: --q, --ma=1);
//    - head or ghead as a word, with any value;
//    - sed or gsed with a q or Q command anywhere in its script (up to the next pipe);
//    - awk, gawk, mawk or nawk with exit or nextfile anywhere after it.
// tail is not a reader that stops early: it reads to the end of its input (pinned in the test).
// Not caught, because a token rule cannot see them: a reader in a function defined elsewhere ("f() { grep -q x; }",
// then "ps ax | f"), a reader or option held in a variable ("ps ax | $reader"), and "| while read ...; do ...; break;
// done".
const PIPE = /(?:^|[^|])\|(?!\|)/;
// A reader word: after the start, a space, a pipe, ;, &, (, {, a quote, a backquote, a backslash (\grep) or a path.
const BEFORE = "(?:^|[\\s|;&({`'\"\\\\/])";
const AFTER = "(?=$|[\\s;&|)}`'\"])";
const word = (names) => new RegExp(BEFORE + "(?:" + names + ")" + AFTER);
const prefixes = (name) => Array.from({ length: name.length - 1 }, (_, k) => name.slice(0, k + 1));
const LONG_EARLY = [...new Set(["quiet", "silent", "max-count", "files-with-matches", "files-without-match"].flatMap(prefixes))]
  .sort((a, b) => b.length - a.length).map((p) => p.replace(/-/g, "\\-")).join("|");
// A short cluster holding q, l, L or m, whatever follows it (-q, -Eq, -m1, -m$n), or a long option grep reads as one
// of the five (grep takes any unique prefix: --q, --ma=1).
const EARLY_OPTION = new RegExp("(?:^|[\\s'\"=(])(?:-[A-Za-z0-9]*[qlLm]|--(?:quiet|silent|max-count|files-with-matches|files-without-match|" + LONG_EARLY + ")(?=$|[=\\s;&|)'\"]))");
const NEXT_PIPE = /(?:^|[^|])\|(?!\|)/;
const SED_QUIT = /(?<![A-Za-z])[qQ][0-9]*(?=$|[\s'";})])/;
const after = (text, re) => { const m = text.match(re); return m === null ? null : text.slice(m.index + m[0].length); };
// Each reader names the physical line it is on (at) and tests a unit: its code and its segments (see logicalLines).
const READERS = [
  { name: "grep", at: word("g?grep|egrep|fgrep|rg"),
    test(unit) { return unit.segments.some((text) => { const rest = after(text, this.at); return rest !== null && EARLY_OPTION.test(" " + rest); }); } },
  { name: "head", at: word("g?head"), test(unit) { return this.at.test(unit.code); } },
  { name: "sed q", at: word("g?sed"),
    test(unit) { const rest = after(unit.code, this.at); return rest !== null && SED_QUIT.test(rest.split(NEXT_PIPE)[0]); } },
  { name: "awk exit", at: word("g?awk|mawk|nawk"),
    test(unit) { const rest = after(unit.code, this.at); return rest !== null && /exit|nextfile/.test(rest); } },
];
// The escape: a trailing comment on the reader's own line, with a reason and no quote after it.
const ESCAPE = /(?:^|\s)#\s*early-exit-ok:\s*[^\s'"][^'"]*$/;
// One line read from the quote state its start is in: the line without its trailing comment, and the quote still open
// at its end. It decides only where a unit ends and which lines are here-document bodies; the readers ignore quoting.
function scanLine(text, quote) {
  for (let i = 0; i < text.length; i += 1) {
    const c = text[i];
    if (quote === "'") { if (c === "'") quote = null; continue; }
    if (c === "\\") { i += 1; continue; }
    if (quote === '"') { if (c === '"') quote = null; continue; }
    if (c === "'" || c === '"') quote = c;
    else if (c === "#" && (i === 0 || /\s/.test(text[i - 1]))) return { code: text.slice(0, i), quote };
  }
  return { code: text, quote };
}

const HEREDOC = /<<(-?)\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\2/g;

// Per line: code (no comment), the quote open at its end, and skip (blank, comment-only or a here-document body).
function readLines(lines) {
  const info = [];
  let quote = null;
  const bodies = [];
  for (const text of lines) {
    if (bodies.length > 0) {
      const { dash, name } = bodies[0];
      if ((dash ? text.replace(/^\t+/, "") : text) === name) bodies.shift();
      info.push({ code: "", quote: null, skip: true });
      continue;
    }
    const start = quote;
    const read = scanLine(text, start);
    quote = read.quote;
    for (const m of read.code.matchAll(HEREDOC)) {
      if (read.code[m.index + 2] === "<" || (m.index > 0 && read.code[m.index - 1] === "<")) continue;
      if (scanLine(read.code.slice(0, m.index), start).quote === null) bodies.push({ dash: m[1] === "-", name: m[3] });
    }
    info.push({ code: read.code, quote, skip: start === null && read.code.trim() === "" });
  }
  return info;
}

// True when the code has a pipe into a { } or ( ) group or a compound command that does not close in it. Keywords
// count only where a command starts, so "wait for it" in a string opens nothing.
const COMMAND_START = "(?:^|[;&|({]|\\bdo|\\bthen|\\belse)\\s*";
const keyword = (names) => new RegExp(COMMAND_START + "(?:" + names + ")(?=$|[\\s;&|)])", "gm");
const GROUPS = {
  "{": [/\{/g, /\}/g],
  "(": [/\(/g, /\)/g],
  if: [keyword("if"), keyword("fi")],
  case: [keyword("case"), keyword("esac")],
  loop: [keyword("while|until|for|select"), keyword("done")],
};
function groupOpen(code) {
  const m = code.match(/(?:^|[^|])\|&?\s*(\{|\(|while|until|for|select|if|case)(?=$|[\s;&|(){}])/);
  if (m === null) return false;
  const [open, close] = GROUPS[m[1]] ?? GROUPS.loop;
  const rest = code.slice(m.index + m[0].length - m[1].length);
  return (rest.match(open) ?? []).length > (rest.match(close) ?? []).length;
}

// Files the gate-speed lane owns until it lands, with the number of hits each has today. More hits fail the check; the
// test fails when a file has fewer, so the count shrinks when the owner fixes one.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/run-checks.sh", 1],
  ["scripts/verify/checks.d/80-commit-subject.sh", 1],
]);

// The source as pipeline units (rule 1): [{code, segments, lines: [{n, text}]}]. code joins the unit's lines that are
// not skipped, without the escape comment; a segment is one command's lines, joined after a trailing \ or in a quote.
function logicalLines(source) {
  const lines = source.split("\n");
  const info = readLines(lines);
  const units = [];
  for (let i = 0; i < lines.length;) {
    const unit = { lines: [{ n: i + 1, text: lines[i] }] };
    let k = i;
    if (!info[i].skip) {
      for (;;) {
        const code = unit.lines.filter((line) => !info[line.n - 1].skip).map((line) => info[line.n - 1].code).join("\n");
        let next = k + 1;
        while (next < lines.length && info[next].skip) next += 1;
        if (next >= lines.length) break;
        const goesOn = info[k].quote !== null || /(?:\\|\||&&)\s*$/.test(code) || /^\s*(?:\||&&)/.test(lines[next]) || groupOpen(code);
        if (!goesOn) break;
        for (let m = k + 1; m <= next; m += 1) unit.lines.push({ n: m + 1, text: lines[m] });
        k = next;
      }
    }
    const kept = unit.lines.filter((line) => !info[line.n - 1].skip);
    unit.code = kept.map((line) => line.text.replace(ESCAPE, "")).join(" ");
    unit.segments = [];
    let joins = false;
    for (const line of kept) {
      const text = line.text.replace(ESCAPE, "");
      if (joins) unit.segments[unit.segments.length - 1] += " " + text; else unit.segments.push(text);
      joins = info[line.n - 1].quote !== null || /\\\s*$/.test(info[line.n - 1].code);
    }
    units.push(unit);
    i = k + 1;
  }
  return units;
}

// [{line, reader}] for each pipeline unit with a pipe into a reader that stops early, at the line of the reader. The
// escape on that line lets the reader through.
function earlyExits(source) {
  const found = [];
  for (const unit of logicalLines(source)) {
    if (!PIPE.test(unit.code)) continue;
    for (const reader of READERS) {
      if (!reader.test(unit)) continue;
      const at = unit.lines.find((line) => reader.at.test(line.text.replace(ESCAPE, ""))) ?? unit.lines[0];
      if (!ESCAPE.test(at.text)) found.push({ line: at.n, reader: reader.name });
    }
  }
  return found;
}

function earlyExitMessage(file, line, reader) {
  return `SHELL-EARLY-EXIT: "| ${reader}" stops reading early, so under pipefail the command before it can die of SIGPIPE and the pipeline reads false even when the text is there, at ${file}:${line}. Fix: read everything, as in cmd | grep x >/dev/null, cmd | sed -n 1p, or out="$(cmd)"; grep -q x <<<"$out"; for a running merge gate use scripts/build/gate-running.sh; when the line is safe (a false positive), end the reader's own line with "# early-exit-ok: <reason>".`;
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
