const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { REVIEWER, AUTHOR, stampReport, laneReport, gitEnv, git, run, makeRepo, commit, receiptDir } = require("./review-receipt.fixture.js");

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

const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};


function toolRepo(t) {
  const repo = makeRepo(t);
  fs.cpSync(__dirname, path.join(repo, "scripts", "review"), { recursive: true });
  // record's clean-tree check runs the verify tree-bytes helper beside the tool, so the lane's tool copy carries it.
  fs.mkdirSync(path.join(repo, "scripts", "verify", "lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "..", "verify", "lib", "tree-bytes.js"), path.join(repo, "scripts", "verify", "lib", "tree-bytes.js"));
  git(repo, "add", "-A");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "tool");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const head = commit(repo, "lane work");
  const own = path.join(repo, "scripts", "review", "review-receipt.sh");
  const tool = (script, args, cwd = repo) => spawnSync("bash", [script, ...args], { cwd, encoding: "utf8", env: gitEnv() });
  const recordWith = (script, cwd = repo, extra = []) => {
    const at = git(repo, "rev-parse", "HEAD");
    stampReport(repo, at);
    return tool(script, ["record", "--range", git(repo, "merge-base", "dev/build", "HEAD") + ".." + at, "--reviewer", REVIEWER, "--author", AUTHOR,
      "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--evidence", laneReport(repo, at), ...extra], cwd);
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
  git(repo, "checkout", "-q", "fix/lane");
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

// A new receipt rule can block the receipts recorded before it (the K9a report copies needed a scratch-clone migration).
// --migrate completes an existing receipt, and only that: it keeps every judged field and never records a new head.
test("migrate completes an existing receipt from a stale tool and refuses a head that has none", (t) => {
  const { repo, own, recordWith, moveDevBuildTool } = toolRepo(t);
  assert.equal(recordWith(own).status, 0, "the lane's copy records while dev/build has not changed the tool");
  moveDevBuildTool("newer rule");
  git(repo, "checkout", "-q", "fix/lane");
  const migrated = recordWith(own, repo, ["--migrate"]);
  assert.equal(migrated.status, 0, migrated.stderr);
  const at = git(repo, "rev-parse", "HEAD");
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), at + ".json"), "utf8"));
  assert.match(receipt.reportSha256 || "", /^[0-9a-f]{64}$/);
  assert.equal(receipt.reviewer, REVIEWER);
  assert.equal(receipt.verdict, "APPROVE");
  commit(repo, "unreviewed work");
  const noReceipt = recordWith(own, repo, ["--migrate"]);
  assert.notEqual(noReceipt.status, 0, "a migration must not create a receipt");
  assert.match(noReceipt.stderr, /MIGRATE: there is no receipt of /);
  assert.match(recordWith(own).stderr, /TOOL-STALE: /, "a plain record still needs the current tool");
});

// A migration keeps every judged field: the scope and the reports are judged too (review 2026-12-01).
test("migrate refuses a scope or a report that differs from the existing receipt", (t) => {
  const { repo, own, tool, recordWith, moveDevBuildTool } = toolRepo(t);
  assert.equal(recordWith(own).status, 0);
  moveDevBuildTool("newer rule");
  git(repo, "checkout", "-q", "fix/lane");
  const at = git(repo, "rev-parse", "HEAD");
  const file = path.join(receiptDir(repo), at + ".json");
  const base = git(repo, "merge-base", "dev/build", "HEAD");
  const other = path.join(repo, "other-report.md");
  fs.writeFileSync(other, fs.readFileSync(path.join(repo, "report.md")));
  stampReport(repo, at, other);
  const run = (report) => tool(own, ["record", "--migrate", "--range", base + ".." + at, "--reviewer", REVIEWER, "--author", AUTHOR,
    "--verdict", "APPROVE", "--report", report, "--evidence", laneReport(repo, at), "--allow-non-head"]);
  const otherReport = run(other);
  assert.notEqual(otherReport.status, 0, "a migration must not swap the reviewed report");
  assert.match(otherReport.stderr, /MIGRATE: .*names reportPath/);
  const receipt = JSON.parse(fs.readFileSync(file, "utf8"));
  receipt.scope = "merge";
  fs.writeFileSync(file, JSON.stringify(receipt, null, 2));
  const otherScope = run(path.join(repo, "report.md"));
  assert.notEqual(otherScope.status, 0, "a merge-only review must not become a full-range one");
  assert.match(otherScope.stderr, /MIGRATE: .*records scope "merge"/);
  const otherVerdict = tool(own, ["record", "--migrate", "--range", base + ".." + at, "--reviewer", REVIEWER, "--author", AUTHOR,
    "--verdict", "REQUEST_CHANGES", "--report", path.join(repo, "report.md"), "--allow-non-head"]);
  assert.notEqual(otherVerdict.status, 0, "a migration keeps the verdict");
  assert.match(otherVerdict.stderr, /MIGRATE: .*names verdict/);
});

test("record and import refuse a lane's stale copy of the tool also when run from a subdirectory", (t) => {
  const { repo, own, tool, recordWith, moveDevBuildTool } = toolRepo(t);
  const sub = path.join(repo, "nested", "cwd");
  fs.mkdirSync(sub, { recursive: true });
  assert.equal(recordWith(own, sub).status, 0, "dev/build has not changed the tool, so the lane's copy is dev/build's");
  moveDevBuildTool("newer rule");
  git(repo, "checkout", "-q", "fix/lane");
  const stale = recordWith(own, sub);
  assert.notEqual(stale.status, 0, "an older copy of the tool must not record from a subdirectory");
  assert.match(stale.stderr, /TOOL-STALE: /);
  const bundle = path.join(tmpDir(t, "parentodo-bundle-"), "none.tar");
  fs.writeFileSync(bundle, tarOf([]));
  assert.match(tool(own, ["import", bundle], sub).stderr, /TOOL-STALE: /);
});

test("a lane that changes the tool records with its own copy from a subdirectory while it holds every dev/build change to it", (t) => {
  const { repo, own, recordWith, moveDevBuildTool } = toolRepo(t);
  const sub = path.join(repo, "nested", "cwd");
  fs.mkdirSync(sub, { recursive: true });
  moveDevBuildTool("dev/build rule");
  git(repo, "checkout", "-q", "-b", "tool-lane");
  fs.appendFileSync(path.join(repo, "scripts", "review", "lib", "report-store.sh"), "# lane rule\n");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-am", "lane changes the tool");
  const recorded = recordWith(own, sub);
  assert.equal(recorded.status, 0, recorded.stderr);
  moveDevBuildTool("later dev/build rule");
  git(repo, "checkout", "-q", "tool-lane");
  assert.match(recordWith(own, sub).stderr, /TOOL-STALE: /, "once dev/build moves the tool again, the lane merges it first");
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
