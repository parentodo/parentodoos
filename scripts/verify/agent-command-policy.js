#!/usr/bin/env node
// Decides whether a Bash command an agent wants to run is allowed in this repo.
// Used by .claude/hooks/bash-guard.sh (PreToolUse Bash). Pure logic in evaluate();
// the CLI reads the hook payload on stdin and exits 2 with the reason on a refusal.
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { splitCommands, unwrap, firstPositional } = require("./agent-command-shell");
const {
  refusal, hookSkip, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, checkPassStore, forgedPass,
  runsBuildRunner,
} = require("./agent-command-rules");
const { DEV_LOCK_PATH, checkDevLock, checkLockInternals, checkLeadBranch, checkLeadRefFile, checkHolderKill } = require("./agent-command-lock-rules");

const NODE_VALUE_FLAGS = new Set([
  "-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--env-file", "--input-type", "--title",
  "--test-name-pattern", "--test-skip-pattern", "--test-reporter", "--test-reporter-destination", "--test-concurrency",
  "--test-timeout", "--test-shard", "--watch-path",
]);
const PACKAGE_MANAGER_VALUE_FLAGS = new Set(["--prefix", "-w", "--workspace", "--cwd", "-C", "--dir", "--filter", "-F"]);
// Environment that overrides git config for one command, core.hooksPath included.
const GIT_CONFIG_ENV = /^GIT_CONFIG_(COUNT|PARAMETERS|KEY_\d+|VALUE_\d+)=/;
// Points the replay cache, or the nightly status line, at a folder no path rule of checkPassStore knows, where a
// hand-written stamp or verdict is a pass.
const REPLAY_CACHE_ENV = /^PARENTODO_(REPLAY_CACHE_DIR|NIGHTLY_LATEST_DIR)=/;
// Point git, and with it every pass store under the git folder, at another folder.
const GIT_DIR_ENV = /^GIT_(DIR|COMMON_DIR)=/;
const EXPORTERS = new Set(["export", "declare", "typeset", "readonly", "local"]);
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

function evaluatorFor(commitRefusal) {
  // npx, bunx, npm exec, yarn dlx, pnpm dlx|exec: run the package's binary, firebase-tools@latest as firebase-tools.
  function runPackage(args, pipedInto, depth, subs, world) {
    const call = args.findIndex((a) => a === "-c" || a === "--call");
    if (call !== -1) {
      const verdict = evaluate(args[call + 1] || "", depth + 1, false, world);
      return verdict.allowed ? null : verdict;
    }
    const rest = args.slice(firstPositional(args, PACKAGE_RUNNER_VALUE_FLAGS));
    if (rest.length) rest[0] = rest[0].replace(/(.)@[^/]*$/, "$1");
    return evaluateTokens(rest, pipedInto, depth, subs, world);
  }

  function evaluateTokens(tokens, pipedInto, depth, subs, world) {
    const assigns = [];
    const { program, args, inner } = unwrap(tokens, assigns);
    if (program === "builtin") return evaluateTokens([...assigns, ...args], pipedInto, depth, subs, world);
    const configEnv = [...assigns, ...(program === "export" ? args : [])].find((word) => GIT_CONFIG_ENV.test(word));
    if (configEnv) {
      return hookSkip("'" + configEnv.split("=")[0] + "' (it overrides git config, core.hooksPath included)");
    }
    const setWords = [...assigns, ...(EXPORTERS.has(program) ? args : [])];
    if (setWords.some((word) => REPLAY_CACHE_ENV.test(word))) return forgedPass();
    if (assigns.some((word) => GIT_DIR_ENV.test(word)) && runsBuildRunner(program, args)) return forgedPass();
    const lock = checkLockInternals(program, args, assigns) || checkDevLock(program, args, assigns) || checkLeadRefFile(program, args);
    if (lock) return lock;
    const stop = [world.session, world.testSession].filter(Boolean).map((session) => checkHolderKill(program, args, session, pgrepIn(args, subs))).find(Boolean);
    if (stop) return stop;
    for (const script of inner) {
      const verdict = evaluate(script, depth + 1, false, world);
      if (!verdict.allowed) return verdict;
    }
    for (const body of outputRuns(tokens, subs, program, args, inner)) {
      const verdict = evaluate(body, depth + 1, true, world);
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
        return args[0] === "exec" ? evaluateTokens(args.slice(1), pipedInto, depth, subs, world) : null;
      case "npx":
      case "bunx":
        return runPackage(args, pipedInto, depth, subs, world);
      case "npm":
      case "bun": {
        const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
        return args[at] === "exec" || args[at] === "x" ? runPackage(args.slice(at + 1), pipedInto, depth, subs, world) : null;
      }
      case "yarn":
      case "pnpm": {
        // Both run a package binary for "yarn firebase", "pnpm dlx firebase-tools", exec and run.
        const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
        return runPackage(args.slice(/^(dlx|exec|run)$/.test(args[at] || "") ? at + 1 : at), pipedInto, depth, subs, world);
      }
      case "git":
        return checkGit(args, command, { commitRefusal }) || checkLeadBranch(args, world, assigns);
      case "gcloud":
      case "gsutil":
        return checkGcloud(program, args, command);
      case "node": {
        if (args.some((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a))) return null;
        const rest = args.slice(firstPositional(args, NODE_VALUE_FLAGS));
        return rest.length ? evaluateTokens(rest, pipedInto, depth, subs, world) : null;
      }
      default:
        return checkScript(program, args, command);
    }
  }

  // runsOutput: the output of command is run as a script (see splitCommands).
  // world: dir (the folder the command starts in) and the readers of NO_WORLD, which stand in for each one not given.
  function evaluate(command, depth = 0, runsOutput = false, world = NO_WORLD) {
    if (typeof world === "function") throw new TypeError("evaluate: the fourth argument is the world ({ session, testSession, git, dir }), not a session reader");
    if (typeof command !== "string" || depth > 4) return { allowed: true };
    let dir = world.dir;
    for (const { tokens, pipedInto, subs } of splitCommands(command, runsOutput)) {
      const verdict = evaluateTokens(tokens, pipedInto, depth, subs, { ...NO_WORLD, ...world, dir });
      if (verdict) return verdict;
      if (dir && tokens.length === 2 && tokens[0] === "cd" && !tokens[1].startsWith("-")) dir = path.resolve(dir, tokens[1]);
    }
    return { allowed: true };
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

function makeEvaluator(commitRefusal) {
  const evaluateWithoutCommitRefusal = evaluatorFor(null);
  if (!commitRefusal) return evaluateWithoutCommitRefusal;
  const evaluateWithCommitRefusal = evaluatorFor(commitRefusal);
  return function pushRefusalBeforeCommitRefusal(command, depth, runsOutput, world) {
    const verdict = evaluateWithoutCommitRefusal(command, depth, runsOutput, world);
    return verdict.allowed ? evaluateWithCommitRefusal(command, depth, runsOutput, world) : verdict;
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