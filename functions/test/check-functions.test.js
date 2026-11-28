"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const path = require("path");
const checks = require("../tools/check-functions");

const FIXTURES = path.join(__dirname, "fixtures", "static-checks");
const fixture = (name) => fs.readFileSync(path.join(FIXTURES, name), "utf8");
const ids = (violations) => violations.map((v) => v.split(":").slice(0, 2).join(":") + " " + v.match(/ at ([^ ]+)\. Fix:/)[1]);

test("today's functions tree passes every rule", () => {
  assert.deepEqual(checks.check(), []);
});

test("c36ab9e7: maintenance.js passes dataWithId to map without requiring it (fixed in dfa3fc65)", () => {
  assert.deepEqual(ids(checks.undefinedNames("src/maintenance.js", fixture("maintenance.c36ab9e7.js.txt"))), ["FUNCTIONS:UNDEFINED_NAME src/maintenance.js:20"]);
});

test("48dfa915: the moved notification triggers call logger without requiring it (fixed in fdce5a0e)", () => {
  const found = checks.undefinedNames("src/index-notifications.js", fixture("index-notifications.48dfa915.js.txt"));
  assert.equal(found.length, 1);
  assert.match(found[0], /^FUNCTIONS:UNDEFINED_NAME: logger is used but never declared or required at src\/index-notifications\.js:\d+\. Fix: require logger /);
});

test("declarations in patterns, parameters, catch and methods are not undefined names", () => {
  const source = [
    "const { a, b: [c] } = require(\"./x\");",
    "const d = 1, e = () => d;",
    "function f(g, { h } = {}) { try { return g(h); } catch (err) { return err.message; } }",
    "const o = { m(p) { return p; }, k: a };",
    "items.map((q) => q + c + e());",
    "list.forEach(r => r);",
  ].join("\n");
  assert.deepEqual(checks.undefinedNames("x.js", source).map((v) => v.split(" is used")[0]), ["FUNCTIONS:UNDEFINED_NAME: items", "FUNCTIONS:UNDEFINED_NAME: list"]);
});

test("a call inside an if, for, while or switch condition is still a use, not a declaration", () => {
  const source = "if (notRequired(x)) {}\nwhile (alsoMissing()) {}\nconst x = 1;\n";
  assert.deepEqual(checks.undefinedNames("y.js", source).map((v) => v.split(" is used")[0]), ["FUNCTIONS:UNDEFINED_NAME: notRequired", "FUNCTIONS:UNDEFINED_NAME: alsoMissing"]);
});

test("class fields, private fields and labels are not undefined names", () => {
  const names = (s) => checks.undefinedNames("z.js", s).map((v) => v.split(" is used")[0].replace("FUNCTIONS:UNDEFINED_NAME: ", ""));
  assert.deepEqual(names("class A { count = 0; static max = 3; #priv = 1; flag; get() { return this.count + this.#priv; } }"), []);
  assert.deepEqual(names("outer: for (const a of [1]) { for (const b of [2]) { if (b) continue outer; break outer; } }"), []);
  assert.deepEqual(names("class A { f() { return missing = 1; } }"), ["missing"]);
  assert.deepEqual(names("class A { x = notRequired; }"), ["notRequired"]);
  assert.deepEqual(names("class A { x = a1 + notRequired; }").sort(), ["a1", "notRequired"]);
  assert.deepEqual(names("class A { static s = 1; m() {} t = 2; }"), []);
});

test("a property named class does not open a class body", () => {
  const names = (s) => checks.undefinedNames("z.js", s).map((v) => v.split(" is used")[0].replace("FUNCTIONS:UNDEFINED_NAME: ", ""));
  assert.deepEqual(names("const el = {}; if (el.class) { const z = 1; z; missing; }"), ["missing"]);
  assert.deepEqual(names("const el = {}; if (el?.class) { const z = 1; z; missing; }"), ["missing"]);
  assert.deepEqual(names("const o = { class: 1 }; if (o) { missing; }"), ["missing"]);
});

test("3cbfcd66: custom selection hand-parses civil dates instead of calling civilNoon", () => {
  assert.deepEqual(ids(checks.civilNoonLiterals("functions/src/lifecycle-selection.js", fixture("lifecycle-selection.3cbfcd66.js.txt"))), ["FUNCTIONS:CIVIL_NOON_LITERAL functions/src/lifecycle-selection.js:8"]);
  assert.deepEqual(checks.civilNoonLiterals("functions/src/lifecycle-dates.js", "new Date(`${v}T12:00:00.000Z`)"), []);
});

test("a1cbe192: a lifecycle operation write adds camelCase updatedAt", () => {
  assert.deepEqual(ids(checks.camelCaseWriteKeys("functions/src/subscriptions.js", fixture("subscriptions.a1cbe192.js.txt"))).map((v) => v.replace(/:\d+$/, "")), ["FUNCTIONS:CAMEL_CASE_WRITE_KEY functions/src/subscriptions.js"]);
});

test("a planner's fields: objects are writes, only in *-plan.js files", () => {
  const source = "function plan() {\n  return [{ op: \"update\", fields: { state: 1, updatedAt: 2, nested: { fooBar: 3 } } }];\n}\n";
  assert.deepEqual(ids(checks.camelCaseWriteKeys("functions/src/x-plan.js", source)), ["FUNCTIONS:CAMEL_CASE_WRITE_KEY functions/src/x-plan.js:2"]);
  assert.deepEqual(ids(checks.camelCaseWriteKeys("functions/src/x.js", source)), []);
});

test("a planner's fields: must be an object literal, or its keys go unchecked", () => {
  const rule = (s) => ids(checks.camelCaseWriteKeys("functions/src/x-plan.js", s)).filter((v) => v.startsWith("FUNCTIONS:PLAN_FIELDS_NOT_LITERAL"));
  assert.deepEqual(rule("const f = { updatedAt: 1 };\nreturn [{ op: \"update\", fields: f }];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:2"]);
  assert.deepEqual(rule("return [{ op: \"update\", fields: build() }];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:1"]);
  assert.deepEqual(rule("const fields = { updatedAt: 1 };\nreturn [{ op: \"update\", fields }];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:2"]);
  assert.deepEqual(rule("const i = { op: \"update\" };\ni.fields = f;\nreturn [i];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:2"]);
  assert.deepEqual(rule("const i = { op: \"update\" };\ni.fields = { fooBar: 1 };\nreturn [i];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:2"]);
  assert.deepEqual(rule("const i = { op: \"update\" };\ni[\"fields\"] = f;\nreturn [i];\n"), ["FUNCTIONS:PLAN_FIELDS_NOT_LITERAL functions/src/x-plan.js:2"]);
  assert.deepEqual(rule("const fields = {};\nif (x.fields === 1 || x[\"fields\"] == 2) y(x.fields);\nreturn [{ fields: { a_b: 1 } }];\n"), []);
  assert.deepEqual(ids(checks.camelCaseWriteKeys("functions/src/x.js", "return [{ fields: f }];\n")), []);
});

test("camelCase keys count only on Firestore writers, top-level keys only", () => {
  const source = "cache.set(k, { fooBar: 1 });\ntransaction.update(ref, { okKey: 1, nested: { innerKey: 2 } });\ndb.doc(p).set({ snake_case: 1 }, { merge: true });\n";
  assert.deepEqual(ids(checks.camelCaseWriteKeys("a.js", source)), ["FUNCTIONS:CAMEL_CASE_WRITE_KEY a.js:2"]);
});

test("the camelCase baseline fails on a new key and on a removed one", () => {
  const v = (n) => "FUNCTIONS:CAMEL_CASE_WRITE_KEY: Firestore field updatedAt is camelCase at functions/src/a.js:" + n + ". Fix: x.";
  const baseline = { "functions/src/a.js": { count: 1, reason: "D-12" } };
  const rule = "FUNCTIONS:CAMEL_CASE_WRITE_KEY";
  assert.deepEqual(checks.applyBaseline([v(1)], baseline, rule, "b.json"), []);
  assert.equal(checks.applyBaseline([v(1), v(2)], baseline, rule, "b.json").length, 2);
  assert.match(checks.applyBaseline([], baseline, rule, "b.json")[0], /_BASELINE_STALE: .*Fix: set its count to 0/);
});

test("f50b295a: shift-past-window.test.js existed but the hand list in npm test skipped it", () => {
  const files = fixture("test-files.f50b295a.txt").trim().split("\n");
  const found = checks.testWiring({
    testScript: JSON.parse(fixture("package.f50b295a.json")).scripts.test,
    unitFiles: files.filter((f) => !f.endsWith(".integration.test.js")),
    integrationFiles: files.filter((f) => f.endsWith(".integration.test.js")),
    suiteSource: fixture("run-functions-emulator-suite.f50b295a.sh.txt"),
  });
  assert.deepEqual(found, ["FUNCTIONS:TEST_NOT_RUN: functions/test/shift-past-window.test.js is not run by npm test at functions/package.json:1. Fix: set scripts.test to \"node tools/unit-tests.js\", which runs every test/*.test.js."]);
});

test("an emulator suite missing from the default suite list fails", () => {
  const found = checks.testWiring({ testScript: "node tools/unit-tests.js", unitFiles: ["a.test.js"], integrationFiles: ["new.integration.test.js"], suiteSource: "TESTS=()\nTESTS=(test/old.integration.test.js)\n" });
  assert.match(found[0], /^FUNCTIONS:TEST_NOT_RUN: functions\/test\/new\.integration\.test\.js is not in the default suite list/);
});

// No functions commit has read the clock in a planner body or used a local-time getter;
// these two rules guard the class of the Swift mistake fixed in 906e7909.
test("a clock read in a planner body fails; the now = new Date() default parameter passes", () => {
  const source = "function plan(todos, now = new Date()) { return now; }\nfunction bad() { const now = new Date();\n return Date.now(); }\nfunction plan2({ a, now = new Date() } = {}) {}\n";
  assert.deepEqual(ids(checks.clockReads("src/p.js", source)), ["FUNCTIONS:CLOCK_IN_PLANNER src/p.js:2", "FUNCTIONS:CLOCK_IN_PLANNER src/p.js:3"]);
});

test("local-time getters and new Date(y, m, d) fail; UTC forms pass", () => {
  const source = "d.getDate();\nd.getUTCDate();\nnew Date(2026, 0, 1);\nnew Date(Date.UTC(2026, 0, 1));\nd.setHours(0);\n";
  assert.deepEqual(ids(checks.localTimeCalls("src/x.js", source)), ["FUNCTIONS:LOCAL_TIME_GETTER src/x.js:1", "FUNCTIONS:LOCAL_TIME_GETTER src/x.js:3", "FUNCTIONS:LOCAL_TIME_GETTER src/x.js:5"]);
});

test("the pure planner set comes from requires: SDK users are not pure", () => {
  const pure = checks.pureFiles(path.join(__dirname, "..", "src"));
  assert.ok(pure.includes("lifecycle-shift.js"));
  assert.ok(!pure.includes("firestore-adapter.js"));
  assert.ok(!pure.includes("todo-lifecycle.js"));
});

test("a syntax error names the file", () => {
  assert.match(checks.syntaxErrors("functions/src/x.js", "function (")[0], /^FUNCTIONS:SYNTAX: .* at functions\/src\/x\.js:\d+\. Fix: /);
});
