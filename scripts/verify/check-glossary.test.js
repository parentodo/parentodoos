"use strict";
const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");
const { main, scan, compare, isAllowed } = require("./check-glossary");

const REPO = path.resolve(__dirname, "../..");
const SORT = "parentodo-ios/Parentodo/Sources/Views/Setting/SortSettingsView.swift";

// Copied from b710d4f4 (Ship localized guide and todo experiences safely), SortSettingsView.swift lines 30-52:
// the commit that introduced the banned word "assignee" as a code identifier and as UI text.
const PAST_MISTAKE = [
  "    case byAssignee",
  "        case .byAssignee:",
  '            "settings.sort.by_assignee"',
  '            "By Assignee"',
].join("\n");

test("the assignee identifier from b710d4f4 fails with the fix named", () => {
  const hits = scan([{ rel: SORT, text: PAST_MISTAKE }]);
  const problems = compare(hits, {}, { partial: false });
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^GLOSSARY: 'Assignee' is a banned domain word \(CLAUDE\.md Ubiquitous Language\) at .*SortSettingsView\.swift:\d+\./);
  assert.match(problems[0], /Fix: say Member instead/);
});

test("template, todoSet, allSets and setId are banned; Guide is not", () => {
  const hits = scan([
    { rel: "parentodo-ios/Parentodo/Sources/Models/A.swift", text: "let todoSet = 1\nlet x = allSets\nlet setId = 2\nlet myTemplate = 3\nlet guideId = 4\nlet reset = 5" },
  ]);
  assert.equal(hits.get("parentodo-ios/Parentodo/Sources/Models/A.swift").length, 4);
});

test("file and asset names are banned", () => {
  const hits = scan([
    { rel: "parentodo-ios/Parentodo/Resources/Assets.xcassets/todoset_diet.imageset/Contents.json", text: "{}" },
    { rel: "parentodo-ios/Parentodo/Resources/Assets.xcassets/todoset_diet.imageset/todoset_diet.png", text: null },
    { rel: "parentodo-ios/Parentodo/Sources/Views/TodoSetSelectionView.swift", text: "" },
  ]);
  assert.equal(hits.size, 2, "the PNG inside a flagged imageset is not counted twice");
});

test("Apple and GitHub API names are allowed with a reason", () => {
  assert.ok(isAllowed("parentodo-ios/Parentodo/Sources/Views/X.swift", "Image(\"a\").renderingMode(.template)"));
  assert.ok(isAllowed("parentodo-ios/Parentodo/Sources/Models/X.swift", "f.setLocalizedDateFormatFromTemplate(\"Md\")"));
  assert.ok(isAllowed("scripts/release/x.sh", "gh issue edit 1 --assignee @me"));
  assert.ok(!isAllowed("parentodo-ios/Parentodo/Sources/Views/X.swift", "var assignee: String?"));
});

test("a baseline allows existing sites, refuses growth, and asks to lower on shrink", () => {
  const rel = "parentodo-ios/Parentodo/Sources/A.swift";
  const base = { [rel]: { count: 2, reason: "old" } };
  const two = scan([{ rel, text: "assignee\nassignee" }]);
  assert.deepEqual(compare(two, base, { partial: false }), []);
  const three = scan([{ rel, text: "assignee\nassignee\nassignee" }]);
  assert.match(compare(three, base, { partial: false })[0], /3 sites, baseline allows 2/);
  const one = scan([{ rel, text: "assignee" }]);
  assert.match(compare(one, base, { partial: false })[0], /lower its count .* to 1/);
  assert.deepEqual(compare(one, base, { partial: true }), [], "staged mode only checks growth");
  assert.match(compare(two, { [rel]: { count: 2, reason: " " } }, { partial: false })[0], /needs a reason/);
});

test("today's tree passes with the recorded baseline", () => {
  assert.equal(main(["--all"], REPO), 0);
});
