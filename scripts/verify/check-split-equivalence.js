#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-split-equivalence.js <base-ref> [head-ref]
//   node scripts/verify/check-split-equivalence.js --list <ref>
//
// Fails when a test that exists on the base ref is missing on the head ref, or
// when the head declares the same suite struct in more than one file.
// Tests are Swift funcs under parentodo-ios/ParentodoTests and ParentodoUITests,
// plus JS titles (test/it) in scripts/**/*.test.js and functions/test/**/*.js.
// Names are keyed globally, so moving a test between files is fine.
// Run it from inside the repo: the repo is the git toplevel of the working directory.
//
// A deliberate rename goes through scripts/verify/split-equivalence-renames.json (read from the head ref): a JSON
// array of {file, from, to, reason, commit}. A dropped name is accepted only when an entry names it exactly (no
// wildcard) in the file it was dropped from and "to" exists in the head in that same file. An entry whose "from"
// still exists in the head, or whose "to" is missing there, fails the check.

const { spawnSync } = require("node:child_process");

const SWIFT_ROOTS = ["parentodo-ios/ParentodoTests", "parentodo-ios/ParentodoUITests"];
const TEST_ROOT = SWIFT_ROOTS[0];
const JS_ROOTS = ["scripts", "functions/test"];
const RENAMES_FILE = "scripts/verify/split-equivalence-renames.json";
const RENAME_FIELDS = ["file", "from", "to", "reason", "commit"];

function repoRoot() {
  const top = spawnSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" });
  return top.status === 0 ? top.stdout.trim() : process.cwd();
}

const REPO_ROOT = repoRoot();

function isTestFile(file) {
  if (file.endsWith(".swift")) return SWIFT_ROOTS.some((root) => file.startsWith(`${root}/`));
  if (!file.endsWith(".js")) return false;
  return (file.startsWith("scripts/") && file.endsWith(".test.js")) || file.startsWith("functions/test/");
}

function git(args, input) {
  const result = spawnSync("git", args, { cwd: REPO_ROOT, encoding: "utf8", input, maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) return null;
  return result.stdout;
}

function filesAt(ref) {
  const listing = git(["ls-tree", "-r", "-z", "--name-only", ref, "--", ...SWIFT_ROOTS, ...JS_ROOTS]);
  if (listing === null) return null;
  const files = {};
  for (const file of listing.split("\0")) {
    if (!isTestFile(file)) continue;
    const text = git(["show", `${ref}:${file}`]);
    if (text === null) continue;
    files[file] = text;
  }
  return files;
}

const JS_TITLE = /^[ \t]*(?:await\s+)?(?:\w+\.)?(?:test|it)(?:\.(only|skip|todo))?\s*\(\s*(["'`])((?:\\.|(?!\2)[^\\\n])*)\2/gm;
const JS_GROUP = /\b(?:describe|suite)(?:\.(only|skip|todo))?\s*\(/g;
const JS_OFF_OPTION = /\b(?:skip|todo)\s*:\s*(?!false\b|0\b|null\b|undefined\b|""|'')\S/;

// Blanks block comments (keeping newlines) so a commented-out test is not a test. String literals are skipped so a
// glob such as "a/**/b" does not open a comment.
function stripBlockComments(text, { nested, quotes }) {
  let out = "";
  let depth = 0;
  for (let i = 0; i < text.length; ) {
    const two = text.substr(i, 2);
    if (depth > 0) {
      if (nested && two === "/*") { depth += 1; out += "  "; i += 2; }
      else if (two === "*/") { depth -= 1; out += "  "; i += 2; }
      else { out += text[i] === "\n" ? "\n" : " "; i += 1; }
      continue;
    }
    if (two === "/*") { depth = 1; out += "  "; i += 2; continue; }
    if (two === "//") {
      const end = text.indexOf("\n", i);
      const stop = end === -1 ? text.length : end;
      out += text.slice(i, stop);
      i = stop;
      continue;
    }
    if (quotes.includes(text[i])) {
      const end = stringEnd(text, i);
      out += text.slice(i, end);
      i = end;
      continue;
    }
    out += text[i];
    i += 1;
  }
  return out;
}

function stringEnd(text, start) {
  const quote = text[start];
  let i = start + 1;
  while (i < text.length && text[i] !== quote) {
    if (text[i] === "\\") i += 1;
    else if (text[i] === "\n" && quote !== "`") return i;
    i += 1;
  }
  return Math.min(i + 1, text.length);
}

// Swift: drops #if false regions up to the matching #endif (or #else, which is live), one blank line per line.
function stripSwiftDisabledRegions(text) {
  const out = [];
  let depth = 0;
  let disabledAt = 0;
  for (const line of text.split("\n")) {
    const directive = line.trim();
    if (/^#if\b/.test(directive)) {
      depth += 1;
      if (!disabledAt && /^#if\s+false\s*(\/\/.*)?$/.test(directive)) disabledAt = depth;
      out.push("");
      continue;
    }
    if (/^#endif\b/.test(directive)) {
      if (disabledAt === depth) disabledAt = 0;
      depth -= 1;
      out.push("");
      continue;
    }
    if (/^#else\b/.test(directive) && disabledAt === depth) {
      disabledAt = 0;
      out.push("");
      continue;
    }
    out.push(disabledAt ? "" : line);
  }
  return out.join("\n");
}

// Top-level arguments of the call whose "(" is at open, and the index just past its ")".
function callArgs(text, open) {
  const args = [];
  let depth = 0;
  let from = open + 1;
  for (let i = open; i < text.length; i += 1) {
    const c = text[i];
    if (c === '"' || c === "'" || c === "`") { i = stringEnd(text, i) - 1; continue; }
    if (c === "/" && text[i + 1] === "/") { const nl = text.indexOf("\n", i); i = nl === -1 ? text.length : nl; continue; }
    if (c === "(" || c === "[" || c === "{") depth += 1;
    else if (c === ")" || c === "]" || c === "}") {
      depth -= 1;
      if (depth === 0) { args.push(text.slice(from, i)); return { args, end: i + 1 }; }
    } else if (c === "," && depth === 1) { args.push(text.slice(from, i)); from = i + 1; }
  }
  return { args, end: text.length };
}

function switchedOff(modifier, args) {
  if (modifier === "skip" || modifier === "todo") return true;
  const options = (args[1] || "").trim();
  return options.startsWith("{") && JS_OFF_OPTION.test(options);
}

function addName(names, name, file) {
  if (!names.has(name)) names.set(name, []);
  names.get(name).push(file);
}

function jsTitles(names, file, source) {
  const text = stripBlockComments(source, { nested: false, quotes: "\"'`" });
  const off = [];
  for (const group of text.matchAll(JS_GROUP)) {
    const open = group.index + group[0].length - 1;
    const { args, end } = callArgs(text, open);
    if (switchedOff(group[1], args)) off.push([group.index, end]);
  }
  for (const match of text.matchAll(JS_TITLE)) {
    if (match[2] === "`" && match[3].includes("${")) continue;
    const { args, end } = callArgs(text, text.indexOf("(", match.index));
    if (switchedOff(match[1], args)) {
      off.push([match.index, end]);
      continue;
    }
    if (off.some(([from, to]) => match.index >= from && match.index < to)) continue;
    addName(names, `js: ${match[3]}`, file);
  }
}

function attributeBlock(lines, funcLine) {
  let previous = funcLine - 1;
  while (previous >= 0 && lines[previous].trim() === "") previous -= 1;
  const block = [];
  for (let j = previous; j >= 0; j -= 1) {
    const line = lines[j].trim();
    if (line === "" || line.startsWith("}") || line.endsWith("{")) break;
    block.unshift(line);
  }
  return block.join("\n");
}

const SWIFT_SKIP_BODY = /^(?:throw\s+XCTSkip\s*\(|try\s+XCTSkipIf\s*\(\s*true\b|try\s+XCTSkipUnless\s*\(\s*false\b)/;

function swiftBodySkips(lines, funcLine) {
  const rest = lines.slice(funcLine).join("\n");
  const open = rest.indexOf("{");
  if (open === -1) return false;
  return SWIFT_SKIP_BODY.test(rest.slice(open + 1).replace(/^(?:\s|\/\/[^\n]*)+/, ""));
}

const SWIFT_MODIFIERS = "private|fileprivate|internal|public|open|static|class|final|override|nonisolated|mutating|indirect";

// The declaration on this line when everything before the keyword is attributes and modifiers, e.g.
// "@MainActor @Test(.tags(.a), .disabled()) func name(". Returns the name and that same-line prefix.
function swiftDeclaration(line, keywords) {
  const match = new RegExp(`\\b(?:${keywords})\\s+(\\w+)\\s*${keywords === "func" ? "[<(]" : ""}`).exec(line);
  if (!match) return null;
  const prefix = line.slice(0, match.index);
  let bare = prefix.replace(/"(?:\\.|[^"\\])*"/g, '""');
  while (/\([^()]*\)/.test(bare)) bare = bare.replace(/\([^()]*\)/g, "");
  if (!new RegExp(`^\\s*(?:@[\\w.]+\\s*|(?:${SWIFT_MODIFIERS})\\s+)*$`).test(bare)) return null;
  return { name: match[1], prefix };
}

// Line indexes inside the braces of a type whose @Suite trait list says .disabled: Swift Testing skips every test it
// declares, nested suites included.
function disabledSuiteLines(lines) {
  const off = new Set();
  for (let i = 0; i < lines.length; i += 1) {
    const declared = swiftDeclaration(lines[i], "struct|class|enum|actor|extension");
    if (!declared) continue;
    const attributes = `${attributeBlock(lines, i)}\n${declared.prefix}`;
    if (!/@Suite\b/.test(attributes) || !/\.disabled\b/.test(attributes)) continue;
    let depth = 0;
    let opened = false;
    for (let j = i; j < lines.length; j += 1) {
      for (const ch of lines[j].replace(/"(?:\\.|[^"\\])*"/g, '""')) {
        if (ch === "{") { depth += 1; opened = true; }
        if (ch === "}") depth -= 1;
      }
      off.add(j);
      if (opened && depth <= 0) break;
    }
  }
  return off;
}

function testNames(files) {
  const names = new Map();
  for (const [file, text] of Object.entries(files)) {
    if (file.endsWith(".js")) {
      jsTitles(names, file, text);
      continue;
    }
    const lines = stripSwiftDisabledRegions(stripBlockComments(text, { nested: true, quotes: '"' })).split("\n");
    const offLines = disabledSuiteLines(lines);
    for (let i = 0; i < lines.length; i += 1) {
      const declared = swiftDeclaration(lines[i], "func");
      if (!declared || offLines.has(i)) continue;
      const { name } = declared;
      const attributes = `${attributeBlock(lines, i)}\n${declared.prefix}`;
      const marked = /@Test\b/.test(attributes);
      if (!name.startsWith("test") && !marked) continue;
      if (marked && /\.disabled\b/.test(attributes)) continue;
      if (swiftBodySkips(lines, i)) continue;
      addName(names, name, file);
    }
  }
  return names;
}

function suiteStructs(files) {
  const structs = new Map();
  for (const [file, text] of Object.entries(files)) {
    if (!file.endsWith(".swift") || !file.startsWith(`${TEST_ROOT}/`)) continue;
    const lines = text.split("\n");
    for (let i = 0; i < lines.length; i += 1) {
      if (!/^@Suite\b/.test(lines[i])) continue;
      for (let j = i + 1; j < Math.min(i + 6, lines.length); j += 1) {
        const declared = /^struct (\w+)/.exec(lines[j]);
        if (!declared) continue;
        if (!structs.has(declared[1])) structs.set(declared[1], []);
        structs.get(declared[1]).push(file);
        break;
      }
    }
  }
  return structs;
}

function parseRenames(text) {
  if (text === null) return { entries: [], errors: [] };
  let data;
  try {
    data = JSON.parse(text);
  } catch (error) {
    return { entries: [], errors: [`${RENAMES_FILE} is not valid JSON: ${error.message}`] };
  }
  if (!Array.isArray(data)) return { entries: [], errors: [`${RENAMES_FILE} must be a JSON array`] };
  const entries = [];
  const errors = [];
  data.forEach((item, index) => {
    const bad = RENAME_FIELDS.filter((field) => !item || typeof item[field] !== "string" || item[field].trim() === "");
    if (bad.length) errors.push(`rename entry #${index + 1} needs a non-empty string for: ${bad.join(", ")}`);
    else entries.push(item);
  });
  return { entries, errors };
}

function renameProblems(entries, headNames) {
  const errors = [];
  for (const entry of entries) {
    const label = `rename entry '${entry.from}' -> '${entry.to}' (${entry.file})`;
    if (headNames.has(entry.from)) errors.push(`${label}: "from" still exists in head, remove the stale entry`);
    if (!(headNames.get(entry.to) || []).includes(entry.file)) errors.push(`${label}: "to" '${entry.to}' is missing in ${entry.file} in head`);
  }
  return errors;
}

function compare(baseFiles, headFiles, renames = []) {
  const baseNames = testNames(baseFiles);
  const headNames = testNames(headFiles);
  const renameErrors = renameProblems(renames, headNames);
  const valid = renames.filter((entry) => (headNames.get(entry.to) || []).includes(entry.file) && !headNames.has(entry.from));
  const missing = [];
  for (const [name, files] of baseNames) {
    if (headNames.has(name)) continue;
    if (valid.some((entry) => entry.from === name && files.includes(entry.file))) continue;
    missing.push({ name, file: files[0] });
  }
  const duplicates = [];
  for (const [name, files] of suiteStructs(headFiles)) {
    const unique = [...new Set(files)];
    if (unique.length > 1) duplicates.push({ name, files: unique });
  }
  return {
    missing: missing.sort((a, b) => a.name.localeCompare(b.name)),
    duplicates: duplicates.sort((a, b) => a.name.localeCompare(b.name)),
    renameErrors,
    baseCount: baseNames.size,
    headCount: headNames.size,
  };
}

function main(argv) {
  const listIndex = argv.indexOf("--list");
  if (listIndex !== -1) {
    const ref = argv[listIndex + 1];
    const files = filesAt(ref);
    if (!files) {
      console.log(`[split-equivalence] ERROR cannot read ${ref}`);
      return 2;
    }
    for (const name of [...testNames(files).keys()].sort()) console.log(name);
    return 0;
  }

  const base = argv[0] || "dev/build";
  const head = argv[1] || "HEAD";
  const baseFiles = filesAt(base);
  const headFiles = filesAt(head);
  if (!baseFiles || !headFiles) {
    console.log(`[split-equivalence] ERROR cannot read ${!baseFiles ? base : head}`);
    return 2;
  }

  const parsed = parseRenames(git(["show", `${head}:${RENAMES_FILE}`]));
  const { missing, duplicates, renameErrors, baseCount, headCount } = compare(baseFiles, headFiles, parsed.entries);
  let failed = false;
  for (const message of [...parsed.errors, ...renameErrors]) {
    console.log(`[split-equivalence] ERROR ${message}`);
    failed = true;
  }
  for (const { name, file } of missing) {
    console.log(`[split-equivalence] ERROR test '${name}' exists in ${base} (${file}) but is gone in ${head}`);
    failed = true;
  }
  for (const { name, files } of duplicates) {
    console.log(`[split-equivalence] ERROR suite struct '${name}' is declared in ${files.length} files: ${files.join(", ")}`);
    failed = true;
  }
  if (failed) {
    console.log(`[split-equivalence] ${missing.length} dropped test(s), ${duplicates.length} duplicated suite struct(s), ${parsed.errors.length + renameErrors.length} bad rename entr(ies) between ${base} and ${head}`);
    return 1;
  }
  console.log(`[split-equivalence] ${headCount} test names in ${head} cover every name in ${base} (${baseCount}); no duplicated suite structs`);
  return 0;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { parseRenames, testNames, suiteStructs, compare, filesAt };
