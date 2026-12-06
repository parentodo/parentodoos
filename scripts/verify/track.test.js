"use strict";
// Path enumeration: every tracked path has one track, A (product) or B (the harness), and every top-level name is
// pinned here. A new top-level fails until its owner names the track it belongs to. The classifier is the single table
// in scripts/verify/risk-tier.js, so this file only asks it.
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const test = require("node:test");
const path = require("node:path");
const tool = require("./risk-tier.js");

// The supervisor runs this pin from the base copy with PARENTODO_PIN_ROOT set to the head worktree.
const REPO = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : path.resolve(__dirname, "../..");

// The tracks each top-level name holds today. Both, for a folder that holds product code and harness code (docs holds
// plans and policies; functions holds src and tools; parentodo-ios holds app code and its scripts).
const EXPECTED = {
  ".agents": "B", ".claude": "B", ".firebaserc": "A", ".gitignore": "B", ".mcp.json": "B", [".o" + "mo"]: "B",
  ".ouroboros": "B", ".ouroboros_eval_artifact.md": "B", ".pi": "B", ".serena": "B", ".vscode": "B", "AGENTS.md": "B",
  "CLAUDE.md": "B", "GLOSSARY.md": "B", "Makefile": "B", "README.md": "B", "designs": "A", "docs": "A,B",
  "firebase.json": "A", "firebase.rules-test.json": "A", "firestore.indexes.json": "A", "functions": "A,B",
  "package-lock.json": "B", "package.json": "B", "parentodo-ios": "A,B", "parentodo-web": "A,B", "scripts": "A,B",
  "tokens": "A", "tools": "B",
};

// Representative paths of each rule that decides a track, so a rule edit that moves one is red here even when the
// folder's set of tracks stays the same.
const SAMPLES = {
  "docs/policies/operations/x.md": "B",
  "docs/plans/x.md": "A",
  "parentodo-web/public/index.html": "A",
  "Makefile": "B",
  "scripts/verify/run-checks.sh": "B",
  "functions/src/x.js": "A",
  "functions/tools/x.js": "B",
  "functions/test/x.test.js": "A",
  "functions/package.json": "A",
  "parentodo-ios/ParentodoTests/FooTests.swift": "A",
  "parentodo-ios/scripts/x.test.js": "B",
  "tokens/tokens.json": "A",
  "package.json": "B",
  "project.yml": "A",
  ".github/workflows/x.yml": "B",
  "AGENTS.md": "B",
  "misc/x.py": "MIXED",
};

test("every tracked path has one track, A or B, and every top-level name is pinned", () => {
  const files = execFileSync("git", ["ls-tree", "-r", "-z", "--name-only", "HEAD"], { cwd: REPO, encoding: "utf8", maxBuffer: 512 * 1024 * 1024 }).split("\0").filter(Boolean);
  assert.ok(files.length > 0, "HEAD tracks no file");
  const seen = new Map();
  const mixed = [];
  for (const file of files) {
    const track = tool.trackOf(file);
    if (track === "MIXED") mixed.push(file);
    const top = file.includes("/") ? file.slice(0, file.indexOf("/")) : file;
    if (!seen.has(top)) seen.set(top, new Set());
    seen.get(top).add(track);
  }
  assert.deepEqual(mixed, [], "these tracked paths belong to no rule, so their track is MIXED");
  const actual = Object.fromEntries([...seen].map(([top, tracks]) => [top, [...tracks].sort().join(",")]));
  assert.deepEqual(Object.keys(actual).sort(), Object.keys(EXPECTED).sort(), "a new or removed top-level name: add it to EXPECTED with its track, or name its rule in risk-tier.js");
  for (const [top, tracks] of Object.entries(EXPECTED)) assert.equal(actual[top], tracks, top);
});

test("each rule's representative path keeps its track", () => {
  for (const [file, track] of Object.entries(SAMPLES)) assert.equal(tool.trackOf(file), track, file);
});
