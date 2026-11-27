#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-split-equivalence.js [--self] <base-ref> [head-ref]   (--self: refuse removed-feature entries)
//   node scripts/verify/check-split-equivalence.js --list <ref>
//
// Fails when a test that exists on the base ref is missing on the head ref, or
// when the head declares the same suite struct in more than one file.
// Tests are Swift funcs under parentodo-ios/ParentodoTests and ParentodoUITests,
// plus JS titles (test/it) in scripts/**/*.test.js and functions/test/**/*.js.
// Names are keyed globally and counted, so moving a test between files is fine, but a name that base has twice (in
// two files) must still be there twice: dropping one copy is a dropped test.
// Run it from inside the repo: the repo is the git toplevel of the working directory.
//
// A deliberate change goes through scripts/verify/split-equivalence-renames.json (read from the head ref), a JSON array:
// - a rename {file, from, to, reason, commit}: "to" must exist in the head in that file, and the head must have "to"
//   at least as often as the base plus the active renames into it (so a rename cannot hide the loss of another test);
// - a test of a removed feature {file, from, removed: true, reason, commit}. A self receipt never covers a range that
//   uses one (--self, from scripts/review/lib/self-eligible.sh).
// "commit" is a 7-40 digit hex sha. An entry is active only for the change that made it: base has "from" in "file", and
// "commit" is a commit after base and an ancestor of head whose own change has fewer copies of "from" in "file". A
// commit cannot hold its own sha, so the changing commit writes "0000000" (active only in --staged, and only when
// HEAD's list does not hold it yet) and a follow-up commit sets the real sha (required by --all and the CLI). Any other entry is history: it
// excuses nothing and is not checked. Each active entry excuses one copy, in its own file only: a (file, from) may
// have at most as many active entries as that file loses copies, an entry whose file keeps every copy is stale, and an
// identical entry twice fails. The head must have each base name at least (base count - active entries out of it)
// times. Names are exact (no wildcard). An entry with a problem excuses nothing.

const { spawnSync } = require("node:child_process");
const { changedPaths } = require("./lib/changed-paths");
const { backtickTitleAt } = require("../../functions/tools/js-tokens");

const SWIFT_ROOTS = ["parentodo-ios/ParentodoTests", "parentodo-ios/ParentodoUITests"];
const TEST_ROOT = SWIFT_ROOTS[0];
const JS_ROOTS = ["scripts", "functions/test"];
const RENAMES_FILE = "scripts/verify/split-equivalence-renames.json";
const RENAME_FIELDS = ["file", "from", "to", "reason", "commit"];
const REMOVED_FIELDS = ["file", "from", "reason", "commit"];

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

// Every test file at ref, read in one git process: ls-tree names the blobs, cat-file --batch prints them.
function filesAt(ref) {
  const listing = git(["ls-tree", "-r", "-z", ref, "--", ...SWIFT_ROOTS, ...JS_ROOTS]);
  if (listing === null) return null;
  const blobs = [];
  for (const entry of listing.split("\0")) {
    const match = /^\d+ blob ([0-9a-f]+)\t(.+)$/s.exec(entry);
    if (match && isTestFile(match[2])) blobs.push({ sha: match[1], file: match[2] });
  }
  const result = spawnSync("git", ["cat-file", "--batch"], {
    cwd: REPO_ROOT, input: blobs.map(({ sha }) => `${sha}\n`).join(""), maxBuffer: 512 * 1024 * 1024,
  });
  if (result.status !== 0) return null;
  const out = result.stdout;
  const files = {};
  let at = 0;
  for (const { file } of blobs) {
    const headerEnd = out.indexOf(10, at);
    const size = Number(out.toString("utf8", at, headerEnd).split(" ")[2]);
    files[file] = out.toString("utf8", headerEnd + 1, headerEnd + 1 + size);
    at = headerEnd + 1 + size + 1;
  }
  return files;
}

const JS_TITLE = /^[ \t]*(?:await\s+)?(?:\w+\.)?(?:test|it)(?:\.(only|skip|todo))?\s*\(\s*(?:(["'])((?:\\.|(?!\2)[^\\\n])*)\2|(`))/gm;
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
    const { args, end } = callArgs(text, text.indexOf("(", match.index));
    if (switchedOff(match[1], args)) {
      off.push([match.index, end]);
      continue;
    }
    if (off.some(([from, to]) => match.index >= from && match.index < to)) continue;
    addName(names, `js: ${match[4] ? backtickTitleAt(text, match.index, file) : match[3]}`, file);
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
    const removed = Boolean(item) && "removed" in item;
    if (removed && (item.removed !== true || "to" in item)) {
      errors.push(`entry #${index + 1} has "removed", which must be true and comes without "to" (a test of a removed feature)`);
      return;
    }
    const bad = (removed ? REMOVED_FIELDS : RENAME_FIELDS).filter((field) => !item || typeof item[field] !== "string" || item[field].trim() === "");
    if (bad.length) errors.push(`${removed ? "removed-feature" : "rename"} entry #${index + 1} needs a non-empty string for: ${bad.join(", ")}`);
    else if (!/^[0-9a-f]{7,40}$/.test(item.commit)) {
      errors.push(`${removed ? "removed-feature" : "rename"} entry #${index + 1} needs "commit" as a 7-40 digit hex sha, not '${item.commit}' (write 0000000 in the changing commit and the real sha in a follow-up commit)`);
    } else entries.push(item);
  });
  return { entries, errors };
}

// How often name occurs in names (a Map of name -> files, one per occurrence), in one file or in all.
function countOf(names, name, file) {
  const files = names.get(name) || [];
  return file === undefined ? files.length : files.filter((at) => at === file).length;
}

// Each problem is { entry, text, fix }. An entry is active (it can excuse a copy) only when base has "from" in its
// file and its commit belongs to this change: opts.staged accepts only a placeholder entry that HEAD's list does not
// already hold (opts.headKeys; the staged change has no sha yet); otherwise opts.commitInRange(entry) must accept the commit, and without either (a unit call) every entry with
// "from" in base is active. An inactive entry is history: it excuses nothing and is not checked. opts.self refuses
// every active removed-feature entry. An entry with a problem excuses nothing.
const PLACEHOLDER = "0000000";
const entryKey = (entry) => JSON.stringify([entry.file, entry.from, entry.removed ? null : entry.to, entry.reason, entry.commit]);
const isOurs = (entry, opts) => (opts.staged
  ? entry.commit === PLACEHOLDER && !(opts.headKeys && opts.headKeys.has(entryKey(entry)))
  : !opts.commitInRange || (entry.commit !== PLACEHOLDER && opts.commitInRange(entry)));
function renameProblems(entries, headNames, baseNames = new Map(), opts = {}) {
  const problems = [];
  const inBase = (entry) => countOf(baseNames, entry.from, entry.file);
  const liveList = entries.filter((entry) => inBase(entry) > 0 && isOurs(entry, opts));
  const live = new Set(liveList);
  const tally = (key) => { const map = new Map(); for (const entry of liveList) map.set(key(entry), (map.get(key(entry)) || 0) + 1); return map; };
  const into = tally((entry) => (entry.removed ? null : entry.to));
  const perFile = tally((entry) => `${entry.file}\n${entry.from}`);
  const same = tally(entryKey);
  for (const entry of entries) {
    const label = entry.removed ? `removed-feature entry '${entry.from}' (${entry.file})` : `rename entry '${entry.from}' -> '${entry.to}' (${entry.file})`;
    const add = (text, fix) => problems.push({ entry, text: `${label}: ${text}`, fix });
    const had = inBase(entry);
    const lost = had - countOf(headNames, entry.from, entry.file);
    if (!live.has(entry)) {
      // Say why an entry for a copy this change loses does not excuse it.
      if (had && lost > 0) {
        if (entry.commit === PLACEHOLDER && !opts.staged) add(`"commit" is still ${PLACEHOLDER}`, `set "commit" to the sha of the commit that changes the test (git log --oneline <base>..HEAD -- ${entry.file})`);
        else add(`"commit" '${entry.commit}' is not a commit of this change that removes the test from ${entry.file}, so the entry excuses nothing here`,
          opts.staged ? `write a new entry for this change with "commit": "${PLACEHOLDER}" and set the sha in a follow-up commit` : `restore the test, or name the commit of this change that removes it`);
      }
      continue;
    }
    if (same.get(entryKey(entry)) > 1) add("the same entry is in the list more than once", "keep one copy of this entry");
    const naming = perFile.get(`${entry.file}\n${entry.from}`);
    if (lost <= 0) add(`"from" still exists in head in ${entry.file}, remove the stale entry`, "delete this entry, the test is still there");
    else if (naming > lost) {
      add(`${naming} entries name '${entry.from}' in ${entry.file}, but that file loses only ${lost} of its ${had} cop(ies); an entry excuses one copy in its own file only`,
        "keep one entry per copy the change removes from that file");
    }
    if (entry.removed) {
      if (opts.self) add("a test of a removed feature needs an independent receipt", "ask an independent reviewer to review this range; a self receipt cannot cover removed tests");
    } else if (!countOf(headNames, entry.to, entry.file)) {
      add(`"to" '${entry.to}' is missing in ${entry.file} in head`, `set "to" to the name the test has now in ${entry.file}`);
    } else {
      const base = countOf(baseNames, entry.to);
      const need = base + into.get(entry.to);
      const have = countOf(headNames, entry.to);
      if (have < need) {
        add(`"to" '${entry.to}' is in head ${have} time(s), but base has it ${base} time(s) and ${into.get(entry.to)} entr(ies) rename into it, so head needs ${need}; the rename would hide a lost test`,
          "rename the test to a name no other test has, or restore the dropped test");
      }
    }
  }
  return problems;
}

function compare(baseFiles, headFiles, renames = [], opts = {}) {
  const baseNames = testNames(baseFiles);
  const headNames = testNames(headFiles);
  const problems = renameProblems(renames, headNames, baseNames, opts);
  const renameErrors = problems.map((problem) => problem.text);
  // Only an active entry with no problem excuses; renameProblems reports every inactive entry that matters.
  const valid = renames.filter((entry) => !problems.some((problem) => problem.entry === entry));
  const used = valid.filter((entry) => countOf(baseNames, entry.from, entry.file) > 0
    && isOurs(entry, opts));
  const out = new Map();
  for (const entry of used) out.set(entry.from, (out.get(entry.from) || 0) + 1);
  const missing = [];
  for (const [name, files] of baseNames) {
    const need = files.length - (out.get(name) || 0);
    const have = countOf(headNames, name);
    if (have >= need) continue;
    const lost = [...new Set(files)].find((file) => countOf(headNames, name, file) < countOf(baseNames, name, file)
      && !used.some((entry) => entry.from === name && entry.file === file));
    missing.push({ name, file: lost || files[0], base: files.length, head: have });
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
    renameProblems: problems,
    removedUsed: used.filter((entry) => entry.removed),
    baseCount: baseNames.size,
    headCount: headNames.size,
  };
}

// opts.commitInRange for base..head: the entry's commit is after base, an ancestor of head, and its own change has
// fewer copies of "from" in "file" than its parent.
function removingCommit(base, head) {
  return (entry) => {
    const sha = git(["rev-parse", "--verify", "--quiet", `${entry.commit}^{commit}`]);
    if (!sha) return false;
    const commit = sha.trim();
    if (git(["merge-base", "--is-ancestor", commit, head]) === null) return false;
    if (git(["merge-base", "--is-ancestor", commit, base]) !== null) return false;
    const copies = (rev) => {
      const text = git(["show", `${rev}:${entry.file}`]);
      return text === null ? 0 : countOf(testNames({ [entry.file]: text }), entry.from, entry.file);
    };
    return copies(`${commit}^`) > copies(commit);
  };
}

const HOOK_ID = "TEST_RENAME";

// The 1-based line of the first line in text that holds needle, or 1.
function lineOf(text, needle) {
  const at = (text || "").indexOf(needle);
  return at === -1 ? 1 : text.slice(0, at).split("\n").length;
}

// Git-hook check (scripts/verify/checks.d/63-test-renames.sh). --staged: when the index changes a test file or the
// rename list, the staged tree against HEAD. --all: HEAD against every merge base it has with dev/build and
// origin/dev/build (lib/landing-base.js: the remote side of a push to dev/build, never HEAD itself; with no base it
// fails), the range a landing checks; a finding against any base fails. One line per finding in the checks.d form.
function hookMain(mode) {
  let bases;
  let head;
  let headLabel;
  if (mode === "--staged") {
    let staged;
    try {
      staged = changedPaths({ root: REPO_ROOT, staged: true });
    } catch (error) {
      return fail(`git diff --cached failed: ${error.message.trim()}`);
    }
    if (!staged.some((file) => isTestFile(file) || file === RENAMES_FILE)) return 0;
    if (git(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"]) === null) return 0;
    const tree = git(["write-tree"]);
    if (tree === null) return fail("git write-tree failed");
    [bases, head, headLabel] = [["HEAD"], tree.trim(), "the staged change"];
  } else {
    // The landing base (lib/landing-base.js). An unknown base fails: passing would check nothing. Required here, not at
    // the top, so a copy of this file that only compares two refs needs no lib.
    const { landingBase } = require("./lib/landing-base.js");
    const landing = landingBase(REPO_ROOT);
    if (landing.error === "no-ref") {
      console.log(`${HOOK_ID}: neither dev/build nor origin/dev/build is in this clone, so the tests of HEAD cannot be compared with the landing base, at scripts/verify/check-split-equivalence.js:1. Fix: git fetch origin dev/build, then run the same git command again.`);
      return 1;
    }
    if (landing.error === "head-is-ref") {
      console.log(`${HOOK_ID}: HEAD is the tip of ${landing.refs.join(" and ")} and no remote side of the push is known, so its tests cannot be compared with what landed before, at scripts/verify/check-split-equivalence.js:1. Fix: git fetch origin dev/build, then run the same git command again.`);
      return 1;
    }
    if (landing.error) {
      console.log(`${HOOK_ID}: HEAD and ${landing.refs.join(" and ")} share no commit here (a shallow or unrelated clone), so the tests of HEAD cannot be compared with the landing base, at scripts/verify/check-split-equivalence.js:1. Fix: git fetch --unshallow origin, or git fetch origin dev/build, then run the same git command again.`);
      return 1;
    }
    bases = landing.commits;
    [head, headLabel] = ["HEAD", "HEAD"];
  }
  const lines = [];
  for (const base of bases) {
    const found = compareAt(base, head, headLabel);
    if (found.unreadable) return fail(`cannot read the test files of ${found.unreadable}`);
    lines.push(...found);
  }
  const unique = [...new Set(lines)];
  for (const line of unique) console.log(`${HOOK_ID}: ${line}.`);
  return unique.length ? 1 : 0;
}

// The violation lines of head against one base (without the HOOK_ID prefix), or throws a fail line.
function compareAt(base, head, headLabel) {
  const baseFiles = filesAt(base);
  const headFiles = filesAt(head);
  if (!baseFiles || !headFiles) return { unreadable: !baseFiles ? base : head };
  const renamesText = git(["show", `${head}:${RENAMES_FILE}`]);
  const parsed = parseRenames(renamesText);
  // A staged tree has no commits yet: there only placeholder entries new in the staged list are active (base is HEAD).
  const staged = headLabel === "the staged change"
    && { staged: true, headKeys: new Set(parseRenames(git(["show", `${base}:${RENAMES_FILE}`])).entries.map(entryKey)) };
  const result = compare(baseFiles, headFiles, parsed.entries, staged || { commitInRange: removingCommit(base, head) });
  const lines = [];
  for (const error of parsed.errors) lines.push(`${error} at ${RENAMES_FILE}:1. Fix: make the file a JSON array of {file, from, to, reason, commit} and {file, from, removed: true, reason, commit}`);
  for (const { entry, text, fix } of result.renameProblems) {
    lines.push(`${text} at ${RENAMES_FILE}:${lineOf(renamesText, JSON.stringify(entry.from))}. Fix: ${fix}`);
  }
  const shown = base === "HEAD" ? "HEAD" : base.slice(0, 12);
  for (const { name, file, base: had, head: have } of result.missing) {
    const bare = name.startsWith("js: ") ? name.slice(4) : `func ${name}`;
    const lost = have === 0 ? `is in ${shown} but gone from ${headLabel}` : `is in ${shown} ${had} times but in ${headLabel} only ${have} time(s)`;
    lines.push(`test '${name}' ${lost} at ${file}:${lineOf(baseFiles[file], bare)}. Fix: restore the test, or for a `
      + `deliberate rename add {"file": "${file}", "from": "${name}", "to": "<new name>", "reason": "<why>", "commit": "<sha>"} to ${RENAMES_FILE} and stage it; `
      + `for a test of a feature this change removes add {"file": "${file}", "from": "${name}", "removed": true, "reason": "<why>", "commit": "0000000"} and set the deleting commit's sha in a follow-up commit (an independent receipt is then required)`);
  }
  for (const { name, files } of result.duplicates) {
    lines.push(`suite struct '${name}' is declared in ${files.length} files (${files.join(", ")}) at ${files[0]}:1. Fix: give each suite struct its own name`);
  }
  return lines;
}

function fail(message) {
  console.log(`${HOOK_ID}: ${message}, so the test names cannot be compared, at scripts/verify/check-split-equivalence.js:1. Fix: run the same git command again inside the repo.`);
  return 2;
}

function main(args) {
  const self = args.includes("--self");
  const argv = args.filter((arg) => arg !== "--self");
  if (argv[0] === "--staged" || argv[0] === "--all") return hookMain(argv[0]);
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
  const { missing, duplicates, renameErrors, baseCount, headCount, removedUsed } = compare(baseFiles, headFiles, parsed.entries, { self, commitInRange: removingCommit(base, head) });
  let failed = false;
  for (const message of [...parsed.errors, ...renameErrors]) {
    console.log(`[split-equivalence] ERROR ${message}`);
    failed = true;
  }
  for (const { name, file, base: had, head: have } of missing) {
    console.log(have === 0 ? `[split-equivalence] ERROR test '${name}' exists in ${base} (${file}) but is gone in ${head}`
      : `[split-equivalence] ERROR test '${name}' is in ${base} ${had} times (one in ${file}) but in ${head} only ${have} time(s)`);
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
  const removedNote = removedUsed.length ? `; ${removedUsed.length} test(s) of a removed feature excused by entries` : "";
  console.log(`[split-equivalence] ${headCount} test names in ${head} cover every name in ${base} (${baseCount})${removedNote}; no duplicated suite structs`);
  return 0;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { parseRenames, testNames, suiteStructs, compare, filesAt };
