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
// may not hold. Code that reaches the repo through the path of its Swift file (#filePath and the like) or climbs from a
// path to another one is a fault too, unless it is one of the few forms the check proves or a "// replay-path:" marker
// names what it reaches (namedPaths lists the forms and the marker rules).
const crypto = require("node:crypto");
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

// Splits Swift source into its code (comments blanked, strings kept), the same code with string text blanked too (bare;
// the code inside a \( ) hole stays), and its string literals. A literal is {text, start, end, line}: its text has NUL
// for each \( ) hole, and start and end are its offsets with the quotes. Raw strings (#"..."#) and multi-line strings
// are read whole, and a quote inside a hole does not end the literal around it.
function scanSwift(text) {
  const code = text.split("");
  const bare = text.split("");
  const strings = [];
  const blank = (from, to, view) => { for (let k = from; k < to; k += 1) if (view[k] !== "\n") view[k] = " "; };
  const lineAt = (at) => text.slice(0, at).split("\n").length;

  // Scans code from i to the end, or, inside a hole, to the ")" that closes it.
  function scanCode(i, hole) {
    let depth = 0;
    while (i < text.length) {
      const regex = /^(#+)\//.exec(text.slice(i, i + 8));
      if (text[i] === "`" && text.indexOf("`", i + 1) !== -1 && !text.slice(i + 1, text.indexOf("`", i + 1)).includes("\n")) {
        // A backtick name (a Swift 6.2 test name may hold "/*" or "//") is code, read whole.
        i = text.indexOf("`", i + 1) + 1;
      } else if (text.startsWith("\\/", i)) {
        // An escaped "/" in a regex literal starts no comment.
        i += 2;
      } else if (regex) {
        // An extended regex literal #/…/# is blanked whole, so a "//" or "/*" inside it starts no comment.
        const close = text.indexOf("/" + regex[1], i + regex[0].length);
        const end = close === -1 ? text.length : close + 1 + regex[1].length;
        blank(i, end, code); blank(i, end, bare);
        regexes.push(text.slice(i, end));
        i = end;
      } else if (text.startsWith("//", i)) {
        const end = text.indexOf("\n", i) === -1 ? text.length : text.indexOf("\n", i);
        blank(i, end, code); blank(i, end, bare);
        i = end;
      } else if (text.startsWith("/*", i)) {
        let end = i + 2;
        let open = 1;
        for (; end < text.length && open > 0; end += 1) {
          if (text.startsWith("/*", end)) { open += 1; end += 1; } else if (text.startsWith("*/", end)) { open -= 1; end += 1; }
        }
        if (open > 0) unclosed = lineAt(i);
        blank(i, end, code); blank(i, end, bare);
        i = end;
      } else if (/^#*"/.test(text.slice(i, i + 8))) {
        i = scanString(i);
      } else {
        if (hole && text[i] === "(") depth += 1;
        if (hole && text[i] === ")" && depth-- === 0) return i;
        i += 1;
      }
    }
    return i;
  }

  function scanString(start) {
    const hashes = /^#*/.exec(text.slice(start))[0];
    let i = start + hashes.length;
    const quote = (text.startsWith('"""', i) ? '"""' : '"') + hashes;
    const escape = "\\" + hashes;
    i += quote.length - hashes.length;
    let value = "";
    let from = start;
    while (i < text.length && !text.startsWith(quote, i)) {
      if (text.startsWith(escape + "(", i)) {
        blank(from, i + escape.length + 1, bare);
        i = scanCode(i + escape.length + 1, true);
        from = i;
        value += "\0";
        i += 1;
      } else if (text.startsWith(escape, i)) {
        // The value is the text Swift builds: \u{…}, \n, \t, \\ and quotes are decoded, and a backslash at the end of a
        // line of a multi-line string joins the next line (\u0001 until the indentation is gone).
        const after = text.slice(i + escape.length);
        const unicode = /^u\{([0-9A-Fa-f]{1,8})\}/.exec(after);
        if (unicode) {
          value += String.fromCodePoint(parseInt(unicode[1], 16));
          i += escape.length + unicode[0].length;
        } else {
          value += { n: "\n", t: "\t", r: "\r", 0: "\uFFFD", "\n": "\u0001\n" }[after[0]] ?? after[0];
          i += escape.length + 1;
        }
      } else {
        value += text[i];
        i += 1;
      }
    }
    if (quote.startsWith('"""')) {
      // Swift drops the line break after the opening quotes and the one before the closing quotes, and the indentation of
      // the closing line from every line.
      const indent = /[ \t]*$/.exec(text.slice(text.lastIndexOf("\n", i) + 1, i))[0];
      value = value.replace(/^[ \t]*\n/, "").split("\n").map((line) => line.startsWith(indent) ? line.slice(indent.length) : line.trimStart()).join("\n").replace(/\n$/, "");
    }
    value = value.replace(/\u0001\n?/g, "");
    const end = Math.min(text.length, i + quote.length);
    blank(from, end, bare);
    strings.push({ text: value, start, end, line: lineAt(start) });
    return end;
  }

  let unclosed = null;
  const regexes = [];
  scanCode(0, false);
  return { code: code.join(""), bare: bare.join(""), strings, unclosed, regexes };
}

// Tokens of bare (comments and string text blanked, the code inside \( ) holes kept). A token is {kind, text, line}
// and, for a string, its literal: kind is "string" (at the opening quote), "name" (backticks dropped), "hash" (#filePath),
// "number", "newline" or "punct".
function tokenize(bare, strings) {
  const byStart = new Map(strings.map((literal) => [literal.start, literal]));
  const tokens = [];
  let line = 1;
  for (let i = 0; i < bare.length;) {
    const rest = bare.slice(i, i + 64);
    const word = /^`?([\p{L}_$][\p{L}\p{N}_$]*)`?/u.exec(rest);
    if (byStart.has(i)) {
      tokens.push({ kind: "string", text: "", line, literal: byStart.get(i) });
      i += 1;
    } else if (bare[i] === "\n") {
      tokens.push({ kind: "newline", text: "\n", line });
      line += 1;
      i += 1;
    } else if (/\s/.test(bare[i])) {
      i += 1;
    } else if (word) {
      tokens.push({ kind: "name", text: word[1], line });
      i += word[0].length;
    } else if (/^#[A-Za-z_]\w*/.test(rest)) {
      const hash = /^#[A-Za-z_]\w*/.exec(rest)[0];
      tokens.push({ kind: "hash", text: hash, line });
      i += hash.length;
    } else if (/^[0-9]/.test(rest)) {
      const number = /^[0-9][0-9_]*(?:\.[0-9][0-9_]*)?/.exec(rest)[0];
      tokens.push({ kind: "number", text: number, line });
      i += number.length;
    } else {
      const punct = /^(?:->|==|!=|\.\.\.|\.\.<|&&|\|\||\?\?|[^\s\w])/.exec(rest)[0];
      tokens.push({ kind: "punct", text: punct, line });
      i += punct.length;
    }
  }
  return tokens;
}

const MODIFIERS = new Set(["public", "internal", "private", "fileprivate", "open", "static", "final", "class", "override", "mutating",
  "nonmutating", "nonisolated", "dynamic", "required", "convenience", "lazy", "weak", "unowned", "indirect"]);
const TYPE_WORDS = new Set(["struct", "class", "enum", "actor", "extension", "protocol"]);
// The XCTest assertions a StaticString file: argument may go to (form 3).
const XCT = new Set(["XCTAssert", "XCTAssertTrue", "XCTAssertFalse", "XCTAssertNil", "XCTAssertNotNil", "XCTAssertEqual", "XCTAssertNotEqual",
  "XCTAssertIdentical", "XCTAssertNotIdentical", "XCTAssertGreaterThan", "XCTAssertGreaterThanOrEqual", "XCTAssertLessThan",
  "XCTAssertLessThanOrEqual", "XCTAssertThrowsError", "XCTAssertNoThrow", "XCTFail", "XCTUnwrap", "XCTSkip", "XCTSkipIf", "XCTSkipUnless"]);

// The names at depth 0 of the header of the block that opens at tokens[open]: what is declared there.
function headerNames(tokens, open) {
  const names = [];
  let depth = 0;
  for (let k = open - 1; k >= 0; k -= 1) {
    const text = tokens[k].text;
    if (text === ")" || text === "]") depth += 1;
    else if (text === "(" || text === "[") { if (depth === 0) break; depth -= 1; }
    else if (depth === 0 && (text === "{" || text === "}" || text === ";")) break;
    else if (depth === 0 && tokens[k].kind === "name") names.unshift(text);
  }
  return names;
}

// The braces of a token list: close maps each "{" to its "}", inner[k] is the "{" of the innermost block around token k,
// and member(k) is the outermost block around k that no type declaration opens (a func, init, accessor or closure
// body), so a local belongs to the body of its member.
function blocks(tokens) {
  const close = new Map();
  const inner = [];
  const stack = [];
  tokens.forEach((token, k) => {
    if (token.text === "}" && stack.length > 0) close.set(stack.pop(), k);
    inner[k] = stack.at(-1);
    if (token.text === "{") stack.push(k);
  });
  const opensType = (open) => headerNames(tokens, open).some((name) => TYPE_WORDS.has(name));
  const member = (k) => {
    let found = null;
    for (let open = inner[k]; open !== undefined; open = inner[open]) {
      if (opensType(open)) break;
      found = open;
    }
    return found === null ? null : { open: found, close: close.has(found) ? close.get(found) : tokens.length };
  };
  return { close, inner, member };
}

// A statement ends at ";", "}", the end of the file, or a line break that the next line does not continue (Swift
// continues a statement on a line that starts with "." or another operator, not with "(" or "[").
function ended(tokens, j) {
  if (!tokens[j] || [";", "}"].includes(tokens[j].text)) return true;
  if (tokens[j].kind !== "newline") return false;
  let n = j;
  while (tokens[n] && tokens[n].kind === "newline") n += 1;
  return !tokens[n] || tokens[n].kind !== "punct" || ["}", "@", "(", "["].includes(tokens[n].text);
}
const startsStatement = (tokens, k) => k === 0 || ["newline", "{", ";"].includes(tokens[k - 1].kind === "newline" ? "newline" : tokens[k - 1].text);

// The path steps after tokens[j - 1]: .appendingPathComponent("…") and .appending(path: "…") with a literal that has no
// hole, .standardizedFileURL, and, when up is set, .deletingLastPathComponent(). A step may start the next line.
function pathSteps(tokens, j, up) {
  const steps = [];
  const text = (n) => tokens[n] && tokens[n].text;
  const plain = (n) => tokens[n] && tokens[n].kind === "string" && !tokens[n].literal.text.includes("\0");
  for (;;) {
    let n = j;
    while (tokens[n] && tokens[n].kind === "newline") n += 1;
    if (text(n) !== ".") return { steps, next: j };
    const name = text(n + 1);
    if (up && name === "deletingLastPathComponent" && text(n + 2) === "(" && text(n + 3) === ")") {
      steps.push(null);
      j = n + 4;
    } else if (name === "standardizedFileURL") {
      j = n + 2;
    } else if (name === "appendingPathComponent" && text(n + 2) === "(" && plain(n + 3) && text(n + 4) === ")") {
      steps.push(tokens[n + 3].literal.text);
      j = n + 5;
    } else if (name === "appendingPathComponent" && text(n + 2) === "(" && plain(n + 3) && text(n + 4) === "," && text(n + 5) === "isDirectory" && text(n + 6) === ":" &&
      ["true", "false"].includes(text(n + 7)) && text(n + 8) === ")") {
      steps.push(tokens[n + 3].literal.text);
      j = n + 9;
    } else if (name === "appending" && text(n + 2) === "(" && ["path", "component"].includes(text(n + 3)) && text(n + 4) === ":" && plain(n + 5) && text(n + 6) === ")") {
      steps.push(tokens[n + 5].literal.text);
      j = n + 7;
    } else {
      return { steps, next: j };
    }
  }
}

// The repo path a URL reaches from base after steps, or null when it leaves the repo. null in steps is
// .deletingLastPathComponent().
function walk(base, steps) {
  let at = base;
  for (const step of steps) {
    if (at === null) return null;
    at = step === null ? (at === "." ? null : path.posix.dirname(at)) : path.posix.normalize(path.posix.join(at, step)).replace(/\/$/, "");
    if (at !== null && (at === ".." || at.startsWith("../"))) return null;
  }
  return at;
}

// What reaches the repo outside the bundle: the path of the Swift file (#filePath, #file, a SourceLocation from
// #_sourceLocation, a .filePath or .sourceLocation member, URL(filePath:), a #sourceLocation directive that changes
// #filePath), the working directory (also through C), an XCTest failure's file (fileURL, sourceCodeContext, the inFile:
// callbacks), reflection (Mirror, descendant, the global dump, String(reflecting:)) and the Info.plist (which can hold
// $(SRCROOT)). What climbs from a path to another one: these calls (and their mutating forms), a "." or ".."
// string that holds a ".." part and is not compared with == or !=, and a ".." part next to a hole.
const ROOT_HASH = new Set(["#filePath", "#file", "#_sourceLocation", "#sourceLocation"]);
const ROOT_NAME = new Set(["filePath", "_filePath", "currentDirectoryPath", "currentDirectory", "fileURL", "sourceCodeContext", "Mirror", "descendant",
  "infoDictionary", "forInfoDictionaryKey", "reflecting", "inFile", "getcwd", "realpath", "chdir"]);
const CLIMB_NAME = new Set(["deletingLastPathComponent", "deleteLastPathComponent", "deletingPathExtension", "deletePathExtension", "appendingPathExtension", "appendPathExtension", "pathComponents",
  "parentDirectory", "parentDirectoryURLKey", "volume", "volumeURLKey", "dirname"]);
const CLIMB = /(?:^|\/)\.\.(?:\/|$)/;
// The Mac file system ignores letter case and Unicode normalization.
const caseless = (target) => target.normalize("NFC").toLowerCase();

// The pin of a file's code: the first 12 hex digits of the SHA-256 of its code with comments and string text blanked and
// white space collapsed, then the text of each string and regex literal, then the claims of the markers. Other
// comments, and the pin itself, are not in it.
const pinOf = ({ bare, strings, regexes }, claims) => crypto.createHash("sha256")
  .update(bare.replace(/\s+/g, " ").trim() + "\0" + [...strings].sort((a, b) => a.start - b.start).map((literal) => literal.text).join("\0") +
    "\0" + regexes.join("\0") + "\0" + claims.join("\0"))
  .digest("hex").slice(0, 12);

// What one Swift file names outside MODULE_INPUTS, and the faults in how it reaches the repo. named maps each file or
// folder to how the file names it (a null target is a resource name the checker cannot find); faults lists
// {line, rule}.
//
// A string names a path when it is one from the Swift file's folder or any folder above it, as #filePath code builds it.
// A string that climbs with ".." counts from every folder of the repo, and one that reaches no file is a fault. The end
// of an absolute path that is a repo path of two or more parts names it. A path in another letter case or Unicode
// normalization names the path it matches, as the Mac file system reads it.
//
// The check does not follow data. It proves a small set of forms and fails closed on the rest. Every root (ROOT_HASH,
// ROOT_NAME, .sourceLocation) and every climb (CLIMB_NAME, a "." or ".." string, a ".." next to a hole) must sit in one
// of these forms:
//   1. let X = URL(fileURLWithPath: R) or URL(filePath: R), as a statement of its own in a function body, followed only
//      by .deletingLastPathComponent(), .standardizedFileURL and .appendingPathComponent("…") or .appending(path: "…")
//      with a literal that has no hole. R is #filePath, or a String parameter of the function that defaults to #filePath
//      and that no call passes, so it is the path of each caller's file. The check computes the URL from that file.
//   2. Each other use of X in its member is one of: let Y = X followed by the same literal steps (Y is then judged as
//      X is), String(contentsOf: X…), Data(contentsOf: X…), fileExists(atPath: X….path), enumerator(at: X…) and
//      contentsOfDirectory(at: X…). Each names the path it computes, which must exist; a folder must be covered whole.
//      Any other use of the name, a shadow or a label of the same name included, fails the proof.
//   3. A StaticString parameter that defaults to #filePath or #file, or a SourceLocation that defaults to
//      #_sourceLocation, that the function only passes as file:, filePath: or sourceLocation: to #expect, #require,
//      Issue.record, withKnownIssue or an XCT assertion.
// Anything else is a fault until a marker covers it: "// replay-path: <path>, …" names every repo path the code reaches
// through it, anywhere, and "// replay-path: none (<reason>)" says it reaches none. A marker at the end of a line
// covers that line; a marker on its own line covers the declaration or statement below it, its body included. The
// check verifies that each named path exists, and it names the path, so every row must cover it. A file with a marker
// holds "// replay-pin: <pin>" (pinOf), so an edit anywhere in the file makes the markers faults until someone judges
// them again. A marker that covers no fault is a fault too.
// This is a bounded contract. A marked path is a reviewed claim the check cannot prove; a caller in another file of a
// marked member is not in its pin, but it can only go below the marked path without a climb, and a climb is judged in
// every file. Not followed: a path from an environment variable or the process arguments, a path string edited at
// run time (dropLast, replacingOccurrences) in a file with no root, a ".." that code assembles from other strings or
// reads from a file (a name a marked member such as CalendarOracle.fixtureURL appends), a
// symbolic link, a gitignored file, and Swift source the scanner misreads (a regex literal holding a quote). The train
// gate and the nightly run still run every replay without the cache.
function namedPaths(files, index, file, scan, module) {
  const { source, code, strings, tokens } = scan;
  const folders = [];
  for (let folder = path.posix.dirname(file); folders.at(-1) !== "."; folder = path.posix.dirname(folder)) folders.push(folder);
  const lookup = (target) => index.known.has(target) ? [target] : index.caseless.get(caseless(target)) || [];
  const resolve = (literal) => {
    const targets = (CLIMB.test(literal) ? index.folders : folders)
      .map((base) => path.posix.normalize(path.posix.join(base, literal)).replace(/\/$/, ""))
      .filter((target) => !target.startsWith("..") && target !== ".");
    const exact = targets.filter((target) => index.known.has(target));
    return exact.length > 0 ? [...new Set(exact)] : [...new Set(targets.flatMap((target) => index.caseless.get(caseless(target)) || []))];
  };
  const named = new Map();
  const faults = [];
  const judged = [];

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

  tokens.forEach((token, k) => {
    if (token.kind !== "string") return;
    const { line } = token.literal;
    // Every string rule reads the text as a file URL resolves it: percent escapes decoded, a file: scheme dropped.
    let text = token.literal.text;
    try { text = decodeURIComponent(text); } catch {}
    text = text.replace(/^file:(?:\/\/[^/]*)?/i, "");
    const pieces = text.split("\0");
    pieces.forEach((piece) => {
      const plain = path.posix.normalize(piece);
      if (plain.split("/").filter(Boolean).length < 3 && !plain.startsWith("/")) return;
      for (let slash = plain.indexOf("/"); slash !== -1; slash = plain.indexOf("/", slash + 1)) {
        const tail = plain.slice(slash + 1).replace(/\/+$/, "");
        if (tail.includes("/")) for (const target of lookup(tail)) named.set(target, 'the end of the path "' + text.replace(/\0/g, "\\(…)") + '"');
      }
    });
    if (/^[.\/]*$/.test(text)) {
      const compared = ["==", "!="].includes(tokens[k - 1] && tokens[k - 1].text) || ["==", "!="].includes(tokens[k + 1] && tokens[k + 1].text);
      if (CLIMB.test(text) && !compared) judged.push({ line, rule: 'the string "' + text + '"' });
      return;
    }
    if (text.includes("\0")) {
      if (CLIMB.test(text.replace(/\0/g, "x"))) judged.push({ line, rule: 'a ".." next to a hole in "' + text.replace(/\0/g, "\\(…)") + '"' });
      return;
    }
    const targets = resolve(text);
    for (const target of targets) named.set(target, 'the string "' + text + '"');
    if (targets.length === 0 && CLIMB.test(text)) judged.push({ line, rule: 'the ".." path "' + text + '", which reaches no file from any folder' });
  });

  if (scan.unclosed !== null) faults.push({ line: scan.unclosed, rule: "a block comment that never closes, which hides the code after it" });
  const { close, member } = scan.blocks;
  const text = (n) => tokens[n] && tokens[n].text;
  const accounted = new Set();
  // The list of a declaration's parameters around token k: {open, closeAt, name (the func's, or null), body (the "{")}.
  const declarationAround = (k) => {
    let depth = 0;
    let open = k;
    for (; open >= 0; open -= 1) {
      if (text(open) === ")") depth += 1;
      else if (text(open) === "(" && depth-- === 0) break;
    }
    if (open < 0) return null;
    let closeAt = open;
    for (let d = 0; closeAt < tokens.length; closeAt += 1) {
      if (text(closeAt) === "(") d += 1;
      else if (text(closeAt) === ")" && --d === 0) break;
    }
    let body = closeAt + 1;
    while (body < tokens.length && !["{", "}", ";"].includes(text(body))) body += 1;
    const named = tokens[open - 1] && tokens[open - 1].kind === "name" && text(open - 2) === "func" ? text(open - 1) : null;
    return text(body) === "{" ? { open, closeAt, name: named, body, end: close.get(body) } : null;
  };

  // Proves a local let at token from (form 1 and 2) for each base, the repo path X holds for one caller. Returns the
  // tokens it accounts for, or the reason it fails.
  const proveLocal = (from, name, bases, used) => {
    const around = member(from);
    if (!around || !startsStatement(tokens, from)) return "the root is not a let of its own in a function body";
    if (bases.some((base) => base === null)) return "the URL leaves the repo";
    for (let u = around.open + 1; u < around.close; u += 1) {
      if (u === from + 1 || tokens[u].kind !== "name" || tokens[u].text !== name) continue;
      const { steps, next } = pathSteps(tokens, u + 1, false);
      const targets = bases.map((base) => walk(base, steps));
      const p = (n) => text(u - n);
      let how = null;
      if (p(1) === "=" && tokens[u - 2].kind === "name" && p(3) === "let" && startsStatement(tokens, u - 3) && ended(tokens, next)) {
        const why = proveLocal(u - 3, p(2), targets, used);
        if (why) return why;
        continue;
      }
      if (p(1) === ":" && p(2) === "contentsOf" && p(3) === "(" && ["String", "Data"].includes(p(4)) && [",", ")"].includes(text(next))) how = "read";
      else if (p(1) === ":" && p(2) === "atPath" && p(3) === "(" && p(4) === "fileExists" && text(next) === "." && text(next + 1) === "path" && [",", ")"].includes(text(next + 2))) how = "tested";
      else if (p(1) === ":" && p(2) === "at" && p(3) === "(" && ["enumerator", "contentsOfDirectory"].includes(p(4)) && [",", ")"].includes(text(next))) how = "listed";
      if (!how) return "line " + tokens[u].line + " uses " + name + " in a form the check cannot prove";
      for (const target of targets) {
        if (target === null) return "line " + tokens[u].line + " leaves the repo";
        const found = lookup(target);
        if (found.length === 0) return "line " + tokens[u].line + " reaches " + target + ", which is no file or folder of the repo";
        for (const each of found) used.push([each, how + " at line " + tokens[u].line]);
      }
    }
    return null;
  };
  // Form 1: the let whose URL starts at root token k, with R = the token at k.
  const head = (k) => {
    const from = k - 7;
    if (text(from) !== "let" || !tokens[from + 1] || tokens[from + 1].kind !== "name" || text(from + 2) !== "=" || text(from + 3) !== "URL" || text(from + 4) !== "(" ||
      !["fileURLWithPath", "filePath"].includes(text(from + 5)) || text(from + 6) !== ":" || text(from + 8) !== ")") return null;
    const { steps, next } = pathSteps(tokens, from + 9, true);
    return ended(tokens, next) ? { from, name: text(from + 1), steps, tokens: [from + 5, k, ...range(from + 9, next)] } : null;
  };
  const prove = (k, bases) => {
    const found = head(k);
    if (!found) return { why: "not a let X = URL(fileURLWithPath: …) with literal steps" };
    const used = [];
    const why = proveLocal(found.from, found.name, bases.map((base) => walk(base, found.steps)), used);
    return why ? { why } : { used, tokens: found.tokens };
  };
  const accept = (proof) => {
    for (const [target, how] of proof.used) named.set(target, "the URL it " + how);
    for (const k of proof.tokens) accounted.add(k);
  };
  const PASS_LABELS = new Set(["file", "filePath", "sourceLocation"]);
  const passesThrough = (u) => {
    if (text(u - 1) !== ":" || !PASS_LABELS.has(text(u - 2)) || ![",", ")"].includes(text(u + 1))) return false;
    let depth = 0;
    let open = u - 3;
    for (; open >= 0; open -= 1) {
      if (text(open) === ")") depth += 1;
      else if (text(open) === "(" && depth-- === 0) break;
    }
    const callee = text(open - 1);
    // A callee is trusted only when the module declares nothing of its name.
    if (callee !== "record" && module.declared.names.has(callee)) return false;
    return ["#expect", "#require"].includes(callee) || XCT.has(callee) || callee === "withKnownIssue" ||
      callee === "record" && text(open - 2) === "." && text(open - 3) === "Issue" && !module.declared.issueExtension && !module.declared.names.has("Issue");
  };

  const order = range(0, tokens.length);
  order.sort((a, b) => (tokens[b].kind === "hash") - (tokens[a].kind === "hash") || a - b);
  for (const k of order) {
    const token = tokens[k];
    const root = token.kind === "hash" ? ROOT_HASH.has(token.text) : token.kind === "name" && (ROOT_NAME.has(token.text) || token.text === "sourceLocation" && text(k - 1) === "." || token.text === "dump" && ![".", "func"].includes(text(k - 1)));
    const climb = token.kind === "name" && CLIMB_NAME.has(token.text);
    if (!root && !climb) continue;
    if (accounted.has(k)) continue;
    let why = null;
    if (token.text === "#filePath" && text(k - 7) === "let") {
      const proof = prove(k, [file]);
      if (proof.why) why = proof.why;
      else accept(proof);
    } else if (ROOT_HASH.has(token.text) && text(k - 1) === "=" && text(k - 3) === ":" && tokens[k - 4] && tokens[k - 4].kind === "name" && [",", ")"].includes(text(k + 1 + (text(k + 1) === "\n" ? 1 : 0)))) {
      const parameter = text(k - 4);
      const type = text(k - 2);
      const declaration = declarationAround(k);
      if (!declaration) why = "a root parameter of no function";
      else if (type === "String" && token.text === "#filePath") {
        // Form 1 with R a parameter: the path of each caller's file.
        const label = tokens[k - 5].kind === "name" ? text(k - 5) : parameter;
        const uses = range(declaration.body + 1, declaration.end).filter((u) => tokens[u].kind === "name" && tokens[u].text === parameter);
        const calls = [];
        const modifiers = [];
        for (let m = declaration.open - 3; m >= 0 && MODIFIERS.has(text(m)); m -= 1) modifiers.push(text(m));
        const owner = (() => { for (let o = scan.blocks.inner[declaration.open]; o !== undefined; o = scan.blocks.inner[o]) { const names = headerNames(tokens, o); if (names.some((n) => TYPE_WORDS.has(n))) return names; } return []; })();
        if (!declaration.name) why = "a root parameter of an init, subscript or closure";
        else if (declaration.name === "callAsFunction") why = "a root parameter of callAsFunction, whose calls name no function";
        else if (module.declared.overrides.has(declaration.name)) why = "a root parameter of a function that an override can replace";
        else if (owner.includes("class") && !owner.includes("final") && !modifiers.some((m) => ["static", "final", "private"].includes(m))) why = "a root parameter of a class member a subclass can override";
        else if (label === "_") why = "a root parameter without a label";
        else {
          for (const [other, { tokens: theirs }] of module) {
            theirs.forEach((call, c) => {
              if (call.kind !== "name" || call.text !== declaration.name || other === file && c === declaration.open - 1) return;
              if (theirs[c + 1] && theirs[c + 1].text === "(") {
                let depth = 0;
                for (let a = c + 1; a < theirs.length; a += 1) {
                  if (["(", "[", "{"].includes(theirs[a].text)) depth += 1;
                  else if ([")", "]", "}"].includes(theirs[a].text) && --depth === 0) break;
                  else if (depth === 1 && theirs[a].text === label && theirs[a + 1] && theirs[a + 1].text === ":") why = "a call at " + other + ":" + call.line + " passes " + label + ":";
                }
                calls.push(other);
              } else {
                why = why || declaration.name + " at " + other + ":" + call.line + " is not a call";
              }
            });
          }
        }
        if (!why && uses.length === 0) why = "the root parameter is not used";
        if (!why && calls.length === 0) why = "no call of " + declaration.name + " was found";
        const proofs = why ? [] : uses.map((u) => prove(u, [...new Set(calls)]));
        why = why || (proofs.find((proof) => proof.why) || {}).why || null;
        if (!why) proofs.forEach(accept);
      } else if ((type === "StaticString" && ["#filePath", "#file"].includes(token.text)) || (type === "SourceLocation" && token.text === "#_sourceLocation")) {
        // Form 3.
        const label = (u) => text(u + 1) === ":" && ["(", ","].includes(text(u - 1));
        const uses = range(declaration.body + 1, declaration.end).filter((u) => tokens[u].kind === "name" && tokens[u].text === parameter && !label(u));
        const leak = uses.find((u) => !passesThrough(u));
        if (leak !== undefined) why = "line " + tokens[leak].line + " uses " + parameter + " in a form the check cannot prove";
      } else {
        why = "a root parameter of type " + type;
      }
    } else {
      why = root ? "not a form the check proves" : "a path that climbs";
    }
    if (why) judged.push({ line: token.line, rule: token.text + ": " + why });
    else accounted.add(k);
  }

  // Markers: "// replay-path: …" in a comment, and the file's "// replay-pin: …".
  const lines = source.split("\n");
  const codeLines = code.split("\n");
  const markers = [];
  const pins = [];
  lines.forEach((sourceLine, at) => {
    for (const [word, list] of [["replay-path:", markers], ["replay-pin:", pins]]) {
      const offset = sourceLine.indexOf(word);
      if (offset === -1 || codeLines[at][offset] !== " ") continue;
      list.push({ line: at + 1, claim: sourceLine.slice(offset + word.length).trim(), trailing: codeLines[at].trim() !== "", used: false });
    }
  });
  for (const marker of markers) {
    if (marker.trailing) {
      marker.from = marker.to = marker.line;
    } else {
      let s = tokens.findIndex((token) => token.line > marker.line && token.kind !== "newline");
      if (s === -1) continue;
      marker.from = tokens[s].line;
      while (text(s) === "@") {
        s += 2;
        if (text(s) === "(") { for (let d = 0; s < tokens.length; s += 1) { if (text(s) === "(") d += 1; else if (text(s) === ")" && --d === 0) break; } s += 1; }
        while (tokens[s] && tokens[s].kind === "newline") s += 1;
      }
      let depth = 0;
      for (; s < tokens.length; s += 1) {
        if (["(", "["].includes(text(s))) depth += 1;
        else if ([")", "]"].includes(text(s))) depth -= 1;
        else if (text(s) === "{" && depth === 0) {
          // A marker above a type would cover every member; it belongs on the member.
          if (headerNames(tokens, s).some((name) => TYPE_WORDS.has(name))) marker.type = true;
          s = close.has(s) ? close.get(s) : tokens.length - 1;
          break;
        }
        else if (depth === 0 && ended(tokens, s)) break;
      }
      marker.to = tokens[Math.min(s, tokens.length - 1)].line;
    }
    if (marker.type) {
      faults.push({ line: marker.line, rule: "a marker above a type. Put it above the member it judges" });
      marker.from = marker.to = -1;
      marker.used = true;
    }
    const none = /^none\s*\((.*\S.*)\)$/.exec(marker.claim);
    const claimed = none || /^none\b/.test(marker.claim) ? [] : marker.claim.split(/[,\s]+/).filter(Boolean);
    if (!none && claimed.length === 0) faults.push({ line: marker.line, rule: 'a marker with no path, and no "none (<reason>)"' });
    for (const target of claimed) {
      if (index.known.has(target.replace(/\/+$/, ""))) named.set(target.replace(/\/+$/, ""), "the marker at line " + marker.line);
      else faults.push({ line: marker.line, rule: "the marker names " + target + ", which is no file or folder of the repo" });
    }
  }
  for (const { line, rule } of judged) {
    const covering = markers.filter((marker) => marker.from <= line && line <= marker.to);
    covering.forEach((marker) => { marker.used = true; });
    if (covering.length === 0) faults.push({ line, rule, marker: true });
  }
  for (const marker of markers) if (!marker.used) faults.push({ line: marker.line, rule: "a marker that covers no root or climb. Delete it" });
  const pin = pinOf(scan, markers.map((marker) => marker.claim));
  if (markers.length > 0 && !pins.some((other) => other.claim === pin)) {
    faults.push({ line: (pins[0] || markers[0]).line, rule: pins.length > 0 ? "the code of the file changed since its markers were judged. Judge each again" : "a file with markers and no pin", pin });
  }
  if (markers.length === 0) for (const other of pins) faults.push({ line: other.line, rule: "a pin in a file with no marker. Delete it" });
  for (const fault of faults) if (fault.marker || fault.pin) fault.pin = pin;
  return { named, faults };
}

const range = (from, to) => Array.from({ length: Math.max(0, to - from) }, (_, at) => from + at);

// One line per fault; an empty list means every row lists its module inputs and every file outside them that a test
// file names.
function problems(repo) {
  const tablePath = path.join(repo, TABLE);
  if (!fs.existsSync(tablePath)) return [TABLE + " is missing"];
  const { rows, problems: found } = parseTable(fs.readFileSync(tablePath, "utf8"));
  const files = listFiles(repo);
  const under = (target) => files.filter((file) => file === target || file.startsWith(target + "/"));
  const swift = files.filter((file) => file.startsWith(TESTS + "/") && file.endsWith(".swift"));
  const scanned = new Map(swift.map((file) => {
    const source = fs.readFileSync(path.join(repo, file), "utf8");
    const scan = { source, ...scanSwift(source) };
    scan.tokens = tokenize(scan.bare, scan.strings);
    scan.blocks = blocks(scan.tokens);
    return [file, scan];
  }));
  const known = new Set(files.flatMap((file) => file.split("/").map((_, at, parts) => parts.slice(0, at + 1).join("/"))));
  const folded = new Map();
  for (const target of known) folded.set(caseless(target), [...(folded.get(caseless(target)) || []), target]);
  const index = { known, caseless: folded, folders: [".", ...new Set(files.flatMap((file) => file.split("/").slice(0, -1).map((_, at, parts) => parts.slice(0, at + 1).join("/"))))] };
  // What the module declares that a proven form must not trust: funcs named like an assertion, overrides, an Issue extension.
  scanned.declared = { funcs: new Set(), names: new Set(), overrides: new Set(), issueExtension: false };
  for (const { tokens } of scanned.values()) {
    tokens.forEach((token, k) => {
      if (token.text === "func" && tokens[k + 1]) scanned.declared.funcs.add(tokens[k + 1].text);
      if (token.text === "override") {
        let f = k + 1;
        while (tokens[f] && MODIFIERS.has(tokens[f].text)) f += 1;
        if (tokens[f] && tokens[f].text === "func" && tokens[f + 1]) scanned.declared.overrides.add(tokens[f + 1].text);
      }
      if (["func", "struct", "enum", "class", "actor", "typealias", "protocol", "let", "var", "case"].includes(token.text) && tokens[k + 1] && tokens[k + 1].kind === "name") {
        scanned.declared.names.add(tokens[k + 1].text);
      }
      // An extension or a typealias that names Issue anywhere (Testing.Issue, a typealias of it) can add a record.
      if (["extension", "typealias"].includes(token.text) && headerNames(tokens, tokens.findIndex((other, at) => at > k && ["{", "\n"].includes(other.text))).includes("Issue")) {
        scanned.declared.issueExtension = true;
      }
    });
  }
  const scans = swift.map((file) => [file, namedPaths(files, index, file, scanned.get(file), scanned)]);
  const named = new Map(scans.map(([file, scan]) => [file, scan.named]));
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
    if (![...scanned.values()].some((scan) => declares.test(scan.code))) found.push(row.id + ": no file in " + TESTS + " declares " + row.suite + " at the top level");
    for (const [file, paths] of named) {
      for (const [target, how] of paths) {
        if (target === null) found.push(row.id + ": " + file + " names " + how);
        else if (!covered(target)) fault(file + " names " + target + " (" + how + "), which the row does not cover");
      }
    }
  }
  for (const [file, scan] of scans) {
    for (const { line, rule, pin } of scan.faults) {
      found.push(file + ":" + line + " builds a repo path at run time (" + rule + "), which the replay key cannot follow" + (pin === undefined ? "" :
        '. Name each repo path it reaches in "// replay-path: <path>, …", or write "// replay-path: none (<reason>)", above its declaration or at the end of the line, and set "// replay-pin: ' + pin + '" in the file'));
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
