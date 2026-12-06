"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { isHarness } = require("./changed-paths");

const env = { ...process.env };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

const { ALLOW, WRAPPERS, LOAD_FLAGS, NODE_VALUE, NODE_SAFE } = require("./pin-rules");
const { STRING, jsCode, closing, parts, jsSources } = require("./pin-js");
const REL = /^\.{1,2}(?:\/|$)/;

let shellParser = null;
// Every seed walks the shared helpers again (the hooks share clean-env.sh and the review libraries), so each text is
// parsed once.
const parsed = new Map();
function parseShell(text) {
  if (!shellParser) shellParser = require("../check-shell-pipefail").loadShellParser();
  if (!parsed.has(text)) {
    try {
      parsed.set(text, { tree: shellParser.parse(text, { variant: shellParser.LangVariant.LangBash }) });
    } catch (error) {
      parsed.set(text, { error });
    }
  }
  const { tree, error } = parsed.get(text);
  if (error) throw error;
  return tree;
}

// "$(dirname "$0")" names the folder of the check bash runs, not of the file it sources, so it resolves from the
// process entry; "${BASH_SOURCE[0]}" and $SCRIPT_DIR name the file's own folder.
const DIR = /\$\(dirname "\$\{BASH_SOURCE\[0\]\}"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$\{SCRIPT_DIR\}|\$SCRIPT_DIR\b/g;
// /bin/bash, /usr/bin/env, /usr/bin/find and the like run the same program as the bare name. Only a hook or settings
// walk reads them so: a check answers these sites on its own dynamic lines today.
const ABS_BIN = /^\/(?:usr\/)?(?:local\/)?s?bin\/([\w.+-]+)$/;
const DIR_ZERO = /\$\(dirname (?:-- )?"\$0"\)|\$\{0%\/\*\}/g;
const FOLDER = /^"\$\(cd "\$\(dirname "\$\{BASH_SOURCE\[0\]\}"\)" && pwd(?: -P)?\)"$/;
const FOLDER_ZERO = /^("?)(?:\$\((?:CDPATH= )?cd (?:-- )?"(?:\$\(dirname (?:-- )?"\$0"\)|\$\{0%\/\*\})" && pwd(?: -P)?\)|\$\{0%\/\*\})\1$/;
const TOP = /^"?\$(?:\{PARENTODO_CHECK_ROOT\b.*\}|PARENTODO_CHECK_ROOT|\(git rev-parse --show-toplevel\))"?$/s;
const INLINE_ZERO = /\$\((?:CDPATH= )?cd (?:-- )?"(?:\$\(dirname (?:-- )?"\$0"\)|\$\{0%\/\*\})" && pwd(?: -P)?\)/g;
const INLINE_DIR = /\$\((?:CDPATH= )?cd (?:-- )?"\$\(dirname (?:-- )?"\$\{BASH_SOURCE\[0\]\}"\)" && pwd(?: -P)?\)/g;
function shellArg(word, folders, values = null) {
  const plain = (values ? word.replace(INLINE_ZERO, "$(dirname \"$0\")").replace(INLINE_DIR, "$(dirname \"${BASH_SOURCE[0]}\")").replace(/\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)/g, (m, a, b) => (values.has(a || b) ? values.get(a || b) : m)) : word).replace(DIR_ZERO, "@DIR0@").replace(DIR, "@DIR@").replace(/\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)/g, (m, a, b) => (folders.has(a || b) ? (folders.get(a || b) ? "@DIR0@" : "@DIR@") : m)).replace(/["']/g, "");
  const zero = /^@DIR0@\/([\w.\/-]+)$/.exec(plain);
  if (zero) return { form: "dollarRelative", spec: zero[1] };
  const rel = /^@DIR@\/([\w.\/-]+)$/.exec(plain);
  if (rel) return { form: "fileRelative", spec: rel[1] };
  const rooted = /^(?:\$\{?[A-Za-z_]\w*\}?\/)?([\w.\/-]+)$/.exec(plain);
  return rooted && !/^\.\.?$/.test(rooted[1]) ? { form: "repoPath", spec: rooted[1].replace(/^\.\//, "") } : { form: "dynamic" };
}
function nodeOperands(args, site) {
  const out = [];
  let test = false;
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    // node runs no code for these only before its script; after it they are the script's own options. Under --test,
    // node reads options after a file too and still runs every file (measured on node 25).
    if (a.text && /^(?:--version|-v|--help|-h)$/.test(a.text)) {
      if (test && out.some((o) => o.test)) continue;
      return out;
    }
    if (a.text === "--test") test = true;
    else if (a.text && LOAD_FLAGS.test(a.text) && args[i + 1]) out.push({ ...site, ...args[++i].site, loads: true });
    else if (a.text && /^--(?:eval|print)=/.test(a.text)) {
      out.push({ ...site, arg: a.raw, form: "dynamic" });
      if (!test) return out;
    } else if (a.text && /^--(?:require|import|loader|experimental-loader)=/.test(a.text)) out.push({ ...site, arg: a.raw, form: "dynamic", loads: true });
    else if (a.text && /^-(?:e|p|-eval|-print)$/.test(a.text)) {
      if (test) { out.push({ ...site, arg: a.raw, form: "dynamic" }); continue; }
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

// The escapes of bash's $'...' quoting, so a $'\x2d' word reads as the "-" bash gives the command. \u and \U differ
// between bash 3.2 (/bin/bash) and 5, and a NUL ends the word in 3.2, so those words are not literal (null).
const ANSI_C = { a: "\x07", b: "\b", e: "\x1b", E: "\x1b", f: "\f", n: "\n", r: "\r", t: "\t", v: "\v", "\\": "\\", "'": "'", '"': '"', "?": "?" };
function ansiC(body) {
  if (/\\[uU]/.test(body)) return null;
  const word = body.replace(/\\(x[0-9A-Fa-f]{1,2}|[0-7]{1,3}|c.|.)/gs, (m, e) =>
    e[0] === "x" && e.length > 1 ? String.fromCharCode(parseInt(e.slice(1), 16)) : /^[0-7]/.test(e) ? String.fromCharCode(parseInt(e, 8) & 255)
      : e[0] === "c" && e.length === 2 ? String.fromCharCode(e.charCodeAt(1) & 31) : ANSI_C[e] ?? m);
  return word.includes("\0") ? null : word;
}
const lineIn = (buf, at) => { let n = 1; for (let i = 0; i < at; i++) if (buf[i] === 10) n++; return n; };
function wordText(w, param) {
  let s = "";
  for (const p of w.parts) {
    if (p.type === "Lit") s += p.value.replace(/\\([\s\S])/g, "$1");
    else if (p.type === "SglQuoted" && (!p.dollar || ansiC(p.value) !== null)) s += p.dollar ? ansiC(p.value) : p.value;
    else if (p.type === "DblQuoted" && p.parts.every((q) => q.type === "Lit" || (param && plainParam(q)))) s += p.parts.map((q) => (q.type === "Lit" ? q.value.replace(/\\([$\x60"\\\n])/g, (m, c) => (c === "\n" ? "" : c)) : param(q))).join("");
    else return null;
  }
  return s;
}
const plainParam = (p) => p.type === "ParamExp" && !p.exp && !p.repl && !p.slice && !p.length && !p.excl && !p.index && !p.width && !(p.modifiers || []).length;
const plainWord = (w) => !w || w.parts.every((p) => p.type === "Lit" || p.type === "SglQuoted" || plainParam(p) || (p.type === "DblQuoted" && p.parts.every((q) => q.type === "Lit" || plainParam(q))));

// A file is read in the language its run site uses. Its name and its first line are separate claims, and the walk fails
// when a claim disagrees with the run site or with the other claim, instead of trusting either.
const JS_NAME = /\.[cm]?js$/;
const SH_NAME = /\.(?:sh|bash|zsh|ksh|dash)$/;
const INTERPRETER = { node: "js", nodejs: "js", bash: "sh", sh: "sh", zsh: "sh", ksh: "sh", dash: "sh" };
const JS_WORDS = new Set(["node", "require", "import"]);
const SH_WORDS = new Set(["source", ".", "bash", "sh", "zsh", "dash", "ksh"]);
const languageName = (lang) => (lang === "js" ? "JavaScript" : "a shell script");
const siteLang = (site) => (JS_WORDS.has(site.word) ? "js" : SH_WORDS.has(site.word) ? "sh" : null);
function declaredLangs(file, text) {
  const name = JS_NAME.test(file) ? "js" : SH_NAME.test(file) ? "sh" : null;
  let shebang = null;
  const first = text.split("\n")[0];
  if (first.startsWith("#!")) {
    const words = first.slice(2).trim().split(/\s+/);
    let at = 0;
    if (path.posix.basename(words[0] || "") === "env") while (at < words.length && (at === 0 || /^-/.test(words[at] || "") || /^[A-Za-z_]\w*=/.test(words[at] || ""))) at++;
    shebang = INTERPRETER[path.posix.basename(words[at] || "")] || null;
  }
  return { name, shebang };
}
// "#!/usr/bin/env -S node -r ./x" runs that command, options included, and Darwin runs "#!/usr/bin/env node -r ./x"
// the same way without -S; the walk reads the words after env's own options as a command of line 1. The kernel hands
// the interpreter this file as its operand, so a bare interpreter reads no stdin and names no site.
function shebangSites(text) {
  const m = /^#!\s*\S*\/env\s+(.+)$/.exec(text.split("\n")[0]);
  if (!m) return [];
  const words = m[1].trim().split(/\s+/).filter(Boolean);
  let at = 0;
  while (at < words.length) {
    const w = words[at];
    if (w === "--") { at++; break; }
    if (/^(?:-S|--split-string|-i|--ignore-environment|-0|--null)$/.test(w)) { at++; continue; }
    if (/^(?:-u|--unset)$/.test(w)) { at += 2; continue; }
    if (/^--unset=|^-u./.test(w) || /^[A-Za-z_]\w*=/.test(w)) { at++; continue; }
    break;
  }
  return shellScan(words.slice(at).join(" ")).sites.filter((site) => !(site.form === "dynamic" && site.arg === "(stdin)")).map((site) => ({ ...site, line: 1 }));
}

function shellScan(text, moved = false, reach = false) {
  const buf = Buffer.from(text);
  const raw = (n) => buf.subarray(n.start, n.end).toString();
  const sites = [], words = [], defines = new Set(), assigns = new Map(), calls = [], folders = new Map(), cds = [], moves = moved ? [[1, Infinity]] : [];
  const assign = (name, line, literal, value) => (assigns.get(name) || assigns.set(name, []).get(name)).push({ line, literal, raw: value });
  let file;
  try {
    file = parseShell(text);
  } catch (error) {
    return { sites: [{ line: 1, word: "", arg: "", form: "fail", why: "the shell parser refuses the file (" + String(error.message).split("\n")[0] + ")" }], words, defines, assigns };
  }
  const values = reach ? new Map() : null;
  const operand = (w) => ({ text: wordText(w), raw: raw(w), code: w && wordText(w), site: { arg: raw(w), ...shellArg(raw(w), folders, values) } });
  const command = (args, line) => {
    const site = { line, word: raw(args[0]), arg: raw(args[0]) };
    let k = 0;
    for (;;) {
      let name = wordText(args[k]);
      if (name === null) return [{ ...site, ...shellArg(raw(args[k]), folders, values), word: raw(args[k]), arg: raw(args[k]) }];
      if (reach && ABS_BIN.test(name)) name = ABS_BIN.exec(name)[1];
      const rest = args.slice(k + 1);
      const texts = rest.map((w) => wordText(w) || raw(w));
      const literal = rest.map((w) => wordText(w) !== null);
      if (name.includes("/") || (name.startsWith(".") && name !== ".")) return [{ ...site, word: name, ...shellArg(raw(args[k]), folders, values) }];
      if (reach && name === "env") {
        let j = 0;
        while (texts[j] !== undefined && /^(?:-[i0u]+|--ignore-environment|--null|--unset|[A-Za-z_]\w*=.*)$/.test(texts[j])) j += /^(?:-[i0]*u|--unset)$/.test(texts[j]) ? 2 : 1;
        if (texts[j] === undefined) return [];
        if (texts[j].startsWith("-")) return [{ ...site, word: name, arg: raw(rest[j]), form: "dynamic", why: "is env with an option the walk does not read" }];
        k += j + 1;
        continue;
      }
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
      const undecoded = rest.some((w) => w.parts.some((p) => p.type === "SglQuoted" && p.dollar && ansiC(p.value) === null));
      return [{ ...site, word: name, form: "command", args: texts, literal, undecoded, wrapped: k > 0 }];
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
  for (const [name, list] of assigns) {
    // here="${0%/*}"; [ "$here" != "$0" ] || here=. is dirname "$0" written out.
    if (list.every((a) => FOLDER_ZERO.test(a.raw) || (reach && a.raw === ".")) && list.some((a) => FOLDER_ZERO.test(a.raw))) folders.set(name, true);
    else if (list.every((a) => FOLDER.test(a.raw))) folders.set(name, false);
  }
  // x="$hooks_dir/../../verify/lib/gate-stamp.js"; node "$x": a variable whose every assignment is the same path the
  // walk reads stands for that path.
  if (reach) for (const [name, list] of assigns) {
    if (!folders.has(name) && list.every((a) => a.raw === list[0].raw) && shellArg(list[0].raw, folders).form !== "dynamic") values.set(name, list[0].raw.replace(/^"(.*)"$/, "$1"));
  }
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

const CHILD = /^(?:node:)?child_process$/;
const CHILD_CALLS = /^(?:execFileSync|execFile|execSync|exec|spawnSync|spawn|fork)$/;
const NEVER = /^(?:node:)?(?:module|vm|worker_threads)$/;
const BANNED = /(?<![\w$])(?:createRequire|Worker|eval\s*\(|eval(?![\w$])|Function\s*\(|vm\s*\.|module\s*\.\s*require|module\s*\[|process\s*\.\s*(?:dlopen|binding|execve))/g;
function jsScan(text, moved = false, reach = false) {
  const code = jsCode(text);
  const cwdMoved = moved || /process\s*\.\s*chdir\b/.test(code);
  const lineOf = (i) => text.slice(0, i).split("\n").length;
  const lit = (a, b) => { const m = STRING.exec(text.slice(a, b)); return m ? m[2] : null; };
  const sites = [];
  const calls = new Set();
  const fail = (i, arg, why) => sites.push({ line: lineOf(i), word: arg, arg, form: "fail", why });
  // Outside strings, comments and regexes, a backslash can only be a unicode escape in an identifier: a
  // backslash-u-0072 before equire spells require to node, so any such escape fails instead of being read as its name.
  for (const m of code.matchAll(/\\u/g)) fail(m.index, "\\u", "a \\u escape in code can spell a name the walk cannot read");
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
    // An escape or a computed key can spell shell, so the options may name it only as plain text.
    const keys = options.replace(/"(?:[^"\\\n]|\\.)*"(?!\s*:)|'(?:[^'\\\n]|\\.)*'(?!\s*:)|`(?:[^`\\]|\\.)*`(?!\s*:)/g, '""');
    if (/\bshell\b|\\|\[[^\]]*\]\s*:/.test(keys)) { sites.push({ ...site, arg: "shell: (a shell runs the line)", form: "dynamic" }); continue; }
    const program = lit(...prog);
    const progRaw = text.slice(...prog).trim();
    if (/^exec(?:Sync)?$/.test(kind)) { sites.push(program === null ? { ...site, arg: progRaw, form: "dynamic" } : { ...site, arg: progRaw, form: "code", lang: "sh", code: program }); continue; }
    if (kind === "fork") { sites.push(program === null ? { ...site, arg: progRaw, form: "dynamic" } : { ...site, arg: progRaw, form: rooted, spec: program }); continue; }
    const elements = list && /^\s*\[/.test(code.slice(...list)) ? (() => {
      const a = code.indexOf("[", list[0]), end = closing(code, a);
      return code.slice(end + 1, list[1]).trim() ? null : parts(code, a + 1, end);
    })() : null;
    const operands = elements ? elements.map(([a, b]) => {
      const t = lit(a, b), r = text.slice(a, b).trim();
      return { text: t, raw: r, code: t, site: t === null ? { arg: r, form: "dynamic" } : { arg: r, form: rooted, spec: t } };
    }) : null;
    if (program === null && progRaw !== "process.execPath") { sites.push({ ...site, arg: progRaw, form: "dynamic" }); continue; }
    const name = program === null ? "node" : path.basename(program);
    if (program !== null && !(reach && ABS_BIN.test(program)) && (program.includes("/") || program.startsWith("."))) { sites.push({ ...site, arg: progRaw, form: rooted, spec: program }); continue; }
    if (!operands && /^(?:node|bash|sh|zsh)$/.test(name)) { sites.push({ ...site, arg: list ? text.slice(...list).trim() : "(no operands)", form: "dynamic" }); continue; }
    if (name === "node") { sites.push(...nodeOperands(operands, { ...site, word: "node" })); continue; }
    if (/^(?:bash|sh|zsh)$/.test(name)) {
      const at = operands.findIndex((o) => !/^-(?!c$|s$)/.test(o.text || ""));
      if (at < 0 || operands[at].text === "-s") sites.push({ ...site, word: name, arg: "(stdin)", form: "dynamic" });
      else if (operands[at].text === "-c") sites.push({ ...site, word: name, form: "code", lang: "sh", code: operands[at + 1] && operands[at + 1].text, arg: operands[at + 1] ? operands[at + 1].raw : "-c" });
      else sites.push({ ...site, word: name, ...operands[at].site });
      continue;
    }
    sites.push({ ...site, word: name, arg: progRaw, form: "command", args: operands ? operands.map((o) => (o.text === null ? o.raw : o.text)) : null, literal: operands ? operands.map((o) => o.text !== null) : null, js: true });
  }
  return { sites, code };
}

// A git hook and an agent-settings hook command run on every commit, push or agent session, so a scripts/tools file
// they reach must be on a list as one a check reaches is. Neither file can hold a "# run-checks:" line, so their walk
// follows run and load sites, counts every scripts/tools name it reads, and judges only those names.
const SETTINGS = ".claude/settings.json";
const REACH_SEEDS = [/^scripts\/build\/git-hooks\//, /^\.claude\/settings\.json$/];
function settingsCommands(repo) {
  // Each "command" string sits on its own line of the file, so a site's line is the line a reader finds it on.
  const json = fs.readFileSync(path.join(repo, SETTINGS), "utf8");
  const lines = json.split("\n").map(() => "");
  for (const m of json.matchAll(/"command"\s*:\s*("(?:[^"\\]|\\.)*")/g)) {
    const at = json.slice(0, m.index).split("\n").length - 1;
    lines[at] = (lines[at] ? lines[at] + " ; " : "") + JSON.parse(m[1]).replace(/\$\{?CLAUDE_PROJECT_DIR\}?/g, ".");
  }
  return lines.join("\n");
}

const quoteArg = (arg) => (/\s/.test(arg) ? "'" + arg + "'" : arg);

// reached, when given, maps each seed to the paths its walk names, for pin-walk-reach.js.
function pinProblems(repo, { judged: judgedBy = {}, mustReach = {}, answers = [], reached = null } = {}) {
  const LITERAL = /(?<!(?:\$HOME|\.claude)\/)((?:scripts|functions|\.claude)\/[A-Za-z0-9_.\/-]*[A-Za-z0-9_-])\/?(?![\w\/-])/g;
  const RELATIVE = /(?:\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$SCRIPT_DIR|\$\{SCRIPT_DIR\})\/([A-Za-z0-9_.\/-]*[A-Za-z0-9_-])/g;
  // path.join(__dirname, "..", "tools", "x.js") and path.resolve(root, "scripts/tools") name a file as plainly as one
  // literal does, so the text scan reads the literal segments of such a call as one path.
  const JOINED = /\bpath\.(?:posix\.)?(?:join|resolve)\(\s*(__dirname|[A-Za-z_$][\w$]*|"[^"\\\n]*"|'[^'\\\n]*')((?:\s*,\s*(?:"[^"\\\n]*"|'[^'\\\n]*'))*)\s*,?\s*\)/g;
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
  const readDynamic = (lines, into) => {
    for (const [at, l] of lines) {
      const m = /^# run-checks: dynamic (\S+:\d+) ('[^']*'|[^\s']\S*) -> (\S.*)$/.exec(l);
      if (!m) { problems.push(at + ': a dynamic line reads "# run-checks: dynamic <file>:<line> <the argument as written, in single quotes when it holds a space> -> <paths>"'); continue; }
      const arg = m[2].startsWith("'") ? m[2].slice(1, -1) : m[2];
      const paths = m[3] === "none" ? [] : m[3].split(" ").flatMap((p) => {
        const hit = matching(p);
        if (!hit.length) problems.push(at + ": the dynamic line names " + p + ", which git ls-files does not list with that exact case");
        return hit;
      });
      into.set(m[1] + " " + arg, { at, key: m[1], arg, paths, sites: 0 });
    }
  };
  // A check answers a site it cannot read on a "# run-checks: dynamic" line of its own. A hook or the settings cannot
  // hold one, so the caller answers their sites (answers, the same text after "# run-checks: dynamic "); an answer is a
  // fact about a site, shared by every hook and settings walk that reaches it.
  const shared = new Map();
  readDynamic(answers.map((a, i) => ["answers[" + i + "]", "# run-checks: dynamic " + a]), shared);
  for (const c of checks.filter((c) => head(c).slice(10).some((l) => l.startsWith("# run-checks: ") && !l.startsWith("# run-checks: dynamic ")))) problems.push(c + ": run-checks.sh reads the # run-checks: lines of a check in its first 10 lines only");
  const pushRange = checks.filter((c) => head(c).slice(0, 10).includes("# run-checks: push-range"));
  const pushRunners = new Set(pushRange.flatMap((c) => head(c).slice(0, 10).filter((l) => l.startsWith("# run-checks: runner ")).map((l) => l.slice("# run-checks: runner ".length))));
  const seeds = [...pushRange, "scripts/verify/run-checks.sh", ...tracked.filter((rel) => REACH_SEEDS.some((re) => re.test(rel)))].map((seed) => [seed, new Set()]);
  for (const [seed, pre] of seeds) {
    const mark = problems.length;
    const reachOnly = REACH_SEEDS.some((re) => re.test(seed));
    const top = head(seed).slice(0, 10);
    const runners = top.filter((l) => l.startsWith("# run-checks: runner ")).map((l) => l.slice("# run-checks: runner ".length));
    for (const rel of runners.filter((r) => !trackedSet.has(r))) problems.push(seed + ": the runner line names " + rel + ", which git ls-files does not list with that exact case, so run-checks.sh never matches it");
    const dynamic = new Map();
    readDynamic(head(seed).map((l, i) => [seed + ":" + (i + 1), l]).filter(([, l]) => l.startsWith("# run-checks: dynamic ")), dynamic);
    const judged = judgedBy[seed] || [];
    const runSites = new Set(), testRuns = new Set(), judgedFiles = new Map();
    const effective = (by) => [...by].filter((b) => !(b.endsWith("#text") && [...by].some((k) => k !== b && k.startsWith(b.slice(0, -5)))));
    const covered = (rel, by) => judged.some((j) => j.re.test(rel) && (((j.via || []).includes(by) && (reachOnly || runSites.has(by))) || testRuns.has(by) || (!reachOnly && by === seed + "#text") || judgedFiles.get(by.replace(/(?::\d+|#\w+)$/, "")) === j));
    const from = new Map([[seed, "a seed"]]);
    const namers = new Map([[seed, new Set()]]);
    const runs = new Set();
    const queue = [seed];
    // A scripts/tools folder named whole (a cd target, a PYTHONPATH entry) reaches every runnable file under it. Only
    // there: HARNESS takes no scripts/tools file by its folder, while other folders a check names are the base of the
    // files it names, which the walk reads site by site.
    const nameText = (rel, by) => {
      const files = runnable(rel) ? [rel] : /^scripts\/tools(?:\/|$)/.test(rel) ? tracked.filter((t) => t.startsWith(rel + "/") && runnable(t)) : [];
      for (const f of files) name(f, by);
    };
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
    // The language each run site gives a file, the entry file whose $0 its process sees (a source keeps the entry, a run
    // starts a new one), and the file that names it.
    const languages = new Map(), entries = new Map([[seed, seed]]);
    const defsOf = (file) => defs.get(file) || defs.set(file, new Set()).get(file);
    const reach = (rel, by, run, site, fromFile) => {
      name(rel, by, run);
      if (site.loads) loadEdges.push([by.replace(/(?::\d+|#\w+)$/, ""), rel]);
      if (site.moved) movedFiles.add(rel);
      const lang = siteLang(site);
      if (lang) {
        if (!languages.has(rel)) languages.set(rel, new Set());
        languages.get(rel).add(lang);
      }
      entries.set(rel, run ? rel : entries.get(fromFile) || rel);
    };
    const commands = [];
    const answered = new Set();
    const answer = (file, site, extra) => {
      const key = file + ":" + site.line;
      const listed = !(reachOnly && site.form === "fail") && (dynamic.get(key + " " + site.arg) || (reachOnly && shared.get(key + " " + site.arg)));
      if (!listed) {
        const line = key + " " + quoteArg(site.arg) + " -> <the repo paths it loads or runs, or none>";
        problems.push(seed + ": " + key + " " + site.word + " " + site.arg + " " + (site.why || "names no file the walk can read (a variable, a computed name, a cd and then a relative name)") + ". Fix: " + (reachOnly && site.form === "fail" ? "write it in a form the walk reads"
          : reachOnly ? 'name the file as one string literal, or add the answer "' + line + '" to scripts/verify/lib/pin-walk-hook-answers.js'
            : 'name the file as one string literal, or add the line "# run-checks: dynamic ' + line + '" to ' + seed + (extra || "")));
        return null;
      }
      if (++listed.sites === 2 && !shared.has(key + " " + site.arg)) problems.push(listed.at + ": " + key + " " + quoteArg(site.arg) + " holds 2 sites, and one dynamic line answers one site. Fix: put each on its own line");
      if (!site.loads) runSites.add(key);
      if (site.test && file === seed) testRuns.add(key);
      for (const p of listed.paths) reach(p, key, !site.loads, site, file);
      return listed;
    };
    const judge = (file, site, js, text, own) => {
      const key = file + ":" + site.line;
      if (site.form === "command") return commands.push({ file, site, own });
      if (site.form === "code" && site.code !== null && site.code !== undefined) {
        const inner = site.lang === "js" ? jsScan(site.code, site.moved, reachOnly) : shellScan(site.code, site.moved, reachOnly);
        if (site.word === "trap" && inner.defines) inner.defines.forEach((d) => defsOf(file).add(d));
        const scope = site.word === "trap" ? own : new Set(inner.defines || []);
        for (const s of inner.sites) judge(file, { ...s, line: site.line, ...(site.lang === "js" && s.form === "fileRelative" ? (site.moved ? { form: "dynamic" } : { form: "repoPath", spec: resolve("", s.spec) }) : {}) }, site.lang === "js", null, scope);
        return;
      }
      if (site.form === "repoPath" || site.form === "fileRelative" || site.form === "dollarRelative") {
        const rel = site.form === "dollarRelative" ? relative(entries.get(file) || file, site.spec)
          : site.form === "fileRelative" ? (js ? resolve(path.posix.dirname(file), site.spec) : relative(file, site.spec))
            : path.posix.normalize(site.spec);
        if (isFile(rel)) {
          if (!/node_modules/.test(rel)) {
            if (site.test && file === seed) testRuns.add(key);
            if (!site.loads) runSites.add(key);
            reach(rel, site.loads ? file + "#load" : key, !site.loads, site, file);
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
          else if (site.form === "code") { const sc = shellScan(src.value, site.moved, reachOnly); for (const s of sc.sites) judge(file, { ...s, line: src.line }, false, null, sc.defines); }
          else if (isFile(src.value)) reach(src.value, key, !site.loads, site, file);
          else if (isFile(resolve(path.posix.dirname(file), src.value) || "")) reach(resolve(path.posix.dirname(file), src.value), key, !site.loads, site, file);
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
      if (reachOnly && (file === "scripts/verify/run-checks.sh" || /^scripts\/verify\/checks\.d\/\d\d-/.test(file))) continue;
      if (walked.has(file) || (file !== seed && !run && !loader && effective(namers.get(file)).every((by) => covered(file, by)))) continue;
      walked.add(file);
      if (run || loader) judgedFiles.set(file, loader || judged.find((j) => j.re.test(file)));
      if (!isFile(file)) { problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is no file; fix the name or the walk"); continue; }
      const text = file === SETTINGS ? settingsCommands(repo) : fs.readFileSync(path.join(repo, file), "utf8");
      const claim = declaredLangs(file, text);
      const runLangs = languages.get(file);
      const runLang = runLangs && runLangs.size === 1 ? [...runLangs][0] : null;
      if (runLangs && runLangs.size > 1) problems.push(seed + ": " + file + " is run as JavaScript and as a shell script. Fix: run it one way");
      else if (runLang && claim.name && runLang !== claim.name) problems.push(seed + ": " + file + " is run as " + languageName(runLang) + " but its name says " + languageName(claim.name) + ". Fix: name the file for the language that runs it");
      else if (runLang && claim.shebang && runLang !== claim.shebang) problems.push(seed + ": " + file + " is run as " + languageName(runLang) + " but its first line says " + languageName(claim.shebang) + ". Fix: give the file a first line for the language that runs it");
      else if (claim.name && claim.shebang && claim.name !== claim.shebang) problems.push(seed + ": " + file + " has a name that says " + languageName(claim.name) + " and a first line that says " + languageName(claim.shebang) + ". Fix: name the file and its first line for one language");
      const js = (runLang || claim.shebang || claim.name) === "js";
      if (!js && /\.(?:py|rb|pl)$/.test(file)) { problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is a file whose sites the walk cannot read. Fix: run it through a shell or node helper the walk reads"); continue; }
      walkedAs.set(file, movedFiles.has(file));
      const scan = js ? jsScan(text, movedFiles.has(file), reachOnly) : shellScan(text, movedFiles.has(file), reachOnly);
      const words = js ? jsCode(text, true) : scan.words.join("\n");
      const literals = [...words.matchAll(LITERAL)].map((m) => m[1]);
      if (js) for (const [, first, rest] of words.matchAll(JOINED)) {
        const segments = [first, ...(rest.match(/"[^"]*"|'[^']*'/g) || [])].map((a) => (/^["']/.test(a) ? a.slice(1, -1) : null));
        const joined = first === "__dirname" ? path.posix.join(path.posix.dirname(file), ...segments.slice(1)) : segments.filter((a) => a !== null).join("/");
        if (first === "__dirname" && !joined.startsWith("..")) literals.push(joined);
        else for (const m of path.posix.normalize(joined).matchAll(LITERAL)) literals.push(m[1]);
      }
      // From a hook, a name in text that no site runs is mostly data (a gate row, a message), so only a scripts/tools
      // name counts there.
      const textName = (rel) => (!reachOnly || /^scripts\/tools(?:\/|$)/.test(rel)) && nameText(rel, file + "#text");
      for (const rel of literals) if (!/node_modules|\.test\.js$/.test(rel)) textName(rel);
      if (!js) for (const m of words.matchAll(RELATIVE)) textName(relative(file, m[1]));
      if (scan.defines) scan.defines.forEach((d) => defsOf(file).add(d));
      if (scan.leaves) leaving.add(file);
      for (const site of scan.sites) judge(file, site, js, text);
      for (const site of shebangSites(text)) judge(file, site, js, text);
    }
    if (reached) reached.set(seed, new Set(namers.keys()));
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
      const unread = site.undecoded || (site.js && !site.args && !(rule && rule.jsUnread === false));
      if (rule && !(rule.unless && (unread || rule.unless(site.args || [], ctx, site)))) continue;
      if (!rule && !site.wrapped && (own || sameProcess(file)).has(site.word)) continue;
      answer(file, { ...site, arg: site.arg, why: rule ? "is " + site.word + " in a form that can run a file or code (" + site.word + " " + rule.why + " only)" : "is a command the walk does not know: not on ALLOW in scripts/verify/lib/pin-walk.js and no function of this check" });
    }
    for (const d of dynamic.values()) if (!d.sites) problems.push(d.at + ": the dynamic line names " + d.key + " " + quoteArg(d.arg) + ", where the walk finds no such site. Fix: point it at the site's file:line and argument now, or remove it");
    if (!reachOnly) for (const j of judged) for (const key of (j.via || []).filter((k) => !runSites.has(k))) problems.push(seed + ": the JUDGED entry " + j.re + " names via " + key + ", which is no listed run site");
    for (const [rel, by] of namers) {
      if (rel === seed || runners.includes(rel) || isHarness(rel) || !isFile(rel) || effective(by).every((b) => covered(rel, b))) continue;
      if (reachOnly && (!/^scripts\/tools\//.test(rel) || pushRunners.has(rel))) continue;
      problems.push(seed + ": " + rel + " (named by " + effective(by).find((b) => !covered(rel, b)).replace(/#\w+$/, "") + ") is on no list. Fix: " + (reachOnly
        ? "add it to HARNESS in scripts/verify/lib/changed-paths.js, to the runner list of the push-range check it changes, or a JUDGED entry with the reason when the naming site does not run it"
        : seed.includes("/checks.d/")
          ? 'add the line "# run-checks: runner ' + rel + '" in the first 10 lines of ' + seed + ", or a JUDGED entry with the reason when the check judges that file"
          : "add it to HARNESS in scripts/verify/lib/changed-paths.js"));
    }
    if (reachOnly) for (const j of judged) for (const key of (j.via || []).filter((k) => ![...namers].some(([rel, by]) => j.re.test(rel) && by.has(k)))) problems.push(seed + ": the JUDGED entry " + j.re + " names via " + key + ", which names no file it matches in this walk");
    for (const rel of (mustReach[seed] || []).filter((r) => !namers.has(r))) problems.push(seed + ": the walk no longer reaches " + rel);
  }
  for (const d of shared.values()) if (!d.sites) problems.push(d.at + ": the answer names " + d.key + " " + quoteArg(d.arg) + ", where no hook or settings walk finds such a site. Fix: point it at the site's file:line and argument now, or remove it");
  return problems;
}

module.exports = { pinProblems };
