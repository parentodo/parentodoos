#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-modularity.js                 fail on a file over its budget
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

function main(argv) {
  const config = JSON.parse(fs.readFileSync(BUDGETS_PATH, "utf8"));
  const baseline = config.baseline || {};
  const problems = validateBaseline(baseline);
  if (problems.length > 0) {
    for (const problem of problems) console.log(`[modularity] ERROR ${problem}`);
    return 1;
  }
  const allFiles = walk(REPO_ROOT);
  const empty = emptyGlobRules(config, allFiles);
  if (empty.length > 0) {
    for (const rule of empty) {
      console.log(`[MODULARITY] rule ${rule.id} glob '${rule.glob}' matches no file. Fix: point it at the folder the files moved to (for example scripts/**/*.js) or delete the rule in scripts/verify/modularity-budgets.json.`);
    }
    return 1;
  }
  const measured = measure(config, allFiles);

  if (argv.includes("--coverage")) {
    console.log(formatCoverage(coverageReport(config, walk(REPO_ROOT), REPO_ROOT, { includeDotDirs: argv.includes("--all") })));
    return 0;
  }

  if (argv.includes("--update-baseline")) {
    const next = {};
    for (const [file, { size, budget }] of [...measured].sort()) {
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
    for (const [file, { rule, size, budget }] of [...measured].sort()) {
      console.log(`${String(size).padStart(6)}  ${String(budget).padStart(5)}  ${rule}  ${file}`);
    }
    return 0;
  }

  const offenders = [];
  for (const [file, { rule, size, budget }] of [...measured].sort()) {
    const accepted = Math.max(budget, baseline[file]?.lines ?? 0);
    if (size > accepted) {
      offenders.push({ file, rule, size, budget, accepted });
    }
  }

  const stale = staleBaselineEntries(baseline, measured);
  if (stale.length > 0) {
    for (const { file, recorded, detail } of stale) {
      console.log(`[modularity] ERROR ${file}: stale baseline entry, recorded ${recorded} but ${detail}`);
    }
    console.log("[modularity] remove the entry, or run --update-baseline to record only the files that are still over");
    return 1;
  }

  if (offenders.length === 0) {
    console.log("[modularity] every file is inside its domain budget");
    return 0;
  }

  for (const { file, rule, size, budget, accepted } of offenders) {
    const over = accepted === budget ? `over the ${budget} budget` : `grew past the accepted ${accepted}`;
    console.log(`[modularity] ERROR ${file}: ${size} ${rule === "catalog-keys" ? "keys" : "lines"} ${over} (${rule})`);
  }
  console.log("[modularity] split by domain, or record a deliberate exception with --update-baseline");
  return 1;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = { emptyGlobRules, globToRegExp, measure, walk, validateBaseline, staleBaselineEntries, coverageReport, formatCoverage, IGNORED_DIRECTORIES };
