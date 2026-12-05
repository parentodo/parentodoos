"use strict";
// The designer's pre-merge check (scripts/autopilot/preflight.sh): every exit branch of the contract, driven through
// a real bash process with a fixture merge-guard.js beside a copy of the script.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const PREFLIGHT = path.join(__dirname, "preflight.sh");
const D = "a".repeat(40);
const H = "b".repeat(40);
const T2 = "c".repeat(40);

function guard(lines) {
  const card = JSON.stringify(lines.join("\n") + "\n");
  return `"use strict";\nprocess.stdout.write(${card});\nprocess.stdout.write("Args: " + process.argv.slice(2).join(" ") + "\\n");\n`;
}

function ready(extra = []) {
  return [
    "Recommendation: MERGE-READY",
    "Card-Id: 0123456789abcdef",
    `Base D: ${D}`,
    `Head H: ${H}`,
    `Merge tree T2: ${T2}`,
    "Stale: no",
    "Hold: none",
    ...extra,
  ];
}

function blocked(...reasons) {
  return ["Recommendation: BLOCKED", "Hold: none", "Stale: no", ...reasons.map((r) => `Reason: ${r}`)];
}

function lane(t, source, { missingGuard = false, fakeGh = false } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "preflight-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  if (fs.existsSync(PREFLIGHT)) fs.copyFileSync(PREFLIGHT, path.join(dir, "preflight.sh"));
  if (!missingGuard) fs.writeFileSync(path.join(dir, "merge-guard.js"), source);

  const env = { ...process.env };
  let ghRan = null;
  if (fakeGh) {
    const bin = path.join(dir, "bin");
    ghRan = path.join(dir, "gh-ran");
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, "gh"), `#!/bin/sh\n: > '${ghRan}'\nexit 0\n`, { mode: 0o755 });
    env.PATH = `${bin}:${env.PATH}`;
  }

  const run = (args) => spawnSync("bash", [path.join(dir, "preflight.sh"), ...args], { encoding: "utf8", env });
  return { run, ghRan };
}

test("a clean card is MERGE-READY and passes the exact guard arguments", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /^Recommendation: MERGE-READY$/m);
  assert.match(r.stdout, /^preflight: MERGE-READY$/m);
  assert.match(r.stdout, /^Args: --pr 146 --as enjay99$/m);
});

test("a stale base is BLOCKED", (t) => {
  const { run } = lane(t, guard(["Recommendation: BLOCKED", `Stale: base moved to ${H}`, "Reason: card expired"]));
  const r = run(["146", "--as", "maceopark"]);
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stdout, /^preflight: BLOCKED$/m);
  assert.match(r.stdout, /base moved to/);
});

test("an owner gate is refused with a reason", (t) => {
  const { run } = lane(t, guard(["Recommendation: OWNER-GATE", "Stale: no", "Reason: owner-gate label is set"]));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: OWNER-GATE$/m);
  assert.match(r.stdout, /owner-gate label/);
});

test("a trust path is refused with a reason", (t) => {
  const { run } = lane(t, guard(["Recommendation: OWNER-GATE", "Stale: no", "Reason: trust path scripts/verify/x.js"]));
  const r = run(["--pr", "146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: OWNER-GATE$/m);
  assert.match(r.stdout, /trust path scripts\/verify\/x\.js/);
});

test("a missing gate stamp is BLOCKED", (t) => {
  const { run } = lane(t, guard(blocked("missing gate stamp for T2")));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stdout, /missing gate stamp/);
});

test("a missing review receipt is BLOCKED", (t) => {
  const { run } = lane(t, guard(blocked("missing independent review receipt")));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stdout, /missing independent review receipt/);
});

test("a HOLD stops the check before the blocked verdict", (t) => {
  const { run } = lane(t, guard(["Recommendation: BLOCKED", "Hold: HOLD file present", "Reason: stopped"]));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: HOLD$/m);
  assert.match(r.stdout, /HOLD file present/);
});

test("a missing guard reports not built", (t) => {
  const { run } = lane(t, "", { missingGuard: true });
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /not built/);
});

test("a guard crash is an error with its exit code", (t) => {
  const { run } = lane(t, '"use strict";\nprocess.stderr.write("boom\\n");\nprocess.exit(7);\n');
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: ERROR$/m);
  assert.match(r.stdout, /exited 7/);
});

test("a MERGE-READY card without Stale is not trusted", (t) => {
  const { run } = lane(t, guard(ready().filter((line) => !line.startsWith("Stale:"))));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /Stale/);
});

test("a missing --as is a usage error, not an identity guess", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["146"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /--as/);
});

test("a non-numeric PR is a usage error", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["abc", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /PR number/);
});

test("the check never calls gh", (t) => {
  const { run, ghRan } = lane(t, guard(ready()), { fakeGh: true });
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(fs.existsSync(ghRan), false, "preflight invoked gh");
});
