// Shell parsing for agent-command-policy.js: splits a Bash command line into simple commands
// (heredocs, here-strings, substitutions, pipes) and unwraps wrapper programs to the program that really runs.
"use strict";

// builtin, xargs, and zsh's noglob, nocorrect and "-" also run the next word as the program.
const WRAPPER_PROGRAMS = new Set([
  "sudo", "env", "time", "nohup", "exec", "command", "nice", "caffeinate",
  "xcrun", "buildslot", "simpool", "simlock", "timeout", "gtimeout", "stdbuf", "arch",
  "builtin", "noglob", "nocorrect", "-", "xargs",
]);
// Value flags of each wrapper, so "timeout -s KILL 10 x" runs x, not KILL.
const WRAPPER_VALUE_FLAGS = {
  sudo: new Set(["-u", "-g", "-h", "-p", "-C", "-D", "-R", "-U", "-T", "--user", "--group", "--host", "--prompt", "--chdir"]),
  env: new Set(["-u", "--unset", "-C", "--chdir", "-P"]),
  timeout: new Set(["-s", "--signal", "-k", "--kill-after"]),
  gtimeout: new Set(["-s", "--signal", "-k", "--kill-after"]),
  nice: new Set(["-n", "--adjustment"]),
  caffeinate: new Set(["-t", "-w"]),
  xcrun: new Set(["--sdk", "-sdk", "--toolchain", "-toolchain"]),
  stdbuf: new Set(["-i", "-o", "-e", "--input", "--output", "--error"]),
  time: new Set(["-f", "-o", "--format", "--output"]),
  arch: new Set(["-arch", "-e", "-d"]),
  exec: new Set(["-a"]),
  xargs: new Set(["-E", "-I", "-J", "-L", "-n", "-P", "-R", "-S", "-s", "-d", "-a", "--arg-file", "--delimiter", "--max-args", "--max-procs", "--max-chars"]),
};

// Shell words that put a command after them: "then firebase deploy" runs firebase.
const COMMAND_KEYWORDS = new Set(["if", "then", "else", "elif", "while", "until", "do", "!", "coproc"]);
const SHELLS = new Set(["bash", "sh", "zsh", "dash", "ksh", "fish"]);
// Programs that run the text they read on stdin, so a heredoc or here-string given to them is commands.
const STDIN_RUNNERS = new Set([...SHELLS, "ssh", "hc", "source"]);
// Programs whose words decide a refusal or run more words; xargs appends words from stdin that the guard cannot see.
const XARGS_UNREAD = new Set([
  ...SHELLS, ...WRAPPER_PROGRAMS, "git", "firebase", "firebase-tools", "fastlane", "gcloud", "gsutil",
  "npx", "bunx", "npm", "yarn", "pnpm", "bun", "bundle", "eval", "source", ".", "alias", "trap", "ssh", "hc", "watch", "script",
]);
const PACKAGE_RUNNERS = new Set(["npx", "bunx", "npm", "yarn", "pnpm", "bun"]);
const FORWARDERS = new Set([...PACKAGE_RUNNERS, "bundle"]);
const RUNNER_VALUE_FLAGS = new Set(["-p", "--package", "--prefix", "-w", "--workspace", "--cwd", "-C", "--dir", "--filter", "-F"]);
const WATCH_VALUE_FLAGS = new Set(["-n", "--interval"]);
const SCRIPT_VALUE_FLAGS = new Set(["-t", "-T"]);
const HC_VALUE_FLAGS = new Set(["--on", "--name", "--cwd", "--env", "--label", "--parent", "--timeout"]);
const SSH_VALUE_FLAGS = new Set(["-B", "-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l", "-m", "-O", "-o", "-p", "-Q", "-R", "-S", "-W", "-w"]);
const SHELL_VALUE_FLAGS = new Set(["-o", "+o", "-O", "+O", "--rcfile", "--init-file"]);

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

// The index of the ")" that closes a "$(" whose body starts at "start", skipping quotes and heredoc bodies.
function closingParen(line, start) {
  let depth = 1;
  const pending = [];
  for (let k = start; k < line.length; k++) {
    const c = line[k];
    if (c === "\\") { k++; continue; }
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
    if (c === '"') {
      k++;
      while (k < line.length && line[k] !== '"') {
        if (line[k] === "\\") k++;
        else if (line[k] === "$" && line[k + 1] === "(") k = closingParen(line, k + 2);
        k++;
      }
      continue;
    }
    if (c === "(") depth++;
    if (c === ")" && --depth === 0) return k;
  }
  return line.length;
}

// Whether the "{" at i starts a brace expansion ("{a,b}", "x{1..3}"): it closes in the same word and holds "," or "..".
// Any other "{" at the start of a word opens a group, which zsh also reads with no blank after it ("{echo hi}").
function bracesExpand(line, i) {
  let depth = 0;
  for (let k = i; k < line.length; k++) {
    const c = line[k];
    if (c === "\\") { k++; continue; }
    if (c === "'" || c === '"') {
      const end = line.indexOf(c, k + 1);
      if (end === -1) return false;
      k = end;
    } else if (/[\s;|&<>()]/.test(c)) return false;
    else if (c === "{") depth++;
    else if (c === "}" && --depth === 0) return /,|\.\./.test(line.slice(i, k));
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
// Past budget.words words it stops, and the caller keeps the word as written.
function expandBraces(word, budget) {
  for (let i = 0; i < word.length; i++) {
    if (word[i] !== "{" || word[i - 1] === "$") continue;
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
      for (const expanded of expandBraces(word.slice(0, i) + choice + word.slice(end + 1), budget)) {
        if (--budget.words < 0) return [word];
        if (expanded) out.push(expanded);
      }
    }
    return out;
  }
  return [word];
}

// Splits a command line into simple commands. Quotes are honoured; subshell parens, pipes and
// list operators start a new simple command, and the body of each $( ) or backtick (also inside
// double quotes: "$(git push)" runs git push) is split as commands of its own. A heredoc body is
// text, except that its substitutions run when the delimiter is unquoted, and the whole body
// runs when a shell, ssh or hc on its line reads it; a here-string ("<<< word") to one of them
// runs too. runsOutput says the output of this text is run as a script (it is the body of a
// substitution that a shell, eval, ssh or hc runs), so every heredoc in it is commands.
// Each simple command is { tokens, pipedInto, subs }: "pipedInto" marks one that reads a pipe,
// "subs" maps a token to the bodies of the substitutions the shell expands in it.
function splitCommands(line, runsOutput = false) {
  const commands = [];
  let tokens = [];
  let subs = new Map();
  let current = "";
  let currentSubs = [];
  let hasToken = false;
  let braced = false;
  // "{" opened inside the current word (${x}, {a,b}, HEAD@{1}) and groups opened at a word start, so a "}" glued to a
  // word closes a group only when one is open ("{git push}" is a group in zsh).
  let wordBraces = 0;
  let groups = 0;
  let pipedInto = false;
  let hereStringNext = false;
  const heredocs = [];
  const hereStrings = [];
  let lineStart = 0;
  const flushToken = () => {
    if (hasToken) {
      if (hereStringNext) hereStrings.push({ word: current, subs: currentSubs });
      else {
        const budget = { words: 256 };
        const expanded = braced ? expandBraces(current, budget) : [current];
        for (const word of budget.words < 0 ? [current] : expanded) {
          tokens.push(word);
          if (currentSubs.length) subs.set(word, [...(subs.get(word) || []), ...currentSubs]);
        }
      }
      hereStringNext = false;
    }
    current = "";
    currentSubs = [];
    hasToken = false;
    braced = false;
    wordBraces = 0;
  };
  const flushCommand = (nextPiped) => {
    flushToken();
    if (tokens.length) commands.push({ tokens, pipedInto, subs });
    tokens = [];
    subs = new Map();
    pipedInto = nextPiped;
  };
  // A $( ) or backtick whose body is body: its commands run, and its text stays in the word it is part of.
  const substitute = (body, raw) => {
    commands.push(...splitCommands(body, runsOutput));
    currentSubs.push(body);
    current += raw;
    hasToken = true;
  };
  const backtickEnd = (from) => {
    let end = from;
    while (end < line.length && line[end] !== "`") end += line[end] === "\\" ? 2 : 1;
    return end;
  };
  // At the end of a line: whether a shell, ssh or hc on it reads stdin, so its heredocs and here-strings are commands.
  const lineRunsStdin = (owners) => runsOutput || owners.some((words) => words[0] === "." || words.some((word) => STDIN_RUNNERS.has(basename(word))));
  const runHereStrings = (toShell) => {
    for (const { word, subs: inWord } of hereStrings.splice(0)) {
      if (!toShell) continue;
      commands.push(...splitCommands(word));
      for (const body of inWord) commands.push(...splitCommands(body, true));
    }
  };
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === "\\" && i + 1 < line.length) {
      if (line[i + 1] === "\n") { i++; continue; }
      current += line[++i];
      hasToken = true;
      continue;
    }
    // $$ is the PID parameter, so a ' or " after it opens a plain quote, not $'...' or $"...".
    if (c === "$" && line[i + 1] === "$") {
      current += "$$";
      hasToken = true;
      i++;
      continue;
    }
    // $"..." (locale quoting) is a double-quoted word.
    if (c === "$" && line[i + 1] === '"') continue;
    if (c === "$" && line[i + 1] === "'") {
      const end = ansiCEnd(line, i + 2);
      current += ansiCUnescape(line.slice(i + 2, end));
      hasToken = true;
      i = end;
      continue;
    }
    if (c === "'") {
      const end = line.indexOf("'", i + 1);
      const stop = end === -1 ? line.length : end;
      current += line.slice(i + 1, stop);
      hasToken = true;
      i = stop;
      continue;
    }
    if (c === '"') {
      let j = i + 1;
      while (j < line.length && line[j] !== '"') {
        if (line[j] === "\\" && j + 1 < line.length) j++;
        else if (line[j] === "$" && line[j + 1] === "(") {
          const end = closingParen(line, j + 2);
          substitute(line.slice(j + 2, end), line.slice(j, end + 1));
          j = end + 1;
          continue;
        } else if (line[j] === "`") {
          const end = backtickEnd(j + 1);
          substitute(line.slice(j + 1, end), line.slice(j, end + 1));
          j = end + 1;
          continue;
        }
        current += line[j];
        j++;
      }
      hasToken = true;
      i = j;
      continue;
    }
    if (c === "<" && line[i + 1] === "<") {
      flushToken();
      if (line[i + 2] === "<") { hereStringNext = true; i += 2; continue; }
      const h = readHeredoc(line, i);
      heredocs.push(h);
      i = h.end - 1;
      continue;
    }
    if (c === "\n") {
      flushToken();
      const owners = [...commands.slice(lineStart).map((command) => command.tokens), tokens];
      flushCommand(false);
      const toShell = lineRunsStdin(owners);
      runHereStrings(toShell);
      const found = heredocs.length ? heredocBodies(line, i + 1, heredocs) : null;
      heredocs.length = 0;
      if (found) {
        for (const body of found.bodies) {
          // A body read as a script is judged as one; what the outer shell expands in it (unquoted delimiter) runs first.
          const expanded = body.quoted ? [] : substitutions(body.text);
          if (toShell) commands.push(...splitCommands(body.text));
          for (const text of expanded) commands.push(...splitCommands(text, toShell || runsOutput));
        }
        i = found.next - 1;
      }
      lineStart = commands.length;
      continue;
    }
    if (c === "$" && line[i + 1] === "(") {
      const end = closingParen(line, i + 2);
      substitute(line.slice(i + 2, end), line.slice(i, end + 1));
      i = end;
      continue;
    }
    if (c === "`") {
      const end = backtickEnd(i + 1);
      substitute(line.slice(i + 1, end), line.slice(i, end + 1));
      i = end;
      continue;
    }
    if (c === "{" && line[i - 1] !== "$" && bracesExpand(line, i)) {
      braced = true;
      wordBraces++;
      current += c;
      hasToken = true;
      continue;
    }
    // "{}" is a word (find -exec, xargs -I {}), not a group.
    if (c === "{" && line[i + 1] === "}" && !hasToken) {
      current += "{}";
      hasToken = true;
      i++;
      continue;
    }
    if (c === "}" && hasToken && !wordBraces && groups && /^[\s;&|)]?$/.test(line[i + 1] || "")) {
      groups--;
      flushCommand(false);
      continue;
    }
    if (c === "|" && line[i + 1] === "|") { flushCommand(false); i++; continue; }
    if (c === "&" && line[i + 1] === "&") { flushCommand(false); i++; continue; }
    if (c === "|") { flushCommand(true); continue; }
    if (c === ";" || c === "&" || c === "(" || c === ")" || c === "{" && !hasToken || c === "}" && !hasToken) {
      if (c === "{") groups++;
      if (c === "}" && groups) groups--;
      flushCommand(false);
      continue;
    }
    if (c === "{") wordBraces++;
    if (c === "}" && wordBraces) wordBraces--;
    if (c === " " || c === "\t") { flushToken(); continue; }
    current += c;
    hasToken = true;
  }
  flushToken();
  const owners = [...commands.slice(lineStart).map((command) => command.tokens), tokens];
  flushCommand(false);
  runHereStrings(lineRunsStdin(owners));
  return commands;
}

const basename = (p) => p.replace(/\/+$/, "").split("/").pop();

// Index of the first argument that is not a global option, skipping the value of each
// option in valueFlags ("--project x"); "--project=x" is one token.
function firstPositional(args, valueFlags) {
  let i = 0;
  while (i < args.length && args[i].startsWith("-") && args[i] !== "--") i += valueFlags.has(args[i]) ? 2 : 1;
  if (args[i] === "--") i++;
  return i;
}

const NOTHING = { program: "", args: [], inner: [] };

const script = (text) => ({ program: "", args: [], inner: [text] });

// A program name the shell expands ($g, "$@", $(...), a glob) can name any program; "$S/run.sh" still runs run.sh.
// A ")" or "}" after the last "/" means that "/" was inside a substitution: "$(echo /usr/bin/git)".
const literal = (word) => word === "[" || word === "[[" || /^(\d*|&)[<>]/.test(word) || !/[$`*?[{})]/.test(basename(word));
// The output of "$(cat <<'EOF' ... EOF)" given as a whole script is the heredoc, which evaluate reads as commands.
const CAT_HEREDOC = /^\$\(\s*cat\s+<</;

function skipShellOptions(rest, at) {
  while (at < rest.length && /^[-+]/.test(rest[at]) && rest[at] !== "--") at += SHELL_VALUE_FLAGS.has(rest[at]) ? 2 : 1;
  return rest[at] === "--" ? at + 1 : at;
}

// Drops env assignments, shell keywords and wrapper programs (sudo, env, caffeinate -i, buildslot, ...),
// so the program that really runs comes first. Returns { program, args, inner } where
// inner holds a script string passed to sh -c, env -S, eval, ssh or hc.
// assigns collects the VAR=value words in front of the program, env's included.
// unread collects the words whose effect the guard cannot read: a program word that is not literal, source or . of a
// file, xargs in front of a program that runs or is judged by its words, and an alias.
function unwrap(tokens, assigns = [], unread = []) {
  let rest = tokens.slice();
  for (;;) {
    while (rest.length && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(rest[0]) || COMMAND_KEYWORDS.has(rest[0]))) {
      const word = rest.shift();
      if (word.includes("=")) assigns.push(word);
    }
    if (!rest.length) return NOTHING;
    if (!literal(rest[0]) && !(rest.length === 1 && CAT_HEREDOC.test(rest[0]))) unread.push(rest[0]);
    // zsh runs "=git" as the git found on PATH.
    const name = basename(rest[0].replace(/^=(?=.)/, ""));
    if (WRAPPER_PROGRAMS.has(name)) {
      rest.shift();
      const values = WRAPPER_VALUE_FLAGS[name] || new Set();
      while (rest.length && rest[0].startsWith("-")) {
        const flag = rest.shift();
        if (flag === "--") break;
        if (name === "env" && /^(-S|--split-string)(=|$)|^-S./.test(flag)) {
          const inline = flag.replace(/^(-S|--split-string)=?/, "");
          return script([inline || rest.shift() || "", ...rest].join(" "));
        }
        if (name === "xcrun" && /^(-f|-find|--find)$/.test(flag)) return NOTHING;
        if (values.has(flag) && rest.length) rest.shift();
      }
      if ((name === "timeout" || name === "gtimeout") && rest.length && /^\d/.test(rest[0])) rest.shift();
      if (name === "xargs" && rest.length && (XARGS_UNREAD.has(basename(rest[0])) || /^git-/.test(basename(rest[0])))) unread.push("xargs " + rest[0]);
      continue;
    }
    if (SHELLS.has(name)) {
      const c = rest.findIndex((t, i) => i > 0 && /^-[a-z]*c[a-z]*$/.test(t));
      // The script is the first word after the options: "bash -c -- 'git push'" runs git push.
      const text = c === -1 ? undefined : rest[skipShellOptions(rest, c + 1)];
      if (text !== undefined) return script(text);
      const at = skipShellOptions(rest, 1);
      if (at < rest.length) { rest = rest.slice(at); continue; }
    }
    if (name === "eval") return script(rest.slice(1).join(" "));
    // An alias runs its value wherever its name is used later, eval included.
    if (name === "alias") {
      unread.push(rest.join(" "));
      return { program: "", args: [], inner: rest.slice(1).filter((w) => w.includes("=")).map((w) => w.slice(w.indexOf("=") + 1)) };
    }
    if (name === "trap") {
      const action = rest[rest[1] === "--" ? 2 : 1];
      return action && !action.startsWith("-") ? script(action) : NOTHING;
    }
    // watch joins its words into one sh -c script, like ssh.
    if (name === "watch") {
      const words = rest.slice(firstPositional(rest.slice(1), WATCH_VALUE_FLAGS) + 1);
      return words.length ? script(words.join(" ")) : NOTHING;
    }
    // script [-q] [-t n] file command...: the words after the log file run.
    if (name === "script") {
      const c = rest.findIndex((t, i) => i > 0 && /^-[a-zA-Z]*c$/.test(t));
      if (c !== -1) return rest[c + 1] ? script(rest[c + 1]) : NOTHING;
      const command = rest.slice(firstPositional(rest.slice(1), SCRIPT_VALUE_FLAGS) + 2);
      if (!command.length) return NOTHING;
      rest = command;
      continue;
    }
    // ssh joins the words after the host and hands them to the remote shell.
    if (name === "ssh") {
      const skipFlags = (at) => {
        while (at < rest.length && rest[at].startsWith("-")) at += SSH_VALUE_FLAGS.has(rest[at]) ? 2 : 1;
        return at;
      };
      // OpenSSH also reads options after the host: "ssh opti -t 'cmd'".
      const words = rest.slice(skipFlags(skipFlags(1) + 1));
      return words.length ? script(words.join(" ")) : NOTHING;
    }
    // hc exec|run [options] [--] <argv>: argv runs as given, here or on another machine.
    if (name === "hc" && (rest[1] === "exec" || rest[1] === "run")) {
      let at = 2;
      while (at < rest.length && rest[at].startsWith("-") && rest[at] !== "--") at += HC_VALUE_FLAGS.has(rest[at]) ? 2 : 1;
      if (rest[at] === "--") at++;
      const argv = rest.slice(at);
      if (!argv.length) return NOTHING;
      if (argv.length === 1 && /\s/.test(argv[0])) return script(argv[0]);
      rest = argv;
      continue;
    }
    if (name === "source" || name === ".") unread.push(rest.join(" "));
    // git runs "git-push" from its exec path the same as "git push".
    if (/^git-[a-z][a-z0-9-]*$/.test(name)) return { program: "git", args: [name.slice(4), ...rest.slice(1)], inner: [] };
    return { program: name, args: rest.slice(1), inner: [] };
  }
}

// The first unread word (see unwrap) on line or in a script it runs, and every word the line holds. A script nested
// deeper than evaluate reads counts as unread.
function unreadCommand(line) {
  const words = [line];
  let first = null;
  const visit = (text, depth, runsOutput) => {
    if (depth > 4) {
      first = first || "a script nested more than 4 deep";
      return;
    }
    for (const { tokens, subs } of splitCommands(text, runsOutput)) {
      words.push(...tokens);
      const unread = [];
      const { program, args, inner } = unwrap(tokens, [], unread);
      first = first || unread[0] || null;
      if (tokens.length === 1 && CAT_HEREDOC.test(tokens[0])) for (const body of subs.get(tokens[0]) || []) visit(body, depth + 1, true);
      // npx, yarn, pnpm exec and bundle exec run the next plain word as a program.
      const passed = FORWARDERS.has(program) ? args.filter((a, i) => !a.startsWith("-") && !RUNNER_VALUE_FLAGS.has(args[i - 1])) : [];
      const next = /^(exec|dlx|run|x)$/.test(passed[0] || "") ? passed[1] : passed[0];
      if (next && !literal(next)) first = first || next;
      const call = PACKAGE_RUNNERS.has(program) ? args.findIndex((a) => a === "-c" || a === "--call") : -1;
      for (const text of call === -1 ? inner : [...inner, args[call + 1] || ""]) visit(text, depth + 1, false);
    }
  };
  visit(line, 0, false);
  return { word: first, words };
}

module.exports = { splitCommands, unwrap, firstPositional, unreadCommand };
