const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { bigDoc, check, citing, code, env, otherDoc, proseLines, repo, staleIn, withHelper } = require("./check-doc-line-cites.fixture.js");

// DOC_LINE_DRIFT for a doc moved onto a path the base still holds (git mv -f, a path deleted earlier, two branches),
// a doc that takes in another doc, and numbers that dev/build renumbered after the lane forked.

// Review r3 of e853d6ba: three silent greens in docs that move onto a path the base still holds, each green at base
// 07fa0805 too.
// The walk reaches the doc's old path although the base holds another doc at its new path (r3 finding 1, n10).
test("--all: a doc moved onto a path an earlier commit of the push deleted is read at its old path", (t) => {
  for (const { label, steps, cite = 10, red = true } of [
    { label: "git rm b, then git mv a b with the code move (n10)", steps: ["rm", "move mv"] },
    { label: "code move, git rm b, git mv a b (N10b)", steps: ["move", "rm", "mv"] },
    { label: "git rm b, git mv a b with the code move, then a rewrite", steps: ["rm", "move mv", "rewrite"] },
    { label: "control without the git mv (n10c)", steps: ["rm", "move"] },
    { label: "good twin, the cite follows (n10g)", steps: ["rm", "move mv"], cite: 7, red: false },
    { label: "good twin with a rewrite", steps: ["rm", "move mv", "rewrite"], cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc());
    r.commit("a right cite lands beside an unrelated doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    let doc = "docs/a.md";
    for (const step of steps) {
      if (step === "rm") r.sh("rm", "-q", "docs/b.md");
      if (step.includes("move")) r.put("src/a.js", code(10));
      if (step.includes("mv")) { r.sh("mv", "docs/a.md", "docs/b.md"); doc = "docs/b.md"; }
      if (step.includes("mv") || step.includes("move")) r.put(doc, citing(cite));
      if (step === "rewrite") r.put(doc, citing(cite, true));
      r.commit(step);
    }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn(doc), label);
  }
});

// git mv -f (or a copy over the doc and a delete) leaves the new path a modify, so plain -M -C pair nothing
// (r3 finding 2, n1).
test("--all, --staged and --commit: a doc moved with git mv -f over another doc is read at its old path", (t) => {
  for (const { label, over = "", apart = false, cite = 10, red = true, mv = true } of [
    { label: "git mv -f with the code move (n1)" },
    { label: "git mv -f over a doc with its own cite", over: "see src/a.js:3\n" },
    { label: "the code move, then git mv -f", apart: true },
    { label: "control: git rm b, a stays (n1c)", mv: false },
    { label: "good twin, the cite follows (n1g)", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc(over));
    r.commit("a right cite lands beside doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    if (apart) r.commit("the code moves");
    if (mv) r.sh("mv", "-f", "docs/a.md", "docs/b.md");
    else r.sh("rm", "-q", "docs/b.md");
    const doc = mv ? "docs/b.md" : "docs/a.md";
    if (cite !== 10) r.put(doc, citing(cite));
    r.sh("add", "-A");
    const modes = apart ? [["--all"]] : [["--staged"], ["--all"], ["--commit", "HEAD"]];
    for (const mode of modes) {
      if (mode[0] === "--all") r.commit("git mv -f over b");
      const out = check(r, ...mode);
      assert.equal(out.status, red ? 1 : 0, `${label} ${mode[0]}: ${out.stdout}${out.stderr}`);
      if (red) assert.match(out.stdout, staleIn(doc), `${label} ${mode[0]}`);
    }
  }
});

// Two branches bring docs/b.md from different paths (the lane's git mv a b, a side branch's git mv c b): every path
// the walk reaches is judged, whichever merge parent comes first (r3 finding 3, W1 and W2).
test("--all: a doc that two merged branches bring from two paths is judged at each", (t) => {
  // c holds a's prose without the cite, so the merge's b is a modify of the side branch's b, not a rewrite (W3).
  const near = `${proseLines.join("\n")}\n`;
  for (const { label, merge, cite = 10, red = true, side = otherDoc() } of [
    { label: "the lane merges the side branch (W1)", merge: "lane" },
    { label: "the side branch merges the lane (W2)", merge: "side" },
    { label: "W3, the lane merges the side branch", merge: "lane", side: near },
    { label: "W3, the side branch merges the lane", merge: "side", side: near },
    { label: "control without the side branch", merge: null },
    { label: "good twin W1, the cite follows", merge: "lane", cite: 7, red: false },
    { label: "good twin W2, the cite follows", merge: "side", cite: 7, red: false },
    { label: "good twin W3, the lane merges", merge: "lane", side: near, cite: 7, red: false },
    { label: "good twin W3, the side branch merges", merge: "side", side: near, cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/c.md", side);
    r.commit("a right cite lands beside an unrelated doc c");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "side");
    r.sh("mv", "docs/c.md", "docs/b.md");
    r.commit("the side branch renames c to b");
    r.sh("checkout", "-q", "-b", "lane", "dev/build");
    r.put("src/a.js", code(10));
    r.sh("mv", "docs/a.md", "docs/b.md");
    r.commit("the lane renames a to b with the code move");
    if (merge) {
      if (merge === "side") r.sh("checkout", "-q", "side");
      spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", merge === "lane" ? "side" : "lane"], { cwd: r.dir, env });
      for (const stray of fs.readdirSync(path.join(r.dir, "docs"))) if (stray !== "b.md") fs.rmSync(path.join(r.dir, "docs", stray));
      r.put("docs/b.md", citing(10));
      r.commit("merge; b.md keeps the lane's text");
      assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3, label);
    }
    r.put("docs/b.md", citing(cite, true));
    r.commit("a rewrite of six prose lines");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/b.md"), label);
  }
});

// Attack on 040449e9 (round 4): -B paired a doc that absorbs a longer doc with that doc and dropped its own base text,
// so its old stale cite passed (a regression: red at 07fa0805 and e853d6ba).
test("--all, --staged and --commit: a doc that takes in a longer doc is still read at its own path", (t) => {
  for (const { label, kind, cite = 10, red = true } of [
    { label: "b appended to a and deleted, with the code move (F1)", kind: "append" },
    { label: "a takes b's text, keeps its cite line, b deleted (F1b)", kind: "replace" },
    { label: "a takes the text of c, which is rewritten (F1x)", kind: "copy" },
    { label: "the code move, then the consolidation (F1s)", kind: "apart" },
    { label: "a cite the push wrote, the code move, then the consolidation (F1w)", kind: "written" },
    { label: "control: b kept (F1c)", kind: "keep" },
    { label: "good twin F1", kind: "append", cite: 7, red: false },
    { label: "good twin F1x", kind: "copy", cite: 7, red: false },
    { label: "good twin F1s", kind: "apart", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", kind === "written" ? `x\n${proseLines.join("\n")}\n` : citing(10));
    r.put(kind === "copy" ? "docs/c.md" : "docs/b.md", bigDoc());
    r.commit("a doc beside a longer doc");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (kind === "written") { r.put("docs/a.md", citing(10)); r.commit("the push writes a right cite"); }
    r.put("src/a.js", code(10));
    if (kind === "apart" || kind === "written") r.commit("the code moves");
    if (kind === "replace") r.put("docs/a.md", `see src/a.js:${cite}\n${bigDoc()}`);
    else r.put("docs/a.md", `${citing(cite)}${bigDoc()}`);
    if (kind === "copy") r.put("docs/c.md", bigDoc("billing"));
    else if (kind !== "keep") r.sh("rm", "-q", "docs/b.md");
    r.sh("add", "-A");
    const modes = ["apart", "written"].includes(kind) ? [["--all"]] : [["--staged"], ["--all"], ["--commit", "HEAD"]];
    for (const mode of modes) {
      if (mode[0] === "--all") r.commit("the consolidation");
      const out = check(r, ...mode);
      assert.equal(out.status, red ? 1 : 0, `${label} ${mode[0]}: ${out.stdout}${out.stderr}`);
      if (red) assert.match(out.stdout, staleIn("docs/a.md"), `${label} ${mode[0]}`);
    }
  }
});

// The walk's landing-side reading at an older landing parent counts even when its path is the base's own path
// (attack on 040449e9, D1: green at 07fa0805 and e853d6ba too).
test("--all: a doc is read at the older landing parent it came from, also at its own path", (t) => {
  for (const { label, cite, red } of [
    { label: "dev/build drops the cite line, the lane's merge keeps it (D1)", cite: 10, red: true },
    { label: "good twin, the cite follows", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.commit("a right cite lands");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.commit("the lane moves the code");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("docs/a.md", `${proseLines.join("\n")}\n`);
    r.commit("dev/build drops the cite line");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build");
    r.put("docs/a.md", citing(cite));
    r.commit("merge dev/build; the resolution keeps the cite line");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/a.md"), label);
  }
});

// A reading at an older landing parent (the lane's fork point) must not judge a number that dev/build renumbered: the
// landing base's own doc has that number and the reading at the landing base judges it (attack on d34202c9, N1n: a
// right number red at d34202c9 only).
test("--all: a number dev/build renumbered after the lane forked passes, and a stale one the lane puts back fails", (t) => {
  const doc = (first, last, note = "") => `see src/a.js:${first}\n${proseLines.join("\n")}\nand src/a.js:${last}\n${note}`;
  for (const { label, before, first, red } of [
    { label: "the lane edits the doc before it merges dev/build (N1n)", before: true, first: 13, red: false },
    { label: "the lane edits the doc after it merges dev/build", before: false, first: 13, red: false },
    { label: "the merge keeps the old number", before: true, first: 10, red: true },
    { label: "the lane puts the old number back after the merge", before: false, first: 10, red: true },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", doc(10, 13));
    r.commit("two right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (before) r.put("docs/a.md", doc(10, 13, "lane note\n"));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", doc(13, 16));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    if (before) r.put("docs/a.md", doc(first, 16, "lane note\n"));
    r.commit("merge dev/build");
    if (!before) { r.put("docs/a.md", doc(first, 16, "lane note\n")); r.commit("the lane edits the doc"); }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/a.md"), label);
  }
});

// git mv -f with the code move, then a rewrite: no diff from the landing base pairs the doc, and only the walk's -B
// diff reaches its old path (attack on 040449e9, C1r; green at e853d6ba and 07fa0805).
test("--all: a doc moved with git mv -f and rewritten in a later commit is read at its old path", (t) => {
  for (const { label, cite, red } of [
    { label: "git mv -f with the code move, then a rewrite (C1r)", cite: 10, red: true },
    { label: "good twin, the cite follows", cite: 7, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", citing(10));
    r.put("docs/b.md", otherDoc());
    r.commit("a right cite lands beside doc b");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("src/a.js", code(10));
    r.sh("mv", "-f", "docs/a.md", "docs/b.md");
    r.commit("git mv -f over b with the code move");
    r.put("docs/b.md", citing(cite, true));
    r.commit("a rewrite of six prose lines");
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, staleIn("docs/b.md"), label);
  }
});

// The fork-point reading leaves a number to the landing base only on a doc line the landing base's doc has as it is:
// a stale line that keeps a number dev/build gave another line passes otherwise, since the landing base reading
// skips a cited file the push left as dev/build has it (attack on 21061c7e, V1; green at 07fa0805 and e853d6ba too).
test("--all: a stale number equal to one dev/build renumbered on another line fails", (t) => {
  const doc = (first, last, lastWords = "and") => `see src/a.js:${first}\n${proseLines.join("\n")}\n${lastWords} src/a.js:${last}\n`;
  for (const { label, before, last, red } of [
    { label: "the lane rewords the last line, the merge keeps it stale (V1 pre)", before: true, last: 13, red: true },
    { label: "the lane puts the old number on the last line after the merge (V1 post)", before: false, last: 13, red: true },
    { label: "good twin pre, the reworded line follows", before: true, last: 16, red: false },
    { label: "good twin post", before: false, last: 16, red: false },
  ]) {
    const r = repo(t);
    r.put("docs/a.md", doc(10, 13));
    r.commit("two right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (before) r.put("docs/a.md", doc(10, 13, "and, reworded,"));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", doc(13, 16));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    if (before) r.put("docs/a.md", doc(13, last, "and, reworded,"));
    r.commit("merge dev/build");
    if (!before) { r.put("docs/a.md", doc(13, last, "and, put back,")); r.commit("the lane edits the last line"); }
    const push = r.all();
    assert.equal(push.status, red ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (red) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:12\\.`), label);
  }
});

// The vouch and the old-cite rule match a doc line by its position through the diff, not by its text anywhere in the
// doc: a stale line with the same text as a line of dev/build's doc is the lane's line (review r4 of 83eb9405,
// finding 1: A9d, A9c and dup.sh, green at 07fa0805 and e853d6ba too).
test("--all: a stale number on a line whose text a dev/build doc line also has fails", (t) => {
  const P = proseLines;
  const see = (n, words = "see") => `${words} src/a.js:${n}`;
  for (const { label, fork, lane, dev, merged, post = null, stale = 0 } of [
    { label: "A9d: the lane writes a line, dev/build renumbers its own line to the same text", fork: [...P, see(10)], lane: [...P, see(10), see(13)], dev: [...P, see(13)], merged: [...P, see(13), see(13)], stale: 12 },
    { label: "A9d control, other text", fork: [...P, see(10)], lane: [...P, see(10), see(13, "look")], dev: [...P, see(13)], merged: [...P, see(13), see(13, "look")], stale: 12 },
    { label: "A9d good twin", fork: [...P, see(10)], lane: [...P, see(10), see(13)], dev: [...P, see(13)], merged: [...P, see(13), see(16)] },
    { label: "A9c: the lane drops line 1 and keeps line 2 stale, equal to dev/build's line 1", fork: [...P, "src/a.js:10", "src/a.js:13"], lane: [...P, "src/a.js:13", "lane prose"], dev: [...P, "src/a.js:13", "src/a.js:16"], merged: [...P, "src/a.js:13", "lane prose"], stale: 11 },
    { label: "A9c control, other text", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "and"), "lane prose"], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(13, "and"), "lane prose"], stale: 11 },
    { label: "A9c good twin", fork: [...P, "src/a.js:10", "src/a.js:13"], lane: [...P, "src/a.js:13", "lane prose"], dev: [...P, "src/a.js:13", "src/a.js:16"], merged: [...P, "src/a.js:16", "lane prose"] },
    { label: "dup pre: the reworded last line has the text of dev/build's first line", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13)], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(13)], stale: 12 },
    { label: "dup control, other text", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13, "look")], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(13, "look")], stale: 12 },
    { label: "dup good twin", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P, see(13)], dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(16)] },
    { label: "dup post: the line is put back after the merge", fork: [see(10), ...P, see(13, "and")], lane: null, dev: [see(13), ...P, see(16, "and")], merged: [see(13), ...P, see(16, "and")], post: [see(13), ...P, see(13)], stale: 12 },
  ]) {
    const text = (rows) => `${rows.join("\n")}\n`;
    const r = repo(t);
    r.put("docs/a.md", text(fork));
    r.commit("right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    if (lane) r.put("docs/a.md", text(lane));
    else r.put("notes.txt", "lane\n");
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", text(dev));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    r.put("docs/a.md", text(merged));
    r.commit("merge dev/build");
    if (post) { r.put("docs/a.md", text(post)); r.commit("the lane edits the doc"); }
    const push = r.all();
    assert.equal(push.status, stale ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (stale) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:${stale}\\.`), label);
  }
});

// The vouch takes a doc line only when the diff keeps it as it is, from dev/build's doc and from the older doc: an edited
// line at the same place is not dev/build's line (review r5 of f7198890, finding 1: a reword that keeps a number equal
// to dev/build's renumber, red at 83eb9405), and dev/build moving its own cite lines is not the lane's line (finding 2,
// right numbers red at f7198890 only).
test("--all: a doc line counts as dev/build's only when the diff keeps it as it is", (t) => {
  const P = proseLines;
  const P5 = P.map((line, i) => (i === 5 ? `${line} edited by the lane` : line));
  const see = (n, words = "see") => `${words} src/a.js:${n}`;
  for (const { label, fork, lane, dev, merged, stale = 0 } of [
    { label: "R5 control: the lane re-points its line with other text, dev/build renumbers to the same number", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "now"), see(13, "and")], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(13, "now"), see(16, "and")], stale: 11 },
    { label: "R5 control good twin", fork: [...P, "src/a.js:10", see(13, "and")], lane: [...P, see(13, "now"), see(13, "and")], dev: [...P, "src/a.js:13", see(16, "and")], merged: [...P, see(16, "now"), see(16, "and")] },
    { label: "R1 top: the lane rewords the line and its number", fork: [see(10), ...P], lane: [see(13, "use"), ...P], dev: [see(13), ...P], merged: [see(13, "use"), ...P], stale: 1 },
    { label: "R1 top good twin", fork: [see(10), ...P], lane: [see(13, "use"), ...P], dev: [see(13), ...P], merged: [see(16, "use"), ...P] },
    { label: "R1 end", fork: [...P, see(10)], lane: [...P, see(13, "use")], dev: [...P, see(13)], merged: [...P, see(13, "use")], stale: 11 },
    { label: "R1 end good twin", fork: [...P, see(10)], lane: [...P, see(13, "use")], dev: [...P, see(13)], merged: [...P, see(16, "use")] },
    { label: "M3: dev/build swaps its two cite lines and renumbers, the lane edits prose", fork: [see(10), see(13, "and"), ...P], lane: [see(10), see(13, "and"), ...P5], dev: [see(16, "and"), see(13), ...P], merged: [see(16, "and"), see(13), ...P5] },
    { label: "M1: dev/build moves line 1 down and renumbers both, the lane edits prose", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13), see(16, "and")], merged: [...P5, see(13), see(16, "and")] },
    { label: "M1 stale: the merge keeps the old number on the and line", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13), see(16, "and")], merged: [...P5, see(13), see(13, "and")], stale: 12 },
    { label: "M2: dev/build deletes one cite line and moves and renumbers the other", fork: [see(10), ...P, see(13, "and")], lane: [see(10), ...P5, see(13, "and")], dev: [...P, see(13)], merged: [...P5, see(13)] },
    { label: "b5 twin, red when right (named): the merge moves dev/build's renumbered line where the diff does not keep it", fork: [see(10), ...P], lane: [see(10), ...P, see(13)], dev: [see(13), ...P], merged: [...P, see(13), see(16)], stale: 11 },
  ]) {
    const text = (rows) => `${rows.join("\n")}\n`;
    const r = repo(t);
    r.put("docs/a.md", text(fork));
    r.commit("right cites land");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "-b", "lane");
    r.put("docs/a.md", text(lane));
    r.commit("the lane's own commit");
    r.sh("checkout", "-q", "-b", "next", "dev/build");
    r.put("src/a.js", `// top 1\n// top 2\n// top 3\n${withHelper(10)}`);
    r.put("docs/a.md", text(dev));
    r.commit("dev/build inserts three lines and renumbers the cites");
    r.sh("update-ref", "refs/heads/dev/build", "HEAD");
    r.sh("checkout", "-q", "lane");
    spawnSync("git", ["-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "dev/build"], { cwd: r.dir, env });
    r.put("docs/a.md", text(merged));
    r.commit("merge dev/build");
    const push = r.all();
    assert.equal(push.status, stale ? 1 : 0, `${label}: ${push.stdout}${push.stderr}`);
    if (stale) assert.match(push.stdout, new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:13.*at docs/a\\.md:${stale}\\.`), label);
  }
});
