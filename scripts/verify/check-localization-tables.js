#!/usr/bin/env node
// Usage: node scripts/verify/check-localization-tables.js

const fs = require("node:fs");
const path = require("node:path");

const REPO_ROOT = path.resolve(__dirname, "../..");
const SOURCES = path.join(REPO_ROOT, "parentodo-ios/Parentodo/Sources");
const RESOURCES = path.join(REPO_ROOT, "parentodo-ios/Parentodo/Resources");

function walk(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, files);
    else if (entry.isFile() && entry.name.endsWith(".swift")) files.push(full);
  }
  return files;
}

function loadTables() {
  const tables = new Map();
  for (const name of fs.readdirSync(RESOURCES)) {
    if (!name.endsWith(".xcstrings")) continue;
    const table = name.replace(".xcstrings", "");
    const catalog = JSON.parse(fs.readFileSync(path.join(RESOURCES, name), "utf8"));
    tables.set(table, new Set(Object.keys(catalog.strings || {})));
  }
  return tables;
}

function main() {
  const tables = loadTables();
  const problems = [];
  const missing = [];
  const used = new Set();
  const allKeys = new Map();
  for (const [table, keys] of tables) for (const key of keys) allKeys.set(key, table);
  const pattern = /AppStrings\.(home|onboarding|settings|guides|todos|auth|family|common)\(\s*"([^"]+)"/g;
  const explicit = /AppStrings\.(?:localized|format)\(\s*"([A-Za-z]+)",\s*"([^"]+)"/g;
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

  for (const file of walk(SOURCES)) {
    const text = fs.readFileSync(file, "utf8");
    for (const re of [pattern, explicit]) {
      let match;
      while ((match = re.exec(text)) !== null) {
        const table = re === pattern ? ACCESSOR_TABLE[match[1]] : match[1];
        const key = re === pattern ? match[2] : match[2];
        used.add(`${table}/${key}`);
        const keys = tables.get(table);
        const where = `${path.relative(REPO_ROOT, file)}: ${table}/${key}`;
        if (!keys) problems.push(`${where} — no ${table}.xcstrings`);
        else if (keys.has(key)) continue;
        else if (allKeys.has(key)) problems.push(`${where} — key lives in ${allKeys.get(key)}.xcstrings`);
        else missing.push(where);
      }
    }
  }

  const leftovers = fs.readdirSync(RESOURCES).filter((name) => name === "Localizable.xcstrings");
  if (leftovers.length) problems.push("Localizable.xcstrings still exists; every key must live in a domain table");

  if (missing.length) {
    console.log(`[l10n] WARN ${missing.length} reference(s) use a key no table defines; the call-site default value is what ships`);
    for (const entry of missing.slice(0, 5)) console.log(`[l10n] WARN ${entry}`);
  }
  if (problems.length === 0) {
    console.log(`[l10n] ${used.size} references resolve across ${tables.size} tables`);
    return 0;
  }
  for (const problem of problems) console.log(`[l10n] ERROR ${problem}`);
  return 1;
}

if (require.main === module) process.exit(main());

module.exports = { main };
