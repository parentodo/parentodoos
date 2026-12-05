"use strict";
// The gate record: an annotated tag that names the ref it was written for and the track of the landing it gated. A
// legacy tag with no track line still stands for a product ref; a harness ref needs track=B.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const stamp = require("./gate-stamp.js");

const ENV = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete ENV[name];

function repo(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "gate-stamp-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => {
    const run = spawnSync("git", args, { cwd: dir, env: ENV, encoding: "utf8" });
    assert.equal(run.status, 0, "git " + args.join(" ") + ": " + run.stderr);
    return run.stdout.trim();
  };
  git("init", "-q", "-b", "dev/build");
  fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
  git("add", "a.txt");
  git("commit", "-q", "-m", "base");
  return { dir, git, tree: () => git("rev-parse", "HEAD^{tree}"), head: () => git("rev-parse", "HEAD") };
}

// A tag in the shape the gate wrote before the track line.
function legacyTag(r, ref) {
  const text = [stamp.MARK, "ref=" + ref, "pid=1"].join("\n");
  const tag = spawnSync("git", ["mktag"], { cwd: r.dir, env: ENV, encoding: "utf8", input: "object " + r.head() + "\ntype commit\ntag gate-record\ntagger merge-gate <merge-gate@parentodo.invalid> 1 +0000\n\n" + text + "\n" });
  assert.equal(tag.status, 0, tag.stderr);
  r.git("update-ref", ref, tag.stdout.trim());
  return tag.stdout.trim();
}

// A tag with the exact lines a caller names, so a test can write a record no current writer produces.
function rawTag(r, ref, lines) {
  const text = [stamp.MARK, "ref=" + ref, "pid=1", ...lines].join("\n");
  const tag = spawnSync("git", ["mktag"], { cwd: r.dir, env: ENV, encoding: "utf8", input: "object " + r.head() + "\ntype commit\ntag gate-record\ntagger merge-gate <merge-gate@parentodo.invalid> 1 +0000\n\n" + text + "\n" });
  assert.equal(tag.status, 0, tag.stderr);
  r.git("update-ref", ref, tag.stdout.trim());
  return tag.stdout.trim();
}

test("a stamp names its track, and a legacy tag with no track still passes for a product ref", (t) => {
  const r = repo(t);
  const full = "refs/gates/full/" + r.tree();
  const tag = stamp.write(r.dir, full, "HEAD");
  assert.ok(tag);
  assert.match(r.git("cat-file", "tag", tag), new RegExp("^" + stamp.MARK + "\\nref=" + full + "\\npid=\\d+\\ntrack=A$", "m"));
  assert.equal(stamp.state(r.dir, full), "stamp");
  const short = "refs/gates/t1/" + r.tree() + "/" + r.head();
  assert.ok(stamp.write(r.dir, short, "HEAD", { track: "A" }));
  assert.equal(stamp.state(r.dir, short), "stamp");
  const impact = "f".repeat(64);
  assert.match(r.git("cat-file", "tag", stamp.write(r.dir, short, "HEAD", { track: "A", impact })), new RegExp("^impact=" + impact + "$", "m"));
  assert.equal(stamp.write(r.dir, short, "HEAD", { impact: "not-a-sha" }), null);
  const legacy = "refs/gates/design/" + r.tree();
  legacyTag(r, legacy);
  assert.equal(stamp.state(r.dir, legacy), "stamp");
});

test("a harness ref needs track=B and an impact; a legacy tag, track=A or no impact is foreign", (t) => {
  const r = repo(t);
  const impact = "a".repeat(64);
  const harness = "refs/gates/harness/" + r.tree() + "/" + r.head();
  assert.ok(stamp.write(r.dir, harness, "HEAD", { track: "B", impact }));
  assert.equal(stamp.state(r.dir, harness), "stamp");
  const noImpact = "refs/gates/harness/" + r.tree() + "/" + "b".repeat(40);
  assert.ok(stamp.write(r.dir, noImpact, "HEAD", { track: "B" }));
  assert.equal(stamp.state(r.dir, noImpact), "foreign", "a harness record without its manifest sha");
  const other = "refs/gates/harness/" + r.tree() + "/" + "f".repeat(40);
  legacyTag(r, other);
  assert.equal(stamp.state(r.dir, other), "foreign");
  const wrong = "refs/gates/harness/" + r.tree() + "/" + "e".repeat(40);
  assert.ok(stamp.write(r.dir, wrong, "HEAD", { track: "A", impact }));
  assert.equal(stamp.state(r.dir, wrong), "foreign");
  const product = "refs/gates/full/" + r.tree();
  assert.ok(stamp.write(r.dir, product, "HEAD", { track: "B", impact }));
  assert.equal(stamp.state(r.dir, product), "foreign", "a product ref with track B");
});

test("a stamp can carry the run-time skipped set, and refuses a comma in an id", (t) => {
  const r = repo(t);
  const ref = "refs/gates/t1/" + r.tree() + "/" + r.head();
  const tag = stamp.write(r.dir, ref, "HEAD", { track: "A", skipped: ["scripts/a.test.js", "scripts/b.test.js"] });
  assert.match(r.git("cat-file", "tag", tag), /^skipped=scripts\/a\.test\.js,scripts\/b\.test\.js$/m);
  assert.equal(stamp.state(r.dir, ref), "stamp");
  assert.equal(stamp.write(r.dir, ref, "HEAD", { track: "A", skipped: ["scripts/a,b.test.js"] }), null);
});

test("expectedTrack names the family of a ref, and a gate row trusts no stamp", (t) => {
  const r = repo(t);
  assert.equal(stamp.expectedTrack("refs/gates/harness/" + r.tree() + "/" + r.head()), "B");
  assert.equal(stamp.expectedTrack("refs/gates/full/" + r.tree()), "A");
  assert.equal(stamp.expectedTrack("refs/gates/t0/" + r.tree() + "/" + r.head()), "A");
  const ref = "refs/gates/full/" + r.tree();
  stamp.write(r.dir, ref, "HEAD");
  const saved = process.env.MERGE_GATE;
  process.env.MERGE_GATE = "true";
  t.after(() => { if (saved === undefined) delete process.env.MERGE_GATE; else process.env.MERGE_GATE = saved; });
  assert.equal(stamp.state(r.dir, ref), "none");
});

test("write refuses a track other than A or B", (t) => {
  const r = repo(t);
  assert.equal(stamp.write(r.dir, "refs/gates/full/" + r.tree(), "HEAD", { track: "C" }), null);
});

test("a delta record is self-contained: it carries its base, rows and skipped reasons, and a delta tag without them is foreign", (t) => {
  const r = repo(t);
  const evidence = {
    parent: r.head(), parentStamp: "refs/gates/full/" + r.tree(), wholeGate: "full", fallback: null,
    base: r.head(), head: r.head(), tree: r.tree(), rows: ["echo docs-row"], skipped: [{ row: "echo full-row", reason: "the parent stamp covers the parent tree" }],
  };
  const ref = "refs/gates/full/" + r.tree();
  const tag = stamp.write(r.dir, ref, "HEAD", { base: r.head(), delta: { parent: r.head(), stamp: evidence.parentStamp, base: r.head(), evidence } });
  assert.ok(tag, "a complete delta record was refused");
  const text = r.git("cat-file", "tag", tag);
  assert.match(text, new RegExp("^base=" + r.head() + "$", "m"));
  assert.match(text, new RegExp("^delta-base=" + r.head() + "$", "m"));
  const line = text.split("\n").find((l) => l.startsWith("delta-evidence="));
  assert.ok(line, "the record carries no evidence line");
  assert.deepEqual(JSON.parse(line.slice("delta-evidence=".length)).skipped, evidence.skipped);
  assert.equal(stamp.state(r.dir, ref), "stamp");
  const read = stamp.read(r.dir, ref);
  assert.equal(read.base, r.head());
  assert.equal(read.delta.base, r.head());
  assert.deepEqual(read.delta.evidence.rows, evidence.rows);
  assert.deepEqual(read.delta.evidence.skipped, evidence.skipped);

  // A delta tag that names its parent but not its whole-range base and evidence is not a stamp: a reviewer on another
  // Mac could not see what it skipped.
  const bare = "refs/gates/design/" + r.tree();
  rawTag(r, bare, ["track=A", "delta=" + r.head(), "delta-stamp=refs/gates/full/" + r.tree()]);
  assert.equal(stamp.state(r.dir, bare), "foreign", "a delta tag with no evidence passed as a stamp");
  assert.equal(stamp.read(r.dir, bare), null);

  const noEvidence = "refs/gates/t1/" + r.tree() + "/" + r.head();
  assert.equal(stamp.write(r.dir, noEvidence, "HEAD", { track: "A", base: r.head(), delta: { parent: r.head(), stamp: evidence.parentStamp } }), null, "a delta write without a base or evidence");
});
