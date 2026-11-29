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
// may not hold. A file that reaches the repo through #filePath and builds a path at run time is a fault as well,
// since the check cannot tell which file it reads (namedPaths lists the forms); scripts/build/replay-not-repo-paths.json
// names each such line that reads no repo file, with the reason and the pin of the code it was judged on (pinOf), and an
// entry that silences nothing is a fault.
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const TABLE = "scripts/build/replay-suites.txt";
// Lines that build a path at run time but read no repo file: [{file, line (the trimmed line), reason, pin (pinOf)}].
const EXEMPT = "scripts/build/replay-not-repo-paths.json";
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
      if (text.startsWith("//", i)) {
        const end = text.indexOf("\n", i) === -1 ? text.length : text.indexOf("\n", i);
        blank(i, end, code); blank(i, end, bare);
        i = end;
      } else if (text.startsWith("/*", i)) {
        let end = i + 2;
        for (let open = 1; end < text.length && open > 0; end += 1) {
          if (text.startsWith("/*", end)) { open += 1; end += 1; } else if (text.startsWith("*/", end)) { open -= 1; end += 1; }
        }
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
        value += text.slice(i, i + escape.length + 1);
        i += escape.length + 1;
      } else {
        value += text[i];
        i += 1;
      }
    }
    const end = Math.min(text.length, i + quote.length);
    blank(from, end, bare);
    strings.push({ text: value, start, end, line: lineAt(start) });
    return end;
  }

  scanCode(0, false);
  return { code: code.join(""), bare: bare.join(""), strings };
}

// The declarations of one Swift file with the brace depth at each offset of bare. around(at) walks back from at and
// takes, at each brace depth, the nearest declaration: the chain of declarations around at. Its member is the outermost
// func, init, subscript, var or let in that chain, so a local belongs to its member.
function outline(bare) {
  const depth = [];
  let level = 0;
  for (const c of bare) {
    if (c === "}") level -= 1;
    depth.push(level);
    if (c === "{") level += 1;
  }
  // A name may be backticked, a func may be an operator, and an enum case counts as a let.
  const declarations = [...bare.matchAll(/\b(?:(func)\s+(`?[A-Za-z_]\w*`?|[-+*\/%<>=!&|^~?.]+)|(var|let|case)\s+(?!(?:let|var)\b)(`?[A-Za-z_]\w*`?)|(?<![.\w])(init)[?!]?\s*[(<]|(subscript)\s*[(<]|(?:struct|class|enum|actor|extension|protocol)\s+([A-Za-z_][\w.]*))/g)]
    .map((match) => {
      const statement = bare.slice(Math.max(bare.lastIndexOf("\n", match.index), bare.lastIndexOf(";", match.index)) + 1, match.index);
      const kind = match[1] || (match[3] && (match[3] === "case" ? "let" : match[3])) || match[5] || (match[6] && "func") || "type";
      const written = match[2] || match[4];
      const name = (written && written.replace(/`/g, "")) || (match[7] && match[7].split(".").at(-1)) || null;
      const nameAt = written ? match.index + match[0].lastIndexOf(name) : match.index + match[0].length;
      return { at: match.index, kind, name, nameAt, hidden: /\b(?:private|fileprivate)\b(?!\s*\(set\))/.test(statement) };
    });
  const around = (at) => {
    const chain = [];
    const taken = new Set();
    let floor = depth[at];
    let k = at;
    for (const declaration of declarations.filter((other) => other.at < at).reverse()) {
      for (; k > declaration.at; k -= 1) floor = Math.min(floor, depth[k]);
      if (depth[declaration.at] !== floor || taken.has(floor)) continue;
      taken.add(floor);
      chain.push(declaration);
    }
    let member = chain.filter((declaration) => declaration.kind !== "type").at(-1);
    // A use in an attribute after a member belongs to the declaration the attribute is on.
    if (member && [...bare.slice(member.at, at).matchAll(/\n\s*@/g)].some((line) => depth[member.at + line.index + line[0].length - 1] === depth[member.at])) {
      const next = declarations.find((other) => other.at > at && depth[other.at] === depth[member.at]);
      return next && next.kind !== "type" ? around(next.at + 1) : null;
    }
    const outside = chain.slice(chain.indexOf(member));
    return member && { member, types: outside.filter((declaration) => declaration.kind === "type"), hidden: outside.some((declaration) => declaration.hidden) };
  };
  return { depth, declarations, around };
}

// What reaches the repo as #filePath does: #filePath itself, and SourceLocation.filePath (#_sourceLocation).
const ROOT = /#filePath\b|\.filePath\b/g;

// The members of one Swift file that hand a #filePath root to code outside the file. A member holds the root when it
// uses it or names a member that holds it (bare, or after Self., self. or its type's name). It hands the root out
// unless it or a type around it is private or fileprivate (private(set) is not), or its type cannot hold a path and it
// takes no path in: a func or subscript with no result or one of NO_PATH and no parameter that could hold a path, a
// var or let written as one of NO_PATH. Every other type carries one (a custom struct, a tuple, URLComponents, a type
// of another file), and so do an init, an enum case and a var or let with no written type. A parameter takes a path in
// unless its type is one of NO_PATH or StaticString, or its default is #filePath, #line or another source-location
// literal. The root passes on only through a member that carries it. A use of the root in no member is a fault too.
// Returns the offsets to report.
const NO_PATH = /^(?:Void|\(\s*\)|Bool|Int|UInt|Double|Data|Date|Never)$/;
const noPath = (type) => {
  const plain = type.trim().replace(/[?!]+$/, "").trim();
  const collection = /^\[\s*(.+?)\s*(?::\s*(.+?)\s*)?\]$/.exec(plain);
  return collection ? noPath(collection[1]) && (collection[2] === undefined || noPath(collection[2])) : NO_PATH.test(plain);
};
function filePathEscapes(bare, { depth, declarations, around }) {
  const parameters = (member) => {
    const rest = bare.slice(member.at);
    let at = rest.indexOf("(");
    const from = at;
    for (let open = 0; at !== -1 && at < rest.length; at += 1) {
      if (rest[at] === "(") open += 1;
      else if (rest[at] === ")" && --open === 0) break;
    }
    return { list: from === -1 || /[{=]/.test(rest.slice(0, from)) ? "" : rest.slice(from + 1, at), after: rest.slice(at + 1) };
  };
  const carries = (member) => {
    if (member.kind === "init") return true;
    if (member.kind === "func") {
      const result = /^[^{]*?->\s*([^{\n]*)/.exec(parameters(member).after);
      return result !== null && !noPath(result[1].replace(/\bwhere\b.*/, ""));
    }
    const written = /^\w+\s+\w+\s*:\s*([^={\n]*)/.exec(bare.slice(member.at));
    return written === null || !noPath(written[1]);
  };
  const takesPath = (member) => member.kind === "func" && parameters(member).list.split(/,(?![^(\[<]*[)\]>])/).some((parameter) => {
    const typed = /:\s*([^=]*?)\s*(?:=\s*(.*))?$/.exec(parameter.trim());
    if (!typed) return parameter.trim() !== "";
    return !(noPath(typed[1].replace(/^inout\s+/, "")) || /^StaticString\b/.test(typed[1]) || /^#(?:filePath|fileID|file|line|column|function|_sourceLocation)\b/.test(typed[2] || ""));
  });
  // A parameter shadows a name in its whole member. A local shadows a use after it in the block that holds its
  // declaration (let, var, guard let, a closure parameter), or, for for, if let and while let, in the block that opens
  // after it.
  const blockEnd = (open) => { let k = open + 1; while (k < bare.length && !(bare[k] === "}" && depth[k] === depth[open])) k += 1; return k; };
  const shadows = (found, name, at) => {
    if (!found) return false;
    const from = found.member.at;
    const { list } = parameters(found.member);
    if ((found.member.kind === "func" || found.member.kind === "init") && new RegExp("(?:^|,)\\s*(?:\\w+\\s+)?" + name + "\\s*:").test(list)) return true;
    const local = new RegExp("\\b(?:(for(?:\\s+case)?\\s+(?:let\\s+|var\\s+)?|(?:if|while)\\s+(?:case\\s+)?(?:let|var)\\s+)|(?:guard\\s+(?:case\\s+)?)?(?:let|var)\\s+)" + name + "\\b|(\\{)\\s*\\(?\\s*(?:\\w+\\s*,\\s*)*" + name + "\\s*(?:,\\s*\\w+\\s*)*\\)?\\s*in\\b", "g");
    for (const match of bare.slice(from).matchAll(local)) {
      const p = from + match.index;
      if (p >= at) break;
      const named = new RegExp(name + "\\b").exec(match[0]);
      if (named && p + named.index + name.length === at) return true;
      let open;
      if (match[1]) {
        open = p;
        while (open < at && !(bare[open] === "{" && depth[open] === depth[p])) open += 1;
      } else if (match[2]) {
        open = p;
      } else {
        open = p;
        while (open > from && !(bare[open] === "{" && depth[open] === depth[p] - 1)) open -= 1;
      }
      if (bare[open] === "{" && open < at && at < blockEnd(open)) return true;
    }
    return false;
  };
  const holding = new Map();
  const orphans = [];
  let uses = [...bare.matchAll(ROOT)].map((match) => match.index);
  while (uses.length > 0) {
    const fresh = [];
    for (const use of uses) {
      const found = around(use);
      if (!found) {
        orphans.push(use);
        continue;
      }
      if (holding.has(found.member)) continue;
      holding.set(found.member, found.hidden);
      if (found.member.name && carries(found.member)) {
        const name = found.member.name.replace(/[^\w]/g, "\\$&");
        const owner = found.types[0] ? "|" + found.types[0].name.replace(/\W/g, "") : "";
        const reference = new RegExp("(?:(?:^|[^.\\w])|\\b(?:Self|self" + owner + ")\\.)`?" + name + "(?![\\w" + (/\w/.test(found.member.name) ? "" : "\\/%<>=!&|^~?.+*-") + "])", "g");
        // A declaration of the same name, an argument label (name:) and a bare name that a parameter or local of the
        // member around it shadows are no use of the member.
        for (const match of bare.matchAll(reference)) {
          const at = match.index + match[0].length;
          const nameAt = at - found.member.name.length;
          if (declarations.some((other) => other.nameAt === nameAt) || /^`?:/.test(bare.slice(at))) continue;
          if (!/\.`?$/.test(match[0].slice(0, -found.member.name.length)) && shadows(around(at), found.member.name, at)) continue;
          fresh.push(at);
        }
      }
    }
    uses = fresh;
  }
  return [...holding].filter(([member, hidden]) => !hidden && (carries(member) || takesPath(member))).map(([member]) => member.at).concat(orphans);
}

// The pin of the code an exempted line depends on: the first 12 hex digits of the SHA-256 of its file's code, comments
// blanked and white space collapsed. What a line reads can be built anywhere in its file (a call closed on its own
// line, an enum case, a subscript, an operator), so any edit to the file makes its entries faults until someone judges
// each reason again and sets the new pin.
const pinOf = (code) => crypto.createHash("sha256").update(code.replace(/\s+/g, " ")).digest("hex").slice(0, 12);

// What one Swift file names outside MODULE_INPUTS: named maps each file or folder to how the file names it (a null
// target is a resource name the checker cannot find), and built lists the lines that build a path at run time.
//
// A string is a path when it is one from the Swift file's folder or any folder above it, as #filePath code builds it;
// a string that climbs with ".." counts from every folder of the repo, and one that reaches no file is a fault in any
// file. A path in another letter case or Unicode normalization names the path it matches, as the Mac file system
// reads it.
// A test reaches a repo file outside its bundle only from #filePath or SourceLocation.filePath (ROOT). So the root must
// stay in its file: a member that hands it to other files is a fault (filePathEscapes), and in a file whose code holds
// ROOT these forms build a path the check cannot follow, and each is a fault ("built"):
//   - a string with a \( ) hole or a String(format:) specifier whose fixed text holds a "/" or an extension (a "."
//     between two holes counts), unless the text before the first hole ends in a folder that is a path (that folder is
//     then named, so the row must cover all of it), or starts with "/" and is not joined to something before it;
//   - a bare extension string (".rules"), and a path-like string or "." next to "+", "+=", .append( or .appending(
//     that is no path itself;
//   - .appendingPathExtension(, conformingTo:, .joined( whose separator could be part of a file name, and a folder
//     listing (.enumerator(, .contentsOfDirectory(, .subpaths().
//   - in a path API (appendingPathComponent(, appending(path:, fileURLWithPath:, atPath:, contentsOfFile:, FilePath()
//     a holed string is judged whatever its fixed text holds, and appendingPathComponent( and appending(path: join it
//     to the URL before it, so a leading "/" does not make it absolute.
// An exemption holds the pin of its file's code, so any edit to the file (the folder a listing gets, a caller that
// passes another one) makes the line a fault again.
// This is a bounded contract, not data flow. It does not follow a root a member passes as an argument, a closure or
// an inout parameter to code of another file, a root stored by assignment (a setUp() that fills a stored property), a private root read
// through another instance (shared.base), a tuple-destructured let, a root an exempted member hands to other files
// (its exemption gives the reason; a caller in another file is not in its pin), a path from an environment variable, FileManager.currentDirectoryPath, a path read from a
// file, a gitignored file, a path inside a longer string with no hole, or Swift source the scanner misreads (a regex
// literal holding a quote). The train gate and the nightly run still run every replay without the cache.
const PATH_TEXT = /^[A-Za-z0-9_.\/+-]+$/;
const EXTENSION = /\.[A-Za-z][A-Za-z0-9]*$/;
const CLIMB = /(?:^|\/)\.\.(?:\/|$)/;
// The Mac file system ignores letter case and Unicode normalization.
const caseless = (target) => target.normalize("NFC").toLowerCase();
// Code before a literal that joins it to a string built before it, code before a literal that a path API appends to a
// URL, and code before a literal that a path API reads.
const JOINED = /(?:\+=?|\.append(?:ing)?\((?:\s*contentsOf:)?)\s*$/;
const PATH_JOIN = /(?:\.appendingPathComponent\(|\.appending\(\s*(?:path|component|components):)\s*$/;
const PATH_ARGUMENT = /(?:\.appendingPathComponent\(|\.appending\(\s*(?:path|component|components):|fileURLWithPath:|atPath:|contentsOfFile:|FilePath\()\s*$/;
const FORMAT = /%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA]/g;
const pathLike = (text) => PATH_TEXT.test(text) && !/^[.\/]*$/.test(text) && (text.includes("/") || EXTENSION.test(text));

function namedPaths(files, index, file, { source, code, bare, strings }) {
  const folders = [];
  for (let folder = path.posix.dirname(file); folders.at(-1) !== "."; folder = path.posix.dirname(folder)) folders.push(folder);
  // A literal resolves from each folder above the Swift file, or, when it climbs with "..", from every folder of the
  // repo, since the code may have pointed it anywhere first. The Mac file system ignores letter case, so a literal that
  // names no path in its own case names the paths it matches in any case.
  const resolve = (literal) => {
    const targets = (CLIMB.test(literal) ? index.folders : folders)
      .map((base) => path.posix.normalize(path.posix.join(base, literal)).replace(/\/$/, ""))
      .filter((target) => !target.startsWith("..") && target !== ".");
    const exact = targets.filter((target) => index.known.has(target));
    return exact.length > 0 ? [...new Set(exact)] : [...new Set(targets.flatMap((target) => index.caseless.get(caseless(target)) || []))];
  };
  const named = new Map();
  const built = [];
  const lineAt = (at) => source.slice(0, at).split("\n").length;
  const pin = pinOf(code);
  const build = (at, rule) => {
    const line = lineAt(at);
    built.push({ file, line, text: source.split("\n")[line - 1].trim(), rule, pin });
  };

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

  for (const literal of strings) {
    const { text } = literal;
    if (/^[.\/]*$/.test(text) || text.includes("\0")) continue;
    const targets = resolve(text);
    for (const target of targets) named.set(target, 'the string "' + text + '"');
    if (targets.length === 0 && CLIMB.test(text)) build(literal.start, 'the ".." path "' + text + '", which reaches no file from any folder');
  }

  if (!new RegExp(ROOT.source).test(bare)) return { named, built };
  for (const literal of strings) {
    const holed = literal.text.replace(FORMAT, "\0");
    const shown = holed.replace(/\0/g, "\\(…)");
    if (holed.includes("\0")) {
      const pieces = holed.split("\0");
      const dotted = (piece, at) => piece === "." && at > 0 && at < pieces.length - 1;
      const before = bare.slice(0, literal.start);
      const joined = JOINED.test(before) || PATH_JOIN.test(before);
      const pathy = PATH_ARGUMENT.test(before) || pieces.some((piece, at) => piece.includes("/") || /\.[A-Za-z][A-Za-z0-9]*(?=\s|$)/.test(piece) || dotted(piece, at));
      if (holed.startsWith("/") && !joined || !pathy) continue;
      const folder = pieces[0].slice(0, pieces[0].lastIndexOf("/") + 1);
      const targets = folder && !holed.startsWith("/") ? resolve(folder) : [];
      for (const target of targets) named.set(target, 'the folder before the hole in "' + shown + '"');
      if (targets.length === 0) build(literal.start, 'a hole in "' + shown + '"');
    } else if (/^\.[A-Za-z][A-Za-z0-9]*$/.test(literal.text)) {
      build(literal.start, 'the extension "' + literal.text + '"');
    } else if (literal.text === "." || pathLike(literal.text) && resolve(literal.text).length === 0) {
      const before = bare.slice(0, literal.start);
      const after = bare.slice(literal.end);
      if (JOINED.test(before) || /^\s*\+(?!=)/.test(after)) build(literal.start, '"+" or .appending next to "' + literal.text + '"');
    }
  }
  for (const match of bare.matchAll(/\.appendingPathExtension\s*\(/g)) build(match.index, ".appendingPathExtension");
  for (const match of bare.matchAll(/\.joined\s*\(/g)) {
    const open = match.index + match[0].length;
    const separator = strings.find((literal) => /^\s*separator:\s*$/.test(bare.slice(open, literal.start)));
    const safe = separator && /^\s*\)/.test(bare.slice(separator.end)) && separator.text !== "" && !PATH_TEXT.test(separator.text);
    if (!safe) build(match.index, ".joined with a separator a file name can hold");
  }
  for (const match of bare.matchAll(/\bconformingTo\s*:/g)) build(match.index, "conformingTo:");
  for (const match of bare.matchAll(/\.(?:enumerator|contentsOfDirectory|subpathsOfDirectory|subpaths)\s*\(/g)) build(match.index, "a folder listing");
  for (const at of filePathEscapes(bare, outline(bare))) build(at, "a #filePath root that code outside the file can reach");
  return { named, built };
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
  const scanned = new Map(swift.map((file) => {
    const source = fs.readFileSync(path.join(repo, file), "utf8");
    return [file, { source, ...scanSwift(source) }];
  }));
  const known = new Set(files.flatMap((file) => file.split("/").map((_, at, parts) => parts.slice(0, at + 1).join("/"))));
  const folded = new Map();
  for (const target of known) folded.set(caseless(target), [...(folded.get(caseless(target)) || []), target]);
  const index = { known, caseless: folded, folders: [".", ...new Set(files.flatMap((file) => file.split("/").slice(0, -1).map((_, at, parts) => parts.slice(0, at + 1).join("/"))))] };
  const scans = swift.map((file) => [file, namedPaths(files, index, file, scanned.get(file))]);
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
  const exempt = fs.existsSync(path.join(repo, EXEMPT)) ? JSON.parse(fs.readFileSync(path.join(repo, EXEMPT), "utf8")) : [];
  const used = new Set();
  const lineOf = new Map();
  for (const built of scans.flatMap(([, scan]) => scan.built)) {
    const same = exempt.filter((other) => other.file === built.file && other.line === built.text);
    const entry = same.find((other) => other.pin === built.pin && [undefined, built.line].includes(lineOf.get(other)));
    if (entry) {
      used.add(entry);
      lineOf.set(entry, built.line);
    }
    else found.push(built.file + ":" + built.line + " builds a repo path at run time (" + built.rule + "), which the replay key cannot follow. " +
      (same.length > 0 ? "Its entry in " + EXEMPT + " was judged on other code. Judge the reason again against the code now, then set " :
        "Name the file as one string literal, or add the line to " + EXEMPT + " with the reason it reads no repo file and ") + '"pin": "' + built.pin + '"');
  }
  for (const entry of exempt) {
    if (!used.has(entry)) found.push(EXEMPT + ": the entry for " + entry.file + ' "' + entry.line + '" silences no fault. Delete it');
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
