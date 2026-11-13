const fs = require("node:fs");
const path = require("node:path");

const DEFAULT_RESOURCES = path.join(__dirname, "../../parentodo-ios/Parentodo/Resources");
const DEFAULT_SOURCES = path.join(__dirname, "../../parentodo-ios/Parentodo");

function unescape(value) {
  return value.replace(/\\"/g, '"').replace(/\\\\/g, "\\");
}

function stripComments(text) {
  return text
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/^\s*\/\/.*$/gm, "");
}

function parseKeys(text) {
  const keys = new Set();
  const re = /"((?:[^"\\]|\\.)*)"\s*=/g;
  let match;
  while ((match = re.exec(stripComments(text)))) keys.add(unescape(match[1]));
  return keys;
}

function readKeys(file) {
  return parseKeys(fs.readFileSync(file, "utf8"));
}

function shippedLocales(resourcesDir) {
  return fs
    .readdirSync(resourcesDir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory() && entry.name.endsWith(".lproj"))
    .map((entry) => entry.name)
    .filter((name) =>
      fs
        .readdirSync(path.join(resourcesDir, name))
        .some((file) => file.endsWith(".strings"))
    )
    .sort();
}

function codeKeys(sourcesDir) {
  const keys = new Set();
  const patterns = [
    /SiriDialog\.text\(\s*"((?:[^"\\]|\\.)*)"/g,
    /SiriDialog\.prompt\(\s*"((?:[^"\\]|\\.)*)"/g,
    /LocalizedStringResource\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*table:\s*"Siri"/g,
  ];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        walk(file);
        continue;
      }
      if (!entry.name.endsWith(".swift")) continue;
      const text = stripComments(fs.readFileSync(file, "utf8"));
      for (const pattern of patterns) {
        let match;
        while ((match = pattern.exec(text))) keys.add(unescape(match[1]));
      }
    }
  };
  walk(sourcesDir);
  return keys;
}

function diff(left, right) {
  return [...left].filter((key) => !right.has(key)).sort();
}

function check(resourcesDir = DEFAULT_RESOURCES, sourcesDir = DEFAULT_SOURCES) {
  const problems = [];
  const locales = shippedLocales(resourcesDir);
  if (locales.length === 0) {
    problems.push("no localizations found under " + resourcesDir);
    return problems;
  }

  const baselineFile = path.join(resourcesDir, "en.lproj/Siri.strings");
  if (!fs.existsSync(baselineFile)) {
    problems.push("en.lproj/Siri.strings is missing; it is the key baseline");
    return problems;
  }
  const baseline = readKeys(baselineFile);
  if (baseline.size === 0) problems.push("en.lproj/Siri.strings has no keys");

  for (const locale of locales) {
    const file = path.join(resourcesDir, locale, "Siri.strings");
    if (!fs.existsSync(file)) {
      problems.push(`${locale}/Siri.strings is missing for a shipped localization`);
      continue;
    }
    const keys = readKeys(file);
    const missing = diff(baseline, keys);
    const extra = diff(keys, baseline);
    if (missing.length) problems.push(`${locale}/Siri.strings misses: ${missing.join(" | ")}`);
    if (extra.length) problems.push(`${locale}/Siri.strings has unknown keys: ${extra.join(" | ")}`);
  }

  for (const key of diff(codeKeys(sourcesDir), baseline)) {
    problems.push(`Siri dialog key is used in code but missing from en.lproj/Siri.strings: ${key}`);
  }

  return problems;
}

if (require.main === module) {
  const problems = check(process.argv[2], process.argv[3]);
  if (problems.length === 0) {
    console.log("[siri-dialogs] every shipped localization carries the full Siri dialog table");
  } else {
    for (const problem of problems) console.error("[siri-dialogs] ERROR " + problem);
    process.exitCode = 1;
  }
}

module.exports = { check, parseKeys, shippedLocales, codeKeys, stripComments };
