"use strict";
// The flaky quarantine: four tab-separated fields per line, an expired entry runs normally, and a malformed line refuses
// the run. The module is read-only; only an owner edit changes the registry.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const quarantine = require("./flaky-quarantine");

const entry = (id, owner = "human:jpark", expiry = "2026-12-31", reason = "flaky on CI") => [id, owner, expiry, reason].join("\t");
const exists = (ids) => (id) => ids.includes(id);

test("parse skips comments and blank lines and reads the four fields", () => {
  assert.deepEqual(quarantine.parse("# a comment\n\n" + entry("scripts/a.test.js") + "\n", { exists: exists(["scripts/a.test.js"]) }), [
    { id: "scripts/a.test.js", owner: "human:jpark", expiry: "2026-12-31", reason: "flaky on CI" },
  ]);
});

test("parse refuses each malformed line with a finding", () => {
  const cases = {
    "three fields": ["scripts/a.test.js\thuman:jpark\t2026-12-31", /four non-empty/],
    "an empty reason": ["scripts/a.test.js\thuman:jpark\t2026-12-31\t", /four non-empty/],
    "a bad date": [entry("scripts/a.test.js", "human:jpark", "2026-02-30"), /YYYY-MM-DD/],
    "a bad owner": [entry("scripts/a.test.js", "jpark"), /owner/],
    "a duplicate id": [entry("scripts/a.test.js") + "\n" + entry("scripts/a.test.js", "human:other"), /twice/],
    "a path that is not a test": [entry("scripts/a.js"), /test\.js/],
    "a path out of the tree": [entry("scripts/../outside.test.js"), /normalized path inside the tree/],
    "a comma in the path": [entry("scripts/a,b.test.js"), /comma/],
    "a test not in the tree": [entry("scripts/b.test.js"), /tree under check/],
  };
  for (const [name, [text, pattern]] of Object.entries(cases)) {
    assert.throws(() => quarantine.parse(text, { exists: exists(["scripts/a.test.js"]) }), (error) => {
      assert.match(error.message, /^FLAKY-QUARANTINE: .+ at scripts\/verify\/flaky-quarantine\.txt:\d+\. Fix: /, name);
      assert.match(error.message, pattern, name);
      return true;
    }, name);
  }
});

test("an entry is active through its expiry date and expired the day after", () => {
  const entries = [
    { id: "scripts/b.test.js", owner: "human:a", expiry: "2026-12-03", reason: "x" },
    { id: "scripts/a.test.js", owner: "human:a", expiry: "2026-12-04", reason: "x" },
    { id: "scripts/c.test.js", owner: "human:a", expiry: "2026-12-02", reason: "x" },
  ];
  assert.deepEqual(quarantine.activeIds(entries, "2026-12-03"), ["scripts/a.test.js", "scripts/b.test.js"]);
  assert.deepEqual(quarantine.expired(entries, "2026-12-03").map((e) => e.id), ["scripts/c.test.js"]);
  assert.deepEqual(quarantine.activeIds(entries, "2026-12-05"), []);
  assert.equal(quarantine.todayUtc(new Date("2026-12-03T23:30:00-08:00")), "2026-12-04", "UTC, not local");
  const saved = process.env.PARENTODO_QUARANTINE_TODAY;
  process.env.PARENTODO_QUARANTINE_TODAY = "2026-12-10";
  try {
    assert.equal(quarantine.todayUtc(), "2026-12-10", "the documented test override");
  } finally {
    if (saved === undefined) delete process.env.PARENTODO_QUARANTINE_TODAY; else process.env.PARENTODO_QUARANTINE_TODAY = saved;
  }
});

test("the CLI prints active entries and the digest key, and refuses malformed input without writing the file", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "flaky-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts/verify/lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "flaky-quarantine.js"), path.join(root, "scripts/verify/lib/flaky-quarantine.js"));
  fs.writeFileSync(path.join(root, "scripts/a.test.js"), "// test\n");
  const registry = path.join(root, "scripts/verify/flaky-quarantine.txt");
  fs.writeFileSync(registry, entry("scripts/a.test.js", "agent:claude:abcdef123456", "2026-12-31", "flaky") + "\n");
  const cli = (...args) => spawnSync(process.execPath, [path.join(root, "scripts/verify/lib/flaky-quarantine.js"), ...args], { encoding: "utf8" });
  const active = cli("active", root, "2026-12-03");
  assert.equal(active.status, 0, active.stderr);
  assert.equal(active.stdout, "scripts/a.test.js\t2026-12-31\tagent:claude:abcdef123456\tflaky\n");
  assert.equal(cli("key", root, "2026-12-03").stdout, "scripts/a.test.js\t2026-12-31\n");
  assert.equal(cli("entries", root).stdout, "scripts/a.test.js\tagent:claude:abcdef123456\t2026-12-31\tflaky\n");
  const before = fs.readFileSync(registry, "utf8");
  fs.writeFileSync(registry, "scripts/a.test.js\thuman:x\t2026-12-31\n");
  const bad = cli("active", root, "2026-12-03");
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /^FLAKY-QUARANTINE: .+ at scripts\/verify\/flaky-quarantine\.txt:1\. Fix: /);
  assert.equal(fs.readFileSync(registry, "utf8"), "scripts/a.test.js\thuman:x\t2026-12-31\n");
  assert.notEqual(before, fs.readFileSync(registry, "utf8"));
  assert.deepEqual(Object.keys(quarantine).sort(), ["REGISTRY", "active", "activeIds", "existsIn", "expired", "parse", "todayUtc"], "the module exposes no writer");
});
