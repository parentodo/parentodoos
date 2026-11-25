#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-modularity.js                 fail on a file over its budget
//   node scripts/verify/check-modularity.js --only-stdin    the same, only for the NUL-separated paths on stdin
//   node scripts/verify/check-modularity.js --update-baseline
//   node scripts/verify/check-modularity.js --list
//   node scripts/verify/check-modularity.js --coverage [--all]

const fs = require("node:fs");
const path = require("node:path");

const REPO_ROOT = path.resolve(__dirname, "../..");
const BUDGETS_PATH = path.join(__dirname, "modularity-budgets.json");

function globToRegExp(glob) {
  let out = "^";
  for (let i = 0; i < glob.length; i += 1) {
    const char = glob[i];
    if (char === "*") {
      if (glob[i + 1] === "*") {
        out += ".*";
        i += 1;
        if (glob[i + 1] === "/") i += 1;
      } else {
        out += "[^/]*";
      }
    } else if (".+^$()[]{}|\\".includes(char)) {
      out += `\\${char}`;
    } else {
      out += char;
    }
  }
  return new RegExp(`${out}$`);
}

const IGNORED_DIRECTORIES = new Set([
  "node_modules",
  ".git",
  ".build",
  ".swiftpm",
  ".derivedData",
  "DerivedData",
  "Pods",
  "build",
  "vendor",
  ".omc",
  ".omx",
  ".crashlytics",
]);

function walk(dir, files = [], root = dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (IGNORED_DIRECTORIES.has(entry.name)) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      walk(full, files, root);
    } else if (entry.isFile()) {
      files.push(path.relative(root, full).split(path.sep).join("/"));
    }
  }
  return files;
}

function sizeOf(file, rule, root) {
  const text = fs.readFileSync(path.join(root, file), "utf8");
  if (rule.maxKeys !== undefined) {
    const catalog = JSON.parse(text);
    return Object.keys(catalog.strings || {}).length;
  }
  const lines = text.split("\n");
  if (lines[lines.length - 1] === "") lines.pop();
  if (!rule.ignoreCommentOnlyLines) return lines.length;
  let inBlock = false;
  let counted = 0;
  for (const line of lines) {
    const trimmed = line.trim();
    if (inBlock) {
      if (trimmed.includes("*/")) inBlock = false;
      continue;
    }
    if (trimmed.startsWith("//")) continue;
    if (trimmed.startsWith("/*")) {
      if (!trimmed.includes("*/", 2)) inBlock = true;
      continue;
    }
    counted += 1;
  }
  return counted;
}

function measure(config, files, root = REPO_ROOT) {
  const measured = new Map();
  for (const rule of config.rules) {
    const include = globToRegExp(rule.glob);
    const exclude = (rule.exclude || []).map(globToRegExp);
    for (const file of files) {
      if (!include.test(file)) continue;
      if (exclude.some((re) => re.test(file))) continue;
      const size = sizeOf(file, rule, root);
      const budget = rule.maxLines ?? rule.maxKeys;
      const current = measured.get(file);
      if (!current || budget > current.budget) {
        measured.set(file, { rule: rule.id, size, budget });
      }
    }
  }
  return measured;
}

// A glob that matches nothing is a budget that silently stopped applying (scripts/*.js did after the scripts were grouped into folders).
function emptyGlobRules(config, files) {
  return config.rules.filter((rule) => {
    const include = globToRegExp(rule.glob);
    const exclude = (rule.exclude || []).map(globToRegExp);
    return !files.some((file) => include.test(file) && !exclude.some((re) => re.test(file)));
  });
}

function validateBaseline(baseline) {
  const problems = [];
  for (const [file, entry] of Object.entries(baseline || {})) {
    if (entry === null || typeof entry !== "object" || Array.isArray(entry)) {
      problems.push(`${file}: baseline entry must be an object with lines and reason`);
      continue;
    }
    if (typeof entry.lines !== "number" || !Number.isFinite(entry.lines)) {
      problems.push(`${file}: baseline entry has no numeric lines`);
    }
    if (typeof entry.reason !== "string" || entry.reason.trim() === "") {
      problems.push(`${file}: baseline entry needs a reason (why this file is allowed to stay over budget)`);
    }
  }
  return problems;
}

function staleBaselineEntries(baseline, measured) {
  const stale = [];
  for (const [file, entry] of Object.entries(baseline || {})) {
    const got = measured.get(file);
    if (!got) {
      stale.push({ file, recorded: entry && entry.lines, detail: "no longer measured (file moved or deleted)" });
      continue;
    }
    if (got.size <= got.budget) {
      stale.push({ file, recorded: entry && entry.lines, detail: `${got.size} is inside the ${got.budget} budget` });
    }
  }
  return stale;
}

function coverageReport(config, files, root = REPO_ROOT, options = {}) {
  const includeDotDirs = options.includeDotDirs === true;
  const visible = includeDotDirs ? files : files.filter((file) => !(file.split("/")[0] || "").startsWith("."));
  const measured = measure(config, visible, root);
  const rows = (keyFor) => {
    const groups = new Map();
    for (const file of visible) {
      const key = keyFor(file);
      if (!groups.has(key)) groups.set(key, { key, measured: 0, unmeasured: 0, largest: 0, examples: [] });
      const row = groups.get(key);
      const got = measured.get(file);
      if (got) {
        row.measured += 1;
        if (got.size > row.largest) row.largest = got.size;
      } else {
        row.unmeasured += 1;
        row.examples.push(file);
      }
    }
    return [...groups.values()]
      .map((row) => ({ ...row, examples: row.examples.sort().slice(0, 2) }))
      .sort((a, b) => a.key.localeCompare(b.key));
  };
  return {
    byExtension: rows((file) => {
      const ext = path.extname(file);
      return ext === "" ? "(none)" : ext;
    }),
    byDirectory: rows((file) => file.split("/")[0] || "."),
  };
}

function formatCoverage(coverage) {
  const lines = [];
  const section = (title, rows) => {
    lines.push(`[modularity] coverage ${title}`);
    lines.push(`  ${"scope".padEnd(24)}${"measured".padStart(9)}${"unmeasured".padStart(12)}${"largest".padStart(9)}  examples of unmeasured`);
    for (const row of rows) {
      const examples = row.examples.length > 0 ? row.examples.join(", ") : "-";
      lines.push(
        `  ${row.key.padEnd(24)}${String(row.measured).padStart(9)}${String(row.unmeasured).padStart(12)}${String(row.largest).padStart(9)}  ${examples}`,
      );
    }
  };
  section("by extension", coverage.byExtension);
  section("by top-level directory", coverage.byDirectory);
  return lines.join("\n");
}

const BUDGETS_FILE = "scripts/verify/modularity-budgets.json";
const SPLIT_FIX = "split the file by domain into smaller files (parsing, rules, CLI, ...) that each fit the budget; do not raise the budget";

// Line of the first JSON string equal to value in the budgets file, so a finding points at its entry or rule.
function budgetsLine(text, value) {
  const at = text.indexOf(JSON.stringify(value));
  return at === -1 ? 1 : text.slice(0, at).split("\n").length;
}

// Every violation as a "MODULARITY: <what> at <file:line>. Fix: <fix>." line (scripts/verify/checks.d/README).
// only: the paths a commit stages; then a finding counts only when one of them can cause it.
function findings(config, budgetsText, allFiles, only) {
  const baseline = config.baseline || {};
  const touches = (file) => !only || only.has(file) || only.has(BUDGETS_FILE);
  const out = [];
  for (const problem of validateBaseline(baseline)) {
    const file = problem.slice(0, problem.indexOf(": "));
    if (!touches(file)) continue;
    out.push(`MODULARITY: ${problem} at ${BUDGETS_FILE}:${budgetsLine(budgetsText, file)}. Fix: give the entry a numeric "lines" and a "reason", or delete it.`);
  }
  for (const rule of emptyGlobRules(config, allFiles)) {
    const include = globToRegExp(rule.glob);
    if (only && !only.has(BUDGETS_FILE) && ![...only].some((file) => include.test(file))) continue;
    out.push(`MODULARITY: rule ${rule.id} glob '${rule.glob}' matches no file at ${BUDGETS_FILE}:${budgetsLine(budgetsText, rule.glob)}. Fix: point it at the folder the files moved to (for example scripts/**/*.js) or delete the rule.`);
  }
  const measured = measure(config, allFiles);
  for (const { file, recorded, detail } of staleBaselineEntries(baseline, measured)) {
    if (!touches(file)) continue;
    out.push(`MODULARITY: the baseline entry for ${file} is stale (recorded ${recorded}, but ${detail}) at ${BUDGETS_FILE}:${budgetsLine(budgetsText, file)}. Fix: delete that entry from ${BUDGETS_FILE}.`);
  }
  for (const [file, { rule, size, budget }] of [...measured].sort()) {
    const recorded = baseline[file]?.lines ?? 0;
    if (size <= Math.max(budget, recorded) || !touches(file)) continue;
    const unit = rule === "catalog-keys" ? "keys" : "lines";
    out.push(recorded > budget
      ? `MODULARITY: ${file} has ${size} ${unit}, more than the ${recorded} its baseline entry accepts (budget ${budget}, rule ${rule}) at ${file}:1. Fix: bring it back to ${recorded} ${unit} or fewer, or ${SPLIT_FIX}.`
      : `MODULARITY: ${file} has ${size} ${unit}, over the ${budget}-${unit.slice(0, -1)} budget of rule ${rule} at ${file}:1. Fix: ${SPLIT_FIX}.`);
  }
  return out;
}

function main(argv) {
  const budgetsText = fs.readFileSync(BUDGETS_PATH, "utf8");
  const config = JSON.parse(budgetsText);
  const baseline = config.baseline || {};
  const allFiles = walk(REPO_ROOT);

  if (argv.includes("--coverage")) {
    console.log(formatCoverage(coverageReport(config, allFiles, REPO_ROOT, { includeDotDirs: argv.includes("--all") })));
    return 0;
  }

  if (argv.includes("--update-baseline")) {
    const next = {};
    for (const [file, { size, budget }] of [...measure(config, allFiles)].sort()) {
      if (size > budget) next[file] = { lines: size, reason: baseline[file]?.reason ?? "" };
    }
    config.baseline = next;
    fs.writeFileSync(BUDGETS_PATH, `${JSON.stringify(config, null, 2)}\n`);
    console.log(`[modularity] baseline updated with ${Object.keys(next).length} file(s)`);
    const undocumented = Object.keys(next).filter((file) => next[file].reason === "");
    if (undocumented.length > 0) {
      for (const file of undocumented) console.log(`[modularity] ERROR ${file}: fill in the reason for this new exception`);
      return 1;
    }
    return 0;
  }

  if (argv.includes("--list")) {
    for (const [file, { rule, size, budget }] of [...measure(config, allFiles)].sort()) {
      console.log(`${String(size).padStart(6)}  ${String(budget).padStart(5)}  ${rule}  ${file}`);
    }
    return 0;
  }

  // --only-stdin: a NUL-separated list of paths on stdin (lib/changed-paths.js --staged -z).
  const only = argv.includes("--only-stdin")
    ? new Set(fs.readFileSync(0, "utf8").split("\0").filter(Boolean))
    : null;
  const found = findings(config, budgetsText, allFiles, only);
  if (found.length === 0) {
    console.log("[modularity] every file is inside its domain budget");
    return 0;
  }
  for (const line of found) console.log(line);
  return 1;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { findings, emptyGlobRules, globToRegExp, measure, walk, validateBaseline, staleBaselineEntries, coverageReport, formatCoverage, IGNORED_DIRECTORIES };
