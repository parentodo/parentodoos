const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const ROOT = path.join(__dirname, "..", "..");
const PROPERTY_TEST = "scripts/verify/swift-source-scan-literals.test.js";
const COPIED = [
  PROPERTY_TEST,
  "scripts/verify/swift-source-scan-literals/main.swift",
  "parentodo-ios/ParentodoTests/SwiftSourceScan.swift",
  "parentodo-ios/Parentodo/Sources/Models/NotificationDescriptor.swift",
];
const APP_FILE = COPIED[3];
const DARWIN_ONLY = process.platform !== "darwin" && "the literal check runs swiftc and xcrun only on darwin";

function tree(t, change) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "swift-source-scan-guard-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const file of COPIED) {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.copyFileSync(path.join(ROOT, file), path.join(root, file));
  }
  fs.mkdirSync(path.join(root, "scripts/verify/fixtures/swift-source-scan-literals"), { recursive: true });
  if (change) fs.appendFileSync(path.join(root, APP_FILE), change);
  return root;
}

function propertyTest(root, env = {}) {
  const childEnv = { ...process.env, ...env };
  delete childEnv.NODE_TEST_CONTEXT;
  const result = spawnSync(process.execPath, ["--test", "--test-reporter=tap", path.join(root, PROPERTY_TEST)], {
    cwd: root,
    env: childEnv,
    encoding: "utf8",
    maxBuffer: 1 << 30,
  });
  if (result.error) throw result.error;
  return { status: result.status, output: result.stdout + result.stderr };
}

test("the literal check passes on a real file it can read", { skip: DARWIN_ONLY }, (t) => {
  const run = propertyTest(tree(t));
  assert.equal(run.status, 0, run.output);
  assert.match(run.output, /^# pass 1$/m, run.output);
  assert.match(run.output, /^# skipped 0$/m, run.output);
});

test("the literal check fails on a real file swiftc cannot parse, naming it", { skip: DARWIN_ONLY }, (t) => {
  const run = propertyTest(tree(t, "\nfunc broken( {\n"));
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /NotificationDescriptor\.swift: swiftc cannot parse/, run.output);
});

test("the literal check fails on a real file the scan refuses, naming it", { skip: DARWIN_ONLY }, (t) => {
  const run = propertyTest(tree(t, "\nlet bareRegex = /notification/\n"));
  assert.notEqual(run.status, 0, run.output);
  assert.match(run.output, /NotificationDescriptor\.swift: the scan refuses/, run.output);
  assert.doesNotMatch(run.output, /NotificationDescriptor\.swift: swiftc cannot parse/, run.output);
});

test("without swiftc the literal check fails on darwin and skips elsewhere with the reason", (t) => {
  const run = propertyTest(tree(t), { PATH: `${path.dirname(process.execPath)}:/bin` });
  if (process.platform === "darwin") {
    assert.notEqual(run.status, 0, run.output);
    assert.match(run.output, /swiftc is not on PATH/, run.output);
    assert.match(run.output, /^# skipped 0$/m, run.output);
  } else {
    assert.equal(run.status, 0, run.output);
    assert.match(run.output, /^# skipped 1$/m, run.output);
    assert.match(run.output, /swiftc is not on PATH/, run.output);
  }
});
