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
//   row "scripts/verify/run-checks.sh --all" (GATES[tier] in scripts/verify/gate-tiers.json at that commit, read as
//   data; a commit without that file is not used) against the landing base it records (refs/gates/base/<tier>/<tree>),
//   that base is the landing base or the previous such tip, and the stamp points at that tip (or the tip is a --no-ff
//   merge of the stamped commit onto that base, with the same tree: a stamp is keyed by tree, but drift depends on
//   history); the newest tip of that unbroken chain counts. A cite that a train re-pointed there is then judged from
//   that tip on, and a cite stale at that tip passes: a link trusts the check 14 that ran at that tip. A stamp with no
//   recorded base (an old stamp) is not used, and the first link that fails ends the chain, so a lane stamp from before
//   the lane merged dev/build also hides a later right one (red when right). Inside the merge gate (MERGE_GATE=true) no
//   stamp is read. A stamp is a ref any local process can write, the same trust as check 74 (MERGE-GATE). When any ref
//   is under refs/gates/, lib/gate-stamps.js loads the working tree's diff-risk.js in this process, as check 74 loads
//   it, so code there can end the check.
// - In a shallow clone a number the push wrote fails ("this clone is shallow"): its writer may be cut off. With no
//   landing base at all (a clone too shallow to reach dev/build) --all judges HEAD^ only and notes it on descriptor 3.
// - A bare-name or suffix cite that the base doc already had, to a file the change moves and edits, resolves to the
//   new path, which the base lacks, so its drift is not read (--staged and --all); DOC_LINE_PATH does not fire either,
//   because the name still resolves.
// - A renamed or copied doc is read in the base at its old path when git diff -B -M -C pairs the two (50% similar or
//   more, whatever diff.renameLimit says; -B also pairs a doc moved over another doc, git mv -f, when either doc is 400
//   bytes or more, git's floor for -B, and both are under docs/ or .agents/; -C also pairs a doc moved away from a path
//   a new stub then takes). It is also read at the path the pairing without -B gives (its own path, when it took in a
//   longer doc), and in --all at each other path the walk (lib/doc-cites-history.js) reaches on the landing side:
//   renamed in one commit and rewritten in a later one, moved onto a path that an earlier commit of the push deleted,
//   brought from two paths by the two sides of a merge, or at its own path in an older landing parent. Each such path
//   is one more reading, and every reading is judged (it can only add failures), so the order the walk lists them in
//   does not matter. A doc is read, and its old cites judged, in the landing parent it came from, whatever dev/build
//   has since put at that path (the same for a doc dev/build deleted at its own path). An old cite of a renamed doc is
//   judged at the base and at the commit of the push that wrote the doc, because the base may hold another doc at the
//   old path; where only that commit finds the text moved (the code moved with the rename and back later), it stays red
//   by hand, with no Fix. The writer of a number the push wrote is looked up back through the doc's paths in every
//   commit and every merge parent of the push (any path, also outside docs/), so written, then renamed with or after
//   the code move, fails. A copy inherits its source's earlier numbers, a doc added at a path that an older doc left
//   (by a delete or a rename away) is read as that doc, as a restored doc is, and a doc that reached its path from
//   another path is read at both, so each can stay red when right, with the by-hand message or with a Fix that would
//   make the right number wrong (check the cite before applying it). Not paired, so a cite in the doc counts as
//   written: a doc renamed and rewritten by more than half in one commit, a doc moved over (or swapped with) a doc it
//   is less than half different from, or one where both docs are under 400 bytes (then read as that doc), a doc whose
//   text another doc takes in when git pairs that doc with a closer source (a short doc appended to a long one, or two
//   docs joined into a new one: the short doc's cites count as written in the result), a doc moved with git mv -f over
//   a doc from a path outside docs/ and .agents/ (read as the overwritten doc), a cite line moved from one doc into
//   another doc of the push, which counts as written in the doc it moved to (a merge resolution or a later commit that
//   moves a lane's stale line into a new doc passes), a copy of a doc that the same commit does not edit (a
//   docs/archive/** doc copied to a live doc; git finds those only with --find-copies-harder), and a doc deleted in one
//   commit and added at another path in a later one, when the diff from the landing base does not pair the two (its
//   text changed by more than half). A reading at an older landing parent leaves a number to the landing base when the
//   diff from the landing base's doc keeps the doc line, as it is, from a line with that number, and the diff from the
//   older doc does not keep it from a line with it there, because dev/build may have renumbered it (a reworded line, or
//   a stale line with the same text as a dev/build line, is still judged). So a dev/build line that dev/build
//   renumbered stays red when right (by hand) when the merge or the lane moves it where that diff no longer keeps it
//   and the push also wrote that number on another line of the doc (the merge moves both cite lines to the end, or puts
//   the lane's line on top); a reworded line that keeps such a number can stay red when right too. The old-cite rule
//   itself still matches a number on any line of the base doc: matched by position, a reworded or swapped line that
//   keeps a stale number would pass.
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
const fs = require("node:fs");
const { PIN_DOCS, isCiteDoc, git, lines, openTree, resolver, parseCites, markerOf, gitOk, allCites, policyNotes, eofFindings } = require("./lib/doc-cites-parse.js");
const { occurrences, driftFindings } = require("./lib/doc-cites-drift.js");
const { changedPaths, PLAIN, docRenames, parentsOf, writerOf } = require("./lib/doc-cites-history.js");
const { trustedTip } = require("./lib/doc-cites-stamps.js");

function note(message) {
  try { fs.writeSync(3, `${message}\n`); } catch { process.stderr.write(`${message}\n`); }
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
    // A stamped tip stands in for the landing base only with exactly one landing base (lib/doc-cites-stamps.js).
    const trusted = found.commits.length === 1 && !found.why ? trustedTip(root, found.commits[0]) : null;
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
