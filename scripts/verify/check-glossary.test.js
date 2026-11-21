"use strict";
const assert = require("node:assert/strict");
const test = require("node:test");
const { scan, compare, isAllowed } = require("./check-glossary");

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
  assert.equal(problems.length, 4, "every site is reported");
  assert.match(problems[0], /^GLOSSARY: 'Assignee' is a banned domain word \(CLAUDE\.md Ubiquitous Language\) at .*SortSettingsView\.swift:\d+\./);
  assert.match(problems[0], /Fix: say Member instead/);
});

test("template, todoSet, allSets and setId are banned; Guide is not", () => {
  const hits = scan([
    { rel: "parentodo-ios/Parentodo/Sources/Models/A.swift", text: "let todoSet = 1\nlet x = allSets\nlet setId = 2\nlet myTemplate = 3\nlet guideId = 4\nlet reset = 5" },
  ]);
  assert.equal(hits.get("parentodo-ios/Parentodo/Sources/Models/A.swift").length, 4);
});

test("todo settings is not a todo set; TodoSet, todoset_admin and todo-sets are", () => {
  const rel = "parentodo-ios/Parentodo/Sources/A.swift";
  const ok = scan([{ rel, text: "struct TodoSettingsView {}\nlet todo_settings = 1\nlet todoSettingsSpacing = 2" }]);
  assert.equal(ok.size, 0);
  for (const bad of ["struct TodoSet {}", "let todoset_admin = 1", "let a = \"todo-sets\"", "let todoSetCount = 1", "let todosetselection = 1"]) {
    assert.equal(scan([{ rel, text: bad }]).get(rel)?.length, 1, bad);
  }
});

test("an allowed Apple name does not hide a real banned word on the same line", () => {
  const rel = "parentodo-ios/Parentodo/Sources/Views/X.swift";
  assert.equal(scan([{ rel, text: "Image(\"a\").renderingMode(.template)" }]).size, 0);
  assert.equal(scan([{ rel, text: "let assignee = img.renderingMode(.template)" }]).get(rel).length, 1);
});

test("every site above the baseline is reported, not only the last", () => {
  const rel = "parentodo-ios/Parentodo/Sources/A.swift";
  const hits = scan([{ rel, text: "assignee\nassignee\nassignee" }]);
  assert.equal(compare(hits, { [rel]: { count: 1, reason: "old" } }, { partial: true }).length, 2);
  assert.equal(compare(hits, {}, { partial: true }).length, 3);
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

// Review misc-r2 should-fix 3: the targetTemplates allow had no file scope, so it hid the word in app code too.
test("XcodeGen's targetTemplates is allowed only in the hook-checks test fixtures", () => {
  const line = "    let targetTemplates = guides\n";
  assert.equal(scan([{ rel: "parentodo-ios/Parentodo/Sources/Views/Main/HomeView.swift", text: line }]).size, 1);
  assert.equal(scan([{ rel: "scripts/verify/hook-checks.test.js", text: "const YML = `targetTemplates:\\n  App:`;\n" }]).size, 0);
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

