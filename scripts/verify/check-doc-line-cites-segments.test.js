const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// DOC_LINE_DRIFT on a dev/build push over several train segments (c14 class A0, 0075bc54..86291acb): a cite that a
// train re-pointed on a gated train tip (refs/gates/<tier>/<tree> on the first-parent line) whose gate ran every check
// (the row "scripts/verify/run-checks.sh --all" in GATES[tier] of diff-risk.js at that commit) is judged from that tip,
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
  for (const lib of ["landing-base.js", "changed-paths.js", "gate-stamps.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  sh("init", "-q", "-b", "dev/build");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  put("scripts/verify/diff-risk.js", `module.exports = { RANK: { docs: 0, design: 1, full: 2 }, GATES: ${JSON.stringify({ docs: [], design: [], full: rows })} };\n`);
  put("src/a.js", withHelper(10));
  put("docs/a.md", baseDoc);
  const base = commit("the remote dev/build");
  sh("update-ref", "refs/remotes/origin/dev/build", base);
  const stamp = () => sh("update-ref", `refs/gates/full/${sh("rev-parse", "HEAD^{tree}")}`, "HEAD");
  const push = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8",
    env: { ...env, PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: base }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  return { dir, sh, put, commit, stamp, push };
}

// Train 1 moves the code (src/a.js:10 now holds line10), and its tip re-points the doc line without a new number.
// With mergeLane the train lands as a --no-ff merge of a lane, the re-point inside the lane.
function trainOne(r, { first, repoint, mergeLane, stamped }) {
  if (mergeLane) r.sh("checkout", "-q", "-b", "lane");
  if (first) { r.put("docs/a.md", "see src/a.js:10 (line7)\n"); r.commit("the cite is right here: line7 is at 10"); }
  r.put("src/a.js", code(10));
  r.commit("the code moves: line10 is at 10 now");
  r.put("docs/a.md", repoint);
  r.commit("re-point the cite against the moved code");
  if (mergeLane) { r.sh("checkout", "-q", "dev/build"); r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "train 1", "lane"); }
  if (stamped) r.stamp();
}

test("a dev/build push: a cite re-pointed on a train tip whose gate ran every check passes (first write in range, base key)", (t) => {
  for (const { label, baseDoc, first, mergeLane = false } of [
    { label: "first write in range", baseDoc: "x\n", first: true },
    { label: "first write in range, the train lands as a merge", baseDoc: "x\n", first: true, mergeLane: true },
    { label: "base key: the remote base doc had the number with another meaning", baseDoc: "see src/a.js:10 (line7)\n", first: false },
    { label: "base key, the train lands as a merge", baseDoc: "see src/a.js:10 (line7)\n", first: false, mergeLane: true },
  ]) {
    for (const [stamp, red] of [["every check", false], ["a gate without the all-checks row", true], ["no stamp", true]]) {
      const r = repo(t, baseDoc, stamp === "a gate without the all-checks row" ? WITHOUT_ALL_CHECKS : ALL_ROWS);
      trainOne(r, { first, repoint: "see src/a.js:10 (line10)\n", mergeLane, stamped: stamp !== "no stamp" });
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
    if (stamped) r.stamp();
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
  r.stamp();
  trainOne(r, { first: true, repoint: "see src/a.js:10 (line10)\n", stamped: true });
  r.put("notes.txt", "train 3\n");
  r.commit("train 3");
  const out = r.push();
  assert.equal(out.status, 0, out.stdout + out.stderr);
});
