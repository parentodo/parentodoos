"use strict";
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

function ready() {
  return [
    "Recommendation: MERGE-READY",
    "Card-Id: 0123456789abcdef",
    `Base D: ${D}`,
    `Head H: ${H}`,
    `Merge tree T2: ${T2}`,
    "Stale: no",
    "Hold: none",
  ];
}

function withField(lines, prefix, line) {
  return [...lines.filter((l) => !l.startsWith(prefix)), line];
}

function blocked(...reasons) {
  return ["Recommendation: BLOCKED", "Hold: none", "Stale: no", ...reasons.map((r) => `Reason: ${r}`)];
}

function guardExit(lines, code) {
  const card = JSON.stringify(lines.join("\n") + "\n");
  return `"use strict";\nprocess.stdout.write(${card});\nprocess.exit(${code});\n`;
}

function lane(t, source, { missingGuard = false, fakeGh = false } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "preflight-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.copyFileSync(PREFLIGHT, path.join(dir, "preflight.sh"));
  if (!missingGuard) fs.writeFileSync(path.join(dir, "merge-guard.js"), source);
  const cwd = path.join(dir, "cwd");
  fs.mkdirSync(cwd);

  const env = { ...process.env };
  let ghRan = null;
  if (fakeGh) {
    const bin = path.join(dir, "bin");
    ghRan = path.join(dir, "gh-ran");
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, "gh"), `#!/bin/sh\n: > '${ghRan}'\nexit 0\n`, { mode: 0o755 });
    env.PATH = `${bin}:${env.PATH}`;
  }

  const run = (args) => spawnSync("bash", [path.join(dir, "preflight.sh"), ...args], { encoding: "utf8", env, cwd });
  return { run, dir, env, ghRan };
}

function armGh({ env, ghRan }) {
  const armed = spawnSync("gh", [], { encoding: "utf8", env });
  assert.equal(armed.status, 0, "the fake gh is not on PATH");
  assert.equal(fs.existsSync(ghRan), true, "the fake gh did not run");
  fs.rmSync(ghRan);
}

function snapshot(dir) {
  const entries = {};
  for (const name of fs.readdirSync(dir, { recursive: true })) {
    const stat = fs.statSync(path.join(dir, name));
    entries[name] = `${stat.size}:${stat.mtimeMs}`;
  }
  return JSON.stringify(entries);
}

test("a clean card is MERGE-READY and passes the exact guard arguments", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /^Recommendation: MERGE-READY$/m);
  assert.match(r.stdout, /^preflight: MERGE-READY$/m);
  assert.match(r.stdout, /^Args: --pr 146 --as enjay99$/m);
});

test("a MERGE-READY card whose base moved is BLOCKED", (t) => {
  const { run } = lane(t, guard(withField(ready(), "Stale:", `Stale: base moved to ${H}`)));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stdout, /^preflight: BLOCKED$/m);
  assert.match(r.stdout, /^Reason: stale: base moved to /m);
});

test("a MERGE-READY card without Hold is not trusted", (t) => {
  const { run } = lane(t, guard(ready().filter((line) => !line.startsWith("Hold:"))));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
  assert.match(r.stdout, /Hold/);
});

test("a MERGE-READY card with a malformed sha or card id is not trusted", (t) => {
  for (const [prefix, line] of [
    ["Base D:", "Base D: garbage"],
    ["Head H:", "Head H: garbage"],
    ["Merge tree T2:", "Merge tree T2: garbage"],
    ["Card-Id:", "Card-Id: x"],
  ]) {
    const { run } = lane(t, guard(withField(ready(), prefix, line)));
    const r = run(["146", "--as", "enjay99"]);
    assert.equal(r.status, 3, `${line}: ${r.stdout}`);
    assert.match(r.stdout, /^preflight: UNKNOWN$/m, line);
  }
});

test("a duplicate card field is not trusted", (t) => {
  const { run } = lane(t, guard([...ready(), "Hold: none"]));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
  assert.match(r.stdout, /duplicate/i);
});

test("a CRLF card with trailing whitespace still reads as MERGE-READY", (t) => {
  for (const lines of [ready().map((l) => l + " "), ready().map((l) => l + "\r")]) {
    const { run } = lane(t, guard(lines));
    const r = run(["146", "--as", "enjay99"]);
    assert.equal(r.status, 0, r.stdout);
    assert.match(r.stdout, /^preflight: MERGE-READY$/m);
  }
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

test("an owner gate without a reason line still prints a reason", (t) => {
  const { run } = lane(t, guard(["Recommendation: OWNER-GATE", "Stale: no", "Hold: none"]));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^Reason: /m);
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
  assert.match(r.stdout, /^Reason: stopped$/m);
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
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
  assert.match(r.stdout, /exited 7/);
});

test("a verdict followed by a nonzero exit is an error", (t) => {
  const card = JSON.stringify(ready().join("\n") + "\n");
  const { run } = lane(t, `"use strict";\nprocess.stdout.write(${card});\nprocess.exit(4);\n`);
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
});

test("the guard's BLOCKED verdict is shown as BLOCKED with its reasons", (t) => {
  const { run } = lane(t, guardExit(["Autopilot verdict", "Recommendation: BLOCKED", "BLOCKED", "- card expired: base moved"], 3));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: BLOCKED$/m);
  assert.match(r.stdout, /^- card expired: base moved$/m);
  assert.doesNotMatch(r.stdout, /preflight: ERROR/);
});

test("the guard's UNKNOWN verdict is shown as UNKNOWN with its reasons", (t) => {
  const { run } = lane(t, guardExit(["Recommendation: UNKNOWN", "UNKNOWN", "- cannot compute T2: the merge conflicts"], 3));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
  assert.match(r.stdout, /^- cannot compute T2: the merge conflicts$/m);
  assert.doesNotMatch(r.stdout, /preflight: ERROR/);
});

test("the guard's OWNER-GATE verdict is shown as OWNER-GATE with its reasons", (t) => {
  const { run } = lane(t, guardExit(["Recommendation: OWNER-GATE", "OWNER-GATE", "- owner-gate label is set"], 3));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: OWNER-GATE$/m);
  assert.match(r.stdout, /^- owner-gate label is set$/m);
  assert.doesNotMatch(r.stdout, /preflight: ERROR/);
});

test("a card printed only on stderr is not a verdict", (t) => {
  const card = JSON.stringify(ready().join("\n") + "\n");
  const { run } = lane(t, `"use strict";\nprocess.stderr.write(${card});\n`);
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
});

test("a MERGE-READY card without Stale is not trusted", (t) => {
  const { run } = lane(t, guard(ready().filter((line) => !line.startsWith("Stale:"))));
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /^preflight: UNKNOWN$/m);
  assert.match(r.stdout, /Stale/);
});

test("a missing --as is a usage error, not an identity guess", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["146"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /--as/);
});

test("an option-looking login is a usage error", (t) => {
  const { run } = lane(t, guard(ready()));
  for (const args of [["146", "--as", "--pr=999"], ["146", "--as=--help"]]) {
    const r = run(args);
    assert.equal(r.status, 3, `${args.join(" ")}: ${r.stdout}`);
    assert.match(r.stdout, /--as/);
  }
});

test("a non-numeric PR is a usage error", (t) => {
  const { run } = lane(t, guard(ready()));
  const r = run(["abc", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stdout, /PR number/);
});

test("malformed usage is refused", (t) => {
  const { run } = lane(t, guard(ready()));
  for (const args of [["--pr"], ["--as"], ["--wat", "146"], ["-h"]]) {
    const r = run(args);
    assert.equal(r.status, 3, `${args.join(" ")}: ${r.stdout}`);
  }
});

test("the check never calls gh", (t) => {
  const harness = lane(t, guard(ready()), { fakeGh: true });
  armGh(harness);
  const r = harness.run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(fs.existsSync(harness.ghRan), false, "preflight invoked gh");
});

test("the check never calls gh when the guard is missing", (t) => {
  const harness = lane(t, "", { missingGuard: true, fakeGh: true });
  armGh(harness);
  const r = harness.run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 3, r.stderr);
  assert.equal(fs.existsSync(harness.ghRan), false, "preflight invoked gh");
});

test("the check writes no file", (t) => {
  const { run, dir } = lane(t, guard(ready()));
  const before = snapshot(dir);
  const r = run(["146", "--as", "enjay99"]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(snapshot(dir), before);
});
