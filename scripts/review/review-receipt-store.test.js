const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const crypto = require("node:crypto");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { REVIEWER, AUTHOR, stampReport, laneReport, gitEnv, git, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, copyPath, storeCopy, mergeThroughHook, outputOf, checkRange, hooksPath } = require("./review-receipt.fixture.js");

const sha256 = (bytes) => crypto.createHash("sha256").update(bytes).digest("hex");
const readReceipt = (repo, head) => JSON.parse(fs.readFileSync(path.join(receiptDir(repo), head + ".json"), "utf8"));
const writeReceipt = (repo, head, receipt) => fs.writeFileSync(path.join(receiptDir(repo), head + ".json"), JSON.stringify(receipt, null, 2));
const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};

// main with a dev/build branch, and a lane with one commit and an independent APPROVE receipt.
function recordedLane(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const recorded = record(repo, base + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  return { repo, base, head };
}

test("record keeps a copy of both reports under their sha256, and verify-report reads the copies, not the paths", (t) => {
  const { repo, head } = recordedLane(t);
  const receipt = readReceipt(repo, head);
  for (const [key, file] of [["reportSha256", receipt.reportPath], ["laneReportSha256", receipt.laneReportPath]]) {
    assert.match(receipt[key], /^[0-9a-f]{64}$/);
    assert.equal(receipt[key], sha256(fs.readFileSync(file)));
    assert.equal(fs.readFileSync(copyPath(repo, head, key), "utf8"), fs.readFileSync(file, "utf8"));
  }
  fs.writeFileSync(receipt.reportPath, "# replaced\n");
  fs.rmSync(receipt.laneReportPath);
  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, new RegExp("review report " + receipt.reportPath + " covers " + head));
});

test("verify-report refuses a missing copy and a hash that is not a sha256, with no fallback to the path", (t) => {
  const { repo, head } = recordedLane(t);
  fs.rmSync(copyPath(repo, head, "laneReportSha256"));
  const missing = run(repo, ["verify-report", head]);
  assert.notEqual(missing.status, 0, "a missing copy must not fall back to the lane report path, which still exists");
  assert.match(missing.stderr, /REPORT-COPY: the receipt store has no copy of lane report .*Fix: on the clone that recorded it run review-receipt\.sh export/);

  writeReceipt(repo, head, { ...readReceipt(repo, head), reportSha256: "../../../../report" });
  const traversal = run(repo, ["verify-report", head]);
  assert.notEqual(traversal.status, 0);
  assert.match(traversal.stderr, /REPORT-COPY: .* names reportSha256 "\.\.\/\.\.\/\.\.\/\.\.\/report", which is not a sha256/);
});

// Review r3 finding 1: "the head is in dev/build" let every receipt without copies read its edited report path right
// after its own landing (a fast-forward or a --no-verify merge moves dev/build before post-merge and the check run).
// Only a head in the history of the fixed LEGACY_BEFORE commit may read its paths.
function copylessLane(t) {
  const lane = recordedLane(t);
  const { reportSha256, laneReportSha256, ...old } = readReceipt(lane.repo, lane.head);
  writeReceipt(lane.repo, lane.head, old);
  fs.appendFileSync(old.reportPath, "\nEDITED AFTER REVIEW\n");
  return { ...lane, old, reportSha256 };
}

test("a receipt with no report copies is refused before and after its head lands on dev/build", (t) => {
  const { repo, head } = copylessLane(t);
  const unlanded = run(repo, ["verify-report", head]);
  assert.notEqual(unlanded.status, 0, "an unlanded head recorded without copies must record again");
  assert.match(unlanded.stderr, /REPORT-COPY: .* has no reportSha256, .* is not in the history of LEGACY_BEFORE .*Fix: record the receipt again with dev\/build's review-receipt\.sh/);
  git(repo, "branch", "-f", "dev/build", head);
  assert.match(run(repo, ["verify-report", head]).stderr, /REPORT-COPY: .* has no reportSha256/, "landing the head must not make its report path count");
});

test("a fast-forward of a lane whose receipt has no copies is refused by post-merge", (t) => {
  const { repo } = copylessLane(t);
  git(repo, "checkout", "-q", "dev/build");
  const merged = spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.match(outputOf(merged), /REPORT-COPY: .* has no reportSha256/);
  assert.match(outputOf(merged), /LANDING-RECEIPT: /);
});

test("check-review-receipts refuses a --no-verify merge of a lane whose receipt has no copies", (t) => {
  const { repo } = copylessLane(t);
  git(repo, "checkout", "-q", "dev/build");
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane", "lane");
  const result = checkRange(repo, before + "..HEAD");
  assert.notEqual(result.status, 0, "a copyless receipt must not cover a landing after LEGACY_BEFORE");
  assert.match(outputOf(result), /REPORT-COPY: .* has no reportSha256/);
});

// LEGACY_BEFORE names real history, so the fixture borrows this checkout's objects, as the HARDENED_SINCE test does.
test("a receipt with no report copies reads its paths when its head is in the history of LEGACY_BEFORE, and only whole", (t) => {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
  const pin = fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").match(/^LEGACY_BEFORE=([0-9a-f]{40})$/m)[1];
  const head = git(repo, "rev-parse", pin);
  const base = git(repo, "rev-parse", head + "^");
  stampReport(repo, head);
  const reportPath = path.join(repo, "report.md");
  const laneReportPath = laneReport(repo, head);
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  const old = { baseSha: base, headSha: head, range: base + ".." + head, reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE",
    reportPath, laneReportPath, laneStatus: "Lane-Status: DONE-VERIFIED head=" + head + " executed=4", recordedAt: new Date().toISOString() };
  writeReceipt(repo, head, old);
  const landed = run(repo, ["verify-report", head]);
  assert.equal(landed.status, 0, landed.stderr);
  writeReceipt(repo, head, { ...old, reportSha256: storeCopy(repo, reportPath) });
  const partial = run(repo, ["verify-report", head]);
  assert.notEqual(partial.status, 0, "a receipt with one copy may not read its other report from the path");
  assert.match(partial.stderr, /REPORT-COPY: .* has no laneReportSha256/);
});

test("the LEGACY_BEFORE pin of report-store.sh is a commit in this checkout's history", () => {
  const pin = fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").match(/^LEGACY_BEFORE=([0-9a-f]{40})$/m)?.[1];
  assert.ok(pin, "report-store.sh has no LEGACY_BEFORE line");
  assert.equal(spawnSync("git", ["merge-base", "--is-ancestor", pin, "HEAD"], { cwd: __dirname, env: gitEnv() }).status, 0, "a pin outside this history reads no path or the wrong ones");
});

// The pin is a promise to every receipt landed without copies: its head reads its paths. Moving it is a policy change, so
// it moves with this test and with the value the policy doc names, never alone.
const TRAIN_C = "c21b21316d7d4bb6dbcff139c442e0cc45b7eac5";
const repoRoot = path.join(__dirname, "..", "..");
// The value the rules read: report-store.sh as sourced, so a later assignment on any line counts, not the first one.
function legacyPin() {
  const sourced = spawnSync("bash", ["-c", 'source "$1"; printf %s "$LEGACY_BEFORE"', "pin", path.join(__dirname, "lib", "report-store.sh")], { encoding: "utf8", env: gitEnv() });
  assert.equal(sourced.status, 0, sourced.stderr);
  assert.match(sourced.stdout, /^[0-9a-f]{40}$/, "report-store.sh leaves LEGACY_BEFORE without a full sha");
  return sourced.stdout;
}

test("LEGACY_BEFORE is c21b2131, the dev/build head that landed train C, and the policy doc names the same commit", () => {
  const pin = legacyPin();
  assert.equal(pin, TRAIN_C, "LEGACY_BEFORE moved: move TRAIN_C here and the value in docs/policies/operations/review-receipts.md with it");
  const doc = fs.readFileSync(path.join(repoRoot, "docs", "policies", "operations", "review-receipts.md"), "utf8");
  const named = doc.match(/\*\*사본이 없는 영수증\*\*[^\n]*?지금은 [^`\n]*`([0-9a-f]{8,40})`/);
  assert.ok(named, "the 사본이 없는 영수증 bullet names no current LEGACY_BEFORE value");
  assert.ok(pin.startsWith(named[1]), `the policy doc names ${named[1]} as LEGACY_BEFORE, report-store.sh has ${pin}`);
});

test("LEGACY_BEFORE is in the history of local dev/build", (t) => {
  const integ = spawnSync("git", ["rev-parse", "--verify", "--quiet", "refs/heads/dev/build^{commit}"], { cwd: __dirname, encoding: "utf8", env: gitEnv() });
  if (integ.status !== 0) return t.skip("this checkout has no local dev/build");
  const pin = legacyPin();
  const rc = spawnSync("git", ["merge-base", "--is-ancestor", pin, integ.stdout.trim()], { cwd: __dirname, env: gitEnv() }).status;
  assert.equal(rc, 0, `LEGACY_BEFORE ${pin} is not in the history of dev/build ${integ.stdout.trim()}, so it names no landing`);
});

test("every receipt rule reads the one LEGACY_BEFORE of report-store.sh, with no second definition or copy of its sha", () => {
  const pin = legacyPin();
  const shellFiles = [];
  const walk = (dir, hooks) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full, hooks);
      else if (entry.name.endsWith(".sh") || hooks) shellFiles.push(full);
    }
  };
  walk(__dirname, false);
  walk(path.join(repoRoot, "scripts", "build", "git-hooks"), true);
  // A write is an assignment anywhere on a line, a defaulting expansion, or a builtin that sets or drops the name.
  const write = /LEGACY_BEFORE\+?=|LEGACY_BEFORE:?[=?+-]|\b(read|printf\s+-v|declare|typeset|export|local|readonly|unset)\b[^#\n]*\bLEGACY_BEFORE\b/;
  // A commit named by its sha is a pin, and every pin has its own named line; a bare sha in a rule is a second pin.
  const namedPin = /^(LEGACY_BEFORE|REPORT_SINCE|HARDENED_SINCE)=[0-9a-f]{40}$/;
  const sha = /\b(?=[0-9a-f]*[0-9])[0-9a-f]{8,40}\b/;
  const definitions = [];
  const copies = [];
  for (const file of shellFiles) {
    fs.readFileSync(file, "utf8").split("\n").forEach((text, i) => {
      const at = `${path.relative(repoRoot, file)}:${i + 1}`;
      if (write.test(text)) definitions.push(at);
      if (!namedPin.test(text) && sha.test(text)) copies.push(`${at} ${text.match(sha)[0]}`);
    });
  }
  assert.deepEqual(definitions, ["scripts/review/lib/report-store.sh:14"], "LEGACY_BEFORE is defined once, in report-store.sh");
  assert.ok(fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").split("\n")[13] === "LEGACY_BEFORE=" + pin, "the one definition is the value the rules read");
  assert.deepEqual(copies, [], "a rule names a commit sha itself instead of reading a named pin such as $LEGACY_BEFORE");
});

test("a receipt with no report copies is refused for a commit right after LEGACY_BEFORE", (t) => {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
  const pin = legacyPin();
  const head = git(repo, "commit-tree", pin + "^{tree}", "-p", pin, "-m", "the first commit after the pin");
  stampReport(repo, head);
  const reportPath = path.join(repo, "report.md");
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  writeReceipt(repo, head, { baseSha: pin, headSha: head, range: pin + ".." + head, reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE",
    reportPath, laneReportPath: laneReport(repo, head), laneStatus: "Lane-Status: DONE-VERIFIED head=" + head + " executed=4", recordedAt: new Date().toISOString() });
  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "only a head in the history of LEGACY_BEFORE reads its report paths");
  assert.match(result.stderr, /REPORT-COPY: .* has no reportSha256, .* is not in the history of LEGACY_BEFORE c21b21316d7d/);
});

// Lead order (a): record on A, export, import on B at other paths with A gone, merge on B; a changed copy fails.
test("a receipt exported from one clone and imported into another lets that clone merge, and a changed copy does not", (t) => {
  const { repo: a, base, head } = recordedLane(t);
  const bundle = path.join(tmpDir(t, "parentodo-export-"), "receipts.tar");
  const exported = run(a, ["export", base + ".." + head, "--out", bundle]);
  assert.equal(exported.status, 0, exported.stderr);
  assert.match(exported.stdout, /exported 1 receipts/);
  assert.equal(fs.readFileSync(bundle).includes("xattr"), false, "an export carries no extended attribute headers for another machine's tar");

  const b = path.join(tmpDir(t, "parentodo-clone-b-"), "b");
  git(path.dirname(b), "clone", "-q", a, b);
  git(b, "checkout", "-q", "-b", "dev/build", "origin/dev/build");
  fs.appendFileSync(path.join(b, ".git", "info", "exclude"), "/report.md\n/lane-*.md\n");
  fs.rmSync(a, { recursive: true, force: true });
  const imported = run(b, ["import", bundle]);
  assert.equal(imported.status, 0, imported.stderr);

  const merged = mergeThroughHook(b, "lane");
  assert.equal(merged.status, 0, outputOf(merged));
  git(b, "reset", "-q", "--hard", "HEAD^");

  fs.appendFileSync(copyPath(b, head), "\nVerdict: REQUEST_CHANGES\n");
  const refused = mergeThroughHook(b, "lane");
  assert.notEqual(refused.status, 0, "a copy changed after the import must not merge");
  assert.match(outputOf(refused), /REPORT-COPY: the store copy .* no longer has sha256/);
});

// Review r1 finding 1: git reads refs/tags/dev/build before refs/heads/dev/build, so a tag named dev/build on the lane
// head made an unlanded receipt with no copies count as landed, and an edited report passed.
test("a tag named dev/build does not stand in for the dev/build branch", (t) => {
  const { repo, base, head } = recordedLane(t);
  const { reportSha256, laneReportSha256, ...old } = readReceipt(repo, head);
  writeReceipt(repo, head, old);
  git(repo, "tag", "dev/build", head);
  fs.appendFileSync(old.reportPath, "\nedited after the review\n");
  const reported = run(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0, "the dev/build branch does not hold the head, whatever a tag says");
  assert.match(reported.stderr, /REPORT-COPY: .* has no reportSha256, .* is not in the history of LEGACY_BEFORE/);
  const range = run(repo, ["range"]);
  assert.equal(range.status, 0, range.stderr);
  assert.equal(range.stdout.trim(), base + ".." + head, "range takes the dev/build branch, not the tag on HEAD");
});

// Review r2 finding 1: check-review-receipts.sh ran verify only, so a landing that skips pre-merge-commit (a
// fast-forward with hooks on, or a merge with --no-verify) went green with a changed or missing report copy.
const spoilCopy = { changed: (file) => fs.appendFileSync(file, "\nVerdict: REQUEST_CHANGES\n"), missing: (file) => fs.rmSync(file) };
for (const [how, spoil] of Object.entries(spoilCopy)) {
  test("check-review-receipts reads the report copy of a --no-verify merge: " + how + " copy", (t) => {
    const { repo, head } = recordedLane(t);
    git(repo, "checkout", "-q", "dev/build");
    const before = git(repo, "rev-parse", "HEAD");
    git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane", "lane");
    const clean = checkRange(repo, before + "..HEAD");
    assert.equal(clean.status, 0, outputOf(clean));
    spoil(copyPath(repo, head));
    const result = checkRange(repo, before + "..HEAD");
    assert.notEqual(result.status, 0, "a landing whose report copy is " + how + " must not be covered");
    assert.match(outputOf(result), /REPORT-COPY: /);
  });

  test("a hooks-on fast-forward of a lane is refused by post-merge when its report copy is " + how, (t) => {
    const { repo, head } = recordedLane(t);
    commit(repo, "second lane commit");
    const top = git(repo, "rev-parse", "HEAD");
    assert.equal(record(repo, git(repo, "merge-base", "dev/build", "HEAD") + ".." + top).status, 0);
    spoil(copyPath(repo, top, "laneReportSha256"));
    git(repo, "checkout", "-q", "dev/build");
    const merged = spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });
    assert.match(outputOf(merged), /REPORT-COPY: /);
    assert.match(outputOf(merged), /LANDING-RECEIPT: /, "post-merge must name the landing it cannot cover");
    assert.notEqual(head, top);
  });
}

test("the REPORT_SINCE pin of check-review-receipts.sh is a commit in this checkout's history", () => {
  const checker = fs.readFileSync(path.join(__dirname, "check-review-receipts.sh"), "utf8");
  const pin = checker.match(/^REPORT_SINCE=([0-9a-f]{40})$/m)?.[1];
  assert.ok(pin, "check-review-receipts.sh has no REPORT_SINCE line");
  assert.equal(spawnSync("git", ["merge-base", "--is-ancestor", pin, "HEAD"], { cwd: __dirname, env: gitEnv() }).status, 0, "a pin outside this history would check old landings or none");
});

// Pre-review attack r4 P1: a baseSha written as a revision expression ("<base>^{/!-<sha>}") resolves to the real base
// in every ancestry test, and put another lane's head where verify --report took the covering receipt from.
function twoLanes(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "good");
  const good = commit(repo, "good lane");
  assert.equal(record(repo, base + ".." + good).status, 0);
  git(repo, "checkout", "-q", "-b", "lane", base);
  const bad = commit(repo, "bad lane");
  assert.equal(record(repo, base + ".." + bad).status, 0);
  fs.rmSync(copyPath(repo, bad, "reportSha256"));
  writeReceipt(repo, bad, { ...readReceipt(repo, bad), baseSha: base + "^{/!-" + good + "}" });
  git(repo, "checkout", "-q", "dev/build");
  return { repo, base, good, bad };
}
const fastForward = (repo) => spawnSync("git", ["-c", "core.hooksPath=" + hooksPath, "merge", "--ff-only", "lane"], { cwd: repo, encoding: "utf8", env: gitEnv() });

test("a receipt whose baseSha is not a full commit SHA covers nothing, on a fast-forward and on a --no-verify merge", (t) => {
  const ff = twoLanes(t);
  const merged = fastForward(ff.repo);
  assert.doesNotMatch(outputOf(merged), /are covered/);
  assert.match(outputOf(merged), /LANDING-RECEIPT: /);
  const pushed = checkRange(ff.repo, ff.base + "..HEAD");
  assert.notEqual(pushed.status, 0, "pre-push runs this check on the pushed range");
  assert.ok(outputOf(pushed).includes("malformed receipt: " + path.join(receiptDir(ff.repo), ff.bad + ".json")), outputOf(pushed));

  const noVerify = twoLanes(t);
  git(noVerify.repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-verify", "-m", "merge lane", "lane");
  const checked = checkRange(noVerify.repo, noVerify.base + "..HEAD");
  assert.notEqual(checked.status, 0);
  assert.ok(outputOf(checked).includes("malformed receipt: " + path.join(receiptDir(noVerify.repo), noVerify.bad + ".json")), outputOf(checked));
});

test("verify --report reads the report of the receipt that covers the landing, not of another receipt at its head", (t) => {
  const repo = makeRepo(t);
  const start = git(repo, "rev-parse", "HEAD");
  const mid = commitFiles(repo, "docs one", { "docs/a.md": "# a\n" });
  const head = commitFiles(repo, "docs two", { "docs/b.md": "# b\n" });
  assert.equal(record(repo, mid + ".." + head).status, 0);
  fs.appendFileSync(path.join(repo, "report.md"), "Self review of the docs lane.\n");
  const self = recordSelf(repo, start + ".." + head);
  assert.equal(self.status, 0, self.stderr);
  const selfReceipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), head + ".self.json"), "utf8"));
  const selfCopy = path.join(receiptDir(repo), "reports", selfReceipt.reportSha256 + ".md");
  assert.notEqual(selfCopy, copyPath(repo, head), "the two receipts keep different report copies");
  const covered = run(repo, ["verify", "--report", "--base", start, head]);
  assert.equal(covered.status, 0, covered.stderr);
  assert.ok(covered.stdout.includes("APPROVE receipt " + start + " covers"), "the independent receipt starts after --base, so the self receipt covers: " + covered.stdout);
  fs.rmSync(selfCopy);
  const refused = run(repo, ["verify", "--report", "--base", start, head]);
  assert.notEqual(refused.status, 0, "the covering receipt's copy is gone; the other receipt's copy says nothing about it");
  assert.match(refused.stderr, /REPORT-COPY: the receipt store has no copy/);
});

test("verify-report refuses a receipt at the head whose baseSha is not a full commit SHA, independent or self", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/a.md": "# a\n" });
  assert.equal(record(repo, base + ".." + head).status, 0);
  const self = recordSelf(repo, base + ".." + head);
  assert.equal(self.status, 0, self.stderr);
  const selfFile = path.join(receiptDir(repo), head + ".self.json");
  const selfReceipt = JSON.parse(fs.readFileSync(selfFile, "utf8"));
  writeReceipt(repo, head, { ...readReceipt(repo, head), baseSha: head + "~1" });
  const independent = run(repo, ["verify-report", head]);
  assert.notEqual(independent.status, 0);
  assert.match(independent.stderr, /malformed receipt: .*\.json \(baseSha must be a full commit SHA/);
  fs.rmSync(path.join(receiptDir(repo), head + ".json"));
  fs.writeFileSync(selfFile, JSON.stringify({ ...selfReceipt, baseSha: head + "~1" }));
  const selfOnly = run(repo, ["verify-report", head]);
  assert.notEqual(selfOnly.status, 0);
  assert.match(selfOnly.stderr, /malformed receipt: .*\.self\.json \(baseSha must be a full commit SHA/);
});

// Pre-review attack r4 P2: a replace ref or a grafts file can put a new head in the history of LEGACY_BEFORE or
// REPORT_SINCE, which turns a new landing into a legacy one.
function borrowedLane(t) {
  const repo = makeRepo(t);
  const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
  fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  assert.equal(record(repo, base + ".." + head).status, 0);
  return { repo, base, head };
}
const pinOf = (file, name) => fs.readFileSync(path.join(__dirname, file), "utf8").match(new RegExp("^" + name + "=([0-9a-f]{40})$", "m"))[1];
const graftLine = (repo, pin, head) => [pin, ...git(repo, "rev-list", "--parents", "-n", "1", pin).split(" ").slice(1), head];
function copylessEdited(t) {
  const lane = borrowedLane(t);
  const { reportSha256, laneReportSha256, ...old } = readReceipt(lane.repo, lane.head);
  writeReceipt(lane.repo, lane.head, old);
  fs.appendFileSync(old.reportPath, "\nEDITED AFTER REVIEW\n");
  return lane;
}

test("a replace ref that puts a new head under LEGACY_BEFORE does not let its receipt read an edited report path", (t) => {
  const { repo, head } = copylessEdited(t);
  git(repo, "replace", "--graft", ...graftLine(repo, pinOf("lib/report-store.sh", "LEGACY_BEFORE"), head));
  const reported = run(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0);
  assert.match(reported.stderr, /REPORT-COPY: .* has no reportSha256/);
  git(repo, "checkout", "-q", "dev/build");
  const merged = fastForward(repo);
  assert.doesNotMatch(outputOf(merged), /are covered/);
  assert.match(outputOf(merged), /LANDING-RECEIPT: /);
});

test("a replace ref that puts a new landing under REPORT_SINCE does not skip its report copy check", (t) => {
  const { repo, head } = borrowedLane(t);
  fs.rmSync(copyPath(repo, head, "reportSha256"));
  git(repo, "replace", "--graft", ...graftLine(repo, pinOf("check-review-receipts.sh", "REPORT_SINCE"), head));
  git(repo, "checkout", "-q", "dev/build");
  const merged = fastForward(repo);
  assert.doesNotMatch(outputOf(merged), /are covered/);
  assert.match(outputOf(merged), /REPORT-COPY: /);
});

test("a grafts file refuses every receipt check, since git reads it even with replace refs off", (t) => {
  const { repo, base, head } = copylessEdited(t);
  fs.writeFileSync(path.join(repo, ".git", "info", "grafts"), graftLine(repo, pinOf("lib/report-store.sh", "LEGACY_BEFORE"), head).join(" ") + "\n");
  const reported = run(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0);
  assert.match(reported.stderr, /GRAFTS: /);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--ff-only", "lane");
  const checked = checkRange(repo, base + "..HEAD");
  assert.notEqual(checked.status, 0);
  assert.match(outputOf(checked), /GRAFTS: /);
});

test("export refuses a receipt that has no report copies", (t) => {
  const { repo, base, head } = recordedLane(t);
  const { reportSha256, ...old } = readReceipt(repo, head);
  writeReceipt(repo, head, old);
  const result = run(repo, ["export", base + ".." + head, "--out", path.join(tmpDir(t, "parentodo-export-"), "x.tar")]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /EXPORT: .* has no reportSha256/);
});

// A ustar archive written byte by byte, so a test can hold names and entry types no honest export writes.
function tarOf(entries) {
  const blocks = [];
  for (const { name, body = "", type = "0", link = "" } of entries) {
    const header = Buffer.alloc(512);
    const data = Buffer.from(body);
    header.write(name, 0);
    header.write("0000644\0", 100);
    header.write("0000000\0", 108);
    header.write("0000000\0", 116);
    header.write(data.length.toString(8).padStart(11, "0") + "\0", 124);
    header.write("00000000000\0", 136);
    header.write("        ", 148);
    header.write(type, 156);
    header.write(link, 157);
    header.write("ustar\0" + "00", 257);
    let sum = 0;
    for (const byte of header) sum += byte;
    header.write(sum.toString(8).padStart(6, "0") + "\0 ", 148);
    blocks.push(header, data, Buffer.alloc((512 - (data.length % 512)) % 512));
  }
  return Buffer.concat([...blocks, Buffer.alloc(1024)]);
}

// The receipt and copies of a recorded lane as tar entries, then a fresh clone to import them into.
function importTarget(t) {
  const { repo: a, head } = recordedLane(t);
  const receipt = readReceipt(a, head);
  const entries = [
    { name: head + ".json", body: fs.readFileSync(path.join(receiptDir(a), head + ".json")) },
    { name: "reports/" + receipt.reportSha256 + ".md", body: fs.readFileSync(copyPath(a, head)) },
    { name: "reports/" + receipt.laneReportSha256 + ".md", body: fs.readFileSync(copyPath(a, head, "laneReportSha256")) },
  ];
  const b = path.join(tmpDir(t, "parentodo-import-"), "b");
  git(path.dirname(b), "clone", "-q", a, b);
  const sandbox = tmpDir(t, "parentodo-import-tmp-");
  const bundleDir = tmpDir(t, "parentodo-bundle-");
  let n = 0;
  const importing = (list, extra = [], env = {}) => {
    const bundle = path.join(bundleDir, "b" + (n += 1) + ".tar");
    fs.writeFileSync(bundle, tarOf(list));
    return run(b, ["import", bundle, ...extra], { TMPDIR: sandbox, ...env });
  };
  return { a, b, head, receipt, entries, importing, sandbox };
}

// Every file under dir except the receipt store, so a test can see that import wrote nothing else.
function filesOutsideStore(root, store) {
  const dir = fs.realpathSync(root);
  return fs.readdirSync(dir, { recursive: true }).map((name) => path.join(dir, name)).filter((file) => !file.startsWith(store)).sort();
}

// Lead order (b): import never writes outside the store.
test("import refuses a bad member, link, copy or receipt before it writes anything, and writes only into the store", (t) => {
  const { b, head, receipt, entries, importing, sandbox } = importTarget(t);
  const before = filesOutsideStore(path.dirname(b), receiptDir(b));
  const [json, review, lane] = entries;
  const refusals = [
    [[json, review, lane, { name: "../../../escaped.json", body: "{}" }], /holds "\.\.\/\.\.\/\.\.\/escaped\.json", which is no receipt or report copy name/],
    [[json, review, { name: lane.name, type: "2", link: "/etc/passwd" }], /holds a link or special file/],
    [[json, review, { ...lane, body: lane.body + "\nedited\n" }], /the copy reports\/[0-9a-f]{64}\.md does not have that sha256/],
    [[{ ...json, name: "f".repeat(40) + ".json" }, review, lane], /names head "[0-9a-f]{40}" and kind "independent", which do not match its file name/],
    [[{ ...json, body: JSON.stringify({ ...receipt, reviewer: "someone" }) }, review, lane], /REVIEWER-ID: the reviewer "someone" is free text/],
    [[json, review], /names laneReportSha256 [0-9a-f]{64}, and neither the bundle nor this store has that copy/],
  ];
  for (const [list, why] of refusals) {
    const result = importing(list);
    assert.notEqual(result.status, 0, String(why));
    assert.match(result.stderr, why);
    assert.equal(fs.existsSync(path.join(receiptDir(b), head + ".json")), false, "a refused import wrote a receipt");
  }
  assert.equal(fs.existsSync(path.join(receiptDir(b), "..", "..", "..", "escaped.json")), false);

  const imported = importing(entries);
  assert.equal(imported.status, 0, imported.stderr);
  assert.equal(run(b, ["verify-report", head]).status, 0);
  assert.match(importing(entries).stdout, /imported 0 receipts .*\(1 already there\)/);

  const other = { ...json, body: JSON.stringify({ ...receipt, recordedAt: "2026-01-01T00:00:00Z" }, null, 2) };
  const kept = importing([other, review, lane]);
  assert.notEqual(kept.status, 0, "a different receipt at the same name is kept without --replace");
  assert.match(kept.stderr, /already holds a different receipt; nothing was imported\. Fix: .* --replace/);
  assert.equal(importing([other, review, lane], ["--replace"]).status, 0);
  assert.equal(readReceipt(b, head).recordedAt, "2026-01-01T00:00:00Z");

  const after = filesOutsideStore(path.dirname(b), receiptDir(b));
  assert.deepEqual({ added: after.filter((f) => !before.includes(f)), removed: before.filter((f) => !after.includes(f)) }, { added: [], removed: [] }, "import wrote outside the receipt store");
  assert.deepEqual(fs.readdirSync(sandbox), [], "import left files in TMPDIR");
  assert.deepEqual(fs.readdirSync(receiptDir(b)).sort(), [head + ".json", "reports"]);
});

// Review r1 finding 2: record refuses a human: reviewer when an agent records it, and import has to as well.
test("import refuses a human reviewer's receipt when an agent session imports it, as record does", (t) => {
  const { b, head, receipt, entries, importing } = importTarget(t);
  const [json, review, lane] = entries;
  const body = Buffer.concat([Buffer.from(review.body), Buffer.from("Reviewer: human:owner\n")]);
  const human = [
    { name: json.name, body: JSON.stringify({ ...receipt, reviewer: "human:owner", reportSha256: sha256(body) }, null, 2) },
    { name: "reports/" + sha256(body) + ".md", body },
    lane,
  ];
  const TERMINAL = { AI_AGENT: "", CLAUDECODE: "", CLAUDE_CODE_SESSION_ID: "", CODEX_THREAD_ID: "", CODEX_SANDBOX: "", OPENCODE: "", CURSOR_AGENT: "", GEMINI_CLI: "" };
  const byAgent = importing(human, [], { ...TERMINAL, CLAUDECODE: "1" });
  assert.notEqual(byAgent.status, 0, "an agent session may not bring in a review by a person");
  assert.match(byAgent.stderr, /REVIEWER-ID: an agent session cannot record a review by a person \(human:owner\)/);
  const byPerson = importing(human, [], TERMINAL);
  assert.equal(byPerson.status, 0, byPerson.stderr);
  assert.equal(readReceipt(b, head).reviewer, "human:owner");
});

// A repo whose dev/build commits scripts/review, a lane branched there, and the lane's and dev/build's copies of the tool.
function toolRepo(t) {
  const repo = makeRepo(t);
  fs.cpSync(__dirname, path.join(repo, "scripts", "review"), { recursive: true });
  git(repo, "add", "-A");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "tool");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const own = path.join(repo, "scripts", "review", "review-receipt.sh");
  const tool = (script, args) => spawnSync("bash", [script, ...args], { cwd: repo, encoding: "utf8", env: gitEnv() });
  const recordWith = (script) => {
    const at = git(repo, "rev-parse", "HEAD");
    stampReport(repo, at);
    return tool(script, ["record", "--range", git(repo, "merge-base", "dev/build", "HEAD") + ".." + at, "--reviewer", REVIEWER, "--author", AUTHOR,
      "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--evidence", laneReport(repo, at)]);
  };
  const moveDevBuildTool = (line) => {
    git(repo, "checkout", "-q", "dev/build");
    fs.appendFileSync(path.join(repo, "scripts", "review", "lib", "direct-exempt.sh"), "# " + line + "\n");
    git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-am", line);
  };
  const devBuildCopy = () => {
    const dir = tmpDir(t, "parentodo-devbuild-tool-");
    const archive = spawnSync("git", ["archive", "dev/build", "scripts"], { cwd: repo, env: gitEnv() });
    spawnSync("tar", ["-x", "-C", dir], { input: archive.stdout });
    return path.join(dir, "scripts", "review", "review-receipt.sh");
  };
  return { repo, head, own, tool, recordWith, moveDevBuildTool, devBuildCopy };
}

test("record and import refuse a lane's copy of the tool once dev/build changed it, and take dev/build's copy", (t) => {
  const { repo, own, tool, recordWith, moveDevBuildTool, devBuildCopy } = toolRepo(t);
  assert.equal(recordWith(own).status, 0, "dev/build has not changed the tool, so the lane's copy is dev/build's");
  moveDevBuildTool("newer rule");
  git(repo, "checkout", "-q", "lane");
  const stale = recordWith(own);
  assert.notEqual(stale.status, 0, "an older copy of the tool must not record");
  assert.match(stale.stderr, /TOOL-STALE: .*scripts\/review is not local dev\/build's scripts\/review .*Fix: merge dev\/build into the lane, or run dev\/build's copy/);
  git(repo, "tag", "dev/build", "HEAD");
  assert.match(recordWith(own).stderr, /TOOL-STALE: /, "a tag named dev/build on the lane does not make the lane's copy current");
  git(repo, "tag", "-d", "dev/build");
  const bundle = path.join(tmpDir(t, "parentodo-bundle-"), "none.tar");
  fs.writeFileSync(bundle, tarOf([]));
  assert.match(tool(own, ["import", bundle]).stderr, /TOOL-STALE: /);
  const current = recordWith(devBuildCopy());
  assert.equal(current.status, 0, current.stderr);
});

test("a lane that changes the tool records with its own copy while it holds every dev/build change to it", (t) => {
  const { repo, own, recordWith, moveDevBuildTool } = toolRepo(t);
  moveDevBuildTool("dev/build rule");
  git(repo, "checkout", "-q", "-b", "tool-lane");
  fs.appendFileSync(path.join(repo, "scripts", "review", "lib", "report-store.sh"), "# lane rule\n");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-am", "lane changes the tool");
  const own2 = recordWith(own);
  assert.equal(own2.status, 0, own2.stderr);
  moveDevBuildTool("later dev/build rule");
  git(repo, "checkout", "-q", "tool-lane");
  assert.match(recordWith(own).stderr, /TOOL-STALE: /, "once dev/build moves the tool again, the lane merges it first");
});
