#!/usr/bin/env node
// Firestore Security Rules regression tests using only emulator REST APIs.
// Run: firebase emulators:exec --only auth,firestore --project parentodo-4e4c6 "node scripts/verify/test-firestore-rules.js"

const {
  AUTH_URL,
  FIRESTORE_URL,
  PROJECT_ID,
  DATABASE_ID,
  BASE,
  DOCUMENT_NAME_BASE,
  admin,
  adminApp,
  adminDb,
  decodeValue,
  seedAdmin,
  readAdmin,
  s,
  i,
  d,
  b,
  ts,
  arr,
  map,
  n,
  minutesFromNow,
  withServerTimestamps,
  passed,
  signUp,
  firestore,
  commit,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
  bootstrapParentDoc,
  bootstrapChildDoc,
  validTodo,
  validGuideTodo,
  guideSubscription,
  activity,
  guideOperationTodoCreate,
  operationPayload,
  operationDoc,
  markPassed,
  getPassed,
  shutdown,
} = require("./rules-test-harness");
const families = require("./rules-test-families");
const todos = require("./rules-test-todos");
const todoLifecycle = require("./rules-test-todo-lifecycle");
const restoreWindow = require("./rules-test-restore-window");
const customTodos = require("./rules-test-custom-todos");
const userPrivacyFields = require("./rules-test-user-privacy-fields");
const lifecycleOperations = require("./rules-test-lifecycle-operations");
const invites = require("./rules-test-invites");
const legacyDeparture = require("./rules-test-legacy-departure");
const operationDrains = require("./rules-test-operation-drains");
const accountDeletion = require("./rules-test-account-deletion");
const departedOperations = require("./rules-test-departed-operations");

async function main() {
  const ctx = await families.run();
  await todos.run(ctx);
  await todoLifecycle.runLifecycleUpdateMatrix(ctx);
  await restoreWindow.run(ctx);
  await customTodos.run(ctx);
  await userPrivacyFields.run(ctx);
  await lifecycleOperations.run(ctx);
  await operationDrains.run(ctx);
  await departedOperations.run(ctx);
  await invites.run(ctx);
  await legacyDeparture.run(ctx);
  await accountDeletion.run();

  console.log(`Firestore rules tests passed: ${getPassed()}`);
}

main()
  .catch((error) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(() => shutdown());
