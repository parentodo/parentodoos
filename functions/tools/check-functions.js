#!/usr/bin/env node
"use strict";
// FUNCTIONS:* static checks for Cloud Functions JS, with node built-ins only (owner
// decision D-1 is open, so no ESLint or TypeScript). Each rule names a past mistake.
//
// Usage: node functions/tools/check-functions.js [--all | --staged]

const fs = require("fs");
const path = require("path");
const vm = require("vm");
const { execFileSync } = require("child_process");
const { tokenize, matchingClose } = require("./js-tokens");
const { testFiles } = require("./unit-tests");

const FUNCTIONS_DIR = path.join(__dirname, "..");
const REPO_DIR = path.join(FUNCTIONS_DIR, "..");
const EMULATOR_SUITE = "scripts/verify/run-functions-emulator-suite.sh";
const CAMEL_BASELINE = path.join(__dirname, "camel-case-write-keys-baseline.json");

const KEYWORDS = new Set(("break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new return super switch this throw try typeof var void while with yield async await of get set static null true false").split(" "));
const GLOBALS = new Set([...Object.getOwnPropertyNames(globalThis), ...("require module exports __dirname __filename process console Buffer setTimeout clearTimeout setInterval clearInterval setImmediate clearImmediate queueMicrotask structuredClone fetch AbortSignal AbortController URL URLSearchParams TextEncoder TextDecoder globalThis Object Array String Number Boolean Symbol BigInt Math JSON Date RegExp Error TypeError RangeError SyntaxError ReferenceError EvalError URIError AggregateError Promise Map Set WeakMap WeakSet WeakRef FinalizationRegistry Reflect Proxy Intl Atomics SharedArrayBuffer ArrayBuffer DataView Uint8Array Uint16Array Uint32Array Int8Array Int16Array Int32Array Float32Array Float64Array BigInt64Array BigUint64Array parseInt parseFloat isNaN isFinite encodeURIComponent decodeURIComponent encodeURI decodeURI Infinity NaN undefined crypto performance escape unescape arguments eval Function Iterator").split(" ")]);

// Identifiers a file declares anywhere. File-wide, not scope-exact: it over-collects
// (parameters, object keys inside patterns), so it can miss an undefined name but never
// invents one.
function declaredNames(tokens) {
  const names = new Set();
  const addPattern = (from, to) => { for (let j = from; j <= to; j++) if (tokens[j].type === "id") names.add(tokens[j].value); };
  for (let k = 0; k < tokens.length; k++) {
    const t = tokens[k];
    const next = tokens[k + 1];
    if (t.type === "id" && (t.value === "function" || t.value === "class")) {
      const name = next?.value === "*" ? tokens[k + 2] : next;
      if (name?.type === "id") names.add(name.value);
    }
    if (t.type === "id" && (t.value === "const" || t.value === "let" || t.value === "var") && next) {
      let j = k + 1;
      for (;;) {
        const b = tokens[j];
        if (!b) break;
        if (b.type === "id") { names.add(b.value); }
        else if (b.value === "{" || b.value === "[") { const close = matchingClose(tokens, j); addPattern(j, close); j = close; }
        else break;
        // Multiple declarators: skip the initializer to a top-level comma.
        j++;
        if (tokens[j]?.value !== "=") { if (tokens[j]?.value === ",") { j++; continue; } break; }
        let depth = 0;
        for (j++; j < tokens.length; j++) {
          const v = tokens[j];
          if (v.type !== "punc") continue;
          if ("([{".includes(v.value)) depth++;
          else if (")]}".includes(v.value)) { if (depth-- === 0) break; }
          else if (depth === 0 && (v.value === ";" || v.value === ",")) break;
        }
        if (tokens[j]?.value === "," && (tokens[j + 1]?.type === "id" || tokens[j + 1]?.value === "{" || tokens[j + 1]?.value === "[") && tokens[j + 2]?.value !== ":") { j++; continue; }
        break;
      }
    }
    if (t.value === "(" && !/^(if|for|while|switch|with)$/.test(tokens[k - 1]?.value || "")) {
      const close = matchingClose(tokens, k);
      const after = tokens[close + 1];
      if (after && (after.value === "=>" || after.value === "{")) addPattern(k, close);
    }
    if (t.type === "id" && next?.value === "=>") names.add(t.value);
    if (t.value === "catch" && next?.value === "(") addPattern(k + 1, matchingClose(tokens, k + 1));
  }
  return names;
}

// Token indexes that sit directly in a class body (not inside a method or initializer).
function classBodyIndexes(tokens) {
  const direct = new Set();
  const kinds = [];
  let pendingClass = false;
  for (let k = 0; k < tokens.length; k++) {
    const t = tokens[k];
    if (t.type === "id" && t.value === "class" && ![".", "?."].includes(tokens[k - 1]?.value) && tokens[k + 1]?.value !== ":") pendingClass = true;
    else if (t.type === "punc" && t.value === "{") { kinds.push(pendingClass ? "class" : "other"); pendingClass = false; continue; }
    else if (t.type === "punc" && t.value === "}") { kinds.pop(); continue; }
    if (kinds[kinds.length - 1] === "class") direct.add(k);
  }
  return direct;
}

function undefinedNames(rel, source) {
  const tokens = tokenize(source);
  const inClassBody = classBodyIndexes(tokens);
  const declared = declaredNames(tokens);
  const out = [];
  const seen = new Set();
  for (let k = 0; k < tokens.length; k++) {
    const t = tokens[k];
    if (t.type !== "id" || KEYWORDS.has(t.value) || GLOBALS.has(t.value) || declared.has(t.value)) continue;
    const before = tokens[k - 1];
    if (before && (before.value === "." || before.value === "?." || before.value === "#")) continue;
    if (before && (before.value === "break" || before.value === "continue")) continue; // a label use
    const next = tokens[k + 1];
    if (!next || next.value === ":" || next.value === "=>") continue;
    if (inClassBody.has(k) && [";", "=", "}"].includes(next.value) && [undefined, "{", ";", "}", "static"].includes(before?.value)) continue; // a class field name, not a value in its initializer
    if (next.value === "(") {
      const close = matchingClose(tokens, k + 1);
      if (tokens[close + 1]?.value === "{") continue; // a method definition, not a call
    }
    if (seen.has(t.value)) continue;
    seen.add(t.value);
    out.push("FUNCTIONS:UNDEFINED_NAME: " + t.value + " is used but never declared or required at " + rel + ":" + t.line + ". Fix: require " + t.value + " from the module that exports it (or declare it) in " + rel + ".");
  }
  return out;
}

// transaction.set(ref, ...), batch.update(...), someRef.create(...), db.doc(...).set(...).
// A Map or Set receiver (cache.set) is not a write.
function isFirestoreWriter(receiver) {
  if (!receiver) return false;
  if (receiver.value === ")") return true;
  return receiver.type === "id" && /^(transaction|tx|batch|writer|bulkWriter)$|Ref$|^ref$/.test(receiver.value);
}

function camelCaseWriteKeys(rel, source) {
  const tokens = tokenize(source);
  const out = [];
  const scanObject = (j) => {
    const objClose = matchingClose(tokens, j);
    for (let m = j + 1; m < objClose; m++) {
      const key = tokens[m];
      const prevTok = tokens[m - 1].value;
      if ((prevTok === "{" && m === j + 1 || prevTok === ",") && (key.type === "id" || key.type === "str") && /^[a-z][a-z0-9]*[A-Z]/.test(key.value)) {
        out.push("FUNCTIONS:CAMEL_CASE_WRITE_KEY: Firestore field " + key.value + " is camelCase at " + rel + ":" + key.line + ". Fix: name the field in snake_case to match docs/policies/domain/firestore-data-model-contract.md.");
      }
      if (key.type === "punc" && "([{".includes(key.value)) m = matchingClose(tokens, m);
      if (m < 0) break;
    }
  };
  if (/-plan\.js$/.test(rel)) {
    for (let k = 0; k < tokens.length - 2; k++) {
      if (tokens[k].value !== "fields") continue;
      const prev = tokens[k - 1]?.value;
      const value = tokens[k + 1].value === ":" ? tokens[k + 2].value : null;
      const shorthand = ["{", ","].includes(prev) && [",", "}"].includes(tokens[k + 1].value);
      const assigned = prev === "." && tokens[k + 1].value === "=" || prev === "[" && tokens[k + 1].value === "]" && tokens[k + 2].value === "=";
      if (value === "{") {
        scanObject(k + 2);
      } else if (value !== null || shorthand || assigned) {
        out.push("FUNCTIONS:PLAN_FIELDS_NOT_LITERAL: an intent's fields is not an object literal, so the camelCase write-key check cannot read its keys, at " + rel + ":" + tokens[k].line + ". Fix: write the fields as an object literal inside the intent.");
      }
    }
  }
  for (let k = 1; k < tokens.length - 2; k++) {
    if (tokens[k - 1].value !== "." || !["set", "update", "create"].includes(tokens[k].value) || tokens[k + 1].value !== "(") continue;
    if (!isFirestoreWriter(tokens[k - 2])) continue;
    const close = matchingClose(tokens, k + 1);
    let j = k + 2;
    while (j < close && tokens[j].value !== "{") {
      if (tokens[j].type === "punc" && "([".includes(tokens[j].value)) j = matchingClose(tokens, j);
      if (j < 0) break;
      j++;
    }
    if (j < 0 || j >= close) continue;
    scanObject(j);
  }
  return out;
}

const PURE_BLOCKERS = /^(firebase-admin|firebase-functions|@opentelemetry|google-auth-library)(\/|$)/;

function relativeRequires(tokens) {
  const specs = [];
  for (let k = 0; k < tokens.length - 3; k++) {
    if (tokens[k].value === "require" && tokens[k + 1].value === "(" && tokens[k + 2].type === "str" && tokens[k + 3].value === ")") specs.push(tokens[k + 2].value);
  }
  return specs;
}

// A planner is pure when nothing it requires, directly or through relative requires,
// reaches the Firestore or Functions SDK. Derived from the code, not a hand list.
function pureFiles(srcDir) {
  const memo = new Map();
  const isPure = (file, stack = new Set()) => {
    if (memo.has(file)) return memo.get(file);
    if (stack.has(file)) return true;
    stack.add(file);
    let pure = true;
    for (const spec of relativeRequires(tokenize(fs.readFileSync(file, "utf8")))) {
      if (PURE_BLOCKERS.test(spec)) { pure = false; break; }
      if (!spec.startsWith(".")) continue;
      const target = [path.resolve(path.dirname(file), spec), path.resolve(path.dirname(file), spec) + ".js"].find((f) => fs.existsSync(f) && fs.statSync(f).isFile());
      if (target && target.endsWith(".js") && !isPure(target, stack)) { pure = false; break; }
    }
    memo.set(file, pure);
    return pure;
  };
  return fs.readdirSync(srcDir).filter((n) => n.endsWith(".js")).filter((n) => isPure(path.join(srcDir, n)));
}

function civilNoonLiterals(rel, source) {
  if (rel.endsWith("/lifecycle-dates.js")) return [];
  return tokenize(source)
    .filter((t) => (t.type === "str" || t.type === "tpl") && t.value.includes("T12:00:00"))
    .map((t) => "FUNCTIONS:CIVIL_NOON_LITERAL: a civil date is hand-parsed with T12:00:00 at " + rel + ":" + t.line + ". Fix: call civilNoon(value) from src/lifecycle-dates.js instead.");
}

// "now = new Date()" as a default parameter is the injection point functions/AGENTS.md asks
// for; a clock read anywhere else in a pure planner makes it non-deterministic.
function clockReads(rel, source) {
  const tokens = tokenize(source);
  const out = [];
  for (let k = 0; k < tokens.length - 3; k++) {
    const t = tokens[k];
    const isNewDate = t.value === "new" && tokens[k + 1].value === "Date" && tokens[k + 2].value === "(" && tokens[k + 3].value === ")";
    const isDateNow = t.value === "Date" && tokens[k - 1]?.value !== "." && tokens[k + 1].value === "." && tokens[k + 2].value === "now" && tokens[k + 3].value === "(";
    if (!isNewDate && !isDateNow) continue;
    if (isNewDate) {
      const defaultParam = tokens[k - 1]?.value === "=" && tokens[k - 2]?.type === "id"
        && !/^(const|let|var)$/.test(tokens[k - 3]?.value || "")
        && [",", ")", "}"].includes(tokens[k + 4]?.value);
      if (defaultParam) continue;
    }
    out.push("FUNCTIONS:CLOCK_IN_PLANNER: " + (isNewDate ? "new Date()" : "Date.now()") + " reads the clock inside a pure planner at " + rel + ":" + t.line + ". Fix: take now as a parameter (now = new Date() as the default) and pass it down; see functions/AGENTS.md.");
  }
  return out;
}

const LOCAL_TIME_METHODS = new Set(["getDate", "getDay", "getMonth", "getFullYear", "getYear", "getHours", "getMinutes", "getSeconds", "getTimezoneOffset", "setDate", "setMonth", "setFullYear", "setHours", "setMinutes", "setSeconds", "toLocaleDateString", "toLocaleTimeString", "toDateString"]);

// The server keeps civil dates at UTC noon; device-zone getters move them a day in
// UTC+13/+14 (the Swift side of the same mistake: 906e7909).
function localTimeCalls(rel, source) {
  const tokens = tokenize(source);
  const out = [];
  for (let k = 1; k < tokens.length - 1; k++) {
    const t = tokens[k];
    if (tokens[k - 1].value === "." && LOCAL_TIME_METHODS.has(t.value) && tokens[k + 1].value === "(") {
      out.push("FUNCTIONS:LOCAL_TIME_GETTER: " + t.value + "() uses the server's time zone at " + rel + ":" + t.line + ". Fix: use the UTC form (" + t.value.replace(/^(get|set)/, "$1UTC").replace(/^to(Locale)?(Date|Time)?String$/, "toISOString") + ") or a helper from src/lifecycle-dates.js.");
    }
    if (t.value === "new" && tokens[k + 1].value === "Date" && tokens[k + 2]?.value === "(") {
      const close = matchingClose(tokens, k + 2);
      let depth = 0;
      for (let j = k + 3; j < close; j++) {
        const v = tokens[j];
        if (v.type === "punc" && "([{".includes(v.value)) depth++;
        else if (v.type === "punc" && ")]}".includes(v.value)) depth--;
        else if (depth === 0 && v.value === ",") {
          out.push("FUNCTIONS:LOCAL_TIME_GETTER: new Date(year, month, ...) builds a date in the server's time zone at " + rel + ":" + t.line + ". Fix: use new Date(Date.UTC(year, month, ...)) or civilNoon() from src/lifecycle-dates.js.");
          break;
        }
      }
    }
  }
  return out;
}

const RUNNER_SCRIPT = "node tools/unit-tests.js";

function testWiring({ testScript, unitFiles, integrationFiles, suiteSource }) {
  const out = [];
  if (testScript !== RUNNER_SCRIPT) {
    for (const name of unitFiles) {
      if (!testScript.includes("test/" + name)) {
        out.push("FUNCTIONS:TEST_NOT_RUN: functions/test/" + name + " is not run by npm test at functions/package.json:1. Fix: set scripts.test to \"" + RUNNER_SCRIPT + "\", which runs every test/*.test.js.");
      }
    }
  }
  const defaults = [...suiteSource.matchAll(/TESTS=\(([^)]*)\)/g)].map((m) => m[1]).join(" ");
  for (const name of integrationFiles) {
    if (!defaults.split(/\s+/).includes("test/" + name)) {
      out.push("FUNCTIONS:TEST_NOT_RUN: functions/test/" + name + " is not in the default suite list at " + EMULATOR_SUITE + ":1. Fix: add test/" + name + " to the TESTS=(...) default in " + EMULATOR_SUITE + ".");
    }
  }
  return out;
}

function syntaxErrors(rel, source) {
  try {
    vm.compileFunction(source.replace(/^#!.*/, ""), ["exports", "require", "module", "__filename", "__dirname"], { filename: rel });
    return [];
  } catch (error) {
    const line = (String(error.stack).match(new RegExp(rel.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&") + ":(\\d+)")) || [])[1] || "1";
    return ["FUNCTIONS:SYNTAX: " + error.message + " at " + rel + ":" + line + ". Fix: correct the syntax so node --check " + rel + " passes."];
  }
}

function fileLines(violation) {
  const m = violation.match(/ at ([^ :]+):(\d+)\. Fix:/);
  return m ? m[1] : null;
}

// Per-file count, with a reason, for violations that predate the rule. Over the count
// fails; under it fails too, so the count only goes down.
function applyBaseline(violations, baseline, ruleId, baselineRel) {
  const counts = new Map();
  for (const v of violations) if (v.startsWith(ruleId)) counts.set(fileLines(v), (counts.get(fileLines(v)) || 0) + 1);
  const out = violations.filter((v) => !v.startsWith(ruleId) || counts.get(fileLines(v)) !== baseline[fileLines(v)]?.count);
  for (const [file, entry] of Object.entries(baseline)) {
    const now = counts.get(file) || 0;
    if (now < entry.count) out.push(ruleId + "_BASELINE_STALE: " + file + " has " + now + " findings, below its baseline of " + entry.count + ", at " + baselineRel + ":1. Fix: set its count to " + now + (now === 0 ? " by deleting the entry" : "") + " in " + baselineRel + ".");
  }
  return out;
}

function check(functionsDir = FUNCTIONS_DIR, repoDir = REPO_DIR) {
  const out = [];
  const read = (rel) => fs.readFileSync(path.join(functionsDir, rel), "utf8");
  const list = (dir) => fs.readdirSync(path.join(functionsDir, dir)).filter((n) => n.endsWith(".js")).map((n) => path.join(dir, n));
  const all = [...list(""), ...list("src"), ...list("test"), ...list("tools")];
  const production = [...list(""), ...list("src")];
  const pure = new Set(pureFiles(path.join(functionsDir, "src")).map((n) => path.join("src", n)));
  for (const file of all) {
    const rel = "functions/" + file;
    const source = read(file);
    const syntax = syntaxErrors(rel, source);
    out.push(...syntax);
    if (syntax.length) continue;
    out.push(...undefinedNames(rel, source));
    if (production.includes(file)) {
      out.push(...civilNoonLiterals(rel, source), ...localTimeCalls(rel, source), ...camelCaseWriteKeys(rel, source));
      if (pure.has(file)) out.push(...clockReads(rel, source));
    }
  }
  const { unit, integration } = testFiles(path.join(functionsDir, "test"));
  out.push(...testWiring({
    testScript: JSON.parse(read("package.json")).scripts.test,
    unitFiles: unit,
    integrationFiles: integration,
    suiteSource: fs.existsSync(path.join(repoDir, EMULATOR_SUITE)) ? fs.readFileSync(path.join(repoDir, EMULATOR_SUITE), "utf8") : "",
  }));
  const baseline = JSON.parse(fs.readFileSync(CAMEL_BASELINE, "utf8"));
  return applyBaseline(out, baseline, "FUNCTIONS:CAMEL_CASE_WRITE_KEY", "functions/tools/camel-case-write-keys-baseline.json");
}

function stagedRelevant(repoDir) {
  const staged = execFileSync("git", ["diff", "--cached", "--name-only", "-z"], { cwd: repoDir, encoding: "utf8" }).split("\0");
  return staged.some((f) => f.startsWith("functions/") || f === EMULATOR_SUITE);
}

function main(argv) {
  if (argv.includes("--staged") && !stagedRelevant(REPO_DIR)) return 0;
  const violations = check();
  for (const line of violations) console.error(line);
  return violations.length ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = {
  applyBaseline,
  camelCaseWriteKeys,
  check,
  civilNoonLiterals,
  clockReads,
  localTimeCalls,
  pureFiles,
  syntaxErrors,
  testWiring,
  undefinedNames,
};
