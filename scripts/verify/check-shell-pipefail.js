#!/usr/bin/env node
// W1-12. A shell script that pipes one command into another reports only the last command's exit code unless it
// sets pipefail, so "xcodebuild test | tail" is green when the tests failed. Every tracked executable sh/bash
// script that runs a pipeline must set pipefail. Sourced libraries (no executable bit) follow their caller.
//
// SHELL-EARLY-EXIT. Under pipefail the other way round fails: a reader that stops early (grep -q, head, sed q, awk exit)
// closes the pipe, the producer dies of SIGPIPE (exit 141), and the pipeline is false although the text was there. On
// 2026-11-25 a lane waited with "while ps ax | grep -q run-merge-gate" and pushed beside a running gate. Every tracked
// shell file, libraries included (their callers set pipefail), is read with a shell parser; the rule is above
// earlyExits; the parser is scripts/verify/lib/shell-ast.js.
//
//   --staged   the staged executable scripts, read from the index
//   --all      every tracked executable script, read from the files of PARENTODO_CHECK_ROOT

const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { changedPaths } = require("./lib/changed-paths");
const { loadShellParser, visit, literal, parseShell, markedBy } = require("./lib/shell-ast");
const { exitTrapHits, exitTrapMessage } = require("./lib/exit-trap-flag");

// run-checks.sh names the tree under check; by hand it is the checkout that holds this file.
const ROOT = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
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
// An executable file is selected by isShell, the same function SHELL-EARLY-EXIT uses (no #! line, a BOM).
function violation(source) {
  if (!isShell("", true, source.slice(0, 512))) return null;
  const line = firstPipeLine(source);
  if (line === 0 || SETS_PIPEFAIL.test(codeOnly(source))) return null;
  return { line };
}

// SHELL-EARLY-EXIT reads each script with a real shell parser, sh-syntax (mvdan/sh built as wasm), not with text rules
// (lead call 2026-11-25, after four review rounds found layouts that every text join missed). Files: see isShell. Each
// file the lint loads from the parser install must have the sha256 in shell-parser/manifest.sha256, or nothing is
// parsed. The walk: for every pipe ("|" or "|&", in any layout, inside $( ), groups, loops and conditions) each command
// that reads the pipe (the command after it, or every command inside the group, loop or condition after it) is read by
// its resolved name (path and backslash removed, lower case, after command, builtin, exec, env (-S split), nice, nohup,
// timeout, gtimeout, sudo, xargs, stdbuf, gstdbuf, time, caffeinate, ionice or unbuffer) and its words. It is refused
// when it is
//   - grep (egrep, fgrep, the g/z/ze/zf names, rg) with any literal word that is a short cluster holding q, l, L or m,
//     or a prefix of --quiet, --silent, --max-count, --files-with-matches or --files-without-match (with or without
//     =value), even where an option before it could take it as its value; or with an expansion where an option could
//     be (allowed as an option's value, grep -e "$p", or after "--");
//   - head or ghead, in any form;
//   - sed or gsed with any word holding a q or Q command (after s///, y/// and /re/ bodies are dropped; -e1q and
//     --expression=1q too), any expansion, or a script file (-f, --file);
//   - awk, gawk, mawk or nawk with any word holding exit, nextfile, getline (a BEGIN getline reads one line and stops)
//     or @include, any expansion (pass values as name="$x" awk 'BEGIN { name = ENVIRON["name"] } ...'), or a program
//     file (-f, -E, -i, -W, --file, --exec, --include, --load).
// Option arguments are not modelled for literal words (reviews r5 and r6): every word after the reader is read.
// A file the parser cannot read is refused with the parser's error.
// Fix a refusal so the reader reads all input ("cmd | grep x >/dev/null", "cmd | sed -n 1p", "grep -e \"$p\"",
// "awk '!f && /x/ { print; f = 1 }'", or capture the output first). The one escape is a comment that the parser reads
// as a comment, "# early-exit-ok: <reason>", on the line where the reader ends, after it, with no other command
// starting between the reader and the comment. (mvdan/sh attaches a trailing comment to the enclosing statement, not
// to the command inside a pipeline, so the escape is matched by position, not by attachment.)
// tail is not refused: it reads to the end of its input (pinned in the test).
// Not caught: a reader the pipe reaches by name (a function defined elsewhere, "f() { grep -q x; }" then "ps ax | f",
// another script "ps ax | ./helper.sh", or an alias), a command held in a variable ("ps ax | $reader"), "| read" and
// "| while read ...; do ...; break; done", other readers (dd count=, xxd -l, perl -ne '...exit', python, ugrep,
// xzgrep), a pipeline inside text that another shell runs (bash -c '...', eval, a here-document fed to bash), a
// wrapper not in the list above, a sourced file with no shell extension, no #! line and no executable bit, a sed label
// that holds "s/" before a q, and a reader nested in another reader's arguments on a line whose escape covers both.
// Files with known hits, with the number each has today. More hits fail the check; the test fails when a file has
// fewer, so the count shrinks when a hit is fixed.
// The scripts/verify/fixtures/*.sh.fixture files are copies of old scripts at the commit in their name; other checks' tests
// read them as data and never run them, so their hits stay, pinned by count.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/fixtures/agentguard/axiom-routing-gate-4151e0b4.sh.fixture", 3],
  ["scripts/verify/fixtures/agentguard/verify-onboarding-531a63e8.sh.fixture", 3],
  ["scripts/verify/fixtures/simulator-guard/figma-compare-c353ebbb.sh.fixture", 2],
  ["scripts/verify/fixtures/simulator-guard/local-dev-c353ebbb.sh.fixture", 1],
  ["scripts/verify/fixtures/simulator-guard/verify-onboarding-c353ebbb.sh.fixture", 3],
  ["scripts/verify/fixtures/simulator-guard/xcodebuild-test-c353ebbb.sh.fixture", 5],
]);

// SHELL-EXIT-TRAP (scripts/verify/lib/exit-trap-flag.js): files whose hits stay, by count, as above. The fixtures are
// copies read as data; scripts/review/rerecord-copies.sh is another lane's file (2026-12-05) and gets its flag there.
const EXIT_TRAP_PENDING = new Map([
  ["functions/test/fixtures/static-checks/run-functions-emulator-suite.f50b295a.sh.txt", 1],
  ["scripts/review/rerecord-copies.sh", 1],
  ["scripts/verify/fixtures/green-paths/41-tokens-99c7fa85.sh.fixture", 1],
  ["scripts/verify/fixtures/simulator-guard/local-dev-c353ebbb.sh.fixture", 1],
]);

const WRAPPERS = new Set(["command", "builtin", "exec", "env", "nice", "nohup", "timeout", "gtimeout", "sudo", "xargs", "stdbuf", "gstdbuf", "time", "caffeinate", "ionice", "unbuffer"]);
const GREP = /^(?:g|z|ze|zf)?[ef]?grep$|^rg$/;
const HEAD = /^g?head$/;
const SED = /^g?sed$/;
const AWK = /^(?:g|m|n)?awk$/;
const kindOf = (name) => (GREP.test(name) ? "grep" : HEAD.test(name) ? "head" : SED.test(name) ? "sed" : AWK.test(name) ? "awk" : null);
const REASON = { grep: "grep", head: "head", sed: "sed q", awk: "awk exit" };
const LONG_EARLY = ["quiet", "silent", "max-count", "files-with-matches", "files-without-match"];
// The grep options that take a value (the rest of the cluster or the next word). Only an expansion uses this table: an
// expansion as such a value (grep -e "$p") is allowed. --context is not listed: macOS grep takes its value only attached.
const OPTIONS = {
  grep: { short: "efABCDdm", long: ["regexp", "file", "after-context", "before-context", "max-count", "include", "exclude", "exclude-dir", "exclude-from", "include-dir", "label", "binary-files", "devices", "directories"] },
};

const baseName = (text) => text.replace(/^.*\//, "");

// The reader a command runs, past any wrapper and its options: {kind, args} with args as texts (null for a word with an
// expansion), or null. Names compare in lower case (APFS runs Head as head); env -S splits its string into words.
function readerOf(call) {
  let words = call.args.map(literal);
  for (let i = 0; i < words.length;) {
    if (words[i] === null) return null;
    const name = baseName(words[i]).toLowerCase();
    if (!WRAPPERS.has(name)) return kindOf(name) === null ? null : { kind: kindOf(name), args: words.slice(i + 1) };
    if (name === "env") {
      const at = words.findIndex((text, k) => k > i && text !== null && /^-[^-]*S/.test(text));
      if (at > 0) {
        const rest = words[at].replace(/^-[^-]*S/, "");
        const split = (rest !== "" ? rest : (words[at + 1] ?? "")).trim().split(/\s+/).filter(Boolean);
        words = [...words.slice(0, at), ...split, ...words.slice(rest !== "" ? at + 1 : at + 2)];
      }
    }
    i += 1;
    while (i < words.length) {
      const next = words[i];
      if (next !== null && (WRAPPERS.has(baseName(next).toLowerCase()) || kindOf(baseName(next).toLowerCase()) !== null)) break;
      i += 1;
    }
  }
  return null;
}

// True when a sed script has a q or Q command. The bodies of s and y commands and of /re/ and \cREc addresses are
// dropped first, so a q in a pattern or a replacement is not one; a q in a label, a file name or a/i/c text still is.
function sedQuits(script) {
  let commands = "";
  let i = 0;
  while (i < script.length) {
    const c = script[i];
    let fields = 0;
    let delimiter = null;
    if ((c === "s" || c === "y") && i + 1 < script.length && /[^\w\s\\;{}]/.test(script[i + 1])) { fields = 2; delimiter = script[i + 1]; i += 2; }
    else if (c === "/") { fields = 1; delimiter = "/"; i += 1; }
    else if (c === "\\" && i + 1 < script.length) { fields = 1; delimiter = script[i + 1]; i += 2; }
    else { commands += c; i += 1; continue; }
    while (fields > 0) {
      if (i >= script.length) return true;
      if (script[i] === "\\") i += 2;
      else { if (script[i] === delimiter) fields -= 1; i += 1; }
    }
    commands += " ";
  }
  return /[qQ]/.test(commands);
}

// True when a reader can stop before its input ends. Option arguments are not modelled for literal words (lead call
// 2026-11-25, review r6): every literal word after the reader's name is read on its own, even one an option before it
// could take as its value (grep --context -q, grep -e -q).
//   grep: a short cluster holding q, l, L or m, or a prefix of a LONG_EARLY option (with or without =value); an
//         expansion where an option could be (allowed as an option's value or after "--").
//   sed:  a word holding a q or Q command (--expression=1q and -e1q too), an expansion, or a script file (-f, --file).
//   awk:  a word holding exit, nextfile, getline or @include, an expansion, or a program file (-f, -E, -i, -W, --file,
//         --exec, --include, --load).
// "stop" when a literal word makes the reader stop early, "expansion" when no literal word does but an expansion sits
// where it could, else null.
function stopsEarly({ kind, args }) {
  const unseen = (stop) => (stop ? "stop" : args.includes(null) ? "expansion" : null);
  if (kind === "head") return "stop";
  if (kind === "sed") {
    return unseen(args.some((text) => text !== null && (/^-[^-]*f/.test(text) || /^--fi?l?e?(?:=|$)/.test(text) || sedQuits(text) || sedQuits(text.replace(/^-(?:-[\w-]*=|[^-]*e)/, "")))));
  }
  if (kind === "awk") {
    return unseen(args.some((text) => text !== null && (/exit|nextfile|getline|@include/.test(text) || /^-[^-]*[fEiW]/.test(text)
      || (/^--./.test(text) && ["file", "exec", "include", "load"].some((full) => full.startsWith(text.slice(2).split("=")[0]))))));
  }
  if (args.some((text) => text !== null && (/^-[^-]*[qlLm]/.test(text) || (/^--[^=]/.test(text) && LONG_EARLY.some((full) => full.startsWith(text.slice(2).split("=")[0])))))) return "stop";
  const options = OPTIONS.grep;
  let optionsDone = false;
  let expects = false;
  for (const text of args) {
    if (expects) { expects = false; continue; }
    if (!optionsDone && text === "--") { optionsDone = true; continue; }
    if (text === null) { if (optionsDone) continue; return "expansion"; }
    if (optionsDone) continue;
    if (text.startsWith("--")) {
      if (!text.includes("=") && options.long.some((full) => full.startsWith(text.slice(2)))) expects = true;
      continue;
    }
    if (/^-./.test(text)) {
      for (let k = 1; k < text.length; k += 1) {
        if (options.short.includes(text[k])) { if (k === text.length - 1) expects = true; break; }
      }
    }
  }
  return null;
}

// [{line, reader}] for each command that reads a pipe and can stop early, at the line where it starts. A file the parser
// cannot read is one hit, {line, reader: "unparsable", error}.
function earlyExits(source) {
  const parsed = parseShell(source, "SHELL-EARLY-EXIT");
  if (!parsed.ok) return [{ line: parsed.line, reader: "unparsable", error: parsed.error }];
  const { lineAt, ops } = parsed;
  const readers = new Set();
  visit(parsed.tree, (node) => {
    if (node.type === "BinaryCmd" && (node.op === ops.pipe || node.op === ops.pipeAll)) {
      visit(node.y, (inner) => { if (inner.type === "CallExpr" && inner.args.length > 0) readers.add(inner); });
    }
  });
  const found = [];
  for (const call of [...readers].sort((a, b) => a.start - b.start)) {
    const reader = readerOf(call);
    const cause = reader === null ? null : stopsEarly(reader);
    if (cause === null || markedBy(parsed, call, "early-exit-ok") !== null) continue;
    found.push({ line: lineAt(call.start), reader: cause === "expansion" ? reader.kind + " with an expansion" : REASON[reader.kind] });
  }
  return found;
}

function earlyExitMessage(file, line, reader, error) {
  if (reader === "unparsable") {
    return `SHELL-EARLY-EXIT: the shell parser cannot read this file (${error}), so its pipes cannot be checked, at ${file}:${line}. Fix: correct the syntax there (bash -n ${file} shows bash's reading), or give a file that is not shell a #! line that names its interpreter.`;
  }
  if (reader.endsWith(" with an expansion")) {
    const kind = reader.split(" ")[0];
    return `SHELL-EARLY-EXIT: "| ${kind}" holds an expansion where an option or a program could be, so the lint cannot see whether it stops reading early (under pipefail that kills the command before it with SIGPIPE), at ${file}:${line}. Fix: ${kind === "awk" ? "pass the value through the environment, as in name=\"$x\" awk 'BEGIN { name = ENVIRON[\"name\"] } ...'" : kind === "grep" ? "put a variable pattern after -e or after -- (grep -e \"$p\")" : "write the script as a literal; pass a value through the environment"}; when the reader is safe (a false positive), end the line where it ends with "# early-exit-ok: <reason>".`;
  }
  return `SHELL-EARLY-EXIT: "| ${reader}" stops reading early, so under pipefail the command before it can die of SIGPIPE and the pipeline reads false even when the text is there, at ${file}:${line}. Fix: read everything, as in cmd | grep x >/dev/null, cmd | sed -n 1p, or out="$(cmd)"; grep -q x <<<"$out"; put a variable pattern after -e (grep -e "$p"); for a running merge gate use scripts/build/gate-running.sh; when the reader is safe (a false positive), end the line where it ends with "# early-exit-ok: <reason>".`;
}

function git(args) {
  return execFileSync("git", args, { cwd: ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

function trackedFiles(mode) {
  const tracked = git(["ls-files", "-s", "-z"]).split("\0").filter(Boolean)
    .filter((entry) => entry.startsWith("100"))
    .map((entry) => ({ executable: entry.startsWith("100755 "), file: entry.slice(entry.indexOf("\t") + 1) }));
  if (mode === "--all") return tracked;
  const staged = new Set(changedPaths({ root: ROOT, staged: true, side: "present" }));
  return tracked.filter((entry) => staged.has(entry.file));
}

// Which tracked files are shell (lead call 2026-11-25, review r5): a .sh, .bash or .zsh file; a file whose #! line names
// sh, bash, zsh, ksh or dash anywhere (env -S bash too); an executable file with no #! line, which bash runs as a script.
// A #! that names another interpreter (python, node, ruby, perl, osascript, swift) wins over the extension. A file with a
// NUL byte in its first bytes is not text.
const NON_SHELL = /^(?:python[0-9.]*|node|ruby|perl|osascript|swift)$/;
const SHELL_WORD = /\b(?:sh|bash|zsh|ksh|dash)\b/;
const SHELL_EXTENSION = /\.(?:sh|bash|zsh)$/;
// The base name of the program a #! line runs; for env, its first word that is not an option or an assignment.
function interpreter(first) {
  const words = first.slice(2).trim().split(/\s+/);
  const base = (word) => (word ?? "").split("/").pop();
  if (base(words[0]) !== "env") return base(words[0]);
  return base(words.slice(1).map((word) => word.replace(/^-[^-]*S/, "")).find((word) => word !== "" && !word.startsWith("-") && !word.includes("=")));
}

function isShell(file, executable, start) {
  if (start.includes("\0")) return false;
  const first = start.replace(/^﻿/, "").split(/\r?\n/, 1)[0];
  if (first.startsWith("#!")) return !NON_SHELL.test(interpreter(first)) && (SHELL_EXTENSION.test(file) || SHELL_WORD.test(first));
  return SHELL_EXTENSION.test(file) || executable;
}

// The first bytes of a file, enough for its #! line.
function head(mode, file) {
  if (mode === "--staged") return read(mode, file).slice(0, 512);
  const full = path.join(ROOT, file);
  if (!fs.existsSync(full)) return "";
  const fd = fs.openSync(full, "r");
  try {
    const buffer = Buffer.alloc(512);
    return buffer.subarray(0, fs.readSync(fd, buffer, 0, 512, 0)).toString("utf8");
  } finally {
    fs.closeSync(fd);
  }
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
    if (!isShell(file, executable, head(mode, file))) continue;
    const source = read(mode, file);
    const found = executable ? violation(source) : null;
    if (found) {
      console.log(message(file, found.line));
      failed += 1;
    }
    // earlyExits loads the parser first, so a parser install error names SHELL-EARLY-EXIT, as before this rule.
    const hits = earlyExits(source);
    const traps = exitTrapHits(source);
    if (traps.length > (EXIT_TRAP_PENDING.get(file) ?? 0)) {
      for (const hit of traps) console.log(exitTrapMessage(file, hit.line, hit.why));
      failed += traps.length;
    }
    if (hits.length <= (EARLY_EXIT_PENDING.get(file) ?? 0)) continue;
    for (const hit of hits) {
      console.log(earlyExitMessage(file, hit.line, hit.reader, hit.error));
      failed += 1;
    }
  }
  return failed > 0 ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { codeOnly, firstPipeLine, violation, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING, EXIT_TRAP_PENDING, loadShellParser };
