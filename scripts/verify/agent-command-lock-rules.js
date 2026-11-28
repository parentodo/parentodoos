// The dev/build lock rules of the Bash guard (agent-command-policy.js): what a command may do to the lock of this Mac
// (scripts/build/lib/flock-unit.sh), its settings, the holder of a gate session, and the local dev/build and main.
// Each check returns a refusal or null.
"use strict";

const os = require("node:os");
const path = require("node:path");
const { firstPositional } = require("./agent-command-shell");
const { GIT_VALUE_FLAGS, refusal, writesFile } = require("./agent-command-rules");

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
const LOCK_INTERNAL_FILE = /(^|\/)(flock-unit\.sh|gate-hold-holder\.pl|gate-hold-check\.sh)$/;
const LOCK_INTERNAL_WORD = /^(_lock_member|GATE_HOLD_MEMBER_LOCK)=/;
const LOCK_FUNCTION = /^_?lock_[a-z_]+$/;
// The holder of a gate session (scripts/build/lib/gate-hold-holder.pl) as pkill and killall see it when the guard
// cannot ask ps: its process name, and its command line without the worktree and the label.
const HOLDER_NAME = "perl";
const HOLDER_ARGS = "perl scripts/build/lib/gate-hold-holder.pl";
const PKILL_VALUE_FLAGS = new Set(["-F", "-G", "-P", "-U", "-c", "-g", "-t", "-u"]);
const KILLALL_VALUE_FLAGS = new Set(["-c", "-t", "-u"]);
// Any letter case: refs/heads/Dev/Build is the same loose file as refs/heads/dev/build on these volumes.
const LEAD_BRANCH = /^((refs\/)?heads\/)?(dev\/build|main)$/i;
const LEAD_REF_FILE = /(^|\/)refs\/heads\/(dev\/build|main)$/i;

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
    "this runs the inside of the dev/build lock by hand (scripts/build/lib/flock-unit.sh, its lock_ functions, the session holder, or the check that gives a heavy job its pass), which takes a lock, a session membership or a pass that no push, gate, landing or build stands behind",
    "Fix: push with scripts/build/push-std.sh, run a gate with scripts/verify/run-merge-gate.sh, and hold a landing with scripts/build/gate-hold.sh start <label>; scripts/build/gate-hold.sh status and scripts/build/gate-running.sh show the lock. A build or a check run asks for its own pass when it starts. To read the files use cat or grep.",
  );
}

const leadBranch = (word) => (LEAD_BRANCH.test(word || "") ? word : undefined);
const fullLeadRef = (word) => (/^refs\//i.test(word || "") ? leadBranch(word) : undefined);
const positionals = (rest) => rest.filter((arg, i) => !arg.startsWith("-") && rest[i - 1] !== "-m");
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
  "update-ref": ({ rest }) => fullLeadRef(positionals(rest)[0]),
  // With a second name it points the first at that branch. With one name it reads, and -d ends on a branch that is no link.
  "symbolic-ref": ({ rest }) => (positionals(rest).length > 1 ? fullLeadRef(positionals(rest)[0]) : undefined),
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
  return moved ? leadBranchMove(moved) : null;
}

function checkLeadRefFile(program, args) {
  return writesFile(program.split("/").pop(), args, (word) => LEAD_REF_FILE.test(word)) ? leadBranchMove("dev/build or main") : null;
}

function leadBranchMove(moved) {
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
module.exports = { DEV_LOCK_PATH, checkDevLock, checkLockSetting, checkLockInternals, checkLeadBranch, checkLeadRefFile, checkHolderKill };
