#!/usr/bin/env node
// Usage:
//   node scripts/tools/split-localization-catalog.js
//   node scripts/tools/split-localization-catalog.js --check

const fs = require("node:fs");
const path = require("node:path");

const REPO_ROOT = path.resolve(__dirname, "../..");
const RESOURCES = path.join(REPO_ROOT, "parentodo-ios/Parentodo/Resources");
const SOURCES = path.join(REPO_ROOT, "parentodo-ios/Parentodo/Sources");
const LEGACY = path.join(RESOURCES, "Localizable.xcstrings");

const TABLES = {
  Auth: ["auth", "att"],
  Onboarding: ["onboarding"],
  Home: ["home", "activity", "status", "time", "filter"],
  Todos: ["new_edit", "newedit", "notification"],
  Guides: ["schedule", "content", "guide", "reminder"],
  Settings: ["settings", "plan", "profile"],
  Family: ["family", "member", "invite", "child", "store"],
};
const FALLBACK_TABLE = "Common";

function tableForKey(key) {
  const head = key.split(".")[0];
  for (const [table, prefixes] of Object.entries(TABLES)) {
    if (prefixes.includes(head)) return table;
  }
  return FALLBACK_TABLE;
}

function walk(dir, files = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, files);
    else if (entry.isFile() && entry.name.endsWith(".swift")) files.push(full);
  }
  return files;
}

function splitCatalog() {
  const catalog = JSON.parse(fs.readFileSync(LEGACY, "utf8"));
  const byTable = new Map();
  const unknown = [];
  for (const [key, value] of Object.entries(catalog.strings)) {
    const table = tableForKey(key);
    if (table === FALLBACK_TABLE) unknown.push(key);
    if (!byTable.has(table)) byTable.set(table, {});
    byTable.get(table)[key] = value;
  }
  const written = [];
  for (const [table, strings] of byTable) {
    const target = path.join(RESOURCES, `${table}.xcstrings`);
    const body = { sourceLanguage: catalog.sourceLanguage, strings, version: catalog.version };
    fs.writeFileSync(target, `${JSON.stringify(body, null, 2)}\n`);
    written.push([table, Object.keys(strings).length]);
  }
  fs.rmSync(LEGACY, { force: true });
  return { written, unknown };
}

function rewriteCallSites() {
  const changed = [];
  for (const file of walk(SOURCES)) {
    const text = fs.readFileSync(file, "utf8");
    let out = "";
    let cursor = 0;
    let edits = 0;
    const pattern = /AppStrings\.(localized|format)\(\s*/g;
    let match;
    while ((match = pattern.exec(text)) !== null) {
      const after = text.slice(match.index + match[0].length);
      if (after.startsWith("table:")) continue;
      const key = after.match(/^"([^"]+)"/);
      if (!key) continue;
      const table = tableForKey(key[1]);
      const insertAt = match.index + match[0].length;
      out += text.slice(cursor, insertAt) + `"${table}", `;
      cursor = insertAt;
      edits += 1;
    }
    if (edits > 0) {
      out += text.slice(cursor);
      fs.writeFileSync(file, out);
      changed.push([path.relative(REPO_ROOT, file), edits]);
    }
  }
  return changed;
}

function report() {
  const tables = fs
    .readdirSync(RESOURCES)
    .filter((name) => name.endsWith(".xcstrings"))
    .map((name) => {
      const catalog = JSON.parse(fs.readFileSync(path.join(RESOURCES, name), "utf8"));
      return [name.replace(".xcstrings", ""), Object.keys(catalog.strings).length];
    });
  for (const [table, keys] of tables) console.log(`${String(keys).padStart(4)}  ${table}.xcstrings`);
  return tables;
}

if (require.main === module) {
  if (process.argv.includes("--check")) {
    report();
  } else {
    const { written, unknown } = splitCatalog();
    console.log(`[l10n] wrote ${written.length} tables: ${written.map(([t, n]) => `${t}(${n})`).join(" ")}`);
    if (unknown.length) console.log(`[l10n] ${unknown.length} keys fell back to Common, first: ${unknown.slice(0, 5).join(", ")}`);
    const changed = rewriteCallSites();
    const total = changed.reduce((sum, [, n]) => sum + n, 0);
    console.log(`[l10n] rewrote ${total} call sites across ${changed.length} files`);
  }
}

module.exports = { tableForKey };
