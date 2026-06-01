#!/usr/bin/env node
"use strict";

const assert = require("assert");
const {
  discoverDataModelFiles,
  isCodeFile,
  isExcludedPath,
} = require("./discover-data-model-code-files");

assert.strictEqual(isCodeFile("parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift"), true);
assert.strictEqual(isCodeFile("docs/data-model-decisions.md"), false);
assert.strictEqual(isExcludedPath("docs/data-model-decisions.md"), true);
assert.strictEqual(isExcludedPath("parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift"), false);

const trackedFiles = [
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
  "parentodo-ios/Parentodo/Sources/ViewModels/HomeViewModel.swift",
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift",
  "parentodo-ios/firestore.rules",
  "firestore.indexes.json",
  "docs/data-model-decisions.md",
];

const contents = {
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift": `
    enum ShiftIntent { case none }
    struct AnchorRef { let memberId: String }
  `,
  "parentodo-ios/Parentodo/Sources/ViewModels/HomeViewModel.swift": `
    final class HomeViewModel {}
  `,
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift": `
    final class TodoRepository {
      func fetchTodos() {}
      let db = Firestore.firestore()
    }
  `,
  "parentodo-ios/firestore.rules": `
    match /family/{familyId}/todos/{todoId} {
      allow read: if true;
    }
  `,
  "firestore.indexes.json": `
    {"indexes":[{"collectionGroup":"todos","fields":[{"fieldPath":"status"}]}]}
  `,
  "docs/data-model-decisions.md": `
    struct Todo { var shiftIntent: ShiftIntent }
  `,
  "scratch/UntrackedModel.swift": `
    struct Todo { let id: String }
  `,
};

const discovered = discoverDataModelFiles({
  trackedFiles,
  readFile: (filePath) => contents[filePath] || "",
});

assert.deepStrictEqual(discovered.map((file) => file.path), [
  "firestore.indexes.json",
  "parentodo-ios/firestore.rules",
  "parentodo-ios/Parentodo/Sources/Models/DataModelPolicy.swift",
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift",
]);

const policy = discovered.find((file) => file.path.endsWith("DataModelPolicy.swift"));
assert.ok(policy.reasons.some((reason) => reason.startsWith("context-path:")));
assert.ok(policy.reasons.some((reason) => reason.startsWith("content:")));
assert.deepStrictEqual(policy.matchedTerms, ["AnchorRef", "ShiftIntent"]);

const paths = new Set(discovered.map((file) => file.path));
assert.strictEqual(paths.has("docs/data-model-decisions.md"), false);
assert.strictEqual(paths.has("scratch/UntrackedModel.swift"), false);
assert.strictEqual(paths.has("parentodo-ios/Parentodo/Sources/ViewModels/HomeViewModel.swift"), false);

console.log(`Discovered ${discovered.length} tracked data-model code files in fixture.`);
