"use strict";
// A small CommonJS tokenizer for the repo's static checks. It knows comments, strings,
// template literals (their \${} code is tokenized too) and regex literals, which is
// enough to find requires, declarations and identifier uses without a parser dependency.

const PUNCT = ["?.", "=>", "...", "===", "!==", "==", "!=", "&&", "||", "??", "<=", ">="];
const REGEX_AFTER = new Set(["(", ",", "=", ":", "[", "!", "&", "|", "?", "{", "}", ";", "&&", "||", "??", "=>", "return", "typeof", "case", "!==", "===", "==", "!="]);

// Tokens and the source ranges of the comments the scan skipped.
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
      comments.push([from, i]);
      continue;
    }
    if (c === "/" && source[i + 1] === "*") {
      const end = source.indexOf("*/", i + 2);
      const stop = end === -1 ? source.length : end + 2;
      for (let k = i; k < stop; k++) if (source[k] === "\n") line++;
      comments.push([i, stop]);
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
const TEST_MODIFIERS = new Set(["only", "skip", "todo"]);
let cached = { text: null, titles: null };

// Titles of test(`...`) / it(`...`) calls (test.skip and the like too), keyed by the line of the opening paren. A title is
// its static text with each "${...}" as "${}", so test(`D7 ${reason} ...`) in a loop is one identity, counted once per occurrence.
function backtickTitles(text) {
  const tokens = tokenize(text);
  const titles = new Map();
  for (let k = 2; k < tokens.length; k += 1) {
    const open = tokens[k - 1];
    if (tokens[k].type !== "tpl" || open.value !== "(" || open.tplOpen) continue;
    const callee = tokens[k - 2];
    const isTest = callee.type === "id" && (TEST_WORDS.has(callee.value)
      || (TEST_MODIFIERS.has(callee.value) && tokens[k - 3]?.value === "." && TEST_WORDS.has(tokens[k - 4]?.value)));
    if (!isTest) continue;
    let name = tokens[k].value;
    let at = k;
    while (tokens[at + 1]?.tplOpen) {
      let depth = 0;
      let close = at + 1;
      for (; close < tokens.length; close += 1) {
        if (tokens[close].type !== "punc") continue;
        if (tokens[close].value === "(") depth += 1;
        else if (tokens[close].value === ")" && (depth -= 1) === 0) break;
      }
      name += "${}" + (tokens[close + 1]?.value ?? "");
      at = close + 1;
    }
    titles.set(open.line, name);
  }
  return titles;
}

// The title of the backtick test call whose "test"/"it" starts at or after index (a regex match start). Throws when the tokenizer found no such title, so a title the scan cannot read is never skipped.
function backtickTitleAt(text, index, file) {
  if (cached.text !== text) cached = { text, titles: backtickTitles(text) };
  const line = text.slice(0, text.indexOf("(", index)).split("\n").length;
  const title = cached.titles.get(line);
  if (title === undefined) throw new Error(`cannot read the backtick test title at ${file}:${line}, so its tests cannot be compared. Fix: write that title as a plain string, or fix functions/tools/js-tokens.js to read it.`);
  return title;
}

module.exports = { tokenize, stripComments, matchingClose, backtickTitles, backtickTitleAt };
