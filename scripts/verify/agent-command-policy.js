#!/usr/bin/env node
// Decides whether a Bash command an agent wants to run is allowed in this repo.
// Used by .claude/hooks/bash-guard.sh (PreToolUse Bash). Pure logic in evaluate();
// the CLI reads the hook payload on stdin and exits 2 with the reason on a refusal.
"use strict";

const fs = require("node:fs");
const { spawnSync } = require("node:child_process");
const { splitCommands, unwrap, firstPositional } = require("./agent-command-shell");
const {
  refusal, hookSkip, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, checkPassStore, checkDevLock, checkHolderKill,
} = require("./agent-command-rules");

const NODE_VALUE_FLAGS = new Set([
  "-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--env-file", "--input-type", "--title",
  "--test-name-pattern", "--test-skip-pattern", "--test-reporter", "--test-reporter-destination", "--test-concurrency",
  "--test-timeout", "--test-shard", "--watch-path",
]);
const PACKAGE_MANAGER_VALUE_FLAGS = new Set(["--prefix", "-w", "--workspace", "--cwd", "-C", "--dir", "--filter", "-F"]);
// Environment that overrides git config for one command, core.hooksPath included.
const GIT_CONFIG_ENV = /^GIT_CONFIG_(COUNT|PARAMETERS|KEY_\d+|VALUE_\d+)=/;
const NPX_VALUE_FLAGS = new Set(["-p", "--package"]);
const PACKAGE_RUNNER_VALUE_FLAGS = new Set([...NPX_VALUE_FLAGS, ...PACKAGE_MANAGER_VALUE_FLAGS]);

// npx, bunx, npm exec, yarn dlx, pnpm dlx|exec: run the package's binary, firebase-tools@latest as firebase-tools.
function runPackage(args, pipedInto, depth, subs, session) {
  const call = args.findIndex((a) => a === "-c" || a === "--call");
  if (call !== -1) {
    const verdict = evaluate(args[call + 1] || "", depth + 1, false, session);
    return verdict.allowed ? null : verdict;
  }
  const rest = args.slice(firstPositional(args, PACKAGE_RUNNER_VALUE_FLAGS));
  if (rest.length) rest[0] = rest[0].replace(/(.)@[^/]*$/, "$1");
  return evaluateTokens(rest, pipedInto, depth, subs, session);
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

// The argument lists of the pgrep commands in the substitutions of args: "kill $(pgrep -f x)" kills what pgrep finds.
function pgrepIn(args, subs) {
  return args.flatMap((arg) => subs.get(arg) || []).flatMap((body) => splitCommands(body)).map((command) => unwrap(command.tokens))
    .filter((command) => command.program === "pgrep").map((command) => command.args);
}

function evaluateTokens(tokens, pipedInto, depth, subs, session) {
  const assigns = [];
  const { program, args, inner } = unwrap(tokens, assigns);
  const configEnv = [...assigns, ...(program === "export" ? args : [])].find((word) => GIT_CONFIG_ENV.test(word));
  if (configEnv) {
    return hookSkip("'" + configEnv.split("=")[0] + "' (it overrides git config, core.hooksPath included)");
  }
  const lock = checkDevLock(program, args, assigns);
  if (lock) return lock;
  const stop = checkHolderKill(program, args, session, pgrepIn(args, subs));
  if (stop) return stop;
  for (const script of inner) {
    const verdict = evaluate(script, depth + 1, false, session);
    if (!verdict.allowed) return verdict;
  }
  for (const body of outputRuns(tokens, subs, program, args, inner)) {
    const verdict = evaluate(body, depth + 1, true, session);
    if (!verdict.allowed) return verdict;
  }
  const command = tokens.join(" ");
  const forged = program ? checkPassStore(program, args) : null;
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
      return args[0] === "exec" ? evaluateTokens(args.slice(1), pipedInto, depth, subs, session) : null;
    case "npx":
    case "bunx":
      return runPackage(args, pipedInto, depth, subs, session);
    case "npm":
    case "bun": {
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return args[at] === "exec" || args[at] === "x" ? runPackage(args.slice(at + 1), pipedInto, depth, subs, session) : null;
    }
    case "yarn":
    case "pnpm": {
      // Both run a package binary for "yarn firebase", "pnpm dlx firebase-tools", exec and run.
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return runPackage(args.slice(/^(dlx|exec|run)$/.test(args[at] || "") ? at + 1 : at), pipedInto, depth, subs, session);
    }
    case "git":
      return checkGit(args, command);
    case "gcloud":
    case "gsutil":
      return checkGcloud(program, args, command);
    case "node": {
      if (args.some((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a))) return null;
      const rest = args.slice(firstPositional(args, NODE_VALUE_FLAGS));
      return rest.length ? evaluateTokens(rest, pipedInto, depth, subs, session) : null;
    }
    default:
      return checkScript(program, args, command);
  }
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
// The lock file as scripts/build/lib/flock-unit.sh names it.
const liveSession = () => sessionHolder(process.env.PARENTODO_DEV_LOCK_PATH || "/tmp/parentodo-dev-build.lock");

// runsOutput: the output of command is run as a script (see splitCommands).
// session: reads the holder of the running gate session; only the kill rule calls it, and without it no session runs.
function evaluate(command, depth = 0, runsOutput = false, session = () => null) {
  if (typeof command !== "string" || depth > 4) return { allowed: true };
  for (const { tokens, pipedInto, subs } of splitCommands(command, runsOutput)) {
    const verdict = evaluateTokens(tokens, pipedInto, depth, subs, session);
    if (verdict) return verdict;
  }
  return { allowed: true };
}

function runHook(input, session = liveSession) {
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
  const verdict = evaluate(command, 0, false, session);
  return verdict.allowed ? { code: 0, stderr: "" } : { code: 2, stderr: verdict.message + "\n" };
}

module.exports = { evaluate, splitCommands, runHook, sessionHolder };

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
