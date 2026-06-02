const assert = require("node:assert/strict");
const fs = require("node:fs");

const indexes = JSON.parse(fs.readFileSync("firestore.indexes.json", "utf8"));
const activityIndexes = indexes.indexes.filter((index) => index.collectionGroup === "activities");
const activityTimestampFields = new Set(["created_at", "createdAt"]);

assert.ok(
  activityIndexes.some((index) =>
    index.queryScope === "COLLECTION_GROUP" &&
    index.fields.length === 1 &&
    activityTimestampFields.has(index.fields[0].fieldPath) &&
    index.fields[0].order === "DESCENDING"
  ),
  "activities collection group must include a created_at/createdAt DESC feed index"
);

assert.equal(
  activityIndexes.some((index) => index.fields.some((field) => field.fieldPath === "todo_id")),
  false,
  "base activity feed index must not depend on nonexistent todo_id"
);

assert.equal(
  activityIndexes.some((index) => index.fields.some((field) => field.fieldPath === "occurred_at")),
  false,
  "base activity feed index must use created_at, not occurred_at"
);

console.log("Activity feed index uses created_at DESC and no legacy todo_id/occurred_at fields.");
