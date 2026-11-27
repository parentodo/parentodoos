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

const { scan } = require("./privacy-code-scan");

const FIX = "remove it: the app ships with no App Tracking Transparency and no location use (owner decision 2026-11-26)";

const inSources = (hit) => /^Parentodo[\\/]Sources[\\/]/.test(hit) || /Bridging-Header/.test(hit);

test("the app does no App Tracking Transparency", () => {
  const { hits, notes } = scan(IOS);
  for (const note of notes) console.log("note: " + note);
  assert.deepEqual(hits.filter((hit) => !inSources(hit)), [], "project.yml, plists, strings, xcconfig, pbxproj or the built Info.plist: " + FIX);
});

test("app Sources write no ATT consent, no login location and call no IP geolocation", () => {
  assert.deepEqual(scan(IOS, { builtPlists: [] }).hits.filter(inSources), [], "sources and bridging header: " + FIX);
});

// One mutant per place a usage description or API can enter the app. Each must be found.
const MUTANTS = {
  "project.yml INFOPLIST_KEY tracking": { "project.yml": "settings:\n  INFOPLIST_KEY_NSUserTrackingUsageDescription: ads\n" },
  "project.yml INFOPLIST_KEY location": { "project.yml": "settings:\n  INFOPLIST_KEY_NSLocationWhenInUseUsageDescription: where\n" },
  "project.yml INFOPLIST_KEY lower-case key": { "project.yml": "INFOPLIST_KEY_nsusertrackingusagedescription: ads\n" },
  "project.yml background location": { "project.yml": "INFOPLIST_KEY_UIBackgroundModes: location\n" },
  "project.yml framework": { "project.yml": "dependencies:\n  - sdk: AppTrackingTransparency.framework\n" },
  "project.yml lower-case framework": { "project.yml": "dependencies:\n  - sdk: apptrackingtransparency.framework\n" },
  "project.yml CoreLocation": { "project.yml": "dependencies:\n  - sdk: CoreLocation.framework\n" },
  "Info.plist tracking": { "Parentodo/Resources/Info.plist": "<key>NSUserTrackingUsageDescription</key><string>ads</string>" },
  "Info.plist location always": { "Parentodo/Resources/Info.plist": "<key>NSLocationAlwaysAndWhenInUseUsageDescription</key><string>x</string>" },
  "Info.plist background location": { "Parentodo/Resources/Info.plist": "<key>UIBackgroundModes</key><array><string>location</string></array>" },
  "InfoPlist.strings tracking": { "Parentodo/Resources/en.lproj/InfoPlist.strings": '"NSUserTrackingUsageDescription" = "ads";' },
  "InfoPlist.strings location": { "Parentodo/Resources/ko.lproj/InfoPlist.strings": '"NSLocationWhenInUseUsageDescription" = "x";' },
  "xcconfig tracking": { "Config/Extra.xcconfig": "INFOPLIST_KEY_NSUserTrackingUsageDescription = ads\n" },
  "xcconfig location": { "Config/Extra.xcconfig": "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription = x\n" },
  "pbxproj tracking setting": { "Parentodo.xcodeproj/project.pbxproj": "INFOPLIST_KEY_NSUserTrackingUsageDescription = ads;" },
  "pbxproj CoreLocation link": { "Parentodo.xcodeproj/project.pbxproj": "/* CoreLocation.framework in Frameworks */" },
  "Objective-C .m source": { "Parentodo/Sources/Bridge/Track.m": "[ATTrackingManager requestTrackingAuthorizationWithCompletionHandler:nil];" },
  "Objective-C .h source": { "Parentodo/Sources/Bridge/Track.h": "#import <AppTrackingTransparency/AppTrackingTransparency.h>" },
  "bridging header": { "Parentodo/Parentodo-Bridging-Header.h": "@import CoreLocation;" },
  "Swift source CLLocationManager": { "Parentodo/Sources/Bridge/Where.swift": "let m = CLLocationManager()" },
  "Swift source lower-case API": { "Parentodo/Sources/Bridge/Track.swift": "atTrackingManager.requestTrackingAuthorization" },
  "Swift source lower-case CoreLocation": { "Parentodo/Sources/Bridge/Where.swift": "import corelocation" },
  "Swift source login city": { "Parentodo/Sources/Bridge/Geo.swift": "let city = user.lastlogincity" },
};

for (const [place, overrides] of Object.entries(MUTANTS)) {
  test("mutant: " + place + " is found", () => {
    const { hits } = scan(IOS, { overrides, builtPlists: [] });
    assert.notDeepEqual(hits, [], "the scan missed " + place);
  });
}

test("mutant: the built Info.plist is checked", () => {
  const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "privacy-built-"));
  const plist = path.join(dir, "Info.plist");
  fs.writeFileSync(plist, "<dict><key>NSUserTrackingUsageDescription</key><string>ads</string></dict>");
  try {
    assert.notDeepEqual(scan(IOS, { builtPlists: [plist] }).hits, [], "the scan missed the built Info.plist");
  } finally {
    fs.rmSync(dir, { recursive: true });
  }
});
