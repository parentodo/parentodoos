#!/usr/bin/env node
"use strict";
// REQUIRE:* checks. A name taken from a relative require ("./x") must be one the
// target module exports. CommonJS gives undefined for a missing export, so a removed
// export otherwise fails only when that code path runs (4526b3b4 broke
// verify-lifecycle-client-payloads.js this way).
//
// Usage: node scripts/verify/check-require-exports.js [--all | --staged] [--root <dir>]

const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const { tokenize, matchingClose } = require("../../functions/tools/js-tokens");

const SCAN_DIRS = ["functions", "scripts"];
const SKIP_SEGMENTS = new Set(["node_modules", "fixtures", ".git"]);

function listJsFiles(root) {
  const out = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      if (SKIP_SEGMENTS.has(entry.name)) continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".js")) out.push(full);
    }
  };
  for (const dir of SCAN_DIRS) if (fs.existsSync(path.join(root, dir))) walk(path.join(root, dir));
  return out.sort();
}

function resolveTarget(fromFile, spec) {
  const base = path.resolve(path.dirname(fromFile), spec);
  for (const candidate of [base, base + ".js", base + ".json", path.join(base, "index.js")]) {
    if (fs.existsSync(candidate) && fs.statSync(candidate).isFile()) return candidate;
  }
  return null;
}

function isRequireCall(tokens, k) {
  return tokens[k] && tokens[k].type === "id" && tokens[k].value === "require"
    && tokens[k + 1] && tokens[k + 1].value === "("
    && tokens[k + 2] && tokens[k + 2].type === "str"
    && tokens[k + 3] && tokens[k + 3].value === ")"
    && !(tokens[k - 1] && (tokens[k - 1].value === "." || tokens[k - 1].value === "?."));
}

// Names a module exports, or null when its export shape cannot be read statically.
function exportsOf(file, cache = new Map(), seen = new Set()) {
  if (cache.has(file)) return cache.get(file);
  if (file.endsWith(".json")) {
    let value = null;
    try { const data = JSON.parse(fs.readFileSync(file, "utf8")); value = data && typeof data === "object" ? new Set(Object.keys(data)) : null; } catch { value = null; }
    cache.set(file, value);
    return value;
  }
  if (seen.has(file)) return null;
  seen.add(file);
  const tokens = tokenize(fs.readFileSync(file, "utf8"));
  const names = new Set();
  let readable = true;
  for (let k = 0; k < tokens.length; k++) {
    const t = tokens[k];
    const isModuleExports = t.value === "module" && tokens[k + 1]?.value === "." && tokens[k + 2]?.value === "exports";
    const isBareExports = t.value === "exports" && tokens[k - 1]?.value !== ".";
    if (!isModuleExports && !isBareExports) continue;
    const after = isModuleExports ? k + 3 : k + 1;
    if (tokens[after]?.value === "." && tokens[after + 1]?.type === "id" && tokens[after + 2]?.value === "=") {
      names.add(tokens[after + 1].value);
      continue;
    }
    if (isModuleExports && tokens[after]?.value === "=") {
      const value = after + 1;
      if (tokens[value]?.value === "{") {
        const close = matchingClose(tokens, value);
        if (!readObjectLiteralKeys(tokens, value, close, file, names, cache, seen)) readable = false;
      } else if (isRequireCall(tokens, value) && tokens[value + 2].value.startsWith(".")) {
        const target = resolveTarget(file, tokens[value + 2].value);
        const inner = target && exportsOf(target, cache, seen);
        if (inner) for (const n of inner) names.add(n); else readable = false;
      } else {
        readable = false;
      }
    }
  }
  const result = readable ? names : null;
  cache.set(file, result);
  return result;
}

function readObjectLiteralKeys(tokens, open, close, file, names, cache, seen) {
  let k = open + 1;
  let readable = true;
  while (k < close) {
    const t = tokens[k];
    if (t.value === "...") {
      if (isRequireCall(tokens, k + 1) && tokens[k + 3].value.startsWith(".")) {
        const target = resolveTarget(file, tokens[k + 3].value);
        const inner = target && exportsOf(target, cache, seen);
        if (inner) for (const n of inner) names.add(n); else readable = false;
      } else if (tokens[k + 1]?.type === "id" && (tokens[k + 2]?.value === "," || k + 2 === close)) {
        const local = localObjectKeys(tokens, tokens[k + 1].value);
        if (local) for (const n of local) names.add(n); else readable = false;
      } else {
        readable = false;
      }
    } else {
      let keyIndex = k;
      if ((t.value === "async" || t.value === "get" || t.value === "set") && (tokens[k + 1]?.type === "id" || tokens[k + 1]?.type === "str")) keyIndex = k + 1;
      const key = tokens[keyIndex];
      if (key.type === "id" || key.type === "str") names.add(key.value);
      else if (key.value === "[") readable = false;
    }
    // Skip to the next top-level comma.
    while (k < close && tokens[k].value !== ",") {
      if (tokens[k].type === "punc" && tokens[k].value in { "(": 1, "[": 1, "{": 1 }) k = matchingClose(tokens, k);
      k++;
    }
    k++;
  }
  return readable;
}

// Keys of a file-level "const name = { ... }" plus every "name.key =" assignment.
function localObjectKeys(tokens, name) {
  const keys = new Set();
  let declared = false;
  for (let k = 0; k < tokens.length - 3; k++) {
    if (tokens[k].value === "const" && tokens[k + 1].value === name && tokens[k + 2].value === "=" && tokens[k + 3].value === "{") {
      const close = matchingClose(tokens, k + 3);
      if (!readObjectLiteralKeys(tokens, k + 3, close, null, keys, new Map(), new Set())) return null;
      declared = true;
    }
    if (tokens[k].value === name && tokens[k - 1]?.value !== "." && tokens[k + 1].value === "." && tokens[k + 2].type === "id" && tokens[k + 3].value === "=") {
      keys.add(tokens[k + 2].value);
    }
  }
  return declared ? keys : null;
}

// Each use: { name, target spec, line }.
function usesIn(file) {
  const tokens = tokenize(fs.readFileSync(file, "utf8"));
  const uses = [];
  const namespaces = new Map();
  const namespaceLines = new Map();
  for (let k = 0; k < tokens.length; k++) {
    if (!isRequireCall(tokens, k)) continue;
    const spec = tokens[k + 2].value;
    if (!spec.startsWith(".") || spec.split("/").includes("node_modules")) continue;
    const line = tokens[k].line;
    if (tokens[k + 4]?.value === "." && tokens[k + 5]?.type === "id") {
      uses.push({ name: tokens[k + 5].value, spec, line, requireLine: line });
    }
    if (tokens[k - 1]?.value !== "=") continue;
    const binding = tokens[k - 2];
    if (binding?.type === "id" && /^(const|let|var)$/.test(tokens[k - 3]?.value || "")) {
      namespaces.set(binding.value, spec);
      namespaceLines.set(binding.value, line);
    } else if (binding?.value === "}") {
      let open = k - 2;
      let depth = 0;
      for (; open >= 0; open--) {
        if (tokens[open].value === "}") depth++;
        else if (tokens[open].value === "{" && --depth === 0) break;
      }
      if (!/^(const|let|var)$/.test(tokens[open - 1]?.value || "")) continue;
      for (let j = open + 1; j < k - 2; j++) {
        const t = tokens[j];
        if (t.type !== "id" && t.type !== "str") continue;
        const before = tokens[j - 1].value;
        if (before !== "{" && before !== ",") continue;
        uses.push({ name: t.value, spec, line: t.line, requireLine: line });
        while (j < k - 2 && tokens[j].value !== ",") {
          if (tokens[j].value === "{" || tokens[j].value === "[") j = matchingClose(tokens, j);
          j++;
        }
      }
    }
  }
  if (namespaces.size) {
    for (let k = 1; k < tokens.length - 2; k++) {
      const t = tokens[k];
      if (t.type !== "id" || !namespaces.has(t.value)) continue;
      if (tokens[k - 1].value === "." || tokens[k - 1].value === "?.") continue;
      if (tokens[k + 1].value !== "." || tokens[k + 2].type !== "id") continue;
      if (tokens[k + 3]?.value === "=" ) continue;
      uses.push({ name: tokens[k + 2].value, spec: namespaces.get(t.value), line: t.line, requireLine: namespaceLines.get(t.value) });
    }
  }
  return uses;
}

function check(root, files = listJsFiles(root)) {
  const cache = new Map();
  const violations = [];
  const rel = (f) => path.relative(root, f);
  for (const file of files) {
    for (const use of usesIn(file)) {
      const target = resolveTarget(file, use.spec);
      const where = rel(file) + ":" + use.line;
      if (!target) {
        violations.push("REQUIRE:MISSING_MODULE: require(\"" + use.spec + "\") points at no file at " + rel(file) + ":" + use.requireLine + ". Fix: correct the path, or remove the require.");
        continue;
      }
      if (rel(target).split(path.sep).includes("node_modules")) continue;
      const names = exportsOf(target, cache);
      if (names === null) {
        violations.push("REQUIRE:UNREADABLE_EXPORTS: " + rel(target) + " has an export shape this check cannot read, so " + use.name + " is unchecked at " + where + ". Fix: export a plain object literal (module.exports = { name, ... }) or module.exports.name = ... in " + rel(target) + ".");
        continue;
      }
      if (!names.has(use.name)) {
        violations.push("REQUIRE:MISSING_EXPORT: " + use.name + " is taken from " + rel(target) + ", which does not export it, at " + where + ". Fix: remove " + use.name + " from the require, or add it to module.exports in " + rel(target) + ".");
      }
    }
  }
  return [...new Set(violations)];
}

const BASELINE = path.join(__dirname, "require-exports-baseline.json");

// Known violations per file, each with a reason. A file over its count fails; a file
// under it fails too, so the number only goes down.
function applyBaseline(violations, baseline) {
  const counts = new Map();
  for (const line of violations) {
    const file = line.match(/ at ([^ :]+):\d+\. Fix:/)[1];
    counts.set(file, (counts.get(file) || 0) + 1);
  }
  const out = [];
  for (const line of violations) {
    const file = line.match(/ at ([^ :]+):\d+\. Fix:/)[1];
    if (counts.get(file) !== baseline[file]?.count) out.push(line);
  }
  for (const [file, entry] of Object.entries(baseline)) {
    const now = counts.get(file) || 0;
    if (now < entry.count) {
      out.push("REQUIRE:BASELINE_STALE: " + file + " now has " + now + " require violations, below its baseline of " + entry.count + ", at scripts/verify/require-exports-baseline.json:1. Fix: set its count to " + now + (now === 0 ? " by deleting the entry" : "") + " in scripts/verify/require-exports-baseline.json.");
    }
  }
  return out;
}

function stagedJs(root) {
  const out = execFileSync("git", ["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMRD"], { cwd: root, encoding: "utf8" });
  return out.split("\0").filter((f) => f.endsWith(".js"));
}

function main(argv) {
  const rootIndex = argv.indexOf("--root");
  const root = rootIndex >= 0 ? path.resolve(argv[rootIndex + 1]) : process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
  // A staged change to one module can break a require in an unstaged file, so a staged
  // JS change still scans the whole tree.
  if (argv.includes("--staged") && stagedJs(root).length === 0) return 0;
  const baseline = fs.existsSync(BASELINE) && rootIndex < 0 ? JSON.parse(fs.readFileSync(BASELINE, "utf8")) : {};
  const violations = applyBaseline(check(root), baseline);
  for (const line of violations) console.error(line);
  return violations.length ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { check, applyBaseline, exportsOf, usesIn, listJsFiles };
