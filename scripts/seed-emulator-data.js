#!/usr/bin/env node
// Seed test data into Firebase Emulators.
// Requires Node.js 18+ (native fetch).
//
// Usage: node scripts/seed-emulator-data.js

const AUTH_URL = "http://127.0.0.1:9099";
const FIRESTORE_URL = "http://127.0.0.1:8080";
const PROJECT_ID = "parentodo-4e4c6";
const DATABASE_ID = "parentodo-dev";

async function main() {
  // 1. Create test user via Auth emulator REST API
  const signUpRes = await fetch(
    `${AUTH_URL}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        email: "test@parentodo.dev",
        password: "test1234",
        returnSecureToken: true,
      }),
    }
  );

  if (!signUpRes.ok) {
    const err = await signUpRes.text();
    console.error("Failed to create test user:", err);
    process.exit(1);
  }

  const { localId: uid } = await signUpRes.json();
  console.log(`Created test user: ${uid} (test@parentodo.dev / test1234)`);

  // 2. Create user document in Firestore (named database: parentodo-dev)
  const userDoc = {
    fields: {
      uid: { stringValue: uid },
      email: { stringValue: "test@parentodo.dev" },
      onboarded: { booleanValue: false },
      locale: { stringValue: "en_US" },
      family_id: { nullValue: null },
      member_id: { nullValue: null },
      created_at: { timestampValue: new Date().toISOString() },
      updated_at: { timestampValue: new Date().toISOString() },
      signUpDate: { timestampValue: new Date().toISOString() },
      lastLoginDate: { timestampValue: new Date().toISOString() },
    },
  };

  const firestoreRes = await fetch(
    `${FIRESTORE_URL}/v1/projects/${PROJECT_ID}/databases/${DATABASE_ID}/documents/users/${uid}`,
    {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(userDoc),
    }
  );

  if (!firestoreRes.ok) {
    const err = await firestoreRes.text();
    console.error("Failed to create user document:", err);
    process.exit(1);
  }

  console.log("Created user document in Firestore");
  console.log("\nTest credentials:");
  console.log("  Email:    test@parentodo.dev");
  console.log("  Password: test1234");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
