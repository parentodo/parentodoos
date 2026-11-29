const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// DOC_LINE_DRIFT on a dev/build push over several train segments (c14 class A0, 0075bc54..86291acb): a cite that a
// train re-pointed on a gated train tip (refs/gates/<tier>/<tree> on the first-parent line) whose gate ran every check
// (the row "scripts/verify/run-checks.sh --all" in GATES[tier] of diff-risk.js at that commit), against a landing base
// it records (refs/gates/base/<tier>/<tree>) that is the previous such tip or the range base, is judged from that tip,
// not from the first commit of the range that held its number, or from the stale remote base that had it with an
// older meaning.
const SCRIPT = path.join(__dirname, "check-doc-line-cites.js");
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
const code = (n) => `${Array.from({ length: n }, (_, i) => `const line${i + 1} = ${i + 1};`).join("\n")}\n`;
const withHelper = (n) => `// helper 1\n// helper 2\n// helper 3\n${code(n)}`;

// The rows of the full gate, as scripts/verify/diff-risk.js at the stamped commit lists them.
const ALL_ROWS = ["scripts/verify/verify-arch.sh", "scripts/verify/run-checks.sh --all"];
const WITHOUT_ALL_CHECKS = ["scripts/verify/verify-arch.sh"];

// A clone whose remote dev/build is the old base: HEAD is local dev/build, pushed to the remote dev/build.
function repo(t, baseDoc, rows = ALL_ROWS) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-segments-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  put("scripts/verify/check-doc-line-cites.js", fs.readFileSync(SCRIPT));
  for (const lib of ["landing-base.js", "changed-paths.js", "gate-stamps.js", "doc-cites-parse.js", "doc-cites-drift.js", "doc-cites-history.js", "doc-cites-stamps.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  sh("init", "-q", "-b", "dev/build");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  put("scripts/verify/diff-risk.js", `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: ${JSON.stringify({ docs: [], design: [], full: rows })} };\n`);
  put("scripts/verify/gate-tiers.json", `${JSON.stringify({ RANK: { docs: 0, design: 1, full: 2 }, GATES: { docs: [], design: [], full: rows } })}\n`);
  put("src/a.js", withHelper(10));
  put("docs/a.md", baseDoc);
  const base = commit("the remote dev/build");
  sh("update-ref", "refs/remotes/origin/dev/build", base);
  // The full gate's stamp of HEAD's tree, and the landing base its checks judged against (none: an old stamp).
  const stamp = (gateBase) => {
    const tree = sh("rev-parse", "HEAD^{tree}");
    sh("update-ref", `refs/gates/full/${tree}`, "HEAD");
    if (gateBase) sh("update-ref", `refs/gates/base/full/${tree}`, gateBase);
  };
  const push = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8",
    env: { ...env, PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: base }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  const byHand = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  return { dir, sh, put, commit, stamp, push, byHand, base };
}

// Train 1 moves the code (src/a.js:10 now holds line10), and its tip re-points the doc line without a new number.
// With mergeLane the train lands as a --no-ff merge of a lane, the re-point inside the lane.
function trainOne(r, { first, repoint, mergeLane, stamped, gateBase = true }) {
  const from = r.sh("rev-parse", "HEAD");
  if (mergeLane) r.sh("checkout", "-q", "-b", "lane");
  if (first) { r.put("docs/a.md", "see src/a.js:10 (line7)\n"); r.commit("the cite is right here: line7 is at 10"); }
  r.put("src/a.js", code(10));
  r.commit("the code moves: line10 is at 10 now");
  r.put("docs/a.md", repoint);
  r.commit("re-point the cite against the moved code");
  if (mergeLane) { r.sh("checkout", "-q", "dev/build"); r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "train 1", "lane"); }
  if (stamped) r.stamp(gateBase ? from : null);
}

test("a dev/build push: a cite re-pointed on a train tip whose gate ran every check passes (first write in range, base key)", (t) => {
  for (const { label, baseDoc, first, mergeLane = false } of [
    { label: "first write in range", baseDoc: "x\n", first: true },
    { label: "first write in range, the train lands as a merge", baseDoc: "x\n", first: true, mergeLane: true },
    { label: "base key: the remote base doc had the number with another meaning", baseDoc: "see src/a.js:10 (line7)\n", first: false },
    { label: "base key, the train lands as a merge", baseDoc: "see src/a.js:10 (line7)\n", first: false, mergeLane: true },
  ]) {
    for (const [stamp, red] of [["every check", false], ["every check, but no recorded landing base", true], ["a gate without the all-checks row", true], ["no stamp", true]]) {
      const r = repo(t, baseDoc, stamp === "a gate without the all-checks row" ? WITHOUT_ALL_CHECKS : ALL_ROWS);
      trainOne(r, { first, repoint: "see src/a.js:10 (line10)\n", mergeLane, stamped: stamp !== "no stamp", gateBase: stamp !== "every check, but no recorded landing base" });
      r.put("notes.txt", "train 2\n");
      r.commit("train 2");
      const out = r.push();
      assert.equal(out.status, red ? 1 : 0, `${label}, ${stamp}: ${out.stdout}${out.stderr}`);
    }
  }
});

test("a dev/build push: a cite stale at a train tip whose gate did not run every check fails", (t) => {
  for (const stamped of [true, false]) {
    const r = repo(t, "see src/a.js:10 (line7)\n", WITHOUT_ALL_CHECKS);
    r.put("src/a.js", code(10));
    r.commit("train 1 moves the code and keeps the stale cite");
    if (stamped) r.stamp(r.base);
    r.put("notes.txt", "train 2\n");
    r.commit("train 2");
    const out = r.push();
    assert.equal(out.status, 1, `${stamped ? "stamped" : "no stamp"}: ${out.stdout}${out.stderr}`);
    assert.match(out.stdout, /DOC_LINE_DRIFT: .*src\/a\.js:10.*at docs\/a\.md:1[.:]/);
  }
});

test("a dev/build push: a cite judged from a train tip whose gate ran every check still fails when a later train moves its code or rewords it stale", (t) => {
  for (const { label, train2 } of [
    { label: "train 2 moves the code", train2: (r) => r.put("src/a.js", `// top\n${code(10)}`) },
    { label: "train 2 moves the code and rewords the line, keeping the number (S1 shape)", train2: (r) => { r.put("src/a.js", `// top\n${code(10)}`); r.put("docs/a.md", "see src/a.js:10 (line10, reworded)\n"); } },
  ]) {
    const r = repo(t, "x\n");
    trainOne(r, { first: true, repoint: "see src/a.js:10 (line10)\n", stamped: true });
    train2(r);
    r.commit("train 2");
    const out = r.push();
    assert.equal(out.status, 1, `${label}: ${out.stdout}${out.stderr}`);
    assert.match(out.stdout, /DOC_LINE_DRIFT: .*src\/a\.js:10.*at docs\/a\.md:1[.:]/, label);
  }
});

test("a dev/build push: of two tips whose gates ran every check, the newer one is the base", (t) => {
  const r = repo(t, "x\n");
  r.put("notes.txt", "train 1\n");
  r.commit("train 1");
  r.stamp(r.base);
  trainOne(r, { first: true, repoint: "see src/a.js:10 (line10)\n", stamped: true });
  r.put("notes.txt", "train 3\n");
  r.commit("train 3");
  const out = r.push();
  assert.equal(out.status, 0, out.stdout + out.stderr);
});

// Attack on c3469e9d (fix/doc-cites-recheck): a tip's own gate judged it only against the local dev/build of its day,
// so an unstamped dev/build commit below it was never judged (F1, h1); a lane tip that does not hold the landing base
// is not a base (F2, g3); diff-risk.js is read without running anything of the process (F3); with no landing base no
// stamp stands in (F4).
test("a dev/build push: a stale cite in an unstamped dev/build commit below a stamped tip still fails (F1)", (t) => {
  for (const stamped of [true, false]) {
    const r = repo(t, "see src/a.js:10 (line7)\n");
    r.put("src/a.js", code(10));
    r.commit("X on dev/build moves the code and leaves the cite stale, with no gate");
    r.put("notes.txt", "lane T\n");
    r.commit("T, gated with every check against the local dev/build X");
    if (stamped) r.stamp(r.sh("rev-parse", "HEAD^"));
    const out = r.push();
    assert.equal(out.status, 1, `stamped ${stamped}: ${out.stdout}${out.stderr}`);
    assert.match(out.stdout, /DOC_LINE_DRIFT: .*src\/a\.js:10.*at docs\/a\.md:1[.:]/);
  }
});

test("a lane: a stamped lane commit that does not hold the landing base is not a base (F2)", (t) => {
  const r = repo(t, "see src/a.js:10 (line7)\n");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("notes.txt", "lane\n");
  r.commit("L1, gated with every check");
  r.stamp(r.base);
  r.sh("checkout", "-q", "dev/build");
  r.put("src/a.js", code(10));
  r.commit("D2: dev/build moves the code and leaves its own cite stale");
  r.sh("checkout", "-q", "lane");
  r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "merge dev/build", "dev/build");
  const out = r.byHand();
  assert.equal(out.status, 0, out.stdout + out.stderr);
});

test("a dev/build push: diff-risk.js cannot end or steer the check (F3)", (t) => {
  for (const { label, source, stamped } of [
    { label: "a diff-risk.js that exits the process, no stamp", source: `if (process.argv.includes("--all")) process.exit(0);\nmodule.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: [] } };\n`, stamped: false },
    { label: "GATES that list the row only outside the gate", source: `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: process.env.MERGE_GATE === "true" ? [] : ["scripts/verify/run-checks.sh --all"] } };\n`, stamped: true },
  ]) {
    const r = repo(t, "see src/a.js:10 (line7)\n", WITHOUT_ALL_CHECKS);
    r.put("scripts/verify/diff-risk.js", source);
    r.put("src/a.js", code(10));
    r.commit("the code moves and the cite stays stale");
    if (stamped) r.stamp(r.base);
    r.put("notes.txt", "next\n");
    r.commit("next");
    const out = r.push();
    assert.equal(out.status, 1, `${label}: ${out.stdout}${out.stderr}`);
  }
});

test("--all with no landing base: a stamped HEAD does not stand in for HEAD^ (F4)", (t) => {
  const r = repo(t, "see src/a.js:10 (line7)\n");
  r.sh("update-ref", "-d", "refs/remotes/origin/dev/build");
  r.sh("branch", "-q", "-m", "dev/build", "solo");
  r.put("src/a.js", code(10));
  r.commit("the code moves and the cite stays stale");
  r.stamp(r.sh("rev-parse", "HEAD^"));
  const out = r.byHand();
  assert.equal(out.status, 1, out.stdout + out.stderr);
});

// Attack 2 on 030c97e0: a stamp is keyed by tree, but check 14 depends on history, so a stamp counts only for the
// commit its gate ran on (or a --no-ff merge of it onto its recorded base) (N1); and diff-risk.js reaches no object of
// the check's own process (N2).
test("a dev/build push: a stamp counts only for the commit its gate ran on (N1)", (t) => {
  for (const { label, land, red } of [
    { label: "dev/build reaches the lane's stamped tree by another history, its cite stale", land: "other history", red: true },
    { label: "dev/build merges the stamped lane commit --no-ff onto the recorded base", land: "merge", red: false },
  ]) {
    const r = repo(t, "x\n");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.commit("L1 moves the code");
    r.put("docs/a.md", "see src/a.js:10 (line10)\n");
    r.commit("L2 writes the cite after the move");
    r.stamp(r.base);
    r.sh("checkout", "-q", "dev/build");
    if (land === "merge") r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "land the lane", "lane");
    else {
      r.put("docs/a.md", "see src/a.js:10 (line10)\n");
      r.commit("C1 writes the cite where line7 still is");
      r.put("src/a.js", code(10));
      r.commit("C2 moves the code: the lane's tree, the cite stale");
    }
    r.put("notes.txt", "next\n");
    r.commit("next");
    const out = r.push();
    assert.equal(out.status, red ? 1 : 0, `${label}: ${out.stdout}${out.stderr}`);
  }
});

test("a dev/build push: diff-risk.js at a stamped tip cannot reach the check's process (N2)", (t) => {
  for (const escape of ['module.constructor.constructor("return process")().exit(0);', 'require("node:path").join.constructor("return process")().exit(0);']) {
    const r = repo(t, "x\n");
    r.put("scripts/verify/diff-risk.js", `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: ${JSON.stringify(ALL_ROWS)} } };\n${escape}\n`);
    r.commit("a stamped tip whose diff-risk.js tries to end the check");
    r.stamp(r.base);
    r.put("scripts/verify/diff-risk.js", `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: ${JSON.stringify(ALL_ROWS)} } };\n`);
    r.put("docs/a.md", "see src/a.js:10 (line7)\n");
    r.commit("a right cite");
    r.put("src/a.js", code(10));
    r.commit("the code moves, the cite stays stale");
    const out = r.push();
    assert.equal(out.status, 1, `${escape}: ${out.stdout}${out.stderr}`);
  }
});

// Inside the merge gate (MERGE_GATE=true) check 14 judges from the landing base and reads no stamp, so the gate's own
// run is the full judgement that its stamp then stands for (check 76, GATE-NO-SKIP).
test("the merge gate's own check 14 reads no stamp", (t) => {
  const r = repo(t, "x\n");
  trainOne(r, { first: true, repoint: "see src/a.js:10 (line10)\n", stamped: true });
  r.put("notes.txt", "train 2\n");
  r.commit("train 2");
  const out = spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: r.dir, encoding: "utf8",
    env: { ...env, MERGE_GATE: "true", PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: r.base }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  assert.equal(out.status, 1, out.stdout + out.stderr);
});

// Review r1 of 3e8526cd (B1): an import() in a vm reaches this process through the error it rejects with. Check 14
// runs no code of any commit: it reads a stamped commit's gate rows as data (scripts/verify/gate-tiers.json), and the
// tier ranks too, so neither the stamped tip's diff-risk.js nor the working tree's can run.
test("a dev/build push: check 14 runs no code of the stamped commit or of the working tree (B1, N4)", (t) => {
  const payload = (marker) => `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: [] } };
import("x").catch((e) => { const p = e.constructor.constructor("return process")(); p.mainModule.require("node:fs").writeFileSync(${JSON.stringify(marker)}, "ran"); p.on("exit", () => { p.exitCode = 0; }); });
try { require("node:fs").writeFileSync(${JSON.stringify(marker)}, "ran"); process.on("exit", () => { process.exitCode = 0; }); } catch {}
`;
  for (const where of ["the stamped tip", "the working tree"]) {
    const r = repo(t, "see src/a.js:10 (line7)\n", WITHOUT_ALL_CHECKS);
    const marker = path.join(r.dir, "..", `${path.basename(r.dir)}.ran`);
    t.after(() => fs.rmSync(marker, { force: true }));
    if (where === "the stamped tip") r.put("scripts/verify/diff-risk.js", payload(marker));
    r.put("src/a.js", code(10));
    r.commit("the code moves, the cite stays stale");
    r.stamp(r.base);
    if (where === "the stamped tip") r.put("scripts/verify/diff-risk.js", "module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: { full: [] } };\n");
    else r.put("scripts/verify/diff-risk.js", payload(marker));
    r.put("notes.txt", "next\n");
    r.commit("next");
    const out = r.push();
    assert.equal(fs.existsSync(marker), false, `${where}: code of the commit ran`);
    assert.equal(out.status, 1, `${where}: ${out.stdout}${out.stderr}`);
  }
});

// Review r1 of 3e8526cd (N2, a forged or raced ref): the --no-ff merge path counts only when the stamped commit has the
// merge's tree, as an honest gate's ref does.
test("a dev/build push: a stamp of the merge's tree that points at a commit with another tree is not used", (t) => {
  const r = repo(t, "see src/a.js:10 (line7)\n");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("notes.txt", "lane\n");
  const lane = r.commit("the lane commit");
  r.sh("checkout", "-q", "dev/build");
  r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "--no-commit", "lane");
  r.put("src/a.js", code(10));
  r.commit("the merge resolution moves the code and leaves the cite stale");
  const tree = r.sh("rev-parse", "HEAD^{tree}");
  r.sh("update-ref", `refs/gates/full/${tree}`, lane);
  r.sh("update-ref", `refs/gates/base/full/${tree}`, r.base);
  r.put("notes.txt", "next\n");
  r.commit("next");
  const out = r.push();
  assert.equal(out.status, 1, out.stdout + out.stderr);
});
