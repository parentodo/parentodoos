"use strict";
// S4: the account deletion queries need no composite index, and the emulator does not enforce one, so
// this test is the guard. Every query in the account deletion and family purge modules filters or orders
// on one field and is collection-scoped (a collectionGroup query needs a fieldOverrides entry).

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const MODULES = ["account-deletion.js", "account-deletion-steps.js", "family-purge.js"];

function queryFieldProblems(source) {
  const problems = [];
  if (/\bcollectionGroup\s*\(/.test(source)) problems.push("collectionGroup query");
  for (const statement of source.split(";")) {
    const fields = [...statement.matchAll(/\.(?:where|orderBy)\(\s*("[^"]*"|\w+)/g)].map((match) => match[1]);
    if (new Set(fields).size > 1) problems.push(`query on ${fields.join(", ")}`);
  }
  return problems;
}

test("every account deletion query filters on a single field and is collection-scoped", () => {
  for (const name of MODULES) {
    const source = fs.readFileSync(path.join(__dirname, "..", "src", name), "utf8");
    assert.deepEqual(queryFieldProblems(source), [], name);
  }
});

test("the query check flags a two-field query and a collectionGroup query", () => {
  assert.deepEqual(queryFieldProblems('db.collection("a").where("x", "==", 1).where("y", "<=", now).get();'), ['query on "x", "y"']);
  assert.deepEqual(queryFieldProblems('db.collection("a").where("x", "<=", now).orderBy("y").get();'), ['query on "x", "y"']);
  assert.deepEqual(queryFieldProblems('db.collectionGroup("a").where("x", "<=", now).get();'), ["collectionGroup query"]);
  assert.deepEqual(queryFieldProblems('db.collection("a").where(field, "array-contains", uid).get();'), []);
});
