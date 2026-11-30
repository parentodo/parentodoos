"use strict";
// Cite parsing for check 14 (scripts/verify/check-doc-line-cites.js): which files are cite docs, the cite syntax, the
// trees cites are read in, and the findings that need no history (DOC_LINE_EOF, DOC_LINE_PATH, DOC_LINE_AMBIGUOUS,
// DOC_LINE_PIN, DOC_LINE_POLICY).
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const HISTORICAL = /^docs\/archive\/|^docs\/data-model-decisions\.md$|^docs\/data-model-implementation-gap-report\.md$/;
const PIN = /^<!-- cites-at: ([0-9a-f]{7,40}) -->$/;
const PIN_DOCS = /^docs\/research\/(?:.+\/)?[^/]*\d{4}-\d{2}-\d{2}[^/]*\.md$|^docs\/figma-sync\/baseline-\d{4}-\d{2}-\d{2}[^/]*\.md$/;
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


module.exports = { HISTORICAL, PIN, PIN_DOCS, isCiteDoc, CITE, git, lines, openTree, resolver, parseCites, markerOf, gitOk, allCites, policyNotes, spec, eofFindings };
