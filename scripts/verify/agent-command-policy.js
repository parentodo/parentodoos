#!/usr/bin/env node
// Decides whether a Bash command an agent wants to run is allowed in this repo.
// Used by .claude/hooks/bash-guard.sh (PreToolUse Bash). Pure logic in evaluate();
// the CLI reads the hook payload on stdin and exits 2 with the reason on a refusal.
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { splitCommands, unwrap, firstPositional, unreadCommand } = require("./agent-command-shell");
const { withDefaults, withWorkBudget, ParseBudget, Unreadable, arithmeticClose, parenEnd, bracketEnd } = require("./agent-command-lex");
const {
  refusal, hookSkip, configTrust, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, checkPassStore,
  checkConfigPrint, forgedPass, runsBuildRunner, gitWorkTreeRefusal, GIT_VALUE_FLAGS,
} = require("./agent-command-rules");
const { DEV_LOCK_PATH, checkDevLock, checkLockInternals, checkLeadBranch, checkLeadRefFile, checkHolderKill } = require("./agent-command-lock-rules");
const frozenReader = require("./agent-command-base/agent-command-policy");

const NODE_VALUE_FLAGS = new Set([
  "-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--env-file", "--input-type", "--title",
  "--test-name-pattern", "--test-skip-pattern", "--test-reporter", "--test-reporter-destination", "--test-concurrency",
  "--test-timeout", "--test-shard", "--watch-path",
]);
const PACKAGE_MANAGER_VALUE_FLAGS = new Set(["--prefix", "-w", "--workspace", "--cwd", "-C", "--dir", "--filter", "-F"]);

// The names of what the guard stops: a push, a deploy, --no-verify, a check pass or gate ref.
const FORBIDDEN_NAME = /^(git-)?(push|deploy)$|^--no-ver(i|if|ify)?$|refs\/gates|parentodo-(checks|gate-rows|checked-trees)/;

const UNREAD_FIX = "Fix: write the command with its program and every argument as plain words (no variable, alias, source, xargs or brace), and run a push or deploy as its own Bash call.";

// A line that runs a command the parser cannot read through (a variable as the program, source of a file, xargs)
// is refused when it also names something forbidden, since that command may be the one that runs it.
function unreadRefusal(command) {
  const { word, words, commands } = unreadCommand(command);
  if (!word) return null;
  const pieces = words.flatMap((w) => w.split(/[\s;|&()<>'"`=,{}]+/)).flatMap((p) => [p, p.split("/").pop()]);
  const isN = (p) => /^-[amqsv]*n[amqsv]*$/.test(p);
  // A commit behind xargs takes its "-n" from stdin, which another command on the line writes.
  const skipsHooks = commands.some((tokens) => {
    const parts = tokens.flatMap((t) => t.split(/\s+/)).map((p) => p.split("/").pop());
    const at = parts.findIndex((p) => /^(git-)?commit$/.test(p));
    return at !== -1 && (parts.slice(at + 1).some(isN) || (parts.slice(0, at).includes("xargs") && pieces.some(isN)));
  });
  if (!skipsHooks && !pieces.some((p) => FORBIDDEN_NAME.test(p))) return null;
  return refusal(
    "UNREAD-COMMAND",
    "the guard cannot read what '" + word + "' runs, and this line names a push, a deploy, --no-verify or a check ref",
    UNREAD_FIX,
  );
}

// NAME=value, NAME+=value, a zsh subscript (NAME[1,-1]=value) and a bare NAME, which an exporter exports with the
// value that read, typeset -T or a subscript gives it later.
const setsName = (names) => new RegExp("^(" + names + ")(\\[[^\\]]*\\])?(\\+?=|$)");
// Environment that overrides git config for one command, core.hooksPath included.
const GIT_CONFIG_ENV = setsName("GIT_CONFIG_(COUNT|PARAMETERS|KEY_\\d+|VALUE_\\d+)");
// Points git at the attributes of another tree, which can hide a rewritten checked-out file from the clean-tree checks.
const GIT_ATTR_SOURCE_ENV = setsName("GIT_ATTR_SOURCE");
// Points git at another config file, which can set core.hooksPath or a filter command. Temp-repo runs use /dev/null or
// nothing; a bare name or a subscript may take any value later.
const GIT_CONFIG_FILE_ENV = setsName("GIT_CONFIG(_GLOBAL|_SYSTEM)?");
const namesConfigFile = (word) => GIT_CONFIG_FILE_ENV.test(word) && !/^GIT_CONFIG(_GLOBAL|_SYSTEM)?=(\/dev\/null)?$/.test(word);
// git reads its global config and attributes under HOME and XDG_CONFIG_HOME, so any value, an empty one too, loads another.
const CONFIG_HOME_ENV = setsName("HOME|XDG_CONFIG_HOME");
// Points git, and the clean-tree checks with it, at another work tree.
const GIT_WORK_TREE_ENV = setsName("GIT_WORK_TREE");
// Make node (NODE_OPTIONS=--require), bash (BASH_ENV) or sh (ENV) load other code before the command runs.
const PRELOAD_ENV = setsName("NODE_OPTIONS|BASH_ENV|ENV");
// Points the replay cache, or the nightly status line, at a folder no path rule of checkPassStore knows, where a
// hand-written stamp or verdict is a pass.
const REPLAY_CACHE_ENV = setsName("PARENTODO_(REPLAY_CACHE_DIR|NIGHTLY_LATEST_DIR)");
// Point git, and with it every pass store under the git folder, at another folder.
const GIT_DIR_ENV = setsName("GIT_(DIR|COMMON_DIR)");
// Turns on keyword mode in every bash it reaches, as -k does.
const SHELLOPTS_ENV = setsName("SHELLOPTS");
const EXPORTERS = new Set(["export", "declare", "typeset", "readonly", "local", "integer", "float"]);
// Commands that set the variable a word names with no NAME=value word, which allexport (set -a) then exports. Every word
// of a reader may be a name, because zsh and bash disagree on which reader flags take a value; zsh takes "in" as a loop
// name too (for in NAME in ...).
const loopNames = (args) => args.slice(0, args.includes("in") ? args.lastIndexOf("in") : args.length);
const vFlagNames = (args) => args.flatMap((word, i) => (/^-[A-Za-z]*v/.test(word) ? [word.slice(word.indexOf("v") + 1), args[i + 1] || ""] : []));
const arithmeticNames = (text) => text.match(/(?<![\w$])[A-Za-z_]\w*/g) || [];
const NAME_SETTERS = new Map([
  ...["read", "vared", "getln", "sysread", "getopts", "strftime", "zformat", "zstyle", "pcre_match"].map((name) => [name, (args) => args]),
  ...["for", "foreach", "select"].map((name) => [name, loopNames]),
  ["print", vFlagNames],
  ["printf", vFlagNames],
  ["let", (args) => args.flatMap(arithmeticNames)],
]);
// zsh read takes NAME?prompt.
const namedBy = (program, args) => (NAME_SETTERS.get(program)?.(args) || []).map((word) => word.replace(/\?.*$/s, ""));
// Default-assign expansions set their name wherever they stand (a here-string, a redirect target, [[ ]], case). A zsh
// flag group may hold a paren (${(s:(:)NAME:=v}), so the name is found by its neighbours, and the zsh # and + flags
// assign too (${#NAME:=v}). Arithmetic bodies may set any name in them, so every name there counts, read or set. The
// text may be quoted prose: a body without its closer, or one the lexer cannot read, runs to the end of the command
// that holds it, so an inner ")" does not hide the names after it.
function bodyEnd(text, at) {
  try {
    if (text.startsWith("((", at)) {
      const arithmetic = arithmeticClose(text, at + 1);
      return arithmetic === -1 ? parenEnd(text, at + 1, true) : arithmetic;
    }
    return text.startsWith("$[", at) ? bracketEnd(text, at + 2) : -1;
  } catch (error) {
    if (!(error instanceof Unreadable)) throw error;
    return text.length;
  }
}

// The index of each ";", "&", "|" and newline that ends a command of text, as the lexer reads it, up to a part it
// cannot read.
function commandEnds(text) {
  const seen = { ends: [] };
  try {
    parenEnd(text, 0, false, false, seen);
  } catch (error) {
    if (!(error instanceof Unreadable)) throw error;
  }
  return seen.ends;
}

function lineMaySetNames(text) {
  const names = [...text.matchAll(/\$\{[^}]{0,256}?(?<=[{)=~^#+])([A-Za-z_]\w*)(?:\[[^\][]*\])?:{0,2}=/g)].map((m) => m[1]);
  let ends = null;
  let next = 0;
  for (let at = 0; at < text.length; at++) {
    let end = bodyEnd(text, at);
    if (end === -1) continue;
    if (end >= text.length) {
      ends ??= commandEnds(text);
      while (next < ends.length && ends[next] <= at) next++;
      end = next < ends.length ? ends[next] : text.length;
    }
    names.push(...arithmeticNames(text.slice(at + 2, end)));
    at = end;
  }
  return names;
}
const NPX_VALUE_FLAGS = new Set(["-p", "--package"]);
const PACKAGE_RUNNER_VALUE_FLAGS = new Set([...NPX_VALUE_FLAGS, ...PACKAGE_MANAGER_VALUE_FLAGS]);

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

// The argument lists of the pgrep commands in the substitutions of args: "kill $(pgrep -f x)" kills what pgrep finds.
function pgrepIn(args, subs) {
  return args.flatMap((arg) => subs.get(arg) || []).flatMap((body) => splitCommands(body)).map((command) => unwrap(command.tokens))
    .filter((command) => command.program === "pgrep").map((command) => command.args);
}

// The GIT_WORK_TREE prefix, refused after the rule of the command itself, so a branch move or a raw push keeps its
// own name and advice.
function workTreeEnvRefusal(setWords) {
  return setWords.some((word) => GIT_WORK_TREE_ENV.test(word))
    ? configTrust("'GIT_WORK_TREE' (it points git, and the clean-tree checks, at another folder)")
    : null;
}

function setRefusal(setWords, keyword = false, program = "", gitVerb = "") {
  const configEnv = setWords.find((word) => GIT_CONFIG_ENV.test(word));
  if (configEnv) {
    return hookSkip("'" + configEnv.split("=")[0] + "' (it overrides git config, core.hooksPath included)");
  }
  if (keyword || setWords.some((word) => SHELLOPTS_ENV.test(word))) {
    return refusal(
      "SHELL-KEYWORD-ARGS",
      "keyword mode (bash -k, set -k, -o keyword, SHELLOPTS) moves every NAME=value word after the program into its environment, and the guard does not read words there as environment",
      "Fix: put the assignments in front of the command (NAME=value cmd) or use env NAME=value cmd, without keyword mode.",
    );
  }
  if (setWords.some((word) => REPLAY_CACHE_ENV.test(word))) return forgedPass();
  if (setWords.some((word) => GIT_ATTR_SOURCE_ENV.test(word))) return configTrust("'GIT_ATTR_SOURCE' (it reads the attributes of another tree)");
  // A git command judges its own prefix after the rule of its action (workTreeEnvRefusal), so a branch move or a raw
  // push keeps its name and advice; every other program that could pass the env to git refuses here.
  const isGit = program === "git" || program.endsWith("/git");
  // A ref-moving git verb is judged by checkLeadBranch, which reads the worktree the command names; every other git
  // command, and every other program that could pass the env to git, refuses here.
  const judgedByLeadRule = isGit && /^(reset|checkout|switch|branch|update-ref)$/.test(gitVerb);
  if (!judgedByLeadRule && setWords.some((word) => GIT_WORK_TREE_ENV.test(word))) return configTrust("'GIT_WORK_TREE' (it points git, and the clean-tree checks, at another folder)");
  const configFile = setWords.find(namesConfigFile);
  if (configFile) return configTrust("'" + configFile.split(/[[+=]/)[0] + "' with a file other than /dev/null (it can set core.hooksPath or a filter command)");
  const configHome = setWords.find((word) => CONFIG_HOME_ENV.test(word));
  if (configHome) {
    return configTrust("'" + configHome.split(/[[+=]/)[0] + "' (git reads its global config and attributes under HOME and XDG_CONFIG_HOME, so any value, an empty one too, loads another config)");
  }
  const preload = setWords.find((word) => PRELOAD_ENV.test(word));
  return preload
    ? refusal(
      "PRELOAD-ENV",
      "'" + preload.split(/[[+=]/)[0] + "' makes node, bash or sh load other code before the command runs, so a hook or check could run code that is not the checkout's",
      "Fix: drop the assignment. A repo script that needs a preload sets it itself (functions-test-deps.js sets NODE_OPTIONS).",
    )
    : null;
}

function evaluatorFor(commitRefusal) {
  // npx, bunx, npm exec, yarn dlx, pnpm dlx|exec: run the package's binary, firebase-tools@latest as firebase-tools.
  function runPackage(args, pipedInto, depth, subs, redirects, world) {
    const call = args.findIndex((a) => a === "-c" || a === "--call");
    if (call !== -1) {
      const verdict = judge(args[call + 1] || "", depth + 1, false, world);
      return verdict.allowed ? null : verdict;
    }
    const rest = args.slice(firstPositional(args, PACKAGE_RUNNER_VALUE_FLAGS));
    if (rest.length) rest[0] = rest[0].replace(/(.)@[^/]*$/, "$1");
    return evaluateTokens(rest, pipedInto, depth, subs, redirects, world);
  }

  function evaluateTokens(tokens, pipedInto, depth, subs = new Map(), redirects = [], world = NO_WORLD) {
    const assigns = [];
    const { program, args, inner, keyword } = unwrap(tokens, assigns);
    if (program === "builtin") return evaluateTokens([...assigns, ...args], pipedInto, depth, subs, redirects, world);
    const setWords = [...assigns, ...(EXPORTERS.has(program) ? args : []), ...namedBy(program, args)];
    const gitVerb = program === "git" || program.endsWith("/git") ? args[firstPositional(args, GIT_VALUE_FLAGS)] || "" : "";
    const setVerdict = setRefusal(setWords, keyword, program, gitVerb);
    if (setVerdict) return setVerdict;
    if (assigns.some((word) => GIT_DIR_ENV.test(word)) && runsBuildRunner(program, args)) return forgedPass();
    const locked = [...args, ...redirects];
    const lock = checkLockInternals(program, locked, assigns) || checkDevLock(program, locked, assigns) || checkLeadRefFile(program, locked);
    if (lock) return lock;
    const stop = [world.session, world.testSession].filter(Boolean).map((session) => checkHolderKill(program, args, session, pgrepIn(args, subs))).find(Boolean);
    if (stop) return stop;
    for (const script of inner) {
      const verdict = judge(script, depth + 1, false, world);
      if (!verdict.allowed) return verdict;
    }
    for (const body of outputRuns(tokens, subs, program, args, inner)) {
      const verdict = judge(body, depth + 1, true, world);
      if (!verdict.allowed) return verdict;
    }
    const command = tokens.join(" ");
    const forged = program || redirects.length ? checkPassStore(program, [...args, ...redirects]) : null;
    if (forged) return forged;
    const printed = checkConfigPrint(program, args, redirects);
    if (printed) return printed;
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
        return args[0] === "exec" ? evaluateTokens(args.slice(1), pipedInto, depth, subs, redirects, world) : null;
      case "npx":
      case "bunx":
        return runPackage(args, pipedInto, depth, subs, redirects, world);
      case "npm":
      case "bun": {
        const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
        return args[at] === "exec" || args[at] === "x" ? runPackage(args.slice(at + 1), pipedInto, depth, subs, redirects, world) : null;
      }
      case "yarn":
      case "pnpm": {
        // Both run a package binary for "yarn firebase", "pnpm dlx firebase-tools", exec and run.
        const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
        return runPackage(args.slice(/^(dlx|exec|run)$/.test(args[at] || "") ? at + 1 : at), pipedInto, depth, subs, redirects, world);
      }
      case "git":
        return checkGit(args, command, { commitRefusal }) || checkLeadBranch(args, world, assigns) || gitWorkTreeRefusal(args);
      case "gcloud":
      case "gsutil":
        return checkGcloud(program, args, command);
      case "node": {
        if (args.some((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a))) return null;
        const rest = args.slice(firstPositional(args, NODE_VALUE_FLAGS));
        return rest.length ? evaluateTokens(rest, pipedInto, depth, subs, redirects, world) : null;
      }
      default:
        return checkScript(program, args, command);
    }
  }

  // runsOutput: the output of command is run as a script (see splitCommands).
  // world: dir (the folder the command starts in) and the readers of NO_WORLD, which stand in for each one not given.
  // No depth limit: the work budget in agent-command-lex.js bounds the nesting.
  function judge(command, depth = 0, runsOutput = false, world = NO_WORLD) {
    if (typeof command !== "string") return { allowed: true };
    const lineNames = lineMaySetNames(command);
    // A default-assign of SHELLOPTS in the line turns on keyword mode for a bash it reaches, whatever command the words
    // run; refuse it as SHELL-KEYWORD-ARGS before the words, whose push it would otherwise be judged as first.
    if (lineNames.some((name) => SHELLOPTS_ENV.test(name))) return setRefusal([], true);
    let dir = world.dir;
    for (const { tokens, pipedInto, subs, redirects } of splitCommands(command, runsOutput)) {
      const verdict = evaluateTokens(tokens, pipedInto, depth, subs, redirects, { ...NO_WORLD, ...world, dir });
      if (verdict) return verdict;
      if (dir && tokens.length === 2 && tokens[0] === "cd" && !tokens[1].startsWith("-")) dir = path.resolve(dir, tokens[1]);
    }
    // HOME is set in every shell, so ${HOME:=x} assigns nothing.
    const assigned = lineNames.filter((name) => name !== "HOME");
    return setRefusal(assigned) || (depth === 0 && unreadRefusal(command)) || { allowed: true };
  }

  function evaluate(command, world = NO_WORLD) {
    if (typeof command !== "string") return { allowed: true };
    try {
      return withWorkBudget(command.length, () => {
        // The shell drops a backslash-newline before it reads anything else, outside single quotes ("$\<newline>{x:-push}").
        for (const text of new Set([command, command.replace(/\\\n/g, "")])) {
          const verdict = judge(text, 0, false, world);
          const defaults = withDefaults(text);
          const result = verdict.allowed && defaults !== text ? judge(defaults, 0, false, world) : verdict;
          if (!result.allowed) return result;
        }
        return { allowed: true };
      });
    } catch (error) {
      if (error instanceof Unreadable) return refusal("UNREAD-COMMAND", "the guard cannot read " + error.message, [UNREAD_FIX, error.fix].filter(Boolean).join(" "));
      if (!(error instanceof ParseBudget || error instanceof RangeError)) throw error;
      return refusal(
        "PARSE-BUDGET",
        "the guard could not read this command within its work budget (too long or nested too deep)",
        "Fix: split it into smaller Bash calls, and put long text in a file with the Write tool first.",
      );
    }
  }

  return evaluate;
}

// The holder of the gate session that holds the dev/build lock at lockPath, as { pid, name, args }, or null when the
// record names no session or its holder is gone. name and args are what ps shows, which is what pkill matches.
function sessionHolder(lockPath) {
  let record;
  try {
    record = fs.readFileSync(lockPath, "utf8");
  } catch {
    return null;
  }
  const pid = /^pid=(\d+)$/m.exec(record);
  if (!pid || !/^kind=gate-session$/m.test(record)) return null;
  const ps = spawnSync("ps", ["-ww", "-o", "ucomm=", "-o", "args=", "-p", pid[1]], { encoding: "utf8" });
  const shown = /^\s*(\S+)\s+(.*\S)\s*$/.exec(ps.stdout || "");
  return ps.status === 0 && shown ? { pid: Number(pid[1]), name: shown[1], args: shown[2] } : null;
}
const NO_WORLD = { session: () => null, git: () => ({ status: 1, stdout: "" }) };
const liveWorld = (dir) => ({
  dir,
  session: () => sessionHolder(DEV_LOCK_PATH),
  // PARENTODO_DEV_LOCK_PATH adds the session of a test. A kill is judged against both holders, so neither hides the other.
  testSession: () => (process.env.PARENTODO_DEV_LOCK_PATH ? sessionHolder(process.env.PARENTODO_DEV_LOCK_PATH) : null),
  git: (at, args) => spawnSync("git", args, { cwd: at, encoding: "utf8" }),
});

function currentEvaluator(commitRefusal) {
  const evaluateWithoutCommitRefusal = evaluatorFor(null);
  if (!commitRefusal) return evaluateWithoutCommitRefusal;
  const evaluateWithCommitRefusal = evaluatorFor(commitRefusal);
  return function pushRefusalBeforeCommitRefusal(command, world) {
    const verdict = evaluateWithoutCommitRefusal(command, world);
    return verdict.allowed ? evaluateWithCommitRefusal(command, world) : verdict;
  };
}

function makeEvaluator(commitRefusal) {
  const current = currentEvaluator(commitRefusal);
  const frozen = frozenReader.makeEvaluator(commitRefusal);
  return function bothReadersAllow(command, depth, runsOutput, world) {
    if (typeof world === "function") throw new TypeError("evaluate: the fourth argument is the world ({ session, testSession, git, dir }), not a session reader");
    const verdict = current(command, world);
    return verdict.allowed ? frozen(command, depth, runsOutput) : verdict;
  };
}

const evaluate = makeEvaluator(null);

// world: as evaluate() takes it; without one the hook reads the live lock, git and files from the payload's cwd.
function runHook(input, commitRefusal = null, world = null) {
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
  const verdict = makeEvaluator(commitRefusal)(command, 0, false, world || liveWorld(typeof payload.cwd === "string" ? payload.cwd : process.cwd()));
  return verdict.allowed ? { code: 0, stderr: "" } : { code: 2, stderr: verdict.message + "\n" };
}

module.exports = { evaluate, makeEvaluator, splitCommands, runHook, sessionHolder };

if (require.main === module) {
  const at = process.argv.indexOf("--commit-refusal");
  if (at === -1 || process.argv[at + 1] === undefined) {
    process.stderr.write("BASH-GUARD: Bash safety check could not run: bash-guard.sh passed no playbook verdict (--commit-refusal). Fix: run 'git checkout -- .claude/hooks/bash-guard.sh' in this checkout, then retry the command.\n");
    process.exit(2);
  }
  const commitRefusal = process.argv[at + 1] || null;
  let input = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => { input += chunk; });
  process.stdin.on("end", () => {
    const { code, stderr } = runHook(input, commitRefusal);
    if (stderr) process.stderr.write(stderr);
    process.exit(code);
  });
}