const crypto = require("node:crypto");

// firebase-tools loads no rules when firebase.json lists several Firestore databases,
// so every client write would pass and Rules assertions would fail for the wrong reason.
async function assertEmulatorEnforcesRules({ firestoreHost, projectId, databaseId }) {
  const path = `rulesProbe/${crypto.randomUUID()}`;
  const response = await fetch(
    `http://${firestoreHost}/v1/projects/${projectId}/databases/${databaseId}/documents/${path}`,
    {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ fields: { probe: { booleanValue: true } } }),
    },
  );
  if (response.status !== 403) {
    throw new Error(
      `Firestore emulator at ${firestoreHost} is not enforcing firestore.rules: an unauthenticated write to ${path} `
      + `returned ${response.status}, expected 403. Start the emulators with scripts/verify/run-functions-emulator-suite.sh `
      + "(npm run test:emulator), which loads the rules from firebase.rules-test.json.",
    );
  }
}

module.exports = { assertEmulatorEnforcesRules };
