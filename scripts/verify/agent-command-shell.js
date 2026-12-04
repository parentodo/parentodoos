// Shell parsing for agent-command-policy.js: splits a Bash command line into simple commands
// (heredocs, here-strings, substitutions, pipes) and unwraps wrapper programs to the program that really runs.
"use strict";

const {
  Unreadable, charge, unclosed, readingProse, readHeredoc, ansiCEnd, ansiCUnescape, heredocBodies, substitutions, closingParen, arithmeticClose, commentStarts, dquoteEnd, bracketEnd,
  bracesExpand, expandBraces,
} = require("./agent-command-lex");

// builtin, xargs, and zsh's noglob, nocorrect and "-" also run the next word as the program.
const WRAPPER_PROGRAMS = new Set([
  "sudo", "env", "time", "nohup", "exec", "command", "nice", "caffeinate",
  "xcrun", "buildslot", "simpool", "simlock", "timeout", "gtimeout", "stdbuf", "arch",
  "builtin", "noglob", "nocorrect", "-", "xargs", "taskpolicy", "sandbox-exec", "unbuffer",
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
  taskpolicy: new Set(["-c", "-d", "-g", "-t", "-l", "-p"]),
  "sandbox-exec": new Set(["-f", "-n", "-p", "-D"]),
  xargs: new Set(["-E", "-I", "-J", "-L", "-n", "-P", "-R", "-S", "-s", "-d", "-a", "--arg-file", "--delimiter", "--max-args", "--max-procs", "--max-chars"]),
};

// Shell words that put a command after them: "then firebase deploy" runs firebase.
const COMMAND_KEYWORDS = new Set(["if", "then", "else", "elif", "while", "until", "do", "!", "coproc"]);
const SHELLS = new Set(["bash", "sh", "zsh", "dash", "ksh", "fish"]);
// Programs that run the text they read on stdin, so a heredoc or here-string given to them is commands.
const STDIN_RUNNERS = new Set([...SHELLS, "ssh", "hc"]);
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

// Whether the text a heredoc or here-string feeds to words is run: a shell, ssh or hc among them, or source or . as the program.
const runsStdin = (words) => words.some((word) => STDIN_RUNNERS.has(programName(word))) || /^(source|\.)$/.test(unwrap(words).program);
// The length of the name an assignment word starts with ("X", "é", "a[b[1] + 2]"), or 0. bash reads nested brackets
// and blanks into a subscript.
function assignedName(word) {
  const name = /^[\p{L}_][\p{L}\p{N}_]*/u.exec(word);
  if (!name) return 0;
  let k = name[0].length;
  if (word[k] !== "[") return k;
  for (let depth = 0; k < word.length; k++) {
    if (word[k] === "[") depth++;
    else if (word[k] === "]" && --depth === 0) return k + 1;
  }
  return 0;
}
// "X=1", "X+=1", "a[1]=x", "X+=(a)": an assignment in front of the program. zsh takes a non-ASCII letter in a name ("é=1").
const isAssignment = (word) => assignedName(word) > 0 && /^\+?=/.test(word.slice(assignedName(word)));
// "F=(", "F[2]+=(": a zsh or bash array assignment, whose words are values, not a command.
const isArrayStart = (word) => assignedName(word) > 0 && /^\+?=$/.test(word.slice(assignedName(word)));
// "a[1 + 1": a subscript still open, which in front of the program takes the blanks after it.
const openSubscript = (word) => /^[\p{L}_][\p{L}\p{N}_]*\[/u.test(word) && !assignedName(word);
// "2>&1", ">|x", "&>>x", "<&0": a redirect. Its target is the next word, and neither is a word of the command.
const REDIRECT_OP = /^(&>>?[|!]?|>>?&[|!]?|[<>]&|>>?[|!]?|<>?)/;
// Splits a command line into simple commands. Quotes are honoured; subshell parens, pipes and
// list operators start a new simple command, and the body of each $( ) or backtick (also inside
// double quotes: "$(git push)" runs git push) is split as commands of its own. A heredoc body is
// text, except that its substitutions run when the delimiter is unquoted, and the whole body
// runs when a shell, ssh or hc on its line reads it; a here-string ("<<< word") to one of them
// runs too. runsOutput says the output of this text is run as a script (it is the body of a
// substitution that a shell, eval, ssh or hc runs), so every heredoc in it is commands.
// Each simple command is { tokens, pipedInto, subs, redirects, speculative }: "redirects" holds each redirect as its
// operator and target in one word (">>log"), "pipedInto" marks one that reads a pipe, "subs"
// maps a token to the bodies of the substitutions the shell expands in it, and "speculative" marks a command from a
// heredoc that only an hc or ssh in another plain command on its line may read (its unread words do not count, since
// that body is most often prose).
function splitCommands(line, runsOutput = false) {
  charge(line.length);
  const commands = [];
  let tokens = [];
  let subs = new Map();
  let current = "";
  let currentSubs = [];
  let hasToken = false;
  // The current word has a quote or an escape, so digits in it name no file descriptor ("1">x is the argument 1).
  let quoted = false;
  let braced = false;
  // "{" opened inside the current word (${x}, {a,b}, HEAD@{1}) and groups opened at a word start, so a "}" glued to a
  // word closes a group only when one is open ("{git push}" is a group in zsh).
  let wordBraces = 0;
  let groups = 0;
  let pipedInto = false;
  let hereStringNext = false;
  let redirectNext = "";
  let redirects = [];
  let inArray = false;
  // A "#" in the open array made the lines after it be read again as commands, which covers the comment reading.
  let arrayCommentRead = false;
  let flagParen = false;
  // Open "${" (zsh counts the braces nested in it), inside which a "#" is text, not a comment.
  let paramDepth = 0;
  // The last "$" read as plain text, so an escaped "\${" opens no "${". zsh reads "$${" as one, bash as the PID and "{".
  let dollarAt = -1;
  // The end of a "(( ... ))" arithmetic command, where zsh reads "#x" as a character code.
  let arithmeticEnd = -1;
  // A "<(" or ">(" on this line: the command inside it can read a heredoc of the line.
  let processSubstitution = false;
  // Every word of the command so far is an assignment ("a=1 b[2]=3"), so an open subscript next takes the blanks.
  let onlyAssignments = true;
  const heredocs = [];
  const hereStrings = [];
  let lineStart = 0;
  const flushToken = () => {
    if (hasToken) {
      if (hereStringNext) hereStrings.push({ word: current, subs: currentSubs });
      else if (redirectNext) redirects.push(redirectNext + current);
      else {
        const budget = { words: 256 };
        const expanded = braced ? expandBraces(current, budget) : [current];
        if (budget.words < 0) throw new Unreadable("a brace expansion that makes more than 256 words (" + current.slice(0, 80) + ")");
        for (const word of expanded) {
          tokens.push(word);
          onlyAssignments &&= isAssignment(word);
          if (currentSubs.length) subs.set(word, [...(subs.get(word) || []), ...currentSubs]);
        }
      }
      hereStringNext = false;
      redirectNext = "";
    }
    current = "";
    currentSubs = [];
    hasToken = false;
    quoted = false;
    braced = false;
    inArray = false;
    flagParen = false;
    wordBraces = 0;
  };
  const flushCommand = (nextPiped) => {
    flushToken();
    if (tokens.length || redirects.length) commands.push({ tokens, pipedInto, subs, redirects });
    tokens = [];
    onlyAssignments = true;
    subs = new Map();
    redirects = [];
    redirectNext = "";
    pipedInto = nextPiped;
  };
  // A $( ) or backtick whose body is body: its commands run, and its text stays in the word it is part of.
  // An arithmetic "$(( ))" body is not commands; only the substitutions in it run. zsh reads a body that holds a
  // bracket, quote or backslash as commands when it cannot read it as arithmetic, so such a body is read both ways.
  const substitute = (body, raw) => {
    const arithmetic = raw.startsWith("$((") && arithmeticClose(raw, 2) === raw.length - 1;
    const texts = !arithmetic ? [body] : /[[\]'"\\]/.test(body) ? [body, ...substitutions(body)] : substitutions(body);
    for (const text of texts) commands.push(...splitCommands(text, runsOutput));
    currentSubs.push(body);
    current += raw;
    hasToken = true;
  };
  const backtickEnd = (from) => {
    let end = from;
    while (end < line.length && line[end] !== "`") end += line[end] === "\\" ? 2 : 1;
    return end;
  };
  // At the end of a line: whether a command on it reads stdin, so its heredocs and here-strings are commands.
  const lineRunsStdin = (owners) => runsOutput || owners.some(runsStdin);
  // Whether the command that owns a heredoc, or one it pipes into, reads it.
  const ownerRuns = (owner) => {
    const at = commands.findIndex((command) => command.tokens === owner);
    return runsOutput || runsStdin(owner) || (at !== -1 && commands.slice(at + 1).some((command) => command.pipedInto && runsStdin(command.tokens)));
  };
  const runHereStrings = (toShell) => {
    for (const { word, subs: inWord } of hereStrings.splice(0)) {
      if (!toShell) continue;
      commands.push(...splitCommands(word));
      for (const body of inWord) commands.push(...splitCommands(body, true));
    }
  };
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === "{" && (paramDepth || dollarAt === i - 1)) paramDepth++;
    else if (c === "}" && paramDepth) paramDepth--;
    // A "#" that starts a top-level word starts a comment up to the newline; its quotes and "<<" are text. Where the
    // shell may not read a comment ("${", "(( ))", an array), the "#" is text and the lines after it are read as well.
    if (c === "#" && (!hasToken || inArray && /[\s(]/.test(line[i - 1]))) {
      const nl = line.indexOf("\n", i);
      if (!paramDepth && !inArray && i > arithmeticEnd && commentStarts(line, i, 0)) {
        i = (nl === -1 ? line.length : nl) - 1;
        continue;
      }
      // Text with no quote, escape, substitution, paren or brace leaves both readings in the same state at the newline.
      // A re-read is a whole pass, so it is charged twice: a line of such "#"s spends the budget in a few passes.
      if (nl !== -1 && /['"`\\$(){}<>]/.test(line.slice(i, nl))) {
        charge(line.length - nl);
        commands.push(...splitCommands(line.slice(nl + 1), runsOutput));
        if (inArray && !paramDepth) arrayCommentRead = true;
      }
    }
    if (c === "\\" && i + 1 < line.length) {
      if (line[i + 1] === "\n") { i++; continue; }
      current += line[++i];
      hasToken = true;
      quoted = true;
      continue;
    }
    // $$ is the PID parameter, so a ' or " after it opens a plain quote, not $'...' or $"...".
    if (c === "$" && line[i + 1] === "$") {
      current += "$$";
      hasToken = true;
      dollarAt = ++i;
      continue;
    }
    // $"..." (locale quoting) is a double-quoted word.
    if (c === "$" && line[i + 1] === '"') continue;
    if (c === "$" && line[i + 1] === "'") {
      const end = ansiCEnd(line, i + 2);
      current += ansiCUnescape(line.slice(i + 2, end));
      hasToken = true;
      quoted = true;
      i = end;
      continue;
    }
    if (c === "'") {
      const end = line.indexOf("'", i + 1);
      const stop = end === -1 ? line.length : end;
      current += line.slice(i + 1, stop);
      hasToken = true;
      quoted = true;
      i = stop;
      continue;
    }
    if (c === '"') {
      i = dquoteEnd(line, i + 1, (text, body) => (body === undefined ? (current += text) : substitute(body, text)));
      if (i >= line.length) unclosed("a double quote");
      hasToken = true;
      quoted = true;
      continue;
    }
    if (c === "(" && hasToken && !inArray && isArrayStart(current)) {
      inArray = true;
      arrayCommentRead = false;
      current += c;
      continue;
    }
    if (inArray) {
      // zsh flags: "${(f)x}".
      if (c === "(" && line.slice(i - 2, i) === "${") { flagParen = true; current += c; continue; }
      if (c === ")" && flagParen) { flagParen = false; current += c; continue; }
      if (c === ")") { inArray = false; current += c; continue; }
      if (c === " " || c === "\t" || (c === "\n" && !heredocs.length)) { current += " "; continue; }
      if (/[;|&<>(\n]/.test(c)) inArray = false;
    }
    // "2>x", "0<<<x": the digits glued to a redirect name a file descriptor.
    if ((c === "<" || c === ">") && !quoted && /^\d+$/.test(current)) {
      current = "";
      hasToken = false;
    }
    if (c === "<" && line[i + 1] === "<") {
      flushToken();
      if (line[i + 2] === "<") { hereStringNext = true; i += 2; continue; }
      const h = readHeredoc(line, i);
      heredocs.push({ ...h, owner: tokens });
      i = h.end - 1;
      continue;
    }
    // "<(", ">(" and, at a word start, zsh "=(" are process substitutions: a word of the command whose body runs. The
    // command may run what the body prints ("ssh mac < <(cat <<EOF"), so every heredoc in the body is commands.
    if ((c === "<" || c === ">" || c === "=" && !hasToken) && line[i + 1] === "(") {
      const end = closingParen(line, i + 2);
      commands.push(...splitCommands(line.slice(i + 2, end), true));
      currentSubs.push(line.slice(i + 2, end));
      current += line.slice(i, end + 1);
      hasToken = true;
      processSubstitution = true;
      i = end;
      continue;
    }
    // A "&" after ">" or "<" is part of the redirect, not the background operator.
    if (c === "<" || c === ">" || c === "&" && line[i + 1] === ">") {
      flushToken();
      redirectNext = REDIRECT_OP.exec(line.slice(i, i + 4))[0];
      i += redirectNext.length - 1;
      continue;
    }
    if (c === "\n") {
      flushToken();
      const owners = [...commands.slice(lineStart).map((command) => command.tokens), tokens];
      flushCommand(false);
      const toShell = lineRunsStdin(owners);
      runHereStrings(toShell);
      const found = heredocs.length ? heredocBodies(line, i + 1, heredocs) : null;
      const shellOnLine = owners.some((words) => words.some((word) => SHELLS.has(programName(word))) || /^(source|\.)$/.test(unwrap(words).program));
      // A heredoc on a group or subshell ("{ ssh mac; } <<EOF", owner []) or on a line with a process substitution
      // can reach the ssh or hc on its line.
      const owned = heredocs.map(({ owner }) => shellOnLine || processSubstitution || !owner.length || ownerRuns(owner));
      heredocs.length = 0;
      processSubstitution = false;
      if (found) {
        for (const [n, body] of found.bodies.entries()) {
          // A body read as a script is judged as one; what the outer shell expands in it (unquoted delimiter) runs first.
          const expanded = body.quoted ? [] : substitutions(body.text);
          if (toShell) {
            const read = () => splitCommands(body.text);
            commands.push(...(owned[n] ? read() : readingProse(read).map((command) => ({ ...command, speculative: true }))));
          }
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
    if (c === "$" && line[i + 1] === "[") {
      const end = bracketEnd(line, i + 2);
      for (const text of substitutions(line.slice(i + 2, end))) commands.push(...splitCommands(text, runsOutput));
      current += line.slice(i, end + 1);
      hasToken = true;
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
    // A here-string word may start with "{", "}" or "(", which the shell reads as text, not as a group or subshell. zsh
    // reads "(...)" there as one word, which a shell that reads the here-string runs, so its body is read as commands.
    if (hereStringNext && !hasToken && (c === "{" || c === "}" || c === "(")) {
      if (c === "(") commands.push(...splitCommands(line.slice(i + 1, closingParen(line, i + 1)), runsOutput));
      current += c;
      hasToken = true;
      continue;
    }
    if (c === "(" && !hasToken && line[i + 1] === "(") arithmeticEnd = Math.max(arithmeticEnd, closingParen(line, i + 1));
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
    if ((c === " " || c === "\t") && hasToken && onlyAssignments && openSubscript(current)) {
      charge(current.length);
      current += c;
      continue;
    }
    if (c === " " || c === "\t") { flushToken(); continue; }
    if (c === "$") dollarAt = i;
    current += c;
    hasToken = true;
  }
  // An array that does not close makes the rest of the text its words; bash may read the opener as text (in "${<a=(}").
  if (inArray && !arrayCommentRead) unclosed("an array (");
  flushToken();
  const owners = [...commands.slice(lineStart).map((command) => command.tokens), tokens];
  flushCommand(false);
  runHereStrings(lineRunsStdin(owners));
  return commands;
}

// The name a word runs as: its last path part, lower-cased because the macOS disk finds GIT as git.
const programName = (p) => p.replace(/\/+$/, "").split("/").pop().toLowerCase();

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
const literal = (word) => word === "[" || word === "[[" || /^(\d*|&)[<>]/.test(word) || !/[$`*?[{})]/.test(programName(word));
// The output of "$(cat <<'EOF' ... EOF)" given as a whole script is the heredoc, which evaluate reads as commands.
const CAT_HEREDOC = /^\$\(\s*cat\s+<</;

// A short group takes one word per o or O, in order (-euo pipefail, -coo pipefail keyword), unless that word starts with - or +.
function readShellOptions(words, at) {
  let keyword = false;
  while (at < words.length && /^[-+]/.test(words[at]) && words[at] !== "--") {
    const group = /^[-+][A-Za-z]+$/.test(words[at]) ? words[at] : "";
    const letters = SHELL_VALUE_FLAGS.has(words[at]) ? [words[at][1]] : group.match(/[oO]/g) || [];
    const on = group[0] === "-";
    if (on && group.includes("k")) keyword = true;
    at++;
    for (const letter of letters) {
      if (at >= words.length || /^[-+]/.test(words[at])) break;
      if (on && letter === "o" && words[at] === "keyword") keyword = true;
      at++;
    }
  }
  return { at: words[at] === "--" ? at + 1 : at, keyword };
}

// Drops env assignments, shell keywords and wrapper programs (sudo, env, caffeinate -i, buildslot, ...),
// so the program that really runs comes first. Returns { program, args, inner } where
// inner holds a script string passed to sh -c, env -S, eval, ssh or hc.
// assigns collects the VAR=value words in front of the program, env's included.
// unread collects the words whose effect the guard cannot read: a program word that is not literal, source or . of a
// file, xargs in front of a program that runs or is judged by its words, and an alias.
function unwrap(tokens, assigns = [], unread = []) {
  const keyword = [];
  const unwrapped = unwrapWords(tokens, assigns, unread, keyword);
  // bash expands PS4, $( ) included, before each command it traces.
  const prompts = assigns.filter((word) => /^(PS[0-4]|PROMPT_COMMAND)\+?=/.test(word)).map((word) => word.slice(word.indexOf("=") + 1));
  return { ...unwrapped, inner: [...unwrapped.inner, ...prompts], keyword: keyword.length > 0 };
}

function unwrapWords(tokens, assigns, unread, keyword) {
  let rest = tokens.slice();
  for (;;) {
    // A shift copies a long array, so each one is charged; the words in front of the program are skipped in one slice.
    charge(rest.length);
    let k = 0;
    while (k < rest.length && (isAssignment(rest[k]) || COMMAND_KEYWORDS.has(rest[k]))) {
      if (rest[k].includes("=")) assigns.push(rest[k]);
      k++;
    }
    if (k) rest = rest.slice(k);
    // zsh "repeat 3 cmd" runs cmd.
    if (rest[0] === "repeat" && rest.length > 2) {
      rest = rest.slice(2);
      continue;
    }
    if (!rest.length) return NOTHING;
    if (!literal(rest[0]) && !(rest.length === 1 && CAT_HEREDOC.test(rest[0]))) unread.push(rest[0]);
    // zsh runs "=git" as the git found on PATH.
    const name = programName(rest[0].replace(/^=(?=.)/, ""));
    if (WRAPPER_PROGRAMS.has(name)) {
      rest.shift();
      const values = WRAPPER_VALUE_FLAGS[name] || new Set();
      while (rest.length && rest[0].startsWith("-")) {
        charge(rest.length);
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
      // env takes any word with "=" as an assignment ("X.Y=1"), not only a shell name.
      let e = 0;
      while (name === "env" && e < rest.length && rest[e].includes("=")) assigns.push(rest[e++]);
      if (e) rest = rest.slice(e);
      if (name === "xargs" && rest.length && (XARGS_UNREAD.has(programName(rest[0])) || /^git-/.test(programName(rest[0])))) unread.push("xargs " + rest[0]);
      continue;
    }
    if (SHELLS.has(name) || name === "set") {
      const options = readShellOptions(rest, 1);
      if (options.keyword) keyword.push(rest[0]);
      if (name === "set") return { program: name, args: rest.slice(1), inner: [] };
      const c = rest.findIndex((t, i) => i > 0 && /^-[A-Za-z]*c[A-Za-z]*$/.test(t));
      const text = c === -1 ? undefined : rest[readShellOptions(rest, c).at];
      if (text !== undefined) return script(text);
      if (options.at < rest.length) { rest = rest.slice(options.at); continue; }
    }
    if (name === "shopt") {
      let i = 1;
      while (i < rest.length && rest[i].startsWith("-") && rest[i] !== "--") i++;
      const flags = rest.slice(1, i).join("");
      if (flags.includes("o") && !flags.includes("u") && rest.slice(i).includes("keyword")) keyword.push(rest[0]);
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

// The first unread word (see unwrap) on line or in a script it runs, every word the line holds, and the words of each
// command. A script nested deeper than evaluate reads counts as unread, and its words are still read.
function unreadCommand(line) {
  const words = [line];
  const commands = [];
  let first = null;
  const visit = (text, depth, runsOutput) => {
    if (depth > 4) first = first || "a script nested more than 4 deep";
    for (const { tokens, subs, redirects, speculative } of splitCommands(text, runsOutput)) {
      words.push(...tokens, ...redirects);
      commands.push(tokens);
      const unread = [];
      const { program, args, inner } = unwrap(tokens, [], unread);
      if (!speculative) first = first || unread[0] || null;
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
  return { word: first, words, commands };
}

module.exports = { splitCommands, unwrap, firstPositional, unreadCommand };
