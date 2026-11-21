#!/usr/bin/env node
// Decides whether a Bash command an agent wants to run is allowed in this repo.
// Used by .claude/hooks/bash-guard.sh (PreToolUse Bash). Pure logic in evaluate();
// the CLI reads the hook payload on stdin and exits 2 with the reason on a refusal.
"use strict";

const READ_ONLY_XCODEBUILD = new Set([
  "-version", "-list", "-showsdks", "-showBuildSettings", "-showdestinations",
  "-showTestPlans", "-help", "-usage", "-checkFirstLaunchStatus", "-runFirstLaunch",
  "-resolvePackageDependencies", "-license", "-find", "-showComponent",
]);
const XCODEBUILD_ACTIONS = new Set([
  "build", "test", "build-for-testing", "test-without-building", "archive",
  "analyze", "clean", "installsrc", "install", "docbuild",
]);
const WRAPPER_PROGRAMS = new Set([
  "sudo", "env", "time", "nohup", "exec", "command", "nice", "caffeinate",
  "xcrun", "buildslot", "simpool", "simlock", "timeout", "gtimeout", "stdbuf", "arch",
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
};
// Shell words that put a command after them: "then firebase deploy" runs firebase.
const COMMAND_KEYWORDS = new Set(["if", "then", "else", "elif", "while", "until", "do", "!", "coproc"]);
const SHELLS = new Set(["bash", "sh", "zsh", "dash", "ksh", "fish"]);
// Programs that run the text they read on stdin, so a heredoc or here-string given to them is commands.
const STDIN_RUNNERS = new Set([...SHELLS, "ssh", "hc"]);
// git subcommands that run no hooks, so "--no-verify" there is only a value ("git log --grep --no-verify").
// Any other word, a user alias such as "git ci" included, still refuses it.
const READ_ONLY_GIT = new Set([
  "log", "show", "diff", "grep", "status", "blame", "annotate", "shortlog", "rev-list", "reflog", "describe", "ls-files",
  "ls-tree", "ls-remote", "cat-file", "rev-parse", "show-ref", "for-each-ref", "name-rev", "range-diff", "whatchanged", "help", "var",
]);
const WATCH_VALUE_FLAGS = new Set(["-n", "--interval"]);
const SCRIPT_VALUE_FLAGS = new Set(["-t", "-T"]);
const HC_VALUE_FLAGS = new Set(["--on", "--name", "--cwd", "--env", "--label", "--parent", "--timeout"]);
const SSH_VALUE_FLAGS = new Set(["-B", "-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l", "-m", "-O", "-o", "-p", "-Q", "-R", "-S", "-W", "-w"]);
const NODE_VALUE_FLAGS = new Set([
  "-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--env-file", "--input-type", "--title",
  "--test-name-pattern", "--test-skip-pattern", "--test-reporter", "--test-reporter-destination", "--test-concurrency",
  "--test-timeout", "--test-shard", "--watch-path",
]);
const PACKAGE_MANAGER_VALUE_FLAGS = new Set(["--prefix", "-w", "--workspace", "--cwd", "-C", "--dir", "--filter", "-F"]);
const FASTLANE_PLATFORMS = new Set(["ios", "android", "mac"]);
const SHELL_VALUE_FLAGS = new Set(["-o", "+o", "-O", "+O", "--rcfile", "--init-file"]);
const FIREBASE_VALUE_FLAGS = new Set(["-P", "--project", "--account", "--token", "-c", "--config"]);
const GIT_VALUE_FLAGS = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env"]);
const COMMIT_VALUE_FLAGS = new Set(["-m", "-F", "-C", "-c", "-t", "--message", "--file", "--reuse-message", "--reedit-message", "--author", "--date", "--fixup", "--squash", "--trailer", "--cleanup"]);
const GIT_CONFIG_VALUE_FLAGS = new Set(["-f", "--file", "--blob", "--type", "--default", "--comment", "--value"]);
const HOOKS_PATH_KEY = /^core\.hookspath$/i;
// Environment that overrides git config for one command, core.hooksPath included.
const GIT_CONFIG_ENV = /^GIT_CONFIG_(COUNT|PARAMETERS|KEY_\d+|VALUE_\d+)=/;
const NPX_VALUE_FLAGS = new Set(["-p", "--package"]);
const PACKAGE_RUNNER_VALUE_FLAGS = new Set([...NPX_VALUE_FLAGS, ...PACKAGE_MANAGER_VALUE_FLAGS]);
const GSUTIL_VALUE_FLAGS = new Set(["-o", "-h", "-u"]);
const LIVE_DATA_WORD = /\b(delete|import|restore|remove|rm)\b/;
const DATA_SCRIPT = /(^|\/)(migrate|backfill|delete)-[A-Za-z0-9-]+\.js$/;

const RAW_XCODEBUILD_FIX =
  "Fix: run named tests with scripts/build/xcodebuild-test.sh (check, build, test), " +
  "a one-off build with scripts/build/xcodebuild-isolated.sh, or the full gate with scripts/local-build.sh, " +
  "each under ~/.local/bin/buildslot.";

function refusal(id, what, fix) {
  return { allowed: false, id, message: id + ": " + what + ". " + fix };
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
  let pipedInto = false;
  let hereStringNext = false;
  const heredocs = [];
  const hereStrings = [];
  let lineStart = 0;
  const flushToken = () => {
    if (hasToken) {
      if (hereStringNext) hereStrings.push({ word: current, subs: currentSubs });
      else {
        tokens.push(current);
        if (currentSubs.length) subs.set(current, [...(subs.get(current) || []), ...currentSubs]);
      }
      hereStringNext = false;
    }
    current = "";
    currentSubs = [];
    hasToken = false;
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
  const lineRunsStdin = (owners) => runsOutput || owners.some((words) => words.some((word) => STDIN_RUNNERS.has(basename(word))));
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
    if (c === "|" && line[i + 1] === "|") { flushCommand(false); i++; continue; }
    if (c === "&" && line[i + 1] === "&") { flushCommand(false); i++; continue; }
    if (c === "|") { flushCommand(true); continue; }
    if (c === ";" || c === "&" || c === "(" || c === ")" || c === "{" && !hasToken || c === "}" && !hasToken) {
      flushCommand(false);
      continue;
    }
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

// Drops env assignments, shell keywords and wrapper programs (sudo, env, caffeinate -i, buildslot, ...),
// so the program that really runs comes first. Returns { program, args, inner } where
// inner holds a script string passed to sh -c, env -S, eval, ssh or hc.
// assigns collects the VAR=value words in front of the program, env's included.
function unwrap(tokens, assigns = []) {
  let rest = tokens.slice();
  for (;;) {
    while (rest.length && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(rest[0]) || COMMAND_KEYWORDS.has(rest[0]))) {
      const word = rest.shift();
      if (word.includes("=")) assigns.push(word);
    }
    if (!rest.length) return NOTHING;
    const name = basename(rest[0]);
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
      continue;
    }
    if (SHELLS.has(name)) {
      const c = rest.findIndex((t, i) => i > 0 && /^-[a-z]*c[a-z]*$/.test(t));
      if (c !== -1 && rest[c + 1] !== undefined) return { program: "", args: [], inner: [rest[c + 1]] };
      let at = 1;
      while (at < rest.length && /^[-+]/.test(rest[at]) && rest[at] !== "--") at += SHELL_VALUE_FLAGS.has(rest[at]) ? 2 : 1;
      if (rest[at] === "--") at++;
      if (at < rest.length) { rest = rest.slice(at); continue; }
    }
    if (name === "eval") return script(rest.slice(1).join(" "));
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
    return { program: name, args: rest.slice(1), inner: [] };
  }
}

function checkXcodebuild(args) {
  const hasAction = args.some((a) => XCODEBUILD_ACTIONS.has(a) || a.startsWith("-only-testing") || a === "-exportArchive");
  const readOnly = args.some((a) => READ_ONLY_XCODEBUILD.has(a));
  if (readOnly && !hasAction) return null;
  return refusal(
    "RAW-XCODEBUILD",
    "raw xcodebuild skips the GoogleService-Info.plist copy, DerivedData isolation and the scheme checks, and five sessions crashed on launch this way",
    RAW_XCODEBUILD_FIX,
  );
}

const HUMAN_FIX = (command) =>
  "Fix: do not run it. Tell the owner: 'Please run this yourself in your own terminal: " + command + "'.";

function checkFirebase(args, command, pipedInto) {
  const sub = args.includes("deploy") ? "deploy" : args[firstPositional(args, FIREBASE_VALUE_FLAGS)] || "";
  const joined = args.join(" ");
  if (pipedInto && /deploy|delete|remove/.test(sub)) {
    return refusal("DEPLOY-PROMPT-ANSWERED", "this pipes an answer into a firebase prompt, which is the owner's decision", HUMAN_FIX(command));
  }
  if (/(^|:)(delete|remove|disable|import|clear)(:|$)/.test(sub) || /delete|remove/.test(sub)) {
    return refusal("DEPLOY-HUMAN-ONLY", "'firebase " + sub + "' deletes or overwrites live data", HUMAN_FIX(command));
  }
  if (sub !== "deploy") return null;
  if (args.includes("--force") || args.includes("-f")) {
    return refusal("DEPLOY-HUMAN-ONLY", "'firebase deploy --force' deletes Firestore indexes, fields or functions that the files no longer list", HUMAN_FIX(command));
  }
  const onlyAt = args.findIndex((a) => a === "--only" || a.startsWith("--only="));
  if (onlyAt === -1) {
    return refusal("DEPLOY-HUMAN-ONLY", "'firebase deploy' without --only deploys every target, the parentodo-prod database rules and hosting included", HUMAN_FIX(command));
  }
  const only = args[onlyAt].includes("=") ? args[onlyAt].split("=")[1] : args[onlyAt + 1] || "";
  const targets = only.split(",").map((t) => t.trim()).filter(Boolean);
  const prod = targets.filter((t) => !/^functions(:|$)/.test(t) && t !== "firestore:parentodo-dev");
  if (prod.length || /parentodo-prod/.test(joined)) {
    return refusal("DEPLOY-HUMAN-ONLY", "'firebase deploy --only " + only + "' reaches production (" + (prod.join(", ") || "parentodo-prod") + ")", HUMAN_FIX(command));
  }
  return refusal(
    "DEPLOY-USE-WRAPPER",
    "a dev backend deploy must come from a tree that passed the release gate, and raw firebase deploy does not check that",
    "Fix: run scripts/release/tf-deploy.sh --backend-only (it checks the release gate first). Add --dry-run to see the plan without deploying.",
  );
}

function checkFastlane(args, command) {
  const words = args.filter((a) => !a.startsWith("-") && !a.includes(":"));
  const named = (FASTLANE_PLATFORMS.has(words[0]) ? words[1] : words[0]) || "";
  // "fastlane run <action>" and "fastlane <action>" run a built-in action the same way a lane does.
  const lane = named === "run" ? words[words.indexOf("run") + 1] || "" : named;
  // "fastlane pilot list", "fastlane deliver download_metadata" only read.
  if (/^(pilot|deliver)$/.test(lane) && /^(list|builds|find|export|init|download_[a-z_]+)$/.test(words[words.indexOf(lane) + 1] || "")) return null;
  if (lane === "release" || /^prod/.test(lane) || args.includes("release") || /^(deliver|appstore|upload_to_app_store)$/.test(lane)) {
    return refusal("DEPLOY-HUMAN-ONLY", "'fastlane " + lane + "' publishes the production app", HUMAN_FIX(command));
  }
  if (/^(pilot|testflight|upload_to_testflight)$/.test(lane)) {
    return refusal(
      "DEPLOY-USE-WRAPPER",
      "'fastlane " + lane + "' uploads to TestFlight without checking the release gate",
      "Fix: run scripts/release/tf-deploy.sh --app-only (it checks the release gate first). Add --dry-run to see the plan without uploading.",
    );
  }
  if (lane === "dev") {
    return refusal(
      "DEPLOY-USE-WRAPPER",
      "'fastlane dev' uploads to TestFlight without checking the release gate",
      "Fix: run scripts/release/tf-deploy.sh --app-only (it checks the release gate first). Add --dry-run to see the plan without uploading.",
    );
  }
  return null;
}

const HOOK_SKIP_FIX =
  "Fix: run scripts/verify/run-checks.sh --staged (or --all) to see the failing check, apply its Fix line, " +
  "then run the same git command again without the skip. Never skip the hooks.";
const hookSkip = (what) =>
  refusal("GIT-HOOK-SKIP", what + " skips the git hooks, which are the only checks between a lane and dev/build", HOOK_SKIP_FIX);
// git accepts any unambiguous prefix of a long option; "--no-ve" would also match --no-verbose.
const isNoVerify = (arg) => arg.length >= "--no-ver".length && "--no-verify".startsWith(arg);

// git config writes to core.hooksPath: "git config core.hooksPath x", --unset, --add, set/unset, remove-section core.
function writesHooksPath(args) {
  const words = [];
  const flags = [];
  for (let i = 0; i < args.length; i++) {
    if (!args[i].startsWith("-")) words.push(args[i]);
    else {
      flags.push(args[i]);
      if (GIT_CONFIG_VALUE_FLAGS.has(args[i])) i++;
    }
  }
  const [verb, key] = /^(set|unset|get|list|rename-section|remove-section|edit)$/.test(words[0] || "") ? words : ["", ...words];
  if (/section$/.test(verb) || flags.some((f) => /^--(remove|rename)-section$/.test(f))) return /^core$/i.test(key || words[0] || "");
  if (!HOOKS_PATH_KEY.test(key || "")) return false;
  if (verb === "set" || verb === "unset") return true;
  if (verb) return false;
  return words.length > 1 || flags.some((f) => /^--(unset|unset-all|add|replace-all)$/.test(f));
}

// The refusal for a git command that skips the hooks, or null.
function skipsHooks(args, at) {
  for (let i = 0; i < at; i++) {
    const value = args[i] === "-c" || args[i] === "--config-env" ? args[i + 1] || "" : args[i].replace(/^--config-env=/, "");
    if (HOOKS_PATH_KEY.test(value.split("=")[0]) && (args[i] === "-c" || args[i].startsWith("--config-env"))) {
      return hookSkip("'git " + args[i].split("=")[0] + " " + value + "'");
    }
  }
  const sub = args[at];
  const rest = args.slice(at + 1);
  const end = rest.indexOf("--") === -1 ? rest.length : rest.indexOf("--");
  for (let i = 0; i < end; i++) {
    const arg = rest[i];
    if (sub === "commit" && COMMIT_VALUE_FLAGS.has(arg)) { i++; continue; }
    if (isNoVerify(arg) && !READ_ONLY_GIT.has(sub)) return hookSkip("'git " + sub + " " + arg + "'");
    if (sub === "commit" && /^-[A-Za-z]+$/.test(arg)) {
      for (const flag of arg.slice(1)) {
        if (flag === "n") return hookSkip("'git commit -n' (the short form of --no-verify)");
        if (COMMIT_VALUE_FLAGS.has("-" + flag)) break;
      }
    }
  }
  if (sub === "config" && writesHooksPath(rest)) {
    return refusal(
      "GIT-HOOK-SKIP",
      "changing core.hooksPath turns off the git hooks, which are the only checks between a lane and dev/build",
      "Fix: leave core.hooksPath alone; run scripts/install-git-hooks.sh to set it back. If a check fails, apply its Fix line instead.",
    );
  }
  return null;
}

function checkGit(args, command) {
  const at = firstPositional(args, GIT_VALUE_FLAGS);
  if (args[at] === "push") {
    const refspecs = args.slice(at + 1).filter((a) => !a.startsWith("-")).slice(1);
    const hits = refspecs.filter((spec) => {
      const dst = spec.includes(":") ? spec.split(":").pop() : spec.replace(/^\+/, "");
      return /^(refs\/heads\/)?(main|prod\/build)$/.test(dst);
    });
    if (hits.length) return refusal("DEPLOY-HUMAN-ONLY", "'git push' to " + hits.join(", ") + " ships to production", HUMAN_FIX(command));
  }
  return skipsHooks(args, at);
}

function checkGcloud(program, args, command) {
  if (program === "gsutil") {
    const sub = args[firstPositional(args, GSUTIL_VALUE_FLAGS)] || "";
    return /^(rm|rb|mv)$/.test(sub) ? refusal("DEPLOY-HUMAN-ONLY", "'gsutil " + sub + "' deletes stored files", HUMAN_FIX(command)) : null;
  }
  // Command words and flag names only, so a quoted log filter such as "textPayload:delete" is not read as a command.
  const words = args.map((a) => a.split("=")[0]).filter((a) => /^-*[a-z][a-z-]*$/.test(a));
  if (program !== "gcloud") return null;
  if (words.some((w) => LIVE_DATA_WORD.test(w)) || (words.includes("firestore") && words.includes("export"))) {
    return refusal("DEPLOY-HUMAN-ONLY", "this gcloud command deletes, imports or exports live data", HUMAN_FIX(command));
  }
  return null;
}

function checkScript(name, args, command) {
  if (DATA_SCRIPT.test(name) && !/\.test\.js$/.test(name)) {
    const emulator = args.some((a) => a.startsWith("--emulator"));
    if (args.includes("--apply") && !emulator) {
      return refusal("DEPLOY-HUMAN-ONLY", name + " --apply writes or deletes live Firestore data (a data migration)", HUMAN_FIX(command));
    }
    return null;
  }
  if (name === "local-build.sh") {
    const at = args.indexOf("--deploy");
    const target = at === -1 ? (args.find((a) => a.startsWith("--deploy=")) || "").split("=")[1] : args[at + 1];
    if (target === "prod") return refusal("DEPLOY-HUMAN-ONLY", "'local-build.sh --deploy prod' publishes the production app", HUMAN_FIX(command));
    if (target) {
      return refusal(
        "DEPLOY-USE-WRAPPER",
        "'local-build.sh --deploy " + target + "' uploads without the release gate",
        "Fix: run scripts/release/tf-deploy.sh --app-only (it checks the release gate first).",
      );
    }
  }
  return null;
}

// npx, bunx, npm exec, yarn dlx, pnpm dlx|exec: run the package's binary, firebase-tools@latest as firebase-tools.
function runPackage(args, pipedInto, depth, subs) {
  const call = args.findIndex((a) => a === "-c" || a === "--call");
  if (call !== -1) {
    const verdict = evaluate(args[call + 1] || "", depth + 1);
    return verdict.allowed ? null : verdict;
  }
  const rest = args.slice(firstPositional(args, PACKAGE_RUNNER_VALUE_FLAGS));
  if (rest.length) rest[0] = rest[0].replace(/(.)@[^/]*$/, "$1");
  return evaluateTokens(rest, pipedInto, depth, subs);
}

// The substitution bodies whose output the shell runs as commands: those in a script word handed to a shell -c,
// eval, ssh, hc, watch or script ("ssh mac \"$(cat <<'EOF' ... EOF)\""), and those in the command word itself.
function outputRuns(tokens, subs, program, args, inner) {
  const bodies = [];
  for (const [word, inWord] of subs) {
    if (inner.some((text) => text.includes(word))) bodies.push(...inWord);
  }
  const commandWord = inner.length || !program ? null : tokens[tokens.length - args.length - 1];
  if (commandWord !== null && subs.has(commandWord)) bodies.push(...subs.get(commandWord));
  return bodies;
}

function evaluateTokens(tokens, pipedInto, depth, subs = new Map()) {
  const assigns = [];
  const { program, args, inner } = unwrap(tokens, assigns);
  const configEnv = [...assigns, ...(program === "export" ? args : [])].find((word) => GIT_CONFIG_ENV.test(word));
  if (configEnv) {
    return hookSkip("'" + configEnv.split("=")[0] + "' (it overrides git config, core.hooksPath included)");
  }
  for (const script of inner) {
    const verdict = evaluate(script, depth + 1);
    if (!verdict.allowed) return verdict;
  }
  for (const body of outputRuns(tokens, subs, program, args, inner)) {
    const verdict = evaluate(body, depth + 1, true);
    if (!verdict.allowed) return verdict;
  }
  const command = tokens.join(" ");
  switch (program) {
    case "":
      return null;
    case "xcodebuild":
      return checkXcodebuild(args);
    case "firebase":
    case "firebase-tools":
      return checkFirebase(args, command, pipedInto);
    case "fastlane":
      return checkFastlane(args, command);
    case "altool":
      return args.some((a) => /^--upload-(app|package)$/.test(a))
        ? refusal(
          "DEPLOY-USE-WRAPPER",
          "'altool --upload-app' uploads a build to App Store Connect without checking the release gate",
          "Fix: run scripts/release/tf-deploy.sh --app-only (it checks the release gate first). Add --dry-run to see the plan without uploading.",
        )
        : null;
    case "bundle":
      return args[0] === "exec" ? evaluateTokens(args.slice(1), pipedInto, depth, subs) : null;
    case "npx":
    case "bunx":
      return runPackage(args, pipedInto, depth, subs);
    case "npm":
    case "bun": {
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return args[at] === "exec" || args[at] === "x" ? runPackage(args.slice(at + 1), pipedInto, depth, subs) : null;
    }
    case "yarn":
    case "pnpm": {
      // Both run a package binary for "yarn firebase", "pnpm dlx firebase-tools", exec and run.
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return runPackage(args.slice(/^(dlx|exec|run)$/.test(args[at] || "") ? at + 1 : at), pipedInto, depth, subs);
    }
    case "git":
      return checkGit(args, command);
    case "gcloud":
    case "gsutil":
      return checkGcloud(program, args, command);
    case "node": {
      if (args.some((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a))) return null;
      const rest = args.slice(firstPositional(args, NODE_VALUE_FLAGS));
      return rest.length ? evaluateTokens(rest, pipedInto, depth, subs) : null;
    }
    default:
      return checkScript(program, args, command);
  }
}

// runsOutput: the output of command is run as a script (see splitCommands).
function evaluate(command, depth = 0, runsOutput = false) {
  if (typeof command !== "string" || depth > 4) return { allowed: true };
  for (const { tokens, pipedInto, subs } of splitCommands(command, runsOutput)) {
    const verdict = evaluateTokens(tokens, pipedInto, depth, subs);
    if (verdict) return verdict;
  }
  return { allowed: true };
}

function runHook(input) {
  let payload;
  try {
    payload = JSON.parse(input);
  } catch (error) {
    return { code: 2, stderr: "BASH-GUARD: Bash safety check could not run: the hook payload is not JSON (" + error.message + "). Fix: retry the command; if this repeats, tell the owner the Claude Code hook input changed.\n" };
  }
  if (payload.tool_name && payload.tool_name !== "Bash") return { code: 0, stderr: "" };
  const command = payload.tool_input && payload.tool_input.command;
  if (typeof command !== "string") {
    return { code: 2, stderr: "BASH-GUARD: Bash safety check could not run: the payload has no tool_input.command. Fix: retry the command; if this repeats, tell the owner the Claude Code hook input changed.\n" };
  }
  const verdict = evaluate(command);
  return verdict.allowed ? { code: 0, stderr: "" } : { code: 2, stderr: verdict.message + "\n" };
}

module.exports = { evaluate, splitCommands, runHook };

if (require.main === module) {
  let input = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => { input += chunk; });
  process.stdin.on("end", () => {
    const { code, stderr } = runHook(input);
    if (stderr) process.stderr.write(stderr);
    process.exit(code);
  });
}
