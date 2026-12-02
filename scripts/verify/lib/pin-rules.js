"use strict";
// What each command a check runs may do: ALLOW names the commands that run no repo file outside the walk, with a
// refusal form for the ones that can (pin-walk.js applies it), and the node option lists the walk reads node lines by.
const W = (why, unless) => ({ why, unless });
// plutil rewrites its input in place for -convert, -insert, -replace, -remove and a non-raw -extract unless -o - sends
// the result to stdout (measured on the M4); -create, -o <path> and -e write files too.
function plutilWrites(args, ctx, site) {
  const literal = site.literal || [];
  if (!site.args) return true;
  // A word that is not a literal passes only as the last operand, the file, and only in a form that stays one word.
  const oneWord = site.js ? /^[A-Za-z_][\w.]*(?:\([^`]*\))?$/ : /^"[^"$`\\{}[\]]*\$(?:[A-Za-z_]\w*|\{[A-Za-z_]\w*\})[^"$`\\{}[\]]*"$/;
  if (args.some((a, k) => (literal[k] ? !site.js && /\{[^}]*(?:,|\.\.)[^}]*\}/.test(a) : k < args.length - 1 || !oneWord.test(a)))) return true;
  let out = null, convert = false, format = "raw";
  for (let k = 0; k < args.length; k++) {
    const a = args[k];
    if (a === "-o") out = args[++k];
    else if (a === "-convert") { convert = true; k++; }
    else if (a === "-extract") { format = args[k + 2]; k += 2; }
    else if (a === "-type") k++;
    else if (/^-/.test(a) && !/^-(?:lint|p|help|s|r|n)$/.test(a)) return true;
  }
  return out !== null ? out !== "-" : convert || format !== "raw";
}
const has = (re) => (args) => args.some((a) => re.test(a));
// git runs a program it names: rebase --exec and bisect run take a command, --upload-pack names one, and a
// core.fsmonitor in the config (set with -c, -cNAME, --config-env or git config) is run by git status. A value of
// false (or git's other false spellings) only disables it, and `git config core.fsmonitor` with no value reads it.
const FSMONITOR = /^core\.fsmonitor(?:=(.*))?$/i;
const GIT_VALUE_FLAGS = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--attr-source", "--exec-path"]);
const fsmonitorRuns = (word) => {
  const m = FSMONITOR.exec(word || "");
  return Boolean(m) && !/^(?:false|no|off|0)$/i.test(m[1] || "");
};
function fsmonitorEnv(args, end) {
  for (let i = 0; i < end; i++) {
    const a = args[i];
    if ((a === "-c" || a === "--config-env") && fsmonitorRuns(args[i + 1])) return true;
    if (/^-c./.test(a) && fsmonitorRuns(a.slice(2))) return true;
    if (/^--config-env=/.test(a) && fsmonitorRuns(a.slice("--config-env=".length))) return true;
  }
  return false;
}
function gitRunsAProgram(args) {
  let at = 0;
  while (at < args.length && args[at].startsWith("-")) at += GIT_VALUE_FLAGS.has(args[at]) ? 2 : 1;
  const sub = args[at], rest = args.slice(at + 1);
  if (fsmonitorEnv(args, at)) return true;
  if (/^(?:fetch|pull|push|clone|ls-remote)$/.test(sub) && rest.some((a) => /^--upload-pack(?:=|$)/.test(a))) return true;
  // -x may ride in a cluster of short options (-ix, -xi).
  if (sub === "rebase" && rest.some((a) => /^-[A-Za-z]*x|^--exec(?:=|$)/.test(a))) return true;
  if (sub === "bisect" && rest[0] === "run") return true;
  if (sub === "config") {
    if (rest.some((f) => /^--(?:get|get-all|get-regexp|list|unset|unset-all|remove-section|rename-section)(?:=|$)/.test(f))) return false;
    const words = [];
    for (let i = 0; i < rest.length; i++) {
      if (!rest[i].startsWith("-")) words.push(rest[i]);
      else if (/^(?:-[ft]|--(?:file|type|default|comment|blob))$/.test(rest[i])) i++;
    }
    const verb = /^(?:set|get|list|unset|rename-section|remove-section|edit)$/.test(words[0] || "") ? words.shift() : null;
    if (verb === "get" || verb === "unset" || verb === "list") return false;
    if (!FSMONITOR.test(words[0] || "")) return false;
    return words[1] !== undefined && !/^(?:false|no|off|0)$/i.test(words[1]);
  }
  return false;
}
// lockf and flock lock a file descriptor, and run the words after it as a command. The descriptor is the last operand,
// and every word before it is an option or the value of lockf's -t or flock's -w. Any other word is a command, and a
// form other than these (lockf -k <file> <fd>) fails too, so an unlisted command never rides in as an operand.
function fdOnly(args) {
  if (!/^\d+$/.test(args[args.length - 1] || "")) return true;
  let value = false;
  for (let i = 0; i < args.length - 1; i++) {
    if (value) value = false;
    else if (args[i] === "-t" || args[i] === "-w") value = true;
    else if (!/^-/.test(args[i])) return true;
  }
  return false;
}
const ALLOW = new Map(Object.entries({
  "[": W("tests its operands"), ":": W("does nothing"), true: W("does nothing"), echo: W("prints its operands"),
  printf: W("prints its operands"), exit: W("ends the shell"), return: W("ends the function"), break: W("ends the loop"),
  continue: W("ends the loop pass"), set: W("sets shell options"), shopt: W("sets shell options"), unset: W("unsets variables"),
  shift: W("drops operands"), read: W("reads stdin into variables"), export: W("marks variables"), kill: W("signals a process by id"),
  sleep: W("waits"), cd: W("changes the folder; up to the end of its subshell or file, a relative name, and every relative name of a file run or sourced there, fails as dynamic unless the cd goes to the repo top"),
  pwd: W("prints the folder"), dirname: W("prints a path"), basename: W("prints a path"), readlink: W("prints a link target"),
  stat: W("prints file data"), mktemp: W("makes a temporary file"), mkdir: W("makes folders"), rmdir: W("removes folders"),
  rm: W("removes files"), cp: W("copies files"), mv: W("moves files"), ln: W("links files"), touch: W("sets file times"),
  cat: W("reads files as data"), tail: W("reads files as data"), grep: W("matches text; -f reads patterns, not code"),
  cut: W("cuts text"), tr: W("maps characters"), paste: W("joins lines"), wc: W("counts"), diff: W("compares files as data"),
  shasum: W("hashes files as data"), ps: W("lists processes"), uname: W("prints the system name"),
  "xcode-select": W("prints the Xcode path"),
  // jsUnread: a JS call whose operand list is not one array literal (execFileSync("git", args)) is the named Class 4
  // limit; refusing it would false-red changed-paths.js, repo-files.js and check-stamps.js.
  git: { ...W("reads and writes the repo; the hooks it can run are in isHarness; rebase --exec, bisect run, --upload-pack and core.fsmonitor run a program, and -c alias, --exec-path and grep -O are a known limit (checks.d/README)", gitRunsAProgram), jsUnread: false },
  swiftlint: W("lints Swift sources; its rules come from .swiftlint.yml, a --staged trigger of checks 10 and 46"),
  find: W("lists files; the program after -exec, -execdir, -ok or -okdir is judged as a command of its own"),
  sed: W("edits text", (args) => args.some((a) => /^-[A-Za-z]*f|^--file/.test(a) || /\/[gIpw0-9]*e[gIp0-9]*$|(?:^|[;\n{])\s*e(?:\s|$)/.test(a))),
  awk: W("filters text", (args) => args.some((a) => /^-(?:[^Fv-]|-.)/.test(a) || /\bsystem\s*\(|\bgetline\b|\|\s*"|\|&/.test(a))),
  perl: W("runs the -e code written on the line; a program file before the -e is a known limit (checks.d/README)", (args) => !args.some((a) => /^-[eE]$/.test(a)) || args.some((a) => /^-I/.test(a))),
  npm: W("installs packages: ci or install with --ignore-scripts runs no package script", (args) => !args.includes("--ignore-scripts") || !/^(?:ci|install|i)$/.test(npmCommand(args))),
  sort: W("sorts text", has(/^--co/)), head: W("reads files as data"), false: W("does nothing"),
  date: W("prints the time"), ls: W("lists files"), wait: W("waits for jobs"), seq: W("prints numbers"),
  df: W("prints disk use"), du: W("prints disk use"), pgrep: W("lists processes"), id: W("prints user ids"), plutil: W("checks or prints plist files (-lint, -p, -type, -extract ... raw, or -convert and -extract with -o -); every form that writes a file fails", plutilWrites),
  lockf: W("locks a file descriptor for a run; any word after the descriptor fails", fdOnly),
  flock: W("locks a file descriptor for a run; any word after the descriptor fails", fdOnly),
  sysctl: W("prints kernel values; -w and a name=value write one", (args) => args.includes("-w") || args.some((a) => /^[A-Za-z][\w.-]*=/.test(a))),
  getconf: W("prints system configuration values"),
  tee: W("copies stdin to files; a name with no extension, a runnable extension or a file the walk reaches fails", (args, ctx) => args.some((a) => !/^-/.test(a) && ctx.script(a))),
  chmod: W("sets file modes; adding x, or a mode that is not a literal, to a file the walk does not follow fails", (args, ctx) => ((mode = "", ...files) =>
    (/^[0-7]+$/.test(mode) ? /[1357]/.test(mode.slice(-3)) : !/^(?:[ugoa]*[-+=][rwxXst]*,?)+$/.test(mode) || /[+=][rwxXst]*[xX]/.test(mode)) && files.some((a) => !ctx.followed(a)))(...args.filter((a) => !/^-[RHLPfvh]+$/.test(a)))),
  swift: W("builds the package --package-path names (a --staged trigger of check 11) or prints its version", (args) => !/^(?:build|--version)$/.test(args[0] || "")),
}));
const WRAPPERS = { exec: ["-a"], command: [], xcrun: ["--sdk", "-sdk", "--toolchain", "-toolchain"] };
const LOAD_FLAGS = /^(?:-r|--require|--import|--loader|--experimental-loader)$/;
const NODE_VALUE = /^--(?:test-(?:name-pattern|skip-pattern|concurrency|timeout|reporter|reporter-destination)|input-type)$/;
const NODE_SAFE = /^--(?:test-(?:name-pattern|skip-pattern|concurrency|timeout|reporter-destination|coverage-[a-z-]+)=|test-reporter=(?:spec|tap|dot|junit|lcov)$|(?:test-only|test-force-exit|experimental-test-coverage|no-warnings|no-deprecation|enable-source-maps|check)$|(?:stack-size|max-old-space-size|unhandled-rejections|input-type)=)/;
const npmCommand = (args) => args.find((a, i) => !/^-/.test(a) && !/^--?(?:prefix|C|cache|registry|userconfig|loglevel|workspace|w)$/.test(args[i - 1] || "")) || "";

module.exports = { ALLOW, WRAPPERS, LOAD_FLAGS, NODE_VALUE, NODE_SAFE };
