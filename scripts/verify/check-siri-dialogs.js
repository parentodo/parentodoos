const fs = require("node:fs");
const path = require("node:path");

const DEFAULT_RESOURCES = path.join(__dirname, "../../parentodo-ios/Parentodo/Resources");
const DEFAULT_SOURCES = path.join(__dirname, "../../parentodo-ios/Parentodo");

function unescape(value) {
  return value.replace(/\\"/g, '"').replace(/\\\\/g, "\\");
}

function parseKeys(text) {
  const keys = new Set();
  const re = /"((?:[^"\\]|\\.)*)"\s*=/g;
  let match;
  while ((match = re.exec(stripComments(text)))) keys.add(unescape(match[1]));
  return keys;
}

function readKeys(file) {
  return parseKeys(fs.readFileSync(file, "utf8"));
}

function shippedLocales(resourcesDir) {
  return fs
    .readdirSync(resourcesDir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory() && entry.name.endsWith(".lproj"))
    .map((entry) => entry.name)
    .filter((name) =>
      fs
        .readdirSync(path.join(resourcesDir, name))
        .some((file) => file.endsWith(".strings"))
    )
    .sort();
}

// Call sites that read the Siri table. The first argument is the key.
const SIRI_CALL = /\bSiriDialog\.(?:text|prompt|dialog)\(|\bLocalizedStringResource\(/g;

// Call sites whose key the checker cannot resolve on purpose. Keyed by
// "<path under the sources dir>:<first argument>", value is the reason.
const DYNAMIC_CALL_SITES = {};

const MAX_DEPTH = 4;

// Index just past the string literal that opens at `i`.
function skipString(text, i) {
  if (text.startsWith('"""', i)) {
    const close = text.indexOf('"""', i + 3);
    return close < 0 ? text.length : close + 3;
  }
  i += 1;
  while (i < text.length) {
    const c = text[i];
    if (c === "\\" && text[i + 1] === "(") {
      let depth = 0;
      i += 1;
      while (i < text.length) {
        if (text[i] === '"') {
          i = skipString(text, i);
          continue;
        }
        if (text[i] === "(") depth += 1;
        else if (text[i] === ")" && --depth === 0) {
          i += 1;
          break;
        }
        i += 1;
      }
      continue;
    }
    if (c === "\\") {
      i += 2;
      continue;
    }
    if (c === '"') return i + 1;
    if (c === "\n") return i;
    i += 1;
  }
  return i;
}

// Index just past the raw string (#"..."#, ##"""..."""##) that opens at `i`.
// A backslash does not escape its closing delimiter.
function skipRawString(text, i) {
  let hashes = 0;
  while (text[i + hashes] === "#") hashes += 1;
  const quotes = text.startsWith('"""', i + hashes) ? '"""' : '"';
  const delimiter = quotes + "#".repeat(hashes);
  const close = text.indexOf(delimiter, i + hashes + quotes.length);
  return close < 0 ? text.length : close + delimiter.length;
}

const RAW_STRING_OPEN = /#+"/y;

// Blanks comments out in place so every offset, and so every line number,
// stays exact. Comment markers inside string literals are left alone.
function stripComments(text) {
  const blank = (comment) => comment.replace(/[^\n]/g, " ");
  let out = "";
  let copied = 0;
  let i = 0;
  while (i < text.length) {
    RAW_STRING_OPEN.lastIndex = i;
    if (text[i] === '"') {
      i = skipString(text, i);
    } else if (text[i] === "#" && RAW_STRING_OPEN.test(text)) {
      i = skipRawString(text, i);
    } else if (text.startsWith("//", i) || text.startsWith("/*", i)) {
      const line = text[i + 1] === "/";
      const close = line ? text.indexOf("\n", i) : text.indexOf("*/", i + 2);
      const end = close < 0 ? text.length : line ? close : close + 2;
      out += text.slice(copied, i) + blank(text.slice(i, end));
      i = copied = end;
    } else {
      i += 1;
    }
  }
  return out + text.slice(copied);
}

// Splits the top-level arguments that start at `start` (just past an opening
// bracket) up to the matching closing bracket.
function scanArgs(text, start) {
  const args = [];
  let depth = 0;
  let argStart = start;
  let i = start;
  while (i < text.length) {
    const c = text[i];
    if (c === '"') {
      i = skipString(text, i);
      continue;
    }
    if (c === "(" || c === "[" || c === "{") depth += 1;
    else if (c === ")" || c === "]" || c === "}") {
      if (depth === 0) {
        const last = text.slice(argStart, i).trim();
        if (last) args.push(last);
        return { args, end: i + 1 };
      }
      depth -= 1;
    } else if (c === "," && depth === 0) {
      args.push(text.slice(argStart, i).trim());
      argStart = i + 1;
    }
    i += 1;
  }
  return { args, end: text.length };
}

// The expression that starts at `i`: up to the end of the line, continued
// while the next line opens with a ternary `?` or `:`.
function readExpr(text, i) {
  let depth = 0;
  const start = i;
  while (i < text.length) {
    const c = text[i];
    if (c === '"') {
      i = skipString(text, i);
      continue;
    }
    if (c === "(" || c === "[" || c === "{") depth += 1;
    else if (c === ")" || c === "]" || c === "}") {
      if (depth === 0) break;
      depth -= 1;
    } else if ((c === "\n" || c === ";") && depth === 0) {
      const rest = text.slice(i + 1).match(/^\s*/)[0].length;
      const next = text[i + 1 + rest];
      if (c === "\n" && (next === "?" || (next === ":" && text[i + 2 + rest] !== ":"))) {
        i += 1 + rest;
        continue;
      }
      break;
    }
    i += 1;
  }
  return text.slice(start, i).trim();
}

function literalKey(expr) {
  const match = expr.match(/^"((?:[^"\\]|\\[^(])*)"$/);
  return match ? unescape(match[1]) : null;
}

// Splits `cond ? a : b` at its top-level operators, or returns null.
function splitTernary(expr) {
  let depth = 0;
  let question = -1;
  for (let i = 0; i < expr.length; i += 1) {
    const c = expr[i];
    if (c === '"') {
      i = skipString(expr, i) - 1;
      continue;
    }
    if (c === "(" || c === "[" || c === "{") depth += 1;
    else if (c === ")" || c === "]" || c === "}") depth -= 1;
    else if (depth === 0 && c === "?" && /\s/.test(expr[i - 1] || "") && /\s/.test(expr[i + 1] || "")) {
      if (question < 0) question = i;
    } else if (depth === 0 && question >= 0 && c === ":" && /\s/.test(expr[i - 1] || "")) {
      return [expr.slice(question + 1, i).trim(), expr.slice(i + 1).trim()];
    }
  }
  return null;
}

function escapeRe(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// The text a local name can be assigned in: from the enclosing func to `at`.
function localScope(text, at) {
  const before = text.slice(0, at);
  const funcs = [...before.matchAll(/\bfunc\s/g)];
  return funcs.length ? before.slice(funcs[funcs.length - 1].index) : before;
}

// Every right-hand side assigned to `name` in scope, or null if there is none.
function assignedValues(name, text, at) {
  const id = escapeRe(name);
  const values = [];
  const local = new RegExp(
    `(?:\\b(?:let|var)\\s+${id}\\s*(?::[^=\\n]+?)?|(?:^|[\\s:;{])${id})\\s*=(?!=)\\s*`,
    "gm"
  );
  const scope = localScope(text, at);
  for (const match of scope.matchAll(local)) values.push(readExpr(scope, match.index + match[0].length));
  const shared = new RegExp(`\\bstatic\\s+(?:let|var)\\s+${id}\\s*(?::[^=\\n]+?)?\\s*=(?!=)\\s*`, "g");
  for (const match of text.matchAll(shared)) values.push(readExpr(text, match.index + match[0].length));
  return values;
}

// Resolves a key expression to the literals it can hold. `keys` is null when
// any path through the expression is not a plain string literal.
function resolveKey(expr, text, at, depth = 0) {
  const literal = literalKey(expr);
  if (literal !== null) return [literal];
  if (depth >= MAX_DEPTH) return null;
  const all = (exprs) => {
    const keys = [];
    for (const item of exprs) {
      const resolved = resolveKey(item, text, at, depth + 1);
      if (!resolved) return null;
      keys.push(...resolved);
    }
    return keys.length ? keys : null;
  };

  const ternary = splitTernary(expr);
  if (ternary) return all(ternary);

  const subscript = expr.match(/^([A-Za-z_]\w*)\s*\[[\s\S]*\]$/);
  if (subscript) {
    const arrays = assignedValues(subscript[1], text, at);
    if (!arrays.length || !arrays.every((value) => value.startsWith("["))) return null;
    return all(arrays.flatMap((value) => scanArgs(value, 1).args));
  }

  const call = expr.match(/^([A-Za-z_]\w*)\s*\([\s\S]*\)$/);
  if (call) {
    const decl = new RegExp(`\\bfunc\\s+${escapeRe(call[1])}\\s*[(<]`).exec(text);
    if (!decl) return null;
    const open = text.indexOf("{", decl.index);
    if (open < 0) return null;
    const body = text.slice(open + 1, scanArgs(text, open + 1).end - 1);
    const returns = [...body.matchAll(/\breturn\s+/g)].map((m) => readExpr(body, m.index + m[0].length));
    return returns.length ? all(returns) : null;
  }

  const name = expr.match(/^(?:(?:Self|[A-Za-z_]\w*)\.)?([A-Za-z_]\w*)$/);
  if (name) {
    const values = assignedValues(name[1], text, at);
    return values.length ? all(values) : null;
  }
  return null;
}

function codeUsage(sourcesDir) {
  const keys = new Set();
  const unresolved = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        walk(file);
        continue;
      }
      if (!entry.name.endsWith(".swift")) continue;
      const text = stripComments(fs.readFileSync(file, "utf8"));
      const relative = path.relative(sourcesDir, file);
      for (const match of text.matchAll(SIRI_CALL)) {
        const { args } = scanArgs(text, match.index + match[0].length);
        if (!args.length) continue;
        if (match[0].startsWith("LocalizedStringResource") && !args.some((a) => /^table:\s*"Siri"$/.test(a))) {
          continue;
        }
        const expr = args[0];
        const resolved = resolveKey(expr, text, match.index);
        if (resolved) {
          for (const key of resolved) keys.add(key);
          continue;
        }
        if (DYNAMIC_CALL_SITES[`${relative}:${expr}`]) continue;
        const line = text.slice(0, match.index).split("\n").length;
        unresolved.push(`${relative}:${line} ${match[0]}${expr.replace(/\s+/g, " ")}, …)`);
      }
    }
  };
  walk(sourcesDir);
  return { keys, unresolved };
}

function codeKeys(sourcesDir) {
  return codeUsage(sourcesDir).keys;
}

function diff(left, right) {
  return [...left].filter((key) => !right.has(key)).sort();
}

function check(resourcesDir = DEFAULT_RESOURCES, sourcesDir = DEFAULT_SOURCES) {
  const problems = [];
  const locales = shippedLocales(resourcesDir);
  if (locales.length === 0) {
    problems.push("no localizations found under " + resourcesDir);
    return problems;
  }

  const baselineFile = path.join(resourcesDir, "en.lproj/Siri.strings");
  if (!fs.existsSync(baselineFile)) {
    problems.push("en.lproj/Siri.strings is missing; it is the key baseline");
    return problems;
  }
  const baseline = readKeys(baselineFile);
  if (baseline.size === 0) problems.push("en.lproj/Siri.strings has no keys");

  for (const locale of locales) {
    const file = path.join(resourcesDir, locale, "Siri.strings");
    if (!fs.existsSync(file)) {
      problems.push(`${locale}/Siri.strings is missing for a shipped localization`);
      continue;
    }
    const keys = readKeys(file);
    const missing = diff(baseline, keys);
    const extra = diff(keys, baseline);
    if (missing.length) problems.push(`${locale}/Siri.strings misses: ${missing.join(" | ")}`);
    if (extra.length) problems.push(`${locale}/Siri.strings has unknown keys: ${extra.join(" | ")}`);
  }

  const usage = codeUsage(sourcesDir);
  for (const site of usage.unresolved) {
    problems.push(
      `${site} passes a Siri key the checker cannot resolve; pass a string literal ` +
        "(directly, or through a let, static let, array or helper that only holds literals), " +
        "or add the call site to DYNAMIC_CALL_SITES with a reason"
    );
  }
  for (const key of diff(usage.keys, baseline)) {
    problems.push(`Siri dialog key is used in code but missing from en.lproj/Siri.strings: ${key}`);
  }

  return problems;
}

if (require.main === module) {
  const problems = check(process.argv[2], process.argv[3]);
  if (problems.length === 0) {
    console.log("[siri-dialogs] every shipped localization carries the full Siri dialog table");
  } else {
    for (const problem of problems) console.error("[siri-dialogs] ERROR " + problem);
    process.exitCode = 1;
  }
}

module.exports = { check, parseKeys, shippedLocales, codeKeys, codeUsage, resolveKey, stripComments };
