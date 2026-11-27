#!/usr/bin/env node
// Checks the rows of scripts/build/replay-suites.txt. The replay cache (lib/replay-cache.sh) skips a run while its key
// is unchanged, so a file the run reads from outside its key could change and leave a stale pass in the cache. local-build
// runs "check" before it reads or writes that cache, and fails the build on any line printed here.
//
// The key does not depend on finding what a suite uses. Swift links every file of ParentodoTests into the test binary,
// so the key of every run holds the whole app (parentodo-ios/Parentodo, its resources too), the whole test module
// (parentodo-ios/ParentodoTests, its Fixtures too), project.yml and the test plan (MODULE_INPUTS), and, when present,
// Package.resolved and the Firebase plists a build phase copies into the app (MODULE_INPUTS_WHEN_PRESENT). These are
// the lists of lib/replay-cache.sh, which adds them to every key whatever the row lists.
// A row must still list them, so the table reads as the key it gets.
// What the check looks for beyond them is a file outside those trees that a test file names: a string that is a path
// in the repo from the Swift file's folder or any folder above it, as #filePath code builds it. A bare name counts too,
// since a test can walk up the folders looking for "firestore.rules". A Bundle resource name that is no file of
// ParentodoTests or Parentodo/Resources is a fault too: the test bundle then reads a resource from somewhere the key
// may not hold.
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const TABLE = "scripts/build/replay-suites.txt";
const IOS = "parentodo-ios";
const TESTS = IOS + "/ParentodoTests";
const RESOURCES = IOS + "/Parentodo/Resources";
const MODULE_INPUTS = [IOS + "/Parentodo", TESTS, IOS + "/project.yml", IOS + "/Parentodo.xctestplan"];
const MODULE_INPUTS_WHEN_PRESENT = [
  IOS + "/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
  IOS + "/GoogleService-Info-dev.plist", IOS + "/GoogleService-Info-prod.plist",
];
const KEYS = ["suite", "unit", "merge-gate", "tier", "seconds", "timeout", "env", "in", "nightly-env", "nightly-part", "nightly-seconds", "nightly-timeout"];
const SINGLE_KEYS = ["suite", "unit", "merge-gate", "tier", "seconds", "timeout", "nightly-seconds", "nightly-timeout"];
const ENV = /^TEST_RUNNER_[A-Za-z0-9_]+=[A-Za-z0-9_.\/:@%+-]*$/;

// The grammar lib/replay-table.sh reads: "#" starts a comment, a line ending in "\" continues on the next, a row is
// "<id> key=value ...".
function parseTable(text) {
  const joined = text.split("\n").map((line) => line.replace(/#.*/, "")).join("\n").replace(/\\\n/g, "");
  const rows = [];
  const problems = [];
  for (const line of joined.split("\n")) {
    const [id, ...tokens] = line.trim().split(/\s+/).filter(Boolean);
    if (!id) continue;
    const row = { id, fields: Object.fromEntries(KEYS.map((key) => [key, []])) };
    if (!/^[A-Za-z_][A-Za-z0-9_-]*$/.test(id)) problems.push(id + ": a row starts with its id (letters, digits, _ and -)");
    for (const token of tokens) {
      const at = token.indexOf("=");
      const key = token.slice(0, at);
      if (at < 1 || !KEYS.includes(key)) problems.push(id + ": unknown column " + token);
      else row.fields[key].push(token.slice(at + 1));
    }
    row.suite = row.fields.suite[0] || id;
    if (rows.some((other) => other.id === id)) problems.push(id + ": two rows have this id");
    for (const key of SINGLE_KEYS) if (row.fields[key].length > 1) problems.push(id + ": more than one " + key + "= column");
    if (!/^[1-9][0-9]*$/.test(row.fields.seconds[0] || "")) problems.push(id + ": seconds=<estimate> is required");
    if (row.fields.in.length === 0) problems.push(id + ": no in=<path> column");
    for (const env of [...row.fields.env, ...row.fields["nightly-env"], ...row.fields["nightly-part"].flatMap((part) => part.split(","))]) {
      if (!ENV.test(env)) problems.push(id + ": " + env + " is not TEST_RUNNER_<NAME>=<value>, the only form xcodebuild hands to the tests");
    }
    rows.push(row);
  }
  return { rows, problems };
}

function listFiles(repo) {
  const listed = spawnSync("git", ["-c", "core.quotePath=false", "ls-files", "-co", "--exclude-standard"], { cwd: repo, encoding: "utf8", maxBuffer: 1 << 28 });
  if (listed.status !== 0) throw new Error("git ls-files failed in " + repo + ": " + listed.stderr);
  return listed.stdout.split("\n").filter((file) => file && fs.existsSync(path.join(repo, file)));
}

// git's pathspec match: the path itself, a folder above it, or a glob whose * also crosses "/".
function covers(spec, file) {
  const plain = spec.replace(/\/+$/, "");
  if (file === plain || file.startsWith(plain + "/")) return true;
  if (!/[*?]/.test(plain)) return false;
  const pattern = plain.replace(/[.+^$(){}|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".");
  return new RegExp("^" + pattern + "(/.*)?$").test(file);
}

// Splits Swift source into its code (comments blanked, strings kept) and its string literals.
function scanSwift(text) {
  let code = "";
  const strings = [];
  let i = 0;
  while (i < text.length) {
    if (text.startsWith("//", i)) {
      const end = text.indexOf("\n", i);
      i = end === -1 ? text.length : end;
    } else if (text.startsWith("/*", i)) {
      const end = text.indexOf("*/", i + 2);
      code += text.slice(i, end === -1 ? text.length : end + 2).replace(/[^\n]/g, " ");
      i = end === -1 ? text.length : end + 2;
    } else if (text[i] === '"') {
      const quote = text.startsWith('"""', i) ? '"""' : '"';
      let end = i + quote.length;
      while (end < text.length && !text.startsWith(quote, end)) end += text[end] === "\\" ? 2 : 1;
      strings.push(text.slice(i + quote.length, end));
      code += text.slice(i, end + quote.length);
      i = end + quote.length;
    } else {
      code += text[i];
      i += 1;
    }
  }
  return { code, strings };
}

// The files outside MODULE_INPUTS that one Swift file names, each with how it names it; a null target is a resource
// name the checker cannot find.
function namedPaths(repo, files, known, file) {
  const { code, strings } = scanSwift(fs.readFileSync(path.join(repo, file), "utf8"));
  const named = new Map();

  const resources = new Set();
  for (const listed of files) {
    for (const root of [TESTS, RESOURCES]) {
      if (!listed.startsWith(root + "/")) continue;
      for (let target = listed; target !== root; target = path.posix.dirname(target)) resources.add(path.posix.basename(target));
    }
  }
  for (const match of code.matchAll(/forResource:\s*"([^"]+)"(?:\s*,\s*(?:withExtension|ofType):\s*"([^"]+)")?/g)) {
    const resource = match[2] ? match[1] + "." + match[2] : match[1];
    if (!resources.has(resource)) named.set(null, 'forResource: "' + resource + '", which is no file or folder of ParentodoTests or Parentodo/Resources');
  }

  const folders = [];
  for (let folder = path.posix.dirname(file); folders.at(-1) !== "."; folder = path.posix.dirname(folder)) folders.push(folder);
  for (const literal of strings) {
    if (!/^[A-Za-z0-9_.\/+-]+$/.test(literal) || /^[.\/]*$/.test(literal)) continue;
    for (const base of folders) {
      const target = path.posix.normalize(path.posix.join(base, literal)).replace(/\/$/, "");
      if (!target.startsWith("..") && target !== "." && known.has(target)) named.set(target, 'the string "' + literal + '"');
    }
  }
  return named;
}

// One line per fault; an empty list means every row lists its module inputs and every file outside them that a test
// file names.
function problems(repo) {
  const tablePath = path.join(repo, TABLE);
  if (!fs.existsSync(tablePath)) return [TABLE + " is missing"];
  const { rows, problems: found } = parseTable(fs.readFileSync(tablePath, "utf8"));
  const files = listFiles(repo);
  const under = (target) => files.filter((file) => file === target || file.startsWith(target + "/"));
  const swift = files.filter((file) => file.startsWith(TESTS + "/") && file.endsWith(".swift"));
  const scanned = new Map(swift.map((file) => [file, scanSwift(fs.readFileSync(path.join(repo, file), "utf8")).code]));
  const known = new Set(files.flatMap((file) => file.split("/").map((_, at, parts) => parts.slice(0, at + 1).join("/"))));
  const named = new Map(swift.map((file) => [file, namedPaths(repo, files, known, file)]));
  for (const row of rows) {
    const fault = (text) => found.push(row.id + ": " + text + ". Add an in=<path> column to its row in " + TABLE);
    const covered = (target) => under(target).every((file) => row.fields.in.some((spec) => covers(spec, file)));
    for (const spec of row.fields.in) {
      if (!files.some((file) => covers(spec, file))) found.push(row.id + ": in=" + spec + " matches no file");
    }
    for (const target of MODULE_INPUTS) {
      if (under(target).length === 0) found.push(row.id + ": " + target + " is missing from the repo");
      else if (!covered(target)) fault("the row does not cover " + target + ", which every replay suite is built from");
    }
    for (const target of MODULE_INPUTS_WHEN_PRESENT) if (!covered(target)) fault("the row does not cover " + target);
    const declares = new RegExp("^[ \\t]*(?:@\\w+(?:\\([^)]*\\))?\\s+)*(?:(?:public|internal|final)\\s+)*(?:struct|class|enum|actor)\\s+" + row.suite + "\\b", "m");
    if (![...scanned.values()].some((code) => declares.test(code))) found.push(row.id + ": no file in " + TESTS + " declares " + row.suite + " at the top level");
    for (const [file, paths] of named) {
      for (const [target, how] of paths) {
        if (target === null) found.push(row.id + ": " + file + " names " + how);
        else if (!covered(target)) fault(file + " names " + target + " (" + how + "), which the row does not cover");
      }
    }
  }
  return found;
}

module.exports = { parseTable, covers, problems, MODULE_INPUTS, MODULE_INPUTS_WHEN_PRESENT };

if (require.main === module) {
  const [command, repo = path.resolve(__dirname, "../..")] = process.argv.slice(2);
  if (command !== "check") {
    console.error("usage: replay-inputs.js check [repo]");
    process.exit(2);
  }
  const found = problems(repo);
  for (const line of found) console.error("[replay-inputs] " + line);
  process.exit(found.length === 0 ? 0 : 1);
}
