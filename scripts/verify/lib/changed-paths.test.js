"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { changedPaths, isHarness, symlinkProblems } = require("./changed-paths");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

// A repo whose second commit moves Sources/A.swift out of Sources, edits b.md and deletes c.md, with the same change
// also staged on top of the first commit in a second checkout of it.
function repo(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => {
    const run = spawnSync("git", args, { cwd: root, encoding: "utf8", env });
    assert.equal(run.status, 0, args.join(" ") + ": " + run.stderr);
    return run.stdout.trim();
  };
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), text);
  };
  git("init", "-q");
  put("Sources/A.swift", "struct A {}\n".repeat(20));
  put("b.md", "b\n");
  put("c.md", "c\n");
  git("add", "-A");
  git("commit", "-qm", "base");
  fs.mkdirSync(path.join(root, "Moved"));
  git("mv", "Sources/A.swift", "Moved/A.swift");
  put("b.md", "b2\n");
  git("add", "b.md");
  git("rm", "-q", "c.md");
  return { root, git };
}

// Review r5 of hooks-targeted: "git mv" out of a folder listed only the new path, and a check that triggers on the
// folder passed --staged.
test("a rename counts as its old and its new path, staged and between commits", (t) => {
  const { root, git } = repo(t);
  const every = ["Moved/A.swift", "Sources/A.swift", "b.md", "c.md"];
  assert.deepEqual(changedPaths({ root, staged: true }).sort(), every);
  git("commit", "-qm", "move");
  assert.deepEqual(changedPaths({ root, from: "HEAD^", to: "HEAD" }).sort(), every);
  assert.deepEqual(changedPaths({ root, from: "HEAD^..HEAD" }).sort(), every);
  assert.deepEqual(changedPaths({ root, from: "HEAD^" }).sort(), every, "from alone compares the working tree");
});

test("side present keeps what the new side holds, deleted the paths that left, and pathspecs limit both", (t) => {
  const { root } = repo(t);
  assert.deepEqual(changedPaths({ root, staged: true, side: "present" }).sort(), ["Moved/A.swift", "b.md"]);
  assert.deepEqual(changedPaths({ root, staged: true, side: "deleted" }).sort(), ["Sources/A.swift", "c.md"]);
  assert.deepEqual(changedPaths({ root, staged: true, paths: ["Sources/*.swift"] }), ["Sources/A.swift"]);
});

test("the command line prints the same list, one per line or NUL-separated, and refuses an unknown argument", (t) => {
  const { root } = repo(t);
  const cli = (...args) => spawnSync(process.execPath, [path.join(__dirname, "changed-paths.js"), ...args], { cwd: root, encoding: "utf8", env });
  assert.equal(cli("--staged", "--", "*.md").stdout, "b.md\nc.md\n");
  assert.equal(cli("--staged", "--deleted", "-z").stdout, "Sources/A.swift\0c.md\0");
  const bad = cli("--cached");
  assert.equal(bad.status, 2);
  assert.match(bad.stderr, /^CHANGED_PATHS: changed-paths\.js: unknown argument --cached/);
  assert.equal(cli("--from", "NOT-A-REV").status, 2, "a git failure is an error, never an empty list");
});

// Review r6 of hooks-targeted: a change to the code that picks how the checks run cannot be judged by a targeted run.
// The imac pre-push of feat/guide-unsubscribe-script (343a161a) ran every functions test for one operator tool.
test("isHarness takes only the runner, the lister, the pass store, the hooks, their installer and the package files", () => {
  for (const rel of ["scripts/verify/run-checks.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/check-stamps.js", "scripts/build/git-hooks/pre-push",
    ".githooks/pre-commit", "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh", "package.json", "package-lock.json", "scripts/package.json", "scripts/tools/package.json"]) {
    assert.ok(isHarness(rel), rel);
  }
  for (const rel of ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/verify/checks.d/50-functions-tests.sh", "scripts/verify/nightly-status.sh",
    "scripts/tools/generate-tokens.js", "scripts/tools/unsubscribe-legacy-guides-order.js", "scripts/verify/run-checks.test.js", "functions/tools/unit-tests.js",
    ".claude/settings.json", "functions/src/index.js", "functions/package.json", "docs/a.md", "README.md"]) {
    assert.ok(!isHarness(rel), rel);
  }
});

// A site whose file the walk cannot name from the text (a variable, a computed name, a cd and then a relative name)
// fails the test unless its check lists it on a "# run-checks: dynamic" line (scripts/verify/checks.d/README).
const JUDGED = {
  "scripts/verify/run-checks.sh": [
    { re: /^scripts\/verify\/checks\.d\/\d\d-[a-z0-9-]+\.sh$/, why: "the checks: a push-range one is on its own runner list, any other runs --all on every lane push" },
    { re: /^scripts\/verify\/nightly-status\.sh$/, why: "it only prints the nightly state, before the snapshot exists, and run-checks.sh ignores its exit" },
  ],
  "scripts/verify/checks.d/43-formal-model.sh": [
    { re: /^\.agents\/skills\/formal-date-scheduler\//, why: "the model folder, whose scripts the checker runs; any change there triggers its --staged (check-formal-model.js triggers)", via: ["scripts/verify/check-formal-model.js:93"] },
  ],
  "scripts/verify/checks.d/50-functions-tests.sh": [
    { re: /^functions\/(src|test)\//, why: "the functions code it tests; its --staged selects the tests that read a changed file (functions-test-deps.txt)", via: ["scripts/verify/functions-test-deps.js:123", "functions/tools/unit-tests.js:27"] },
  ],
};
const MUST_REACH = {
  "scripts/verify/checks.d/32-arch-baseline-sites.sh": ["scripts/verify/checks.d/11-architecture.sh", "scripts/build/build-paths.sh"],
  "scripts/verify/checks.d/43-formal-model.sh": ["scripts/verify/check-formal-model.js"],
  "scripts/verify/checks.d/50-functions-tests.sh": ["scripts/build/lib/functions-deps.sh", "scripts/build/build-paths.sh", "functions/tools/unit-tests.js"],
  "scripts/verify/run-checks.sh": ["scripts/verify/check-stamps.js", "scripts/verify/lib/changed-paths.js"],
};

const lineOf = (text, index) => text.slice(0, index).split("\n").length;
function closing(text, open) {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (c === '"' || c === "'" || c === "\x60") for (i++; i < text.length && text[i] !== c; i++) i += text[i] === "\\" ? 1 : 0;
    else if ("([{".includes(c)) depth++;
    else if (")]}".includes(c) && --depth === 0) return i;
  }
  return text.length;
}
const STRING = /^\s*(["'])([^"'\\\n]*)\1\s*$/;
const ROOTED = /^(?:scripts|functions|\.githooks|\.claude|\.agents)\//;
const SHELL_RUNNERS = /^(?:source|\.|bash|sh|zsh|node)$/;
const COMMAND_PREFIXES = /^(?:exec|command|builtin|env|nice|nohup)$/;
const SPAWN = /\b(execFileSync|execFile|execSync|spawnSync|spawn|fork)\s*\(|(?<!\.)\b(exec)\s*\(/g;

function jsSites(text) {
  const sites = [];
  for (const m of text.matchAll(/\b(require\.resolve|require|import)\s*\(/g)) {
    const open = m.index + m[0].length - 1;
    const arg = text.slice(open + 1, closing(text, open)).trim();
    const lit = STRING.exec(arg);
    if (lit && !/^\.{1,2}\//.test(lit[2])) continue;
    sites.push({ line: lineOf(text, m.index), kind: m[1], arg, loadsIntoProcess: true, form: lit ? "fileRelative" : "dynamic", spec: lit && lit[2] });
  }
  for (const m of text.matchAll(/^[ \t]*(?:import|export)\b[^;]*?\bfrom\s*(["'])(\.{1,2}\/[^"']+)\1|^[ \t]*import\s*(["'])(\.{1,2}\/[^"']+)\3/gm)) {
    sites.push({ line: lineOf(text, m.index), kind: "import", arg: m[2] || m[4], loadsIntoProcess: true, form: "fileRelative", spec: m[2] || m[4] });
  }
  const code = text.replace(/(["'\x60])(?:\\.|(?!\1)[^\\\n])*\1/g, (s) => s[0] + " ".repeat(s.length - 2) + s[0]);
  for (const m of code.matchAll(/\brequire\b(?!\s*\(|\.resolve\s*\(|\.main\b)|\b(?:execFileSync|execFile|execSync|spawnSync|spawn|fork)\b\s*:/g)) {
    sites.push({ line: lineOf(text, m.index), kind: "alias", arg: m[0], loadsIntoProcess: true, form: "dynamic" });
  }
  for (const m of text.matchAll(/--require\b/g)) sites.push({ line: lineOf(text, m.index), kind: "preload", arg: m[0], loadsIntoProcess: true, form: "dynamic" });
  for (const m of text.matchAll(SPAWN)) {
    const kind = m[1] || m[2];
    const open = m.index + m[0].length - 1;
    const args = text.slice(open + 1, closing(text, open));
    const comma = args.split("").findIndex((c, i) => c === "," && closing("(" + args.slice(0, i) + ")", 0) === i + 1);
    const program = (comma < 0 ? args : args.slice(0, comma)).trim();
    const rest = comma < 0 ? "" : args.slice(comma + 1).trim();
    const lit = STRING.exec(program);
    const site = { line: lineOf(text, m.index), kind, arg: program, loadsIntoProcess: false };
    if (/^exec(Sync)?$/.test(kind)) {
      if (lit) sites.push(...shellSites(lit[2]).map((s) => ({ ...s, line: site.line })));
      else sites.push({ ...site, form: "dynamic" });
      continue;
    }
    if (lit && kind !== "fork" && !/^(?:bash|sh|zsh|node)$/.test(lit[2])) continue;
    const script = kind === "fork" ? lit : program === "process.execPath" || lit ? STRING.exec(rest.startsWith("[") ? rest.slice(1, closing(rest, 0)).split(",")[0] : "") : null;
    sites.push(script && ROOTED.test(script[2]) ? { ...site, form: "repoPath", spec: script[2] } : { ...site, arg: program + " " + rest.split(",")[0], form: "dynamic" });
  }
  return sites;
}

function shellWords(text) {
  const words = [];
  for (let i = 0; i < text.length;) {
    const c = text[i];
    if (c === " " || c === "\t") i++;
    else if (c === "#") while (i < text.length && text[i] !== "\n") i++;
    else if ("\n;&|()\x60".includes(c)) words.push({ op: c, at: i++ });
    else if (/^[<>]\(/.test(text.slice(i, i + 2))) {
      words.push({ word: text.slice(i, closing(text, i + 1) + 1), at: i });
      i = closing(text, i + 1) + 1;
    } else if (/^[0-9]*[<>]/.test(text.slice(i, i + 4))) {
      const m = /^[0-9]*(?:<<<|<<-?|<>|>>|>\||<&|>&|<|>)[0-9-]?/.exec(text.slice(i));
      words.push({ redirect: m[0], at: i, target: !/&[0-9-]$/.test(m[0]) });
      i += m[0].length;
    } else {
      const start = i;
      while (i < text.length && !/[\s;&|()<>\x60]/.test(text[i])) {
        if (text[i] === "\\") i += 2;
        else if (text[i] === "'") i = text.indexOf("'", i + 1) + 1 || text.length;
        else if (text[i] === '"') {
          for (i++; i < text.length && text[i] !== '"'; i++) {
            if (text[i] === "\\") i++;
            else if (text[i] === "$" && text[i + 1] === "(") i = closing(text, i + 1);
          }
          i++;
        } else if (text[i] === "$" && (text[i + 1] === "(" || text[i + 1] === "{")) i = closing(text, i + 1) + 1;
        else i++;
      }
      words.push({ word: text.slice(start, i), at: start });
    }
  }
  return words;
}
const DIR = /\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$\{SCRIPT_DIR\}|\$SCRIPT_DIR\b/g;
function shellArg(word) {
  const plain = word.replace(DIR, "@DIR@").replace(/["']/g, "");
  const rel = /^@DIR@\/([\w.\/-]+)$/.exec(plain);
  if (rel) return { form: "fileRelative", spec: rel[1] };
  const rooted = /^(?:\$\{?[A-Za-z_]\w*\}?\/)?([\w.\/-]+)$/.exec(plain);
  return rooted ? { form: "repoPath", spec: rooted[1] } : { form: "dynamic" };
}
function shellSites(text) {
  const sites = [];
  const visit = (body, offset) => {
    const words = shellWords(body);
    let start = true;
    let cases = 0;
    for (let k = 0; k < words.length; k++) {
      const w = words[k];
      if (w.op) {
        start = true;
        continue;
      }
      if (w.redirect) {
        k += w.target ? 1 : 0;
        continue;
      }
      for (const m of w.word.matchAll(/[$<>]\((?!\()/g)) {
        const open = w.at + m.index + 1;
        visit(body.slice(open + 1, closing(body, open)), offset + open + 1);
      }
      if (!start) continue;
      const word = w.word;
      const next = words[k + 1] || {};
      if (word === "case") cases++;
      if (word === "esac") cases--;
      if (cases && next.op === ")" || cases && next.op === "|" || /^(?:then|do|else|elif|if|while|until|time|!|\{|\}|done|fi|esac|\[\[?)$/.test(word)) {
        start = word !== "[" && word !== "[[" && word !== "case";
        continue;
      }
      if (/^[A-Za-z_]\w*(\[[^\]]*\])?\+?=$/.test(word) && next.op === "(") {
        while (k < words.length && words[k].op !== ")") k++;
        continue;
      }
      if (/^[A-Za-z_]\w*(\[[^\]]*\])?\+?=/.test(word)) continue;
      start = false;
      let j = k;
      while (COMMAND_PREFIXES.test(words[j].word) && words[j + 1] && words[j + 1].word) {
        if (words[j].word === "command" && /^-[vV]$/.test(words[j + 1].word)) break;
        for (j++; words[j + 1] && words[j].word && /^-|^[A-Za-z_]\w*=/.test(words[j].word);) j++;
      }
      const cmd = words[j].word || "";
      const site = { line: lineOf(text, offset + words[j].at), kind: cmd, loadsIntoProcess: cmd === "source" || cmd === "." };
      if (/^"?\$/.test(cmd)) {
        sites.push({ ...site, kind: "command", arg: cmd, ...shellArg(cmd) });
        continue;
      }
      if (!SHELL_RUNNERS.test(cmd)) continue;
      let a = j + 1;
      while (words[a] && /^-(?!c$|e$|-eval$|-$)/.test(words[a].word || "")) a++;
      const operand = (words[a] && words[a].word) || "";
      const code = /^-(?:c|e|-eval)$/.test(operand) && /^'([^']*)'$/.exec((words[a + 1] && words[a + 1].word) || "");
      if (code) sites.push(...(cmd === "node" ? jsSites : shellSites)(code[1]).map((s) => ({ ...s, line: site.line })));
      else if (!operand || operand.startsWith("-")) sites.push({ ...site, arg: operand || "(stdin)", form: "dynamic" });
      else sites.push({ ...site, arg: operand, ...shellArg(operand) });
    }
  };
  visit(text, 0);
  return sites;
}

function pinProblems(repo, { judged: judgedBy = {}, mustReach = {} } = {}) {
  const LITERAL = /(?<!(?:\$HOME|\.claude)\/)((?:scripts|functions|\.githooks|\.claude)\/[A-Za-z0-9_.\/-]*[A-Za-z0-9_-])(?![\w\/-])/g;
  const RELATIVE = /(?:\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$SCRIPT_DIR|\$\{SCRIPT_DIR\})\/([A-Za-z0-9_.\/-]*[A-Za-z0-9_-])/g;
  const tracked = spawnSync("git", ["ls-files", "-z"], { cwd: repo, encoding: "utf8", env, maxBuffer: 256 * 1024 * 1024 }).stdout.split("\0").filter(Boolean);
  const matching = (pattern) => {
    const re = new RegExp("^" + pattern.replace(/[.+?^$(){}|[\]\\]/g, "\\$&").replace(/\*/g, "[^/]*") + "$");
    return tracked.filter((rel) => re.test(rel));
  };
  const isFile = (rel) => fs.existsSync(path.join(repo, rel)) && fs.statSync(path.join(repo, rel)).isFile();
  const runnable = (rel) => /\.(?:sh|bash|zsh|js|cjs|mjs|py|rb|pl)$/.test(rel) || (!path.basename(rel).includes(".") && isFile(rel));
  const resolve = (dir, spec) => {
    const base = path.relative(repo, path.resolve(repo, dir, spec));
    return [base, base + ".js", base + ".json", base + "/index.js"].find(isFile) || base;
  };
  const head = (rel) => fs.readFileSync(path.join(repo, rel), "utf8").split("\n");
  const checks = fs.readdirSync(path.join(repo, "scripts/verify/checks.d")).filter((n) => /^\d\d-.*\.sh$/.test(n)).map((n) => "scripts/verify/checks.d/" + n);
  const problems = [];
  for (const c of checks.filter((c) => head(c).slice(10).some((l) => l.startsWith("# run-checks: ") && !l.startsWith("# run-checks: dynamic ")))) problems.push(c + ": run-checks.sh reads the # run-checks: lines of a check in its first 10 lines only");
  for (const seed of [...checks.filter((c) => head(c).slice(0, 10).includes("# run-checks: push-range")), "scripts/verify/run-checks.sh"]) {
    const runners = head(seed).slice(0, 10).filter((l) => l.startsWith("# run-checks: runner ")).map((l) => l.slice("# run-checks: runner ".length));
    for (const rel of runners.filter((r) => !tracked.includes(r))) problems.push(seed + ": the runner line names " + rel + ", which git ls-files does not list with that exact case, so run-checks.sh never matches it");
    const dynamic = new Map();
    head(seed).forEach((l, i) => {
      if (!l.startsWith("# run-checks: dynamic ")) return;
      const m = /^# run-checks: dynamic (\S+:\d+) -> (\S.*)$/.exec(l);
      if (!m) return problems.push(seed + ":" + (i + 1) + ': a dynamic line reads "# run-checks: dynamic <file>:<line> -> <paths>"');
      const paths = m[2] === "none" ? [] : m[2].split(" ").flatMap((p) => {
        const hit = matching(p);
        if (!hit.length) problems.push(seed + ":" + (i + 1) + ": the dynamic line names " + p + ", which git ls-files does not list with that exact case");
        return hit;
      });
      dynamic.set(m[1], { at: i + 1, paths, sites: 0 });
    });
    const judged = judgedBy[seed] || [];
    const covered = (rel, by) => judged.some((j) => j.re.test(rel) && (by === seed || ((j.via || []).includes(by) && runSites.has(by))));
    const runSites = new Set();
    const from = new Map([[seed, "a seed"]]);
    const namers = new Map([[seed, new Set()]]);
    const queue = [seed];
    const name = (rel, by) => {
      if (!namers.has(rel)) {
        namers.set(rel, new Set());
        from.set(rel, by);
      }
      namers.get(rel).add(by);
      queue.push(rel);
    };
    // In a sourced helper "$SCRIPT_DIR" and "$(dirname "$0")" are the folder of a script that sources it.
    const relative = (file, spec) => {
      const tried = [];
      for (let at = file; from.has(at); at = from.get(at).replace(/:\d+$/, "")) tried.push(resolve(path.dirname(at), spec));
      return tried.find(isFile) || tried[0];
    };
    const walked = new Set();
    while (queue.length) {
      const file = queue.shift();
      if (walked.has(file) || (file !== seed && [...namers.get(file)].every((by) => covered(file, by)))) continue;
      walked.add(file);
      if (!isFile(file)) {
        problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is no file; fix the name or the walk");
        continue;
      }
      const js = /\.[cm]?js$/.test(file) || /^#!.*\bnode\b/.test(head(file)[0]);
      if (!js && /\.(?:py|rb|pl)$/.test(file)) {
        problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is a file whose sites the walk cannot read. Fix: run it through a shell or node helper the walk reads");
        continue;
      }
      const text = fs.readFileSync(path.join(repo, file), "utf8").replace(js ? /^[ \t]*\/\/.*$/gm : /^[ \t]*#(?!!).*$/gm, "");
      for (const m of text.matchAll(LITERAL)) if (runnable(m[1]) && !/node_modules|\.test\.js$/.test(m[1])) name(m[1], file);
      for (const m of text.matchAll(RELATIVE)) if (runnable(relative(file, m[1]))) name(relative(file, m[1]), file);
      for (const site of (js ? jsSites : shellSites)(text)) {
        const key = file + ":" + site.line;
        const rel = site.form === "fileRelative" ? (js ? resolve(path.dirname(file), site.spec) : relative(file, site.spec)) : site.spec;
        if (site.form !== "dynamic" && isFile(rel)) {
          if (!/node_modules/.test(rel)) name(rel, file);
          continue;
        }
        const listed = dynamic.get(key);
        if (!listed) {
          problems.push(seed + ": " + key + " " + site.kind + " " + site.arg + " names no file the walk can read (a variable, a computed name, a cd and then a relative name). Fix: name the file as one string literal, or add the line \"# run-checks: dynamic " + key + " -> <the repo paths it loads or runs>\" to " + seed);
          continue;
        }
        if (++listed.sites === 2) problems.push(seed + ":" + listed.at + ": " + key + " holds 2 sites the walk cannot read, and one dynamic line answers one site. Fix: put each on its own line");
        if (!site.loadsIntoProcess) runSites.add(key);
        for (const p of listed.paths) name(p, file === seed ? seed : key);
      }
    }
    for (const [key, d] of dynamic) if (!d.sites) problems.push(seed + ":" + d.at + ": the dynamic line names " + key + ", where the walk finds no such site. Fix: point it at the site's file:line now, or remove it");
    for (const j of judged) for (const key of (j.via || []).filter((k) => !runSites.has(k))) problems.push(seed + ": the JUDGED entry " + j.re + " names via " + key + ", which is no listed run site");
    for (const [rel, by] of namers) {
      if (rel === seed || runners.includes(rel) || isHarness(rel) || !isFile(rel) || [...by].every((b) => covered(rel, b))) continue;
      problems.push(seed + ": " + rel + " (named by " + [...by].find((b) => !covered(rel, b)) + ") is on no list. Fix: " + (seed.includes("/checks.d/")
        ? 'add the line "# run-checks: runner ' + rel + '" in the first 10 lines of ' + seed + ", or a JUDGED entry with the reason when the check judges that file"
        : "add it to HARNESS in scripts/verify/lib/changed-paths.js"));
    }
    for (const rel of (mustReach[seed] || []).filter((r) => !namers.has(r))) problems.push(seed + ": the walk no longer reaches " + rel);
  }
  return problems;
}

test("every file a push-range check or the runner runs, sources or requires is on its runner list, in the harness or judged by it", () => {
  assert.deepEqual(pinProblems(path.resolve(__dirname, "../../.."), { judged: JUDGED, mustReach: MUST_REACH }), []);
});

// Review r3 of harness-scope: each form below loaded or ran a new file that was on no runner list, and the pin test
// stayed green.
const PROBE = "scripts/verify/checks.d/46-probe.sh";
const PROBE_HEAD = "#!/usr/bin/env bash\n# run-checks: push-range\n# run-checks: runner scripts/verify/probe.js\n# run-checks: runner scripts/verify/lib/helper.sh\n";
function pinRepo(t, edits = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-pin-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const files = {
    "scripts/verify/run-checks.sh": "#!/usr/bin/env bash\nset -euo pipefail\n",
    [PROBE]: PROBE_HEAD + 'set -euo pipefail\nnode "$(dirname "$0")/../probe.js"\nsource scripts/verify/lib/helper.sh\n',
    "scripts/verify/probe.js": '"use strict";\nconst path = require("node:path");\nconst { execFileSync, spawnSync } = require("node:child_process");\nconst n = "./peek-new";\n',
    "scripts/verify/lib/helper.sh": "probe_helper() { :; }\n",
    "scripts/verify/peek-new.js": "module.exports = 1;\n",
    "scripts/verify/peek-new.mjs": "export default 1;\n",
    "scripts/verify/peek-new.sh": "true\n",
    "functions/src/peek-new.js": "module.exports = 1;\n",
  };
  for (const [rel, text] of Object.entries({ ...files, ...edits })) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), typeof text === "function" ? text(files[rel]) : text, { mode: 0o755 });
  }
  for (const args of [["init", "-q"], ["add", "-A"]]) assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  return root;
}
const FUNCTIONS_JUDGED = { judged: { [PROBE]: [{ re: /^functions\/(src|test)\//, why: "the code the probe check tests" }] } };
const append = (line) => (text) => text + line + "\n";

test("the pin fixture passes as it is", (t) => {
  assert.deepEqual(pinProblems(pinRepo(t), FUNCTIONS_JUDGED), []);
});

test("a site whose file is not one string literal fails the pin test unless its check lists it on a dynamic line", (t) => {
  const js = "scripts/verify/probe.js";
  const DYNAMIC = /names no file the walk can read/;
  const UNLISTED = (rel) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by [^)]+\\) is on no list");
  const cases = [
    ["M2a: a require of a variable", { [js]: append("require(n);") }, DYNAMIC],
    ["a require of a concatenation", { [js]: append('require("./" + "peek-new");') }, DYNAMIC],
    ["a require of path.join", { [js]: append('require(path.join(__dirname, "peek-new.js"));') }, DYNAMIC],
    ["a require of a backtick string", { [js]: append("require(\x60./peek-new\x60);") }, DYNAMIC],
    ["require.resolve of a variable", { [js]: append("require.resolve(n);") }, DYNAMIC],
    ["import() of a variable", { [js]: append("import(n);") }, DYNAMIC],
    ["execFileSync of bash and a built path", { [js]: append('execFileSync("bash", [__dirname + "/peek-new.sh"]);') }, DYNAMIC],
    ["spawnSync of node and path.join", { [js]: append('spawnSync(process.execPath, [path.join(__dirname, "peek-new.js")]);') }, DYNAMIC],
    ["M3d: a source of a variable folder", { "scripts/verify/lib/helper.sh": append('D="$root/scripts/verify"\nsource "$D/peek-new.sh"') }, DYNAMIC],
    ["a command word held in a variable", { [PROBE]: append('tool="$1"\n"$tool" --check') }, DYNAMIC],
    ["a cd and then a relative name", { [PROBE]: append("cd scripts/verify && bash peek-new.sh") }, DYNAMIC],
    ["a require with spaces in the parentheses", { [js]: append('require( "./peek-new" );') }, UNLISTED("scripts/verify/peek-new.js")],
    ["import() of a literal", { [js]: append('import("./peek-new.mjs");') }, UNLISTED("scripts/verify/peek-new.mjs")],
    ["require.resolve of a literal", { [js]: append('require.resolve("./peek-new");') }, UNLISTED("scripts/verify/peek-new.js")],
    ["M4: bash of a folder and a name in two quoted parts", { [PROBE]: append('bash "$(dirname "$0")/../"peek-new.sh') }, UNLISTED("scripts/verify/peek-new.sh")],
    ["module.require of a variable", { [js]: append("module.require(n);") }, DYNAMIC],
    ["a spawn on another object", { [js]: append('require("node:child_process").spawnSync("bash", [n]);') }, DYNAMIC],
    ["require under another name", { [js]: append("const load = require;\nload(n);") }, DYNAMIC],
    ["a spawn function under another name", { [js]: append('const { spawnSync: run } = require("node:child_process");\nrun("bash", [n]);') }, DYNAMIC],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("a dynamic line answers its site, and its paths join the walk", (t) => {
  const site = "scripts/verify/probe.js:5";
  const listed = { [PROBE]: PROBE_HEAD + "# run-checks: runner scripts/verify/peek-new.js\nset -euo pipefail\n# run-checks: dynamic " + site + " -> scripts/verify/peek-new.js\nnode scripts/verify/probe.js\n", "scripts/verify/probe.js": append("require(n);") };
  assert.deepEqual(pinProblems(pinRepo(t, listed), FUNCTIONS_JUDGED), []);
  const unlisted = { ...listed, [PROBE]: listed[PROBE].replace("# run-checks: runner scripts/verify/peek-new.js\n", "") };
  assert.ok(pinProblems(pinRepo(t, unlisted), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": scripts/verify/peek-new.js (named by " + site + ") is on no list")));
  const twice = { ...listed, "scripts/verify/probe.js": append('require(n); require(n + ".js");') };
  assert.ok(pinProblems(pinRepo(t, twice), FUNCTIONS_JUDGED).some((p) => p.includes(site + " holds 2 sites the walk cannot read")), "one dynamic line answers one site");
});

test("a dynamic line fails when its site is gone or a path on it has the wrong case", (t) => {
  const stale = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:4 -> scripts/verify/peek-new.js") };
  assert.ok(pinProblems(pinRepo(t, stale), FUNCTIONS_JUDGED).some((p) => /probe\.js:4, where the walk finds no such site/.test(p)));
  const cased = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:5 -> Scripts/verify/peek-new.js"), "scripts/verify/probe.js": append("require(n);") };
  assert.ok(pinProblems(pinRepo(t, cased), FUNCTIONS_JUDGED).some((p) => /names Scripts\/verify\/peek-new\.js, which git ls-files does not list with that exact case/.test(p)));
});

test("M6f: a runner line whose path has the wrong case fails the pin test", (t) => {
  const edits = { [PROBE]: (text) => text.replace("# run-checks: push-range\n", "# run-checks: push-range\n# run-checks: runner Scripts/verify/peek-new.js\n") };
  assert.ok(pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => p === PROBE + ": the runner line names Scripts/verify/peek-new.js, which git ls-files does not list with that exact case, so run-checks.sh never matches it"));
});

test("M8: JUDGED covers a file the check itself names, never one that a runner requires", (t) => {
  const byRunner = { "scripts/verify/probe.js": append('require("../../functions/src/peek-new");') };
  assert.ok(pinProblems(pinRepo(t, byRunner), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by scripts/verify/probe.js) is on no list")));
  assert.deepEqual(pinProblems(pinRepo(t, { [PROBE]: append("node functions/src/peek-new.js") }), FUNCTIONS_JUDGED), []);
  const site = "scripts/verify/probe.js:5";
  const listed = (line) => ({ [PROBE]: append("# run-checks: dynamic " + site + " -> functions/src/peek-new.js"), "scripts/verify/probe.js": append(line) });
  assert.ok(pinProblems(pinRepo(t, listed("require(n);")), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by " + site + ") is on no list")), "a dynamic require of a runner");
  const via = { judged: { [PROBE]: [{ ...FUNCTIONS_JUDGED.judged[PROBE][0], via: [site] }] } };
  assert.deepEqual(pinProblems(pinRepo(t, listed('spawnSync(process.execPath, ["--test", n]);')), via), [], "a run site that JUDGED names by via");
  assert.ok(pinProblems(pinRepo(t, listed("require(n);")), via).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by " + site + ") is on no list")), "via never covers a require");
});

// Review attack 4 of the r3 fix: every form below loads or runs a file and passed the pin test. A word the walk does
// not know fails it, and so does a site whose file the walk cannot name.
test("closed world: each load or run form of attack 4 fails the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const viaD = (line) => ({ [helper]: append('D="$root/scripts/verify"\n' + line) });
  const UNLISTED = (rel, by) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by " + by.replace(/[.]/g, "\\.") + "\\) is on no list");
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const cases = [
    ["A1: a backslash-newline after an assignment", viaD('FOO=1 \\\n  bash "$D/peek-new.sh"'), AT(helper + ":4", 'bash "\\$D/peek-new\\.sh" names no file the walk can read')],
    ["A1: a backslash-newline before a literal file", { [helper]: append("FOO=1 \\\n  bash scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper + ":3")],
    ["A14: env and a backslash-newline", viaD('env \\\n  bash "$D/peek-new.sh"'), AT(helper + ":3", "env env is a command the walk does not know")],
    ["A2: timeout", viaD('timeout 600 bash "$D/peek-new.sh"'), AT(helper + ":3", "timeout timeout is a command the walk does not know")],
    ["A13: nice -n 5", viaD('nice -n 5 bash "$D/peek-new.sh"'), AT(helper + ":3", "nice nice is a command the walk does not know")],
    ["A3: xargs", viaD("printf '%s\\n' \"$D/peek-new.sh\" | xargs bash"), AT(helper + ":3", "xargs xargs is a command the walk does not know")],
    ["A4: find -exec", viaD('find "$D" -name peek-new.sh -exec bash {} \\;'), AT(helper + ":3", "bash \\{\\} names no file the walk can read")],
    ["A5: eval", viaD('eval "source $D/peek-new.sh"'), AT(helper + ":3", "eval eval is a command the walk does not know")],
    ["A6: /bin/bash", viaD('/bin/bash "$D/peek-new.sh"'), AT(helper + ":3", "/bin/bash /bin/bash names no file the walk can read")],
    ["A6: /bin/bash of a literal file", { [helper]: append("/bin/bash scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["A7: /usr/bin/env bash", viaD('/usr/bin/env bash "$D/peek-new.sh"'), AT(helper + ":3", "/usr/bin/env /usr/bin/env names no file the walk can read")],
    ["A8: a cd and then ./name", viaD('(cd "$D" && ./peek-new.sh)'), AT(helper + ":3", "\\./peek-new\\.sh \\./peek-new\\.sh names no file the walk can read")],
    ["A9: backticks inside double quotes", viaD('v="\x60bash $D/peek-new.sh\x60"'), AT(helper + ":3", "bash \\$D/peek-new\\.sh names no file the walk can read")],
    ["A9: backticks inside double quotes, a literal file", { [helper]: append('v="\x60bash scripts/verify/peek-new.sh\x60"') }, UNLISTED("scripts/verify/peek-new.sh", helper + ":2")],
    ["A10: an apostrophe in a heredoc body", { [helper]: append("cat <<EOF >/dev/null\nit's a note\nEOF\nsource scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["A11: node -r and a second operand", { [PROBE]: append("node -r ./scripts/verify/probe.js scripts/verify/peek-new.js") }, UNLISTED("scripts/verify/peek-new.js", PROBE + ":8")],
    ["A12: trap", { [helper]: append("trap 'source scripts/verify/peek-new.sh' EXIT") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["B1: createRequire", { [js]: append('require("node:module").createRequire(__filename)(n);') }, AT(js + ":5", "createRequire createRequire it can load or run a file the walk cannot name")],
    ["B2: module[...]", { [js]: append('module["require"]("./peek-new");') }, AT(js + ":5", "module\\[ module\\[ it can load or run a file the walk cannot name")],
    ["B3: a Worker", { [js]: append('new (require("node:worker_threads").Worker)(path.join(__dirname, "peek-new.js"));') }, AT(js + ":5", "Worker Worker it can load or run a file the walk cannot name")],
    ["B4: eval of file text", { [js]: append('eval(require("node:fs").readFileSync(path.join(__dirname, "peek-new.js"), "utf8"));') }, AT(js + ":5", "eval\\( eval\\( it can load or run a file the walk cannot name")],
    ["B5: child_process.exec through the module object", { [js]: append('require("node:child_process").exec("bash " + path.join(__dirname, "peek-new.sh"));') }, AT(js + ":5", '"node:child_process" "node:child_process" child_process is used only through')],
    ["B6: spawnSync of /bin/bash", { [js]: append('spawnSync("/bin/bash", [path.join(__dirname, "peek-new.sh")]);') }, AT(js + ":5", 'spawnSync "/bin/bash" names no file the walk can read')],
    ["B7: spawnSync of ./name", { [js]: append('spawnSync("./peek-new.sh", [], { cwd: __dirname });') }, UNLISTED("scripts/verify/peek-new.sh", js + ":5")],
    ["B8: new Function of file text", { [js]: append('new Function(require("node:fs").readFileSync(path.join(__dirname, "peek-new.js"), "utf8"))();') }, AT(js + ":5", "Function\\( Function\\( it can load or run a file the walk cannot name")],
    ["D4: a toolchain line runs a repo file", { [PROBE]: (text) => text.replace("# run-checks: push-range\n", "# run-checks: push-range\n# run-checks: toolchain bash scripts/verify/peek-new.sh\n") }, UNLISTED("scripts/verify/peek-new.sh", PROBE + ":3")],
    ["V2: the check sources a judged file", { [PROBE]: append("source functions/src/peek-new.sh"), "functions/src/peek-new.sh": "true\n" }, UNLISTED("functions/src/peek-new.sh", PROBE)],
    ["V2: the check runs a judged file with node", { [PROBE]: append("node functions/src/peek-new.js") }, UNLISTED("functions/src/peek-new.js", PROBE + ":8")],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("honest forms pass the pin test: F1-F3 of attack 4, awk alternation, find -exec rm, node --test of a judged file", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["F1: a listed file after a backslash-newline", { [PROBE]: (text) => text.replace('node "$(dirname "$0")/../probe.js"', 'node \\\n  "$(dirname "$0")/../probe.js"') }],
    ["F2: require( inside a string", { [js]: append('console.error("hint: require(name) needs a literal");') }],
    ["F3: require( inside a trailing comment", { [js]: append("const z = 1; // see require(n) above") }],
    ["an awk program with an alternation", { [helper]: append("awk '/(error|warning)/ { print }' /dev/null") }],
    ["find -exec of a command on ALLOW", { [helper]: append("find /tmp -name x -exec rm {} \\;") }],
    ["node --test of a judged file", { [PROBE]: append("node --test functions/src/peek-new.js") }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

test("a dynamic line keys on the argument as written, so an edit of the site turns it stale", (t) => {
  const listed = (code) => ({ [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.js\n# run-checks: dynamic scripts/verify/probe.js:5 n -> scripts/verify/peek-new.js\n"), "scripts/verify/probe.js": append(code) });
  assert.deepEqual(pinProblems(pinRepo(t, listed("require(n);")), FUNCTIONS_JUDGED), []);
  const changed = pinProblems(pinRepo(t, listed("require(n + \".js\");")), FUNCTIONS_JUDGED);
  assert.ok(changed.some((p) => p === PROBE + ":7: the dynamic line names scripts/verify/probe.js:5 n, where the walk finds no such site. Fix: point it at the site's file:line and argument now, or remove it"), changed.join("\n"));
  const bare = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:5 -> scripts/verify/peek-new.js"), "scripts/verify/probe.js": append("require(n);") };
  assert.ok(pinProblems(pinRepo(t, bare), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ":8: a dynamic line reads \"# run-checks: dynamic <file>:<line> <the argument as written")));
});

test("a listed dynamic site fails when a value it uses comes from a site the walk cannot compute (D1, D2 of attack 4)", (t) => {
  const site = (assignment) => ({ [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.js\n# run-checks: dynamic scripts/verify/checks.d/46-probe.sh:11 \"$x\" -> scripts/verify/peek-new.js\n") + assignment + '\nnode "$x"\n' });
  assert.deepEqual(pinProblems(pinRepo(t, site('x="scripts/verify/peek-new.js"')), FUNCTIONS_JUDGED), []);
  const computed = pinProblems(pinRepo(t, site('x="scripts/verify/peek-$(printf new).js"')), FUNCTIONS_JUDGED);
  assert.ok(computed.some((p) => p.startsWith(PROBE + ": " + PROBE + ':10 x= "scripts/verify/peek-$(printf new).js" sets $x (used at ' + PROBE + ":11) to a value that is not a literal")), computed.join("\n"));
  const wrapper = { [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.sh\n# run-checks: dynamic scripts/verify/probe.js:5 p -> scripts/verify/peek-new.sh\n# run-checks: dynamic scripts/verify/probe.js:6 'path.join(__dirname, \"peek-new.sh\")' -> scripts/verify/peek-new.sh\n"), "scripts/verify/probe.js": append('function run(p) { return spawnSync("bash", [p]); }\nrun(path.join(__dirname, "peek-new.sh"));') };
  assert.deepEqual(pinProblems(pinRepo(t, wrapper), FUNCTIONS_JUDGED), []);
  const caller = pinProblems(pinRepo(t, { ...wrapper, "scripts/verify/probe.js": append('function run(p) { return spawnSync("bash", [p]); }\nrun(path.join(__dirname, "peek-new.sh"));\nrun(process.env.X);') }), FUNCTIONS_JUDGED);
  assert.ok(caller.some((p) => p.startsWith(PROBE + ": scripts/verify/probe.js:7 the value process.env.X sets a value of p (used at scripts/verify/probe.js:5) that the walk cannot compute")), caller.join("\n"));
});

test("a judged file that is run is still walked for the loads it makes outside its folder (finding 5 of attack 4)", (t) => {
  const judged = { judged: { [PROBE]: [{ re: /^functions\/(src|test)\//, why: "the code the probe check tests", via: ["scripts/verify/probe.js:6"] }] } };
  const tree = (inner) => ({
    [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: dynamic scripts/verify/probe.js:6 'path.join(__dirname, rel)' -> functions/src/run.sh\n"),
    "scripts/verify/probe.js": append('const rel = "../../functions/src/run.sh";\nspawnSync("bash", [path.join(__dirname, rel)]);'),
    "functions/src/run.sh": "bash functions/src/two.sh\n",
    "functions/src/two.sh": inner,
  });
  assert.deepEqual(pinProblems(pinRepo(t, tree("true\n")), judged), []);
  assert.deepEqual(pinProblems(pinRepo(t, tree("source scripts/verify/peek-new.sh\n")), judged), [PROBE + ": scripts/verify/peek-new.sh (named by functions/src/two.sh) is on no list. Fix: add the line \"# run-checks: runner scripts/verify/peek-new.sh\" in the first 10 lines of " + PROBE + ", or a JUDGED entry with the reason when the check judges that file"]);
});

// Review r7 of hooks-targeted: a Sources .swift file that is a symlink passed --range when only its target changed (the
// link's own entry did not), while --commit failed check 10. The repo holds symlinks of two shapes only; any other is
// refused, so no check has to follow a link to see a change.
test("symlinkProblems allows only <dir>/CLAUDE.md -> AGENTS.md and .claude/skills/<n> -> ../../.agents/skills/<n>", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-links-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  const link = (rel, target) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.symlinkSync(target, path.join(root, rel));
  };
  git("init", "-q");
  link("CLAUDE.md", "AGENTS.md");
  link("docs/CLAUDE.md", "AGENTS.md");
  link(".claude/skills/local-dev", "../../.agents/skills/local-dev");
  git("add", "-A");
  assert.deepEqual(symlinkProblems(root), []);
  link("parentodo-ios/Parentodo/Sources/Probe.swift", "../../Shared/Probe.swift");
  link("docs/CLAUDE2.md", "AGENTS.md");
  link("docs/x/CLAUDE.md", "../AGENTS.md");
  link(".claude/skills/a", "../../.agents/skills/b");
  git("add", "-A");
  const found = symlinkProblems(root);
  assert.deepEqual(found.map((p) => / at (\S+):1\./.exec(p)[1]).sort(), [".claude/skills/a", "docs/CLAUDE2.md", "docs/x/CLAUDE.md", "parentodo-ios/Parentodo/Sources/Probe.swift"]);
  assert.match(found.find((p) => p.includes("Probe.swift")), /^SYMLINK: parentodo-ios\/Parentodo\/Sources\/Probe\.swift is a symlink to \.\.\/\.\.\/Shared\/Probe\.swift, .* Fix: .*git rm --cached/);
});

test("today's index holds only the two allowed symlink shapes", () => {
  assert.deepEqual(symlinkProblems(path.resolve(__dirname, "../../..")), []);
});
