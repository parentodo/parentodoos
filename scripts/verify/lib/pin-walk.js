"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { isHarness } = require("./changed-paths");

const env = { ...process.env };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

const W = (why, unless) => ({ why, unless });
const has = (re) => (args) => args.some((a) => re.test(a));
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
  git: W("reads and writes the repo; the hooks it can run are in isHarness; -c, --exec-path and grep -O can run a program (a known limit, checks.d/README)"),
  swiftlint: W("lints Swift sources; its rules come from .swiftlint.yml, a --staged trigger of checks 10 and 46"),
  find: W("lists files; the program after -exec, -execdir, -ok or -okdir is judged as a command of its own"),
  sed: W("edits text", (args) => args.some((a) => /^-[A-Za-z]*f|^--file/.test(a) || /\/[gIpw0-9]*e[gIp0-9]*$|(?:^|[;\n{])\s*e(?:\s|$)/.test(a))),
  awk: W("filters text", (args) => args.some((a) => /^-(?:[^Fv-]|-.)/.test(a) || /\bsystem\s*\(|\bgetline\b|\|\s*"|\|&/.test(a))),
  perl: W("runs the -e code written on the line; a program file before the -e is a known limit (checks.d/README)", (args) => !args.some((a) => /^-[eE]$/.test(a)) || args.some((a) => /^-I/.test(a))),
  npm: W("installs packages: ci or install with --ignore-scripts runs no package script", (args) => !args.includes("--ignore-scripts") || !/^(?:ci|install|i)$/.test(npmCommand(args))),
  sort: W("sorts text", has(/^--co/)), head: W("reads files as data"), false: W("does nothing"),
  date: W("prints the time"), ls: W("lists files"), wait: W("waits for jobs"), seq: W("prints numbers"),
  df: W("prints disk use"), du: W("prints disk use"), pgrep: W("lists processes"), id: W("prints user ids"), plutil: W("checks, prints or converts plist files; it runs no code"),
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
const REL = /^\.{1,2}(?:\/|$)/;

let shellParser = null;
function parseShell(text) {
  if (!shellParser) shellParser = require("../check-shell-pipefail").loadShellParser();
  return shellParser.parse(text, { variant: shellParser.LangVariant.LangBash });
}

const STRING = /^\s*(["'])([^"'\\\n]*)\1\s*$/;
const DIR = /\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$\{SCRIPT_DIR\}|\$SCRIPT_DIR\b/g;
const FOLDER = /^"\$\(cd "\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)" && pwd(?: -P)?\)"$/;
const TOP = /^"?\$(?:\{PARENTODO_CHECK_ROOT\b.*\}|PARENTODO_CHECK_ROOT|\(git rev-parse --show-toplevel\))"?$/s;
function shellArg(word, folders) {
  const plain = word.replace(DIR, "@DIR@").replace(/\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)/g, (m, a, b) => (folders.has(a || b) ? "@DIR@" : m)).replace(/["']/g, "");
  const rel = /^@DIR@\/([\w.\/-]+)$/.exec(plain);
  if (rel) return { form: "fileRelative", spec: rel[1] };
  const rooted = /^(?:\$\{?[A-Za-z_]\w*\}?\/)?([\w.\/-]+)$/.exec(plain);
  return rooted && !/^\.\.?$/.test(rooted[1]) ? { form: "repoPath", spec: rooted[1].replace(/^\.\//, "") } : { form: "dynamic" };
}
function nodeOperands(args, site) {
  if (args.some((a) => /^(?:--version|-v|--help|-h)$/.test(a.text || ""))) return [];
  const out = [];
  let test = false;
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a.text === "--test") test = true;
    else if (a.text && LOAD_FLAGS.test(a.text) && args[i + 1]) out.push({ ...site, ...args[++i].site, loads: true });
    else if (a.text && /^--(?:eval|print)=/.test(a.text)) {
      out.push({ ...site, arg: a.raw, form: "dynamic" });
      return out;
    } else if (a.text && /^--(?:require|import|loader|experimental-loader)=/.test(a.text)) out.push({ ...site, arg: a.raw, form: "dynamic", loads: true });
    else if (a.text && /^-(?:e|p|-eval|-print)$/.test(a.text)) {
      out.push({ ...site, form: "code", lang: "js", code: args[i + 1] ? args[i + 1].code : null, arg: args[i + 1] ? args[i + 1].raw : a.raw });
      return out;
    } else if (a.text && /^-/.test(a.text)) {
      const opt = NODE_VALUE.test(a.text) && args[i + 1] ? a.text + "=" + (args[++i].text || "") : a.text;
      if (!NODE_SAFE.test(opt)) out.push({ ...site, arg: a.raw, form: "dynamic", loads: true });
    } else {
      out.push({ ...site, ...a.site, test });
      if (!test) return out;
    }
  }
  if (test && !out.some((o) => o.test)) out.push({ ...site, arg: "--test", form: "dynamic", why: "runs every test file under its folder" });
  if (!out.length && !test) out.push({ ...site, arg: "(stdin)", form: "dynamic" });
  return out;
}

const lineIn = (buf, at) => { let n = 1; for (let i = 0; i < at; i++) if (buf[i] === 10) n++; return n; };
function wordText(w, param) {
  let s = "";
  for (const p of w.parts) {
    if (p.type === "Lit") s += p.value.replace(/\\([\s\S])/g, "$1");
    else if (p.type === "SglQuoted") s += p.value;
    else if (p.type === "DblQuoted" && p.parts.every((q) => q.type === "Lit" || (param && plainParam(q)))) s += p.parts.map((q) => (q.type === "Lit" ? q.value.replace(/\\([$\x60"\\\n])/g, (m, c) => (c === "\n" ? "" : c)) : param(q))).join("");
    else return null;
  }
  return s;
}
const plainParam = (p) => p.type === "ParamExp" && !p.exp && !p.repl && !p.slice && !p.length && !p.excl && !p.index && !p.width && !(p.modifiers || []).length;
const plainWord = (w) => !w || w.parts.every((p) => p.type === "Lit" || p.type === "SglQuoted" || plainParam(p) || (p.type === "DblQuoted" && p.parts.every((q) => q.type === "Lit" || plainParam(q))));

function shellScan(text, moved = false) {
  const buf = Buffer.from(text);
  const raw = (n) => buf.subarray(n.start, n.end).toString();
  const sites = [], words = [], defines = new Set(), assigns = new Map(), calls = [], folders = new Set(), cds = [], moves = moved ? [[1, Infinity]] : [];
  const assign = (name, line, literal, value) => (assigns.get(name) || assigns.set(name, []).get(name)).push({ line, literal, raw: value });
  let file;
  try {
    file = parseShell(text);
  } catch (error) {
    return { sites: [{ line: 1, word: "", arg: "", form: "fail", why: "the shell parser refuses the file (" + String(error.message).split("\n")[0] + ")" }], words, defines, assigns };
  }
  const operand = (w) => ({ text: wordText(w), raw: raw(w), code: w && wordText(w), site: { arg: raw(w), ...shellArg(raw(w), folders) } });
  const command = (args, line) => {
    const site = { line, word: raw(args[0]), arg: raw(args[0]) };
    let k = 0;
    for (;;) {
      const name = wordText(args[k]);
      if (name === null) return [{ ...site, ...shellArg(raw(args[k]), folders), word: raw(args[k]), arg: raw(args[k]) }];
      const rest = args.slice(k + 1);
      const texts = rest.map((w) => wordText(w) || raw(w));
      if (name.includes("/") || (name.startsWith(".") && name !== ".")) return [{ ...site, word: name, ...shellArg(raw(args[k]), folders) }];
      if (name in WRAPPERS) {
        if (name === "command" && /^-[vV]$/.test(texts[0] || "")) return [];
        let j = k + 1;
        while (args[j] && /^-/.test(texts[j - k - 1])) j += WRAPPERS[name].includes(texts[j - k - 1]) ? 2 : 1;
        if (!args[j]) return [];
        k = j;
        continue;
      }
      if (name === "source" || name === ".") return rest[0] ? [{ ...site, word: name, ...operand(rest[0]).site, loads: true }] : [{ ...site, word: name, arg: "(stdin)", form: "dynamic" }];
      if (/^(?:bash|sh|zsh)$/.test(name)) {
        const at = texts.findIndex((t) => !/^-(?!c$|s$)/.test(t));
        if (at < 0 || texts[at] === "-s") return [{ ...site, word: name, arg: "(stdin)", form: "dynamic" }];
        if (texts[at] === "-c") return [{ ...site, word: name, form: "code", lang: "sh", code: rest[at + 1] && wordText(rest[at + 1], raw), arg: rest[at + 1] ? raw(rest[at + 1]) : "-c" }];
        return [{ ...site, word: name, ...operand(rest[at]).site }];
      }
      if (name === "node") return nodeOperands(rest.map(operand), { ...site, word: name });
      if (name === "find") {
        const inner = [];
        texts.forEach((t, i) => {
          if (!/^-(?:exec|execdir|ok|okdir)$/.test(t)) return;
          const end = texts.findIndex((x, j) => j > i && (x === ";" || x === "+"));
          if (rest[i + 1]) inner.push(...command(rest.slice(i + 1, end < 0 ? rest.length : end), line));
        });
        return [{ ...site, word: name, form: "command", args: texts }, ...inner];
      }
      if (name === "trap") return !rest[0] || texts[0] === "-" ? [] : [{ ...site, word: name, form: "code", lang: "sh", code: wordText(rest[0], raw), arg: raw(rest[0]) }];
      return [{ ...site, word: name, form: "command", args: texts, wrapped: k > 0 }];
    }
  };
  const visit = (n, end) => {
    if (!n || typeof n !== "object") return;
    if (Array.isArray(n)) return n.forEach((c) => visit(c, end));
    if (n.type === "Word") words.push(raw(n));
    if (n.type === "FuncDecl") defines.add(n.name.value);
    if (n.type === "Assign" && n.name) assign(n.name.value, lineIn(buf, n.start), plainWord(n.value) && !n.array, n.value ? raw(n.value) : "");
    if (n.type === "WordIter" && n.name) assign(n.name.value, lineIn(buf, n.start), n.items.every(plainWord), n.items.map(raw).join(" "));
    if (n.type === "CallExpr" && n.args.length) {
      const line = lineIn(buf, n.args[0].start);
      calls.push([n.args, line]);
      if (wordText(n.args[0]) === "cd") cds.push([line, lineIn(buf, end), n.args[1] ? raw(n.args[1]) : ""]);
      if (wordText(n.args[0]) === "read") for (const w of n.args.slice(1)) if (/^[A-Za-z_]\w*$/.test(wordText(w) || "")) assign(wordText(w), line, false, "read");
    }
    const until = /^(?:Subshell|CmdSubst|ProcSubst)$/.test(n.type) ? n.end : end;
    for (const k of Object.keys(n)) if (!/^(?:start|end|type)$/.test(k) && n[k] && typeof n[k] === "object") visit(n[k], until);
  };
  visit(file, buf.length);
  for (const [name, list] of assigns) if (list.every((a) => FOLDER.test(a.raw))) folders.add(name);
  const topVar = (to) => { const list = assigns.get((/^"?\$\{?([A-Za-z_]\w*)\}?"?$/.exec(to) || [])[1]); return Boolean(list) && list.every((a) => TOP.test(a.raw)); };
  for (const [line, last, to] of cds) if (!TOP.test(to) && !topVar(to)) moves.push([line, last]);
  for (const [args, line] of calls) sites.push(...command(args, line));
  for (const s of sites) {
    if (!moves.some(([a, b]) => s.line >= a && s.line <= b)) continue;
    s.moved = true;
    if (s.form === "repoPath" && !/^["']?\$/.test(s.arg)) s.form = "dynamic";
  }
  return { sites, words, defines, assigns, leaves: moves.some(([, b]) => b === lineIn(buf, buf.length)) };
}

function jsCode(text, strings = false) {
  const out = text.split("");
  const blank = (a, b, keep) => { if (!keep) for (let k = a; k < b; k++) if (out[k] !== "\n") out[k] = " "; };
  const regexAfter = /(?:^|[=(,:\[!&|?{};+\-*%<>~^]|\breturn|\btypeof|\bcase|\bvoid|\bdelete|\bnew|\bin|\bof)\s*$/;
  const scan = (i, endChar) => {
    for (; i < text.length; i++) {
      const c = text[i];
      if (endChar && c === endChar) return i;
      if (c === "/" && text[i + 1] === "/") { const e = text.indexOf("\n", i); blank(i, e < 0 ? text.length : e); i = e < 0 ? text.length : e - 1; }
      else if (c === "/" && text[i + 1] === "*") { const e = text.indexOf("*/", i + 2); blank(i, e < 0 ? text.length : e + 2); i = e < 0 ? text.length : e + 1; }
      else if (c === '"' || c === "'") {
        let k = i + 1;
        for (; k < text.length && text[k] !== c && text[k] !== "\n"; k++) if (text[k] === "\\") k++;
        blank(i + 1, k, strings); i = k;
      } else if (c === "\x60") {
        let k = i + 1;
        while (k < text.length && text[k] !== "\x60") {
          if (text[k] === "\\") { blank(k, k + 2, strings); k += 2; }
          else if (text[k] === "$" && text[k + 1] === "{") k = scan(k + 2, "}") + 1;
          else { blank(k, k + 1, strings); k++; }
        }
        i = k;
      } else if (c === "/" && regexAfter.test(text.slice(Math.max(0, i - 12), i))) {
        let k = i + 1, cls = false;
        for (; k < text.length && text[k] !== "\n"; k++) {
          if (text[k] === "\\") k++;
          else if (text[k] === "[") cls = true;
          else if (text[k] === "]") cls = false;
          else if (text[k] === "/" && !cls) break;
        }
        blank(i + 1, k, strings); i = k;
      } else if (c === "{" && endChar === "}") i = scan(i + 1, "}");
    }
    return i;
  };
  scan(0, "");
  return out.join("");
}
function closing(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if ("([{".includes(code[i])) depth++;
    else if (")]}".includes(code[i]) && --depth === 0) return i;
  }
  return code.length;
}
function parts(code, from, to) {
  const out = [];
  let at = from;
  for (let i = from; i <= to; i++) {
    if (i === to || code[i] === ",") { if (code.slice(at, i).trim()) out.push([at, i]); at = i + 1; }
    else if ("([{".includes(code[i])) i = closing(code, i);
  }
  return out;
}
const CHILD = /^(?:node:)?child_process$/;
const CHILD_CALLS = /^(?:execFileSync|execFile|execSync|exec|spawnSync|spawn|fork)$/;
const NEVER = /^(?:node:)?(?:module|vm|worker_threads)$/;
const BANNED = /(?<![\w$])(?:createRequire|Worker|eval\s*\(|eval(?![\w$])|Function\s*\(|vm\s*\.|module\s*\.\s*require|module\s*\[|process\s*\.\s*(?:dlopen|binding|execve))/g;
function jsScan(text, moved = false) {
  const code = jsCode(text);
  const cwdMoved = moved || /process\s*\.\s*chdir\b/.test(code);
  const lineOf = (i) => text.slice(0, i).split("\n").length;
  const lit = (a, b) => { const m = STRING.exec(text.slice(a, b)); return m ? m[2] : null; };
  const sites = [];
  const calls = new Set();
  const fail = (i, arg, why) => sites.push({ line: lineOf(i), word: arg, arg, form: "fail", why });
  for (const m of code.matchAll(/(?<![.\w$])require\b/g)) {
    const after = code.slice(m.index + 7);
    const call = /^\s*\(/.exec(after);
    const member = /^\s*\.\s*(resolve|main)\b/.exec(after);
    if (member && member[1] === "main") continue;
    const open = m.index + 7 + (call ? call[0].length - 1 : member ? member[0].length + /^\s*\(/.exec(code.slice(m.index + 7 + member[0].length))?.[0].length - 1 : 0);
    if (!call && !(member && /^\s*\(/.test(code.slice(m.index + 7 + member[0].length)))) { fail(m.index, "require" + (member ? "." + member[1] : ""), "require used as a value"); continue; }
    const close = closing(code, open);
    const spec = lit(open + 1, close);
    const arg = text.slice(open + 1, close).trim();
    if (spec === null) { sites.push({ line: lineOf(m.index), at: m.index, word: member ? "require.resolve" : "require", arg, form: "dynamic", loads: true }); continue; }
    if (REL.test(spec)) { sites.push({ line: lineOf(m.index), at: m.index, word: "require", arg, form: "fileRelative", spec, loads: true }); continue; }
    if (NEVER.test(spec)) { fail(m.index, arg, spec + " can load or run any file"); continue; }
    if (CHILD.test(spec)) {
      const lhs = /(?:const|let|var)\s*\{([^}]*)\}\s*=\s*$/.exec(code.slice(0, m.index));
      const names = lhs ? lhs[1].split(",").map((s) => s.trim()).filter(Boolean) : [];
      if (!lhs || names.some((n) => !CHILD_CALLS.test(n))) { fail(m.index, arg, "child_process is used only through const { spawnSync, ... } = require(...), with no other name"); continue; }
      names.forEach((n) => calls.add(n));
    }
  }
  for (const m of code.matchAll(/(?<![.\w$])import\s*\(/g)) {
    const open = m.index + m[0].length - 1, close = closing(code, open), spec = lit(open + 1, close);
    sites.push(spec !== null && REL.test(spec) ? { line: lineOf(m.index), at: m.index, word: "import", arg: spec, form: "fileRelative", spec, loads: true } : { line: lineOf(m.index), at: m.index, word: "import", arg: text.slice(open + 1, close).trim(), form: "dynamic", loads: true });
  }
  for (const m of code.matchAll(/^[ \t]*(?:import|export)\b[^;]*?\bfrom\s*(["'])/gm)) {
    const at = m.index + m[0].length, spec = text.slice(at, text.indexOf(m[1], at));
    if (REL.test(spec)) sites.push({ line: lineOf(m.index), at: m.index, word: "import", arg: spec, form: "fileRelative", spec, loads: true });
  }
  for (const m of code.matchAll(BANNED)) fail(m.index, m[0].replace(/\s+/g, ""), "it can load or run a file the walk cannot name");
  for (const m of jsCode(text, true).matchAll(/--(?:require|import|loader|experimental-loader)\b/g)) sites.push({ line: lineOf(m.index), at: m.index, word: "node", arg: m[0], form: "dynamic", loads: true });
  for (const m of code.matchAll(/(?<![.\w$])([A-Za-z_$][\w$]*)\s*\(/g)) {
    const kind = m[1];
    if (!calls.has(kind)) continue;
    const open = m.index + m[0].length - 1, close = closing(code, open);
    const [prog, list, ...more] = parts(code, open + 1, close);
    const options = [list, ...more].filter((p) => p && !/^\s*\[/.test(code.slice(...p))).map((p) => text.slice(...p)).join(",\n");
    const here = /^\s*\{\s*cwd\s*:\s*__dirname\s*,?\s*\}\s*$/.test(options), away = !here && (cwdMoved || /\bcwd\b|\.\.\.|^\s*[^{\s]/.test(options));
    const rooted = here ? "fileRelative" : away ? "dynamic" : "repoPath";
    const site = { line: lineOf(m.index), at: m.index, word: kind, moved: here || away };
    if (!prog) { fail(m.index, kind, "no program"); continue; }
    const program = lit(...prog);
    const progRaw = text.slice(...prog).trim();
    if (/^exec(?:Sync)?$/.test(kind)) { sites.push(program === null ? { ...site, arg: progRaw, form: "dynamic" } : { ...site, arg: progRaw, form: "code", lang: "sh", code: program }); continue; }
    if (kind === "fork") { sites.push(program === null ? { ...site, arg: progRaw, form: "dynamic" } : { ...site, arg: progRaw, form: rooted, spec: program }); continue; }
    const elements = list && /^\s*\[/.test(code.slice(...list)) ? (() => { const a = code.indexOf("[", list[0]); return parts(code, a + 1, closing(code, a)); })() : null;
    const operands = elements ? elements.map(([a, b]) => {
      const t = lit(a, b), r = text.slice(a, b).trim();
      return { text: t, raw: r, code: t, site: t === null ? { arg: r, form: "dynamic" } : { arg: r, form: rooted, spec: t } };
    }) : null;
    if (program === null && progRaw !== "process.execPath") { sites.push({ ...site, arg: progRaw, form: "dynamic" }); continue; }
    const name = program === null ? "node" : path.basename(program);
    if (program !== null && (program.includes("/") || program.startsWith("."))) { sites.push({ ...site, arg: progRaw, form: rooted, spec: program }); continue; }
    if (!operands && /^(?:node|bash|sh|zsh)$/.test(name)) { sites.push({ ...site, arg: list ? text.slice(...list).trim() : "(no operands)", form: "dynamic" }); continue; }
    if (name === "node") { sites.push(...nodeOperands(operands, { ...site, word: "node" })); continue; }
    if (/^(?:bash|sh|zsh)$/.test(name)) {
      const at = operands.findIndex((o) => !/^-(?!c$|s$)/.test(o.text || ""));
      if (at < 0 || operands[at].text === "-s") sites.push({ ...site, word: name, arg: "(stdin)", form: "dynamic" });
      else if (operands[at].text === "-c") sites.push({ ...site, word: name, form: "code", lang: "sh", code: operands[at + 1] && operands[at + 1].text, arg: operands[at + 1] ? operands[at + 1].raw : "-c" });
      else sites.push({ ...site, word: name, ...operands[at].site });
      continue;
    }
    sites.push({ ...site, word: name, arg: progRaw, form: "command", args: operands ? operands.map((o) => (o.text === null ? o.raw : o.text)) : null });
  }
  return { sites, code };
}

const JS_SKIP = new Set(["const", "let", "var", "new", "typeof", "return", "true", "false", "null", "undefined", "process", "__dirname", "__filename", "JSON", "String", "Object", "Array", "Math", "async", "await", "function", "of", "in"]);
function jsValue(code, text, expr, depth = 0) {
  const e = expr.trim();
  if (depth > 4 || !e) return null;
  const s = STRING.exec(e);
  if (s) return s[2];
  const join = /^path\.(?:posix\.)?join\s*\(([\s\S]*)\)$/.exec(e);
  if (join) { const v = splitTop(join[1]).map((p) => jsValue(code, text, p, depth + 1)); return v.every((x) => x !== null) ? path.posix.join(...v) : null; }
  const plus = splitTop(e, "+");
  if (plus.length > 1) { const v = plus.map((p) => jsValue(code, text, p, depth + 1)); return v.every((x) => x !== null) ? v.join("") : null; }
  if (/^[A-Za-z_$][\w$]*$/.test(e)) { const d = new RegExp("(?:const|let|var)\\s+" + e.replace(/\$/g, "\\$") + "\\s*=\\s*([^;\\n]+)").exec(code); return d ? jsValue(code, text, text.slice(d.index + d[0].length - d[1].length, d.index + d[0].length), depth + 1) : null; }
  return null;
}
function splitTop(s, sep = ",") {
  const out = [];
  let depth = 0, at = 0, q = null;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (q) { if (c === "\\") i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'" || c === "\x60") q = c;
    else if ("([{".includes(c)) depth++;
    else if (")]}".includes(c)) depth--;
    else if (c === sep && !depth) { out.push(s.slice(at, i)); at = i + 1; }
  }
  out.push(s.slice(at));
  return out.map((x) => x.trim()).filter(Boolean);
}
function jsFunctions(code) {
  const out = [];
  const body = (i) => {
    while (/\s/.test(code[i])) i++;
    if (code[i] === "{") return [i, closing(code, i)];
    let depth = 0, k = i;
    for (; k < code.length; k++) {
      if ("([{".includes(code[k])) depth++;
      else if (")]}".includes(code[k])) { if (--depth < 0) break; }
      else if ((code[k] === "," || code[k] === ";") && !depth) break;
    }
    return [i, k];
  };
  const params = (s) => splitTop(s).map((p) => p.replace(/\s*=[\s\S]*$/, "").replace(/^\.\.\./, "").trim());
  for (const m of code.matchAll(/\bfunction\b\s*([A-Za-z_$][\w$]*)?\s*\(/g)) {
    const open = m.index + m[0].length - 1, close = closing(code, open);
    const [from, to] = body(close + 1);
    const named = m[1] || ((/(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*$/.exec(code.slice(0, m.index)) || [])[1]);
    out.push({ name: named || null, params: params(code.slice(open + 1, close)), from, to, at: m.index });
  }
  for (const m of code.matchAll(/(\(([^()]*(?:\([^()]*\)[^()]*)*)\)|[A-Za-z_$][\w$]*)\s*=>/g)) {
    const [from, to] = body(m.index + m[0].length);
    const named = (/(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?$/.exec(code.slice(0, m.index)) || [])[1];
    out.push({ name: named || null, params: params(m[2] !== undefined ? m[2] : m[1]), from, to, at: m.index });
  }
  return out;
}
function jsSources(text, arg, at) {
  const code = jsCode(text);
  const lineOf = (i) => text.slice(0, i).split("\n").length;
  const fns = jsFunctions(code);
  const scopes = (i) => fns.filter((f) => f.from <= i && i <= f.to).sort((a, b) => (b.from - a.from));
  const out = [];
  const declared = (id, from, to, before) => {
    const re = new RegExp("(?:const|let|var)\\s+" + id.replace(/\$/g, "\\$") + "\\s*=(?![=>])\\s*", "g");
    let last = null;
    for (const d of code.slice(from, to).matchAll(re)) if (from + d.index < before && !scopes(from + d.index).some((f) => f.from > from && f.from < from + d.index)) last = from + d.index + d[0].length;
    if (last === null) return null;
    const end = parts(code, last, code.length)[0];
    return text.slice(last, end ? end[1] : last).split(/;|\n(?=\s*(?:const|let|var|return|if|for)\b)/)[0].trim();
  };
  const seen = new Set();
  const resolveId = (id, i, depth) => {
    for (const f of [...scopes(i), { name: null, params: [], from: 0, to: code.length, top: true }]) {
      const pos = f.params.indexOf(id);
      if (pos >= 0) {
        if (!f.name) return;
        if (seen.has(f.name + "#" + pos)) return;
        seen.add(f.name + "#" + pos);
        if (depth > 8) { out.push({ line: lineOf(i), arg: id, value: null }); return; }
        for (const c of code.matchAll(new RegExp("(?<![.\\w$])" + f.name.replace(/\$/g, "\\$") + "\\s*\\(", "g"))) {
          if (c.index >= f.at && c.index <= f.at + f.name.length + 20) continue;
          const open = c.index + c[0].length - 1;
          const given = parts(code, open + 1, closing(code, open))[pos];
          const raw = given ? text.slice(...given).trim() : "undefined";
          if (/^[A-Za-z_$][\w$]*$/.test(raw)) { resolveId(raw, c.index, depth + 1); continue; }
          out.push({ line: lineOf(c.index), arg: raw, value: jsValue(code, text, raw) });
        }
        return;
      }
      const rhs = declared(id, f.from, f.to, f.top ? code.length : i);
      if (rhs !== null) {
        if (!/^require\s*\(/.test(rhs)) out.push({ line: lineOf(code.indexOf(rhs.slice(0, 1), code.slice(0, i).lastIndexOf(id + " ="))), arg: rhs, value: jsValue(code, text, rhs) });
        return;
      }
    }
  };
  for (const id of new Set((jsCode(arg).match(/(?<![.\w$])[A-Za-z_$][\w$]*(?!\s*:)/g) || []).filter((n) => !JS_SKIP.has(n)))) resolveId(id, at, 0);
  return out;
}
const quoteArg = (arg) => (/\s/.test(arg) ? "'" + arg + "'" : arg);

function pinProblems(repo, { judged: judgedBy = {}, mustReach = {} } = {}) {
  const LITERAL = /(?<!(?:\$HOME|\.claude)\/)((?:scripts|functions|\.githooks|\.claude)\/[A-Za-z0-9_.\/-]*[A-Za-z0-9_-])(?![\w\/-])/g;
  const RELATIVE = /(?:\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$SCRIPT_DIR|\$\{SCRIPT_DIR\})\/([A-Za-z0-9_.\/-]*[A-Za-z0-9_-])/g;
  const tracked = spawnSync("git", ["ls-files", "-z"], { cwd: repo, encoding: "utf8", env, maxBuffer: 256 * 1024 * 1024 }).stdout.split("\0").filter(Boolean);
  const trackedSet = new Set(tracked);
  const matching = (pattern) => {
    const re = new RegExp("^" + pattern.replace(/[.+?^$(){}|[\]\\]/g, "\\$&").replace(/\*/g, "[^/]*") + "$");
    return tracked.filter((rel) => re.test(rel));
  };
  const isFile = (rel) => trackedSet.has(rel) && fs.statSync(path.join(repo, rel)).isFile();
  const runnable = (rel) => /\.(?:sh|bash|zsh|js|cjs|mjs|py|rb|pl)$/.test(rel) || (!path.basename(rel).includes(".") && isFile(rel));
  const resolve = (dir, spec) => {
    const base = path.posix.normalize(path.posix.join(dir, spec)).replace(/(.)\/$/, "$1");
    const pkg = path.posix.join(base, "package.json");
    let at = null;
    if (isFile(pkg)) try { at = path.posix.join(base, String(JSON.parse(fs.readFileSync(path.join(repo, pkg), "utf8")).main || ".")); } catch { return base; }
    return [base, base + ".js", base + ".json", ...(at ? [at, at + ".js", at + ".json", path.posix.join(at, "index.js")] : []), path.posix.join(base, "index.js")].find(isFile) || base;
  };
  const head = (rel) => fs.readFileSync(path.join(repo, rel), "utf8").split("\n");
  const checks = fs.readdirSync(path.join(repo, "scripts/verify/checks.d")).filter((n) => /^\d\d-.*\.sh$/.test(n)).map((n) => "scripts/verify/checks.d/" + n);
  const problems = [];
  for (const c of checks.filter((c) => head(c).slice(10).some((l) => l.startsWith("# run-checks: ") && !l.startsWith("# run-checks: dynamic ")))) problems.push(c + ": run-checks.sh reads the # run-checks: lines of a check in its first 10 lines only");
  const seeds = [...checks.filter((c) => head(c).slice(0, 10).includes("# run-checks: push-range")), "scripts/verify/run-checks.sh"].map((seed) => [seed, new Set()]);
  for (const [seed, pre] of seeds) {
    const mark = problems.length;
    const top = head(seed).slice(0, 10);
    const runners = top.filter((l) => l.startsWith("# run-checks: runner ")).map((l) => l.slice("# run-checks: runner ".length));
    for (const rel of runners.filter((r) => !trackedSet.has(r))) problems.push(seed + ": the runner line names " + rel + ", which git ls-files does not list with that exact case, so run-checks.sh never matches it");
    const dynamic = new Map();
    head(seed).forEach((l, i) => {
      if (!l.startsWith("# run-checks: dynamic ")) return;
      const m = /^# run-checks: dynamic (\S+:\d+) ('[^']*'|[^\s']\S*) -> (\S.*)$/.exec(l);
      if (!m) return problems.push(seed + ":" + (i + 1) + ': a dynamic line reads "# run-checks: dynamic <file>:<line> <the argument as written, in single quotes when it holds a space> -> <paths>"');
      const arg = m[2].startsWith("'") ? m[2].slice(1, -1) : m[2];
      const paths = m[3] === "none" ? [] : m[3].split(" ").flatMap((p) => {
        const hit = matching(p);
        if (!hit.length) problems.push(seed + ":" + (i + 1) + ": the dynamic line names " + p + ", which git ls-files does not list with that exact case");
        return hit;
      });
      dynamic.set(m[1] + " " + arg, { at: i + 1, key: m[1], arg, paths, sites: 0 });
    });
    const judged = judgedBy[seed] || [];
    const runSites = new Set(), testRuns = new Set(), judgedFiles = new Map();
    const effective = (by) => [...by].filter((b) => !(b.endsWith("#text") && [...by].some((k) => k !== b && k.startsWith(b.slice(0, -5)))));
    const covered = (rel, by) => judged.some((j) => j.re.test(rel) && (((j.via || []).includes(by) && runSites.has(by)) || testRuns.has(by) || by === seed + "#text" || judgedFiles.get(by.replace(/(?::\d+|#\w+)$/, "")) === j));
    const from = new Map([[seed, "a seed"]]);
    const namers = new Map([[seed, new Set()]]);
    const runs = new Set();
    const queue = [seed];
    const name = (rel, by, run) => {
      if (!namers.has(rel)) { namers.set(rel, new Set()); from.set(rel, by); }
      namers.get(rel).add(by);
      if (run) runs.add(rel);
      queue.push(rel);
    };
    const relative = (file, spec) => {
      const tried = [];
      for (let at = file; from.has(at); at = from.get(at).replace(/(?::\d+|#\w+)$/, "")) tried.push(resolve(path.posix.dirname(at), spec));
      return tried.find(isFile) || tried[0];
    };
    const defs = new Map(), loadEdges = [], movedFiles = new Set(pre), walkedAs = new Map(), leaving = new Set();
    const defsOf = (file) => defs.get(file) || defs.set(file, new Set()).get(file);
    const reach = (rel, by, run, site) => {
      name(rel, by, run);
      if (site.loads) loadEdges.push([by.replace(/(?::\d+|#\w+)$/, ""), rel]);
      if (site.moved) movedFiles.add(rel);
    };
    const commands = [];
    const answered = new Set();
    const answer = (file, site, extra) => {
      const key = file + ":" + site.line;
      const listed = dynamic.get(key + " " + site.arg);
      if (!listed) {
        problems.push(seed + ": " + key + " " + site.word + " " + site.arg + " " + (site.why || "names no file the walk can read (a variable, a computed name, a cd and then a relative name)") + ". Fix: name the file as one string literal, or add the line \"# run-checks: dynamic " + key + " " + quoteArg(site.arg) + " -> <the repo paths it loads or runs, or none>\" to " + seed + (extra || ""));
        return null;
      }
      if (++listed.sites === 2) problems.push(seed + ":" + listed.at + ": " + key + " " + quoteArg(site.arg) + " holds 2 sites, and one dynamic line answers one site. Fix: put each on its own line");
      if (!site.loads) runSites.add(key);
      if (site.test && file === seed) testRuns.add(key);
      for (const p of listed.paths) reach(p, key, !site.loads, site);
      return listed;
    };
    const judge = (file, site, js, text, own) => {
      const key = file + ":" + site.line;
      if (site.form === "command") return commands.push({ file, site, own });
      if (site.form === "code" && site.code !== null && site.code !== undefined) {
        const inner = site.lang === "js" ? jsScan(site.code, site.moved) : shellScan(site.code, site.moved);
        if (site.word === "trap" && inner.defines) inner.defines.forEach((d) => defsOf(file).add(d));
        const scope = site.word === "trap" ? own : new Set(inner.defines || []);
        for (const s of inner.sites) judge(file, { ...s, line: site.line, ...(site.lang === "js" && s.form === "fileRelative" ? (site.moved ? { form: "dynamic" } : { form: "repoPath", spec: resolve("", s.spec) }) : {}) }, site.lang === "js", null, scope);
        return;
      }
      if (site.form === "repoPath" || site.form === "fileRelative") {
        const rel = site.form === "fileRelative" ? (js ? resolve(path.posix.dirname(file), site.spec) : relative(file, site.spec)) : path.posix.normalize(site.spec);
        if (isFile(rel)) {
          if (!/node_modules/.test(rel)) {
            if (site.test && file === seed) testRuns.add(key);
            if (!site.loads) runSites.add(key);
            reach(rel, site.loads ? file + "#load" : key, !site.loads, site);
          }
          return;
        }
      }
      const listed = answer(file, site.form === "code" ? { ...site, form: "dynamic" } : site);
      if (!listed || text === null) return;
      if (js) {
        const start = site.line > 1 ? text.split("\n").slice(0, site.line - 1).join("\n").length + 1 : 0;
        const within = text.split("\n")[site.line - 1].indexOf(site.arg.replace(/^\.\.\./, ""));
        for (const src of jsSources(text, site.arg, site.at !== undefined ? site.at : start + Math.max(within, 0))) {
          if (src.value === null && answered.has(file + ":" + src.line + " " + src.arg)) continue;
          if (src.value === null && answered.add(file + ":" + src.line + " " + src.arg)) answer(file, { line: src.line, word: "the value", arg: src.arg, form: "dynamic", why: "sets a value of " + quoteArg(site.arg) + " (used at " + key + ") that the walk cannot compute", loads: site.loads });
          else if (site.form === "code") { const sc = shellScan(src.value, site.moved); for (const s of sc.sites) judge(file, { ...s, line: src.line }, false, null, sc.defines); }
          else if (isFile(src.value)) reach(src.value, key, !site.loads, site);
          else if (isFile(resolve(path.posix.dirname(file), src.value) || "")) reach(resolve(path.posix.dirname(file), src.value), key, !site.loads, site);
          else problems.push(seed + ": " + file + ":" + src.line + " gives " + quoteArg(site.arg) + " (used at " + key + ") the value " + src.value + ", which is no tracked file");
        }
      } else {
        const { assigns } = shellScan(text);
        for (const v of new Set((site.arg.match(/\$\{?([A-Za-z_]\w*)/g) || []).map((x) => x.replace(/^\$\{?/, "")))) {
          for (const a of assigns.get(v) || []) if (!a.literal && !answered.has(file + ":" + a.line + " " + a.raw) && answered.add(file + ":" + a.line + " " + a.raw)) answer(file, { line: a.line, word: v + "=", arg: a.raw, form: "dynamic", why: "sets $" + v + " (used at " + key + ") to a value that is not a literal", loads: site.loads });
        }
      }
    };
    top.forEach((l, i) => {
      if (!l.startsWith("# run-checks: toolchain ")) return;
      for (const s of shellScan(l.slice("# run-checks: toolchain ".length)).sites) judge(seed, { ...s, line: i + 1 }, false, null);
    });
    const walked = new Set();
    while (queue.length) {
      const file = queue.shift();
      const run = runs.has(file) && judged.some((j) => j.re.test(file) && !j.opaque && [...namers.get(file)].some((b) => (j.via || []).includes(b) || testRuns.has(b) || (/:\d+$/.test(b) && judgedFiles.get(b.replace(/:\d+$/, "")) === j)));
      const loader = !run && judged.find((j) => j.re.test(file) && loadEdges.some(([a, b]) => b === file && judgedFiles.get(a) === j));
      if (walked.has(file) || (file !== seed && !run && !loader && effective(namers.get(file)).every((by) => covered(file, by)))) continue;
      walked.add(file);
      if (run || loader) judgedFiles.set(file, loader || judged.find((j) => j.re.test(file)));
      if (!isFile(file)) { problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is no file; fix the name or the walk"); continue; }
      const text = fs.readFileSync(path.join(repo, file), "utf8");
      const js = /\.[cm]?js$/.test(file) || /^#!.*\bnode\b/.test(text.split("\n")[0]);
      if (!js && /\.(?:py|rb|pl)$/.test(file)) { problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is a file whose sites the walk cannot read. Fix: run it through a shell or node helper the walk reads"); continue; }
      walkedAs.set(file, movedFiles.has(file));
      const scan = js ? jsScan(text, movedFiles.has(file)) : shellScan(text, movedFiles.has(file));
      const words = js ? jsCode(text, true) : scan.words.join("\n");
      for (const m of words.matchAll(LITERAL)) if (runnable(m[1]) && !/node_modules|\.test\.js$/.test(m[1])) name(m[1], file + "#text");
      if (!js) for (const m of words.matchAll(RELATIVE)) if (runnable(relative(file, m[1]))) name(relative(file, m[1]), file + "#text");
      if (scan.defines) scan.defines.forEach((d) => defsOf(file).add(d));
      if (scan.leaves) leaving.add(file);
      for (const site of scan.sites) judge(file, site, js, text);
    }
    if ([...movedFiles].some((f) => walkedAs.get(f) === false)) {
      problems.length = mark;
      seeds.push([seed, movedFiles]);
      continue;
    }
    for (const p of new Set(loadEdges.filter(([, b]) => leaving.has(b)).map(([a, b]) => seed + ": " + b + " changes the folder outside a subshell and " + a + " sources it, so the walk would read the rest of " + a + " from the wrong folder. Fix: put the cd inside ( ... ) or $( ... ) in " + b))) problems.push(p);
    const plainPath = (a) => path.posix.normalize(a.replace(/["']/g, "").replace(/^\$\{?[A-Za-z_]\w*\}?\//, ""));
    const ctx = { followed: (a) => namers.has(plainPath(a)), script: (a) => { const p = plainPath(a); return !/^\/dev\//.test(p) && (!/\.\w+$/.test(path.posix.basename(p)) || runnable(p) || namers.has(p)); } };
    const sameProcess = (file) => {
      const seen = new Set([file]);
      for (let up; (up = [...new Set(loadEdges.filter(([, b]) => b === [...seen].pop()).map(([a]) => a))]).length === 1 && !seen.has(up[0]) && !runs.has([...seen].pop());) seen.add(up[0]);
      const tree = new Set([[...seen].pop()]);
      for (const f of tree) for (const [a, b] of loadEdges) if (a === f) tree.add(b);
      return new Set([...tree].flatMap((f) => [...(defs.get(f) || [])]));
    };
    for (const { file, site, own } of commands) {
      const rule = ALLOW.get(site.word);
      if (rule && !(rule.unless && rule.unless(site.args || [], ctx))) continue;
      if (!rule && !site.wrapped && (own || sameProcess(file)).has(site.word)) continue;
      answer(file, { ...site, arg: site.arg, why: rule ? "is " + site.word + " in a form that can run a file or code (" + site.word + " " + rule.why + " only)" : "is a command the walk does not know: not on ALLOW in scripts/verify/lib/pin-walk.js and no function of this check" });
    }
    for (const d of dynamic.values()) if (!d.sites) problems.push(seed + ":" + d.at + ": the dynamic line names " + d.key + " " + quoteArg(d.arg) + ", where the walk finds no such site. Fix: point it at the site's file:line and argument now, or remove it");
    for (const j of judged) for (const key of (j.via || []).filter((k) => !runSites.has(k))) problems.push(seed + ": the JUDGED entry " + j.re + " names via " + key + ", which is no listed run site");
    for (const [rel, by] of namers) {
      if (rel === seed || runners.includes(rel) || isHarness(rel) || !isFile(rel) || effective(by).every((b) => covered(rel, b))) continue;
      problems.push(seed + ": " + rel + " (named by " + effective(by).find((b) => !covered(rel, b)).replace(/#\w+$/, "") + ") is on no list. Fix: " + (seed.includes("/checks.d/")
        ? 'add the line "# run-checks: runner ' + rel + '" in the first 10 lines of ' + seed + ", or a JUDGED entry with the reason when the check judges that file"
        : "add it to HARNESS in scripts/verify/lib/changed-paths.js"));
    }
    for (const rel of (mustReach[seed] || []).filter((r) => !namers.has(r))) problems.push(seed + ": the walk no longer reaches " + rel);
  }
  return problems;
}

module.exports = { pinProblems };
