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
  const lines = Array.from({ length: 100 }, (_, i) => `line ${i + 1}`);
  fs.writeFileSync(log, lines.join("\n") + "\n");
  const run = (args, env = {}) => spawnSync(process.execPath, [path.join(__dirname, "nightly-issue.js"), ...args], {
    encoding: "utf8",
    env: sealedEnv({ PARENTODO_GH: gh, ...env }),
  });
  const recorded = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n").map((l) => JSON.parse(l)) : []);
  return { run, recorded, log, root };
}

const LIST = ["issue", "list", "--repo", REPO, "--state", "open", "--label", "nightly-red", "--json", "number,title", "--limit", "100"];

test("plan: no open issue for the suite creates one with both labels and a body that names everything", () => {
  const p = plan([{ number: 7, title: "nightly red: replays" }], { suite: "harness-sweep", sha: SHA, log: "/tmp/h.log", tail: "boom\n", host: "mac-1", date: "2026-12-07T03:41:00.000Z" });
  assert.equal(p.action, "create");
  assert.equal(p.title, "nightly red: harness-sweep");
  assert.deepEqual(p.labels, ["nightly-red", "needs-triage"]);
  assert.equal(p.body, [
    "Suite: harness-sweep",
    `Commit: ${SHA}`,
    "Host: mac-1",
    "Date: 2026-12-07T03:41:00.000Z",
    "Log: /tmp/h.log",
    "",
    "Last 80 lines of the log:",
    "",
    "```",
    "boom",
    "```",
    "",
    "Fix: read the log and fix the suite. The next PASS of scripts/build/nightly-replays-job.sh clears NIGHTLY-RED.",
    "",
  ].join("\n"));
});

test("plan: an open issue with the exact title gets a comment with the same body", () => {
  const input = { suite: "harness-sweep", sha: SHA, log: "/tmp/h.log", tail: "boom\n", host: "mac-1", date: "2026-12-07T03:41:00.000Z" };
  const created = plan([], input);
  const p = plan([{ number: 7, title: "nightly red: replays" }, { number: 12, title: "nightly red: harness-sweep" }], input);
  assert.deepEqual(p, { action: "comment", number: 12, body: created.body });
});

test("plan: a title that only starts with the key does not match", () => {
  const p = plan([{ number: 3, title: "nightly red: harness-sweep (old)" }], { suite: "harness-sweep", sha: SHA, log: "/tmp/h.log", tail: "", host: "h", date: "d" });
  assert.equal(p.action, "create");
});

test("plan: a log that holds backticks gets a longer fence", () => {
  const p = plan([], { suite: "replays", sha: SHA, log: "/tmp/r.log", tail: "```\nx\n```\n", host: "h", date: "d" });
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
  const body = calls[2].body;
  assert.ok(body.includes("Suite: harness-sweep\n"));
  assert.ok(body.includes(`Commit: ${SHA}\n`));
  assert.ok(body.includes(`Host: ${os.hostname()}\n`));
  assert.ok(body.includes(`Log: ${log}\n`));
  assert.match(body, /Date: \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/);
  assert.ok(body.includes("```\nline 21\nline 22\n"), "the tail starts at line 21");
  assert.ok(body.includes("line 99\nline 100\n```\n"));
  assert.ok(!body.includes("line 20\n"));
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
