#!/usr/bin/env node
"use strict";
// GLOSSARY: banned domain words (CLAUDE.md "Ubiquitous Language").
//   node scripts/verify/check-glossary.js [--staged|--all]
//   node scripts/verify/check-glossary.js --update-baseline "<reason for each new entry>"
// Banned in code identifiers, string literals, .xcstrings, file names and asset names:
//   template, todoSet, todo_set, assignee, allSets, setId.  Say Guide for template/set, Member for assignee.
// Existing sites are a per-file ratchet in glossary-baseline.json (count + reason). It may only go down.
// Inline suppressions do not exist. An Apple or GitHub API name goes in ALLOW below with a reason.
const fs = require("node:fs");
const path = require("node:path");
const { REPO_ROOT, parseMode, listFiles, readFile } = require("./lib/repo-files");

const BASELINE_REL = "scripts/verify/glossary-baseline.json";
const SCOPE = [
  /^parentodo-ios\/(Parentodo|ParentodoTests|ParentodoUITests|ArchitectureRules)\//,
  /^functions\/(src|test)\//,
  /^functions\/index\.js$/,
  /^scripts\//,
];
const SELF = /^scripts\/verify\/(check-glossary(\.test)?\.js|glossary-baseline\.json|checks\.d\/.*)$/;
// A generated list of repo paths is not prose: a recorded test name or asset folder can hold a banned word, and the
// file that owns the path is where it is judged.
const GENERATED = /^scripts\/verify\/(script-test-deps|functions-test-deps)\.txt$/;
const TEXT_EXT = /\.(swift|js|json|xcstrings|strings|sh|yml|yaml|txt|plist)$/;
const BANNED = [
  { re: /template/i, say: "Guide" },
  { re: /todo[_-]?sets?(?!ting)/i, say: "Guide" },
  { re: /assignee/i, say: "Member" },
  { re: /\ballSets\b/, say: "Guide" },
  { re: /\bsetId\b/, say: "Guide id (guideId)" },
];
// A line matching an allow entry (in the files its "file" regex names, or everywhere) is not a hit.
const ALLOW = [
  { re: /\.template\b|alwaysTemplate/, reason: "SwiftUI/UIKit Image.RenderingMode.template is Apple's API name" },
  { re: /FromTemplate\b/, reason: "DateFormatter.setLocalizedDateFormatFromTemplate is Apple's API name" },
  { re: /--assignee|"assignees?"\s*:|\bgh\b.*assignee|assignee.*\bgh\b/, reason: "GitHub's own assignee field and flag" },
  { file: /^parentodo-ios\/Parentodo\/Sources\/ViewModels\/NewEditViewModel\.swift$/, re: /template/, reason: "DateFormatter date-format template parameter, not a Guide" },
  { file: /^scripts\/verify\/hook-checks\.test\.js$/, re: /\btargetTemplates\b/, reason: "XcodeGen's targetTemplates key, written into the project.yml fixtures of this test" },
  { file: /^scripts\/verify\/privacy-code(-scan|\.test)\.js$/, re: /\btargetTemplates\b|\btemplates: \[/, reason: "XcodeGen's targetTemplates and templates keys: the privacy scan reads a target's sources from them in project.yml" },
  { file: /^scripts\/review\/(lib\/report-rules\.sh|review-receipt-identity\.test\.js)$/, re: /template placeholder/, reason: "a review report that still holds the unfilled report form; the word is about the report, not a Guide" },
  { file: /^parentodo-ios\/Parentodo\/Sources\/Models\/Calendar\+Gregorian\.swift$/, re: /templates/, reason: "comment about DateFormatter date-format templates" },
  { file: /^scripts\/review\/(lib\/merge-shape\.sh|review-receipt-train\.test\.js)$/, re: /--template=|GIT_TEMPLATE_DIR/, reason: "git init's own flag and env var for the files it copies into a new repo, not a Guide" },
  { file: /^scripts\/verify\/arch-ratchet-baseline\.json$/, re: /"Views\/Onboarding\/TodoSetSelectionView\.swift"/, reason: "the ratchet baseline must name the real source path; that file predates the Guide term and is renamed in S5" },
];

function isAllowed(rel, line) {
  return ALLOW.some((a) => (!a.file || a.file.test(rel)) && a.re.test(line));
}

// Remove only the allowed part of a line, so a real banned word next to an Apple API name still counts.
function stripAllowed(rel, line) {
  let out = line;
  for (const a of ALLOW) {
    if (a.file && !a.file.test(rel)) continue;
    out = out.replace(new RegExp(a.re.source, a.re.flags.replace("g", "") + "g"), " ");
  }
  return out;
}

function inScope(rel) {
  return SCOPE.some((s) => s.test(rel)) && !SELF.test(rel) && !GENERATED.test(rel);
}

function scan(files) {
  // files: [{rel, text|null}] -> Map rel -> [{line, word, say, text}]
  const hits = new Map();
  for (const { rel, text } of files) {
    if (!inScope(rel)) continue;
    const found = [];
    // An .imageset folder name is one asset name: count it on Contents.json, not on every PNG inside.
    const pngInImageset = /\.imageset\/(?!Contents\.json$)/.test(rel);
    for (const b of BANNED) {
      if (!pngInImageset && b.re.test(rel)) found.push({ line: 0, word: rel.match(b.re)[0], say: b.say, text: "(file or asset name)" });
    }
    if (text !== null && text !== undefined && TEXT_EXT.test(rel)) {
      text.split("\n").forEach((line, i) => {
        const rest = stripAllowed(rel, line);
        for (const b of BANNED) {
          const m = b.re.exec(rest);
          if (m) found.push({ line: i + 1, word: m[0], say: b.say, text: line.trim().slice(0, 100) });
        }
      });
    }
    if (found.length) hits.set(rel, found);
  }
  return hits;
}

function loadBaseline(root) {
  const p = path.join(root, BASELINE_REL);
  return fs.existsSync(p) ? JSON.parse(fs.readFileSync(p, "utf8")).files || {} : {};
}

function compare(hits, baseline, { partial }) {
  const problems = [];
  for (const [rel, found] of hits) {
    const allowed = baseline[rel] ? baseline[rel].count : 0;
    if (found.length > allowed) {
      // With a baseline the first `allowed` sites are old; report every site after them. Without one, report all.
      for (const f of found.slice(allowed)) {
        const where = f.line ? `${rel}:${f.line}` : rel;
        problems.push(
          `GLOSSARY: '${f.word}' is a banned domain word (CLAUDE.md Ubiquitous Language) at ${where}${allowed ? ` (${found.length} sites, baseline allows ${allowed})` : ""}. Fix: say ${f.say} instead, in identifiers, strings, file and asset names. Apple/GitHub API names go in ALLOW in scripts/verify/check-glossary.js with a reason. [${f.text}]`,
        );
      }
    } else if (!partial && found.length < allowed) {
      problems.push(`GLOSSARY: ${rel} now has ${found.length} banned sites (baseline ${allowed}). Fix: lower its count in ${BASELINE_REL} to ${found.length}`);
    }
  }
  if (!partial) {
    for (const rel of Object.keys(baseline)) {
      if (!hits.has(rel)) problems.push(`GLOSSARY: ${rel} has no banned sites left. Fix: delete its entry in ${BASELINE_REL}`);
    }
  }
  for (const [rel, e] of Object.entries(baseline)) {
    if (!(e && typeof e.reason === "string" && e.reason.trim())) problems.push(`GLOSSARY: baseline entry ${rel} needs a reason at ${BASELINE_REL}. Fix: write why the site stays`);
  }
  return problems;
}

function updateBaseline(root, hits, reason) {
  const old = loadBaseline(root);
  const files = {};
  for (const rel of [...hits.keys()].sort()) {
    const count = hits.get(rel).length;
    if (old[rel] && count > old[rel].count) throw new Error(`${rel} grew from ${old[rel].count} to ${count}; fix the new sites instead of raising the baseline`);
    files[rel] = { count, reason: old[rel] ? old[rel].reason : reason };
  }
  const doc = {
    comment: "Ratchet for GLOSSARY: banned domain words per file. Counts may only go down. A new entry needs a reason; raising a count is refused.",
    files,
  };
  fs.writeFileSync(path.join(root, BASELINE_REL), JSON.stringify(doc, null, 2) + "\n");
}

function main(argv, root = REPO_ROOT) {
  const ui = argv.indexOf("--update-baseline");
  const mode = parseMode(argv.filter((a) => a === "--staged" || a === "--all"));
  const rels = listFiles(mode, root).filter(inScope);
  const hits = scan(rels.map((rel) => ({ rel, text: TEXT_EXT.test(rel) ? readFile(mode, rel, root) : null })));
  if (ui >= 0) {
    const reason = argv[ui + 1];
    if (!reason || reason.startsWith("--")) {
      console.error('GLOSSARY: --update-baseline needs a reason for new entries. Fix: --update-baseline "<why these sites stay>"');
      return 2;
    }
    updateBaseline(root, hits, reason);
    return 0;
  }
  const problems = compare(hits, loadBaseline(root), { partial: mode === "staged" });
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, scan, compare, inScope, isAllowed, BANNED, ALLOW };
