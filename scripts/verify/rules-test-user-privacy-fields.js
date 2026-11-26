// User document privacy fields (owner decisions 2026-11-25/26, App Privacy answers):
// - attConsentStatus: the app no longer asks for tracking, so the Rules refuse the field. An old build writes it only
//   through its ATT screen with try? and moves on (ATTPromptView before this change), so refusing breaks nothing.
// - lastLoginCity / lastLoginCountry: the app writes them no more, but builds from before 2026-11-10 still send them
//   in the sign-in write, so the Rules keep accepting them; refusing would break those builds' sign-in.
const {
  seedAdmin,
  s,
  ts,
  commit,
  withServerTimestamps,
  expectAllowed,
  expectDenied,
  signUp,
  userDoc,
} = require("./rules-test-harness");

async function run() {
  const acceptedFailures = [];
  async function expectTrackedAllowed(label, promise) {
    try {
      await expectAllowed(label, promise);
    } catch (error) {
      acceptedFailures.push(error.message);
    }
  }
  function create(user, overrides) {
    return commit([{ path: `users/${user.localId}`, fields: userDoc(null, null, { uid: s(user.localId), ...overrides }), currentDocument: { exists: false } }], user.idToken);
  }
  function signInUpdate(user, extra) {
    const literal = withServerTimestamps({ locale: s("en_US"), ...extra }, ["lastLoginDate", "updated_at"]);
    return commit([{
      path: `users/${user.localId}`, fields: literal.fields, transforms: literal.transforms,
      updateMask: ["lastLoginDate", "locale", "updated_at", ...Object.keys(extra)],
    }], user.idToken);
  }

  const attCreate = await signUp("privacy-att-create");
  await expectDenied("user create carrying attConsentStatus is denied", create(attCreate, { attConsentStatus: s("authorized") }));
  await expectTrackedAllowed("user create without attConsentStatus is allowed", create(attCreate, {}));

  const attUpdate = await signUp("privacy-att-update");
  await seedAdmin(`users/${attUpdate.localId}`, userDoc(null, null, { uid: s(attUpdate.localId) }));
  await expectDenied("an old build's ATT write (attConsentStatus update) is denied", signInUpdate(attUpdate, { attConsentStatus: s("denied") }));

  const legacyAtt = await signUp("privacy-att-legacy");
  await seedAdmin(`users/${legacyAtt.localId}`, userDoc(null, null, { uid: s(legacyAtt.localId), attConsentStatus: s("authorized") }));
  await expectTrackedAllowed("sign-in update on a user document that already holds attConsentStatus is allowed", signInUpdate(legacyAtt, {}));

  const oldCreate = await signUp("privacy-location-create");
  await expectTrackedAllowed("an old build's sign-in create with lastLoginCity and lastLoginCountry is still allowed",
    create(oldCreate, { lastLoginCity: s("Seoul"), lastLoginCountry: s("KR") }));
  const oldUpdate = await signUp("privacy-location-update");
  await seedAdmin(`users/${oldUpdate.localId}`, userDoc(null, null, { uid: s(oldUpdate.localId) }));
  await expectTrackedAllowed("an old build's sign-in update with lastLoginCity and lastLoginCountry is still allowed",
    signInUpdate(oldUpdate, { lastLoginCity: s("Seoul"), lastLoginCountry: s("KR") }));

  if (acceptedFailures.length > 0) throw new Error(acceptedFailures.join("\n"));
}

module.exports = { run };
