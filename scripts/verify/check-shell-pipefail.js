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
const { changedPaths } = require("./lib/changed-paths");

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
const PARSER_DIR = path.join(__dirname, "shell-parser");
const PARSER_VERSION = "0.8.7";
let shellParser = null;

// The files the lint loads from the install, with their sha256, from shell-parser/manifest.sha256.
function parserManifest() {
  return fs.readFileSync(path.join(PARSER_DIR, "manifest.sha256"), "utf8").split("\n")
    .filter((line) => /^[0-9a-f]{64}\s/.test(line)).map((line) => ({ sha: line.slice(0, 64), file: line.slice(64).trim() }));
}

// The manifest files whose bytes differ from the manifest, or are missing, in an install.
function untrustedFiles(modules) {
  return parserManifest().filter(({ sha, file }) => {
    const full = path.join(modules, "sh-syntax", file);
    return !fs.existsSync(full) || require("node:crypto").createHash("sha256").update(fs.readFileSync(full)).digest("hex") !== sha;
  }).map(({ file }) => file);
}

const parserFix = (cache) => "Fix: re-run npm ci for the shell parser: delete " + cache + " and run the same command again (the lint installs it once, which needs the network).";

// sh-syntax, installed once per shell-parser/package-lock.json under <derived-data-root>/shell-parser-node-modules, so
// worktrees and snapshot roots share one copy. npm ci (the lock pins the tarball) is the only step that needs the
// network. Before it loads anything, the lint checks each file it loads against shell-parser/manifest.sha256.
function loadShellParser() {
  if (shellParser !== null) return shellParser;
  const lock = path.join(PARSER_DIR, "package-lock.json");
  const key = require("node:crypto").createHash("sha256")
    .update(fs.readFileSync(path.join(PARSER_DIR, "package.json"))).update(fs.readFileSync(lock)).digest("hex").slice(0, 16);
  const derived = execFileSync(path.join(__dirname, "..", "build", "build-paths.sh"), ["derived-data-root"], { encoding: "utf8" }).trim();
  const cache = path.join(derived, "shell-parser-node-modules", key);
  const modules = path.join(cache, "node_modules");
  if (!fs.existsSync(path.join(modules, "sh-syntax", "package.json"))) {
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
      const fix = error.code === "ENOENT" ? "Fix: install node and npm (brew install node, or make setup INSTALL=1), then run the same command again."
        : "Fix: connect to the network once and run the same command again.";
      throw new Error("SHELL-EARLY-EXIT:PARSER_MISSING: npm ci could not install the pinned shell parser sh-syntax " + PARSER_VERSION
        + " (" + String(error.stderr || error.message).trim().split("\n").slice(-2).join(" ") + "), at scripts/verify/shell-parser/package-lock.json:1. " + fix);
    }
    fs.rmSync(cache, { recursive: true, force: true });
    try { fs.renameSync(stage, cache); } catch { fs.rmSync(stage, { recursive: true, force: true }); }
  }
  const differ = untrustedFiles(modules);
  if (differ.length > 0) {
    throw new Error("SHELL-EARLY-EXIT:PARSER_UNTRUSTED: " + differ.join(", ") + " under " + path.join(modules, "sh-syntax")
      + " missing or not the bytes in scripts/verify/shell-parser/manifest.sha256, so the parser is not loaded, at scripts/verify/shell-parser/manifest.sha256:1. " + parserFix(cache));
  }
  try {
    shellParser = require(path.join(modules, "sh-syntax", "lib", "sync", "index.cjs"));
    shellParser.parse("true\n", { variant: shellParser.LangVariant.LangBash });
  } catch (error) {
    throw new Error("SHELL-EARLY-EXIT:PARSER_MISSING: the shell parser in " + cache + " does not load (" + String(error.message).split("\n")[0] + "), at scripts/verify/shell-parser/manifest.sha256:1. " + parserFix(cache));
  }
  return shellParser;
}

// Files the gate-speed lane owns until it lands, with the number of hits each has today. More hits fail the check; the
// test fails when a file has fewer, so the count shrinks when the owner fixes one.
// The scripts/verify/fixtures/*.sh.fixture files are copies of old scripts at the commit in their name; other checks' tests
// read them as data and never run them, so their hits stay, pinned by count.
const EARLY_EXIT_PENDING = new Map([
  ["scripts/verify/run-checks.sh", 1],
  ["scripts/verify/checks.d/80-commit-subject.sh", 1],
  ["scripts/verify/fixtures/agentguard/axiom-routing-gate-4151e0b4.sh.fixture", 3],
  ["scripts/verify/fixtures/agentguard/verify-onboarding-531a63e8.sh.fixture", 3],
  ["scripts/verify/fixtures/simulator-guard/figma-compare-c353ebbb.sh.fixture", 2],
  ["scripts/verify/fixtures/simulator-guard/local-dev-c353ebbb.sh.fixture", 1],
  ["scripts/verify/fixtures/simulator-guard/verify-onboarding-c353ebbb.sh.fixture", 3],
  ["scripts/verify/fixtures/simulator-guard/xcodebuild-test-c353ebbb.sh.fixture", 5],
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
    const cause = reader === null ? null : stopsEarly(reader);
    if (cause === null) continue;
    const endLine = lineAt(call.end);
    const escaped = escapes.some((comment) => comment.hash.offset >= call.end && lineAt(comment.hash.offset) === endLine
      && !calls.some((other) => other.start > call.end && other.start < comment.hash.offset));
    if (!escaped) found.push({ line: lineAt(call.start), reader: cause === "expansion" ? reader.kind + " with an expansion" : REASON[reader.kind] });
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
