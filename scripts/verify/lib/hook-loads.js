"use strict";
// The files the hooks load: the compared set of check-session-home.sh. Seeds are the hook commands in
// .claude/settings.json, every file in .claude/hooks and scripts/build/git-hooks, and the install shim. Edges are a
// relative require, a shell source or ".", a script a shell, node or a command word runs, a script a node file spawns,
// a file named by path.join(__dirname, "...") and a folder a loop runs every file of. A file under scripts/ or .claude/
// that a node string or a shell variable names whole is data: it is compared, not walked. A load path the walk cannot
// read is a problem unless SITES names it with a reason, so a new computed path fails the pin test. Not read: import
// statements (no hook file uses one), heredoc bodies, node -e text and readdirSync loops (the census for review r1 of
// session-home found only node builtins and scans of judged files there), and config files a tool finds itself.
//   node scripts/verify/lib/hook-loads.js           print the list
//   node scripts/verify/lib/hook-loads.js --write   write scripts/verify/session-home-loads.txt
const fs = require("node:fs");
const { spawnSync } = require("node:child_process");
const path = require("node:path");
const { splitCommands } = require("../agent-command-shell");

const P = path.posix;
const LIST = "scripts/verify/session-home-loads.txt";
const SEED_DIRS = [".claude/hooks/", "scripts/build/git-hooks/"];
const SEED_FILES = [".claude/settings.json", "scripts/install-git-hooks.sh", LIST];
const ROOT = "@ROOT@";
const SHELLS = new Set(["bash", "sh", "zsh", "/bin/bash", "/bin/sh"]);
const LEADERS = new Set(["if", "then", "else", "elif", "while", "until", "do", "!", "exec", "command", "time", "local", "export", "readonly", "declare"]);
const REDIRECT = /^(?:\d+|&)?(?:[<>]|>>)/;
const REDIRECT_OP = /^(?:\d+|&)?(?:<<<|<<-?|>>|>&|<&|>|<)$/;
// "$@", "$1", "$#": the caller's words, not a path this file names.
const SPECIAL = /^\$(?:[@*#?$!0-9-]|\{[@*#0-9])|^\$$/;
// A data file the guard code names by its whole repo path ("scripts/verify/x-baseline.json") is compared but not walked.
const DATA_HOME = /^(?:scripts|\.claude)\//;
const DATA_LITERAL = /["']((?:scripts|\.claude)\/[A-Za-z0-9_.\/-]+)["']/g;
const SPAWNS = /\b(?:spawnSync|execFileSync|spawn|execFile|fork|execSync)\(\s*(path\.(?:join|resolve)\([^()]*\)|[^,)]+)(?:,\s*\[\s*((?:[^,\]()]|\([^()]*\))+))?/g;

// Variables the walk cannot bind from the file alone, bound by review: [file, variable, value, reason].
const BINDINGS = [
  ["scripts/verify/run-checks.sh", "root", ROOT, "the snapshot run-checks.sh checks out is the judged tree at the same repo paths"],
];
// Load sites the walk cannot read: [file, pattern of the site text, the repo paths it reaches, reason].
const SITES = [
  [".claude/hooks/poteto-playbook-gate.sh", /^\$session_dir$/, [], "the loop reads the per-session state folder under $HOME, not repo code"],
  ["scripts/verify/run-checks.sh", /^\$check$/, ["scripts/verify/checks.d/"], "runs each file of checks.d, the folder its loop lists"],
  ["scripts/verify/checks.d/11-architecture.sh", /^\$binary$/, ["parentodo-ios/ArchitectureRules/Package.swift", "parentodo-ios/ArchitectureRules/Package.resolved", "parentodo-ios/ArchitectureRules/Sources/"], "the checker binary is built from these, the inputs its cache key hashes"],
  ["scripts/verify/checks.d/12-project-yml.sh", /^\$\{(parse|json)\[@\]\}$/, [], "yq or an inline ruby -e, the YAML reader the check picks on the machine"],
  ["scripts/review/review-receipt.sh", /^\$RECEIPTS_DIR$/, [], "the loops read receipt JSON files in the git common folder, outside the repo tree"],
  ["scripts/verify/checks.d/50-functions-tests.sh", /^tools\/unit-tests\.js /, ["functions/tools/unit-tests.js"], "it runs after cd functions"],
  ["scripts/verify/functions-test-deps.js", /--test/, [], "runs the functions tests, the code the check judges"],
  ["functions/tools/unit-tests.js", /--test/, [], "runs the functions tests, the code the check judges"],
  ["scripts/verify/check-shell-pipefail.js", /^require\(path\.join\(modules/, ["scripts/verify/shell-parser/"], "sh-syntax is installed from shell-parser/package-lock.json and checked against its manifest.sha256"],
  ["scripts/verify/check-require-exports.js", /^require\(\\"" \+ use\.spec/, [], "a require inside a message string"],
  [".agents/skills/formal-date-scheduler/check.sh", /^\$(candidate|JAVA)$/, [], "the java binary the script finds on the machine"],
  [".agents/skills/formal-date-scheduler/export-traces.sh", /^\$(candidate|JAVA|NODE)$/, [], "the java or node binary the script finds on the machine"],
  ["scripts/verify/check-gate-no-skip.js", /^require\(\\"fs\\"\)$/, [], "a require inside an ALLOW line string, the node -e text of checks.d/50-functions-tests.sh"],
  ["scripts/verify/check-gate-no-skip.js", /^require\(path\.join\(root, "scripts\/verify\/diff-risk\.js"\)$/, ["scripts/verify/diff-risk.js"], "diff-risk.js of the judged tree (--root), the same repo path"],
  ["scripts/verify/check-formal-model.js", /^spawnSync\("bash", \[path\.join\(root, rel\)/, [".agents/skills/formal-date-scheduler/check-traces-current.sh", ".agents/skills/formal-date-scheduler/check.sh"], "run(root, CURRENT) and run(root, CHECK), the two scripts the check runs"],
];

// The files git would see under a folder (tracked, or untracked and not ignored), so node_modules stays out.
function filesUnder(root, dir) {
  const listed = spawnSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", dir], { cwd: root, encoding: "utf8" });
  if (listed.status === 0) return [...new Set(listed.stdout.split("\0").filter(Boolean))].sort();
  return fs.readdirSync(path.join(root, dir), { recursive: true }).map((name) => dir + name).filter((rel) => kind(root, rel) === "file").sort();
}
const readText = (root, rel) => { try { return fs.readFileSync(path.join(root, rel), "utf8"); } catch { return null; } };
const kind = (root, rel) => { try { const s = fs.statSync(path.join(root, rel)); return s.isFile() ? "file" : s.isDirectory() ? "dir" : null; } catch { return null; } };
const isJs = (rel, text) => /\.[cm]?js$/.test(rel) || /^#!.*\bnode\b/.test(text.split("\n", 1)[0]);
const isShell = (rel, text) => /\.(sh|bash)$/.test(rel) || /^#!.*\b(ba|z)?sh\b/.test(text.split("\n", 1)[0]);

// A shell word to "@ROOT@/<path>", an absolute path, a cwd-relative path, or null when a part stays unknown.
function expand(word, ctx, depth = 0) {
  if (depth > 8) return null;
  let s = "";
  for (let i = 0; i < word.length;) {
    const rest = word.slice(i);
    let m;
    if (rest.startsWith("$(")) {
      let level = 0, j = i;
      for (; j < word.length; j++) { if (word[j] === "(") level++; else if (word[j] === ")" && --level === 0) break; }
      if (j >= word.length) return null;
      const inner = substitution(word.slice(i + 2, j).trim(), ctx, depth);
      if (inner == null) return null;
      s += inner; i = j + 1;
    } else if ((m = /^\$\{([A-Za-z_][A-Za-z0-9_]*)%\/\*\}/.exec(rest)) && m[1] !== "BASH_SOURCE") {
      const value = variable(m[1], ctx, depth);
      if (value == null) return null;
      s += P.dirname(value); i += m[0].length;
    } else if ((m = /^\$\{BASH_SOURCE\[0\]%\/\*\}/.exec(rest))) { s += ROOT + "/" + P.dirname(ctx.file); i += m[0].length; }
    else if ((m = /^(?:\$\{BASH_SOURCE\[0\]\}|\$\{BASH_SOURCE\}|\$BASH_SOURCE)/.exec(rest))) { s += ROOT + "/" + ctx.file; i += m[0].length; }
    else if ((m = /^\$0(?![0-9])/.exec(rest))) { s += ROOT + "/" + ctx.script; i += m[0].length; }
    else if ((m = /^\$\{([A-Za-z_][A-Za-z0-9_]*)(?::?-([^}]*))?\}|^\$([A-Za-z_][A-Za-z0-9_]*)/.exec(rest))) {
      const name = m[1] || m[3];
      let value = variable(name, ctx, depth);
      if (value == null && m[2] !== undefined) value = expand(m[2], ctx, depth + 1);
      if (value == null) return null;
      s += value; i += m[0].length;
    } else if (word[i] === "$") return null;
    else if (word[i] === '"' || word[i] === "'") i++;
    else { s += word[i]; i++; }
  }
  return s;
}
function substitution(text, ctx, depth) {
  const t = text.replace(/^CDPATH=\s*/, "");
  let m;
  if ((m = /^cd(?:\s+--)?\s+(.+?)\s*(?:&&|;)\s*pwd(?:\s+-P)?$/.exec(t))) return expand(m[1], ctx, depth + 1);
  if ((m = /^dirname(?:\s+--)?\s+(.+)$/.exec(t))) { const v = expand(m[1], ctx, depth + 1); return v == null ? null : P.dirname(v); }
  if (/^git rev-parse --show-toplevel$/.test(t)) return ROOT;
  return null;
}
function variable(name, ctx, depth) {
  if (name === "CLAUDE_PROJECT_DIR" || name === "PARENTODO_CHECK_ROOT") return ROOT;
  const bound = BINDINGS.find(([file, v]) => file === ctx.file && v === name);
  if (bound) { ctx.used.add(bound); return bound[2]; }
  if (name === "HOME") return "/home";
  const values = ctx.env.get(name);
  if (!values) return null;
  const all = new Set([...values].map((v) => expand(v.raw, { ...ctx, file: v.file, script: v.script }, depth + 1)));
  return all.size === 1 && !all.has(null) ? [...all][0] : null;
}
// Case patterns ("refs/heads/main|prod/build)") are words, not commands.
function withoutCasePatterns(text) {
  let depth = 0;
  return text.split("\n").map((line) => {
    let l = line.replace(/^\s*#.*$/, "");
    if (depth > 0) l = l.replace(/^(\s*)\(?[^()\s|;]+(?:\s*\|\s*[^()\s|;]+)*\)(?!\))/, "$1");
    const opened = (l.match(/(?:^|[\s;&|(])case\s/g) || []).length;
    l = l.replace(/(^|[\s;&|(])case\s+(?:"[^"]*"|\S+)\s+in\b(?:\s+\(?[^()\s|;]+(?:\s*\|\s*[^()\s|;]+)*\))?/g, "$1:");
    depth += opened - (l.match(/(?:^|[\s;&|])esac\b/g) || []).length;
    return l;
  }).join("\n");
}
// Tests, arithmetic and array values are no load paths, and the parser reads "a+=(x)" as a subshell that runs x.
const plainShell = (text) => withoutCasePatterns(text)
  .replace(/\[\[(?:[^\]]|\](?!\]))*\]\]/g, "true")
  .replace(/\$?\(\((?:[^()]|\([^()]*\))*\)\)/g, "0")
  .replace(/([A-Za-z_][A-Za-z0-9_]*\+?=)\((?:[^()"']|"(?:[^"\\]|\\.)*"|'[^']*'|\$\((?:[^()]|\([^()]*\))*\))*\)/g, (m, name) => name + "array");
function repoPath(value) {
  if (value == null) return null;
  if (value === "/home" || value.startsWith("/home/")) return { outside: value };
  if (value.startsWith(ROOT)) value = value.slice(ROOT.length).replace(/^\/+/, "");
  else if (value.startsWith("/") || value.startsWith("~")) return { outside: value };
  const rel = P.normalize(value || ".");
  return rel.startsWith("..") ? { outside: rel } : { rel };
}

function walk(root) {
  const reached = new Map();
  const walked = new Set();
  const problems = [];
  const queue = [];
  const shellEnv = new Map();
  const used = new Set();
  const reach = (rel, by, env, asDir = false, leaf = false) => {
    const k = kind(root, rel);
    if (k === "dir" && (!asDir || rel === ".")) { problems.push(by + " runs " + rel + ", which is a folder"); return; }
    if (k === "dir") {
      const dir = rel.replace(/\/?$/, "/");
      if (reached.has(dir)) return;
      reached.set(dir, by);
      for (const rel of filesUnder(root, dir)) reach(rel, dir);
      return;
    }
    if (k !== "file") { problems.push(by + " names " + rel + ", which is no file or folder"); return; }
    if (/\.test\.js$/.test(rel) || walked.has(rel) || (leaf && reached.has(rel))) return;
    if (!reached.has(rel)) reached.set(rel, by);
    if (leaf) return;
    walked.add(rel);
    if (env) shellEnv.set(rel, env);
    queue.push(rel);
  };
  const unread = (file, site) => {
    const known = SITES.find(([f, re]) => f === file && re.test(site));
    if (known) { used.add(known); for (const rel of known[2]) reach(rel, file, null, rel.endsWith("/")); return; }
    problems.push(file + ": the walk cannot read the load path in '" + site + "'. Fix: name the path literally, or add a SITES entry in scripts/verify/lib/hook-loads.js with the paths it reaches and why");
  };

  for (const rel of [...SEED_DIRS, ...SEED_FILES].filter((seed) => kind(root, seed))) reach(rel, "a seed", null, rel.endsWith("/"));
  let settings = {};
  try { settings = JSON.parse(readText(root, ".claude/settings.json")); } catch (error) { problems.push(".claude/settings.json is not JSON: " + error.message); }
  for (const group of Object.values(settings.hooks || {}).flat()) {
    for (const hook of group.hooks || []) {
      if (typeof hook.command === "string") shellCommands(hook.command, { file: ".claude/settings.json", script: ".claude/settings.json", env: new Map(), used });
    }
  }

  function load(word, ctx, as) {
    const value = repoPath(expand(word, ctx));
    if (!value) return unread(ctx.file, word);
    if (value.outside) return;
    const k = kind(root, value.rel);
    if (as === "dir" ? k !== "dir" || value.rel === "." : k !== "file") return unread(ctx.file, word + " (" + value.rel + (k ? " is a folder" : " is no file") + ")");
    reach(value.rel, ctx.file, as === "source" ? ctx : null, as === "dir");
  }
  function shellCommands(text, ctx) {
    let commands;
    try { commands = splitCommands(text); } catch (error) { problems.push(ctx.file + ": the shell parser failed: " + error.message); return; }
    for (const { tokens } of commands) {
      for (const token of tokens) {
        const m = /^([A-Za-z_][A-Za-z0-9_]*)\+?=([\s\S]*)$/.exec(token);
        if (!m) continue;
        const values = ctx.env.get(m[1]) || [];
        if (!values.some((v) => v.raw === m[2] && v.file === ctx.file)) ctx.env.set(m[1], [...values, { raw: m[2], file: ctx.file, script: ctx.script }]);
      }
    }
    for (const values of ctx.env.values()) {
      for (const v of values.filter((one) => one.file === ctx.file)) {
        const value = repoPath(expand(v.raw, ctx));
        if (value && value.rel && DATA_HOME.test(value.rel) && kind(root, value.rel) === "file") reach(value.rel, ctx.file, null, false, true);
      }
    }
    for (const { tokens } of commands) {
      if (tokens.some((t) => /^[A-Za-z_][A-Za-z0-9_]*\+?=\(/.test(t) || /^[A-Za-z_][A-Za-z0-9_]*\+?=$/.test(t))) continue;
      let words = [];
      for (let i = 0; i < tokens.length; i++) {
        if (REDIRECT_OP.test(tokens[i])) i++;
        else if (!REDIRECT.test(tokens[i])) words.push(tokens[i]);
      }
      while (words.length && (LEADERS.has(words[0]) || /^[A-Za-z_][A-Za-z0-9_]*\+?=/.test(words[0]))) words.shift();
      if (!words.length || SPECIAL.test(words[0])) continue;
      const [name, ...args] = words;
      if (name === "for" && args[1] === "in") {
        for (const item of args.slice(2)) if (/\/\*[^/]*$/.test(item) && item.includes("$")) load(item.replace(/\/\*[^/]*$/, ""), ctx, "dir");
        continue;
      }
      if (name === "source" || name === ".") { if (args[0]) load(args[0], ctx, "source"); continue; }
      if (SHELLS.has(name) || name === "node") {
        const at = args.findIndex((a) => !/^-/.test(a) || a === "-");
        const first = args[at];
        const inline = args.slice(0, at < 0 ? args.length : at).some((a) => /^-(?:[a-z]*c|e|-eval|p|-print|s|-test)$/.test(a)) || first === "-";
        if (args.includes("--test")) unread(ctx.file, tokens.join(" "));
        else if (!inline && first) load(first, ctx, "run");
        continue;
      }
      if (/[*?[\]]/.test(name) && !name.includes("$")) continue;
      if (name.includes("/") || name.startsWith("$")) load(name, ctx, "run");
    }
  }
  function jsFile(rel, text) {
    const code = text.replace(/^\s*\/\/.*$/gm, "");
    const resolveJs = (base) => [base, base + ".js", base + ".json", base + "/index.js"].find((r) => kind(root, r) === "file");
    for (const m of code.matchAll(/\brequire\(\s*(["'])(\.{1,2}\/[^"']+)\1\s*\)/g)) {
      const target = resolveJs(P.join(P.dirname(rel), m[2]));
      target ? reach(target, rel) : problems.push(rel + " requires " + m[2] + ", which is no file");
    }
    for (const m of code.matchAll(/\brequire\(\s*(?!["'][^"'$]*["']\s*\))([^)]*)\)/g)) unread(rel, m[0]);
    for (const m of code.matchAll(/path\.(?:join|resolve)\(\s*__dirname((?:\s*,\s*["'][^"']+["'])+)\s*\)/g)) {
      const target = P.join(P.dirname(rel), ...[...m[1].matchAll(/["']([^"']+)["']/g)].map((x) => x[1]));
      if (kind(root, target) === "file") reach(target, rel);
    }
    for (const m of code.matchAll(DATA_LITERAL)) if (kind(root, m[1]) === "file") reach(m[1], rel, null, false, true);
    for (const m of code.matchAll(SPAWNS)) {
      const command = m[1].trim(), first = (m[2] || "").trim();
      if (/^["'][A-Za-z0-9_.-]+["']$/.test(command) && !/^["'](bash|sh|zsh|node)["']$/.test(command)) continue;
      const own = /^path\.(?:join|resolve)\(\s*__dirname((?:\s*,\s*["'][^"']+["'])+)\s*\)$/.exec(command);
      if (own) { reach(P.join(P.dirname(rel), ...[...own[1].matchAll(/["']([^"']+)["']/g)].map((x) => x[1])), rel); continue; }
      if (/^(["'](bash|sh|zsh|node)["']|process\.execPath)$/.test(command)) {
        if (/^["']-(?:[a-z]*c|e|-eval)["']$/.test(first)) continue;
        const literal = /^["']([^"'$]+)["']$/.exec(first);
        if (literal && kind(root, literal[1])) { reach(literal[1], rel); continue; }
        if (/^path\.(?:join|resolve)\(\s*__dirname(?:\s*,\s*["'][^"']+["'])+\s*\)$/.test(first)) continue;
      }
      unread(rel, m[0]);
    }
  }

  while (queue.length) {
    const rel = queue.shift();
    const text = readText(root, rel);
    if (text == null || text.includes("\0")) continue;
    if (isJs(rel, text)) jsFile(rel, text);
    else if (isShell(rel, text)) {
      const parent = shellEnv.get(rel);
      const ctx = { file: rel, script: parent ? parent.script : rel, env: new Map(parent ? parent.env : []), used };
      shellCommands(plainShell(text), ctx);
    }
  }
  const stale = [...BINDINGS, ...SITES].filter((entry) => !used.has(entry)).map((entry) => "scripts/verify/lib/hook-loads.js: the entry for " + entry[0] + " (" + entry[1] + ") matches no load site; remove it");
  const dirs = [...reached.keys()].filter((rel) => rel.endsWith("/"));
  const paths = [...reached.keys()].filter((rel) => !dirs.some((dir) => dir !== rel && rel.startsWith(dir)));
  return { paths: paths.sort(), problems, stale };
}

const HEADER = "# Generated by: node scripts/verify/lib/hook-loads.js --write. The files the hooks load (a path ending in / is a\n" +
  "# folder whose every file runs). check-session-home.sh compares these with dev/build. Do not edit by hand.\n";
const format = (paths) => HEADER + paths.join("\n") + "\n";

if (require.main === module) {
  const root = path.resolve(__dirname, "../../..");
  const { paths, problems, stale } = walk(root);
  for (const p of [...problems, ...stale]) process.stderr.write("HOOK-LOADS: " + p + "\n");
  if (process.argv[2] === "--write") fs.writeFileSync(path.join(root, LIST), format(paths));
  else process.stdout.write(format(paths));
  process.exitCode = problems.length || stale.length ? 1 : 0;
}

module.exports = { walk, format, LIST };
