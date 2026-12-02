// Per-program rules for agent-command-policy.js: what xcodebuild, firebase, fastlane, git, gcloud and
// repo scripts may do. Each check gets the unwrapped arguments and returns a refusal or null.
"use strict";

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
// git config options that take a value, that write, and that only read; git takes any unambiguous prefix of a long option.
const CONFIG_VALUE_OPTIONS = ["--file", "--blob", "--type", "--default", "--comment", "--value"];
const CONFIG_WRITE_OPTIONS = ["--add", "--replace-all", "--unset", "--unset-all", "--rename-section", "--remove-section", "--edit"];
const CONFIG_READ_OPTIONS = ["--get", "--get-all", "--get-regexp", "--get-urlmatch", "--get-color", "--get-colorbool", "--list"];
// core.hooksPath, and the config files an include reads, which can set it.
const HOOK_SKIP_CONFIG_KEY = /^(core\.hookspath|include\.path|includeif\..*\.path)$/i;
const HOOK_SKIP_SECTION = /^(core|(include|includeif)(\..*)?)$/i;
const GIT_CONFIG_VALUE_FLAGS = new Set(["-f", "--file", "--blob", "--type", "--default", "--comment", "--value"]);
// Keys that make git run a command, read another attribute file, or rewrite or hide checked-out bytes.
// A section name is case-insensitive, a subsection (the <name> part) case-sensitive; ".*" takes any subsection.
const TRUST_KEY = /^(filter\..*\.(smudge|clean|process|required)|core\.(fsmonitor|attributesfile|worktree)|attr\.tree|diff\..*\.textconv)$/i;
const TRUST_SECTION = /^(filter|attr|diff)(\.|$)/i;
// The git config files a lane can reach, by path, after $HOME and $XDG_CONFIG_HOME are spelled ~ and ~/.config.
const CONFIG_FILE = /(^|\/)(\.gitconfig|\.config\/git\/config|etc\/gitconfig|\.git\/(config|config\.worktree|worktrees\/[^/]+\/config\.worktree))$/;
const CONFIG_FILE_SAMPLES = [".gitconfig", "~/.gitconfig", "~/.config/git/config", "/etc/gitconfig", ".git/config", "x/.git/config", ".git/config.worktree", ".git/worktrees/w/config.worktree"];
const FILE_PRINTERS = new Set(["cat", "less", "more", "head", "tail", "grep", "egrep", "fgrep", "rg", "awk", "gawk", "sed", "bat", "batcat", "tac", "nl", "strings", "xxd", "od", "hexdump", "view"]);
// Programs whose first word is a pattern or a script, not a file, unless -e or -f gives it.
const PATTERN_FIRST = new Set(["grep", "egrep", "fgrep", "rg", "awk", "gawk", "sed"]);
const GSUTIL_VALUE_FLAGS = new Set(["-o", "-h", "-u"]);
const LIVE_DATA_WORD = /\b(delete|import|restore|remove|rm)\b/;
const DATA_SCRIPT = /(^|\/)(migrate|backfill|delete)-[A-Za-z0-9-]+\.js$/;
// The pass stores: refs/parentodo-checks (check-stamps.js); in <git dir> the files parentodo-gate-rows,
// parentodo-checked-trees, parentodo-replay-cache (lib/replay-cache.sh) and the parentodo-render-suites.<group>.stamp
// files (lib/render-skip.sh); the nightly verdict last-verdict.txt (scripts/build/nightly-replays-job.sh), where a
// PASS written by hand would hide a real FAIL from nightly-status.sh; and the merge-gate stamps refs/gates
// (merge-gate.js) with the first line of the tag a stamp ref points at (parentodo-gate-record, lib/gate-stamp.js). The
// runners write them from their own processes after a check, a suite or a gate passed; a shell command that writes them
// forges a pass. A fetch writes refs too, so stamps from another Mac come in through fetch-gate-stamps.sh.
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
// Senders and receivers of a push that run no pre-push hook.
const HOOKLESS_PUSH = /^(send-pack|receive-pack|remote-[a-z0-9+-]+)$/;
const PUSH_WORD = /(^|[^A-Za-z0-9.-])(push|send-pack)($|[^A-Za-z0-9.-])/;
const REDIRECT = /^((\d*|&)>{1,2}\|?|\d*<>)/;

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

const configTrust = (what) =>
  refusal(
    "GIT-CONFIG-TRUST",
    what + " can make git run a command, read another config or attribute file, or rewrite or hide checked-out files, " +
      "so the checks would no longer see what a commit holds",
    "Fix: leave filter.*, include.path, includeIf.*, core.fsmonitor, core.attributesFile, core.worktree, attr.tree and diff.*.textconv alone, " +
      "drop --attr-source and --work-tree, and set no HOME, XDG_CONFIG_HOME or GIT_WORK_TREE for a command (isolate a temp repo with " +
      "GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1); a lane needs none of them. If one is set, ask the owner to remove it.",
  );

const hookSkip = (what) =>
  refusal("GIT-HOOK-SKIP", what + " skips the git hooks, which are the only checks between a lane and dev/build", HOOK_SKIP_FIX);

// git accepts any unambiguous prefix of a long option; "--no-ve" would also match --no-verbose.
const isNoVerify = (arg) => arg.length >= "--no-ver".length && "--no-verify".startsWith(arg);

// The long option a flag spells out of the given ones (git takes a prefix of three or more characters), or "".
const optionOf = (flag, options) => {
  const name = flag.split("=")[0];
  return name.length >= 3 ? options.find((option) => option.startsWith(name)) || "" : "";
};
// The letters of a short option cluster up to one that takes a value ("-zl" -> "zl", "-fx" -> "f").
const shortLetters = (flag) => (/^-[A-Za-z]+$/.test(flag) ? flag.slice(1).replace(/(?<=[ft]).*$/, "") : "");
// True when git takes the next word as this option's value ("-f x", "-zf x", "--comm x"), so that word is no option.
const takesValue = (flag) => !flag.includes("=") && (/^-[A-Za-z]*[ft]$/.test(flag) || optionOf(flag, CONFIG_VALUE_OPTIONS) !== "");

// What a git config command does: "read", "edit" (an editor that may set any key), "section" (renames or removes the
// sections in words) or "write" (sets or unsets the keys in words). It fails closed: words holds every word that is
// no option, option values included, so an option the reader does not know cannot move the key out of sight. Like git,
// it reads no option after the first word that is not the subcommand: "git config core.hooksPath -x" sets "-x".
function configAction(args) {
  const words = [];
  const flags = [];
  let positional = 0;
  const verb = /^(set|unset|get|list|rename-section|remove-section|edit)$/.test(args[0] || "") ? args[0] : "";
  for (let i = 0, options = true; i < args.length; i++) {
    if (options && args[i] === "--") options = false;
    else if (options && args[i].startsWith("-") && args[i] !== "-") {
      flags.push(args[i]);
      if (takesValue(args[i]) && i + 1 < args.length) words.push(args[++i]);
    } else {
      words.push(args[i]);
      positional++;
      if (i > 0 || !verb) options = false;
    }
  }
  const written = flags.map((f) => optionOf(f, CONFIG_WRITE_OPTIONS)).filter(Boolean);
  const as = (action) => ({ action, words, flags, verb });
  if (verb === "edit" || written.includes("--edit") || flags.some((f) => shortLetters(f).includes("e"))) return as("edit");
  if (/section$/.test(verb) || written.some((option) => /section$/.test(option))) return as("section");
  if (verb === "get" || verb === "list") return as("read");
  const reads = flags.some((f) => optionOf(f, CONFIG_READ_OPTIONS) || shortLetters(f).includes("l"));
  if (!verb && !written.length && reads) return as("read");
  return as(verb || written.length || positional > 1 ? "write" : "read");
}

// True when a git config command prints the values of many keys: a list, a regexp or a URL match, without --name-only
// (the last of --name-only and --no-name-only wins). One named key (--get, get) prints one value and stays allowed.
function printsConfigValues(args) {
  const { flags, verb } = configAction(args);
  const spells = (flag, option, shortest) => flag.split("=")[0].length >= shortest && option.startsWith(flag.split("=")[0]);
  let nameOnly = false;
  for (const flag of flags) {
    if (spells(flag, "--name-only", 6)) nameOnly = true;
    else if (spells(flag, "--no-name-only", 9)) nameOnly = false;
  }
  const many = verb === "list" ||
    (verb === "get" && flags.some((f) => spells(f, "--regexp", 5) || spells(f, "--url", 5))) ||
    (!verb && flags.some((f) => /^--(list|get-regexp|get-urlmatch)$/.test(optionOf(f, CONFIG_READ_OPTIONS)) || shortLetters(f).includes("l")));
  return many && !nameOnly;
}

// dev/build's reading of a hook-skip write, kept beside configAction so the merge drops none of its refusals: it also
// refuses a hook-skip key with a second word behind a read option ("git config --get include.path x").
function writesHookSkipConfig(args) {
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
  if (/section$/.test(verb) || flags.some((f) => /^--(remove|rename)-section$/.test(f))) {
    const to = verb ? words[2] : words[1];
    return /^core$/i.test(key || "") || /^(core|include|includeif\..+)$/i.test(to || "");
  }
  if (!HOOK_SKIP_CONFIG_KEY.test(key || "")) return false;
  if (verb === "set" || verb === "unset") return true;
  if (verb) return false;
  return words.length > 1 || flags.some((f) => /^--(unset|unset-all|add|replace-all)$/.test(f));
}

// The refusal for a "<key>[=<value>]" a git command line sets (-c, --config-env, clone -c), or null. --config-env
// ends the key at its last "=", -c at its first.
function configSetting(spelled, key) {
  if (HOOK_SKIP_CONFIG_KEY.test(key)) return hookSkip("'" + spelled + "'");
  return TRUST_KEY.test(key) ? configTrust("'" + spelled + "'") : null;
}

// The refusal for --work-tree or --attr-source, or null. It is checked after the rule of the action itself, so
// "git --work-tree=... push" names the raw push and "git --work-tree=... reset --hard dev/build" names the branch move.
function gitWorkTreeRefusal(args) {
  for (const arg of args) {
    const option = arg.split("=")[0];
    if (option === "--work-tree") return configTrust("'git " + arg + "' (it points git, and the clean-tree checks, at another folder)");
    if (option === "--attr-source") return configTrust("'git " + arg + "' (it reads the attributes of another tree)");
  }
  return null;
}

// The refusal for a git command that skips the hooks, or null.
function skipsHooks(args, at) {
  for (let i = 0; i < at; i++) {
    const option = args[i].split("=")[0];
    if (option === "--work-tree" || option === "--attr-source") continue;  // gitWorkTreeRefusal, after the action rules
    if (option !== "-c" && option !== "--config-env") continue;
    const value = args[i].includes("=") ? args[i].slice(args[i].indexOf("=") + 1) : args[i + 1] || "";
    const cut = option === "-c" ? value.indexOf("=") : value.lastIndexOf("=");
    const refused = configSetting("git " + option + " " + value, cut === -1 ? value : value.slice(0, cut));
    if (refused) return refused;
  }
  const sub = args[at];
  const rest = args.slice(at + 1);
  const end = rest.indexOf("--") === -1 ? rest.length : rest.indexOf("--");
  // clone -c K=V, --config K=V, --conf=K=V, and a stuck "-cK=V" or "-qcK=V". No other short clone option is a "c", so
  // a stuck key starts after the first one.
  for (let i = 0; sub === "clone" && i < end; i++) {
    const arg = rest[i];
    const values = [arg, arg.replace(/^--[a-z-]+=/, "")];
    if (/^-[A-Za-z]/.test(arg) && arg.includes("c")) values.push(arg.slice(arg.indexOf("c") + 1));
    for (const value of values) {
      const refused = configSetting("git clone " + arg, value.split("=")[0]);
      if (refused) return refused;
    }
  }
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
  if (sub !== "config") return null;
  const { action, words } = configAction(rest);
  const hits = (keyRe, sectionRe) => (action === "section" ? words.some((w) => sectionRe.test(w)) : action === "write" && words.some((w) => keyRe.test(w)));
  if (writesHookSkipConfig(rest) || hits(HOOK_SKIP_CONFIG_KEY, HOOK_SKIP_SECTION)) {
    return refusal(
      "GIT-HOOK-SKIP",
      "changing core.hooksPath, or an include.path or includeIf.*.path that can set it, turns off the git hooks, which are the only checks between a lane and dev/build",
      "Fix: leave core.hooksPath alone; run scripts/install-git-hooks.sh to set it back. If a check fails, apply its Fix line instead.",
    );
  }
  if (action === "edit") return configTrust("'git config' in an editor (it may set any key)");
  return hits(TRUST_KEY, TRUST_SECTION) ? configTrust("'git config " + rest.join(" ") + "'") : null;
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
  "a check pass or a merge-gate record written by hand makes a red check print 'already passed' and lets an ungated tree land; only run-checks.sh and gate-runner.js record a pass, after the check or the gate ran green",
  "Fix: run the check: scripts/verify/run-checks.sh --commit HEAD (or --staged, --all); it records the pass itself. To make a check run again, set PARENTODO_GATE_NO_CACHE=1. " +
    "For a merge-gate record run scripts/verify/run-merge-gate.sh: --push sends its record to origin, and scripts/verify/fetch-gate-stamps.sh gets the records another Mac pushed.",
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
    const forged = /check-stamps|merge-gate|gate-stamp/.test(script) || inPassStore(script) ? forgedPass() : null;
    if (forged) return forged;
  }
  if (writesFile("", args, writesStore)) return forgedPass();
  if (name === "git") {
    const at = firstPositional(args, GIT_VALUE_FLAGS);
    const rest = args.slice(at + 1);
    if (args[at] === "update-ref" && rest.includes("--stdin")) return forgedPass();
    // fast-import writes any ref from its stream; mktag and hash-object -t tag write the tag a stamp ref points at.
    if (args[at] === "fast-import" || args[at] === "mktag") return forgedPass();
    if (args[at] === "hash-object" && rest.some((a, i) => a === "-ttag" || (a === "-t" && rest[i + 1] === "tag"))) return forgedPass();
    // A fetch, pull or push refspec whose target pattern takes in refs/gates without naming it (refs/*:refs/*, x:refs/g*).
    const patterns = /^(fetch|pull|push)$/.test(args[at]) ? rest.map(targetPrefix).filter((prefix) => prefix !== null) : [];
    return patterns.some((prefix) => "refs/gates/".startsWith(prefix)) || (REF_WRITING_GIT.has(args[at]) && rest.some((a) => PASS_STORE.test(a))) ? forgedPass() : null;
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

// The target of a refspec up to its first *, in lower case, or null when the target is no pattern: refs/*:refs/* gives
// "refs/", x:refs/g* gives "refs/g".
function targetPrefix(spec) {
  const target = spec.includes(":") ? spec.slice(spec.lastIndexOf(":") + 1) : "";
  const star = target.indexOf("*");
  return star === -1 ? null : target.slice(0, star).toLowerCase();
}

// True when a redirect of the command writes a file that hits, or the program is a file writer that names one.
function writesFile(name, args, hits) {
  for (let i = 0; i < args.length; i++) {
    const redirect = REDIRECT.exec(args[i]);
    if (redirect && hits(args[i].length > redirect[0].length ? args[i].slice(redirect[0].length) : args[i + 1] || "")) return true;
  }
  return FILE_WRITERS.has(name) && args.some(hits);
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

// True when a word names a git config file, by its path or by a glob that would expand to one and to no ordinary name.
function namesConfigFile(word) {
  const path = word.replace(/^(\$HOME|\$\{HOME\})(?=\/)/, "~").replace(/^(\$XDG_CONFIG_HOME|\$\{XDG_CONFIG_HOME\})(?=\/)/, "~/.config").replace(/\/+/g, "/");
  if (CONFIG_FILE.test(path)) return true;
  const glob = /[*?[]/.test(path) ? globRegex(path) : null;
  return glob !== null && CONFIG_FILE_SAMPLES.some((name) => glob.test(name)) && !ORDINARY_NAMES.some((name) => glob.test(name));
}

// A command that prints whole git config values, or null: git config with a list, regexp or URL match and no
// --name-only, git var -l, a file printer or an input redirect on a git config file.
function checkConfigPrint(program, args, redirects) {
  const name = program.split("/").pop();
  let prints = false;
  if (name === "git") {
    const at = firstPositional(args, GIT_VALUE_FLAGS);
    const rest = args.slice(at + 1);
    prints = (args[at] === "config" && printsConfigValues(rest)) || (args[at] === "var" && rest.includes("-l"));
  } else {
    const pattern = PATTERN_FIRST.has(name) && !args.some((a) => /^(-[A-Za-z]*[ef]|--(regexp|file|expression)(=|$))/.test(a))
      ? args.findIndex((a) => !a.startsWith("-")) : -1;
    const files = FILE_PRINTERS.has(name) ? args.filter((_, i) => i !== pattern) : [];
    const read = redirects.filter((r) => /^\d*<(?![<>(&])/.test(r)).map((r) => r.replace(/^\d*</, ""));
    prints = [...files, ...read].some(namesConfigFile);
  }
  return prints
    ? refusal(
      "CONFIG-VALUES-PRINT",
      "this prints whole git config values, and a config can hold a token (a url.*.insteadOf with a password, an http.extraHeader)",
      "Fix: use --name-only; read one key with git config --get <key> only when it holds no secret.",
    )
    : null;
}

module.exports = {
  refusal, hookSkip, configTrust, checkXcodebuild, checkFirebase, checkFastlane, checkGit, checkGcloud, checkScript, checkPassStore, gitWorkTreeRefusal,
  checkConfigPrint, forgedPass, runsBuildRunner, writesFile, GIT_VALUE_FLAGS,
};
