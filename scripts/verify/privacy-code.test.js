// Privacy code (owner decisions 2026-11-25/26, docs/policies/privacy/2026-11-26-app-privacy-answers.md):
// - PrivacyInfo.xcprivacy states exactly the checked-in list in fixtures/privacy-manifest-expected.json, so a drift
//   between the manifest and the App Store Connect answers fails here;
// - the app does no App Tracking Transparency: no framework link, no usage string, no attConsentStatus write;
// - the app writes no login location (lastLoginCity, lastLoginCountry) and calls no IP geolocation service.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const ROOT = path.resolve(__dirname, "../..");
const IOS = path.join(ROOT, "parentodo-ios");
const PURPOSE_PREFIX = "NSPrivacyCollectedDataTypePurpose";

function manifestSummary() {
  const json = execFileSync("plutil", ["-convert", "json", "-o", "-", path.join(IOS, "Parentodo/Resources/PrivacyInfo.xcprivacy")]);
  const plist = JSON.parse(json);
  const collected = {};
  for (const entry of plist.NSPrivacyCollectedDataTypes) {
    const type = entry.NSPrivacyCollectedDataType;
    assert.ok(!(type in collected), `${type} is listed twice`);
    collected[type] = {
      linked: entry.NSPrivacyCollectedDataTypeLinked,
      tracking: entry.NSPrivacyCollectedDataTypeTracking,
      purposes: entry.NSPrivacyCollectedDataTypePurposes.map((purpose) => purpose.replace(PURPOSE_PREFIX, "")).sort(),
    };
  }
  const accessedAPIs = Object.fromEntries(plist.NSPrivacyAccessedAPITypes.map((entry) => [
    entry.NSPrivacyAccessedAPIType, [...entry.NSPrivacyAccessedAPITypeReasons].sort(),
  ]));
  return { NSPrivacyTracking: plist.NSPrivacyTracking, NSPrivacyTrackingDomains: plist.NSPrivacyTrackingDomains, collected, accessedAPIs };
}

test("PrivacyInfo.xcprivacy states exactly the checked-in data types, purposes and API reasons", () => {
  const expected = JSON.parse(fs.readFileSync(path.join(__dirname, "fixtures/privacy-manifest-expected.json"), "utf8"));
  assert.deepEqual(manifestSummary(), expected,
    "PrivacyInfo.xcprivacy and fixtures/privacy-manifest-expected.json differ. Change both together, and the App Store Connect answers with them");
});

test("the app does no App Tracking Transparency", () => {
  assert.doesNotMatch(fs.readFileSync(path.join(IOS, "project.yml"), "utf8"), /AppTrackingTransparency/);
  assert.doesNotMatch(fs.readFileSync(path.join(IOS, "Parentodo/Resources/Info.plist"), "utf8"), /NSUserTrackingUsageDescription/);
});

test("app Sources write no ATT consent, no login location and call no IP geolocation", () => {
  const forbidden = /AppTrackingTransparency|ATTrackingManager|attConsentStatus|lastLoginCity|lastLoginCountry|freeipapi/;
  const hits = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".swift") && forbidden.test(fs.readFileSync(full, "utf8"))) hits.push(path.relative(IOS, full));
    }
  };
  walk(path.join(IOS, "Parentodo/Sources"));
  assert.deepEqual(hits, [], "remove the ATT or login-location code from these files");
});
