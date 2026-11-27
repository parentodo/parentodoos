// Per-program rules for agent-command-policy.js: what xcodebuild, firebase, fastlane, git, gcloud and
// repo scripts may do. Each check gets the unwrapped arguments and returns a refusal or null.
"use strict";

const os = require("node:os");
const path = require("node:path");
const { firstPositional } = require("./agent-command-shell");

const READ_ONLY_XCODEBUILD = new Set([
  "-version", "-list", "-showsdks", "-showBuildSettings", "-showdestinations",
  "-showTestPlans", "-help", "-usage", "-checkFirstLaunchStatus", "-runFirstLaunch",
  "-resolvePackageDependencies", "-license", "-find", "-showComponent",
]);
const XCODEBUILD_ACTIONS = new Set([
  "build", "test", "build-for-testing", "test-without-building", "archive",
  "analyze", "clean", "installsrc", "install", "docbuild",
]);
// git subcommands that run no hooks, so "--no-verify" there is only a value ("git log --grep --no-verify").
// Any other word, a user alias such as "git ci" included, still refuses it.
const READ_ONLY_GIT = new Set([
  "log", "show", "diff", "grep", "status", "blame", "annotate", "shortlog", "rev-list", "reflog", "describe", "ls-files",
  "ls-tree", "ls-remote", "cat-file", "rev-parse", "show-ref", "for-each-ref", "name-rev", "range-diff", "whatchanged", "help", "var",
]);
const FASTLANE_PLATFORMS = new Set(["ios", "android", "mac"]);
const FIREBASE_VALUE_FLAGS = new Set(["-P", "--project", "--account", "--token", "-c", "--config"]);
const GIT_VALUE_FLAGS = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--attr-source"]);
const COMMIT_VALUE_FLAGS = new Set(["-m", "-F", "-C", "-c", "-t", "--message", "--file", "--reuse-message", "--reedit-message", "--author", "--date", "--fixup", "--squash", "--trailer", "--cleanup"]);
const GIT_CONFIG_VALUE_FLAGS = new Set(["-f", "--file", "--blob", "--type", "--default", "--comment", "--value"]);
const HOOKS_PATH_KEY = /^core\.hookspath$/i;
const GSUTIL_VALUE_FLAGS = new Set(["-o", "-h", "-u"]);
const LIVE_DATA_WORD = /\b(delete|import|restore|remove|rm)\b/;
const DATA_SCRIPT = /(^|\/)(migrate|backfill|delete)-[A-Za-z0-9-]+\.js$/;
// The pass stores: refs/parentodo-checks (check-stamps.js); in <git dir> the files parentodo-gate-rows,
// parentodo-checked-trees, parentodo-replay-cache (lib/replay-cache.sh) and the parentodo-render-suites.<group>.stamp
// files (lib/render-skip.sh); the nightly verdict last-verdict.txt (scripts/build/nightly-replays-job.sh), where a
// PASS written by hand would hide a real FAIL from nightly-status.sh; and the merge-gate stamps refs/gates
// (merge-gate.js) with the first line of the tag a stamp ref points at (parentodo-gate-record, lib/gate-stamp.js). The
// runners write them from their own processes after a check, a suite or a gate passed; a shell command that writes them
// forges a pass. A fetch writes refs too, so stamps from another Mac come in through run-merge-gate.sh --fetch-stamps.
// Any letter case: the volumes here are case-insensitive, so refs/Gates/x is the loose file of refs/gates/x.
const PASS_STORE = /(parentodo-(checks|gate-rows|checked-trees|gate-record|replay-cache)|refs\/gates)(?![A-Za-z0-9_-])|parentodo-render-suites\.[^/\s]*stamp|(^|[/'"=])last-verdict\.txt(?![A-Za-z0-9_.-])/i;
// <git dir>/packed-refs holds every ref as a line, the stamps too.
const PACKED_REFS = /packed-refs/i;
// A stamp, coverage report or writer log of lib/replay-cache.sh by its own name, so a write after a cd into the folder
// (where the path names no store) is still seen.
const STAMP_NAME = /(^|\/)replay-[A-Za-z0-9_]+\.([0-9a-f]+|[A-Za-z0-9_]+\.(coverage\.json|log))$/;
// Names a glob in a write target is tested against: one per store, as the runners name them, and ordinary names a
// glob that would also match is no store glob (cp logs/*.log out/ stays allowed).
const STORE_SAMPLES = ["parentodo-checks", "parentodo-gate-rows", "parentodo-checked-trees", "parentodo-replay-cache",
  "parentodo-render-suites.unit.stamp", "last-verdict.txt", "replay-A.0abc", "replay-A.0abc.coverage.json", "replay-A.0abc.log"];
const ORDINARY_NAMES = ["a", "a.log", "a.json", "a.coverage.json", "a.txt", "a.status", "a.xcresult", "a.sh", "a.js", "a.swift"];
// The root of a git folder (.git, .git/, .git/.): a copy or an archive into it can carry a whole store.
const GIT_DIR_ROOT = /(^|\/)\.git\/*(\.\/*)?$/;
const EXTRACTORS = new Set(["tar", "bsdtar", "unzip", "cpio", "pax", "ditto"]);
// Running one of these with GIT_DIR or GIT_COMMON_DIR set would point its pass stores at another folder.
const BUILD_RUNNERS = new Set(["local-build.sh", "run-merge-gate.sh", "gate-runner.js", "nightly-replays.sh", "nightly-replays-job.sh", "run-checks.sh"]);
// checkout, switch and worktree make a branch: "git rev-parse refs/gates/x" also finds refs/heads/refs/gates/x.
// config and remote: a fetch refspec written there makes the stamp at the next plain "git fetch".
const REF_WRITING_GIT = new Set(["update-ref", "fetch", "pull", "push", "symbolic-ref", "replace", "branch", "tag", "notes", "pack-refs", "checkout", "switch", "worktree", "config", "remote"]);
const FILE_WRITERS = new Set(["cp", "mv", "tee", "touch", "mkdir", "ln", "rsync", "install", "dd", "truncate", "rm", "rmdir", "unlink", "sed", "perl", "python", "python3", "ruby"]);
// The dev/build lock of this Mac (scripts/build/lib/flock-unit.sh): its file, and the settings that move it.
const DEV_LOCK_FILE = /parentodo-dev-build/i;
// What a glob must not match: the lock and the member lock of a gate session, under both names of /tmp.
const DEV_LOCK_PATH = "/tmp/parentodo-dev-build.lock";
const DEV_LOCK_PATHS = ["", "/private"].flatMap((dir) => ["", ".session"].map((end) => dir + DEV_LOCK_PATH + end));
// The programs that only read a file they name. A list of the programs that remove or write one always lacks a name
// (grm, trash, srm, shred, tar --remove-files, node -e), so every program outside this list is refused the lock file.
const DEV_LOCK_READERS = new Set(["cat", "ls", "stat", "test", "[", "head", "tail", "lsof", "fuser"]);
const LOCK_OR_GATE_SETTING = "PARENTODO_(?:DEV_LOCK|GATE)_[A-Z0-9_]*";
const SETS_SETTING = new RegExp("^(" + LOCK_OR_GATE_SETTING + ")(\\[[^\\]]*\\])?\\+?=");
const DEFAULTS_SETTING = new RegExp("\\$\\{(" + LOCK_OR_GATE_SETTING + "):?=");
const READS_SETTING = new RegExp("\\$\\{?[#!]?" + LOCK_OR_GATE_SETTING, "g");
const SET_IN_FILE = new RegExp("(?:^|[\\s;&|(])(" + LOCK_OR_GATE_SETTING + ")(?:\\[[^\\]]*\\])?\\+?=|\\$\\{(" + LOCK_OR_GATE_SETTING + "):?=", "m");
const everyArg = (args) => args;
const firstArg = (args) => args.slice(0, 1);
// Each builtin that sets or exports a variable it names, and the arguments that can name it.
const NAME_SETTERS = {
  export: everyArg, declare: everyArg, typeset: everyArg, readonly: everyArg, local: everyArg, read: everyArg, readarray: everyArg, mapfile: everyArg,
  let: everyArg, getopts: everyArg, for: firstArg, select: firstArg,
  printf: (args) => (args.some((arg) => /^-v/.test(arg)) ? args : []),
};
const PRINTS_WITH_P = new Set(["export", "declare", "typeset", "readonly", "local"]);
const ALLOWED_NO_CACHE = /PARENTODO_GATE_NO_CACHE=1(?![A-Za-z0-9_])/g;
const LOCK_INTERNAL_FILE = /(^|\/)(flock-unit\.sh|gate-hold-holder\.pl)$/;
const LOCK_INTERNAL_WORD = /^(_lock_member|GATE_HOLD_MEMBER_LOCK)=/;
const LOCK_FUNCTION = /^_?lock_[a-z_]+$/;
// The holder of a gate session (scripts/build/lib/gate-hold-holder.pl) as pkill and killall see it when the guard
// cannot ask ps: its process name, and its command line without the worktree and the label.
const HOLDER_NAME = "perl";
const HOLDER_ARGS = "perl scripts/build/lib/gate-hold-holder.pl";
const PKILL_VALUE_FLAGS = new Set(["-F", "-G", "-P", "-U", "-c", "-g", "-t", "-u"]);
const KILLALL_VALUE_FLAGS = new Set(["-c", "-t", "-u"]);
// Senders and receivers of a push that run no pre-push hook.
const HOOKLESS_PUSH = /^(send-pack|receive-pack|remote-[a-z0-9+-]+)$/;
const PUSH_WORD = /(^|[^A-Za-z0-9.-])(push|send-pack)($|[^A-Za-z0-9.-])/;
const REDIRECT = /^(\d*|&)>{1,2}\|?/;

const RAW_XCODEBUILD_FIX =
  "Fix: run named tests with scripts/build/xcodebuild-test.sh (check, build, test), " +
  "a one-off build with scripts/build/xcodebuild-isolated.sh, or the full gate with scripts/local-build.sh, " +
  "each under ~/.local/bin/buildslot.";

function refusal(id, what, fix) {
  return { allowed: false, id, message: id + ": " + what + ". " + fix };
}

function verbatimRefusal(id, message) {
  return { allowed: false, id, message };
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

const rawPush = (what) => refusal(
  "RAW-GIT-PUSH",
  what + " holds no dev/build lock, so it can run beside a merge gate or another push, and a checkout whose pre-push hook is older than the lock does not refuse it",
  "Fix: push with scripts/build/push-std.sh and the same arguments, from inside the worktree (cd <worktree> && scripts/build/push-std.sh -u origin HEAD); it waits for the lock, holds it while git push runs, and prints who holds it while it waits.",
);

// An alias that pushes: "git -c alias.p=push p", or "git config alias.p push" for a later "git p".
function aliasesPush(args, at) {
  for (let i = 0; i < at; i++) {
    if (args[i] === "-c" && /^alias\./i.test(args[i + 1] || "") && PUSH_WORD.test((args[i + 1] || "").split("=").slice(1).join("="))) return true;
  }
  const rest = args.slice(at + 1);
  const key = rest.findIndex((a) => /^alias\./i.test(a));
  return args[at] === "config" && key !== -1 && rest.slice(key + 1).some((a) => PUSH_WORD.test(a));
}

// push-std.sh [--session <label>] [--lead-dev-build <commit id>] <the arguments of git push>
const pushStdOwn = (args) => {
  let at = 0;
  while (args[at] === "--session" || args[at] === "--lead-dev-build") at += 2;
  return args.slice(0, at);
};
const pushStdArgs = (args) => ["push", ...args.slice(pushStdOwn(args).length)];
// The lead's push of dev/build names the commit in full: "HEAD" or a $(...) would send whatever is there when it runs.
function leadPush(args) {
  const own = pushStdOwn(args);
  const at = own.indexOf("--lead-dev-build");
  return at !== -1 && /^[0-9a-f]{40}$/.test(own[at + 1] || "");
}
// git resolves heads/x and refs/heads/x to the branch x.
const DEV_BUILD_DST = /^((refs\/)?heads\/)?dev\/build$/;
const PROD_DST = /^((refs\/)?heads\/)?(main|prod\/build)$/;
// Any letter case: refs/heads/Dev/Build is the same loose file as refs/heads/dev/build on these volumes.
const LEAD_BRANCH = /^((refs\/)?heads\/)?(dev\/build|main)$/i;
const MIRROR_FLAG = /^--m(i(r(r(or?)?)?)?)?$/;

// While the playbooks are unread only these verbs run: every other one, a user alias and a verb built by the shell
// included, may make a commit. READ_ONLY_GIT cannot serve as the whole list because it also exempts --no-verify,
// and push, fetch or add run hooks or write refs.
const NO_COMMIT_GIT = new Set([
  ...READ_ONLY_GIT,
  "merge-base", "fetch", "worktree", "branch", "tag", "remote", "config", "add", "rm", "mv", "restore", "reset", "checkout", "switch",
  "stash", "clean", "push", "apply", "init", "clone", "symbolic-ref", "update-ref", "check-ignore", "diff-tree", "diff-index", "count-objects",
]);
// Verbs that end a commit-making operation when --abort or --quit comes straight after them.
const ENDS_OPERATION = new Set(["merge", "revert", "cherry-pick", "am", "rebase"]);
const LITERAL_VERB = /^[A-Za-z][A-Za-z0-9-]*$/;
function mayMakeCommit(args, at) {
  const verb = args[at];
  if (verb === undefined) return false;
  if (!LITERAL_VERB.test(verb)) return true;
  if (ENDS_OPERATION.has(verb) && /^--(abort|quit)$/.test(args[at + 1] || "")) return false;
  return !NO_COMMIT_GIT.has(verb);
}

// viaPushStd: the push of scripts/build/push-std.sh, which holds the lock; every other push is a raw one.
// lead: that push carries --lead-dev-build and a full commit id.
// commitRefusal: the PLAYBOOK-NOT-READ message while the playbooks are unread, or null.
function checkGit(args, command, { commitRefusal = null, viaPushStd = false, lead = false } = {}) {
  const at = firstPositional(args, GIT_VALUE_FLAGS);
  if (HOOKLESS_PUSH.test(args[at] || "")) {
    return refusal(
      "GIT-HOOK-SKIP",
      "'git " + args[at] + "' sends commits without the pre-push hook, so it holds no dev/build lock and no receipt or check judges it",
      "Fix: push with scripts/build/push-std.sh <remote> <refspec>; it holds the lock and runs the hook.",
    );
  }
  if (args[at] === "push") {
    const refspecs = args.slice(at + 1).filter((a) => !a.startsWith("-")).slice(1);
    const hits = refspecs.filter((spec) => {
      const dst = spec.includes(":") ? spec.split(":").pop() : spec.replace(/^\+/, "");
      return PROD_DST.test(dst);
    });
    if (hits.length) return refusal("DEPLOY-HUMAN-ONLY", "'git push' to " + hits.join(", ") + " ships to production", HUMAN_FIX(command));
  }
  const skip = skipsHooks(args, at);
  if (skip) return skip;
  if (args[at] === "push" && !viaPushStd) return rawPush("a raw 'git push'");
  if (args[at] === "push") {
    const words = args.slice(at + 1);
    const mirror = words.find((a) => MIRROR_FLAG.test(a));
    const toDevBuild = words.filter((a) => !a.startsWith("-")).slice(1).some((spec) => DEV_BUILD_DST.test(spec.includes(":") ? spec.split(":").pop() : spec.replace(/^\+/, "")));
    if (mirror || (toDevBuild && !lead)) {
      return refusal(
        "LEAD-PUSH-ONLY",
        (mirror ? "'" + mirror + "' writes every branch of the remote, dev/build too" : "this push writes dev/build") + ", and only the lead pushes dev/build: a lane lands through the lead's train",
        "Fix: push your own branch (scripts/build/push-std.sh -u origin HEAD) and hand the lane to the lead. The lead runs scripts/build/push-std.sh --lead-dev-build <full commit id of the local dev/build, 40 hex digits written out> origin dev/build.",
      );
    }
  }
  if (aliasesPush(args, at)) return rawPush("a git alias that pushes");
  if (!mayMakeCommit(args, at) || !commitRefusal) return null;
  return verbatimRefusal("PLAYBOOK-NOT-READ", commitRefusal);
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

function globRegex(segment) {
  let out = "";
  for (let i = 0; i < segment.length; i++) {
    const c = segment[i];
    if (c === "*") out += ".*";
    else if (c === "?") out += ".";
    else if (c === "[") {
      const end = segment.indexOf("]", i + 1);
      if (end === -1) out += "\\[";
      else { out += "[" + segment.slice(i + 1, end).replace(/^!/, "^").replace(/\\/g, "\\\\") + "]"; i = end; }
    } else out += c.replace(/[.+^${}()|\\]/g, "\\$&");
  }
  try {
    return new RegExp("^" + out + "$");
  } catch {
    return null;
  }
}

// True when a path a command writes is a pass store: by its path, by a stamp's own name, or by a glob (with at least
// four literal characters, so rm -rf /tmp/x/* stays allowed) that would expand to one and to no ordinary name.
function storeTarget(arg) {
  if (PASS_STORE.test(arg) || STAMP_NAME.test(arg)) return true;
  return arg.split("/").some((segment) => {
    if (!/[*?[]/.test(segment) || segment.replace(/[*?[\]!]/g, "").length < 4) return false;
    const glob = globRegex(segment);
    return glob !== null && STORE_SAMPLES.some((name) => glob.test(name)) && !ORDINARY_NAMES.some((name) => glob.test(name));
  });
}

const forgedPass = () => refusal(
  "CHECK-PASS-FORGED",
  "a check pass or a merge-gate stamp written by hand makes a red check print 'already passed' and lets an ungated tree land; only run-checks.sh and gate-runner.js record a pass, after the check or the gate ran green",
  "Fix: run the check: scripts/verify/run-checks.sh --commit HEAD (or --staged, --all); it records the pass itself. To make a check run again, set PARENTODO_GATE_NO_CACHE=1. " +
    "For a merge-gate stamp run scripts/verify/run-merge-gate.sh: --push sends its stamp to origin, and scripts/verify/run-merge-gate.sh --fetch-stamps gets the stamps another Mac pushed.",
);

// A command that writes a check pass store, or null. Reading the store (cat, ls, git for-each-ref) and looking a pass up
// (check-stamps.js lookup) stay allowed. The guard is lexical: a path built from variables at run time
// (n=parentodo-replay; ... .git/$n-cache/x) is beyond it. The runners make such a forgery visible instead: a replay
// hit names the run, commit and writer log it came from (lib/replay-cache.sh).
function checkPassStore(program, args) {
  const name = program.split("/").pop().toLowerCase();
  if (name === "push-std.sh") return checkPassStore("git", pushStdArgs(args));
  // A cd into a store makes every later write there a bare file name, in this call or the next.
  if (name === "cd" || name === "pushd") return args.some((a) => storeTarget(a)) ? forgedPass() : null;
  // node and a "#!/usr/bin/env node" file both run without the .js in the name.
  if (/^check-stamps(\.js)?$/.test(name)) return args[0] === "record" ? forgedPass() : null;
  if (/^merge-gate(\.js)?$/.test(name)) return args.includes("--record") ? forgedPass() : null;
  if (name === "node") {
    const at = args.findIndex((a) => /^(-e|-p|--eval|--print)(=|$)/.test(a));
    const script = at === -1 ? "" : args[at].includes("=") ? args[at].split("=").slice(1).join("=") : args[at + 1] || "";
    return /check-stamps|merge-gate|gate-stamp/.test(script) || inPassStore(script) ? forgedPass() : null;
  }
  if (writesFile("", args, writesStore)) return forgedPass();
  if (name === "git") {
    const at = firstPositional(args, GIT_VALUE_FLAGS);
    const rest = args.slice(at + 1);
    if (args[at] === "update-ref" && rest.includes("--stdin")) return forgedPass();
    // fast-import writes any ref from its stream; mktag and hash-object -t tag write the tag a stamp ref points at.
    if (args[at] === "fast-import" || args[at] === "mktag") return forgedPass();
    if (args[at] === "hash-object" && rest.some((a, i) => a === "-ttag" || (a === "-t" && rest[i + 1] === "tag"))) return forgedPass();
    if (/^(fetch|pull|push)$/.test(args[at]) && rest.some(coversStamps)) return forgedPass();
    return REF_WRITING_GIT.has(args[at]) && rest.some((a) => PASS_STORE.test(a)) ? forgedPass() : null;
  }
  if (EXTRACTORS.has(name)) return args.some((a) => writesStore(a) || GIT_DIR_ROOT.test(a)) ? forgedPass() : null;
  return writesFile(name, args, (a) => writesStore(a) || GIT_DIR_ROOT.test(a)) ? forgedPass() : null;
}

// True when a command runs a build or check runner (directly, through bash, node or buildslot).
function runsBuildRunner(program, args) {
  return [program, ...args.slice(0, 3)].some((word) => BUILD_RUNNERS.has(String(word).split("/").pop()));
}

const inPassStore = (word) => PASS_STORE.test(word) || PACKED_REFS.test(word);
// A path a command writes that is a pass store: one storeTarget() finds, or packed-refs.
const writesStore = (word) => storeTarget(word) || PACKED_REFS.test(word);

// A refspec whose target is a pattern that takes in refs/gates without naming it: refs/*:refs/*, x:refs/g*.
function coversStamps(spec) {
  const target = spec.includes(":") ? spec.slice(spec.lastIndexOf(":") + 1) : "";
  const star = target.indexOf("*");
  return star !== -1 && "refs/gates/".startsWith(target.slice(0, star).toLowerCase());
}

// True when a redirect of the command writes a file that hits, or the program is a file writer that names one.
function writesFile(name, args, hits) {
  for (let i = 0; i < args.length; i++) {
    const redirect = REDIRECT.exec(args[i]);
    if (redirect && hits(args[i].length > redirect[0].length ? args[i].slice(redirect[0].length) : args[i + 1] || "")) return true;
  }
  return FILE_WRITERS.has(name) && args.some(hits);
}

// An absolute path word as a pattern over whole paths, the way zsh and bash expand it: * and ? stay inside one path
// part, **/ spans parts, {a,b} lists. ^, # and ~ are operators of zsh's extended_glob, which this does not model: after
// the first path part the rest of the word then matches anything. In the first part they are plain characters, so that
// an awk or sed pattern such as /^[a-z]/ is not read as a glob of every path. ( | ) are plain too: splitCommands ends a
// command at an unquoted one, so a word that holds them was quoted and the shell does not expand it.
function globPattern(word) {
  let out = "";
  let braces = 0;
  const firstPartEnd = word.indexOf("/", 1);
  for (let i = 0; i < word.length; i++) {
    const c = word[i];
    const close = c === "[" ? word.indexOf("]", i + 2) : -1;
    if (word.startsWith("**/", i)) { out += "(?:.*/)?"; i += 2; }
    else if (c === "*") out += "[^/]*";
    else if (c === "?") out += "[^/]";
    else if (close !== -1) {
      out += "[" + word.slice(i + 1, close).replace(/^[!^]/, "^").replace(/[\\\]]/g, "\\$&") + "]";
      i = close;
    } else if (c === "{") { braces++; out += "(?:"; }
    else if (c === "}" && braces) { braces--; out += ")"; }
    else if (c === "," && braces) out += "|";
    else if ("^#~".includes(c) && firstPartEnd !== -1 && i > firstPartEnd) return new RegExp("^" + out + ")".repeat(braces) + ".*$", "i");
    else out += c.replace(/[.+$\\[\](){}|^]/g, "\\$&");
  }
  return new RegExp("^" + out + ")".repeat(braces) + "$", "i");
}

// True for a word that names the dev/build lock file, or that is an absolute path whose glob can expand to it.
// The path is also read the way the kernel resolves it (., .., //), and with ~ as the home folder. A glob with no
// absolute path in front (cd /tmp && rm *.lock) is not seen.
function namesDevLock(word) {
  if (DEV_LOCK_FILE.test(word)) return true;
  // VAR=path and --flag=path hold a path too.
  let file = word.replace(/^(-[^=/]*|[A-Za-z_][A-Za-z0-9_]*)=/, "");
  if (!/[*?[{]/.test(file)) return false;
  // ~user is a home folder this cannot name.
  if (/^~[^/]/.test(file)) return true;
  if (file.startsWith("~/")) file = os.homedir() + file.slice(1);
  if (!file.startsWith("/")) return false;
  return [file.replace(/\/{2,}/g, "/"), path.posix.normalize(file)].some((form) => {
    const pattern = globPattern(form);
    return DEV_LOCK_PATHS.some((lock) => pattern.test(lock));
  });
}

// A command that can remove or rewrite the dev/build lock file, or null: a redirect into
// the file, or any word that names it when the program is not one that only reads.
// assigns: the VAR=value words in front of the program.
function checkDevLock(program, args, assigns) {
  const name = program.split("/").pop();
  const reads = DEV_LOCK_READERS.has(name) && !writesFile("", args, namesDevLock);
  if (reads || ![...assigns, ...args].some(namesDevLock)) return null;
  return refusal(
    "DEV-LOCK-TAMPER",
    "this command names the dev/build lock file (or a glob that the shell can expand to it) and can remove or rewrite it; its holder then keeps a lock on a file no path names, and the next push runs beside it",
    "Fix: leave the file alone, and name other files more narrowly than a glob over /tmp. To look at the lock use cat, ls, stat, test, [, head, tail, lsof or fuser. The kernel frees the lock when its last holder exits. scripts/build/gate-running.sh shows a running gate, and scripts/build/push-std.sh prints who holds the lock while it waits.",
  );
}

const ownSetting = (what) => refusal(
  "DEV-LOCK-TAMPER",
  what + ", a setting of the dev/build lock or the merge gate: with a lock of its own a push runs beside a merge gate, and with a pass of its own a build starts beside one",
  "Fix: run the command without it. scripts/build/push-std.sh waits for the lock and prints who holds it, and a heavy job starts once scripts/build/gate-running.sh exits 1. Only tests set these, inside node. To run every check again, PARENTODO_GATE_NO_CACHE=1 is allowed.",
);

function checkLockSetting(wordsThroughProgram, program, args, world) {
  const plain = (word) => word.replace(ALLOWED_NO_CACHE, "");
  const named = (word) => (new RegExp(LOCK_OR_GATE_SETTING).exec(plain(word).replace(READS_SETTING, "")) || [])[0];
  const assigned = (word) => (SETS_SETTING.exec(plain(word)) || [])[1];
  const byWord = [...wordsThroughProgram, ...args].map((word) => (DEFAULTS_SETTING.exec(plain(word)) || [])[1]).find(Boolean) || wordsThroughProgram.map(assigned).find(Boolean) ||
    (new RegExp("^" + LOCK_OR_GATE_SETTING + "$").exec(program) || [])[0];
  if (byWord) return ownSetting("this command sets " + byWord);
  if (Object.hasOwn(NAME_SETTERS, program)) {
    const set = NAME_SETTERS[program](args).map(PRINTS_WITH_P.has(program) && args.includes("-p") ? assigned : named).find(Boolean);
    if (set) return ownSetting("'" + program + "' sets or exports " + set);
  }
  if ((program === "." || program === "source") && args[0]) {
    const set = SET_IN_FILE.exec(plain(world.read(path.resolve(world.dir || ".", args[0])) || ""));
    if (set) return ownSetting("the sourced file " + args[0] + " sets " + (set[1] || set[2]));
  }
  return null;
}

function checkLockInternals(program, args, assigns) {
  const file = (word) => LOCK_INTERNAL_FILE.test(word || "");
  const byHand = assigns.some((word) => LOCK_INTERNAL_WORD.test(word)) || LOCK_FUNCTION.test(program) || file(program) ||
    (/^(\.|source)$/.test(program) && file(args[0])) || (program === "perl" && !args.includes("-c") && args.some(file));
  if (!byHand) return null;
  return refusal(
    "DEV-LOCK-TAMPER",
    "this runs the inside of the dev/build lock by hand (scripts/build/lib/flock-unit.sh, its lock_ functions, or the session holder), which takes a lock or a session membership that no push, gate or landing stands behind",
    "Fix: push with scripts/build/push-std.sh, run a gate with scripts/verify/run-merge-gate.sh, and hold a landing with scripts/build/gate-hold.sh start <label>; scripts/build/gate-hold.sh status and scripts/build/gate-running.sh show the lock. To read the files use cat or grep.",
  );
}

const leadBranch = (word) => (LEAD_BRANCH.test(word || "") ? word : undefined);
const forceCreated = (flags) => ({ rest }) => rest.map((arg, i) => (flags.includes(arg) ? leadBranch(rest[i + 1]) : undefined)).find(Boolean);
const fetchedInto = ({ words }) => words.slice(1).filter((spec) => spec.includes(":")).map((spec) => spec.slice(spec.lastIndexOf(":") + 1)).find(leadBranch);
// The lead branch that is checked out where the reset runs, unless the reset names no commit, HEAD, or a commit behind HEAD.
function resetForward({ rest, dir, git }) {
  const on = git(dir, ["symbolic-ref", "--short", "-q", "HEAD"]);
  const end = rest.indexOf("--") === -1 ? rest.length : rest.indexOf("--");
  const target = rest.slice(0, end).find((arg) => !arg.startsWith("-"));
  const goesBack = !target || target === "HEAD" || git(dir, ["merge-base", "--is-ancestor", target, "HEAD"]).status === 0;
  return on.status === 0 && !goesBack ? leadBranch(on.stdout.trim()) : undefined;
}
// Per git subcommand: the local dev/build or main that the command moves, or undefined.
const MOVES_LEAD_BRANCH = {
  "update-ref": ({ rest }) => leadBranch(rest.filter((arg, i) => !arg.startsWith("-") && rest[i - 1] !== "-m").slice(0, 1).find((word) => /^refs\//i.test(word))),
  branch: ({ words, has }) => {
    if (has("dD", "--delete") || has("mM", "--move")) return words.find(leadBranch);
    if (has("cC", "--copy")) return leadBranch(words[words.length - 1]);
    return has("f", "--force") ? leadBranch(words[0]) : undefined;
  },
  checkout: forceCreated(["-B"]),
  switch: forceCreated(["-C", "--force-create"]),
  worktree: forceCreated(["-B"]),
  fetch: fetchedInto,
  pull: fetchedInto,
  reset: resetForward,
};

function checkLeadBranch(args, world, assigns) {
  const at = firstPositional(args, GIT_VALUE_FLAGS);
  if (!Object.hasOwn(MOVES_LEAD_BRANCH, args[at] || "")) return null;
  const rest = args.slice(at + 1);
  const globals = args.slice(0, at);
  const folder = globals.indexOf("-C");
  const gitDir = [globals[globals.indexOf("--git-dir") + 1 || -1], ...[...globals, ...assigns].map((word) => (/^(--git-dir|GIT_DIR)=(.+)$/.exec(word) || [])[2])].find(Boolean);
  const moved = MOVES_LEAD_BRANCH[args[at]]({
    rest,
    words: rest.filter((arg) => !arg.startsWith("-")),
    has: (letters, long) => rest.some((arg) => arg === long || (/^-[A-Za-z]+$/.test(arg) && [...letters].some((letter) => arg.includes(letter)))),
    dir: path.resolve(world.dir || ".", folder === -1 ? "." : args[folder + 1]),
    git: (dir, query) => world.git(dir, [...(gitDir ? ["--git-dir", gitDir] : []), ...query]),
  });
  if (!moved) return null;
  return refusal(
    "LEAD-BRANCH-MOVE",
    "this moves the local branch " + moved.replace(/^(refs\/)?heads\//i, "") + " by hand, and the lead's push sends the commit that branch names: what lands would no longer be the commit a gate passed",
    "Fix: leave the local dev/build and main to the landing. To read the newest dev/build run git fetch origin and use origin/dev/build (git merge origin/dev/build); to branch from it run git switch -c <type>/<name> origin/dev/build. In the land worktree a merge moves the branch forward, and git reset --keep HEAD^ takes back an unpushed merge.",
  );
}

// The words of a pkill or killall command that are no flag and no flag value, and its flags.
function killWords(args, valueFlags) {
  const flags = [];
  const words = [];
  for (let i = 0; i < args.length; i++) {
    if (!args[i].startsWith("-")) words.push(args[i]);
    else {
      flags.push(args[i]);
      if (valueFlags.has(args[i])) i++;
    }
  }
  return { flags, words, letters: flags.filter((flag) => /^-[a-z]+$/.test(flag)).join("") };
}

// A kill, pkill or killall that can stop the holder of a gate session, or null. The holder keeps the dev/build lock of
// a landing; stopped, it frees the lock between two gate runs, or under a running one (SIGKILL).
// session(): the holder of the session that runs now as { pid, name, args }, or null (sessionHolder in agent-command-policy.js).
// pgrep: the argument lists of the pgrep commands whose output this command gets ("kill $(pgrep -f x)").
function checkHolderKill(program, args, session, pgrep = []) {
  const name = program.split("/").pop();
  if (!/^(kill|pkill|killall)$/.test(name)) return null;
  const holder = session();
  const matches = (pattern, texts, { exact, anyCase }) => {
    let regex;
    try {
      regex = new RegExp(exact ? "^(?:" + pattern + ")$" : pattern, anyCase ? "i" : "");
    } catch {
      return true;
    }
    return texts.some((text) => text && regex.test(text));
  };
  const byPattern = (patternArgs) => {
    const { flags, words, letters } = killWords(patternArgs, PKILL_VALUE_FLAGS);
    const texts = letters.includes("f") ? [HOLDER_ARGS, holder && holder.args] : [HOLDER_NAME, holder && holder.name];
    return letters.includes("v") || words.some((word) => matches(word, texts, { exact: flags.includes("-x"), anyCase: letters.includes("i") }));
  };
  let stops;
  if (name === "kill") stops = (holder && args.some((arg) => /^-?\d+$/.test(arg) && Math.abs(Number(arg)) === holder.pid)) || pgrep.some(byPattern);
  else if (name === "pkill") stops = byPattern(args);
  else {
    const { flags, words } = killWords(args, KILLALL_VALUE_FLAGS);
    const names = [HOLDER_NAME, holder && holder.name];
    stops = words.some((word) => (flags.includes("-m") ? matches(word, names, {}) : names.includes(word)));
  }
  if (!stops) return null;
  return refusal(
    "DEV-LOCK-TAMPER",
    "this can stop the holder of a gate session (scripts/build/gate-hold.sh start), which holds the dev/build lock of a landing until GATE DONE; without it the lock is free between two gate runs, and other lanes push and start builds there",
    "Fix: end the session from its worktree with scripts/build/gate-hold.sh done <label> (or abandon <label>); scripts/build/gate-hold.sh status shows the session and its worktree. To stop another process, name it by its own pid, or by a pattern that does not match 'perl' or the holder's command line.",
  );
}

function checkScript(program, args, command) {
  const name = program.toLowerCase();
  // push-std.sh runs "git push" with its arguments, so the same push rules judge it.
  if (name === "push-std.sh") return checkGit(pushStdArgs(args), command, { viaPushStd: true, lead: leadPush(args) });
  const dashed = /^git-(.+)$/.exec(name);
  if (dashed && (dashed[1] === "push" || HOOKLESS_PUSH.test(dashed[1]))) return checkGit([dashed[1], ...args], command);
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

module.exports = {
  refusal, hookSkip, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, DEV_LOCK_PATH, checkPassStore, forgedPass,
  runsBuildRunner, checkDevLock, checkLockSetting, checkLockInternals, checkLeadBranch, checkHolderKill,
};
