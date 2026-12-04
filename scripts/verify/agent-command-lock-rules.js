// The dev/build lock rules of the Bash guard (agent-command-policy.js): what a command may do to the lock of this Mac
// (scripts/build/lib/flock-unit.sh), the holder of a gate session, and the local dev/build and main. No rule looks for
// the lock's variables: none of them grants anything (PARENTODO_DEV_LOCK_PATH only adds the lock of a test).
// Each check returns a refusal or null.
"use strict";

const os = require("node:os");
const path = require("node:path");
const { firstPositional } = require("./agent-command-shell");
const { GIT_VALUE_FLAGS, refusal, writesFile } = require("./agent-command-rules");

const DEV_LOCK_FILE = /parentodo-dev-build/i;
// What a glob must not match: the lock and the member lock of a gate session, under both names of /tmp.
const DEV_LOCK_PATH = "/tmp/parentodo-dev-build.lock";
const DEV_LOCK_PATHS = ["", "/private"].flatMap((dir) => ["", ".session"].map((end) => dir + DEV_LOCK_PATH + end));
// The programs that only read a file they name. A list of the programs that remove or write one always lacks a name
// (grm, trash, srm, shred, tar --remove-files, node -e), so every program outside this list is refused the lock file.
const DEV_LOCK_READERS = new Set(["cat", "ls", "stat", "test", "[", "head", "tail", "lsof", "fuser"]);
const LOCK_INTERNAL_FILE = /(^|\/)(flock-unit\.sh|gate-hold-holder\.pl)$/;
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

// The folder that holds the lock (/tmp is a symlink to /private/tmp on this Mac), and its parents: removing or moving
// either folder, or one above it, takes the lock file with it, or breaks the path that names it.
const DEV_LOCK_DIRS = ["/tmp", "/private/tmp", "/private", "/"];
const DEV_LOCK_DIR_REMOVERS = new Set(["rm", "grm", "rmdir", "unlink", "srm", "shred", "trash", "trash-put"]);
const DEV_LOCK_DIR_MOVERS = new Set(["mv", "gmv"]);
const FIND_EXEC = new Set(["-exec", "-execdir", "-ok", "-okdir"]);
const FIND_NAME = new Set(["-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename", "-regex", "-iregex"]);
const SHELLS = /^(ba|da|z|k)?sh$/;
const LOCK_BASENAMES = ["parentodo-dev-build.lock", "parentodo-dev-build.lock.session"];

// True for a word that names the folder that holds the lock (or a parent of it), or an absolute glob that the shell
// can expand to one. The path is read the way the kernel resolves it (., .., //, a trailing /), and with ~ as home.
function namesDevLockDir(word) {
  let file = word.replace(/^(-[^=/]*|[A-Za-z_][A-Za-z0-9_]*)=/, "");
  if (file.startsWith("~/")) file = os.homedir() + file.slice(1);
  if (!file.startsWith("/")) return false;
  const literal = file.replace(/\/{2,}/g, "/");
  if (!/[*?[{]/.test(file)) return DEV_LOCK_DIRS.includes(path.posix.normalize(literal).replace(/(.)\/+$/, "$1"));
  return [literal, path.posix.normalize(literal)].some((form) => {
    const pattern = globPattern(form);
    return DEV_LOCK_DIRS.some((dir) => pattern.test(dir));
  });
}

// True when a delete over the lock's folder is narrowed by no -name or -path that could match a lock file. A -regex,
// an -o (which ORs in everything a sibling predicate excludes), or a predicate that names the lock leaves it open.
function findDeleteReachesLock(args) {
  if (args.includes("-o") || args.includes("-or")) return true;
  const patterns = args.flatMap((arg, i) => (FIND_NAME.has(arg) ? [[arg, args[i + 1] || ""]] : []));
  if (!patterns.length) return true;
  return patterns.some(([kind, pattern]) => /-i?regex$/.test(kind) || namesDevLock(pattern)
    || [...LOCK_BASENAMES, ...DEV_LOCK_PATHS].some((lock) => globPattern(pattern).test(lock)));
}

// True when a command removes or moves the folder that holds the lock. The target words are read per program: every
// positional word for a remover, every source (all but the last, unless -t names the target) for a mover, the roots of
// a find that deletes, and the archived words of a tar told to remove its inputs.
function removesDevLockDir(program, args) {
  const name = program.split("/").pop();
  const positionals = args.filter((arg) => arg !== "--" && !arg.startsWith("-"));
  if (/^(busybox|toybox)$/.test(name)) return removesDevLockDir(positionals[0] || "", positionals.slice(1));
  if (name === "gio") return (positionals[0] || "") === "trash" && positionals.slice(1).some(namesDevLockDir);
  if (DEV_LOCK_DIR_REMOVERS.has(name)) return positionals.some(namesDevLockDir);
  if (DEV_LOCK_DIR_MOVERS.has(name)) {
    // -t / --target-directory names the target, so no positional is a destination and every other word is a source.
    const at = args.findIndex((arg) => arg === "-t" || arg === "--target-directory");
    const targetGiven = at !== -1 || args.some((arg) => arg.startsWith("--target-directory="));
    const skip = at === -1 ? -1 : at + 1;
    const words = args.filter((arg, i) => arg !== "--" && !arg.startsWith("-") && i !== skip);
    const sources = targetGiven || words.length <= 1 ? words : words.slice(0, -1);
    return sources.some(namesDevLockDir);
  }
  if (name === "zip") return args.some((arg) => arg === "--move" || /^-[A-Za-z]*m[A-Za-z]*$/.test(arg)) && positionals.some(namesDevLockDir);
  if (name === "rsync") return args.includes("--remove-source-files") && positionals.slice(0, Math.max(positionals.length - 1, 0)).some(namesDevLockDir);
  if (/^(g?tar|bsdtar)$/.test(name)) return args.includes("--remove-files") && positionals.some(namesDevLockDir);
  if (name === "find") {
    // find accepts -H -L -P -E -X -d -s before its start points; a flag there is no start point, so it is skipped.
    const roots = [];
    for (const arg of args) {
      if (roots.length === 0 && arg.startsWith("-")) continue;
      if (arg === "(" || arg === "!" || arg === ")" || arg.startsWith("-")) break;
      roots.push(arg);
    }
    const rootReaches = roots.some(namesDevLockDir);
    // An -exec runs a command of its own, so its own words can name the folder or the lock file. A {} target reaches
    // what the predicates above it match, so it is narrowed like -delete.
    for (let i = 0; i < args.length; i++) {
      if (!FIND_EXEC.has(args[i])) continue;
      const words = [];
      for (let j = i + 1; j < args.length && args[j] !== ";" && args[j] !== "+"; j++) words.push(...args[j].split(/\s+/));
      const exe = (words[0] || "").split("/").pop();
      const removes = DEV_LOCK_DIR_REMOVERS.has(exe) || DEV_LOCK_DIR_MOVERS.has(exe) || SHELLS.test(exe) || /^(busybox|toybox)$/.test(exe);
      if (removes && words.some(namesDevLockDir)) return true;
      if (removes && rootReaches && words.some((word) => word.includes("{}")) && findDeleteReachesLock(args)) return true;
      if (!DEV_LOCK_READERS.has(exe) && words.some(namesDevLock)) return true;
    }
    return args.includes("-delete") && rootReaches && findDeleteReachesLock(args);
  }
  return false;
}

// A command that can remove or rewrite the dev/build lock file, or null: a redirect into
// the file, any word that names it when the program is not one that only reads, or a program that removes or moves
// the folder that holds it.
// assigns: the VAR=value words in front of the program.
function checkDevLock(program, args, assigns) {
  const name = program.split("/").pop();
  const removes = removesDevLockDir(program, args);
  if (removes) {
    return refusal(
      "DEV-LOCK-TAMPER",
      "this command removes or moves the folder that holds the dev/build lock (/tmp or /private/tmp), so its holder keeps a lock on a file no path names, and the next push runs beside it",
      "Fix: leave the lock's folder alone, and name the files to remove more narrowly than the folder or a glob over it. To look at the lock use cat, ls, stat, test, [, head, tail, lsof or fuser. The kernel frees the lock when its last holder exits. scripts/build/gate-running.sh shows a running gate, and scripts/build/push-std.sh prints who holds the lock while it waits.",
    );
  }
  const reads = DEV_LOCK_READERS.has(name) && !writesFile("", args, namesDevLock);
  if (reads || ![...assigns, ...args].some(namesDevLock)) return null;
  return refusal(
    "DEV-LOCK-TAMPER",
    "this command names the dev/build lock file (or a glob that the shell can expand to it) and can remove or rewrite it; its holder then keeps a lock on a file no path names, and the next push runs beside it",
    "Fix: leave the file alone, and name other files more narrowly than a glob over /tmp. To look at the lock use cat, ls, stat, test, [, head, tail, lsof or fuser. The kernel frees the lock when its last holder exits. scripts/build/gate-running.sh shows a running gate, and scripts/build/push-std.sh prints who holds the lock while it waits.",
  );
}

function checkLockInternals(program, args, assigns) {
  const file = (word) => LOCK_INTERNAL_FILE.test(word || "");
  const byHand = assigns.some((word) => LOCK_INTERNAL_WORD.test(word)) || LOCK_FUNCTION.test(program) || file(program) ||
    (/^(\.|source)$/.test(program) && file(args[0])) || (program === "perl" && !args.includes("-c") && args.some(file));
  if (!byHand) return null;
  return refusal(
    "DEV-LOCK-TAMPER",
    "this runs the inside of the dev/build lock by hand (scripts/build/lib/flock-unit.sh, its lock_ functions or the session holder), which takes a lock or a session membership that no push, gate or landing stands behind",
    "Fix: push with scripts/build/push-std.sh, run a gate with scripts/verify/run-merge-gate.sh, and hold a landing with scripts/build/gate-hold.sh start <label>; scripts/build/gate-hold.sh status and scripts/build/gate-running.sh show the lock. To read the files use cat or grep.",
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
module.exports = { DEV_LOCK_PATH, checkDevLock, checkLockInternals, checkLeadBranch, checkLeadRefFile, checkHolderKill };
