"use strict";
// A small CommonJS tokenizer for the repo's static checks. It knows comments, strings,
// template literals (their \${} code is tokenized too) and regex literals, which is
// enough to find requires, declarations and identifier uses without a parser dependency.

const PUNCT = ["?.", "=>", "...", "===", "!==", "==", "!=", "&&", "||", "??", "<=", ">="];
const REGEX_AFTER = new Set(["(", ",", "=", ":", "[", "!", "&", "|", "?", "{", "}", ";", "&&", "||", "??", "=>", "return", "typeof", "case", "!==", "===", "==", "!="]);

// Tokens and the comments the scan skipped, each as [from, to, index of the token that follows it].
function scan(source) {
  const tokens = [];
  const comments = [];
  let i = 0;
  let line = 1;
  const push = (type, value, startLine) => tokens.push({ type, value, line: startLine });
  const prev = () => tokens[tokens.length - 1];
  const braceStack = [];
  if (source.startsWith("#!")) i = source.indexOf("\n") === -1 ? source.length : source.indexOf("\n");

  while (i < source.length) {
    const c = source[i];
    if (c === "\n") { line++; i++; continue; }
    if (/\s/.test(c)) { i++; continue; }
    if (c === "/" && source[i + 1] === "/") {
      const from = i;
      while (i < source.length && source[i] !== "\n") i++;
      comments.push([from, i, tokens.length]);
      continue;
    }
    if (c === "/" && source[i + 1] === "*") {
      const end = source.indexOf("*/", i + 2);
      const stop = end === -1 ? source.length : end + 2;
      for (let k = i; k < stop; k++) if (source[k] === "\n") line++;
      comments.push([i, stop, tokens.length]);
      i = stop;
      continue;
    }
    if (c === "'" || c === '"') {
      const start = line;
      let j = i + 1;
      let value = "";
      while (j < source.length && source[j] !== c) {
        if (source[j] === "\\") { value += source[j + 1]; j += 2; continue; }
        if (source[j] === "\n") line++;
        value += source[j++];
      }
      push("str", value, start);
      tokens[tokens.length - 1].raw = source.slice(i + 1, j);
      i = j + 1;
      continue;
    }
    if (c === "`" || (c === "}" && braceStack[braceStack.length - 1] === "tpl")) {
      if (c === "}") { braceStack.pop(); push("punc", ")", line); }
      const start = line;
      let j = i + 1;
      let value = "";
      while (j < source.length && source[j] !== "`" && !(source[j] === "$" && source[j + 1] === "{")) {
        if (source[j] === "\\") { value += source[j + 1]; j += 2; continue; }
        if (source[j] === "\n") line++;
        value += source[j++];
      }
      push("tpl", value, start);
      if (source[j] === "$") { braceStack.push("tpl"); push("punc", "(", line); i = j + 2; tokens[tokens.length - 1].tplOpen = true; }
      else i = j + 1;
      continue;
    }
    if (c === "/") {
      const p = prev();
      const regexAllowed = !p || (p.type === "punc" && REGEX_AFTER.has(p.value)) || (p.type === "id" && REGEX_AFTER.has(p.value));
      if (regexAllowed) {
        let j = i + 1;
        let inClass = false;
        while (j < source.length && source[j] !== "\n") {
          if (source[j] === "\\") { j += 2; continue; }
          if (source[j] === "[") inClass = true;
          else if (source[j] === "]") inClass = false;
          else if (source[j] === "/" && !inClass) break;
          j++;
        }
        j++;
        while (/[a-z]/i.test(source[j] || "")) j++;
        push("regex", source.slice(i, j), line);
        i = j;
        continue;
      }
    }
    if (/[A-Za-z_$]/.test(c)) {
      let j = i;
      while (j < source.length && /[\w$]/.test(source[j])) j++;
      push("id", source.slice(i, j), line);
      i = j;
      continue;
    }
    if (/[0-9]/.test(c)) {
      let j = i;
      while (j < source.length && /[\w.]/.test(source[j])) j++;
      push("num", source.slice(i, j), line);
      i = j;
      continue;
    }
    const multi = PUNCT.find((p) => source.startsWith(p, i));
    const value = multi || c;
    if (value === "{") braceStack.push("{");
    if (value === "}") braceStack.pop();
    push("punc", value, line);
    i += value.length;
  }
  return { tokens, comments };
}

const tokenize = (source) => scan(source).tokens;

// source with every comment blanked to spaces (newlines kept), so a match cannot start in a comment and lines keep their numbers.
function stripComments(source) {
  let out = "";
  let at = 0;
  for (const [from, to] of scan(source).comments) {
    out += source.slice(at, from) + source.slice(from, to).replace(/[^\n]/g, " ");
    at = to;
  }
  return out + source.slice(at);
}

const OPEN = { "(": ")", "[": "]", "{": "}" };

// Index of the token that closes the bracket opened at tokens[open].
function matchingClose(tokens, open) {
  const want = OPEN[tokens[open].value];
  let depth = 0;
  for (let k = open; k < tokens.length; k++) {
    const t = tokens[k];
    if (t.type !== "punc") continue;
    if (t.value in OPEN) depth++;
    else if (t.value === ")" || t.value === "]" || t.value === "}") {
      depth--;
      if (depth === 0) return t.value === want ? k : -1;
    }
  }
  return -1;
}

const TEST_WORDS = new Set(["test", "it"]);
const GROUP_WORDS = new Set(["describe", "suite"]);
const MODIFIERS = new Set(["only", "skip", "todo"]);
const OPTION_OFF = new Set(["skip", "todo"]);
const OPTION_ON = new Set(["false", "undefined"]);
const NAMES_OPTION_OFF = /\b(?:skip|todo)\b/;
const STATEMENT_START = new Set([";", "{", "}", "=>"]);

// The static text of the template that starts at tokens[at], each "${...}" as "${}"; { name, last } with last the index of its
// final piece. Throws when an interpolation never closes.
function templateTitle(tokens, at, file) {
  let name = tokens[at].value;
  while (tokens[at + 1]?.tplOpen) {
    const close = matchingClose(tokens, at + 1);
    if (close === -1 || tokens[close + 1]?.type !== "tpl") {
      throw new Error(`cannot read the backtick test title at ${file}:${tokens[at].line}, so its tests cannot be compared. Fix: write that title as a plain string, or fix functions/tools/js-tokens.js to read it.`);
    }
    name += "${}" + tokens[close + 1].value;
    at = close + 1;
  }
  return name;
}

const isPunc = (token, value) => token?.type === "punc" && token.value === value;

// Index of the first "," outside every bracket in tokens[from, to), or to.
function topComma(tokens, from, to) {
  let depth = 0;
  for (let k = from; k < to; k += 1) {
    const t = tokens[k];
    if (t.type !== "punc") continue;
    if (t.value in OPEN) depth += 1;
    else if (t.value === ")" || t.value === "]" || t.value === "}") depth -= 1;
    else if (t.value === "," && depth === 0) return k;
  }
  return to;
}

// Whether the arguments after the title, tokens[from, to), switch the test off. node:test judges a test only when skip
// and todo are absent, false or undefined: with { skip: 0 }, null or "" a failing body still ends the run green. So the
// options of an object literal leave the test on only when every property is "key: value" or a shorthand name, with skip
// and todo absent or exactly false or undefined. Anything else in it is off: a spread, a computed key, a getter or a
// method, __proto__, a key written with an escape, and skip or todo named anywhere else inside the object, a comment
// included (namingComments: the index of the token after each comment that names one). Options that are no object
// literal (a variable, a call) are not read and leave the test on: the repo passes a shared timeout that way, and a test
// left out of the titles could be deleted unseen.
function optionsOff(tokens, from, to, namingComments) {
  if (from >= to || !isPunc(tokens[from], "{")) return false;
  const end = matchingClose(tokens, from);
  if (end !== topComma(tokens, from, to) - 1) return true;
  if (namingComments.some((next) => next > from && next <= end)) return true;
  const named = (t) => ["id", "str", "tpl", "regex"].includes(t.type) && NAMES_OPTION_OFF.test(t.value);
  let depth = 0;
  let startsProperty = true;
  for (let k = from + 1; k < end; k += 1) {
    const t = tokens[k];
    if (startsProperty) {
      startsProperty = false;
      const isKey = t.type === "id" || t.type === "num" || (t.type === "str" && !t.raw.includes("\\"));
      const shorthand = t.type === "id" && (k + 1 === end || isPunc(tokens[k + 1], ","));
      if (!isKey || !(shorthand || isPunc(tokens[k + 1], ":")) || t.value === "__proto__") return true;
      if (!named(t)) continue;
      const value = tokens[k + 2];
      const valueEnds = k + 3 === end || isPunc(tokens[k + 3], ",");
      if (shorthand || !OPTION_OFF.has(t.value) || value.type !== "id" || !OPTION_ON.has(value.value) || !valueEnds) return true;
      k += 2;
    } else if (t.type === "punc" && t.value in OPEN) depth += 1;
    else if (t.type === "punc" && (t.value === ")" || t.value === "]" || t.value === "}")) depth -= 1;
    else if (isPunc(t, ",") && depth === 0) startsProperty = true;
    else if (named(t)) return true;
  }
  return false;
}

// Titles of the active tests of a JavaScript file, in source order, one per call: test("x") / it('x') / test(`x ${y}`), also
// t.test(...) when it starts a statement or a line (a regex's .test(...) is no test). A test disabled by .skip, .todo or its
// options (optionsOff), a describe/suite disabled the same way, and every call inside either are left out. A title is its text as
// written; a backtick title has each interpolation as "${}", so test(`D7 ${reason} ...`) in a loop is one identity.
function jsTestTitles(source, file) {
  const { tokens, comments } = scan(source);
  const namingComments = comments.filter(([from, to]) => NAMES_OPTION_OFF.test(source.slice(from, to))).map(([, , next]) => next);
  const titles = [];
  let offUntil = -1;
  for (let k = 0; k < tokens.length; k += 1) {
    const word = tokens[k];
    const isTest = word.type === "id" && TEST_WORDS.has(word.value);
    if (!isTest && !(word.type === "id" && GROUP_WORDS.has(word.value))) continue;
    if (isTest && tokens[k - 1]?.value === ".") {
      const receiver = k - 2;
      if (tokens[receiver]?.type !== "id") continue;
      const start = tokens[receiver - 1]?.value === "await" ? receiver - 1 : receiver;
      // A statement can end at a line break with no ";", so the first token of a line starts one here too.
      const startsLine = (at) => tokens[at].line > tokens[at - 1].line;
      if (start > 0 && !STATEMENT_START.has(tokens[start - 1].value) && !startsLine(start) && !startsLine(receiver)) continue;
    }
    let open = k + 1;
    const modifier = tokens[open]?.value === "." && MODIFIERS.has(tokens[open + 1]?.value) ? tokens[open + 1].value : null;
    if (modifier) open += 2;
    if (tokens[open]?.value !== "(") continue;
    const first = tokens[open + 1];
    if (isTest && first?.type !== "str" && first?.type !== "tpl") continue;
    let close = matchingClose(tokens, open);
    if (close === -1) close = tokens.length;
    const off = modifier === "skip" || modifier === "todo" || optionsOff(tokens, topComma(tokens, open + 1, close) + 1, close, namingComments);
    const inside = k < offUntil;
    if (off) offUntil = Math.max(offUntil, close);
    if (!isTest || off || inside) continue;
    titles.push(first.type === "str" ? first.raw : templateTitle(tokens, open + 1, file));
  }
  return titles;
}

module.exports = { tokenize, stripComments, matchingClose, jsTestTitles };
