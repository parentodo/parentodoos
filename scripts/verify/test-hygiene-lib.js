// Shared helpers for the test-hygiene checks (check-test-no-skip.js, check-test-hygiene.js).
// A check scans test files (staged index content or the whole tree), counts rule hits per file,
// and compares them with a ratchet baseline: the count may never grow, and it must be lowered
// in the baseline when it shrinks.

const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { changedPaths } = require("./lib/changed-paths");
const { ownPaths } = require("./lib/select");

const REPO_ROOT = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");

const SWIFT_TEST_PATH = /^parentodo-ios\/(ParentodoTests|ParentodoUITests|ArchitectureRules\/Tests)\/.*\.swift$/;
const XCTESTPLAN_PATH = /^parentodo-ios\/[^/]*\.xctestplan$/;
const JS_TEST_PATH =
  /^(functions\/test\/.*\.js|(?:scripts|functions)\/(?:.*\/)?[^/]*\.test\.js|scripts\/verify\/rules-test-[^/]*\.js)$/;

function isTestFile(file) {
  if (file.includes("node_modules/")) return false;
  return SWIFT_TEST_PATH.test(file) || JS_TEST_PATH.test(file) || XCTESTPLAN_PATH.test(file);
}

function git(args, root) {
  return execFileSync("git", ["-c", "core.quotePath=false", ...args], {
    cwd: root,
    encoding: "utf8",
    maxBuffer: 256 * 1024 * 1024,
  });
}

// The paths a --staged run judges: the staged ones, or every path of the index when the commit changes how the check
// judges and not what it judges.
// widens: repo paths whose staged change alters the verdict on every file (the check's script in checks.d, its
// baseline). A script the check runs or loads, and the select helper, widen too (ownPaths).
// A deleted one widens like an edited one; the staged list itself holds only the paths the commit still has.
function stagedNames(root, widens) {
  const gone = changedPaths({ root, staged: true, side: "deleted" });
  const staged = changedPaths({ root, staged: true, side: "present" });
  const own = [...widens, ...ownPaths(widens.filter((file) => file.endsWith(".sh")), process.env, root, gone)];
  return [...staged, ...gone].some((file) => own.includes(file)) ? git(["ls-files", "-z"], root).split("\x00").filter(Boolean) : staged;
}

// mode "staged": the test files of stagedNames, content read from the index. mode "all": tracked files on disk.
function listFiles(mode, root = REPO_ROOT, widens = []) {
  if (mode === "staged") {
    return stagedNames(root, widens).filter(isTestFile).map((file) => ({ file, read: () => git(["show", ":" + file], root) }));
  }
  const names = git(["ls-files", "-z"], root).split("\x00").filter(Boolean);
  return names
    .filter(isTestFile)
    .filter((file) => fs.existsSync(path.join(root, file)))
    .map((file) => ({ file, read: () => fs.readFileSync(path.join(root, file), "utf8") }));
}

// Replaces comments with spaces (newlines kept) so line numbers stay right.
function stripComments(text) {
  let out = "";
  let i = 0;
  let inString = null;
  while (i < text.length) {
    const c = text[i];
    const n = text[i + 1];
    if (inString) {
      out += c;
      if (c === "\\" && n !== undefined) {
        out += n;
        i += 2;
        continue;
      }
      if (c === inString || c === "\n") inString = null;
      i += 1;
      continue;
    }
    if (c === '"' || c === "'" || c === "`") {
      inString = c;
      out += c;
      i += 1;
      continue;
    }
    if (c === "/" && n === "/") {
      while (i < text.length && text[i] !== "\n") {
        out += " ";
        i += 1;
      }
      continue;
    }
    if (c === "/" && n === "*") {
      while (i < text.length && !(text[i] === "*" && text[i + 1] === "/")) {
        out += text[i] === "\n" ? "\n" : " ";
        i += 1;
      }
      out += "  ";
      i += 2;
      continue;
    }
    out += c;
    i += 1;
  }
  return out;
}

function lineOf(text, index) {
  let line = 1;
  for (let i = 0; i < index; i += 1) if (text.charCodeAt(i) === 10) line += 1;
  return line;
}

// The text of every @Test(...) and @Suite(...) attribute, with its start line. Handles traits
// that wrap onto several lines.
function swiftAttributes(code) {
  const found = [];
  const re = /@(Test|Suite)\b/g;
  let m;
  while ((m = re.exec(code))) {
    let j = m.index + m[0].length;
    while (code[j] === " ") j += 1;
    if (code[j] !== "(") continue;
    let depth = 0;
    let inString = false;
    let k = j;
    for (; k < code.length; k += 1) {
      const c = code[k];
      if (inString) {
        if (c === "\\") k += 1;
        else if (c === '"') inString = false;
        continue;
      }
      if (c === '"') inString = true;
      else if (c === "(") depth += 1;
      else if (c === ")") {
        depth -= 1;
        if (depth === 0) break;
      }
    }
    found.push({ line: lineOf(code, m.index), text: code.slice(m.index, k + 1) });
  }
  return found;
}

function matchLines(text, regex) {
  const hits = [];
  text.split("\n").forEach((line, idx) => {
    if (regex.test(line)) hits.push(idx + 1);
  });
  return hits;
}

function loadBaseline(file) {
  if (!fs.existsSync(file)) return {};
  const data = JSON.parse(fs.readFileSync(file, "utf8"));
  const baseline = data.baseline || {};
  for (const [rule, files] of Object.entries(baseline)) {
    for (const [name, entry] of Object.entries(files)) {
      if (!Number.isInteger(entry.count) || entry.count < 1 || !entry.reason || !String(entry.reason).trim()) {
        throw new Error(file + ": baseline " + rule + " / " + name + " needs a count of 1 or more and a reason");
      }
    }
  }
  return baseline;
}

// findings: [{file, rule, line}]. rules: {RULE: {what, fix, tool}}. Returns message strings.
// Only growth fails. A count that shrank, or an entry whose file is clean now, passes without editing the
// baseline, so a test-only fix never needs a policy-file change. `--update-baseline` lowers numbers on demand.
function ratchet({ findings, scanned, rules, baseline, baselineName, mode }) {
  const messages = [];
  const byKey = new Map();
  for (const f of findings) {
    const key = f.rule + "\x00" + f.file;
    if (!byKey.has(key)) byKey.set(key, []);
    byKey.get(key).push(f.line);
  }
  for (const [key, lines] of [...byKey.entries()].sort()) {
    const [rule, file] = key.split("\x00");
    const allowed = ((baseline[rule] || {})[file] || {}).count || 0;
    if (lines.length > allowed) {
      const where = lines.slice(0, 5).map((l) => file + ":" + l).join(", ");
      const grew = allowed ? " This file has " + lines.length + " but the baseline allows " + allowed + "." : "";
      messages.push(rule + ": " + rules[rule].what + " at " + where + "." + grew + " Fix: " + rules[rule].fix);
    }
  }
  return messages;
}

// Lowers or removes baseline counts. It never adds an entry and never raises a number.
function updateBaseline(baselineFile, findings) {
  const data = JSON.parse(fs.readFileSync(baselineFile, "utf8"));
  const counts = {};
  for (const f of findings) {
    counts[f.rule] = counts[f.rule] || {};
    counts[f.rule][f.file] = (counts[f.rule][f.file] || 0) + 1;
  }
  for (const [rule, files] of Object.entries(data.baseline || {})) {
    for (const [file, entry] of Object.entries(files)) {
      const now = (counts[rule] || {})[file] || 0;
      if (now === 0) delete files[file];
      else if (now < entry.count) entry.count = now;
    }
    if (Object.keys(files).length === 0) delete data.baseline[rule];
  }
  fs.writeFileSync(baselineFile, JSON.stringify(data, null, 2) + "\n");
}

// check: the repo path of the checks.d script that runs this checker.
function runCli({ argv, scan, rules, baselineFile, baselineName, check, root = REPO_ROOT, out = console.log }) {
  const mode = argv.includes("--staged") ? "staged" : argv.includes("--all") ? "all" : null;
  if (!mode) {
    out("usage: --staged | --all [--update-baseline]");
    return 2;
  }
  const files = listFiles(mode, root, [check, baselineName].filter(Boolean));
  const findings = [];
  for (const { file, read } of files) findings.push(...scan(file, read()));
  if (argv.includes("--update-baseline")) {
    updateBaseline(baselineFile, findings);
    out("baseline lowered where counts shrank");
    return 0;
  }
  const messages = ratchet({
    findings,
    scanned: files.map((f) => f.file),
    rules,
    baseline: loadBaseline(baselineFile),
    baselineName,
    mode,
  });
  for (const m of messages) out(m);
  return messages.length ? 1 : 0;
}

module.exports = {
  REPO_ROOT,
  isTestFile,
  listFiles,
  stagedNames,
  stripComments,
  lineOf,
  swiftAttributes,
  matchLines,
  loadBaseline,
  ratchet,
  updateBaseline,
  runCli,
};
