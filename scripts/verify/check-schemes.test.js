const assert = require("node:assert/strict");
const test = require("node:test");

const { inspect } = require("./check-schemes.js");

const yml = (lines) => lines.join("\n");

const bothSchemes = yml([
  "name: Parentodo",
  "targets:",
  "  Parentodo:",
  "    type: application",
  "schemes:",
  "  Parentodo:",
  "    build:",
  "      targets:",
  "        Parentodo: all",
  "    run:",
  "      config: Debug",
  "  ParentodoUITests:",
  "    build:",
  "      targets:",
  "        ParentodoUITests: [test]",
  "    test:",
  "      config: Debug",
  "      environmentVariables:",
  '        PARENTODO_EMULATOR_PORT_OFFSET: "$(PARENTODO_EMULATOR_PORT_OFFSET)"',
]);

test("both schemes with the offset on the UI scheme pass", () => {
  const result = inspect(bothSchemes);
  assert.deepEqual(result.problems, []);
  assert.deepEqual(result.schemes, ["Parentodo", "ParentodoUITests"]);
});

test("a missing UI scheme declaration fails", () => {
  const text = yml([
    "schemes:",
    "  Parentodo:",
    "    run:",
    "      config: Debug",
  ]);
  const result = inspect(text);
  assert.equal(result.problems.length, 1);
  assert.match(result.problems[0], /'ParentodoUITests' is not declared/);
});

test("an environment block on the app scheme fails", () => {
  const text = yml([
    "schemes:",
    "  Parentodo:",
    "    run:",
    "      config: Debug",
    "      environmentVariables:",
    "        PARENTODO_EMULATOR_PORT_OFFSET: 90",
    "  ParentodoUITests:",
    "    test:",
    "      environmentVariables:",
    "        PARENTODO_EMULATOR_PORT_OFFSET: 90",
  ]);
  const result = inspect(text);
  assert.equal(result.problems.length, 1);
  assert.match(result.problems[0], /only the UI scheme carries the emulator port offset/);
});

test("a UI scheme without the offset fails", () => {
  const text = yml([
    "schemes:",
    "  Parentodo:",
    "    run:",
    "      config: Debug",
    "  ParentodoUITests:",
    "    test:",
    "      config: Debug",
  ]);
  const result = inspect(text);
  assert.equal(result.problems.length, 1);
  assert.match(result.problems[0], /does not carry PARENTODO_EMULATOR_PORT_OFFSET/);
});

test("the checked-in project declares both schemes correctly", () => {
  const fs = require("node:fs");
  const path = require("node:path");
  const text = fs.readFileSync(path.join(__dirname, "../..", "parentodo-ios/project.yml"), "utf8");
  const result = inspect(text);
  assert.deepEqual(result.problems, []);
});
