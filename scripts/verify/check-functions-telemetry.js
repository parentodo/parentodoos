#!/usr/bin/env node
// Run: node scripts/verify/check-functions-telemetry.js

const fs = require("fs");
const path = require("path");

const rootFlag = process.argv.indexOf("--root");
const ROOT = rootFlag === -1 ? path.resolve(__dirname, "../..") : process.argv[rootFlag + 1];
const FUNCTIONS = path.join(ROOT, "functions");
const failures = [];

function read(file) {
  try {
    return fs.readFileSync(path.join(FUNCTIONS, file), "utf8");
  } catch (error) {
    failures.push(`${file}: cannot read (${error.message})`);
    return "";
  }
}

function lineOf(source, index) {
  return source.slice(0, index).split("\n").length;
}

const indexSource = read("index.js");

if (indexSource) {
  const telemetryIndex = indexSource.indexOf('require("./src/telemetry")');
  if (telemetryIndex === -1) {
    failures.push('index.js: missing require("./src/telemetry")');
  } else {
    const firstRequire = indexSource.search(/require\(/);
    if (firstRequire !== -1 && firstRequire < telemetryIndex) {
      failures.push(
        `index.js:${lineOf(indexSource, firstRequire)}: telemetry must be required before any other module so the instrumentation patches load first`,
      );
    }
  }
}

const telemetrySource = read("src/telemetry.js");
if (telemetrySource) {
  for (const hook of ["installLogCorrelation", "installStdoutCorrelation"]) {
    if (telemetrySource.indexOf(`function ${hook}(`) === -1) {
      failures.push(`src/telemetry.js: correlation hook ${hook} is not defined`);
    }
    if (telemetrySource.indexOf(`  ${hook}(id);`) === -1) {
      failures.push(`src/telemetry.js: correlation hook ${hook} is never called from start()`);
    }
  }
}

const moduleFiles = fs
  .readdirSync(path.join(FUNCTIONS, "src"))
  .filter((name) => /^index-.*\.js$/.test(name))
  .sort();

for (const file of moduleFiles) {
  const source = read(`src/${file}`);
  if (!source) continue;
  const declared = [...source.matchAll(/^const (\w+) = (?:onCall|onRequest|onSchedule|onDocument\w*)\(/gm)]
    .map((match) => match[1]);
  if (declared.length === 0) continue;
  const base = path.basename(file, ".js");
  if (!new RegExp(`require\\("\\./src/${base}"\\)`).test(indexSource)) {
    failures.push(`index.js: ${file} declares functions but is never required, so they are not instrumented`);
    continue;
  }
  const moduleExports = [...source.matchAll(/^\s{2}(\w+),$/gm)].map((match) => match[1]);
  for (const name of declared.filter((candidate) => moduleExports.includes(candidate))) {
    if (!new RegExp(`exports\\.${name} = `).test(indexSource)) {
      failures.push(
        `src/${file}: ${name} is exported by the module but index.js never re-exports it, so it is not instrumented`,
      );
    }
  }
}

const exported = new Set([...indexSource.matchAll(/^exports\.(\w+) = \w+\.\w+;$/gm)].map((match) => match[1]));
if (indexSource && exported.size === 0) {
  failures.push("index.js: no exports.<name> assignments found, so the check would pass vacuously");
}

if (failures.length > 0) {
  for (const failure of failures) console.error(`[functions-telemetry] ${failure}`);
  process.exit(1);
}
console.log(`[functions-telemetry] ${exported.size} exported function(s) routed through the instrumented entry point`);
