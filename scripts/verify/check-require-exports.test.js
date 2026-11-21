"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const { check, applyBaseline } = require("./check-require-exports");

const SCRIPT = path.join(__dirname, "check-require-exports.js");
const FIXTURES = path.join(__dirname, "fixtures", "require-exports");
const REPO = path.resolve(__dirname, "../..");

function tree(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "require-exports-"));
  for (const [rel, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), content);
  }
  return root;
}

const fixture = (name) => fs.readFileSync(path.join(FIXTURES, name), "utf8");

test("4526b3b4: the verifier destructures transitionTodoStatus after todo-lifecycle.js stopped exporting it", () => {
  const root = tree({
    "scripts/verify/verify-lifecycle-client-payloads.js": fixture("verify-lifecycle-client-payloads.4526b3b4.js.txt"),
    "functions/src/todo-lifecycle.js": fixture("todo-lifecycle.4526b3b4.js.txt"),
  });
  assert.deepEqual(check(root).filter((v) => v.includes(" at scripts/verify/")), [
    "REQUIRE:MISSING_EXPORT: transitionTodoStatus is taken from functions/src/todo-lifecycle.js, which does not export it, at scripts/verify/verify-lifecycle-client-payloads.js:22. Fix: remove transitionTodoStatus from the require, or add it to module.exports in functions/src/todo-lifecycle.js.",
  ]);
});

test("ab0e2bdd: a script moved into scripts/tools still requires modules f807158b deleted", () => {
  const root = tree({ "scripts/tools/extract-data-model-implementation-records.js": fixture("extract-data-model-implementation-records.ab0e2bdd.js.txt") });
  const found = check(root);
  assert.equal(found.length, 2);
  assert.match(found[0], /^REQUIRE:MISSING_MODULE: require\("\.\/parse-data-model-decisions"\) points at no file at scripts\/tools\/extract-data-model-implementation-records\.js:\d+\. Fix: /);
  assert.match(found[1], /discover-data-model-code-files/);
});

test("a namespace require reports a property the module does not export", () => {
  const root = tree({
    "functions/index.js": 'const todos = require("./src/todos");\nexports.a = todos.archiveTodo;\nexports.b = todos.gone;\ntodos.patched = 1;\n',
    "functions/src/todos.js": "module.exports = { archiveTodo };\nfunction archiveTodo() {}\n",
  });
  assert.deepEqual(check(root).map((v) => v.split(" at ")[0]), ["REQUIRE:MISSING_EXPORT: gone is taken from functions/src/todos.js, which does not export it,"]);
});

test("exports read through a spread require, a spread local object and module.exports.name", () => {
  const root = tree({
    "functions/index.js": 'const { a, b, c, d, renamed: e } = require("./src/all");\n',
    "functions/src/all.js": 'const extra = {};\nextra.c = 1;\nmodule.exports = { ...require("./part"), ...extra, b };\nmodule.exports.renamed = 2;\n',
    "functions/src/part.js": "module.exports = { a: 1, d() {} };\n",
  });
  assert.deepEqual(check(root), []);
});

test("an export shape the check cannot read fails instead of passing silently", () => {
  const root = tree({
    "functions/index.js": 'const { a } = require("./src/dynamic");\n',
    "functions/src/dynamic.js": "module.exports = build();\n",
  });
  assert.match(check(root)[0], /^REQUIRE:UNREADABLE_EXPORTS: functions\/src\/dynamic\.js .* at functions\/index\.js:1\. Fix: /);
});

test("a require into node_modules is not checked", () => {
  const root = tree({ "scripts/verify/x.js": 'const admin = require("../../functions/node_modules/firebase-admin");\nadmin.firestore();\n' });
  assert.deepEqual(check(root), []);
});

test("the baseline fails when a file gets worse and when it improves", () => {
  const v = "REQUIRE:MISSING_MODULE: require(\"./gone\") points at no file at scripts/tools/a.js:3. Fix: correct the path, or remove the require.";
  assert.deepEqual(applyBaseline([v], { "scripts/tools/a.js": { count: 1, reason: "r" } }), []);
  assert.deepEqual(applyBaseline([v, v.replace(":3.", ":4.")], { "scripts/tools/a.js": { count: 1, reason: "r" } }).length, 2);
  assert.match(applyBaseline([], { "scripts/tools/a.js": { count: 1, reason: "r" } })[0], /^REQUIRE:BASELINE_STALE: .*Fix: set its count to 0 by deleting the entry/);
});

test("today's tree passes with the committed baseline", () => {
  assert.equal(execFileSync(process.execPath, [SCRIPT, "--all"], { cwd: REPO, encoding: "utf8" }), "");
});
