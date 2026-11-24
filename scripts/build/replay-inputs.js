#!/usr/bin/env node
// Checks that each row of scripts/build/replay-suites.txt lists every file its replay suite reads. The replay cache
// (lib/replay-cache.sh) skips a suite while the files of its row are unchanged, so a file the suite reads from outside
// its row could change and leave a stale pass in the cache. local-build runs "check" before it reads or writes that
// cache, and fails the build on any line printed here.
//
// A row must cover:
//   - the app the suite links (parentodo-ios/Parentodo/Sources), project.yml, the test plan and Package.resolved;
//   - the Swift file that declares the suite, and every ParentodoTests file that declares something those files use:
//     a type, a top-level function or value, an extension of such a type, or a member that an extension adds to an
//     app or system type. Found by name, so a shared name can ask for one file too many, never one too few;
//   - every file or folder those Swift files name: "Fixtures/..." anywhere in the file, a Bundle resource
//     (forResource:, with the path components appended to it), a string that is the name of something under
//     ParentodoTests/Fixtures, and a string with a "/" that is a path in the repo.
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const TABLE = "scripts/build/replay-suites.txt";
const IOS = "parentodo-ios";
const TESTS = IOS + "/ParentodoTests";
const FIXTURES = TESTS + "/Fixtures";
const RESOURCES = IOS + "/Parentodo/Resources";
const REQUIRED = [IOS + "/Parentodo/Sources", IOS + "/project.yml", IOS + "/Parentodo.xctestplan"];
const REQUIRED_WHEN_PRESENT = [IOS + "/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"];
const KEYS = ["suite", "unit", "tier", "seconds", "timeout", "env", "in", "nightly-env", "nightly-part", "nightly-seconds", "nightly-timeout"];
const SINGLE_KEYS = ["suite", "unit", "tier", "seconds", "timeout", "nightly-seconds", "nightly-timeout"];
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

const DECLARATION = /^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|final|nonisolated|indirect|open)\s+)*(?:struct|class|enum|actor|protocol|typealias|func|let|var)\s+([A-Za-z_]\w*)/;
const EXTENSION = /^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal)\s+)*extension\s+([A-Za-z_][\w.]*)/;
const MEMBER = /^\s+(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:static|class|public|internal|nonisolated|mutating|final|override|convenience)\s+)*(?:func|var|let|case)\s+([A-Za-z_]\w*)/;

// What each ParentodoTests Swift file declares for other files: names (types, top-level functions and values, and the
// types it extends when ParentodoTests declares them) and members (what its extensions add to other types).
function indexTests(repo, files) {
  const swift = files.filter((file) => file.startsWith(TESTS + "/") && file.endsWith(".swift"));
  const scanned = new Map(swift.map((file) => [file, scanSwift(fs.readFileSync(path.join(repo, file), "utf8"))]));
  const names = new Map();
  const extensions = [];
  const add = (map, name, file) => map.set(name, (map.get(name) || new Set()).add(file));
  for (const [file, { code }] of scanned) {
    let extended = null;
    for (const line of code.split("\n")) {
      const declared = DECLARATION.exec(line);
      const extension = EXTENSION.exec(line);
      if (declared) add(names, declared[1], file);
      if (/^\S/.test(line)) extended = extension ? { type: extension[1].split(".")[0], file, members: new Set() } : null;
      if (extension) extensions.push(extended);
      const member = extended && MEMBER.exec(line);
      if (member) extended.members.add(member[1]);
    }
  }
  const members = new Map();
  for (const { type, file, members: added } of extensions) {
    if (names.has(type)) add(names, type, file);
    else for (const member of added) add(members, member, file);
  }
  return { scanned, names, members };
}

// The Swift files of the suite: the ones that declare it, then every file that declares a name or member they use.
function suiteFiles(index, suite) {
  const found = new Set(index.names.get(suite) || []);
  const queue = [...found];
  while (queue.length > 0) {
    const { code } = index.scanned.get(queue.pop());
    const used = new Set(code.match(/[A-Za-z_]\w*/g) || []);
    const dotted = new Set([...code.matchAll(/\.([A-Za-z_]\w*)/g)].map((m) => m[1]));
    const wanted = [...used].flatMap((name) => [...(index.names.get(name) || [])])
      .concat([...dotted].flatMap((name) => [...(index.members.get(name) || [])]));
    for (const file of wanted) {
      if (!found.has(file)) {
        found.add(file);
        queue.push(file);
      }
    }
  }
  return [...found].sort();
}

// Every listed file under a folder, or the file itself; empty when the repo has no such path.
function under(files, target) {
  return files.filter((file) => file === target || file.startsWith(target + "/"));
}

// The files and folders one Swift file names, each with how it names it.
function namedPaths(repo, files, file) {
  const text = fs.readFileSync(path.join(repo, file), "utf8");
  const { code, strings } = scanSwift(text);
  const exists = (target) => under(files, target).length > 0;
  const named = new Map();

  for (const [token] of text.matchAll(/Fixtures\/[A-Za-z0-9_.\/-]+/g)) {
    let target = TESTS + "/" + token.replace(/[.\/-]+$/, "");
    while (target !== FIXTURES && !exists(target)) target = path.posix.dirname(target);
    if (target !== FIXTURES) named.set(target, '"' + token + '"');
  }

  const entries = new Map();
  for (const listed of files) {
    for (const root of [TESTS, RESOURCES]) {
      if (!listed.startsWith(root + "/")) continue;
      for (let target = listed; target !== root; target = path.posix.dirname(target)) {
        const base = path.posix.basename(target);
        entries.set(base, (entries.get(base) || new Set()).add(target));
      }
    }
  }
  for (const match of code.matchAll(/forResource:\s*"([^"]+)"(?:\s*,\s*withExtension:\s*"([^"]+)")?/g)) {
    const resource = match[2] ? match[1] + "." + match[2] : match[1];
    const how = 'forResource: "' + resource + '"';
    const targets = [...(entries.get(resource) || [])];
    if (targets.length === 0) named.set(null, how + ", which is no file or folder of ParentodoTests or Parentodo/Resources");
    for (let target of targets) {
      const appended = code.slice(match.index + match[0].length, match.index + match[0].length + 400)
        .matchAll(/\.(?:appendingPathComponent|appending)\(\s*(?:path:\s*|component:\s*)?"([^"]+)"/g);
      for (const [, component] of appended) {
        if (!exists(target + "/" + component)) break;
        target += "/" + component;
      }
      named.set(target, how);
    }
  }

  const bases = [".", IOS, TESTS, path.posix.dirname(file)];
  for (const literal of strings) {
    if (!/^[A-Za-z0-9_.\/+-]+$/.test(literal) || /^[.\/]*$/.test(literal)) continue;
    const how = 'the string "' + literal + '"';
    if (literal.includes("/")) {
      for (const base of bases) {
        const target = path.posix.normalize(path.posix.join(base, literal)).replace(/\/$/, "");
        if (!target.startsWith("..") && exists(target)) named.set(target, how);
      }
    }
    for (const target of entries.get(literal) || []) {
      if (target.startsWith(FIXTURES + "/")) named.set(target, how);
    }
  }
  return named;
}

// One line per fault; an empty list means every row covers what its suite reads.
function problems(repo) {
  const tablePath = path.join(repo, TABLE);
  if (!fs.existsSync(tablePath)) return [TABLE + " is missing"];
  const { rows, problems: found } = parseTable(fs.readFileSync(tablePath, "utf8"));
  const files = listFiles(repo);
  const index = indexTests(repo, files);
  for (const row of rows) {
    const fault = (text) => found.push(row.id + ": " + text + ". Add an in=<path> column to its row in " + TABLE);
    const covered = (target) => under(files, target).every((file) => row.fields.in.some((spec) => covers(spec, file)));
    for (const spec of row.fields.in) {
      if (!files.some((file) => covers(spec, file))) found.push(row.id + ": in=" + spec + " matches no file");
    }
    for (const target of REQUIRED) {
      if (under(files, target).length === 0) found.push(row.id + ": " + target + " is missing from the repo");
      else if (!covered(target)) fault("the row does not cover " + target + ", which every replay suite is built from");
    }
    for (const target of REQUIRED_WHEN_PRESENT) if (!covered(target)) fault("the row does not cover " + target);
    const swift = suiteFiles(index, row.suite);
    if (swift.length === 0) found.push(row.id + ": no file in " + TESTS + " declares " + row.suite + " at the top level");
    for (const file of swift) {
      if (!covered(file)) fault(row.suite + " uses " + file + " (a declaration it names), which the row does not cover");
      for (const [target, how] of namedPaths(repo, files, file)) {
        if (target === null) found.push(row.id + ": " + file + " names " + how);
        else if (!covered(target)) fault(file + " names " + target + " (" + how + "), which the row does not cover");
      }
    }
  }
  return found;
}

module.exports = { parseTable, covers, problems };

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
