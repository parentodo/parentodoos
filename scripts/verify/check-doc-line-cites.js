#!/usr/bin/env node
// Line cites in the docs: "path:12", "path:12-20" and "path:12,40-45" in docs/**/*.md and .agents/**/coverage.txt.
// Historical records (docs/archive/**, docs/data-model-decisions.md, docs/data-model-implementation-gap-report.md)
// describe past state and are not read. A cite is "<path>:<items>" whose extension has a letter and whose path does
// not start with "/" (so a ratio like 4.5:1, a host like 127.0.0.1:8080 or a file outside the repo is not one). A
// leading ./ or ../ is dropped. The path is the full path of a tracked file, or a suffix such as chain-shift.js that
// ends exactly one tracked file.
//
// DOC_LINE_EOF: a cited line or range must end within the file.
// DOC_LINE_PATH: the cited path must name a tracked file (a file this change deletes or renames is named in the Fix).
// DOC_LINE_AMBIGUOUS: a suffix that ends two or more tracked files fails; the Fix lists their full paths.
// DOC_LINE_PIN: a dated snapshot doc may declare the revision it describes, once, in its first 10 lines, in exactly
//   this form on a line of its own:
//     <!-- cites-at: <7-40 hex commit> -->
//   Only the docs PIN_DOCS matches may: a file name with a date (YYYY-MM-DD) under docs/research/**, or
//   docs/figma-sync/baseline-<YYYY-MM-DD>*.md. The commit must exist and be an ancestor of HEAD. The doc's cites are
//   then resolved and counted in that commit (git show <commit>:<path>), and DOC_LINE_DRIFT skips it.
// DOC_LINE_POLICY (a note, never a failure): a change that adds or changes a cites-at marker prints a line on
//   descriptor 3 in the hook (--staged) and the push (--all), and on stdout for the gate (--policy <base>), so a
//   reviewer sees that the doc left the drift check.
// DOC_LINE_DRIFT: when a change edits a cited file, the text of each cite into it is read in the parent. When that
//   text sits at exactly one place in the parent and at exactly one other place after the change, the check fails and
//   gives the new number. When the text has left the cited line and has no one new place (gone, changed, or in several
//   places), the check fails with the by-hand message; a range whose first line stays at the cited line, or one line
//   edited in place (the lines above and below it stay), is an edit inside the cited code and passes. --commit (a replay) does not check a merge commit for drift. The Fix is one edit of the doc line. It is
//   printed only for a doc line the change did not edit, only when the text it quotes occurs once on that line, and
//   only when the line, fixed in memory, is judged again with nothing left to report and no item twice; otherwise the failure says "No safe automatic fix: check this cite by
//   hand" and stays red.
//
// Known limits (the lane stopped at round 4: doc accuracy, not app safety):
// - A number the push writes is judged in --all against the tree of the first commit of the push whose doc holds that
//   cite as written (git rev-list of the doc since the landing base), so a later commit or a merge that moves its code
//   fails, also after the doc line moves, a merge rewords it, or the cited file is renamed (the path is resolved in
//   that commit). It is never checked against the text the author meant: a number wrong when written, and a number
//   the staged change writes (--staged), are checked only against the end of the file. A number removed and written
//   again later in the push is judged at its first write, so it can stay red when right (the by-hand message).
// - In --all a stamped tip on HEAD's first-parent line (lib/gate-stamps.js) is the landing base when its gate ran the
//   row "scripts/verify/run-checks.sh --all" (GATES[tier] in diff-risk.js at that commit, read in a context of its own)
//   against the landing base it records (refs/gates/base/<tier>/<tree>), that base is the landing base or the previous
//   such tip, and the stamp points at that tip (or the tip is a --no-ff merge of the stamped commit onto that base: a
//   stamp is keyed by tree, but drift depends on history); the newest tip of that unbroken chain counts. A cite that a
//   train re-pointed there is then judged from that tip on, and a cite stale at that tip passes: that gate's check 14
//   judged it. A stamp with no recorded base (an old stamp) is not used, and the first link that fails ends the chain,
//   so a lane stamp from before the lane merged dev/build also hides a later right one (red when right). Inside the
//   merge gate (MERGE_GATE=true) no stamp is read. A stamp is a ref any local process can write, the same trust as
//   check 74 (MERGE-GATE). When any ref is under refs/gates/, lib/gate-stamps.js loads the working tree's diff-risk.js
//   in this process, as check 74 loads it, so code there can end the check; a loop in diff-risk.js at a stamped tip
//   hangs it, as in any hook code.
// - In a shallow clone a number the push wrote fails ("this clone is shallow"): its writer may be cut off. With no
//   landing base at all (a clone too shallow to reach dev/build) --all judges HEAD^ only and notes it on descriptor 3.
// - A bare-name or suffix cite that the base doc already had, to a file the change moves and edits, resolves to the
//   new path, which the base lacks, so its drift is not read (--staged and --all); DOC_LINE_PATH does not fire either,
//   because the name still resolves.
// - A renamed or copied doc is read in the base at its old path when git diff -B -M -C pairs the two (50% similar or
//   more, whatever diff.renameLimit says; -B also pairs a doc moved over another doc, git mv -f, when either doc is 400
//   bytes or more, git's floor for -B, and both are under docs/ or .agents/; -C also pairs a doc moved away from a path
//   a new stub then takes). It is also read at the path the pairing without -B gives (its own path, when it took in a
//   longer doc), and in --all at each other path the walk below reaches on the landing side: renamed in one commit and
//   rewritten in a later one, moved onto a path that an earlier commit of the push deleted, brought from two paths by
//   the two sides of a merge, or at its own path in an older landing parent. Each such path is one more reading, and
//   every reading is judged (it can only add failures), so the order the walk lists them in does not matter. A doc is
//   read, and its old cites judged, in the landing parent it came from, whatever dev/build has since put at that path
//   (the same for a doc dev/build deleted at its own path). An old cite of a renamed doc is judged at the base and at
//   the commit of the push that wrote the doc, because the base may hold another doc at the old path; where only that
//   commit finds the text moved (the code moved with the rename and back later), it stays red by hand, with no Fix. The
//   writer of a number the push wrote is looked up back through the doc's paths in every commit and every merge parent
//   of the push (any path, also outside docs/), so written, then renamed with or after the code move, fails. A copy
//   inherits its source's earlier numbers, a doc added at a path that an older doc left (by a delete or a rename away)
//   is read as that doc, as a restored doc is, and a doc that reached its path from another path is read at both, so
//   each can stay red when right, with the by-hand message or with a Fix that would make the right number wrong (check
//   the cite before applying it). Not paired, so a cite in the doc counts as written: a doc renamed and rewritten by
//   more than half in one commit, a doc moved over (or swapped with) a doc it is less than half different from, or one
//   where both docs are under 400 bytes (then read as that doc), a doc whose text another doc takes in when git pairs
//   that doc with a closer source (a short doc appended to a long one, or two docs joined into a new one: the short
//   doc's cites count as written in the result), a doc moved with git mv -f over a doc from a path outside docs/ and
//   .agents/ (read as the overwritten doc), a cite line moved from one doc into another doc of the push, which counts
//   as written in the doc it moved to (a merge resolution or a later commit that moves a lane's stale line into a new
//   doc passes), a copy of a doc that the same commit does not edit (a docs/archive/** doc copied to a live doc; git
//   finds those only with --find-copies-harder), and a doc deleted in one commit and added at another path in a later
//   one, when the diff from the landing base does not pair the two (its text changed by more than half). A reading at
//   an older landing parent leaves a number to the landing base when the diff from the landing base's doc keeps the doc
//   line, as it is, from a line with that number, and the diff from the older doc does not keep it from a line with it
//   there, because dev/build may have renumbered it (a reworded line, or a stale line with the same text as a dev/build
//   line, is still judged). So a dev/build line that dev/build renumbered stays red when right (by hand) when the merge
//   or the lane moves it where that diff no longer keeps it and the push also wrote that number on another line of the
//   doc (the merge moves both cite lines to the end, or puts the lane's line on top); a reworded line that keeps such a
//   number can stay red when right too. The old-cite rule itself still matches a number on any line of the base doc:
//   matched by position, a reworded or swapped line that keeps a stale number would pass.
// - A dated docs/research/** doc can add cites-at in a docs-only change and leave the drift check; only the
//   DOC_LINE_POLICY note (hook, push, gate log) shows it, and a docs-only change may land on a self receipt.
// - A number on an edited doc line that the parent doc also had (on any line) is judged as that old cite. So a right
//   number can stay red: renumbering neighbours (6,7 to 7,8), a fix to a number another line used, or a merge whose
//   number is right on the merged tree but equal to a number the base doc had (train 3 turned 4 such cites into
//   ranges). The failure then asks for a check by hand; write such a cite by symbol (a function or test name) or as
//   a range instead of a line number.
// - Rewording a doc line, moving it or deleting a neighbour line while keeping a stale number stays red (it is judged
//   as the old cite), with the by-hand message instead of a Fix.
// - Forms not read: #L99, :L99, "path: 99", an en dash range, a cite split by backticks, files with no extension,
//   non-ASCII paths, and cites outside docs/** and .agents/**/coverage.txt.
//
// Usage (scripts/verify/checks.d/14-doc-line-cites.sh):
//   check-doc-line-cites.js --staged          the staged change against HEAD (pre-commit)
//   check-doc-line-cites.js --all             every cite on disk; drift of the push: HEAD against each landing base
//                                             (lib/landing-base.js); a number the push wrote at the first commit of
//                                             the push that holds it (pre-push, CI)
//   check-doc-line-cites.js --commit <sha>    drift of <sha> against its parent, from git objects (replay)
//   check-doc-line-cites.js --policy <base>   the DOC_LINE_POLICY lines of HEAD against its merge base with <base>
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const HISTORICAL = /^docs\/archive\/|^docs\/data-model-decisions\.md$|^docs\/data-model-implementation-gap-report\.md$/;
const PIN = /^<!-- cites-at: ([0-9a-f]{7,40}) -->$/;
const PIN_DOCS = /^docs\/research\/(?:.+\/)?[^/]*\d{4}-\d{2}-\d{2}[^/]*\.md$|^docs\/figma-sync\/baseline-\d{4}-\d{2}-\d{2}[^/]*\.md$/;
// The gate row that runs every check of run-checks.sh, check 14 included.
const ALL_CHECKS_ROW = "scripts/verify/run-checks.sh --all";
const isCiteDoc = (file) => (/^docs\/.+\.md$/.test(file) && !HISTORICAL.test(file)) || /^\.agents\/.+\/coverage\.txt$/.test(file);

// One line number or range, not followed by a letter, a digit or a decimal part ("2026년", "1.5" are not cites).
const ITEM = String.raw`\d+(?:-\d+)?(?![\p{L}\d]|\.\d)`;
const CITE = new RegExp(String.raw`([A-Za-z0-9_./+-]*[A-Za-z0-9_+-]\.[A-Za-z0-9]+):(${ITEM}(?:,[ \t]*${ITEM})*)`, "gu");

function git(root, args, input) {
  const result = spawnSync("git", args, { cwd: root, input, maxBuffer: 512 * 1024 * 1024 });
  if (result.status !== 0) throw new Error(`git ${args.join(" ")} failed: ${String(result.stderr).trim()}`);
  return result.stdout;
}

const lines = (text) => { const all = text.split("\n"); if (all[all.length - 1] === "") all.pop(); return all; };

// The tracked files of a tree and their text: the files on disk ("disk") or the blobs of a commit (a sha).
function openTree(root, rev) {
  const listing = rev === "disk" ? git(root, ["ls-files", "-z"]) : git(root, ["ls-tree", "-r", "-z", "--full-tree", rev]);
  const blobs = new Map();
  for (const entry of listing.toString("utf8").split("\0")) {
    if (!entry) continue;
    if (rev === "disk") blobs.set(entry, null);
    else { const match = /^\d+ blob ([0-9a-f]+)\t(.+)$/s.exec(entry); if (match) blobs.set(match[2], match[1]); }
  }
  const cache = new Map();
  const tree = {
    root,
    paths: blobs,
    has: (file) => blobs.has(file),
    // Reads many files at once: one cat-file process for a commit.
    load(files) {
      const wanted = [...new Set(files)].filter((file) => blobs.has(file) && !cache.has(file));
      if (!wanted.length) return;
      if (rev === "disk") {
        for (const file of wanted) { try { cache.set(file, fs.readFileSync(path.join(root, file), "utf8")); } catch { cache.set(file, null); } }
        return;
      }
      const out = git(root, ["cat-file", "--batch"], wanted.map((file) => `${blobs.get(file)}\n`).join(""));
      let at = 0;
      for (const file of wanted) {
        const headerEnd = out.indexOf(10, at);
        const size = Number(out.toString("utf8", at, headerEnd).split(" ")[2]);
        cache.set(file, out.toString("utf8", headerEnd + 1, headerEnd + 1 + size));
        at = headerEnd + 1 + size + 1;
      }
    },
    read(file) { if (!cache.has(file)) tree.load([file]); return cache.get(file) ?? null; },
  };
  return tree;
}

// What a cited path names: { file } (the path itself, or the only tracked file that ends with "/<path>"),
// { candidates } (two or more such files), or { candidates: [] } (none).
function resolver(paths) {
  const byBase = new Map();
  for (const file of paths.keys()) {
    const base = file.slice(file.lastIndexOf("/") + 1);
    if (!byBase.has(base)) byBase.set(base, []);
    byBase.get(base).push(file);
  }
  return (cited) => {
    if (paths.has(cited)) return { file: cited };
    const found = (byBase.get(cited.slice(cited.lastIndexOf("/") + 1)) || []).filter((file) => file.endsWith(`/${cited}`));
    return found.length === 1 ? { file: found[0] } : { candidates: found.sort() };
  };
}

// Every cite in a doc: { doc, line, text (the doc line), cited (as written), file (null when it names no one file),
// candidates, items: [{ a, b, raw, column }] }.
function parseCites(doc, source, resolve) {
  const cites = [];
  lines(source).forEach((text, index) => {
    for (const match of text.matchAll(CITE)) {
      const cited = match[1].replace(/^(?:\.\.?\/)+/, "");
      if (cited.startsWith("/") || !/[A-Za-z]/.test(cited.slice(cited.lastIndexOf(".") + 1))) continue;
      const { file = null, candidates = [] } = resolve(cited);
      const items = [];
      const listAt = match.index + match[1].length + 1;
      for (const item of match[2].matchAll(/\d+(?:-\d+)?/g)) {
        const [a, b = a] = item[0].split("-").map(Number);
        items.push({ a, b, raw: item[0], at: item.index, column: listAt + item.index });
      }
      cites.push({ doc, line: index + 1, text, cited, list: match[2], start: match.index, end: listAt + match[2].length, file, candidates, items });
    }
  });
  return cites;
}

// The cites-at marker of a doc (PIN in its first 10 lines): { pin: "<as written>", line } or null.
function markerOf(source) {
  const head = lines(source).slice(0, 10);
  for (let i = 0; i < head.length; i += 1) {
    const match = PIN.exec(head[i]);
    if (match) return { pin: match[1], line: i + 1 };
  }
  return null;
}

const gitOk = (root, args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });

// Every cite of every doc. A cite of a pinned doc carries pin (the commit) and tree (that commit's files). A marker
// that may not pin becomes a DOC_LINE_PIN problem, and the doc's cites are then judged on the head tree.
function allCites(tree) {
  const docs = [...tree.paths.keys()].filter(isCiteDoc);
  tree.load(docs);
  const resolve = resolver(tree.paths);
  const pinned = new Map();
  const cites = [];
  const pinProblems = [];
  for (const doc of docs) {
    const source = tree.read(doc) || "";
    const marker = markerOf(source);
    let sha = null;
    if (marker) {
      const where = `at ${doc}:${marker.line}`;
      const found = gitOk(tree.root, ["rev-parse", "--verify", "--quiet", `${marker.pin}^{commit}`]);
      if (!PIN_DOCS.test(doc)) {
        pinProblems.push(`DOC_LINE_PIN: ${doc} pins its cites to ${marker.pin}, but only a dated snapshot doc may (a file name with YYYY-MM-DD under docs/research/, or docs/figma-sync/baseline-<date>), ${where}. Fix: delete the cites-at line and fix the cites against today's files; a doc that records the past moves to docs/archive/.`);
      } else if (found.status !== 0) {
        pinProblems.push(`DOC_LINE_PIN: ${doc} pins its cites to ${marker.pin}, which is not a commit in this clone, ${where}. Fix: git fetch origin dev/build, or write the full sha of the revision the doc describes.`);
      } else if (gitOk(tree.root, ["merge-base", "--is-ancestor", found.stdout.trim(), "HEAD"]).status !== 0) {
        pinProblems.push(`DOC_LINE_PIN: ${doc} pins its cites to ${marker.pin}, which is not an ancestor of HEAD, so its files are not the history this branch describes, ${where}. Fix: write the dev/build commit the doc describes.`);
      } else {
        sha = found.stdout.trim();
      }
    }
    if (!sha) { cites.push(...parseCites(doc, source, resolve)); continue; }
    if (!pinned.has(sha)) { const at = openTree(tree.root, sha); pinned.set(sha, { tree: at, resolve: resolver(at.paths) }); }
    const { tree: at, resolve: resolveAt } = pinned.get(sha);
    cites.push(...parseCites(doc, source, resolveAt).map((cite) => ({ ...cite, pin: sha, tree: at })));
  }
  cites.pinProblems = pinProblems;
  return cites;
}

// DOC_LINE_POLICY lines: every doc whose cites-at marker in head differs from base (added or changed).
function policyNotes(base, head) {
  const docs = [...head.paths.keys()].filter(isCiteDoc);
  head.load(docs);
  if (base) base.load(docs.filter((doc) => base.has(doc)));
  const notes = [];
  for (const doc of docs) {
    const now = markerOf(head.read(doc) || "");
    if (!now) continue;
    const was = base && base.has(doc) ? markerOf(base.read(doc) || "") : null;
    if (was && was.pin === now.pin) continue;
    notes.push(`DOC_LINE_POLICY: ${doc} ${was ? `changes its cites-at from ${was.pin} to` : "adds cites-at"} ${now.pin}, so its cites are judged at that commit and DOC_LINE_DRIFT no longer reads it, at ${doc}:${now.line}. Review: confirm the doc is a dated record of that revision.`);
  }
  return notes;
}

const spec = (a, b) => (a === b ? `${a}` : `${a}-${b}`);

// The problems of each cite in its own tree: no such file, an ambiguous name, or a line past the end. base (or null)
// names a file this change deleted or renamed.
function eofFindings(tree, cites, base = null) {
  const byTree = new Map([[tree, []]]);
  for (const cite of cites) if (cite.file) { const at = cite.tree || tree; if (!byTree.has(at)) byTree.set(at, []); byTree.get(at).push(cite.file); }
  for (const [at, files] of byTree) at.load(files);
  const baseResolve = base ? resolver(base.paths) : null;
  const findings = [...(cites.pinProblems || [])];
  for (const cite of cites) {
    const at = cite.pin ? ` at ${cite.pin.slice(0, 8)} (the doc's cites-at)` : "";
    const where = `at ${cite.doc}:${cite.line}`;
    const raw = cite.items.map((item) => item.raw).join(",");
    if (!cite.file && cite.candidates.length) {
      findings.push(`DOC_LINE_AMBIGUOUS: ${cite.doc} cites ${cite.cited}:${raw}, but ${cite.candidates.length} tracked files end with that name${at} (${cite.candidates.join(", ")}), ${where}. Fix: write the full path of the one it means.`);
      continue;
    }
    if (!cite.file) {
      const gone = !cite.pin && baseResolve ? baseResolve(cite.cited).file : null;
      findings.push(gone
        ? `DOC_LINE_PATH: ${cite.doc} cites ${cite.cited}:${raw}, but this change deletes or renames ${gone}, ${where}. Fix: point the cite at the file that now holds the text, or write it as \`${gone}\` at <sha>, line N for a dated record.`
        : `DOC_LINE_PATH: ${cite.doc} cites ${cite.cited}:${raw}, but no tracked file is ${cite.cited}${at}, ${where}. Fix: write the path of a tracked file (git log --all --name-only -- '*${cite.cited.slice(cite.cited.lastIndexOf("/") + 1)}' shows where it went), or write it as \`${cite.cited}\` at <sha>, line N for a dated record.`);
      continue;
    }
    const text = (cite.tree || tree).read(cite.file);
    if (text === null) continue;
    const size = lines(text).length;
    for (const item of cite.items) {
      if (item.a >= 1 && item.a <= item.b && item.b <= size) continue;
      findings.push(`DOC_LINE_EOF: ${cite.doc} cites ${cite.cited}:${item.raw}, but ${cite.file} has ${size} lines${at}, ${where}. `
        + `Fix: point the cite at the line it means (git log -L or git blame on ${cite.file} shows where the text went); for a dated record of code that is gone, write it as \`${cite.cited}\` at <sha>, line N (no colon), or drop the line number.`);
    }
  }
  return findings;
}

// For each line of to (1-based), the line of from that the diff keeps it from (the same text without trailing space),
// or 0 when the diff adds or edits it. null when the changed middle is too large to diff here (over 4M line pairs).
function lineMap(from, to) {
  const a = lines(from).map((line) => line.trimEnd());
  const b = lines(to).map((line) => line.trimEnd());
  let pre = 0;
  while (pre < a.length && pre < b.length && a[pre] === b[pre]) pre += 1;
  let suf = 0;
  while (suf < a.length - pre && suf < b.length - pre && a[a.length - 1 - suf] === b[b.length - 1 - suf]) suf += 1;
  const n = a.length - pre - suf;
  const m = b.length - pre - suf;
  if (n * m > 4e6) return null;
  const lcs = Array.from({ length: n + 1 }, () => new Int32Array(m + 1));
  for (let i = n - 1; i >= 0; i -= 1) for (let j = m - 1; j >= 0; j -= 1) lcs[i][j] = a[pre + i] === b[pre + j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
  const map = new Array(b.length + 1).fill(0);
  for (let k = 1; k <= pre; k += 1) map[k] = k;
  for (let k = 0; k < suf; k += 1) map[b.length - k] = a.length - k;
  for (let i = 0, j = 0; i < n && j < m;) {
    if (a[pre + i] === b[pre + j]) { map[pre + j + 1] = pre + i + 1; i += 1; j += 1; }
    else if (lcs[i][j + 1] >= lcs[i + 1][j]) j += 1;
    else i += 1;
  }
  return map;
}

// Where block (an array of lines) occurs in text, as 1-based start lines.
function occurrences(text, block) {
  const all = lines(text).map((line) => line.trimEnd());
  const want = block.map((line) => line.trimEnd());
  const found = [];
  for (let i = 0; i + want.length <= all.length; i += 1) {
    let same = true;
    for (let j = 0; j < want.length && same; j += 1) same = all[i + j] === want[j];
    if (same) found.push(i + 1);
  }
  return found;
}

// Drift of the cites into the changed files between two trees. cites come from the head tree. When an item's doc is
// edited in this change and the doc's parent has no cite of that file with those numbers (compared as numbers, so :07
// and :7-7 are :7), the change wrote that number: it is judged against the tree of the first commit of the push whose
// doc holds that number (writer(doc, cite, item)), so code that a later commit or a merge moves is read, also after the
// doc line moves or a merge rewords it; with no such commit (a number not committed yet) only DOC_LINE_EOF checks it.
// only(cite, item), when given, picks the items this base judges.
function driftFindings(base, head, changed, cites, only = null, writer = null, renamed = new Map()) {
  const touched = new Set(changed.filter((file) => base.has(file) && !isCiteDoc(file)));
  const editedDocs = new Set(changed.filter(isCiteDoc));
  const relevant = cites.filter((cite) => cite.file && !cite.pin
    && (touched.has(cite.file) || (writer && editedDocs.has(cite.doc) && !isCiteDoc(cite.file))));
  if (!relevant.length) return { failures: [], notes: [] };
  base.load([...touched, ...[...editedDocs].filter((doc) => base.has(doc))]);
  head.load([...touched]);
  // A doc read at a landing parent: load that parent's doc and cited files in one cat-file each.
  const readFrom = new Map();
  for (const cite of relevant) {
    const pair = renamed.get(cite.doc);
    if (!pair || !pair.tree) continue;
    if (!readFrom.has(pair.tree)) readFrom.set(pair.tree, []);
    readFrom.get(pair.tree).push(pair.file, pair.resolve(cite.cited).file || cite.file);
  }
  for (const [tree, files] of readFrom) tree.load(files);
  const baseResolve = resolver(base.paths);
  // Per doc, from the base: its cite keys and its lines.
  const baseDocs = new Map();
  const baseDoc = (doc) => {
    if (!baseDocs.has(doc)) {
      const { file: was, tree: from = base } = renamed.get(doc) || { file: doc };
      const source = from.has(was) ? from.read(was) || "" : "";
      const keys = new Set();
      for (const cite of parseCites(doc, source, baseResolve)) for (const item of cite.items) keys.add(`${cite.file}:${item.a}-${item.b}`);
      baseDocs.set(doc, { keys, lines: new Set(lines(source)), source, atLine: lineKeys(doc, source, baseResolve) });
    }
    return baseDocs.get(doc);
  };
  // The cite keys on the line of from that the diff keeps a head doc line from, or null when it adds or edits it (or
  // the diff is too large).
  const lineKeys = (doc, from, resolve) => {
    let map;
    let byLine;
    return (line) => {
      if (map === undefined) {
        map = lineMap(from, head.has(doc) ? head.read(doc) || "" : "");
        byLine = new Map();
        for (const cite of parseCites(doc, from, resolve)) {
          if (!byLine.has(cite.line)) byLine.set(cite.line, new Set());
          for (const item of cite.items) byLine.get(cite.line).add(`${cite.file}:${item.a}-${item.b}`);
        }
      }
      return map && map[line] ? byLine.get(map[line]) || new Set() : null;
    };
  };
  // A reading at an older landing parent leaves a number to the landing base when the diff from the landing base's doc
  // keeps the doc line from a line that has that number there, and the diff from this reading's doc does not keep it
  // from a line that has it here: then the line is dev/build's as it is (dev/build may have renumbered it).
  const vouchedFor = new Map();
  const vouched = (cite, key) => {
    const reading = renamed.get(cite.doc);
    if (!reading || reading.vouchFrom === undefined) return false;
    if (!vouchedFor.has(cite.doc)) vouchedFor.set(cite.doc, lineKeys(cite.doc, reading.vouchFrom, baseResolve));
    return Boolean(vouchedFor.get(cite.doc)(cite.line)?.has(key)) && !baseDoc(cite.doc).atLine(cite.line)?.has(key);
  };
  // One item: null (not judged, or right), { note }, { moved } or { fail }. The in-memory re-judge of a Fix passes
  // written = false: a number the Fix writes has no writer yet.
  // A number of an edited doc that the base doc had is judged against the base (a doc read at a landing parent,
  // against that parent); one the change wrote, against the commit of the push that wrote it (writer). A doc read at
  // another path (renamed) is judged both ways: the base doc at that path may be another doc, which a merge carried in,
  // with the same number. When only the writer finds it moved, the two disagree (the code may have moved back), so the
  // failure is by hand, with no Fix.
  const judge = (cite, item, docEdited = editedDocs.has(cite.doc), written = true) => {
    if (only && !only(cite, item)) return null;
    if (vouched(cite, `${cite.file}:${item.a}-${item.b}`)) return null;
    const atWriter = () => {
      const found = written && writer ? writer(cite.doc, cite, item) : null;
      if (!found || found.fail) return found;
      if (!found.file) return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites ${cite.cited}:${item.raw}, but in ${found.sha.slice(0, 8)}, the commit that wrote that number, no single tracked file is ${cite.cited}, so the check cannot read what it pointed at, at ${cite.doc}:${cite.line}. Fix: write the cite as the full path of the file that holds the text now, with its line number.` };
      return verdict(cite, item, found.tree, found.file);
    };
    if (docEdited && !baseDoc(cite.doc).keys.has(`${cite.file}:${item.a}-${item.b}`)) return atWriter();
    const pair = renamed.get(cite.doc);
    const fromBase = pair && pair.tree ? verdict(cite, item, pair.tree, pair.resolve(cite.cited).file || cite.file)
      : touched.has(cite.file) ? verdict(cite, item, base, cite.file) : null;
    if (fromBase || !docEdited || !renamed.has(cite.doc)) return fromBase;
    const fromWriter = atWriter();
    if (!fromWriter || !fromWriter.moved) return fromWriter;
    return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites as ${cite.cited}:${item.raw} the text at that line for the base doc ${renamed.get(cite.doc).file}, but not for the commit of this push that wrote ${cite.doc}, at ${cite.doc}:${cite.line}. No safe automatic fix: read the cite and point it at the text it means (by symbol if you can).` };
  };
  // The judgement of one item against the cited file as it was in one tree.
  const verdict = (cite, item, from, fromFile) => {
    if (!from.has(fromFile)) return null;
    const before = from.read(fromFile);
    const after = head.has(cite.file) ? head.read(cite.file) : null;
    const old = lines(before);
    if (item.a < 1 || item.b < item.a || item.b > old.length) return null;
    const block = old.slice(item.a - 1, item.b);
    const where = `${cite.doc}:${cite.line}`;
    const was = occurrences(before, block).length;
    const now = after === null ? [] : occurrences(after, block);
    if (now.includes(item.a)) return null;
    if (was === 1 && now.length === 1) return { moved: spec(now[0], now[0] + item.b - item.a) };
    // The cited text left the cited line and has no one new place. A range whose first line stays is an edit inside the
    // cited code: still right. Anything else fails, by hand (train 3 B1: these were notes, and 13 stale cites passed).
    const first = after === null ? [] : occurrences(after, [old[item.a - 1]]);
    if (item.b > item.a && first.includes(item.a)) return null;
    // A line edited in place (its neighbours above and below stay at their lines) is still the cited line.
    const now0 = after === null ? [] : lines(after);
    const same = (n) => n >= 1 && n <= old.length && now0[n - 1] !== undefined && now0[n - 1].trimEnd() === old[n - 1].trimEnd();
    if (item.a === item.b && same(item.a - 1) && same(item.a + 1)) return null;
    const why = now.length > 1 ? `is now in ${now.length} places (lines ${now.join(", ")}) and no longer at that line`
      : was !== 1 ? `is in ${was} places in the parent and is no longer at that line`
        : after === null ? `is gone with ${cite.file}`
          : first.length === 1 && occurrences(before, [old[item.a - 1]]).length === 1 ? `changed in this change; its first line is now line ${first[0]}`
            : `is gone from ${cite.file} in this change`;
    return { fail: `DOC_LINE_DRIFT: the text that ${where} cites as ${cite.cited}:${item.raw} ${why}, at ${where}. No safe automatic fix: read the cite and point it at the text it means (by symbol if you can).` };
  };
  const failures = [];
  const notes = [];
  const byLine = new Map();
  for (const cite of relevant) {
    const at = `${cite.doc}:${cite.line}`;
    if (!byLine.has(at)) byLine.set(at, []);
    byLine.get(at).push(cite);
  }
  for (const group of byLine.values()) {
    const { doc, line, text } = group[0];
    const edited = editedDocs.has(doc) && !baseDoc(doc).lines.has(text);
    const moves = [];
    for (const cite of group) for (const item of cite.items) {
      const found = judge(cite, item);
      if (found && found.fail) failures.push(found.fail);
      if (found && found.note) notes.push(found.note);
      if (found && found.moved) moves.push({ cite, item, moved: found.moved });
    }
    if (!moves.length) continue;
    // The Fix is one edit of the line: the span from the first to the last moved cite, as written, with every moved item
    // renumbered. It is printed only for a line the change did not edit, and only when the line, fixed in memory, is
    // judged again as an edited line with no move left and no item twice, and when the quoted old text occurs once on
    // the line (so "src/a.js:7" is not also the start of "src/a.js:70"); else the line needs a person. So the check
    // never prints a Fix that it would itself read as stale, and it never prints one where a number the change wrote
    // may be right (an edited line, or a number that another cite of the doc had in the parent).
    const from = Math.min(...moves.map(({ cite }) => cite.start));
    const to = Math.max(...moves.map(({ cite }) => cite.end));
    let fixed = text;
    for (const { item, moved } of [...moves].sort((x, y) => y.item.column - x.item.column)) fixed = fixed.slice(0, item.column) + moved + fixed.slice(item.column + item.raw.length);
    const shift = fixed.length - text.length;
    const what = moves.map(({ cite, item, moved }) => `${cite.cited}:${item.raw} to line ${moved} of ${cite.file}`).join(", and ");
    const fileOf = new Map(group.map((cite) => [cite.cited, cite.file]));
    const again = parseCites(doc, fixed, (cited) => ({ file: fileOf.get(cited) || null }))
      .filter((cite) => cite.file).map((cite) => ({ ...cite, line }));
    const keys = again.flatMap((cite) => cite.items.map((item) => `${cite.file}:${item.a}-${item.b}`));
    const quoted = text.slice(from, to);
    const safe = !edited && text.split(quoted).length === 2 && new Set(keys).size === keys.length && again.every((cite) => cite.items.every((item) => !judge(cite, item, true, false)));
    failures.push(`DOC_LINE_DRIFT: this change moves the text that ${doc} cites as ${what}, at ${doc}:${line}. `
      + (safe ? `Fix: in ${doc} line ${line}, change "${text.slice(from, to)}" to "${fixed.slice(from, to + shift)}".`
        : `No safe automatic fix: check this cite by hand (renumbering it would leave the line wrong).`));
  }
  return { failures, notes };
}

function note(message) {
  try { fs.writeSync(3, `${message}\n`); } catch { process.stderr.write(`${message}\n`); }
}

// Through scripts/verify/lib/changed-paths.js, the one lister the CHANGED_PATHS guard allows (train 1, hooks-targeted).
function changedPaths(root, args) {
  const { changedPaths: listChanged } = require("./lib/changed-paths.js");
  return args[0] === "--cached" ? listChanged({ root, staged: true }) : listChanged({ root, from: args[0], to: args[1] });
}

// Rename and copy pairing for git diff and git diff-tree. -B breaks a path rewritten by more than half into a delete
// and an add, so a doc moved over another doc (git mv -f, or a copy over it and a delete) pairs as a rename. A doc
// that takes in a longer doc is then paired with that doc, so each diff is also read without -B (PLAIN), and a doc is
// read at the path either pairing gives. -B is costly (it scores every modified file), so it reads only DOC_PATHS.
// -C also pairs a doc moved away from a path that a new file (a stub) then takes. -l0 lifts diff.renameLimit, which
// would switch pairing off with a note on stderr only.
const PAIRING = ["-z", "-B", "-M", "-C", "-l0", "--raw", "--diff-filter=RC"];
const PLAIN = PAIRING.filter((flag) => flag !== "-B");
const DOC_PATHS = ["--", "docs", ".agents"];

// The cite docs a diff renames or copies, as a map from the new path to { file: the old path }. git diff --raw (-z: ":modes shas
// R082\0old\0new\0"), because a list of changed paths (changedPaths) drops the pair.
function docRenames(root, args, flags = PAIRING) {
  const fields = git(root, ["diff", ...flags, ...args, ...(flags === PAIRING ? DOC_PATHS : [])]).toString("utf8").split("\0");
  const renamed = new Map();
  for (let i = 0; i + 2 < fields.length; i += 3) if (isCiteDoc(fields[i + 2])) renamed.set(fields[i + 2], { file: fields[i + 1] });
  return renamed;
}

// Per "<from tree> <to tree>" of git diff-tree --stdin -z --raw output (the header ends with a newline, not a NUL):
// { wrote, gone }. wrote maps each path the change writes to the path it came from (itself when modified, the old path
// when renamed or copied, null when added); gone holds each path it removes (deleted or renamed away).
function changesByTreePair(raw) {
  const fields = raw.toString("utf8").split("\0");
  const byPair = new Map();
  let change = null;
  for (let i = 0; i < fields.length; i += 1) {
    let field = fields[i];
    // A pair of equal trees prints a bare header, so the next pair's header follows it in the same field.
    for (let header; (header = /^([0-9a-f]{40,64} [0-9a-f]{40,64})\n/.exec(field)); field = field.slice(header[0].length)) {
      change = { wrote: new Map(), gone: new Set() };
      byPair.set(header[1], change);
    }
    if (!field.startsWith(":") || !change) continue;
    const status = field.split(" ")[4][0];
    if (status === "R" || status === "C") {
      change.wrote.set(fields[i + 2], fields[i + 1]);
      if (status === "R") change.gone.add(fields[i + 1]);
      i += 2;
      continue;
    }
    if (status === "D") change.gone.add(fields[i + 1]);
    else change.wrote.set(fields[i + 1], status === "A" ? null : fields[i + 1]);
    i += 1;
  }
  return byPair;
}

function parentsOf(root, rev) {
  return git(root, ["rev-list", "--parents", "-n", "1", rev]).toString("utf8").trim().split(" ").slice(1);
}

// writer(doc, cite, item): the first commit of the push (in HEAD, in none of the landing bases) whose doc holds that
// cite as written with those numbers: { sha, tree, file (the cited path resolved in that tree, or null) }, or null when
// no commit holds it (a number not committed yet). In a shallow clone the push's history may be cut, so a number the
// push wrote cannot be judged: { fail } (fail closed).
function writerOf(root, landing) {
  const shallow = gitOk(root, ["rev-parse", "--is-shallow-repository"]).stdout.trim() === "true";
  const commitsOf = new Map();
  const trees = new Map();
  const keysAt = new Map();
  // { history, landed } of a doc: history, the commits of the push that wrote it, oldest first, each with the path the
  // doc had there; landed, { sha, file } for each parent outside the push (the landing side) and the doc's path there. The walk goes from HEAD
  // to the parents of each commit (children first, so through every branch of a merge), and each parent gets the doc's
  // path as the diff from it gives it: a rename or copy leads to the old path (any path, also one that is not a cite
  // doc). Where the diff adds the doc, the doc did not exist in that parent: the walk goes on without reading the path,
  // up to a commit that deleted it or renamed it away, and reads on from there as the same doc (a doc restored at its
  // old path, or after a revert).
  let push = null;
  const historyOf = (doc) => {
    if (!push) {
      const rows = lines(git(root, ["log", "--topo-order", "--format=%H %T %P", "HEAD", "--not", ...landing]).toString("utf8")).filter(Boolean).map((row) => row.split(" ").filter(Boolean));
      const treeOf = new Map(rows.map(([sha, tree]) => [sha, tree]));
      const outside = [...new Set(rows.flatMap(([, , ...parents]) => parents))].filter((parent) => !treeOf.has(parent));
      if (outside.length) lines(git(root, ["rev-parse", ...outside.map((parent) => `${parent}^{tree}`)]).toString("utf8")).forEach((tree, i) => treeOf.set(outside[i], tree));
      const pairs = [...new Set(rows.flatMap(([, tree, ...parents]) => parents.map((parent) => `${treeOf.get(parent)} ${tree}`)))];
      const diffOf = (flags, paths = []) => (pairs.length ? changesByTreePair(git(root, ["diff-tree", "--stdin", "-r", ...flags.filter((flag) => !flag.startsWith("--diff-filter")), ...paths], `${pairs.join("\n")}\n`)) : new Map());
      push = { rows, treeOf, changes: diffOf(PLAIN), broken: diffOf(PAIRING, DOC_PATHS) };
    }
    const none = { wrote: new Map(), gone: new Set() };
    const at = new Map(push.rows.length ? [[push.rows[0][0], new Map([[doc, true]])]] : []);
    const history = [];
    for (const [sha, tree, ...parents] of push.rows) {
      for (const [file, present] of at.get(sha) || []) {
        let wrote = false;
        for (const parent of parents) {
          const change = push.changes.get(`${push.treeOf.get(parent)} ${tree}`) || none;
          let next = file;
          let there = present;
          if (present && change.wrote.has(file)) {
            wrote = true;
            next = change.wrote.get(file) ?? file;
            there = change.wrote.get(file) !== null;
          } else if (!present && change.gone.has(file)) there = true;
          if (!at.has(parent)) at.set(parent, new Map());
          const paths = at.get(parent);
          paths.set(next, paths.get(next) || there);
          // With -B the diff may give the doc another source (a doc moved over it): the walk follows that one too.
          const broken = (push.broken.get(`${push.treeOf.get(parent)} ${tree}`) || none).wrote;
          if (present && broken.has(file) && (broken.get(file) ?? file) !== next) {
            const other = broken.get(file) ?? file;
            paths.set(other, paths.get(other) || broken.get(file) !== null);
          }
        }
        if (wrote) history.push({ sha, file });
      }
    }
    const inPush = new Set(push.rows.map(([sha]) => sha));
    const landed = [...at].filter(([sha]) => !inPush.has(sha)).flatMap(([sha, paths]) => [...paths].filter(([, present]) => present).map(([file]) => ({ sha, file })));
    return { history: history.reverse(), landed };
  };
  const writer = (doc, cite, item) => {
    if (shallow) {
      return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites ${cite.cited}:${item.raw}, a number this push wrote, but this clone is shallow, so the check cannot find the commit that wrote it, at ${cite.doc}:${cite.line}. Fix: git fetch --unshallow (or fetch enough history to reach dev/build) and push again.` };
    }
    if (!commitsOf.has(doc)) commitsOf.set(doc, historyOf(doc));
    const key = `${cite.cited}:${item.a}-${item.b}`;
    for (const { sha, file } of commitsOf.get(doc).history) {
      const at = `${sha}:${file}`;
      if (!keysAt.has(at)) {
        const shown = spawnSync("git", ["show", at], { cwd: root, encoding: "utf8", maxBuffer: 512 * 1024 * 1024 });
        const keys = new Set();
        if (shown.status === 0) for (const found of parseCites(doc, shown.stdout, (cited) => ({ file: cited }))) for (const it of found.items) keys.add(`${found.cited}:${it.a}-${it.b}`);
        keysAt.set(at, keys);
      }
      if (!keysAt.get(at).has(key)) continue;
      if (!trees.has(sha)) { const tree = openTree(root, sha); trees.set(sha, { tree, resolve: resolver(tree.paths) }); }
      const { tree, resolve } = trees.get(sha);
      return { sha, tree, file: resolve(cite.cited).file || null };
    }
    return null;
  };
  // Where a doc is on the landing side of the push: a doc renamed in one commit and rewritten in a later one is paired
  // by no single diff from the landing base, but the walk reaches its old path.
  writer.landed = (doc) => {
    if (!commitsOf.has(doc)) commitsOf.set(doc, historyOf(doc));
    return commitsOf.get(doc).landed;
  };
  return writer;
}

const isCommit = (root, rev) => Boolean(rev) && !/^0+$/.test(rev) && gitOk(root, ["rev-parse", "--verify", "--quiet", `${rev}^{commit}`]).status === 0;

// The commits a push is judged from: every landing base (lib/landing-base.js: the remote side of a push to dev/build,
// HEAD itself only for a lane push of a landed head), so drift covers every commit of the push range, not only the
// tip. { commits, why } with commits = [HEAD's parent] and why set when there is no landing base.
function pushBases(root, parents) {
  const { landingBase } = require("./lib/landing-base.js");
  const landing = landingBase(root);
  if (landing.commits) return { commits: landing.commits };
  return { commits: parents.length === 1 ? [parents[0]] : [], why: landing.error };
}

// The rows the gate of a stamp ran: GATES[tier] of scripts/verify/diff-risk.js at the stamped commit (the gate
// refuses a dirty tree, so that file is what ran). The file runs in a context of its own that holds no object of this
// process (its require returns an empty object, and only a JSON string comes back); null when it cannot be read or
// loaded there, or lists no rows for tier.
function gateRowsAt(root, tip, tier) {
  const shown = gitOk(root, ["show", `${tip}:scripts/verify/diff-risk.js`]);
  if (shown.status !== 0) return null;
  const source = `var module = { exports: {} }; var exports = module.exports; var require = function () { return {}; };\n${shown.stdout.replace(/^#!.*/, "")}\n;JSON.stringify(module.exports && module.exports.GATES && module.exports.GATES[${JSON.stringify(tier)}])`;
  let rows;
  try { rows = JSON.parse(require("node:vm").runInNewContext(source, Object.create(null)) ?? "null"); } catch { return null; }
  return Array.isArray(rows) ? rows : null;
}

function run(root, mode, rev) {
  let head;
  let base = null;
  let bases = null;
  let policyBase = null;
  let changed = [];
  let writer = null;
  const hasHead = isCommit(root, "HEAD");
  if (mode === "--policy") {
    const merge = gitOk(root, ["merge-base", "HEAD", rev]);
    if (merge.status !== 0) { console.log(`DOC_LINE_POLICY: HEAD and ${rev} share no commit, so every cites-at marker is listed.`); }
    for (const line of policyNotes(merge.status === 0 ? openTree(root, merge.stdout.trim()) : null, openTree(root, "HEAD"))) console.log(line);
    return 0;
  }
  if (mode === "--staged") {
    changed = changedPaths(root, ["--cached"]);
    if (!changed.length) return 0;
    head = openTree(root, "disk");
    if (hasHead) { base = policyBase = openTree(root, "HEAD"); bases = [{ tree: base, changed, renamed: docRenames(root, ["--cached"]), plain: docRenames(root, ["--cached"], PLAIN) }]; }
  } else if (mode === "--all") {
    head = openTree(root, "disk");
    const parents = hasHead ? parentsOf(root, "HEAD") : [];
    const found = hasHead ? pushBases(root, parents) : { commits: [] };
    // A stamped tip on HEAD's first-parent line stands in for the landing base when its gate ran every check (check 14
    // too) against the landing base it records (refs/gates/base/<tier>/<tree>), and that recorded base is the landing
    // base or the previous such tip: the chain of judged segments is unbroken, so those gates judged the push up to it.
    // The newest tip of the unbroken chain stands in. A stamp with no recorded base, without the all-checks row, or
    // whose recorded base is any other commit (a dev/build commit no gate judged, or a lane commit from before the lane
    // merged dev/build) ends the chain. With no landing base, or two (diverged dev/build tips), no tip stands in. A stamp
    // is a ref any local process can write, the same trust as check 74's. lib/gate-stamps.js loads diff-risk.js of the
    // working tree (its RANK), which is code of the push, so it is loaded only when there are stamps at all.
    let trusted = null;
    // Inside the merge gate (MERGE_GATE=true) no stamp is read: the gate's own run judges from the landing base, which
    // is what its stamp then stands for (check 76).
    if (found.commits.length === 1 && !found.why && process.env.MERGE_GATE !== "true" && gitOk(root, ["for-each-ref", "--count=1", "refs/gates/"]).stdout.trim() !== "") {
      for (const { tip, tree, tier } of require("./lib/gate-stamps.js").stampedSegments(root, found.commits[0])) {
        const ref = (name) => (tier === null ? "" : gitOk(root, ["rev-parse", "--verify", "--quiet", `${name}^{commit}`]).stdout.trim());
        const from = trusted || found.commits[0];
        const gated = ref(`refs/gates/${tier}/${tree}`);
        // The stamp is keyed by tree, but drift depends on history: it counts for the commit its gate ran on, or for a
        // --no-ff merge of that commit onto its recorded base.
        const ranOn = gated === tip || (gated !== "" && parentsOf(root, tip).join(" ") === `${from} ${gated}`);
        if (!ranOn || ref(`refs/gates/base/${tier}/${tree}`) !== from || !(gateRowsAt(root, tip, tier) || []).includes(ALL_CHECKS_ROW)) break;
        trusted = tip;
      }
    }
    if (trusted) found.commits = [trusted];
    if (found.why) note(`DOC_LINE_DRIFT note: no landing base (${found.why}), so drift is read for HEAD's own commit only; run git fetch origin dev/build to check the whole push.`);
    const pushed = process.env.PARENTODO_PUSH_BASE;
    policyBase = isCommit(root, pushed) ? openTree(root, pushed) : found.commits.length ? openTree(root, found.commits[0]) : null;
    // The head is the files on disk, so each base is diffed against the working tree ("git diff <base>"), not against
    // the HEAD commit: a cite fixed on disk but not committed yet is then an edited doc line, as in the push snapshot.
    // Every landing base judges every cite; a number the push wrote is judged at the first commit of the push that holds
    // it (writer below). With no landing base, HEAD^ stands in for one.
    const baseAt = (commit) => ({ commit, tree: openTree(root, commit), changed: changedPaths(root, [commit]), renamed: docRenames(root, [commit]), plain: docRenames(root, [commit], PLAIN) });
    bases = found.commits.map(baseAt);
    if (parents.length === 1 && !found.commits.length) bases.push(baseAt(parents[0]));
    base = bases.length ? bases[0].tree : null;
    // A number the push wrote is judged against the first commit of the push that holds it (a later commit or a merge
    // may move its code).
    if (hasHead) writer = writerOf(root, found.commits.length ? found.commits : parents);
  } else {
    head = openTree(root, rev);
    const parents = parentsOf(root, rev);
    if (parents.length !== 1) return 0;
    base = openTree(root, parents[0]);
    changed = changedPaths(root, [parents[0], rev]);
    bases = [{ tree: base, changed, renamed: docRenames(root, [parents[0], rev]), plain: docRenames(root, [parents[0], rev], PLAIN) }];
  }
  // A doc is read in each base at its own path or the path the -B pairing gives, and also at every other path that a
  // base can give it: the path the pairing without -B gives (a doc that took in a longer doc stays its own doc), and in
  // --all each path the walk reaches on the landing side, in the landing parent it came from (dev/build may since have
  // edited the doc there, replaced it with another doc, or deleted it; an earlier commit of the push may have deleted
  // the doc at its new path; two branches of a merge may bring it from two paths). Each such reading is one more base,
  // and every reading is judged, so a wrong one cannot hide a stale cite.
  const landedTrees = new Map();
  for (const at of [...(bases || [])]) {
    const extra = new Map();
    const docs = [...head.paths.keys()].filter((file) => isCiteDoc(file) && at.changed.includes(file));
    at.tree.load(docs);
    for (const doc of docs) {
      const own = at.renamed.has(doc) ? at.renamed.get(doc).file : at.tree.has(doc) ? doc : null;
      const plain = at.plain.has(doc) ? at.plain.get(doc).file : at.tree.has(doc) ? doc : null;
      const readings = plain !== null && plain !== own ? [{ file: plain }] : [];
      for (const { sha, file } of writer ? writer.landed(doc) : []) {
        if (file === own && sha === at.commit) continue;
        if (!landedTrees.has(sha)) { const tree = openTree(root, sha); landedTrees.set(sha, { tree, resolve: resolver(tree.paths) }); }
        // In an older landing parent a number may be dev/build's (renumbered since): the reading gets the landing
        // base's own doc to tell (vouched in driftFindings).
        const vouchFrom = sha !== at.commit && own !== null ? at.tree.read(own) || "" : undefined;
        readings.push({ file, ...landedTrees.get(sha), vouchFrom });
      }
      if (own === null && readings.length) at.renamed.set(doc, readings.shift());
      if (readings.length) extra.set(doc, readings);
    }
    const most = Math.max(0, ...[...extra.values()].map((readings) => readings.length));
    for (let k = 0; k < most; k += 1) {
      const renamed = new Map(at.renamed);
      for (const [doc, readings] of extra) renamed.set(doc, readings[Math.min(k, readings.length - 1)]);
      bases.push({ ...at, renamed });
    }
  }
  const cites = allCites(head);
  const problems = mode === "--commit" ? [] : eofFindings(head, cites, base);
  const drift = { failures: [], notes: [] };
  for (const at of bases || []) {
    const found = driftFindings(at.tree, head, at.changed, cites, at.only || null, writer, at.renamed);
    drift.failures.push(...found.failures);
    drift.notes.push(...found.notes);
  }
  drift.failures = [...new Set(drift.failures)];
  drift.notes = [...new Set(drift.notes)];
  const policy = mode === "--commit" ? [] : policyNotes(policyBase, head);
  for (const message of [...policy, ...drift.notes]) note(message);
  for (const message of [...problems, ...drift.failures]) console.log(message);
  return problems.length || drift.failures.length ? 1 : 0;
}

function main(argv) {
  const root = process.env.PARENTODO_CHECK_ROOT || git(process.cwd(), ["rev-parse", "--show-toplevel"]).toString("utf8").trim();
  if ((argv[0] === "--commit" || argv[0] === "--policy") && argv[1]) return run(root, argv[0], argv[1]);
  if (argv[0] === "--staged" || argv[0] === "--all") return run(root, argv[0]);
  console.error("usage: check-doc-line-cites.js --staged | --all | --commit <sha> | --policy <base>");
  return 2;
}

if (require.main === module) {
  try { process.exitCode = main(process.argv.slice(2)); } catch (error) { console.error(`DOC_LINE: ${error.message}`); process.exitCode = 2; }
}

module.exports = { parseCites, resolver, occurrences, eofFindings, driftFindings, openTree, allCites, isCiteDoc, lines, markerOf, policyNotes, PIN_DOCS };
