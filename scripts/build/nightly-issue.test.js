// nightly-issue.js: one open issue per red nightly suite. A matching open issue gets a comment, otherwise a new one is opened.
// gh is a fake executable that records its argv and the body file, so no real issue is ever touched.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("./lib/test-env");
const { plan } = require("./nightly-issue");

const SHA = "0123456789abcdef0123456789abcdef01234567";
const REPO = "parentodo/parentodoos";

const SMALL_LOG = [
  `[nightly-harness-sweep] 03:31:00 Testing dev/build (${SHA}) in /Volumes/Build/Worktrees/nightly-harness-sweep`,
  "✔ the job writes a verdict (1.2ms)",
  "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: PASS (exit 0, 552s)",
  "[preflight] ok    simulator guard",
  "[preflight] REFUSE script tests failed: scripts/build/nightly-issue.test.js",
  "✖ the job stops on a gate (12.5ms)",
  "[nightly-harness-sweep] 03:52:40 preflight-doctor.sh --script-tests: FAIL (exit 2, 748s)",
  "ℹ tests 31",
  "✖ failing tests:",
  "✖ the job stops on a gate (12.5ms)",
  "",
].join("\n");

function setup(t, { list = [], failOn = "", listRaw = null, hangOn = "" } = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-issue-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const calls = path.join(root, "calls.jsonl");
  const gh = path.join(root, "gh");
  fs.writeFileSync(gh, [
    `#!${process.execPath}`,
    'const fs = require("node:fs");',
    "const argv = process.argv.slice(2);",
    'const at = argv.indexOf("--body-file");',
    "const body = at >= 0 ? fs.readFileSync(argv[at + 1], \"utf8\") : null;",
    `fs.appendFileSync(${JSON.stringify(calls)}, JSON.stringify({ argv: at >= 0 ? argv.map((a, i) => (i === at + 1 ? "<body-file>" : a)) : argv, body }) + "\\n");`,
    `if (${JSON.stringify(failOn)} && argv.slice(0, 2).join(" ") === ${JSON.stringify(failOn)}) { console.error("HTTP 502: bad gateway"); process.exit(1); }`,
    `if (${JSON.stringify(hangOn)} && argv.slice(0, 2).join(" ") === ${JSON.stringify(hangOn)}) setTimeout(() => {}, 30000);`,
    `else if (argv[0] === "issue" && argv[1] === "list") process.stdout.write(${JSON.stringify(listRaw ?? JSON.stringify(list))});`,
    "",
  ].join("\n"), { mode: 0o755 });
  const log = path.join(root, "harness-sweep.log");
  fs.writeFileSync(log, SMALL_LOG);
  const run = (args, env = {}) => spawnSync(process.execPath, [path.join(__dirname, "nightly-issue.js"), ...args], {
    encoding: "utf8",
    env: sealedEnv({ PARENTODO_GH: gh, ...env }),
  });
  const recorded = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n").map((l) => JSON.parse(l)) : []);
  return { run, recorded, log, root };
}

const LIST = ["issue", "list", "--repo", REPO, "--state", "open", "--label", "nightly-red", "--json", "number,title", "--limit", "100"];

const FACTS = { suite: "harness-sweep", sha: SHA, summary: ["boom"], date: "2026-12-07T03:41:00.000Z" };

test("plan: no open issue for the suite creates one with both labels and a body that names everything", () => {
  const p = plan([{ number: 7, title: "nightly red: replays" }], FACTS);
  assert.equal(p.action, "create");
  assert.equal(p.title, "nightly red: harness-sweep");
  assert.deepEqual(p.labels, ["nightly-red", "needs-triage"]);
  assert.equal(p.body, [
    "Suite: harness-sweep",
    `Commit: ${SHA}`,
    "Date: 2026-12-07T03:41:00.000Z",
    "",
    "Summary:",
    "",
    "```",
    "boom",
    "```",
    "",
    "The full log stays on the gate host as harness-sweep.log in the nightly folder. Fix: read it and fix the suite. The next PASS of scripts/build/nightly-replays-job.sh clears NIGHTLY-RED; this issue stays open until someone closes it.",
    "",
  ].join("\n"));
});

test("plan: a summary with no line says where to read the log", () => {
  const p = plan([], { ...FACTS, summary: [] });
  assert.ok(p.body.includes("```\n(no summary line found; read harness-sweep.log in the nightly folder on the gate host)\n```\n"));
});

test("plan: an open issue with the exact title gets a comment with the same body", () => {
  const input = FACTS;
  const created = plan([], input);
  const p = plan([{ number: 7, title: "nightly red: replays" }, { number: 12, title: "nightly red: harness-sweep" }], input);
  assert.deepEqual(p, { action: "comment", number: 12, body: created.body });
});

test("plan: a title that only starts with the key does not match", () => {
  const p = plan([{ number: 3, title: "nightly red: harness-sweep (old)" }], FACTS);
  assert.equal(p.action, "create");
});

test("plan: a log that holds backticks gets a longer fence", () => {
  const p = plan([], { ...FACTS, suite: "replays", summary: ["```", "x", "```"] });
  assert.match(p.body, /\n````\n```\nx\n```\n````\n/);
});

test("no open issue: lists, creates the label, then opens an issue with the last 80 lines of the log", (t) => {
  const { run, recorded, log } = setup(t);
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  const calls = recorded();
  assert.deepEqual(calls.map((c) => c.argv), [
    LIST,
    ["label", "create", "nightly-red", "--force", "--repo", REPO, "--color", "B60205", "--description", "A nightly suite is red"],
    ["issue", "create", "--repo", REPO, "--title", "nightly red: harness-sweep", "--label", "nightly-red", "--label", "needs-triage", "--body-file", "<body-file>"],
  ]);
  assert.match(calls[2].body, /\nDate: \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z\n/);
  assert.equal(calls[2].body.replace(/^Date: .*$/m, "Date: <date>"), [
    "Suite: harness-sweep",
    `Commit: ${SHA}`,
    "Date: <date>",
    "",
    "Summary:",
    "",
    "```",
    "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: PASS (exit 0, 552s)",
    "[nightly-harness-sweep] 03:52:40 preflight-doctor.sh --script-tests: FAIL (exit 2, 748s)",
    "[preflight] REFUSE script tests failed: scripts/build/nightly-issue.test.js",
    "✖ the job stops on a gate",
    "```",
    "",
    "The full log stays on the gate host as harness-sweep.log in the nightly folder. Fix: read it and fix the suite. The next PASS of scripts/build/nightly-replays-job.sh clears NIGHTLY-RED; this issue stays open until someone closes it.",
    "",
  ].join("\n"));
});

// The fake tokens are built from parts, so no scanner takes this file for a leak.
const FAKE = {
  ghp: "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8",
  gho: "gh" + "o_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8",
  ghs: "gh" + "s_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8",
  ghu: "gh" + "u_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8",
  pat: "github_" + "pat_" + "11ABCDEFG0abcdefghijkl_mnopqrstuvwxyz0123456789ABCDEFGHIJ",
  remote: "x-access-" + "token:" + "s3cr3tvalue",
  google: "AI" + "za" + "SyA-1234567890abcdefghijklmnopqrstu",
  key: "-----BEGIN " + "RSA PRIVATE KEY-----",
  keyBody: Buffer.from("not a key, a fixture of nightly-issue.test.js").toString("base64"),
  keyTail: Buffer.from("the rest of a key cut off by the end of the line").toString("base64"),
  keyCr: Buffer.from("a key body between carriage returns").toString("base64"),
  beforePath: Buffer.from("a secret that a file path follows").toString("hex"),
  beforeExt: Buffer.from("a secret that an extension follows").toString("hex"),
  bearer: "Bearer " + "abc123.def456-ghi789",
  hex: "0123456789abcdef0123456789abcdef0123456789abcdef",
  base64: "QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVoxMjM0NTY3ODkw",
};

test("the body of a public issue holds no token shape, absolute path or host name of the log", (t) => {
  const { run, recorded, root } = setup(t);
  const host = os.hostname();
  const log = path.join(root, "leaky.log");
  fs.writeFileSync(log, [
    `✖ token ${FAKE.ghp} ${FAKE.gho} ${FAKE.ghs} ${FAKE.ghu}`,
    `✖ fine-grained ${FAKE.pat}`,
    `✖ clone https://${FAKE.remote}@github.com/parentodo/parentodoos.git`,
    `✖ key ${FAKE.google}`,
    `✖ ${FAKE.key}`,
    `✖ service account "private_key": "${FAKE.key}\\n${FAKE.keyBody}\\n-----END RSA PRIVATE KEY-----\\n", "client_email": "x"`,
    `✖ cut ${FAKE.key} ${FAKE.keyTail}`,
    `✖ cr ${FAKE.key}\r${FAKE.keyCr}\r-----END RSA PRIVATE KEY----- tail`,
    `✖ header Authorization: ${FAKE.bearer}`,
    `✖ url=${FAKE.beforePath}/x.js`,
    `✖ cache token=${FAKE.beforeExt}.json`,
    `✖ env SECRET=${FAKE.hex} and token ${FAKE.base64}`,
    `✖ ${host} failed in /Users/jpark/parentodoos/scripts/x.js and /Volumes/Build/Work/y.log and /private/var/folders/a/T/z and /tmp/q and /opt/homebrew/bin/node and /home/ci/w`,
    "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: FAIL (exit 1, 5s)",
    "",
  ].join("\n"));
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  const body = recorded().at(-1).body;
  for (const [name, secret] of Object.entries(FAKE)) assert.ok(!body.includes(secret.replace(/^(Bearer |x-access-token:)/, "")), `${name} is in the body`);
  for (const prefix of ["/Users/", "/Volumes/", "/private/", "/tmp/", "/opt/", "/home/", host]) assert.ok(!body.includes(prefix), `${prefix} is in the body`);
  assert.ok(body.includes("run-checks.sh --all: FAIL (exit 1, 5s)"), "the sweep FAIL line is kept");
  assert.ok(body.includes('✖ service account "private_key": "<redacted>\\n", "client_email": "x"'), body);
  assert.ok(body.includes("✖ cut <redacted>\n"), body);
  assert.ok(body.includes("✖ cr <redacted> tail\n"), body);
  assert.ok(body.includes("✖ url=<redacted>.js\n"), body);
  assert.ok(body.includes("✖ cache token=<redacted>.json\n"), body);
  assert.ok(body.includes("✖ <host> failed in <path> and <path> and <path> and <path> and <path> and <path>"), body);
});

test("the summary keeps at most 30 lines of at most 200 characters, each failing test name once", (t) => {
  const { run, recorded, root } = setup(t);
  const log = path.join(root, "long.log");
  const names = Array.from({ length: 40 }, (_, i) => `✖ failing case ${i} (3ms)`);
  fs.writeFileSync(log, [...names, ...names, "✖ " + "w".repeat(300), "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: FAIL (exit 1, 5s)", ""].join("\n"));
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  const shown = recorded().at(-1).body.split("```\n")[1].trimEnd().split("\n");
  assert.equal(shown.length, 30);
  assert.equal(shown[0], "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: FAIL (exit 1, 5s)");
  assert.deepEqual(shown.slice(1, 4), ["✖ failing case 0", "✖ failing case 1", "✖ failing case 2"]);
});

test("a red run-checks.sh --all names the failing checks in the summary", (t) => {
  const { run, recorded, root } = setup(t);
  const log = path.join(root, "checks.log");
  fs.writeFileSync(log, [
    "RUN-CHECKS: 07-name.sh is not executable, so it cannot run at scripts/verify/checks.d/07-name.sh:1. Fix: chmod +x",
    "run-checks: FAILED 63-test-rename-ratchet.sh 10-arch.sh (40 checks ran, --all on commit 0123456789ab). Nothing was committed or pushed.",
    "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: FAIL (exit 1, 600s)",
    "[preflight] REFUSE script tests failed: scripts/build/nightly-issue.test.js",
    "✖ the job stops on a gate (12.5ms)",
    "",
  ].join("\n"));
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(recorded().at(-1).body.split("```\n")[1].trimEnd().split("\n"), [
    "[nightly-harness-sweep] 03:40:12 run-checks.sh --all: FAIL (exit 1, 600s)",
    "run-checks: FAILED 63-test-rename-ratchet.sh 10-arch.sh",
    "[preflight] REFUSE script tests failed: scripts/build/nightly-issue.test.js",
    "✖ the job stops on a gate",
    "RUN-CHECKS: 07-name.sh is not executable, so it cannot run at scripts/verify/checks.d/07-name.sh:1. Fix: chmod +x",
  ]);
});

test("a red run-checks.sh --all with many failed checks keeps every name, over more lines", (t) => {
  const { run, recorded, root } = setup(t);
  const log = path.join(root, "many.log");
  const names = Array.from({ length: 38 }, (_, i) => `${String(i + 10).padStart(2, "0")}-a-check-with-a-long-name.sh`);
  fs.writeFileSync(log, `run-checks: FAILED ${names.join(" ")} (38 checks ran, --all on commit 0123456789ab). Nothing was committed or pushed. Apply each Fix above and run the same git command again.\n`);
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  const shown = recorded().at(-1).body.split("```\n")[1].trimEnd().split("\n");
  assert.equal(shown.length, 8);
  for (const line of shown) assert.ok(line.startsWith("run-checks: FAILED ") && line.length <= 200, line);
  assert.deepEqual(shown.flatMap((line) => line.slice("run-checks: FAILED ".length).split(" ")), names);
});

test("a failing script test with a long path keeps its name", (t) => {
  const { run, recorded, root } = setup(t);
  const log = path.join(root, "preflight.log");
  fs.writeFileSync(log, "[preflight] WARN  script tests failed: scripts/build/nightly-replays-job.test.js (combined run log: /var/folders/mq/T//parentodo-script-tests.gCa0Pd)\n");
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(recorded().at(-1).body.includes("```\n[preflight] WARN  script tests failed: scripts/build/nightly-replays-job.test.js (combined run log: <path>)\n```\n"));
});

test("a log with no summary line says where to read it", (t) => {
  const { run, recorded, root } = setup(t);
  const log = path.join(root, "quiet.log");
  fs.writeFileSync(log, "building\nall fine\n");
  const r = run(["--suite", "replays", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(recorded().at(-1).body.includes("```\n(no summary line found; read replays.log in the nightly folder on the gate host)\n```\n"));
});

test("an open issue for the suite gets a comment and no new issue", (t) => {
  const { run, recorded, log } = setup(t, { list: [{ number: 5, title: "nightly red: replays" }, { number: 9, title: "nightly red: harness-sweep" }] });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  const calls = recorded();
  assert.deepEqual(calls.map((c) => c.argv), [LIST, ["issue", "comment", "9", "--repo", REPO, "--body-file", "<body-file>"]]);
  assert.ok(calls[1].body.includes(`Commit: ${SHA}\n`));
});

test("an open issue of another suite is left alone", (t) => {
  const { run, recorded, log } = setup(t, { list: [{ number: 5, title: "nightly red: replays" }] });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(recorded().at(-1).argv[1], "create");
});

test("PARENTODO_NIGHTLY_ISSUE_REPO names another repository", (t) => {
  const { run, recorded, log } = setup(t);
  const r = run(["--suite", "replays", "--sha", SHA, "--log", log], { PARENTODO_NIGHTLY_ISSUE_REPO: "o/r" });
  assert.equal(r.status, 0, r.stderr);
  assert.ok(recorded().every((c) => c.argv.includes("o/r")));
});

test("gh failing gives exit 1 and one NIGHTLY-ISSUE line with a fix", (t) => {
  const { run, recorded, log } = setup(t, { failOn: "issue list" });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 1);
  const lines = r.stderr.trim().split("\n");
  assert.equal(lines.length, 1, r.stderr);
  assert.match(lines[0], /^NIGHTLY-ISSUE: gh issue list failed \(exit 1: HTTP 502: bad gateway\) at scripts\/build\/nightly-issue\.js\. Fix: .+/);
  assert.equal(recorded().length, 1, "nothing was created after the failed list");
});

test("a failing issue create gives exit 1", (t) => {
  const { run, log } = setup(t, { failOn: "issue create" });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^NIGHTLY-ISSUE: gh issue create failed/);
});

test("a missing argument gives exit 2 and the usage", (t) => {
  const { run, recorded } = setup(t);
  const r = run(["--suite", "harness-sweep"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /usage: nightly-issue\.js --suite <id> --sha <sha> --log <file>/);
  assert.equal(recorded().length, 0);
});

test("a log that cannot be read still opens the issue and says so", (t) => {
  const { run, recorded, root } = setup(t);
  const r = run(["--suite", "replays", "--sha", SHA, "--log", path.join(root, "gone.log")]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(recorded().at(-1).body.includes("(the log could not be read)"));
});

test("gh printing something that is not JSON for the list gives exit 1 and one NIGHTLY-ISSUE line", (t) => {
  const { run, recorded, log } = setup(t, { listRaw: "<html>proxy login</html>" });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log]);
  assert.equal(r.status, 1);
  const lines = r.stderr.trim().split("\n");
  assert.equal(lines.length, 1, r.stderr);
  assert.match(lines[0], /^NIGHTLY-ISSUE: gh issue list printed output that is not a JSON list .* Fix: .+/);
  assert.equal(recorded().length, 1, "nothing was created after the bad list");
});

test("a gh that does not answer within the time limit gives exit 1 and one NIGHTLY-ISSUE line", (t) => {
  const { run, log } = setup(t, { hangOn: "issue list" });
  const r = run(["--suite", "harness-sweep", "--sha", SHA, "--log", log], { PARENTODO_GH_TIMEOUT_MS: "500" });
  assert.equal(r.status, 1);
  const lines = r.stderr.trim().split("\n");
  assert.equal(lines.length, 1, r.stderr);
  assert.match(lines[0], /^NIGHTLY-ISSUE: gh issue list failed \(.*ETIMEDOUT.*\) at scripts\/build\/nightly-issue\.js\. Fix: .+/);
});
