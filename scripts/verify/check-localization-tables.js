#!/usr/bin/env node
// Usage: node scripts/verify/check-localization-tables.js
// Fails when a key used in code is missing from its table, when a table entry has no ja value,
// or when a translation drops a format argument.

const fs = require("node:fs");
const path = require("node:path");

const DEFAULT_ROOT = path.resolve(__dirname, "../..");
const REQUIRED_LANGUAGE = "ja";

const ACCESSOR_TABLE = {
  home: "Home",
  onboarding: "Onboarding",
  settings: "Settings",
  guides: "Guides",
  todos: "Todos",
  auth: "Auth",
  family: "Family",
  common: "Common",
};

const CALL_PATTERNS = [
  {
    re: new RegExp(String.raw`AppStrings\.(home|onboarding|settings|guides|todos|auth|family|common)\(\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: ACCESSOR_TABLE[m[1]], key: m[2] }),
  },
  {
    re: new RegExp(String.raw`AppStrings\.(?:localized|format)\(\s*"([A-Za-z]+)",\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: m[1], key: m[2] }),
  },
  {
    re: new RegExp(String.raw`ScheduleEditStrings\.(?:text|format)\(\s*"([^"]+)"`, "g"),
    read: (m) => ({ table: "ScheduleEdit", key: m[1] }),
  },
];

const FORMAT_SPECIFIER = /%(?:\d+\$)?(?:ll|l)?[@dfsuixX]/g;

function walk(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, files);
    else if (entry.isFile() && entry.name.endsWith(".swift")) files.push(full);
  }
  return files;
}

function loadTables(resources) {
  const tables = new Map();
  for (const name of fs.readdirSync(resources)) {
    if (!name.endsWith(".xcstrings")) continue;
    const catalog = JSON.parse(fs.readFileSync(path.join(resources, name), "utf8"));
    tables.set(name.replace(".xcstrings", ""), catalog.strings || {});
  }
  return tables;
}

function unitValues(localization) {
  if (!localization) return [];
  if (localization.stringUnit) return [localization.stringUnit.value];
  const values = [];
  for (const cases of Object.values(localization.variations || {})) {
    for (const variant of Object.values(cases)) values.push(...unitValues(variant));
  }
  return values;
}

function formatArity(value) {
  return (value.match(FORMAT_SPECIFIER) || []).length;
}

function checkCatalogEntries(tables, problems) {
  for (const [table, entries] of tables) {
    for (const [key, entry] of Object.entries(entries)) {
      if (entry.shouldTranslate === false) continue;
      const localizations = entry.localizations || {};
      const required = unitValues(localizations[REQUIRED_LANGUAGE]);
      if (required.length === 0 || required.some((value) => !value || !value.trim())) {
        problems.push(`${table}/${key} — no ${REQUIRED_LANGUAGE} value`);
        continue;
      }
      const english = unitValues(localizations.en);
      if (english.length === 0) continue;
      const expected = formatArity(english[0]);
      for (const [language, localization] of Object.entries(localizations)) {
        for (const value of unitValues(localization)) {
          if (formatArity(value) !== expected) {
            problems.push(`${table}/${key} — ${language} has ${formatArity(value)} format argument(s), en has ${expected}`);
          }
        }
      }
    }
  }
}

function checkCallSites(root, tables, problems) {
  const sources = path.join(root, "parentodo-ios/Parentodo/Sources");
  const allKeys = new Map();
  for (const [table, entries] of tables) for (const key of Object.keys(entries)) allKeys.set(key, table);
  const used = new Set();

  for (const file of walk(sources)) {
    const text = fs.readFileSync(file, "utf8");
    for (const { re, read } of CALL_PATTERNS) {
      re.lastIndex = 0;
      let match;
      while ((match = re.exec(text)) !== null) {
        const { table, key } = read(match);
        const line = text.slice(0, match.index).split("\n").length;
        const where = `${path.relative(root, file)}:${line}: ${table}/${key}`;
        used.add(`${table}/${key}`);
        const entries = tables.get(table);
        if (!entries) problems.push(`${where} — no ${table}.xcstrings`);
        else if (Object.hasOwn(entries, key)) continue;
        else if (allKeys.has(key)) problems.push(`${where} — key lives in ${allKeys.get(key)}.xcstrings`);
        else problems.push(`${where} — no entry in ${table}.xcstrings, so the English default ships in every language`);
      }
    }
  }
  return used;
}

function main(root = DEFAULT_ROOT, log = console.log) {
  const resources = path.join(root, "parentodo-ios/Parentodo/Resources");
  const tables = loadTables(resources);
  const problems = [];
  const used = checkCallSites(root, tables, problems);
  checkCatalogEntries(tables, problems);
  if (fs.readdirSync(resources).includes("Localizable.xcstrings")) {
    problems.push("Localizable.xcstrings still exists; every key must live in a domain table");
  }

  if (problems.length === 0) {
    log(`[l10n] ${used.size} references resolve across ${tables.size} tables, every entry has ${REQUIRED_LANGUAGE}`);
    return 0;
  }
  for (const problem of problems) log(`[l10n] ERROR ${problem}`);
  log(`[l10n] ${problems.length} problem(s)`);
  return 1;
}

if (require.main === module) process.exit(main());

module.exports = { main };
