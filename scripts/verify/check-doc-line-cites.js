#!/usr/bin/env node
// Line cites in the docs: "path:12", "path:12-20" and "path:12,40-45" in docs/**/*.md and .agents/**/coverage.txt.
// Historical records (docs/archive/**, docs/data-model-decisions.md, docs/data-model-implementation-gap-report.md)
// describe past state and are not read. A cite counts only when its path names exactly one tracked file (the full
// path, or a path suffix such as chain-shift.js), so a ratio like 4.5:1 or a file name in two folders is never read.
//
// DOC_LINE_EOF: a cited line or range must end within the file. Docs listed in doc-line-cites-baseline.json may keep
//   the counted number of such cites (a ratchet: the count may only go down; --update lowers it).
// DOC_LINE_DRIFT: when a change edits a cited file, the text of each cite into it is read in the parent. When that
//   text sits at exactly one place in the parent and at exactly one other place after the change, the check fails and
//   gives the new number. A cite whose text is gone is reported on descriptor 3 (the terminal), not failed: it needs a
//   person. A merge commit is not checked for drift.
//
// Usage (scripts/verify/checks.d/14-doc-line-cites.sh):
//   check-doc-line-cites.js --staged          the staged change against HEAD (pre-commit)
//   check-doc-line-cites.js --all             every cite on disk; drift of HEAD against HEAD^ (pre-push, CI)
//   check-doc-line-cites.js --commit <sha>    drift of <sha> against its parent, from git objects (replay)
//   check-doc-line-cites.js --update          lower the counts in the baseline after a fix
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const HISTORICAL = /^docs\/archive\/|^docs\/data-model-decisions\.md$|^docs\/data-model-implementation-gap-report\.md$/;
const BASELINE_REL = "scripts/verify/doc-line-cites-baseline.json";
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

// The one tracked file a cited path names: the path itself, or the only tracked file that ends with "/<path>".
function resolver(paths) {
  const byBase = new Map();
  for (const file of paths.keys()) {
    const base = file.slice(file.lastIndexOf("/") + 1);
    if (!byBase.has(base)) byBase.set(base, []);
    byBase.get(base).push(file);
  }
  return (cited) => {
    if (paths.has(cited)) return cited;
    const found = (byBase.get(cited.slice(cited.lastIndexOf("/") + 1)) || []).filter((file) => file.endsWith(`/${cited}`));
    return found.length === 1 ? found[0] : null;
  };
}

// Every cite in a doc: { doc, line, text (the doc line), cited (as written), file, items: [{ a, b, raw, column }] }.
function parseCites(doc, source, resolve) {
  const cites = [];
  lines(source).forEach((text, index) => {
    for (const match of text.matchAll(CITE)) {
      const file = resolve(match[1]);
      if (!file) continue;
      const items = [];
      const listAt = match.index + match[1].length + 1;
      for (const item of match[2].matchAll(/\d+(?:-\d+)?/g)) {
        const [a, b = a] = item[0].split("-").map(Number);
        items.push({ a, b, raw: item[0], column: listAt + item.index });
      }
      cites.push({ doc, line: index + 1, text, cited: match[1], file, items });
    }
  });
  return cites;
}

function allCites(tree) {
  const docs = [...tree.paths.keys()].filter(isCiteDoc);
  tree.load(docs);
  const resolve = resolver(tree.paths);
  return docs.flatMap((doc) => parseCites(doc, tree.read(doc) || "", resolve));
}

const spec = (a, b) => (a === b ? `${a}` : `${a}-${b}`);

// Cites that end past the end of their file, grouped per doc.
function eofFindings(tree, cites) {
  tree.load(cites.map((cite) => cite.file));
  const counts = new Map();
  const findings = [];
  for (const cite of cites) {
    const text = tree.read(cite.file);
    if (text === null) continue;
    const size = lines(text).length;
    if (!counts.has(cite.file)) counts.set(cite.file, size);
    for (const item of cite.items) {
      if (item.a >= 1 && item.a <= item.b && item.b <= size) continue;
      findings.push({ doc: cite.doc, line: cite.line, file: cite.file, raw: item.raw,
        message: `DOC_LINE_EOF: ${cite.doc} cites ${cite.cited}:${item.raw}, but ${cite.file} has ${size} lines, at ${cite.doc}:${cite.line}. `
          + `Fix: point the cite at the line it means (git log -L or git blame on ${cite.file} shows where the text went); for a dated record of code that is gone, write it as \`${cite.cited}\` at <sha>, line N (no colon), or drop the line number.` });
    }
  }
  return findings;
}

function readBaseline(root) {
  const file = path.join(root, BASELINE_REL);
  if (!fs.existsSync(file)) return { docs: {} };
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

// DOC_LINE_EOF findings minus those a baseline doc may keep, plus the ratchet's own problems.
function eofProblems(root, findings, docExists) {
  const baseline = readBaseline(root);
  const perDoc = new Map();
  for (const finding of findings) {
    if (!perDoc.has(finding.doc)) perDoc.set(finding.doc, []);
    perDoc.get(finding.doc).push(finding);
  }
  const problems = [];
  for (const [doc, list] of perDoc) {
    const entry = baseline.docs[doc];
    if (!entry) { problems.push(...list.map((finding) => finding.message)); continue; }
    if (list.length > entry.count) {
      problems.push(...list.map((finding) => finding.message));
      problems.push(`DOC_LINE_EOF: ${doc} has ${list.length} cites past the end of their file, but ${BASELINE_REL} allows ${entry.count}, at ${doc}:${list[0].line}. Fix: correct the new cites above; the count may only go down.`);
    }
  }
  for (const [doc, entry] of Object.entries(baseline.docs)) {
    const now = (perDoc.get(doc) || []).length;
    if (typeof entry.reason !== "string" || !entry.reason.trim()) {
      problems.push(`DOC_LINE_EOF: ${doc} has no reason in ${BASELINE_REL}, at ${BASELINE_REL}:1. Fix: write one sentence on why its cites are not fixed (only a historical record may stay).`);
    }
    if (!docExists(doc)) problems.push(`DOC_LINE_EOF: ${BASELINE_REL} lists ${doc}, which does not exist, at ${BASELINE_REL}:1. Fix: run node scripts/verify/check-doc-line-cites.js --update.`);
    else if (now < entry.count) {
      problems.push(`DOC_LINE_EOF: ${doc} has ${now} cites past the end of their file but ${BASELINE_REL} says ${entry.count}, at ${BASELINE_REL}:1. Fix: run node scripts/verify/check-doc-line-cites.js --update to lower it, and commit the result.`);
    }
  }
  return problems;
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

// Drift of the cites into the changed files between two trees. cites come from the head tree; a cite counts only
// when its doc line is the same in base (else the change edited the cite itself).
function driftFindings(base, head, changed, cites) {
  const touched = new Set(changed.filter((file) => base.has(file) && !isCiteDoc(file)));
  const relevant = cites.filter((cite) => touched.has(cite.file));
  if (!relevant.length) return { failures: [], notes: [] };
  const editedDocs = new Set(changed.filter(isCiteDoc));
  base.load([...touched, ...[...editedDocs].filter((doc) => base.has(doc))]);
  head.load([...touched]);
  const baseDocLines = new Map();
  const failures = [];
  const notes = [];
  for (const cite of relevant) {
    if (editedDocs.has(cite.doc)) {
      if (!baseDocLines.has(cite.doc)) baseDocLines.set(cite.doc, new Set(lines(base.read(cite.doc) || "")));
      if (!baseDocLines.get(cite.doc).has(cite.text)) continue;
    }
    const before = base.read(cite.file);
    const after = head.has(cite.file) ? head.read(cite.file) : null;
    const old = lines(before);
    for (const item of cite.items) {
      if (item.a < 1 || item.b < item.a || item.b > old.length) continue;
      const block = old.slice(item.a - 1, item.b);
      if (occurrences(before, block).length !== 1) continue;
      const now = after === null ? [] : occurrences(after, block);
      const where = `${cite.doc}:${cite.line}`;
      if (now.length === 0) {
        notes.push(`DOC_LINE_DRIFT note: the text that ${where} cites as ${cite.cited}:${item.raw} is gone from ${cite.file} in this change; read the cite and update it by hand.`);
      } else if (now.length === 1 && now[0] !== item.a) {
        const moved = spec(now[0], now[0] + item.b - item.a);
        failures.push(`DOC_LINE_DRIFT: this change moves the text that ${cite.doc} cites as ${cite.cited}:${item.raw} to line ${moved} of ${cite.file}, at ${where}. `
          + `Fix: in ${cite.doc} line ${cite.line}, change "${cite.cited}:${item.raw}" to "${cite.cited}:${moved}"${cite.items.length > 1 ? ` (the item "${item.raw}" of that list)` : ""}.`);
      }
    }
  }
  return { failures, notes };
}

function note(message) {
  try { fs.writeSync(3, `${message}\n`); } catch { process.stderr.write(`${message}\n`); }
}

function changedPaths(root, args) {
  return git(root, ["diff", "--name-only", "--no-renames", "-z", ...args]).toString("utf8").split("\0").filter(Boolean);
}

function parentsOf(root, rev) {
  return git(root, ["rev-list", "--parents", "-n", "1", rev]).toString("utf8").trim().split(" ").slice(1);
}

function run(root, mode, rev) {
  let head;
  let base = null;
  let changed = [];
  if (mode === "--staged") {
    changed = changedPaths(root, ["--cached"]);
    if (!changed.length) return 0;
    head = openTree(root, "disk");
    if (spawnSync("git", ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], { cwd: root }).status === 0) base = openTree(root, "HEAD");
  } else if (mode === "--all") {
    head = openTree(root, "disk");
    const parents = spawnSync("git", ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], { cwd: root }).status === 0 ? parentsOf(root, "HEAD") : [];
    if (parents.length === 1) { base = openTree(root, parents[0]); changed = changedPaths(root, [parents[0], "HEAD"]); }
  } else {
    head = openTree(root, rev);
    const parents = parentsOf(root, rev);
    if (parents.length !== 1) return 0;
    base = openTree(root, parents[0]);
    changed = changedPaths(root, [parents[0], rev]);
  }
  const cites = allCites(head);
  const problems = mode === "--commit" ? [] : eofProblems(root, eofFindings(head, cites), (doc) => head.has(doc));
  const drift = base ? driftFindings(base, head, changed, cites) : { failures: [], notes: [] };
  for (const message of drift.notes) note(message);
  for (const message of [...problems, ...drift.failures]) console.log(message);
  return problems.length || drift.failures.length ? 1 : 0;
}

function update(root) {
  const head = openTree(root, "disk");
  const findings = eofFindings(head, allCites(head));
  const baseline = readBaseline(root);
  const refused = [];
  for (const [doc, entry] of Object.entries(baseline.docs)) {
    const now = findings.filter((finding) => finding.doc === doc).length;
    if (!head.has(doc) || now === 0) delete baseline.docs[doc];
    else if (now < entry.count) entry.count = now;
    else if (now > entry.count) refused.push(`${doc} (${entry.count} -> ${now})`);
  }
  if (refused.length) { console.error(`DOC_LINE_EOF: --update only lowers counts. These grew: ${refused.join("; ")}. Fix: correct the new cites, then run --update again.`); return 1; }
  fs.writeFileSync(path.join(root, BASELINE_REL), `${JSON.stringify(baseline, null, 2)}\n`);
  return 0;
}

function main(argv) {
  const root = process.env.PARENTODO_CHECK_ROOT || git(process.cwd(), ["rev-parse", "--show-toplevel"]).toString("utf8").trim();
  if (argv[0] === "--update") return update(root);
  if (argv[0] === "--commit" && argv[1]) return run(root, "--commit", argv[1]);
  if (argv[0] === "--staged" || argv[0] === "--all") return run(root, argv[0]);
  console.error("usage: check-doc-line-cites.js --staged | --all | --commit <sha> | --update");
  return 2;
}

if (require.main === module) {
  try { process.exitCode = main(process.argv.slice(2)); } catch (error) { console.error(`DOC_LINE: ${error.message}`); process.exitCode = 2; }
}

module.exports = { parseCites, resolver, occurrences, eofFindings, driftFindings, openTree, allCites, isCiteDoc, lines };
