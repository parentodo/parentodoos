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
  "xcrun", "buildslot", "simpool", "simlock", "timeout", "gtimeout", "stdbuf",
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
};
// Shell words that put a command after them: "then firebase deploy" runs firebase.
const COMMAND_KEYWORDS = new Set(["if", "then", "else", "elif", "while", "until", "do", "!"]);
const SHELLS = new Set(["bash", "sh", "zsh", "dash"]);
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

// Splits a command line into simple commands. Quotes are honoured; $( ), backticks,
// subshell parens, pipes and list operators all start a new simple command. Each
// simple command is a token array; "pipedInto" marks one that reads a pipe.
function splitCommands(line) {
  const commands = [];
  let tokens = [];
  let current = "";
  let hasToken = false;
  let pipedInto = false;
  const flushToken = () => {
    if (hasToken) tokens.push(current);
    current = "";
    hasToken = false;
  };
  const flushCommand = (nextPiped) => {
    flushToken();
    if (tokens.length) commands.push({ tokens, pipedInto });
    tokens = [];
    pipedInto = nextPiped;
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
        current += line[j];
        j++;
      }
      hasToken = true;
      i = j;
      continue;
    }
    if (c === "$" && line[i + 1] === "(") { flushCommand(false); i++; continue; }
    if (c === "|" && line[i + 1] === "|") { flushCommand(false); i++; continue; }
    if (c === "&" && line[i + 1] === "&") { flushCommand(false); i++; continue; }
    if (c === "|") { flushCommand(true); continue; }
    if (c === ";" || c === "&" || c === "\n" || c === "(" || c === ")" || c === "`" || c === "{" && !hasToken || c === "}" && !hasToken) {
      flushCommand(false);
      continue;
    }
    if (c === " " || c === "\t") { flushToken(); continue; }
    current += c;
    hasToken = true;
  }
  flushCommand(false);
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
function unwrap(tokens) {
  let rest = tokens.slice();
  for (;;) {
    while (rest.length && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(rest[0]) || COMMAND_KEYWORDS.has(rest[0]))) rest.shift();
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
  const lane = (FASTLANE_PLATFORMS.has(words[0]) ? words[1] : words[0]) || "";
  if (lane === "release" || /^prod/.test(lane) || args.includes("release")) {
    return refusal("DEPLOY-HUMAN-ONLY", "'fastlane " + lane + "' publishes the production app", HUMAN_FIX(command));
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

function checkGit(args, command) {
  const at = firstPositional(args, GIT_VALUE_FLAGS);
  if (args[at] !== "push") return null;
  const refspecs = args.slice(at + 1).filter((a) => !a.startsWith("-")).slice(1);
  const hits = refspecs.filter((spec) => {
    const dst = spec.includes(":") ? spec.split(":").pop() : spec.replace(/^\+/, "");
    return /^(refs\/heads\/)?(main|prod\/build)$/.test(dst);
  });
  if (!hits.length) return null;
  return refusal("DEPLOY-HUMAN-ONLY", "'git push' to " + hits.join(", ") + " ships to production", HUMAN_FIX(command));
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
function runPackage(args, pipedInto, depth) {
  const call = args.findIndex((a) => a === "-c" || a === "--call");
  if (call !== -1) {
    const verdict = evaluate(args[call + 1] || "", depth + 1);
    return verdict.allowed ? null : verdict;
  }
  const rest = args.slice(firstPositional(args, PACKAGE_RUNNER_VALUE_FLAGS));
  if (rest.length) rest[0] = rest[0].replace(/(.)@[^/]*$/, "$1");
  return evaluateTokens(rest, pipedInto, depth);
}

function evaluateTokens(tokens, pipedInto, depth) {
  const { program, args, inner } = unwrap(tokens);
  for (const script of inner) {
    const verdict = evaluate(script, depth + 1);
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
    case "bundle":
      return args[0] === "exec" ? evaluateTokens(args.slice(1), pipedInto, depth) : null;
    case "npx":
    case "bunx":
      return runPackage(args, pipedInto, depth);
    case "npm":
    case "bun": {
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return args[at] === "exec" || args[at] === "x" ? runPackage(args.slice(at + 1), pipedInto, depth) : null;
    }
    case "yarn":
    case "pnpm": {
      // Both run a package binary for "yarn firebase", "pnpm dlx firebase-tools", exec and run.
      const at = firstPositional(args, PACKAGE_MANAGER_VALUE_FLAGS);
      return runPackage(args.slice(/^(dlx|exec|run)$/.test(args[at] || "") ? at + 1 : at), pipedInto, depth);
    }
    case "git":
      return checkGit(args, command);
    case "gcloud":
    case "gsutil":
      return checkGcloud(program, args, command);
    case "node": {
      if (args.some((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a))) return null;
      const rest = args.slice(firstPositional(args, NODE_VALUE_FLAGS));
      return rest.length ? evaluateTokens(rest, pipedInto, depth) : null;
    }
    default:
      return checkScript(program, args, command);
  }
}

function evaluate(command, depth = 0) {
  if (typeof command !== "string" || depth > 4) return { allowed: true };
  for (const { tokens, pipedInto } of splitCommands(command)) {
    const verdict = evaluateTokens(tokens, pipedInto, depth);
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
