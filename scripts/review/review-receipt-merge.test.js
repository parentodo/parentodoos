const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const childProcess = require("node:child_process");

// Every process the fixture starts gets the next second as its author and committer date, so no two fixture commits
// share a timestamp. git orders commits and picks between merge bases by date, and commits made in the same second
// leave that to chance. Patched before the fixture loads, because it takes spawnSync when it is required.
const realSpawnSync = childProcess.spawnSync;
let fixtureSecond = 1_700_000_000;
childProcess.spawnSync = (command, args, options = {}) => {
  fixtureSecond += 1;
  const date = `@${fixtureSecond} +0000`;
  return realSpawnSync(command, args, { ...options, env: { ...(options.env ?? process.env), GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date } });
};

const { spawnSync } = childProcess;
const test = require("node:test");
const { REVIEWER, AUTHOR, stampReport, laneReport, receiptDir, hooksPath, gitEnv, git, makeRepo, commit, record, commitFiles, recordSelf, forgeSelf, mergeThroughHook, sh, checkRange, outputOf, integrationRepo, run } = require("./review-receipt.fixture.js");

// --- a merge on the integration line may not add content of its own ---

for (const integration of ["dev/build"]) {
  for (const kind of ["self", "independent"]) {
    test(`hook: code added inside a merge of a ${kind}-receipted lane is refused on ${integration}`, (t) => {
      const repo = integrationRepo(t, integration);
      const base = git(repo, "rev-parse", "HEAD");
      git(repo, "checkout", "-q", "-b", "lane");
      const laneHead = commitFiles(repo, "lane", { "docs/x.md": "# x\n" });
      assert.equal((kind === "self" ? recordSelf : record)(repo, `${base}..${laneHead}`).status, 0);
      git(repo, "checkout", "-q", integration);
      commit(repo, "integration work");
      const before = git(repo, "rev-parse", "HEAD");
      git(repo, "config", "core.hooksPath", hooksPath);

      assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
      fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
      fs.writeFileSync(path.join(repo, "functions/src/a.js"), "module.exports = 1;\n");
      git(repo, "add", "-A");
      const committed = sh(repo, "commit", "-m", "merge lane");
      assert.notEqual(committed.status, 0, "pre-commit must refuse code the merge itself adds");
      assert.match(outputOf(committed), /functions\/src\/a\.js/);
      assert.match(outputOf(committed), /resolve the conflict on the lane/);

      assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge lane").status, 0);
      const checked = checkRange(repo, `${before}..HEAD`);
      assert.notEqual(checked.status, 0, "CI check must refuse the same merge");
      assert.match(outputOf(checked), /functions\/src\/a\.js/);
    });
  }

  function conflictingLanes(t) {
    const repo = integrationRepo(t, integration);
    commitFiles(repo, "shared", { "shared.txt": "line\n" });
    const base = git(repo, "rev-parse", "HEAD");
    for (const name of ["A", "B"]) {
      git(repo, "checkout", "-q", "-b", `lane-${name}`, base);
      const head = commitFiles(repo, `lane ${name}`, { "shared.txt": `line ${name}\n` });
      assert.equal(record(repo, `${base}..${head}`).status, 0);
    }
    git(repo, "checkout", "-q", integration);
    git(repo, "config", "core.hooksPath", hooksPath);
    const mergedA = sh(repo, "merge", "--no-ff", "-m", "merge A", "lane-A");
    assert.equal(mergedA.status, 0, outputOf(mergedA));
    const before = git(repo, "rev-parse", "HEAD");
    assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge B", "lane-B").status, 0, "conflict");
    return { repo, before };
  }

  test(`hook: a conflict resolved by keeping lines from both receipted lanes passes on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line A\nline B\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.equal(committed.status, 0, outputOf(committed));
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.equal(checked.status, 0, outputOf(checked));
  });

  test(`hook: a conflict resolved with new text is refused on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line AB, rewritten\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.notEqual(committed.status, 0);
    assert.match(outputOf(committed), /shared\.txt/);
    assert.equal(sh(repo, "commit", "--no-verify", "--no-edit").status, 0);
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.notEqual(checked.status, 0);
    assert.match(outputOf(checked), /shared\.txt/);
  });
}

test("hook: a lane merging dev/build into itself may resolve a conflict with its own text", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "shared.txt": "line\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane edit", { "shared.txt": "line from lane\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const integHead = commitFiles(repo, "integration edit", { "shared.txt": "line from integration\n" });
  assert.equal(record(repo, `${base}..${integHead}`).status, 0);
  git(repo, "config", "core.hooksPath", hooksPath);
  git(repo, "checkout", "-q", "lane");

  assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge dev/build", "dev/build").status, 0, "conflict");
  fs.writeFileSync(path.join(repo, "shared.txt"), "line, resolved on the lane\n");
  git(repo, "add", "shared.txt");
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, outputOf(committed));
});

test("hook: a self receipt based above a code commit is refused with the base failure, not an unrelated receipt's", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "other");
  const otherHead = commitFiles(repo, "other lane", { "docs/other.md": "# o\n" });
  assert.equal(record(repo, `${base}..${otherHead}`).status, 0);
  git(repo, "checkout", "-q", "-b", "lane", base);
  const code = commitFiles(repo, "code", { "functions/src/a.js": "module.exports = 1;\n" });
  const docs = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${code}..${docs}`).status, 0);
  git(repo, "checkout", "-q", "main");

  const merged = mergeThroughHook(repo, "lane");
  assert.notEqual(merged.status, 0);
  assert.match(outputOf(merged), /wrong base for/);
  assert.doesNotMatch(outputOf(merged), /does not cover/);
});

test("hook: merge-own content is judged correctly when a diff carries bytes that are not UTF-8", (t) => {
  const utf8 = { LANG: "en_US.UTF-8", LC_ALL: "en_US.UTF-8" };
  const shUtf8 = (repo, ...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env: gitEnv(utf8) });
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "data.bin.txt": "a\n", "z.txt": "x\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane", { "data.bin.txt": Buffer.from([0x61, 0x0a, 0xff, 0xfe, 0x20, 0x62, 0x0a]) });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main", { "m.txt": "y\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);

  const clean = shUtf8(repo, "merge", "--no-ff", "-m", "merge lane", "lane");
  assert.equal(clean.status, 0, outputOf(clean));
  assert.equal(checkRange(repo, `${before}..HEAD`).status, 0);

  git(repo, "reset", "-q", "--hard", before);
  assert.equal(shUtf8(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
  fs.writeFileSync(path.join(repo, "data.bin.txt"), Buffer.from([0x61, 0x0a, 0xff, 0xfe, 0x20, 0x62, 0x0a, 0x63, 0x0a]));
  fs.writeFileSync(path.join(repo, "z.txt"), "EVIL\n");
  git(repo, "add", "-A");
  const evil = shUtf8(repo, "commit", "-m", "merge lane");
  assert.notEqual(evil.status, 0);
  assert.match(outputOf(evil), /z\.txt/);
  assert.match(outputOf(evil), /data\.bin\.txt/);
});

// --- range mode: check-review-receipts.sh A..B where the lane branched after A ---

function laneAfterRangeStart(t) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const laneBase = commit(repo, "integration work after the range start");
  assert.equal(record(repo, `${start}..${laneBase}`).status, 0);
  git(repo, "checkout", "-q", "-b", "lane");
  const laneMid = commit(repo, "lane work");
  const laneHead = commit(repo, "more lane work");
  git(repo, "checkout", "-q", "dev/build");
  return { repo, start, laneBase, laneMid, laneHead };
}

const mergeUnchecked = (repo) => assert.equal(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge lane", "lane").status, 0);

test("range mode accepts a merged lane whose receipt base is after the range start", (t) => {
  const { repo, start, laneBase, laneHead } = laneAfterRangeStart(t);
  assert.equal(record(repo, `${laneBase}..${laneHead}`, "APPROVE", ["--allow-non-head"]).status, 0);
  const merged = mergeThroughHook(repo, "lane");
  assert.equal(merged.status, 0, outputOf(merged));
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

test("range mode still refuses a merged lane with no receipt", (t) => {
  const { repo, start } = laneAfterRangeStart(t);
  mergeUnchecked(repo);
  assert.notEqual(checkRange(repo, `${start}..HEAD`).status, 0);
});

test("range mode still refuses a receipt that stops before the merged lane head", (t) => {
  const { repo, start, laneBase, laneMid } = laneAfterRangeStart(t);
  assert.equal(record(repo, `${laneBase}..${laneMid}`, "APPROVE", ["--allow-non-head"]).status, 0);
  mergeUnchecked(repo);
  assert.notEqual(checkRange(repo, `${start}..HEAD`).status, 0);
});

test("range mode still refuses a receipt whose base skips part of the lane", (t) => {
  const { repo, start, laneMid, laneHead } = laneAfterRangeStart(t);
  assert.equal(record(repo, `${laneMid}..${laneHead}`, "APPROVE", ["--allow-non-head"]).status, 0);
  mergeUnchecked(repo);
  assert.notEqual(checkRange(repo, `${start}..HEAD`).status, 0);
});

// --- range mode: self receipts are judged on what the merge lands, not on everything after the range start ---

function selfLaneAfterCodeOnIntegration(t, laneFiles) {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const laneBase = commitFiles(repo, "code on dev/build after the range start", { "functions/src/b.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${start}..${laneBase}`).status, 0);
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane", laneFiles);
  git(repo, "checkout", "-q", "dev/build");
  return { repo, start, laneBase, laneHead };
}

test("range mode accepts a self-receipted docs lane merged after code landed on dev/build", (t) => {
  const { repo, start, laneBase, laneHead } = selfLaneAfterCodeOnIntegration(t, { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${laneBase}..${laneHead}`, ["--allow-non-head"]).status, 0);
  const merged = mergeThroughHook(repo, "lane");
  assert.equal(merged.status, 0, outputOf(merged));
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

for (const [what, file] of [["a code file", "functions/src/a.js"], ["an AGENTS.md", "docs/AGENTS.md"], ["a skill", "docs/x/skills/s.md"]]) {
  test(`range mode still refuses a self receipt for a lane that sneaks in ${what}`, (t) => {
    const { repo, start, laneBase, laneHead } = selfLaneAfterCodeOnIntegration(t, { "docs/x.md": "# x\n", [file]: "x\n" });
    forgeSelf(repo, laneBase, laneHead);
    mergeUnchecked(repo);
    const checked = checkRange(repo, `${start}..HEAD`);
    assert.notEqual(checked.status, 0, "a self receipt cannot cover a lane with non-docs files");
    assert.match(outputOf(checked), /independent receipt is required/);
    assert.ok(outputOf(checked).includes(file), outputOf(checked));
    assert.ok(!outputOf(checked).includes("functions/src/b.js"), "dev/build's own code is not the lane's");
  });
}

test("range mode still refuses a self receipt for a lane that deletes a test", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "tests", { "scripts/a.test.js": 'test("a", () => {});\ntest("b", () => {});\n' });
  const start = git(repo, "rev-parse", "HEAD");
  const laneBase = commitFiles(repo, "code on dev/build after the range start", { "functions/src/b.js": "module.exports = 2;\n" });
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane", { "scripts/a.test.js": 'test("a", () => {});\n' });
  git(repo, "checkout", "-q", "dev/build");
  forgeSelf(repo, laneBase, laneHead);
  mergeUnchecked(repo);
  const checked = checkRange(repo, `${start}..HEAD`);
  assert.notEqual(checked.status, 0, "a self receipt cannot cover a removed test");
  assert.match(outputOf(checked), /removes or renames tests/);
});

// --- range mode: a self receipt is judged on what the merge commit itself lands ---

test("range mode refuses a self-receipted docs lane whose merge takes the lane's copy of a code file (A1)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "code", { "functions/src/c.js": "module.exports = 1;\n" });
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "docs lane", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${start}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "code change on dev/build", { "functions/src/c.js": "module.exports = 2;\n" });
  const before = git(repo, "rev-parse", "HEAD");
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
  git(repo, "checkout", "lane", "--", "functions/src/c.js");
  assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge lane").status, 0);
  assert.notEqual(git(repo, "diff", "--name-only", before, "HEAD", "--", "functions/src/c.js"), "", "the merge reverts c.js");

  const checked = checkRange(repo, `${before}..HEAD`);
  assert.notEqual(checked.status, 0, "the merge lands a code revert, which a self receipt cannot cover");
  assert.match(outputOf(checked), /independent receipt is required/);
  assert.ok(outputOf(checked).includes("functions/src/c.js"), outputOf(checked));
});

test("range mode refuses a self-receipted lane whose criss-cross merge lands a code revert (A2)", (t) => {
  const repo = integrationRepo(t, "dev/build");
  commitFiles(repo, "code", { "functions/src/c.js": "module.exports = 1;\n" });
  const b0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const l1 = commitFiles(repo, "code lane", { "functions/src/c.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${b0}..${l1}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const d1 = commitFiles(repo, "docs on dev/build", { "docs/d1.md": "# d1\n" });
  assert.equal(sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane").status, 0);
  const d2 = git(repo, "rev-parse", "HEAD");
  // The lane merges D1 (not D2) into itself, puts c.js back and adds docs: D1..L2 is docs only.
  git(repo, "checkout", "-q", "lane");
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", d1).status, 0);
  git(repo, "checkout", b0, "--", "functions/src/c.js");
  fs.mkdirSync(path.join(repo, "docs"), { recursive: true });
  fs.writeFileSync(path.join(repo, "docs/x.md"), "# x\n");
  git(repo, "add", "-A");
  assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge D1 into lane").status, 0);
  const l2 = git(repo, "rev-parse", "HEAD");
  assert.equal(recordSelf(repo, `${d1}..${l2}`).status, 0, "D1..L2 is docs only");
  // D2 and L2 have two merge bases, and which one git picks depends on commit dates and the git version. The merge
  // must be refused whichever it picks: from L1, verify of the lane already refuses; from D1, D1..L2 is docs only and
  // the HEAD..merge landing check below is what refuses it.
  const bases = git(repo, "merge-base", "--all", d2, l2).split("\n").sort();
  assert.deepEqual(bases, [d1, l1].sort(), "D1 and L1 are both merge bases of D2 and L2");
  for (const base of bases) {
    const viaBase = run(repo, ["verify", "--base", base, l2]);
    if (base === l1) assert.notEqual(viaBase.status, 0, `verify --base L1 must refuse L2: ${outputOf(viaBase)}`);
    else assert.equal(viaBase.status, 0, `D1..L2 is docs only, so only the landing check can refuse: ${outputOf(viaBase)}`);
  }
  git(repo, "checkout", "-q", "dev/build");
  assert.equal(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge lane again", "lane").status, 0);
  assert.notEqual(git(repo, "diff", "--name-only", d2, "HEAD", "--", "functions/src/c.js"), "", "the merge reverts c.js");

  const checked = checkRange(repo, `${d2}..HEAD`);
  assert.notEqual(checked.status, 0, "the merge lands a code revert, which a self receipt cannot cover");
  assert.match(outputOf(checked), /independent receipt is required/);
  assert.ok(outputOf(checked).includes("functions/src/c.js"), outputOf(checked));
});

// --- range mode checks every landing in A..B, not just B ---

// Branches `name` off dev/build, commits `files` there, receipts it with `kind` (or leaves it bare), and merges it back.
function landLane(repo, name, files, kind) {
  const base = git(repo, "rev-parse", "dev/build");
  git(repo, "checkout", "-q", "-b", name, base);
  const head = commitFiles(repo, name, files);
  if (kind) assert.equal((kind === "self" ? recordSelf : record)(repo, `${base}..${head}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const merged = kind ? mergeThroughHook(repo, name) : sh(repo, "merge", "--no-verify", "--no-ff", "-m", `merge ${name}`, name);
  assert.equal(merged.status, 0, outputOf(merged));
  return git(repo, "rev-parse", "HEAD");
}

const short = (sha) => sha.slice(0, 12);

test("range mode refuses an earlier merge with no receipt even when the last merge is covered", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const m1 = landLane(repo, "lane-1", { "functions/src/a.js": "module.exports = 1;\n" }, null);
  const m2 = landLane(repo, "lane-2", { "functions/src/b.js": "module.exports = 2;\n" }, "independent");
  const checked = checkRange(repo, `${start}..${m2}`);
  assert.notEqual(checked.status, 0, "M1 landed with no receipt");
  assert.ok(outputOf(checked).includes(short(m1)), outputOf(checked));
});

test("range mode reports every uncovered landing, not just the first", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  const m1 = landLane(repo, "lane-1", { "functions/src/a.js": "module.exports = 1;\n" }, null);
  const m2 = landLane(repo, "lane-2", { "functions/src/b.js": "module.exports = 2;\n" }, "independent");
  // The pre-commit hook refuses a direct code commit on dev/build, so this one went past it with --no-verify.
  fs.writeFileSync(path.join(repo, "functions/src/direct.js"), "module.exports = 0;\n");
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "--no-verify", "-m", "direct code commit");
  const direct = git(repo, "rev-parse", "HEAD");
  const m3 = landLane(repo, "lane-3", { "functions/src/c.js": "module.exports = 3;\n" }, "independent");
  const checked = checkRange(repo, `${start}..${m3}`);
  assert.notEqual(checked.status, 0);
  for (const sha of [m1, direct]) assert.ok(outputOf(checked).includes(short(sha)), `${short(sha)} missing from: ${outputOf(checked)}`);
  assert.ok(!checked.stderr.includes(short(m2)), `covered ${short(m2)} reported as failing: ${checked.stderr}`);
  assert.ok(!checked.stderr.includes(short(m3)), `covered ${short(m3)} reported as failing: ${checked.stderr}`);
});

test("range mode accepts a range where every landing is covered", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = git(repo, "rev-parse", "HEAD");
  landLane(repo, "code-lane", { "functions/src/a.js": "module.exports = 1;\n" }, "independent");
  landLane(repo, "docs-lane", { "docs/x.md": "# x\n" }, "self");
  // A docs commit made on dev/build directly, self-receipted the way a pulled Docs Bot commit is.
  const beforeDirect = git(repo, "rev-parse", "HEAD");
  const direct = commitFiles(repo, "direct docs commit", { "docs/direct.md": "# d\n" });
  assert.equal(recordSelf(repo, `${beforeDirect}..${direct}`).status, 0);
  // A lane that merged dev/build into itself before landing; its receipt covers that merge too.
  const laneBase = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "long-lane");
  commitFiles(repo, "long lane work", { "functions/src/c.js": "module.exports = 3;\n" });
  git(repo, "checkout", "-q", "dev/build");
  landLane(repo, "mid-lane", { "functions/src/b.js": "module.exports = 2;\n" }, "independent");
  git(repo, "checkout", "-q", "long-lane");
  assert.equal(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge dev/build", "dev/build").status, 0);
  const longHead = git(repo, "rev-parse", "HEAD");
  assert.equal(record(repo, `${laneBase}..${longHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const merged = mergeThroughHook(repo, "long-lane");
  assert.equal(merged.status, 0, outputOf(merged));

  const checked = checkRange(repo, `${start}..HEAD`);
  assert.equal(checked.status, 0, outputOf(checked));
});

// 1669ca3d on dev/build merged lane functions (receipt c4fdcdc3). Merging it into lane hooks failed in
// pre-merge-commit: verify passed through the merged parent's receipt, verify-report looked for a receipt naming
// 1669ca3d itself, which no lane ever records.
function laneMergingDevBuild(t, landedKind) {
  const repo = integrationRepo(t, "dev/build");
  git(repo, "checkout", "-q", "-b", "waiting-lane");
  commitFiles(repo, "waiting lane work", { "functions/src/w.js": "module.exports = 0;\n" });
  git(repo, "checkout", "-q", "dev/build");
  const landed = landLane(repo, "landed-lane", { "functions/src/a.js": "module.exports = 1;\n" }, landedKind);
  git(repo, "checkout", "-q", "waiting-lane");
  return { repo, landed };
}

test("hook: a lane merges a dev/build whose head is the merge of a receipted lane", (t) => {
  const { repo, landed } = laneMergingDevBuild(t, "independent");
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
  assert.match(outputOf(merged), new RegExp(`${short(landed)} is a merge on dev/build; checking the report of its merged parent`));
  assert.match(outputOf(merged), /lane report .* carries DONE-VERIFIED/);
});

test("hook: a lane may not merge a dev/build whose head merged a lane with no receipt", (t) => {
  const { repo, landed } = laneMergingDevBuild(t, null);
  const reported = run(repo, ["verify-report", landed]);
  assert.notEqual(reported.status, 0, "the merged parent has no receipt, so there is no report to check");
  assert.match(reported.stderr, /no APPROVE receipt names/);
  const merged = mergeThroughHook(repo, "dev/build");
  assert.notEqual(merged.status, 0, "pre-merge-commit must refuse it");
});

test("hook: a lane may not merge a dev/build whose head merged a lane whose lane report no longer ends with its status line", (t) => {
  const { repo, landed } = laneMergingDevBuild(t, "independent");
  const store = path.join(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"), "parentodo-review-receipts");
  for (const name of fs.readdirSync(store).filter((name) => name.endsWith(".json"))) {
    const sha = JSON.parse(fs.readFileSync(path.join(store, name), "utf8")).laneReportSha256;
    if (sha) fs.appendFileSync(path.join(store, "reports", `${sha}.md`), "\n## Results\n");
  }
  const reported = run(repo, ["verify-report", landed]);
  assert.notEqual(reported.status, 0);
  assert.match(reported.stderr, /REPORT-COPY: the store copy .* of lane report .* no longer has sha256/);
  assert.notEqual(mergeThroughHook(repo, "dev/build").status, 0);
});

test("hook: a lane merges a dev/build whose head merged a self-receipted docs lane that branched before code landed", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "waiting-lane");
  commitFiles(repo, "waiting lane work", { "functions/src/w.js": "module.exports = 0;\n" });
  git(repo, "checkout", "-q", "-b", "docs-lane", base);
  const docsHead = commitFiles(repo, "docs lane", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${base}..${docsHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  landLane(repo, "code-lane", { "functions/src/a.js": "module.exports = 1;\n" }, "independent");
  const landed = mergeThroughHook(repo, "docs-lane");
  assert.equal(landed.status, 0, outputOf(landed));
  git(repo, "checkout", "-q", "waiting-lane");
  // The self receipt is judged on what its merge landed (docs only), not on the docs lane head against the newer
  // dev/build, which would read as deleting functions/src/a.js.
  const merged = mergeThroughHook(repo, "dev/build");
  assert.equal(merged.status, 0, outputOf(merged));
});

// Pre-review attack r4 P4: git merge makes no commit for a head already merged, but git commit-tree does. Such a merge
// lands nothing of its merged parent, so that parent's old receipt says nothing about it.
test("range mode refuses a merge whose merged parent is already in its first parent, even when the tree takes that parent's file", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const x = commitFiles(repo, "lane", { "f.txt": "old\n" });
  assert.equal(record(repo, base + ".." + x).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "-m", "land x", "lane");
  const d = commitFiles(repo, "dev/build changes f", { "f.txt": "new reviewed elsewhere\n" });
  git(repo, "checkout", "-q", x, "--", "f.txt");
  const m = git(repo, "commit-tree", git(repo, "write-tree"), "-p", d, "-p", x, "-m", "merge x again");
  git(repo, "reset", "-q", "--hard", m);
  const checked = checkRange(repo, d + "..HEAD");
  assert.notEqual(checked.status, 0, "the merge reverts f.txt, which no receipt covers");
  assert.match(outputOf(checked), /is already in its first parent/);
});

for (const spoil of ["edited", "removed"]) {
  test("a merge of LEGACY_BEFORE again does not read that copyless receipt's report path, report " + spoil, (t) => {
    const repo = makeRepo(t);
    const here = path.join(git(__dirname, "rev-parse", "--path-format=absolute", "--git-common-dir"), "objects");
    fs.appendFileSync(path.join(repo, ".git", "objects", "info", "alternates"), here + "\n");
    const pin = fs.readFileSync(path.join(__dirname, "lib", "report-store.sh"), "utf8").match(/^LEGACY_BEFORE=([0-9a-f]{40})$/m)[1];
    const base = git(repo, "rev-parse", pin + "^");
    stampReport(repo, pin);
    const reportPath = path.join(repo, "report.md");
    fs.mkdirSync(receiptDir(repo), { recursive: true });
    fs.writeFileSync(path.join(receiptDir(repo), pin + ".json"), JSON.stringify({ baseSha: base, headSha: pin, range: base + ".." + pin,
      reviewer: REVIEWER, author: AUTHOR, kind: "independent", verdict: "APPROVE", reportPath, laneReportPath: laneReport(repo, pin),
      laneStatus: "Lane-Status: DONE-VERIFIED head=" + pin + " executed=4", recordedAt: new Date().toISOString() }));
    const index = { ...gitEnv(), GIT_INDEX_FILE: path.join(repo, ".git", "pin-index") };
    const plumb = (args, input) => {
      const r = spawnSync("git", args, { cwd: repo, encoding: "utf8", env: index, input });
      assert.equal(r.status, 0, r.stderr);
      return r.stdout.trim();
    };
    plumb(["read-tree", pin]);
    const blob = plumb(["hash-object", "-w", "--stdin"], "changed after the pin\n");
    plumb(["update-index", "--add", "--cacheinfo", "100644," + blob + ",docs/after-pin.txt"]);
    const d = plumb(["commit-tree", plumb(["write-tree"]), "-p", pin, "-m", "dev/build after the pin"]);
    const m = plumb(["commit-tree", pin + "^{tree}", "-p", d, "-p", pin, "-m", "merge the pin again"]);
    git(repo, "update-ref", "refs/heads/dev/build", m);
    if (spoil === "removed") fs.rmSync(reportPath); else fs.appendFileSync(reportPath, "\nEDITED AFTER REVIEW\n");
    const checked = checkRange(repo, d + ".." + m);
    assert.notEqual(checked.status, 0, outputOf(checked));
    assert.match(outputOf(checked), /is already in its first parent/);
    const reported = run(repo, ["verify-report", m]);
    assert.notEqual(reported.status, 0);
    assert.doesNotMatch(outputOf(reported), /checking the report of its merged parent/);
  });
}

// Pre-review attack r5 F1: a shallow cut at the landing of lane x hides x from dev/build, so a commit-tree merge of x
// again read as a new landing that x's receipt covers. Lane y also branched from base, so x's receipt base stays in
// the first parent's history under the cut.
function landedTwiceUnderCut(t) {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "x");
  const x = commitFiles(repo, "lane x", { "f.txt": "x\n" });
  assert.equal(record(repo, base + ".." + x).status, 0);
  git(repo, "checkout", "-q", "-b", "y", base);
  const y = commitFiles(repo, "lane y", { "g.txt": "y\n" });
  assert.equal(record(repo, base + ".." + y).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "land x", "x");
  const landing = git(repo, "rev-parse", "HEAD");
  git(repo, "-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "land y", "y");
  const e = commitFiles(repo, "dev/build changes f.txt", { "f.txt": "dev\n" });
  const mergeAgain = () => {
    fs.writeFileSync(path.join(repo, "f.txt"), "x\n");
    git(repo, "add", "f.txt");
    const m = git(repo, "commit-tree", git(repo, "write-tree"), "-p", e, "-p", x, "-m", "merge x again (reverts f.txt)");
    git(repo, "reset", "-q", "--hard", m);
    return m;
  };
  const cut = () => fs.writeFileSync(path.join(repo, ".git", "shallow"), landing + "\n");
  return { repo, e, mergeAgain, cut };
}

test("a shallow cut at a lane's landing does not let a merge of that lane again pass", (t) => {
  const { repo, e, mergeAgain, cut } = landedTwiceUnderCut(t);
  const m = mergeAgain();
  const uncut = checkRange(repo, e + "..HEAD");
  assert.notEqual(uncut.status, 0);
  assert.match(outputOf(uncut), /is already in its first parent/);
  cut();
  const checked = checkRange(repo, e + "..HEAD");
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.match(outputOf(checked), /SHALLOW: /);
  const verified = run(repo, ["verify", "--report", "--base", e, m]);
  assert.notEqual(verified.status, 0, outputOf(verified));
  assert.match(verified.stderr, /^review-receipt: SHALLOW: /m);
});

// The real pre-push and post-merge beside a stub run-checks.sh and the real scripts/review, so only the receipt half of
// pre-push decides.
function prePushTree(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-hooks-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const hooks = path.join(dir, "build", "git-hooks");
  fs.mkdirSync(hooks, { recursive: true });
  fs.mkdirSync(path.join(dir, "verify", "lib"), { recursive: true });
  for (const hook of ["pre-push", "post-merge"]) fs.copyFileSync(path.join(hooksPath, hook), path.join(hooks, hook));
  fs.writeFileSync(path.join(dir, "verify", "run-checks.sh"), "#!/bin/sh\nexit 0\n", { mode: 0o755 });
  fs.writeFileSync(path.join(dir, "verify", "lib", "changed-paths.js"), "\n");
  fs.symlinkSync(__dirname, path.join(dir, "review"));
  return hooks;
}

test("pre-push refuses to send a merge of an already landed lane while a shallow cut hides its landing", (t) => {
  const { repo, e, mergeAgain, cut } = landedTwiceUnderCut(t);
  const remote = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-remote-"));
  t.after(() => fs.rmSync(remote, { recursive: true, force: true }));
  git(remote, "init", "-q", "--bare");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "-c", "core.hooksPath=/dev/null", "push", "-q", "origin", "main", "dev/build");
  git(repo, "fetch", "-q", "origin");
  mergeAgain();
  cut();
  const pushed = spawnSync("git", ["-c", "core.hooksPath=" + prePushTree(t), "push", "origin", "dev/build"], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.notEqual(pushed.status, 0, outputOf(pushed));
  assert.match(outputOf(pushed), /^SHALLOW: .*this push cannot be checked/m);
  assert.equal(git(remote, "rev-parse", "refs/heads/dev/build"), e);
});
