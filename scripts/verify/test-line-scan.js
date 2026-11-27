// TEST_LINE_SCAN: a test reads a source file, splits it into lines, and tests each line for text. A call split
// over two lines, or two calls on one line, are then miscounted, and the test goes green on a source it never judged.
// Whole-text scan: apply() in check-test-hygiene.js is per line and cannot see a contains( on the next line.
// code is lib.stripComments(text): comments are blanks, strings are kept so the "\n" literal survives.
//
// Swift site: .components(separatedBy: "\n" | "\r\n" | .newlines), .split(separator: "\n" with any other arguments, such
//             as maxSplits: or omittingEmptySubsequences:), .split(whereSeparator: \.isNewline), .split { $0.isNewline }
//             and .enumerateLines.
// JS site:    .split("\n"), .split('\n'), .split("\r\n"), .split(os.EOL), .split(EOL), and .split(/re/) where the
//             regex holds only \r, \n and the marks that join them (/\n/, /\r?\n/, /\r?\n|\r/).
// The chain is the run of ".name(...)" or ".name { ... }" segments after the site, across line breaks.
// Exempt: a chain that re-joins (.joined( / .join(), which is a text transform such as a comment stripper; in JS a
// chain that holds .slice(0, <literal at most 10>), the README's "first 10 lines" header read.
// A hit needs both: the file reads source, and a text test follows the site.
//   Swift reads source: the code holds pathExtension == "swift", a string literal ending in .swift", or a literal that
//     names Sources or ParentodoUITests. Window: the rest of the enclosing { } block.
//   JS reads source: the readFileSync( argument names __dirname or __filename, directly or through an identifier whose
//     const initializer does (up to two hops), or a name taken by destructuring from a relative require and used as a
//     value (const { ROOT } = require("./lib/test-env")). A temp file from mkdtemp never qualifies. Window: the chain,
//     and when the result is assigned to a name (const lines = ..., lines = ...) or looped over (for (const line of
//     ...)), the rest of the enclosing block.

const lib = require("./test-hygiene-lib.js");

const SWIFT_SITES = new RegExp([
  /\.components\(\s*separatedBy:\s*(?:"(?:\\r)?\\n"|(?:CharacterSet)?\.newlines)\s*\)/,
  /\.split\(\s*(?:[^(){}"]*,\s*)?(?:separator:\s*"(?:\\r)?\\n"|whereSeparator:\s*\\\.isNewline)\s*(?:,[^(){}"]*)?\)/,
  /\.split\s*(?:\([^(){}"]*)?\{\s*\$0\.isNewline\s*\}\s*\)?/,
  /\.enumerateLines\b/,
].map((one) => one.source).join("|"), "g");
const JS_SITES = /\.split\(\s*(?:"(?:\\r)?\\n"|'(?:\\r)?\\n'|\/(?:\\r|\\n|[?|()[\]:+*])+\/[a-z]*|(?:os\.)?EOL)\s*\)/g;
const JS_KEPT = /^\s*(?:(?:const|let|var)\s+)?[A-Za-z_$][\w$.]*\s*=(?!=)|^\s*for\s*(?:await\s*)?\(\s*(?:const|let|var)\s+[^=;]*\bof\b/;
const SWIFT_TESTS = /\.(?:contains|hasPrefix|hasSuffix)\s*\(|\.range\s*\(\s*of:|\.(?:firstIndex|lastIndex|first|last)\s*(?:\(\s*(?:where|of):|\{)/;
const JS_TESTS = /(?<!\bassert)\.(?:includes|startsWith|endsWith|indexOf|match|test)\s*\(/;
const SWIFT_READS_SOURCE = /pathExtension\s*==\s*"swift"|\.swift"|"[^"\n]*(?:Sources|ParentodoUITests)[^"\n]*"/;
const PAIRS = { "(": ")", "{": "}", "[": "]" };

// Index of the bracket that closes the one at open, skipping string literals. -1 when there is none.
function closeOf(code, open, quotes) {
  const want = PAIRS[code[open]];
  let depth = 0;
  for (let i = open; i < code.length; i += 1) {
    const c = code[i];
    if (quotes.includes(c)) {
      for (i += 1; i < code.length && code[i] !== c; i += 1) if (code[i] === "\\") i += 1;
      continue;
    }
    if (PAIRS[c]) depth += 1;
    else if (c === ")" || c === "}" || c === "]") {
      depth -= 1;
      if (depth === 0) return c === want ? i : -1;
    }
  }
  return -1;
}

// The innermost { } block around index at: [open, close], or the whole text when at is top level.
function enclosingBlock(code, at, quotes) {
  const stack = [];
  for (let i = 0; i < at; i += 1) {
    const c = code[i];
    if (quotes.includes(c)) {
      for (i += 1; i < at && code[i] !== c; i += 1) if (code[i] === "\\") i += 1;
      continue;
    }
    if (c === "{") stack.push(i);
    else if (c === "}") stack.pop();
  }
  if (!stack.length) return [0, code.length];
  const close = closeOf(code, stack[stack.length - 1], quotes);
  return [stack[stack.length - 1], close === -1 ? code.length : close];
}

// End of the chain of ".name(...)" and ".name { ... }" segments that starts at from.
function chainEnd(code, from, quotes, braces) {
  let p = from;
  for (;;) {
    let q = p;
    while (/\s/.test(code[q] || "")) q += 1;
    if (code.startsWith("?.", q)) q += 1;
    if (code[q] !== "." || code[q + 1] === ".") return p;
    q += 1;
    while (/\s/.test(code[q] || "")) q += 1;
    const name = /^[A-Za-z_$][\w$]*/.exec(code.slice(q, q + 80));
    if (!name) return p;
    q += name[0].length;
    let r = q;
    while (code[r] === " ") r += 1;
    if (code[r] === "(" || (braces && code[r] === "{")) {
      const close = closeOf(code, r, quotes);
      if (close === -1) return p;
      q = close + 1;
    }
    p = q;
  }
}

function jsReadsSource(code, siteAt) {
  const quotes = "\"'`";
  const startsAt = Math.max(code.lastIndexOf(";", siteAt), code.lastIndexOf("{", siteAt), code.lastIndexOf("}", siteAt)) + 1;
  const statement = code.slice(startsAt, siteAt);
  let initializer = statement;
  if (!/readFileSync\s*\(/.test(statement)) {
    const receiver = /([A-Za-z_$][\w$]*)\s*$/.exec(statement);
    initializer = receiver ? constInitializer(code, receiver[1]) : "";
  }
  const read = /readFileSync\s*\(/.exec(initializer);
  if (!read) return false;
  const open = read.index + read[0].length - 1;
  const close = closeOf(initializer, open, quotes);
  const argument = initializer.slice(open + 1, close === -1 ? initializer.length : close);
  return namesHere(code, argument, 2);
}

function constInitializer(code, name) {
  const m = new RegExp("\\b(?:const|let|var)\\s+" + name + "\\s*=([^;]*)").exec(code);
  return m ? m[1] : "";
}

// name is taken by destructuring from a relative require: a path a sibling module exports is a path in the repo.
function importedFromRepo(code, name) {
  return new RegExp("\\b(?:const|let|var)\\s*\\{[^}]*\\b" + name + "\\b[^}]*\\}\\s*=\\s*require\\(\\s*[\"'`]\\.{1,2}\\/").test(code);
}

// text mentions __dirname or __filename, or an identifier whose const initializer does, hops levels deep.
function namesHere(code, text, hops) {
  if (/__dirname|__filename/.test(text)) return true;
  if (hops === 0) return false;
  for (const id of new Set(text.match(/[A-Za-z_$][\w$]*/g) || [])) {
    if (/^(?:path|fs|require|join|resolve|process|String|utf8)$/.test(id)) continue;
    // A called name (laneClone(...)) makes its own folder; only a value is a path of the repo.
    if (importedFromRepo(code, id) && !new RegExp("\\b" + id.replace(/\$/g, "\\$") + "\\s*\\(").test(text)) return true;
    if (namesHere(code, constInitializer(code, id), hops - 1)) return true;
  }
  return false;
}

function swiftHits(file, code) {
  if (!SWIFT_READS_SOURCE.test(code)) return [];
  const out = [];
  for (const site of code.matchAll(SWIFT_SITES)) {
    const end = site.index + site[0].length;
    const chain = code.slice(end, chainEnd(code, end, '"', true));
    if (/\.joined\s*\(/.test(chain)) continue;
    const [, close] = enclosingBlock(code, site.index, '"');
    if (SWIFT_TESTS.test(code.slice(end, close))) out.push({ file, rule: "TEST_LINE_SCAN", line: lib.lineOf(code, site.index) });
  }
  return out;
}

function jsHits(file, code) {
  const quotes = "\"'`";
  const out = [];
  for (const site of code.matchAll(JS_SITES)) {
    const end = site.index + site[0].length;
    const to = chainEnd(code, end, quotes, false);
    const chain = code.slice(site.index, to);
    if (/\.join\s*\(/.test(chain)) continue;
    const head = /\.slice\(\s*0\s*,\s*(\d+)\s*\)/.exec(chain);
    if (head && Number(head[1]) <= 10) continue;
    if (!jsReadsSource(code, site.index)) continue;
    let window = chain;
    const startsAt = Math.max(code.lastIndexOf(";", site.index), code.lastIndexOf("{", site.index), code.lastIndexOf("}", site.index)) + 1;
    if (JS_KEPT.test(code.slice(startsAt, site.index))) {
      window = code.slice(site.index, enclosingBlock(code, site.index, quotes)[1]);
    }
    if (JS_TESTS.test(window)) out.push({ file, rule: "TEST_LINE_SCAN", line: lib.lineOf(code, site.index) });
  }
  return out;
}

function lineScanHits(file, code) {
  if (file.endsWith(".swift")) return swiftHits(file, code);
  if (file.endsWith(".js")) return jsHits(file, code);
  return [];
}

module.exports = { lineScanHits };
