#!/usr/bin/env node
// SKILL-REFS: a project verify/formal/local skill must name only things that exist: test
// selectors and test types, repo paths and scripts, Swift files, and UI simulators.
// A dead reference sends the next agent to a test or script that is not there.
//   node scripts/verify/check-skill-references.js [--root <dir>]
"use strict";
const fs = require("node:fs");
const path = require("node:path");

const SKILL_GLOB = /^(verify|formal|local)-/;
const TEXT_FILE = /\.(md|sh|js|txt|cfg)$/;
const TARGETS = { ParentodoTests: "parentodo-ios/ParentodoTests", ParentodoUITests: "parentodo-ios/ParentodoUITests" };
const PATH_ROOTS = ["scripts/", "./scripts/", ".agents/", "parentodo-ios/", "functions/", "docs/", "parentodo-web/", ".claude/"];
// UI tests run only on these simulator models (scripts/build/ui-test-simulator.js UI_DEVICE_TYPES).
const UI_SIMULATORS = new Set(["iPhone 12", "iPhone Duo"]);
const UDID = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/;

function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else out.push(full);
  }
  return out;
}

function testIndex(root) {
  const index = {};
  for (const [target, rel] of Object.entries(TARGETS)) {
    const dir = path.join(root, rel);
    const types = new Set();
    const methods = new Set();
    const files = new Set();
    for (const file of fs.existsSync(dir) ? walk(dir) : []) {
      if (!file.endsWith(".swift")) continue;
      files.add(path.basename(file));
      const text = fs.readFileSync(file, "utf8");
      for (const m of text.matchAll(/^(?:@[^ ].* )?(?:struct|final class|class) ([A-Za-z_][A-Za-z0-9_]*)/gm)) types.add(m[1]);
      for (const m of text.matchAll(/\bfunc ([A-Za-z_][A-Za-z0-9_]*)\s*\(/g)) methods.add(m[1]);
    }
    index[target] = { types, methods, files };
  }
  return index;
}

function swiftFiles(root) {
  const dir = path.join(root, "parentodo-ios");
  const names = new Set();
  for (const file of fs.existsSync(dir) ? walk(dir).filter((f) => !f.includes("/.build/") && !f.includes("/DerivedData/")) : []) {
    if (file.endsWith(".swift")) names.add(path.basename(file));
  }
  return names;
}

function check(root) {
  const out = [];
  const skillsDir = path.join(root, ".agents", "skills");
  const tests = testIndex(root);
  const allTypes = new Set([...tests.ParentodoTests.types, ...tests.ParentodoUITests.types]);
  const swift = swiftFiles(root);
  const skills = fs.existsSync(skillsDir) ? fs.readdirSync(skillsDir).filter((n) => SKILL_GLOB.test(n)).sort() : [];
  for (const skill of skills) {
    const skillDir = path.join(skillsDir, skill);
    for (const file of walk(skillDir).filter((f) => TEXT_FILE.test(f)).sort()) {
      const rel = path.relative(root, file);
      const lines = fs.readFileSync(file, "utf8").split("\n");
      const add = (i, what, fix) => out.push("SKILL-REFS: " + what + " at " + rel + ":" + (i + 1) + ". Fix: " + fix + ".");
      lines.forEach((line, i) => {
        const seen = new Set();
        for (const m of line.matchAll(/\b(?:(ParentodoUITests|ParentodoTests)\/)?([A-Z][A-Za-z0-9_]*Tests)\/(test[A-Za-z0-9_]*)\b/g)) {
          const target = m[1] || (/UITests$/.test(m[2]) ? "ParentodoUITests" : "ParentodoTests");
          const { types, methods } = tests[target];
          seen.add(m[2]);
          if (!types.has(m[2])) add(i, "the test selector " + m[0] + " names the type " + m[2] + ", which no " + target + " file defines", "point it at a test that exists, for example ParentodoUITests/UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle, and check it with scripts/build/xcodebuild-test.sh check -only-testing:" + target + "/" + m[2]);
          else if (!methods.has(m[3])) add(i, "the test selector " + m[0] + " names the method " + m[3] + ", which " + m[2] + " does not define", "use a func that exists in " + m[2]);
        }
        for (const m of line.matchAll(/\b([A-Z][A-Za-z0-9_]*Tests)(\+[A-Za-z0-9_]+)?\.swift\b/g)) {
          seen.add(m[1]);
          if (!swift.has(m[0])) add(i, "the file " + m[0] + " does not exist under parentodo-ios", "name a file that exists (find parentodo-ios -name '*.swift')");
        }
        for (const m of line.matchAll(/(?<![\/\w+.-])([A-Z][A-Za-z0-9_]*Tests)\b(?![\/.+])/g)) {
          if (seen.has(m[1]) || TARGETS[m[1]] || allTypes.has(m[1])) continue;
          add(i, "the test type " + m[1] + " does not exist in ParentodoTests or ParentodoUITests", "name a test type that exists, or say plainly that no test covers this");
        }
        for (const m of line.matchAll(/\b([A-Za-z0-9_+]+\.swift):\d+/g)) {
          if (!swift.has(m[1])) add(i, "the line reference " + m[0] + " points into a Swift file that does not exist", "name a file that exists, or drop the line number");
        }
        for (const m of line.matchAll(/(?:^|[\s`"'(=])((?:\.\/)?(?:scripts|\.agents|parentodo-ios|functions|docs|parentodo-web|\.claude)\/[A-Za-z0-9_.\/+-]+)/g)) {
          let ref = m[1].replace(/[.,:;)]+$/, "");
          if (/[<>*{}$]/.test(ref) || /(^|\/)(node_modules|\.build)(\/|$)/.test(ref) || !PATH_ROOTS.some((p) => ref.startsWith(p))) continue;
          const bare = ref.replace(/^\.\//, "");
          const candidates = [path.join(root, bare), path.join(skillDir, bare)];
          if (!candidates.some((c) => fs.existsSync(c))) add(i, "the path " + ref + " does not exist from the repo root or from the skill folder", "fix the path, or remove the step that uses it");
        }
        for (const m of line.matchAll(/\biPhone (\d+(?: Pro Max| Pro| Plus| mini|e)?|Duo)\b/g)) {
          if (!UI_SIMULATORS.has("iPhone " + m[1])) add(i, "the simulator iPhone " + m[1] + " is not a UI test device; UI tests run only on iPhone 12 or iPhone Duo simulators", "say iPhone 12 (scripts/build/ui-test-simulator.js select picks it)");
        }
        for (const m of line.matchAll(/\b[0-9A-F]{8}-[0-9A-F-]{10,}\b/g)) {
          if (!UDID.test(m[0])) add(i, "the UDID " + m[0] + " is malformed", "get the UDID from 'node scripts/build/ui-test-simulator.js select' at run time instead of writing one down");
        }
      });
    }
  }
  return out;
}

module.exports = { check };

if (require.main === module) {
  const at = process.argv.indexOf("--root");
  const root = at === -1 ? path.join(__dirname, "..", "..") : path.resolve(process.argv[at + 1]);
  const violations = check(root);
  for (const v of violations) console.error(v);
  process.exit(violations.length ? 1 : 0);
}
