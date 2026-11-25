#!/usr/bin/env node
// W1-12. A shell script that pipes one command into another reports only the last command's exit code unless it
// sets pipefail, so "xcodebuild test | tail" is green when the tests failed. Every tracked executable sh/bash
// script that runs a pipeline must set pipefail. Sourced libraries (no executable bit) follow their caller.
//
// SHELL-EARLY-EXIT. Under pipefail the other way round fails: a reader that stops early (grep -q, head, sed q, awk exit)
// closes the pipe, the producer dies of SIGPIPE (exit 141), and the pipeline is false although the text was there. On
// 2026-11-25 a lane waited with "while ps ax | grep -q run-merge-gate" and pushed beside a running gate. Every tracked
// shell file, libraries included (their callers set pipefail), is read with a shell parser; the rule is above
// loadShellParser.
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

// SHELL-EARLY-EXIT reads each script with a real shell parser, sh-syntax (mvdan/sh built as wasm), not with text rules
// (lead call 2026-11-25, after four review rounds found layouts that every text join missed). It walks the syntax tree:
// for every pipe ("|" or "|&", in any layout, inside $( ), groups, loops and conditions) each command that reads the
// pipe (the command after it, or every command inside the group, loop or condition after it) is read by its resolved
// name (path and backslash removed, after command, builtin, exec, env, nice, nohup, timeout, sudo, xargs, stdbuf or
// time) and its words. It is refused when it is
//   - grep (egrep, fgrep, the g/z/ze/zf names, rg) with a short option cluster holding q, l, L or m, or a long option
//     that is a prefix of --quiet, --silent, --max-count, --files-with-matches or --files-without-match;
//   - head or ghead, in any form;
//   - sed or gsed with a q or Q command in a script (its -e values, or its first operand), after s///, y/// and /re/
//     bodies are dropped;
//   - awk, gawk, mawk or nawk with exit or nextfile anywhere in its program;
//   - one of these readers with a word the parser cannot read as text (an expansion) where it could be an option or
//     a program: allowed only as an option's value (grep -e "$p", awk -v a="$x") or after "--", or as an awk operand
//     after the program. A program read from a file (sed -f, awk -f) is refused too.
// A file the parser cannot read is refused with the parser's error. A file whose first line names another
// interpreter (#!/usr/bin/env python3) is not shell and is not read.
// Fix a refusal so the reader reads all input ("cmd | grep x >/dev/null", "cmd | sed -n 1p", "grep -e \"$p\"",
// "awk '!f && /x/ { print; f = 1 }'", or capture the output first). The one escape is a comment that the parser reads
// as a comment, "# early-exit-ok: <reason>", on the line where the reader ends, after it, with no other command
// starting between the reader and the comment. (mvdan/sh attaches a trailing comment to the enclosing statement, not
// to the command inside a pipeline, so the escape is matched by position, not by attachment.)
// tail is not refused: it reads to the end of its input (pinned in the test).
// Not caught: a reader inside a function that a pipe calls by name ("f() { grep -q x; }", then "ps ax | f"), a command
// held in a variable ("ps ax | $reader"), "| read" and "| while read ...; do ...; break; done", dd count= and xxd -l,
// a pipeline inside text that another shell runs (bash -c '...', eval, a here-document fed to bash), and a wrapper not
// in the list above.
const PARSER_DIR = path.join(__dirname, "shell-parser");
const PARSER_VERSION = "0.8.7";
let shellParser = null;

// True when a folder holds a finished install of the pinned parser.
function parserInstalled(modules) {
  try {
    return JSON.parse(fs.readFileSync(path.join(modules, "sh-syntax", "package.json"), "utf8")).version === PARSER_VERSION
      && fs.existsSync(path.join(modules, "sh-syntax", "main.wasm"));
  } catch {
    return false;
  }
}

// sh-syntax, installed once per shell-parser/package-lock.json under <derived-data-root>/shell-parser-node-modules, so
// worktrees and snapshot roots share one copy. npm ci (the lock pins the bytes) is the only step that needs the network.
function loadShellParser() {
  if (shellParser !== null) return shellParser;
  const lock = path.join(PARSER_DIR, "package-lock.json");
  const key = require("node:crypto").createHash("sha256")
    .update(fs.readFileSync(path.join(PARSER_DIR, "package.json"))).update(fs.readFileSync(lock)).digest("hex").slice(0, 16);
  const derived = execFileSync(path.join(__dirname, "..", "build", "build-paths.sh"), ["derived-data-root"], { encoding: "utf8" }).trim();
  const cache = path.join(derived, "shell-parser-node-modules", key);
  if (!parserInstalled(path.join(cache, "node_modules"))) {
    const stage = cache + ".tmp." + process.pid;
    fs.rmSync(stage, { recursive: true, force: true });
    fs.mkdirSync(stage, { recursive: true });
    fs.copyFileSync(path.join(PARSER_DIR, "package.json"), path.join(stage, "package.json"));
    fs.copyFileSync(lock, path.join(stage, "package-lock.json"));
    process.stderr.write("SHELL-EARLY-EXIT: installing the pinned shell parser once for this package-lock.json (npm ci).\n");
    try {
      execFileSync("npm", ["ci", "--ignore-scripts", "--no-audit", "--no-fund"], { cwd: stage, stdio: ["ignore", "ignore", "pipe"] });
    } catch (error) {
      fs.rmSync(stage, { recursive: true, force: true });
      throw new Error("SHELL-EARLY-EXIT:PARSER_MISSING: npm ci could not install the pinned shell parser sh-syntax " + PARSER_VERSION
        + " (" + String(error.stderr || error.message).trim().split("\n").slice(-2).join(" ") + "), at scripts/verify/shell-parser/package-lock.json:1. "
        + "Fix: connect to the network once and run the same command again.");
    }
    fs.rmSync(cache, { recursive: true, force: true });
    try { fs.renameSync(stage, cache); } catch { fs.rmSync(stage, { recursive: true, force: true }); }
    if (!parserInstalled(path.join(cache, "node_modules"))) throw new Error("SHELL-EARLY-EXIT:PARSER_MISSING: " + cache + " has no finished install of sh-syntax " + PARSER_VERSION + ". Fix: delete that folder and run the same command again.");
  }
  shellParser = require(path.join(cache, "node_modules", "sh-syntax", "lib", "sync", "index.cjs"));
  return shellParser;
}

// Files the gate-speed lane owns until it lands, with the number of hits each has today. More hits fail the check; the
// test fails when a file has fewer, so the count shrinks when the owner fixes one.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/run-checks.sh", 1],
  ["scripts/verify/checks.d/80-commit-subject.sh", 1],
]);

const WRAPPERS = new Set(["command", "builtin", "exec", "env", "nice", "nohup", "timeout", "sudo", "xargs", "stdbuf", "time"]);
const GREP = /^(?:g|z|ze|zf)?[ef]?grep$|^rg$/;
const HEAD = /^g?head$/;
const SED = /^g?sed$/;
const AWK = /^(?:g|m|n)?awk$/;
const kindOf = (name) => (GREP.test(name) ? "grep" : HEAD.test(name) ? "head" : SED.test(name) ? "sed" : AWK.test(name) ? "awk" : null);
const REASON = { grep: "grep", head: "head", sed: "sed q", awk: "awk exit" };
const LONG_EARLY = ["quiet", "silent", "max-count", "files-with-matches", "files-without-match"];
// Per reader: the short options that take a value (the rest of the cluster or the next word), the long options that
// take one, and which of them hold a program (script) or name a program file (file).
const OPTIONS = {
  grep: { short: "efABCDdm", long: ["regexp", "file", "after-context", "before-context", "context", "max-count", "include", "exclude", "exclude-dir", "exclude-from", "include-dir", "label", "binary-files", "devices", "directories"], script: [], file: [] },
  sed: { short: "efl", long: ["expression", "file", "line-length"], script: ["e", "expression"], file: ["f", "file"] },
  awk: { short: "Fvf", long: ["field-separator", "assign", "file"], script: [], file: ["f", "file"] },
};

// The text of a word that holds no expansion, quotes removed; null for a word with an expansion.
function literal(word) {
  let text = "";
  for (const part of word.parts) {
    if (part.type === "Lit") text += part.value.replace(/\\\n/g, "").replace(/\\(.)/gs, "$1");
    else if (part.type === "SglQuoted" && !part.dollar) text += part.value;
    else if (part.type === "DblQuoted" && part.parts.every((inner) => inner.type === "Lit")) {
      text += part.parts.map((inner) => inner.value.replace(/\\([$`"\\\n])/g, "$1")).join("");
    } else return null;
  }
  return text;
}
const baseName = (text) => text.replace(/^.*\//, "");

// The reader a command runs, past any wrapper and its options: {kind, args} or null.
function readerOf(call) {
  const words = call.args;
  for (let i = 0; i < words.length;) {
    const text = literal(words[i]);
    if (text === null) return null;
    const name = baseName(text);
    if (!WRAPPERS.has(name)) return kindOf(name) === null ? null : { kind: kindOf(name), args: words.slice(i + 1) };
    i += 1;
    while (i < words.length) {
      const next = literal(words[i]);
      if (next !== null && (WRAPPERS.has(baseName(next)) || kindOf(baseName(next)) !== null)) break;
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

// True when a reader can stop before its input ends.
function stopsEarly({ kind, args }) {
  if (kind === "head") return true;
  const options = OPTIONS[kind];
  const programs = [];
  let operands = 0;
  let optionsDone = false;
  let expects = null;
  for (const word of args) {
    const text = literal(word);
    if (expects !== null) {
      if (expects === "file") return true;
      if (expects === "script") { if (text === null) return true; programs.push(text); }
      expects = null;
      continue;
    }
    if (!optionsDone && text === "--") { optionsDone = true; continue; }
    if (text === null) {
      if ((optionsDone && kind !== "awk") || (kind === "awk" && (operands > 0 || programs.length > 0))) continue;
      return true;
    }
    if (!optionsDone && text.startsWith("--")) {
      const [long, value] = text.slice(2).split(/=(.*)/s);
      if (kind === "grep" && LONG_EARLY.some((full) => full.startsWith(long))) return true;
      const takes = options.long.find((full) => full.startsWith(long));
      if (takes === undefined) continue;
      if (options.file.includes(takes)) return true;
      const role = options.script.includes(takes) ? "script" : "value";
      if (value === undefined) expects = role; else if (role === "script") programs.push(value);
      continue;
    }
    if (!optionsDone && /^-./.test(text)) {
      for (let k = 1; k < text.length; k += 1) {
        const c = text[k];
        if (kind === "grep" && "qlLm".includes(c)) return true;
        if (!options.short.includes(c)) continue;
        if (options.file.includes(c)) return true;
        const role = options.script.includes(c) ? "script" : "value";
        const rest = text.slice(k + 1);
        if (rest === "") expects = role; else if (role === "script") programs.push(rest);
        break;
      }
      continue;
    }
    operands += 1;
    if (operands === 1 && kind === "awk" && programs.length === 0) programs.push(text);
    if (operands === 1 && kind === "sed" && programs.length === 0) programs.push(text);
  }
  if (expects === "file") return true;
  if (kind === "sed") return programs.some(sedQuits);
  if (kind === "awk") return programs.some((program) => /exit|nextfile/.test(program));
  return false;
}

function visit(node, onNode) {
  if (Array.isArray(node)) { for (const item of node) visit(item, onNode); return; }
  if (node === null || typeof node !== "object") return;
  if (typeof node.type === "string") onNode(node);
  for (const key of Object.keys(node)) if (key !== "type") visit(node[key], onNode);
}

// [{line, reader}] for each command that reads a pipe and can stop early, at the line where it starts. A file the parser
// cannot read is one hit, {line, reader: "unparsable", error}.
function earlyExits(source) {
  const { parse, LangVariant, BinCmdOperator } = loadShellParser();
  let tree;
  try {
    tree = parse(source, { keepComments: true, variant: LangVariant.LangBash });
  } catch (error) {
    return [{ line: error.pos?.line || 1, reader: "unparsable", error: error.text || error.message }];
  }
  const bytes = Buffer.from(source);
  const lineAt = (offset) => bytes.subarray(0, offset).toString().split("\n").length;
  const pipes = new Set([BinCmdOperator.Pipe, BinCmdOperator.PipeAll]);
  const calls = [];
  const escapes = [];
  const readers = new Set();
  visit(tree, (node) => {
    if (node.type === "CallExpr" && node.args.length > 0) calls.push(node);
    if (node.type === "Comment" && /^\s*early-exit-ok:\s*\S/.test(node.text)) escapes.push(node);
    if (node.type === "BinaryCmd" && pipes.has(node.op)) {
      visit(node.y, (inner) => { if (inner.type === "CallExpr" && inner.args.length > 0) readers.add(inner); });
    }
  });
  const found = [];
  for (const call of [...readers].sort((a, b) => a.start - b.start)) {
    const reader = readerOf(call);
    if (reader === null || !stopsEarly(reader)) continue;
    const endLine = lineAt(call.end);
    const escaped = escapes.some((comment) => comment.hash.offset >= call.end && lineAt(comment.hash.offset) === endLine
      && !calls.some((other) => other.start > call.end && other.start < comment.hash.offset));
    if (!escaped) found.push({ line: lineAt(call.start), reader: REASON[reader.kind] });
  }
  return found;
}

function earlyExitMessage(file, line, reader, error) {
  if (reader === "unparsable") {
    return `SHELL-EARLY-EXIT: the shell parser cannot read this file (${error}), so its pipes cannot be checked, at ${file}:${line}. Fix: correct the syntax there (bash -n ${file} shows bash's reading), or give a file that is not shell a #! line that names its interpreter.`;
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
    const firstLine = source.split("\n", 1)[0];
    if (firstLine.startsWith("#!") ? !SHELL_SHEBANG.test(firstLine) : !library) continue;
    const hits = earlyExits(source);
    if (hits.length <= (EARLY_EXIT_PENDING.get(file) ?? 0)) continue;
    for (const hit of hits) {
      console.log(earlyExitMessage(file, hit.line, hit.reader, hit.error));
      failed += 1;
    }
  }
  return failed > 0 ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { codeOnly, firstPipeLine, violation, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING };
