const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check, commandsOf } = require("./check-raw-xcodebuild");

const repo = path.join(__dirname, "..", "..");
const fixtures = path.join(__dirname, "fixtures", "agentguard");

function tree(files, baseline) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "raw-xcodebuild-"));
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), text);
  }
  if (baseline) {
    fs.mkdirSync(path.join(root, "scripts", "verify"), { recursive: true });
    fs.writeFileSync(path.join(root, "scripts", "verify", "raw-xcodebuild-baseline.json"), JSON.stringify({ files: baseline }));
  }
  return root;
}

test("fails on the raw xcodebuild drive in verify-onboarding SKILL.md (added in c15ebb1c, still there at 531a63e8)", () => {
  const rel = ".agents/skills/verify-onboarding/SKILL.md";
  const root = tree({ [rel]: fs.readFileSync(path.join(fixtures, "verify-onboarding-SKILL-531a63e8.md.fixture"), "utf8") });
  const violations = check(root, [rel]);
  assert.equal(violations.length, 1);
  assert.match(violations[0], /^RAW-XCODEBUILD: \.agents\/skills\/verify-onboarding\/SKILL\.md runs raw xcodebuild 1 time\(s\), baseline 0 at \.agents\/skills\/verify-onboarding\/SKILL\.md:77\. Fix: call scripts\/build\/xcodebuild-test\.sh/);
});

test("ignores the word in patterns, loops, comments and wrappers", () => {
  const sh = [
    "ps -axo command= | awk '$0 ~ /(^|[[:space:]\\/])xcodebuild([[:space:]]|$)/ { print }'",
    "for tool in xcodebuild xcodegen firebase; do command -v \"$tool\"; done",
    "# xcodebuild test used to run here",
    "~/.local/bin/buildslot scripts/build/xcodebuild-test.sh test -only-testing:ParentodoTests/A",
    "pgrep -fl xcodebuild",
  ].join("\n");
  assert.deepEqual(commandsOf("scripts/x.sh", sh), []);
  assert.deepEqual(commandsOf("scripts/x.js", "const re = /xcodebuild timed out/i;\nif (!commandExists(\"xcodebuild\")) {}\n"), []);
  assert.deepEqual(commandsOf("scripts/x.js", "spawnSync(\"xcodebuild\", args)\n"), [1]);
  assert.deepEqual(commandsOf("scripts/x.sh", "run_gate app_build xcodebuild build -scheme Parentodo\n"), [1]);
  assert.deepEqual(commandsOf("scripts/x.sh", "(cd ios && xcodebuild test \\\n  -scheme Parentodo)\n"), [1]);
});

test("the baseline is a ratchet: a new call fails and a removed call asks to lower the count", () => {
  const rel = "scripts/dev/x.sh";
  const grown = tree({ [rel]: "xcodebuild build\nxcodebuild test\n" }, { [rel]: { count: 1, reason: "r" } });
  assert.match(check(grown, [rel])[0], /runs raw xcodebuild 2 time\(s\), baseline 1 at scripts\/dev\/x\.sh:1/);
  const shrunk = tree({ [rel]: "echo done\n" }, { [rel]: { count: 1, reason: "r" } });
  assert.match(check(shrunk, [rel])[0], /Fix: lower files\["scripts\/dev\/x\.sh"\]\.count to 0 \(or delete the entry\)/);
});

test("scripts/build wrappers, vendor skills and docs are out of scope", () => {
  const root = tree({
    "scripts/build/xcodebuild-test.sh": "xcodebuild test\n",
    ".agents/skills/axiom-build/SKILL.md": "```\nxcodebuild build\n```\n",
    "docs/report.md": "```\nxcodebuild test\n```\n",
  });
  assert.deepEqual(check(root, ["scripts/build/xcodebuild-test.sh", ".agents/skills/axiom-build/SKILL.md", "docs/report.md"]), []);
});

test("passes on today's tree", () => {
  assert.deepEqual(check(repo), []);
});
