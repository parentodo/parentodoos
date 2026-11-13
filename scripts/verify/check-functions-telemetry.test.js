const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const checker = path.resolve(__dirname, "check-functions-telemetry.js");

function fixture({ index, module: moduleSource, telemetry } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "functions-telemetry-"));
  fs.mkdirSync(path.join(root, "functions", "src"), { recursive: true });
  fs.writeFileSync(
    path.join(root, "functions", "index.js"),
    index ?? '"use strict";\n\nrequire("./src/telemetry");\n\nconst demo = require("./src/index-demo");\n\nexports.demo = demo.demo;\n',
  );
  fs.writeFileSync(
    path.join(root, "functions", "src", "index-demo.js"),
    moduleSource ?? 'const { onCall } = require("firebase-functions/v2/https");\nconst demo = onCall(async () => ({}));\n\nmodule.exports = {\n  demo,\n};\n',
  );
  fs.writeFileSync(
    path.join(root, "functions", "src", "telemetry.js"),
    telemetry ?? [
      "function installLogCorrelation(id) { return id; }",
      "function installStdoutCorrelation(id) { return id; }",
      "function start() {",
      "  const id = 'probe';",
      "  installLogCorrelation(id);",
      "  installStdoutCorrelation(id);",
      "}",
      "module.exports = { start };",
    ].join("\n"),
  );
  return root;
}

function run(root) {
  return spawnSync(process.execPath, [checker, "--root", root], { encoding: "utf8" });
}

test("a fully wired functions package passes", () => {
  const result = run(fixture());
  assert.equal(result.status, 0, result.stderr || result.stdout);
  assert.match(result.stdout, /1 exported function\(s\)/);
});

test("telemetry required after another module is refused", () => {
  const result = run(fixture({
    index: 'require("./src/index-demo");\nrequire("./src/telemetry");\nconst demo = require("./src/index-demo");\nexports.demo = demo.demo;\n',
  }));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /telemetry must be required before any other module/);
});

test("a correlation hook that is never installed is refused", () => {
  const result = run(fixture({
    telemetry: [
      "function installLogCorrelation(id) { return id; }",
      "function installStdoutCorrelation(id) { return id; }",
      "function start() { const id = 'probe'; installLogCorrelation(id); }",
      "module.exports = { start };",
    ].join("\n"),
  }));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /installStdoutCorrelation is never called/);
});

test("a function module that index.js never requires is refused", () => {
  const result = run(fixture({
    index: 'require("./src/telemetry");\nexports.demo = demo.demo;\n',
  }));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /declares functions but is never required/);
});

test("a function exported by the module but not re-exported is refused", () => {
  const result = run(fixture({
    index: 'require("./src/telemetry");\nconst demo = require("./src/index-demo");\nexports.other = demo.demo;\n',
  }));
  assert.equal(result.status, 1);
  assert.match(result.stderr, /never re-exports it/);
});
