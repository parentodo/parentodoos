#!/usr/bin/env node
// Decides whether a Bash command an agent wants to run is allowed in this repo.
// Used by .claude/hooks/bash-guard.sh (PreToolUse Bash). Pure logic in evaluate();
// the CLI reads the hook payload on stdin and exits 2 with the reason on a refusal.
"use strict";

const { splitCommands, unwrap, firstPositional, unreadCommand } = require("./agent-command-shell");
const { withDefaults, withWorkBudget, ParseBudget, Unreadable } = require("./agent-command-lex");
const {
  refusal, hookSkip, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, checkPassStore,
} = require("./agent-command-rules");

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

// Environment that overrides git config for one command, core.hooksPath included.
const GIT_CONFIG_ENV = /^GIT_CONFIG_(COUNT|PARAMETERS|KEY_\d+|VALUE_\d+)\+?=/;
const NPX_VALUE_FLAGS = new Set(["-p", "--package"]);
const PACKAGE_RUNNER_VALUE_FLAGS = new Set([...NPX_VALUE_FLAGS, ...PACKAGE_MANAGER_VALUE_FLAGS]);

// npx, bunx, npm exec, yarn dlx, pnpm dlx|exec: run the package's binary, firebase-tools@latest as firebase-tools.
function runPackage(args, pipedInto, depth, subs) {
  const call = args.findIndex((a) => a === "-c" || a === "--call");
  if (call !== -1) {
    const verdict = judge(args[call + 1] || "", depth + 1);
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

function evaluateTokens(tokens, pipedInto, depth, subs = new Map(), redirects = []) {
  const assigns = [];
  const { program, args, inner } = unwrap(tokens, assigns);
  const configEnv = [...assigns, ...(program === "export" ? args : [])].find((word) => GIT_CONFIG_ENV.test(word));
  if (configEnv) {
    return hookSkip("'" + configEnv.split("=")[0] + "' (it overrides git config, core.hooksPath included)");
  }
  for (const script of inner) {
    const verdict = judge(script, depth + 1);
    if (!verdict.allowed) return verdict;
  }
  for (const body of outputRuns(tokens, subs, program, args, inner)) {
    const verdict = judge(body, depth + 1, true);
    if (!verdict.allowed) return verdict;
  }
  const command = tokens.join(" ");
  const forged = program || redirects.length ? checkPassStore(program, [...args, ...redirects]) : null;
  if (forged) return forged;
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
// No depth limit: the work budget in agent-command-lex.js bounds the nesting.
function judge(command, depth = 0, runsOutput = false) {
  if (typeof command !== "string") return { allowed: true };
  for (const { tokens, pipedInto, subs, redirects } of splitCommands(command, runsOutput)) {
    const verdict = evaluateTokens(tokens, pipedInto, depth, subs, redirects);
    if (verdict) return verdict;
  }
  return (depth === 0 && unreadRefusal(command)) || { allowed: true };
}

function evaluate(command) {
  if (typeof command !== "string") return { allowed: true };
  try {
    return withWorkBudget(command.length, () => {
      // The shell drops a backslash-newline before it reads anything else, outside single quotes ("$\<newline>{x:-push}").
      for (const text of new Set([command, command.replace(/\\\n/g, "")])) {
        const verdict = judge(text);
        const defaults = withDefaults(text);
        const result = verdict.allowed && defaults !== text ? judge(defaults) : verdict;
        if (!result.allowed) return result;
      }
      return { allowed: true };
    });
  } catch (error) {
    if (error instanceof Unreadable) return refusal("UNREAD-COMMAND", "the guard cannot read " + error.message, UNREAD_FIX);
    if (!(error instanceof ParseBudget || error instanceof RangeError)) throw error;
    return refusal(
      "PARSE-BUDGET",
      "the guard could not read this command within its work budget (too long or nested too deep)",
      "Fix: split it into smaller Bash calls, and put long text in a file with the Write tool first.",
    );
  }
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
