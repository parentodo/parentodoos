const assert = require("node:assert/strict");
const fs = require("node:fs");

const indexConfig = JSON.parse(fs.readFileSync("firestore.indexes.json", "utf8"));
const repositorySource = fs.readFileSync(
  "parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift",
  "utf8"
);

const timestampFields = new Set(["created_at", "createdAt"]);
const activityIndexes = indexConfig.indexes.filter(
  (index) => index.collectionGroup === "activities"
);

const feedIndexes = activityIndexes.filter(
  (index) =>
    index.queryScope === "COLLECTION_GROUP" &&
    index.fields.length === 1 &&
    timestampFields.has(index.fields[0].fieldPath) &&
    index.fields[0].order === "DESCENDING"
);
assert.equal(
  feedIndexes.length,
  0,
  "activities collection group must not define an unnecessary one-field created_at/createdAt DESC composite index"
);

assert.equal(
  activityIndexes.some((index) => index.fields.some((field) => field.fieldPath === "todo_id")),
  false,
  "activity feed indexes must not require nonexistent todo_id"
);

assert.equal(
  activityIndexes.some((index) => index.fields.some((field) => field.fieldPath === "occurred_at")),
  false,
  "activity feed indexes must use created_at/createdAt, not occurred_at"
);

const queryMatch = repositorySource.match(
  /func fetchActivityFeed[\s\S]*?\.collection\("activities"\)[\s\S]*?\.getDocuments\(source: \.server\)/
);

assert.ok(queryMatch, "TodoRepository.fetchActivityFeed must query family activities");

const queryBody = queryMatch[0];

assert.match(
  queryBody,
  /\.order\(by: "created_at", descending: true\)/,
  "activity feed query must order by created_at descending"
);

assert.doesNotMatch(
  queryBody,
  /whereField\("todo_id"|order\(by: "todo_id"/,
  "base activity feed query must not filter or order by todo_id"
);

console.log("Activity feed query/index contract uses created_at DESC and does not require todo_id.");
