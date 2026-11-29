// Character-level readers for agent-command-shell.js: heredocs, ANSI-C quotes, substitution bodies, brace
// expansion and parameter defaults, and the work budget that bounds them.
"use strict";

// Characters the parser may scan for one command line. Each substitution body is split again, so nested "$(" cost
// exponential time; past the budget the line is refused, because a hook that times out lets the command run.
class ParseBudget extends Error {}
// A word whose expansion the guard cannot read (a brace past its word budget, a substitution inside braces) refuses
// its line whatever the line names.
class Unreadable extends Error {
  constructor(message, fix = "") {
    super(message);
    this.fix = fix;
  }
}
let workLeft = Infinity;
// Off while the parser reads prose that a shell may never run (see readingProse).
let closesRequired = true;
function charge(n) {
  workLeft -= n;
  if (workLeft < 0) throw new ParseBudget("the parse budget is spent");
}
function withWorkBudget(size, read) {
  const saved = workLeft;
  workLeft = 1e5 + 50 * size;
  try {
    return read();
  } finally {
    workLeft = saved;
  }
}

// A quote or expansion that does not close makes the rest of the text one word, which the shell may end sooner, so it
// is unreadable. A heredoc that only an hc or ssh elsewhere on the line may read is most often prose, which reads on.
function unclosed(what) {
  if (closesRequired) throw new Unreadable(what + " that does not close");
}
function readingProse(read) {
  const saved = closesRequired;
  closesRequired = false;
  try {
    return read();
  } finally {
    closesRequired = saved;
  }
}

// "<<EOF", "<<-'EOF'" at i (line[i] and line[i + 1] are "<"): the delimiter, whether it was quoted, and the index after it.
function readHeredoc(line, i) {
  let k = i + 2;
  const strip = line[k] === "-";
  if (strip) k++;
  while (line[k] === " " || line[k] === "\t") k++;
  let delim = "";
  let quoted = false;
  while (k < line.length && !/[\s;|&<>()]/.test(line[k])) {
    const q = line[k];
    if (q === "'" || q === '"') {
      quoted = true;
      const end = line.indexOf(q, k + 1);
      const stop = end === -1 ? line.length : end;
      delim += line.slice(k + 1, stop);
      k = stop + 1;
    } else {
      if (q === "\\") quoted = true;
      else delim += q;
      k++;
    }
  }
  return { delim, strip, quoted, end: k };
}

// $'...' (ANSI-C quoting) whose body starts at "from": the index of the closing quote, which a backslash escapes.
function ansiCEnd(line, from) {
  let k = from;
  while (k < line.length && line[k] !== "'") k += line[k] === "\\" ? 2 : 1;
  return Math.min(k, line.length);
}

// The word bash makes of a $'...' body, so bash -c $'firebase deploy' is judged as firebase deploy.
const ANSI_C_ESCAPES = { n: "\n", t: "\t", r: "\r", a: "\x07", b: "\b", e: "\x1b", E: "\x1b", f: "\f", v: "\v", "\\": "\\", "'": "'", '"': '"', "?": "?" };
function ansiCUnescape(body) {
  return body.replace(/\\(x[0-9A-Fa-f]{1,2}|u[0-9A-Fa-f]{1,4}|U[0-9A-Fa-f]{1,8}|[0-7]{1,3}|c.|.)/gs, (all, esc) => {
    if (esc in ANSI_C_ESCAPES) return ANSI_C_ESCAPES[esc];
    const code = /^[xuU][0-9A-Fa-f]/.test(esc) ? parseInt(esc.slice(1), 16) : /^[0-7]/.test(esc) ? parseInt(esc, 8) & 0xff : NaN;
    if (code <= 0x10ffff) return String.fromCodePoint(code);
    if (esc.length === 2 && esc[0] === "c") return String.fromCharCode(esc.charCodeAt(1) & 0x1f);
    return all;
  });
}

// The bodies of the pending heredocs, which start at "from", and the index after the last terminator line.
// Null when a terminator line is missing (then "<<" was not a heredoc, as in $((1 << 2)), and the lines are commands).
function heredocBodies(line, from, pending) {
  let p = from;
  const bodies = [];
  for (const { delim, strip, quoted } of pending) {
    if (!delim) return null;
    const lines = [];
    for (;;) {
      if (p >= line.length) return null;
      const nl = line.indexOf("\n", p);
      const stop = nl === -1 ? line.length : nl;
      const text = line.slice(p, stop);
      charge(text.length + 1);
      p = stop + 1;
      if ((strip ? text.replace(/^\t+/, "") : text) === delim) break;
      lines.push(text);
    }
    bodies.push({ text: lines.join("\n"), quoted });
  }
  return { bodies, next: Math.min(p, line.length) };
}

// The bodies of the $( ) and backtick substitutions in text that the shell expands (a heredoc body with an unquoted delimiter).
function substitutions(text) {
  charge(text.length);
  const out = [];
  for (let k = 0; k < text.length; k++) {
    if (text[k] === "\\") { k++; continue; }
    if (text[k] === "$" && text[k + 1] === "(") {
      const end = closingParen(text, k + 2);
      out.push(text.slice(k + 2, end));
      k = end;
    } else if (text[k] === "`") {
      let end = k + 1;
      while (end < text.length && text[end] !== "`") end += text[end] === "\\" ? 2 : 1;
      out.push(text.slice(k + 1, end));
      k = end;
    }
  }
  return out;
}

// Whether a "#" at k starts a comment the shell is sure to read: it starts the text (from) or follows a blank or an
// operator. Glued to a word, a "(" or a redirect, it is text or a zsh glob flag.
const commentStarts = (line, k, from) => k === from || /[ \t\n;&|]/.test(line[k - 1]);
const noop = () => {};

// The "\" escape, "$(", backtick or "${" at k: visit gets its text, and the body of a substitution as a second argument.
// Returns the index of its last character, or -1 when none starts at k.
function expansion(line, k, quoted, visit) {
  if (line[k] === "\\") {
    visit(line[k + 1] === "\n" ? "" : line[k + 1] || "");
    return k + 1;
  }
  // $$ is the PID parameter, so a "{" or "(" after it is text: "$${" is the PID and "{". In double quotes bash finds
  // the end of the quote as if the second "$" opened an expansion.
  if (line[k] === "$" && line[k + 1] === "$") {
    if (quoted && (line[k + 2] === "(" || line[k + 2] === "{")) {
      throw new Unreadable(
        "a $$" + line[k + 2] + " in double quotes, which zsh and bash end at different quotes",
        "Put text that holds $$( or $${ in single quotes, or give a commit message as a heredoc (git commit -F - <<'EOF').",
      );
    }
    visit("$$");
    return k + 1;
  }
  if (line[k] === "$" && line[k + 1] === "(") {
    const end = closingParen(line, k + 2);
    visit(line.slice(k, end + 1), line.slice(k + 2, end));
    return end;
  }
  if (line[k] === "`") {
    let end = k + 1;
    while (end < line.length && line[end] !== "`") end += line[end] === "\\" ? 2 : 1;
    visit(line.slice(k, end + 1), line.slice(k + 1, end));
    return end;
  }
  if (line[k] === "$" && line[k + 1] === "{") {
    visit("${");
    const end = paramEnd(line, k + 2, quoted, visit);
    visit("}");
    return end;
  }
  return -1;
}

// The index of the '"' that ends a double quote whose text starts at from. Inside it a "${...}" may hold quotes of its
// own in bash and zsh ("${x:-" # "}"), so a '"' there opens a nested quote instead of ending this one.
function dquoteEnd(line, from, visit = noop) {
  for (let k = from; k < line.length; k++) {
    charge(1);
    if (line[k] === '"') return k;
    const end = expansion(line, k, true, visit);
    if (end === -1) visit(line[k]);
    else {
      if (end >= line.length && line[k] !== "\\") unclosed("a " + line.slice(k, k + 2) + " in double quotes");
      k = end;
    }
  }
  return line.length;
}

// The index of the "}" that closes a "${" whose text starts at from. In double quotes bash and zsh close it at the first
// plain "}". Outside them zsh counts the braces nested in it and bash does not, so a nested pair is unreadable.
function paramEnd(line, from, quoted, visit = noop) {
  let depth = 1;
  for (let k = from; k < line.length; k++) {
    charge(1);
    const c = line[k];
    if (c === '"') {
      k = dquoteEnd(line, k + 1, visit);
      continue;
    }
    if (c === "'") {
      const end = line.indexOf("'", k + 1);
      const stop = end === -1 ? line.length : end;
      if (!quoted) {
        visit(line.slice(k + 1, stop));
        k = stop;
        continue;
      }
      // In double quotes zsh reads a "'" in "${...}" as text and bash as a quote.
      if (end !== -1 && /[}"]/.test(line.slice(k + 1, end))) throw new Unreadable("a ' in a \"${...}\", which zsh and bash end at different braces");
    }
    const end = expansion(line, k, quoted, visit);
    if (end !== -1) {
      k = end;
      continue;
    }
    if (c === "}") {
      if (depth === 1) return k;
      throw new Unreadable("a { in a ${...} outside double quotes, which zsh and bash end at different braces");
    }
    if (c === "{" && !quoted) depth++;
    visit(c);
  }
  return line.length;
}

// The index of the "]" that closes a zsh "$[" arithmetic whose text starts at from. zsh finds it without reading quotes,
// so a quoted "]" is unreadable.
function bracketEnd(line, from) {
  let depth = 1;
  for (let k = from; k < line.length; k++) {
    charge(1);
    const end = expansion(line, k, false, noop);
    if (end !== -1) k = end;
    else if ((line[k] === "'" || line[k] === '"') && line.indexOf(line[k], k + 1) !== -1) {
      const close = line.indexOf(line[k], k + 1);
      if (/[[\]]/.test(line.slice(k + 1, close))) throw new Unreadable("a bracket in quotes in a $[ ], which zsh counts");
      k = close;
    } else if (line[k] === "[") depth++;
    else if (line[k] === "]" && --depth === 0) return k;
  }
  unclosed("a $[");
  return line.length;
}

// The index of the ")" that closes a "$(" whose body starts at "start", skipping quotes, heredoc bodies, comments and
// the "${", "$[", "$(( ))" and "(( ))" in it, inside which a "#" is not a comment.
function closingParen(line, start) {
  const end = line[start] === "(" ? arithmeticClose(line, start) : -1;
  if (end !== -1) return end;
  const seen = { subshellHash: false };
  const asText = parenEnd(line, start, false, false, seen);
  // zsh reads a "#" right after a subshell "(" as a comment, and bash finds the end of the "$(" reading it as text.
  if (seen.subshellHash && parenEnd(line, start, false, true) !== asText) {
    throw new Unreadable("a # after a subshell ( in a $( ), which zsh and bash read differently");
  }
  return asText;
}

// The index of the last ")" of a "$((" whose second "(" is at start, or -1 when it is not arithmetic: zsh and bash read
// it as arithmetic only when that "(" closes right before the last ")", so "$((a);(b))" runs two subshells. zsh finds
// that ")" counting the parens in quotes too, so "$((echo ')'; x; echo '('))" runs x. When the quote-aware and the
// paren-count readings disagree the body is commands, and it must end where the arithmetic reading ends.
function arithmeticClose(line, start) {
  const inner = parenEnd(line, start + 1, true);
  const aware = line[inner + 1] === ")" ? inner + 1 : -1;
  const counted = countedParenEnd(line, start + 1);
  const blind = line[counted + 1] === ")" ? counted + 1 : -1;
  if (aware === blind) return aware;
  const asCommands = parenEnd(line, start, false);
  if ([aware, blind].some((end) => end !== -1 && end !== asCommands)) {
    throw new Unreadable("a $(( whose end zsh finds by counting parens in quotes too");
  }
  return -1;
}

// The index of the ")" that closes a "(" whose text starts at from, counting every paren, quoted or escaped.
function countedParenEnd(line, from) {
  let depth = 1;
  for (let k = from; k < line.length; k++) {
    charge(1);
    if (line[k] === "(") depth++;
    else if (line[k] === ")" && --depth === 0) return k;
  }
  return line.length;
}

// Whether the word at "at" starts a command: only blanks stand between it and the text start or an operator.
function commandPosition(line, at, from) {
  let j = at - 1;
  while (j >= from && (line[j] === " " || line[j] === "\t")) j--;
  return j < from || /[;&|(\n]/.test(line[j]);
}

function parenEnd(line, start, arithmetic, subshellComments = false, seen = {}) {
  let depth = 1;
  const pending = [];
  for (let k = start; k < line.length; k++) {
    charge(1);
    const c = line[k];
    if (c === "\\") { k++; continue; }
    // After "echo (" or "/tm(" a "#" is a zsh glob flag in both readings.
    const subshellHash = c === "#" && !arithmetic && line[k - 1] === "(" && commandPosition(line, k - 1, start);
    if (subshellHash) seen.subshellHash = true;
    if (c === "#" && !arithmetic && (commentStarts(line, k, start) || subshellHash && subshellComments)) {
      const nl = line.indexOf("\n", k);
      k = (nl === -1 ? line.length : nl) - 1;
      continue;
    }
    if (c === "\n" && pending.length) {
      const found = heredocBodies(line, k + 1, pending);
      pending.length = 0;
      if (found) k = found.next - 1;
      continue;
    }
    if (c === "<" && line[k + 1] === "<") {
      if (line[k + 2] === "<") { k += 2; continue; }
      const h = readHeredoc(line, k);
      pending.push(h);
      k = h.end - 1;
      continue;
    }
    // $$ is the PID parameter, so a ' after it opens a plain single quote, not $'...'.
    if (c === "$" && line[k + 1] === "$") { k++; continue; }
    if (c === "$" && line[k + 1] === "'") { k = ansiCEnd(line, k + 2); continue; }
    if (c === "'") { const end = line.indexOf("'", k + 1); k = end === -1 ? line.length : end; continue; }
    if (c === '"') { k = dquoteEnd(line, k + 1); continue; }
    if (c === "$" && line[k + 1] === "[") { k = bracketEnd(line, k + 2); continue; }
    if (c === "$" && (line[k + 1] === "(" || line[k + 1] === "{")) { k = expansion(line, k, false, noop); continue; }
    if (c === "(" && line[k + 1] === "(" && !arithmetic && commentStarts(line, k, start)) { k = closingParen(line, k + 1); continue; }
    if (seen.ends && depth === 1 && /[;&|\n]/.test(c)) seen.ends.push(k);
    if (c === "(") depth++;
    if (c === ")" && --depth === 0) return k;
  }
  return line.length;
}

// Whether the "{" at i starts a brace expansion ("{a,b}", "x{1..3}"): it closes in the same word and holds "," or "..".
// Any other "{" at the start of a word opens a group, which zsh also reads with no blank after it ("{echo hi}").
function bracesExpand(line, i) {
  let depth = 0;
  let substituted = false;
  for (let k = i; k < line.length; k++) {
    charge(1);
    const c = line[k];
    if (c === "\\") { k++; continue; }
    if (c === "$" && line[k + 1] === "(") {
      k = closingParen(line, k + 2);
      substituted = true;
    } else if (c === "`") {
      k++;
      while (k < line.length && line[k] !== "`") k += line[k] === "\\" ? 2 : 1;
      substituted = true;
    } else if (c === "'" || c === '"') {
      const end = line.indexOf(c, k + 1);
      if (end === -1) return false;
      k = end;
    } else if (/[\s;|&<>()]/.test(c)) return false;
    else if (c === "{") depth++;
    else if (c === "}" && --depth === 0) {
      const expands = /,|\.\./.test(line.slice(i, k));
      if (expands && substituted) throw new Unreadable("a brace expansion that holds a substitution (" + line.slice(i, k + 1).slice(0, 80) + ")");
      return expands;
    }
  }
  return false;
}

function braceSequence(from, to) {
  const numbers = /^-?\d+$/.test(from) && /^-?\d+$/.test(to);
  if (!numbers && !(/^[A-Za-z]$/.test(from) && /^[A-Za-z]$/.test(to))) return null;
  const [a, b] = numbers ? [Number(from), Number(to)] : [from.charCodeAt(0), to.charCodeAt(0)];
  if (Math.abs(b - a) > 256) return null;
  const out = [];
  for (let n = a; a <= b ? n <= b : n >= b; n += a <= b ? 1 : -1) out.push(numbers ? String(n) : String.fromCharCode(n));
  return out;
}

// The words bash makes of a word with unquoted braces: "pu{sh,}" is "push" "pu", "x{a..c}" is "xa" "xb" "xc".
// Past budget.words words it stops and returns the word as written, which the caller refuses.
function expandBraces(word, budget) {
  charge(word.length);
  for (let i = 0; i < word.length; i++) {
    if (word[i] !== "{" || word[i - 1] === "$") continue;
    charge(word.length - i);
    const cuts = [];
    let depth = 0;
    let end = -1;
    for (let k = i; k < word.length && end === -1; k++) {
      if (word[k] === "{") depth++;
      else if (word[k] === "}" && --depth === 0) end = k;
      else if (word[k] === "," && depth === 1) cuts.push(k);
    }
    if (end === -1) break;
    const range = /^(-?\d+|[A-Za-z])\.\.(-?\d+|[A-Za-z])$/.exec(word.slice(i + 1, end));
    const choices = cuts.length
      ? [...cuts, end].map((k, n) => word.slice(n ? cuts[n - 1] + 1 : i + 1, k))
      : range && braceSequence(range[1], range[2]);
    if (!choices) continue;
    const out = [];
    for (const choice of choices) {
      const expanded = expandBraces(word.slice(0, i) + choice + word.slice(end + 1), budget);
      if (budget.words < 0) return [word];
      out.push(...expanded.filter(Boolean));
    }
    return out;
  }
  budget.words--;
  return [word];
}

// "${x:-push}" is "push" when x is unset, so the line is judged with each default in place as well. The name may carry
// zsh flags ("${(q)x", "${=x"), a subscript ("${a[1]") or be a special parameter ("${@").
const PARAM_DEFAULT = /\$\{(?:\([^()]*\))?[=~^]*(?:[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?|\d+|[@*#?$!-])?(?:::=|:?[-=+])([^{}]*)\}/g;
// zsh "${x/#/push}" (a pattern substitution) is "push" when x is empty.
const PATTERN_SUB = /\$\{(?:\([^()]*\))?[=~^]*(?:[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?|\d+|[@*])\/\/?[#%]?[^/{}]*\/([^{}]*)\}/g;
function withDefaults(line) {
  for (let before = ""; before !== line;) {
    charge(line.length);
    before = line;
    line = line.replace(PARAM_DEFAULT, (all, word) => word).replace(PATTERN_SUB, (all, word) => word);
  }
  return line;
}

module.exports = {
  ParseBudget, Unreadable, charge, withWorkBudget, unclosed, readingProse, readHeredoc, ansiCEnd, ansiCUnescape, heredocBodies, substitutions, closingParen, arithmeticClose, parenEnd,
  commentStarts, dquoteEnd, bracketEnd, bracesExpand, expandBraces, withDefaults,
};
