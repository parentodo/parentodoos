"use strict";
// One parse of a shell file with the pinned sh-syntax (mvdan/sh built as wasm), for the checks that read shell by
// structure: SHELL-EARLY-EXIT (check-shell-pipefail.js) and GREEN-PATH, SWALLOWED-RESULT (check-green-paths.js).
// Each file loaded from the parser install must have the sha256 in shell-parser/manifest.sha256, or nothing is parsed.
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const PARSER_DIR = path.join(__dirname, "..", "shell-parser");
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

// id: the rule ID that prefixes a parser install error ("SHELL-EARLY-EXIT", "GREEN-PATH").
// sh-syntax, installed once per shell-parser/package-lock.json under <derived-data-root>/shell-parser-node-modules, so
// worktrees and snapshot roots share one copy. npm ci (the lock pins the tarball) is the only step that needs the
// network. Before it loads anything, the lint checks each file it loads against shell-parser/manifest.sha256.
function loadShellParser(id) {
  if (shellParser !== null) return shellParser;
  const lock = path.join(PARSER_DIR, "package-lock.json");
  const key = require("node:crypto").createHash("sha256")
    .update(fs.readFileSync(path.join(PARSER_DIR, "package.json"))).update(fs.readFileSync(lock)).digest("hex").slice(0, 16);
  const derived = execFileSync(path.join(__dirname, "..", "..", "build", "build-paths.sh"), ["derived-data-root"], { encoding: "utf8" }).trim();
  const cache = path.join(derived, "shell-parser-node-modules", key);
  const modules = path.join(cache, "node_modules");
  if (!fs.existsSync(path.join(modules, "sh-syntax", "package.json"))) {
    const stage = cache + ".tmp." + process.pid;
    fs.rmSync(stage, { recursive: true, force: true });
    fs.mkdirSync(stage, { recursive: true });
    fs.copyFileSync(path.join(PARSER_DIR, "package.json"), path.join(stage, "package.json"));
    fs.copyFileSync(lock, path.join(stage, "package-lock.json"));
    process.stderr.write(id + ": installing the pinned shell parser once for this package-lock.json (npm ci).\n");
    try {
      execFileSync("npm", ["ci", "--ignore-scripts", "--no-audit", "--no-fund"], { cwd: stage, stdio: ["ignore", "ignore", "pipe"] });
    } catch (error) {
      fs.rmSync(stage, { recursive: true, force: true });
      const fix = error.code === "ENOENT" ? "Fix: install node and npm (brew install node, or make setup INSTALL=1), then run the same command again."
        : "Fix: connect to the network once and run the same command again.";
      throw new Error(id + ":PARSER_MISSING: npm ci could not install the pinned shell parser sh-syntax " + PARSER_VERSION
        + " (" + String(error.stderr || error.message).trim().split("\n").slice(-2).join(" ") + "), at scripts/verify/shell-parser/package-lock.json:1. " + fix);
    }
    fs.rmSync(cache, { recursive: true, force: true });
    try { fs.renameSync(stage, cache); } catch { fs.rmSync(stage, { recursive: true, force: true }); }
  }
  const differ = untrustedFiles(modules);
  if (differ.length > 0) {
    throw new Error(id + ":PARSER_UNTRUSTED: " + differ.join(", ") + " under " + path.join(modules, "sh-syntax")
      + " missing or not the bytes in scripts/verify/shell-parser/manifest.sha256, so the parser is not loaded, at scripts/verify/shell-parser/manifest.sha256:1. " + parserFix(cache));
  }
  try {
    shellParser = require(path.join(modules, "sh-syntax", "lib", "sync", "index.cjs"));
    shellParser.parse("true\n", { variant: shellParser.LangVariant.LangBash });
  } catch (error) {
    throw new Error(id + ":PARSER_MISSING: the shell parser in " + cache + " does not load (" + String(error.message).split("\n")[0] + "), at scripts/verify/shell-parser/manifest.sha256:1. " + parserFix(cache));
  }
  return shellParser;
}


// Depth-first walk of every node with a type. onNode gets the node and the nearest typed node above it.
function visit(node, onNode, parent = null) {
  if (Array.isArray(node)) { for (const item of node) visit(item, onNode, parent); return; }
  if (node === null || typeof node !== "object") return;
  const typed = typeof node.type === "string";
  if (typed) onNode(node, parent);
  for (const key of Object.keys(node)) if (key !== "type") visit(node[key], onNode, typed ? node : parent);
}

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

// { ok: true, tree, lineAt, calls, comments, parent, ops } or, for a file the parser cannot read, { ok: false, line, error }.
//   lineAt(offset)  the 1-based line of a byte offset (node.start, node.end, comment.hash.offset)
//   calls           every command with at least one word, in source order
//   comments        every comment the parser read as a comment
//   parent(node)    the nearest typed node above a node, null for the file
//   ops             { or, and, pipe, pipeAll }: the op values of a BinaryCmd
function parseShell(source, id) {
  const { parse, LangVariant, BinCmdOperator } = loadShellParser(id);
  let tree;
  try {
    tree = parse(source, { keepComments: true, variant: LangVariant.LangBash });
  } catch (error) {
    return { ok: false, line: error.pos?.line || 1, error: error.text || error.message };
  }
  const lineStarts = [0];
  const bytes = Buffer.from(source);
  for (let i = 0; i < bytes.length; i += 1) if (bytes[i] === 10) lineStarts.push(i + 1);
  const lineAt = (offset) => {
    let low = 0;
    let high = lineStarts.length - 1;
    while (low < high) {
      const mid = (low + high + 1) >> 1;
      if (lineStarts[mid] <= offset) low = mid; else high = mid - 1;
    }
    return low + 1;
  };
  const calls = [];
  const comments = [];
  const parents = new Map();
  visit(tree, (node, above) => {
    parents.set(node, above);
    if (node.type === "CallExpr" && node.args.length > 0) calls.push(node);
    if (node.type === "Comment") comments.push(node);
  });
  const ops = { or: BinCmdOperator.OrStmt, and: BinCmdOperator.AndStmt, pipe: BinCmdOperator.Pipe, pipeAll: BinCmdOperator.PipeAll };
  return { ok: true, tree, lineAt, calls, comments, parent: (node) => parents.get(node) ?? null, ops };
}

// The comment "# <marker>: <reason>" (a reason is required) that marks node, or null: it sits on the line where node
// ends, after it, with no other command starting between them. mvdan/sh attaches a trailing comment to the enclosing
// statement, not to the command inside a pipeline or a list, so the marker is matched by position, not by attachment.
function markedBy(parsed, node, marker) {
  const endLine = parsed.lineAt(node.end);
  return parsed.comments.find((comment) => Boolean(markerReason(comment, marker))
    && comment.hash.offset >= node.end && parsed.lineAt(comment.hash.offset) === endLine
    && !parsed.calls.some((other) => other.start > node.end && other.start < comment.hash.offset)) ?? null;
}

// The reason of a "# <marker>: <reason>" comment; "" when the comment starts with the marker and gives no reason;
// null when it is another comment.
function markerReason(comment, marker) {
  const text = comment.text.trimStart();
  if (!text.startsWith(marker) || /^[\w-]/.test(text.slice(marker.length))) return null;
  const rest = text.slice(marker.length);
  return rest.startsWith(":") ? rest.slice(1).trim() : "";
}

module.exports = { loadShellParser, visit, literal, parseShell, markedBy, markerReason };
