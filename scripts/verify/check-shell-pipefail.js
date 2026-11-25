#!/usr/bin/env node
// W1-12. A shell script that pipes one command into another reports only the last command's exit code unless it
// sets pipefail, so "xcodebuild test | tail" is green when the tests failed. Every tracked executable sh/bash
// script that runs a pipeline must set pipefail. Sourced libraries (no executable bit) follow their caller.
//
// SHELL-EARLY-EXIT. Under pipefail the other way round fails: a reader that stops early (grep -q, grep -m, head) closes
// the pipe, the producer dies of SIGPIPE (exit 141), and the pipeline is false although the text was there. On
// 2026-11-25 a lane waited with "while ps ax | grep -q run-merge-gate" and pushed beside a running gate. Every tracked
// shell file, libraries included (their callers set pipefail), is refused a grep/rg that stops early after a "|" (-q,
// -m, -l, -L and their long forms, also behind NAME=value, command, env or a path, and after an option's value), and a
// "| head" whose pipeline status is read (if, while, until, !, && or ||; "|| true" reads nothing), also on a continued
// line or as the last statement of a { } or ( ) group whose status is read.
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
// A backslash at the end of a code line stays, so a continued line can be joined. Line breaks stay, so a position in the result is the same line as in the source. A here-document start is read from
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
      if (ch === "\\") {
        if (i === line.length - 1 && state !== '"') kept += "\\";
        i += 1;
        continue;
      }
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

// A pipe into grep, egrep, fgrep or rg, also behind NAME=value words, command, env, exec or a path such as /usr/bin/grep.
// Group 1 is the reader as written, group 2 its arguments up to the end of the command.
const EARLY_GREP = /\|&?\s*(?:(?:[A-Za-z_][A-Za-z0-9_]*=\S*|command|env|exec|builtin)\s+)*((?:\S*\/)?(?:grep|egrep|fgrep|rg))\b([^|;&)]*)/dg;
// Per reader: the short options that stop at the first match, and the options that take the next word as a value.
const READERS = {
  grep: { stops: "qmlL", takesValue: "efABCdD", stopsLong: /^--(?:quiet|silent|max-count|files-with-matches|files-without-match)(?:=|$)/, valueLong: /^--(?:regexp|file|after-context|before-context|context|devices|directories|label|include|exclude|exclude-dir|binary-files|color|colour)$/ },
  rg: { stops: "qml", takesValue: "efgtTjMArBCE", stopsLong: /^--(?:quiet|max-count|files-with-matches|files-without-match)(?:=|$)/, valueLong: /^--(?:regexp|file|glob|iglob|type|type-not|threads|max-columns|after-context|before-context|context|replace|encoding|max-filesize|max-depth)$/ },
};
const STATUS_READ = /^\s*(?:if|elif|while|until|!)\s|&&|\|\|(?!\s*(?:true|:)\s*(?:$|[;)&|]))/;
// "||" stands in for this while pipes are read, so its second "|" is not taken for a pipe. Same length, same offsets.
const OR = "\x00\x00";

// Files the gate-speed lane owns until it lands, with the number of hits each has today. More hits fail the check; the
// test fails when a file has fewer, so the count shrinks when the owner fixes one.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/run-checks.sh", 1],
  ["scripts/verify/checks.d/80-commit-subject.sh", 1],
]);

// The option word in the arguments of a grep or rg that stops at the first match, or null. Every word is read, since
// grep takes options after the pattern too; the value of an option that takes one is skipped, so "-e q" is a pattern.
function stopsEarly(tool, args) {
  const reader = READERS[/rg$/.test(tool) ? "rg" : "grep"];
  const words = args.trim().split(/\s+/).filter(Boolean);
  for (let i = 0; i < words.length; i += 1) {
    const word = words[i];
    if (word === "--") return null;
    if (word.startsWith("--")) {
      if (reader.stopsLong.test(word)) return word;
      if (reader.valueLong.test(word)) i += 1;
      continue;
    }
    if (!word.startsWith("-")) continue;
    for (let k = 1; k < word.length; k += 1) {
      if (reader.stops.includes(word[k])) return word;
      if (reader.takesValue.includes(word[k])) {
        if (k === word.length - 1) i += 1;
        break;
      }
    }
  }
  return null;
}

// The code of a script as logical lines: a line that ends in "\", "|", "&&" or "||" goes on in the next one. Each
// carries the offset where each source line starts, so a hit maps back to its source line.
function logicalLines(source) {
  const units = [];
  let unit = null;
  codeOnly(source).split("\n").forEach((raw, n) => {
    const text = raw.replace(CASE_PATTERN, "$1");
    if (unit) {
      unit.starts.push([unit.text.length + 1, n + 1]);
      unit.text += " " + text;
    } else {
      unit = { text, starts: [[0, n + 1]] };
    }
    const end = unit.text.replace(/\s+$/, "");
    if (/(?:\\|\||&&)$/.test(end)) {
      if (end.endsWith("\\")) unit.text = end.slice(0, -1);
      return;
    }
    units.push(unit);
    unit = null;
  });
  if (unit) units.push(unit);
  return units;
}

function lineAt(unit, offset) {
  let line = unit.starts[0][1];
  for (const [start, n] of unit.starts) if (start <= offset) line = n;
  return line;
}

// The groups of a logical line: $( ) substitutions, ( ) subshells and { } groups, as [{kind, open, close}] with the
// offsets of the opening and closing characters, and the offset of each "head" after a pipe.
function scan(text) {
  const groups = [];
  const heads = [];
  const stack = [];
  for (let i = 0; i < text.length; i += 1) {
    const rest = text.slice(i);
    const wordStart = i === 0 || /[\s;&|(\x00]/.test(text[i - 1]);
    const head = rest.match(/^\|&?\s*head\b/);
    if (head) heads.push(i + head[0].indexOf("head"));
    if (rest.startsWith("$(")) { stack.push({ kind: "$(", open: i }); i += 1; continue; }
    if (text[i] === "(") { stack.push({ kind: "(", open: i }); continue; }
    if (wordStart && /^\{\s/.test(rest)) { stack.push({ kind: "{", open: i }); continue; }
    const closes = text[i] === ")" ? ["$(", "("] : wordStart && /^\}(?:\s|;|$|>|<|&|\|)/.test(rest) ? ["{"] : null;
    if (closes && stack.length > 0 && closes.includes(stack[stack.length - 1].kind)) groups.push({ ...stack.pop(), close: i });
  }
  for (const open of stack) groups.push({ ...open, close: text.length });
  return { groups, heads };
}

// Whether the status of the pipeline that ends in the "head" at offset at is read: by if, while, until, !, && or ||
// around its own statement, or, when it is the last statement of a ( ) or { } group, around that group, and so on out.
// A head inside $( ) feeds a substitution, whose status nothing here reads.
function headStatusRead(text, at, groups) {
  const around = (pos) => groups.filter((g) => g.open < pos && pos <= g.close).sort((x, y) => y.open - x.open)[0];
  let pos = at;
  for (;;) {
    const group = around(pos);
    if (group && group.kind === "$(") return false;
    const [from, to] = group ? [group.open + (group.kind === "$(" ? 2 : 1), group.close] : [0, text.length];
    const inner = groups.filter((g) => g.open >= from && g.close < to && g !== group);
    let blanked = text.slice(from, to).split("");
    for (const g of inner) for (let k = g.open + 1; k < g.close; k += 1) blanked[k - from] = " ";
    blanked = blanked.join("");
    const seps = [...blanked.matchAll(/;|(?<![^\s;&|\x00])(?:then|do|else)\b/g)].map((m) => [m.index, m.index + m[0].length]);
    const before = seps.filter(([s]) => s + from < pos).pop();
    const after = seps.find(([s]) => s + from >= pos);
    const statement = blanked.slice(before ? before[1] : 0, after ? after[0] : blanked.length);
    if (STATUS_READ.test(statement.split(OR).join("||"))) return true;
    if (!group || (after && blanked.slice(after[1]).trim() !== "")) return false;
    pos = group.open;
  }
}

// [{line, reader}] for each pipe into a reader that stops early whose status the script reads.
function earlyExits(source) {
  const found = [];
  for (const unit of logicalLines(source)) {
    const text = unit.text.split("||").join(OR);
    for (const match of text.matchAll(EARLY_GREP)) {
      const option = stopsEarly(match[1], match[2]);
      if (option) found.push({ line: lineAt(unit, match.indices[1][0]), reader: match[1].replace(/^.*\//, "") + " " + option });
    }
    const { groups, heads } = scan(text);
    for (const at of heads) if (headStatusRead(text, at, groups)) found.push({ line: lineAt(unit, at), reader: "head" });
  }
  return found.sort((x, y) => x.line - y.line);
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
