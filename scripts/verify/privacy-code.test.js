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

const { scan, scanBuilt } = require("./privacy-code-scan");
const SCANNER = path.join(__dirname, "privacy-code-scan.js");

const FIX = "remove it: the app ships with no App Tracking Transparency and no location use (owner decision 2026-11-26)";

const inSources = (hit) => /\.(swift|h|m|mm): /i.test(hit);

test("the app does no App Tracking Transparency", () => {
  assert.deepEqual(scan(IOS).hits.filter((hit) => !inSources(hit)), [], "project.yml, plists, strings, xcconfig or pbxproj: " + FIX);
});

test("app Sources write no ATT consent, no login location and call no IP geolocation", () => {
  assert.deepEqual(scan(IOS).hits.filter(inSources), [], "every source file a shipping target compiles: " + FIX);
});

// A fake parentodo-ios on disk, so these cases prove which files the scan reads (an override skips that choice).
// It sits in a fresh folder, so a path starting ../ is a file outside parentodo-ios. links: relative path -> symlink target.
function iosFixture(t, projectYml, files, links = {}) {
  const root = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "privacy-ios-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const dir = path.join(root, "parentodo-ios");
  fs.mkdirSync(dir);
  fs.writeFileSync(path.join(dir, "project.yml"), projectYml);
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), text);
  }
  for (const [rel, target] of Object.entries(links)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.symlinkSync(target, path.join(dir, rel));
  }
  return dir;
}

const PROJECT_YML = [
  "name: Parentodo",
  "targetTemplates:",
  "  App:",
  "    type: application",
  "    platform: iOS",
  "    sources:",
  "      - path: Parentodo/Sources",
  "        excludes:",
  "          - AGENTS.md",
  "      - path: Parentodo/Resources",
  "      # written by a build phase",
  "      - path: Parentodo/Resources/GoogleService-Info.plist",
  "        optional: true",
  "        buildPhase: resources",
  "targets:",
  "  Parentodo:",
  "    templates: [App]",
  "  Widget:",
  "    type: app-extension",
  "    platform: iOS",
  "    sources: [Widget]",
  "  Kit:",
  "    type: framework",
  "    platform: iOS",
  "    sources: [Kit]",
  "  ParentodoTests:",
  "    type: bundle.unit-test",
  "    platform: iOS",
  "    sources:",
  "      - path: ParentodoTests",
  "",
].join("\n");

test("the scan reads every source file a shipping target compiles, as project.yml lists them", (t) => {
  const dir = iosFixture(t, PROJECT_YML, {
    "Parentodo/Sources/App/Clean.swift": "struct Clean {}\n",
    "Parentodo/Resources/T.swift": "import AppTrackingTransparency\n",
    "Parentodo/Sources/build/W.swift": "import CoreLocation\n",
    "Parentodo/Sources/node_modules/N.swift": "import CoreLocation\n",
    "Parentodo/Sources/Bridge/Geo.mm": "NSString *city = user.lastLoginCity;\n",
    "Widget/Where.swift": "let m = CLLocationManager()\n",
    "Kit/Where.swift": "let m = CLLocationManager()\n",
    "ParentodoTests/Probe.swift": "import CoreLocation\n",
  });
  const files = scan(dir).hits.map((hit) => hit.split(": ")[0]).sort();
  assert.deepEqual(files, ["Kit/Where.swift", "Parentodo/Resources/T.swift", "Parentodo/Sources/Bridge/Geo.mm", "Parentodo/Sources/build/W.swift", "Parentodo/Sources/node_modules/N.swift", "Widget/Where.swift"],
    "the scan must read every source path of every target that is not a test bundle, and only those");
});

test("a project.yml the scan cannot read is a hit, never an empty scan", (t) => {
  const cases = {
    "no target": ["name: Parentodo\n", /lists no source path/],
    "only test targets": ["name: Parentodo\ntargets:\n  ParentodoTests:\n    type: bundle.unit-test\n    platform: iOS\n    sources:\n      - path: ParentodoTests\n", /lists no source path/],
    "a sources entry with no path": [PROJECT_YML.replace("      - path: Parentodo/Resources\n", "      - excludes: [x]\n"), /has no path|Decoding failed at "path"/],
    "a listed source path that does not exist": [PROJECT_YML.replace("sources: [Widget]", "sources: [Gone]"), /Gone, which does not exist/],
    "a listed source path that does not exist, not marked optional": [PROJECT_YML.replace("      - path: Parentodo/Resources\n", "      - path: Gone\n"), /Gone, which does not exist/],
    "a target XcodeGen cannot parse": [PROJECT_YML.replace("    type: app-extension\n    platform: iOS\n", "    type: app-extension\n"), /xcodegen dump failed/],
    "a local package path that does not exist": [PROJECT_YML.replace("targets:\n", "packages:\n  Geo:\n    path: Packages/Gone\ntargets:\n"), /Gone, which does not exist/],
  };
  for (const [name, [yml, reason]] of Object.entries(cases)) {
    const dir = iosFixture(t, yml, { "Parentodo/Sources/App/Clean.swift": "struct Clean {}\n", "Parentodo/Resources/Info.plist": "<dict/>", "Widget/W.swift": "", "Kit/K.swift": "" });
    const { hits } = scan(dir);
    assert.ok(hits.some((hit) => /^project\.yml: /.test(hit) && reason.test(hit)), name + ": " + JSON.stringify(hits));
  }
});

test("with no xcodegen the scan is a hit, never an empty scan", (t) => {
  const dir = iosFixture(t, PROJECT_YML, { "Parentodo/Sources/App/Clean.swift": "struct Clean {}\n", "Parentodo/Resources/Info.plist": "<dict/>", "Widget/W.swift": "" });
  const { hits } = scan(dir, { xcodegen: path.join(dir, "no-such-xcodegen") });
  assert.ok(hits.some((hit) => /^project\.yml: xcodegen dump failed/.test(hit)), JSON.stringify(hits));
  assert.ok(hits.some((hit) => /brew install xcodegen/.test(hit) && /macOS only/.test(hit)), "the failure must name the fix and say the scan is macOS-only: " + JSON.stringify(hits));
});

// The command line, with a stand-in xcodegen first on PATH, as preflight check_privacy_code runs it.
test("the scan command fails when xcodegen is missing, fails, or prints nothing", (t) => {
  const bin = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "privacy-xcodegen-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const stubs = { missing: null, failing: "#!/bin/bash\necho 'Parsing project spec failed'\nexit 1\n", silent: "#!/bin/bash\nexit 0\n" };
  for (const [name, body] of Object.entries(stubs)) {
    const stub = path.join(bin, "xcodegen");
    fs.rmSync(stub, { force: true });
    if (body) fs.writeFileSync(stub, body, { mode: 0o755 });
    const run = require("node:child_process").spawnSync(process.execPath, [SCANNER], {
      encoding: "utf8", timeout: 600000, env: { PATH: bin + ":/usr/bin:/bin", HOME: process.env.HOME },
    });
    assert.notEqual(run.status, 0, name + " xcodegen: " + run.stdout + run.stderr);
    assert.match(run.stderr, /xcodegen dump failed/, name + " xcodegen: " + run.stderr);
  }
});

// Each layout XcodeGen accepts and compiles (attack 4, walk-mutants.log). Next to an app target the old reader
// handled, the file in the other layout must still be read.
const APP_TARGET = "  Parentodo:\n    type: application\n    platform: iOS\n    sources:\n      - path: Parentodo/Sources\n";
const WIDGET = { "Parentodo/Sources/App/Clean.swift": "struct Clean {}\n", "Widget/W.swift": "let city = user.lastLoginCity\n" };
const LAYOUTS = {
  "a sources list indented under its key (control)": [
    "name: Parentodo\ntargets:\n" + APP_TARGET + "  Widget:\n    type: app-extension\n    platform: iOS\n    sources:\n      - path: Widget\n", WIDGET, {}, "Widget/W.swift: lastLoginCity"],
  "a sources list at the same indent as its key, in the app target (M1)": [
    "name: Parentodo\ntargets:\n  Parentodo:\n    type: application\n    platform: iOS\n    sources:\n    - path: Parentodo/Sources\n    - Parentodo/Features\n" +
      "  Widget:\n    type: app-extension\n    platform: iOS\n    sources:\n      - path: Widget\n",
    { ...WIDGET, "Widget/W.swift": "", "Parentodo/Features/Geo.swift": "let city = user.lastLoginCity\n" }, {}, "Parentodo/Features/Geo.swift: lastLoginCity"],
  "a target whose fields sit at another indent (M7)": [
    "name: Parentodo\ntargets:\n" + APP_TARGET + "  Widget:\n      type: app-extension\n      platform: iOS\n      sources:\n        - path: Widget\n", WIDGET, {}, "Widget/W.swift: lastLoginCity"],
  "a target defined in an included file (M2)": [
    "name: Parentodo\ninclude:\n  - widget.yml\ntargets:\n" + APP_TARGET,
    { ...WIDGET, "widget.yml": "targets:\n  Widget:\n    type: app-extension\n    platform: iOS\n    sources: [Widget]\n" }, {}, "Widget/W.swift: lastLoginCity"],
  "a symlinked folder inside a source folder (M5)": [
    "name: Parentodo\ntargets:\n" + APP_TARGET, { ...WIDGET, "Shared/Geo.swift": "let city = user.lastLoginCity\n" },
    { "Parentodo/Sources/Linked": "../../Shared" }, "Parentodo/Sources/Linked/Geo.swift: lastLoginCity"],
  "a symlinked folder deeper inside a source folder": [
    "name: Parentodo\ntargets:\n" + APP_TARGET, { ...WIDGET, "Shared/Geo.swift": "let city = user.lastLoginCity\n" },
    { "Parentodo/Sources/App/Linked": "../../../Shared" }, "Parentodo/Sources/App/Linked/Geo.swift: lastLoginCity"],
  "a local Swift package (M3)": [
    "name: Parentodo\npackages:\n  Geo:\n    path: Packages/Geo\ntargets:\n" + APP_TARGET + "    dependencies:\n      - package: Geo\n",
    { ...WIDGET, "Packages/Geo/Package.swift": "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"Geo\", targets: [.target(name: \"Geo\")])\n",
      "Packages/Geo/Sources/Geo/Geo.swift": "let url = URL(string: \"https://freeipapi.com/api/json\")\n" }, {}, "Packages/Geo/Sources/Geo/Geo.swift: freeipapi"],
};

test("a symlink cycle inside a source folder ends, and its files are read once", (t) => {
  const dir = iosFixture(t, "name: Parentodo\ntargets:\n" + APP_TARGET,
    { "Parentodo/Sources/App/Geo.swift": "let city = user.lastLoginCity\n", "Parentodo/Sources/Root.swift": "let country = user.lastLoginCountry\n" },
    { "Parentodo/Sources/App/Loop": "..", "Parentodo/Sources/Self": "." });
  assert.deepEqual(scan(dir).hits.sort(), ["Parentodo/Sources/App/Geo.swift: lastLoginCity", "Parentodo/Sources/Root.swift: lastLoginCountry"]);
});

test("a broken source file link is a hit naming its path, not a crash", (t) => {
  const dir = iosFixture(t, "name: Parentodo\ntargets:\n" + APP_TARGET, { "Parentodo/Sources/App/Clean.swift": "struct Clean {}\n" },
    { "Parentodo/Sources/App/Gone.swift": "../Nowhere.swift" });
  let hits;
  assert.doesNotThrow(() => ({ hits } = scan(dir)));
  assert.ok(hits.some((hit) => hit.startsWith("Parentodo/Sources/App/Gone.swift: ")), JSON.stringify(hits));
});

// The scan runs xcodegen with --no-env, so the caller's environment cannot hide a target. A spec that an environment
// variable decides is a hit whatever the variable says.
test("a spec an environment variable decides is a hit, whatever the variable says", (t) => {
  const saved = { WITH_WIDGET: process.env.WITH_WIDGET, EXTRA_SRC: process.env.EXTRA_SRC };
  t.after(() => {
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  });
  process.env.WITH_WIDGET = "false";
  process.env.EXTRA_SRC = "Clean";
  const widget = { ...WIDGET, "widget.yml": "targets:\n  Widget:\n    type: app-extension\n    platform: iOS\n    sources: [Widget]\n", "Clean/C.swift": "" };
  const cases = {
    "an include switched by a variable": ["name: Parentodo\ninclude:\n  - path: widget.yml\n    enable: ${WITH_WIDGET}\ntargets:\n" + APP_TARGET, widget, /\$\{WITH_WIDGET\}/],
    "an include switched by a variable in an included file": ["name: Parentodo\ninclude: [outer.yml]\ntargets:\n" + APP_TARGET,
      { ...widget, "outer.yml": "include:\n  - path: widget.yml\n    enable: ${WITH_WIDGET}\n" }, /\$\{WITH_WIDGET\}/],
    "an optional source path named by a variable": ["name: Parentodo\ntargets:\n" + APP_TARGET + "      - path: ${EXTRA_SRC}\n        optional: true\n", WIDGET, /\$\{EXTRA_SRC\}/],
  };
  for (const [name, [yml, files, reason]] of Object.entries(cases)) {
    const { hits } = scan(iosFixture(t, yml, files));
    assert.ok(hits.some((hit) => /^project\.yml: /.test(hit) && reason.test(hit)), name + ": " + JSON.stringify(hits));
  }
});

// A setting or Info.plist property can come from an include file anywhere, YAML or JSON, inside parentodo-ios or not.
test("a usage key from an include file is found wherever the file sits", (t) => {
  const cases = {
    "a YAML include outside parentodo-ios, build setting": ["../shared/extra.yml",
      "targets:\n  Parentodo:\n    settings:\n      base:\n        INFOPLIST_KEY_NSLocationWhenInUseUsageDescription: Where\n", /NSLocationWhenInUseUsageDescription/],
    "a JSON include, Info.plist property": ["extra.json",
      JSON.stringify({ targets: { Parentodo: { info: { path: "Parentodo/Info.plist", properties: { NSUserTrackingUsageDescription: "ads" } } } } }), /NSUserTrackingUsageDescription/],
    "a YAML include outside parentodo-ios, Info.plist property": ["../shared/info.yml",
      "targets:\n  Parentodo:\n    info:\n      path: ../shared/Info.plist\n      properties:\n        NSLocationAlwaysAndWhenInUseUsageDescription: x\n", /NSLocationAlwaysAndWhenInUseUsageDescription/],
    "a YAML include outside parentodo-ios, background location": ["../shared/modes.yml",
      "targets:\n  Parentodo:\n    info:\n      path: Parentodo/Info.plist\n      properties:\n        UIBackgroundModes: [location]\n", /UIBackgroundModes location/],
  };
  for (const [name, [include, text, reason]] of Object.entries(cases)) {
    const { hits } = scan(iosFixture(t, "name: Parentodo\ninclude: [" + include + "]\ntargets:\n" + APP_TARGET, { ...WIDGET, [include]: text }));
    assert.ok(hits.some((hit) => reason.test(hit)), name + ": " + JSON.stringify(hits));
  }
});

const GEO_PACKAGE = (deps) => "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"Geo\"" + deps + ", targets: [.target(name: \"Geo\", path: \"Code\")])\n";

test("the scan reads a local package whole, at any depth", (t) => {
  const dir = iosFixture(t, "name: Parentodo\npackages:\n  Geo:\n    path: Packages/Geo\ntargets:\n" + APP_TARGET, {
    ...WIDGET,
    "Packages/Geo/Package.swift": GEO_PACKAGE(""),
    "Packages/Geo/Code/Geo.swift": "let city = user.lastLoginCity\n",
    "Packages/Geo/Code/.build/Cache.swift": "let city = user.lastLoginCity\n",
    "Packages/Geo/Tests/GeoTests/T.swift": "let city = user.lastLoginCity\n",
    "Packages/Geo/.build/checkouts/X.swift": "let city = user.lastLoginCity\n",
  });
  assert.deepEqual(scan(dir).hits.map((hit) => hit.split(": ")[0]).sort(),
    ["Packages/Geo/Code/.build/Cache.swift", "Packages/Geo/Code/Geo.swift", "Packages/Geo/Tests/GeoTests/T.swift"],
    "every folder of a local package is compiled or tested, and only the package's own .build output is left out");
});

test("the scan follows a local package's own local package dependencies", (t) => {
  const dir = iosFixture(t, "name: Parentodo\npackages:\n  Geo:\n    path: Packages/Geo\ntargets:\n" + APP_TARGET, {
    ...WIDGET,
    "Packages/Geo/Package.swift": GEO_PACKAGE(", dependencies: [.package(url: \"https://example.com/r.git\", from: \"1.0.0\"), .package(name: \"R\", url: \"https://example.com/r2.git\", .upToNextMajor(from: \"1.0.0\")), .package(path: \"../../../Vendor/Loc\")]"),
    "Packages/Geo/Code/Geo.swift": "",
    "../Vendor/Loc/Package.swift": "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"Loc\", dependencies: [.package(name: \"Deep\", path: \"../Deep\")])\n",
    "../Vendor/Loc/Sources/Loc/L.swift": "let url = URL(string: \"https://freeipapi.com/api/json\")\n",
    "../Vendor/Deep/Package.swift": "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"Deep\", dependencies: [.package(path: \"../Loc\")])\n",
    "../Vendor/Deep/Sources/Deep/D.swift": "import CoreLocation\n",
  });
  assert.deepEqual(scan(dir).hits.sort(), ["../Vendor/Deep/Sources/Deep/D.swift: CoreLocation", "../Vendor/Loc/Sources/Loc/L.swift: freeipapi"]);
});

test("a local package dependency the scan cannot read is a hit, never a skip", (t) => {
  const cases = {
    "a path that is not a string literal": [".package(path: root + \"/Loc\")", /cannot read/],
    "a path that does not exist": [".package(path: \"../Gone\")", /Gone, which does not exist/],
  };
  for (const [name, [dep, reason]] of Object.entries(cases)) {
    const dir = iosFixture(t, "name: Parentodo\npackages:\n  Geo:\n    path: Packages/Geo\ntargets:\n" + APP_TARGET,
      { ...WIDGET, "Packages/Geo/Package.swift": GEO_PACKAGE(", dependencies: [" + dep + "]"), "Packages/Geo/Code/Geo.swift": "" });
    const { hits } = scan(dir);
    assert.ok(hits.some((hit) => /Package\.swift/.test(hit) && reason.test(hit)), name + ": " + JSON.stringify(hits));
  }
});

for (const [layout, [yml, files, links, hit]] of Object.entries(LAYOUTS)) {
  test("the scan reads " + layout, (t) => {
    const { hits } = scan(iosFixture(t, yml, files, links));
    assert.ok(hits.includes(hit), "missed " + hit + ": " + JSON.stringify(hits));
  });
}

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
    const { hits } = scan(IOS, { overrides });
    assert.notDeepEqual(hits, [], "the scan missed " + place);
  });
}

test("mutant: the built Info.plist is checked", () => {
  const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "privacy-built-"));
  const plist = path.join(dir, "Info.plist");
  fs.writeFileSync(plist, '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>UIBackgroundModes</key><array><string>location</string></array></dict></plist>\n');
  try {
    assert.notDeepEqual(scanBuilt(plist).hits, [], "the scan missed the built Info.plist");
    execFileSync("plutil", ["-convert", "binary1", plist]);
    assert.notDeepEqual(scanBuilt(plist).hits, [], "the scan missed the built Info.plist in Xcode's binary form");
    assert.equal(scanBuilt(path.join(dir, "Gone.plist")).missing, true);
  } finally {
    fs.rmSync(dir, { recursive: true });
  }
});
