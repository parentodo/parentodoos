"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { BASELINE, SOURCES, entry, doc, scratchRepo, runCheck, LAYER_CONFIG, layerConfig, newEntries, repoWithConfig } = require("./check-arch-ratchet-raise.fixture");

// A lane merges dev/build: the staged baseline is judged against both parents (review r2 finding 4).
const NEW_ID = { UI_NEW_RULE: { "Models/A.swift": entry(2) } };

/** A repo on branch "lane" that is mid-merge with "devbuild", which adds UI_NEW_RULE and lowers Models/A.swift of NO_RAW_NOW. */
function midMerge(t, { laneEdit } = {}) {
  const repo = scratchRepo(t, "base");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(3), "Models/B.swift": entry(1) } }));
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "old ids");
  repo.git("checkout", "-q", "-b", "devbuild");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/B.swift": entry(1) }, ...NEW_ID }));
  repo.git("commit", "-qam", "dev/build ratchets a new id and shrinks an old entry");
  repo.git("checkout", "-q", "-b", "lane", "base");
  repo.put("notes.txt", "lane\n");
  if (laneEdit) laneEdit(repo);
  repo.git("add", "-A");
  repo.git("commit", "-qm", "lane work");
  repo.git("merge", "-q", "--no-commit", "--no-ff", "devbuild");
  return repo;
}

test("--staged in a merge: ids and shrinks that come from the merged side are not new", (t) => {
  const repo = midMerge(t);
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

test("--staged in a merge: an old entry raised above both parents fails", (t) => {
  const repo = midMerge(t);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(4), "Models/B.swift": entry(1) }, ...NEW_ID }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the NO_RAW_NOW baseline raises Models\/A\.swift from 3 to 4/);
});

test("--staged in a merge: a new entry that neither parent has fails, for the merged id too", (t) => {
  const repo = midMerge(t);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/B.swift": entry(1) }, UI_NEW_RULE: { "Models/A.swift": entry(2), "Models/Z.swift": entry(1) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/Z\.swift \(1\)/);
});

test("--staged in a merge: an entry above the merged side's count fails", (t) => {
  const repo = midMerge(t);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/B.swift": entry(1) }, UI_NEW_RULE: { "Models/A.swift": entry(3) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline raises Models\/A\.swift from 2 to 3/);
});

test("--staged in a merge: renaming a ratcheted id in the merge result gives no exception for the new id", (t) => {
  const repo = midMerge(t);
  repo.put(LAYER_CONFIG, layerConfig(["RENAMED_RULE", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ RENAMED_RULE: { "Models/A.swift": entry(2), "Models/B.swift": entry(1) }, ...NEW_ID }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the RENAMED_RULE baseline adds a new entry for Models\/A\.swift/);
});

test("--staged in a merge: a shrink below both parents still denies an id new to both", (t) => {
  const repo = midMerge(t);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE", "BRAND_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1), "Models/B.swift": entry(1) }, ...NEW_ID, BRAND_NEW_RULE: { "Models/A.swift": entry(1) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the BRAND_NEW_RULE baseline adds a new entry for Models\/A\.swift/);
});

test("--staged in a merge: an id new to both parents with unchanged entries passes", (t) => {
  const repo = midMerge(t);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE", "BRAND_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/B.swift": entry(1) }, ...NEW_ID, BRAND_NEW_RULE: { "Models/A.swift": entry(1) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

test("--staged in a merge: a file renamed on the merged side keeps its entry; a raised count after the move fails", (t) => {
  const repo = scratchRepo(t, "base");
  repo.git("checkout", "-q", "-b", "devbuild");
  repo.git("mv", `${SOURCES}/Models/A.swift`, `${SOURCES}/Models/Z.swift`);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/Z.swift": entry(1) } }));
  repo.git("add", "-A");
  repo.git("commit", "-qm", "rename");
  repo.git("checkout", "-q", "-b", "lane", "base");
  repo.put("notes.txt", "lane\n");
  repo.git("add", "-A");
  repo.git("commit", "-qm", "lane work");
  repo.git("merge", "-q", "--no-commit", "--no-ff", "devbuild");
  assert.strictEqual(runCheck(repo.root, "--staged").status, 0);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/Z.swift": entry(2) } }));
  repo.git("add", "-A");
  const raisedAfter = runCheck(repo.root, "--staged");
  assert.strictEqual(raisedAfter.status, 1, raisedAfter.out);
});

test("--staged in a merge: a merged side whose baseline cannot be read gives the HEAD-only judgment", (t) => {
  const repo = midMerge(t);
  const emptyTree = repo.git("mktree", "--missing").trim();
  const unreadable = repo.git("commit-tree", "-m", "no baseline there", emptyTree).trim();
  fs.writeFileSync(path.join(repo.root, ".git", "MERGE_HEAD"), `${unreadable}\n`);
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(2\)/);
});

// No past instance: the older-set gate had no test of its own; the rule sources never mention OTHER_RULE here, so only the set check can deny.
test("--staged: an id of the older set missing from the newer set alone gives no exception", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW", "OTHER_RULE"]);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(2\)/);
});