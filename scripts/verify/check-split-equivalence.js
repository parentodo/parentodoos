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

const { spawnSync } = require("node:child_process");

const SWIFT_ROOTS = ["parentodo-ios/ParentodoTests", "parentodo-ios/ParentodoUITests"];
const TEST_ROOT = SWIFT_ROOTS[0];
const JS_ROOTS = ["scripts", "functions/test"];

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

const JS_TITLE = /^[ \t]*(?:await\s+)?(?:\w+\.)?(?:test|it)(?:\.(?:only|skip|todo))?\s*\(\s*(["'`])((?:\\.|(?!\1)[^\\\n])*)\1/gm;

function addName(names, name, file) {
  if (!names.has(name)) names.set(name, []);
  names.get(name).push(file);
}

function jsTitles(names, file, text) {
  for (const match of text.matchAll(JS_TITLE)) {
    if (match[1] === "`" && match[2].includes("${")) continue;
    addName(names, `js: ${match[2]}`, file);
  }
}

function testNames(files) {
  const names = new Map();
  for (const [file, text] of Object.entries(files)) {
    if (file.endsWith(".js")) {
      jsTitles(names, file, text);
      continue;
    }
    const lines = text.split("\n");
    for (let i = 0; i < lines.length; i += 1) {
      const declared = /^    (@MainActor )?func (\w+)\s*[<(]/.exec(lines[i]);
      if (!declared) continue;
      const name = declared[2];
      let previous = i - 1;
      while (previous >= 0 && lines[previous].trim() === "") previous -= 1;
      const attributed = name.startsWith("test") || (previous >= 0 && /^    @Test\b/.test(lines[previous]));
      if (!attributed) continue;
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

function compare(baseFiles, headFiles) {
  const baseNames = testNames(baseFiles);
  const headNames = testNames(headFiles);
  const missing = [];
  for (const [name, files] of baseNames) {
    if (!headNames.has(name)) missing.push({ name, file: files[0] });
  }
  const duplicates = [];
  for (const [name, files] of suiteStructs(headFiles)) {
    const unique = [...new Set(files)];
    if (unique.length > 1) duplicates.push({ name, files: unique });
  }
  return {
    missing: missing.sort((a, b) => a.name.localeCompare(b.name)),
    duplicates: duplicates.sort((a, b) => a.name.localeCompare(b.name)),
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

  const { missing, duplicates, baseCount, headCount } = compare(baseFiles, headFiles);
  let failed = false;
  for (const { name, file } of missing) {
    console.log(`[split-equivalence] ERROR test '${name}' exists in ${base} (${file}) but is gone in ${head}`);
    failed = true;
  }
  for (const { name, files } of duplicates) {
    console.log(`[split-equivalence] ERROR suite struct '${name}' is declared in ${files.length} files: ${files.join(", ")}`);
    failed = true;
  }
  if (failed) {
    console.log(`[split-equivalence] ${missing.length} dropped test(s), ${duplicates.length} duplicated suite struct(s) between ${base} and ${head}`);
    return 1;
  }
  console.log(`[split-equivalence] ${headCount} test names in ${head} cover every name in ${base} (${baseCount}); no duplicated suite structs`);
  return 0;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { testNames, suiteStructs, compare, filesAt };
