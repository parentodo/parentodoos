// The built-product check (the guarantee) of privacy-code-scan.js --built: every Mach-O in the built app, read with
// otool -L, nm -u and its raw bytes. Each fixture in fixtures/privacy-binaries carries one kind of evidence (build.sh
// there rebuilds them).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const SCANNER = path.join(__dirname, "privacy-code-scan.js");

const BINARIES = path.join(__dirname, "fixtures", "privacy-binaries");
const binary = (name) => fs.readFileSync(path.join(BINARIES, name));
const EMPTY_PLIST = '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict/></plist>\n';

function tempDir(t, prefix) {
  const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), prefix));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

// files: path inside Parentodo.app -> fixture name, Buffer, or null for no file. The executable is the clean fixture
// unless files names it.
function appFixture(t, files = {}) {
  const app = path.join(tempDir(t, "privacy-product-"), "Parentodo.app");
  fs.mkdirSync(app);
  fs.writeFileSync(path.join(app, "Info.plist"), EMPTY_PLIST);
  for (const [rel, content] of Object.entries({ Parentodo: "clean", ...files })) {
    if (content === null) continue;
    fs.mkdirSync(path.dirname(path.join(app, rel)), { recursive: true });
    fs.writeFileSync(path.join(app, rel), typeof content === "string" ? binary(content) : content);
  }
  return app;
}

// PRIVACY_SCAN_DEVELOPER_DIR is the Xcode the check compares test support files with; an empty folder means none of them
// is Xcode's.
function checkProduct(t, app, environment = {}, mode = "--built") {
  const result = require("node:child_process").spawnSync(process.execPath, [SCANNER, mode, app], {
    encoding: "utf8",
    env: { ...process.env, MERGE_GATE: "", PRIVACY_SCAN_DEVELOPER_DIR: tempDir(t, "privacy-no-xcode-"), ...environment },
  });
  return { ...result, out: result.stdout + result.stderr };
}

function assertHit(result, evidence) {
  assert.equal(result.status, 1, result.out);
  assert.match(result.stderr, evidence);
}

test("built product: a clean app passes and every Mach-O is counted", (t) => {
  const result = checkProduct(t, appFixture(t, { "Frameworks/Clean.framework/Clean": "clean", "Frameworks/Clean.framework/Info.plist": Buffer.from(EMPTY_PLIST) }));
  assert.equal(result.status, 0, result.out);
  assert.match(result.stdout, /2 Mach-O files in the built app link and load no CoreLocation and no AppTrackingTransparency/);
});

test("built product: otool -L finds a framework that links CoreLocation", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/Loc.framework/Loc": "loc-link.dylib" })),
    /Frameworks\/Loc\.framework\/Loc: otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework\//);
});

test("built product: otool -L reads every slice of a universal binary", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/libfat.dylib": "fat-loc-link.dylib" })),
    /Frameworks\/libfat\.dylib: otool -L: .*CoreLocation\.framework/);
});

test("built product: nm -u finds a CLLocationManager class reference in an app extension, with no framework linked", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "PlugIns/Widget.appex/Widget": "loc-class.dylib" })),
    /PlugIns\/Widget\.appex\/Widget: nm -u: _OBJC_CLASS_\$_CLLocationManager/);
});

test("built product: the bytes scan finds a dlopen path in a framework nested in an extension", (t) => {
  const app = appFixture(t, { "PlugIns/Widget.appex/Widget": "clean", "PlugIns/Widget.appex/Frameworks/Inner.framework/Inner": "loc-dlopen.dylib" });
  assertHit(checkProduct(t, app),
    /PlugIns\/Widget\.appex\/Frameworks\/Inner\.framework\/Inner: strings: \/System\/Library\/Frameworks\/CoreLocation\.framework\/CoreLocation/);
});

test("built product: the bytes scan finds a class name looked up by string", (t) => {
  const app = appFixture(t, { "Frameworks/libname.dylib": Buffer.concat([binary("clean"), Buffer.from("\0CLLocationManager\0")]) });
  assertHit(checkProduct(t, app), /Frameworks\/libname\.dylib: strings: CLLocationManager/);
});

test("built product: the bytes scan finds a lower-case framework path", (t) => {
  const lower = "/system/library/frameworks/apptrackingtransparency.framework/apptrackingtransparency";
  const app = appFixture(t, { "Frameworks/liblower.dylib": Buffer.concat([binary("clean"), Buffer.from("\0" + lower + "\0")]) });
  assertHit(checkProduct(t, app), /Frameworks\/liblower\.dylib: strings: \/system\/library\/frameworks\/apptrackingtransparency\.framework/);
});

test("built product: AppTrackingTransparency is found by its link and by its ATTrackingManager reference", (t) => {
  const result = checkProduct(t, appFixture(t, { "Frameworks/libads.dylib": "att-link.dylib" }));
  assertHit(result, /Frameworks\/libads\.dylib: otool -L: .*AppTrackingTransparency\.framework/);
  assert.match(result.stderr, /Frameworks\/libads\.dylib: nm -u: _OBJC_CLASS_\$_ATTrackingManager/);
});

test("built product: a Mach-O is found by its first bytes, whatever its name or folder", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Resources/blob/data.bin": "loc-link.dylib" })), /Resources\/blob\/data\.bin: otool -L/);
});

test("built product: the app executable itself is read", (t) => {
  assertHit(checkProduct(t, appFixture(t, { Parentodo: "loc-class.dylib" })), /Parentodo\.app\/Parentodo: nm -u: _OBJC_CLASS_\$_CLLocationManager/);
});

test("built product: an executable that is not a Mach-O file is a failure, never a pass", (t) => {
  assertHit(checkProduct(t, appFixture(t, { Parentodo: Buffer.from("#!/bin/sh\n") })), /Parentodo\.app\/Parentodo: .*not a Mach-O/);
});

test("built product: outside the merge gate a test bundle in PlugIns is read like any other file", (t) => {
  const result = checkProduct(t, appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib" }));
  assertHit(result, /PlugIns\/ParentodoTests\.xctest\/ParentodoTests: otool -L/);
  assert.doesNotMatch(result.stdout, /skipped/);
});

function xcodeWithCopy(t, fixture) {
  const developerDir = tempDir(t, "privacy-xcode-");
  const copy = path.join(developerDir, "Platforms/iPhoneSimulator.platform/Developer/Library/PrivateFrameworks/XCTestCore.framework/XCTestCore");
  fs.mkdirSync(path.dirname(copy), { recursive: true });
  fs.copyFileSync(path.join(BINARIES, fixture), copy);
  return { developerDir, copy };
}

function oneByteChanged(name) {
  const bytes = Buffer.from(binary(name));
  bytes[bytes.length - 1] ^= 0xff;
  return bytes;
}

test("built product: a file identical to Xcode's own test support copy is skipped; a changed copy is a hit", (t) => {
  const { developerDir, copy } = xcodeWithCopy(t, "loc-link.dylib");
  const sha256 = require("node:crypto").createHash("sha256").update(binary("loc-link.dylib")).digest("hex");
  const same = checkProduct(t, appFixture(t, { "Frameworks/XCTestCore.framework/XCTestCore": "loc-link.dylib" }), { PRIVACY_SCAN_DEVELOPER_DIR: developerDir });
  assert.equal(same.status, 0, same.out);
  assert.match(same.stdout, /skipped .*Frameworks\/XCTestCore\.framework\/XCTestCore/);
  assert.ok(same.stdout.includes("sha256 " + sha256 + " of Xcode's " + copy), same.out);
  const changed = appFixture(t, { "Frameworks/XCTestCore.framework/XCTestCore": oneByteChanged("loc-link.dylib") });
  assertHit(checkProduct(t, changed, { PRIVACY_SCAN_DEVELOPER_DIR: developerDir }), /Frameworks\/XCTestCore\.framework\/XCTestCore: otool -L/);
});

test("built product: inside a test bundle only Xcode's exact bytes are skipped; a one-byte-modified copy is a hit", (t) => {
  const { developerDir } = xcodeWithCopy(t, "loc-link.dylib");
  const rel = "PlugIns/ParentodoTests.xctest/Frameworks/XCTestCore.framework/XCTestCore";
  const same = checkProduct(t, appFixture(t, { [rel]: "loc-link.dylib" }), { PRIVACY_SCAN_DEVELOPER_DIR: developerDir });
  assert.equal(same.status, 0, same.out);
  assert.match(same.stdout, /skipped \S+XCTestCore \(sha256 [0-9a-f]{64} of Xcode's /);
  assertHit(checkProduct(t, appFixture(t, { [rel]: oneByteChanged("loc-link.dylib") }), { PRIVACY_SCAN_DEVELOPER_DIR: developerDir }),
    /ParentodoTests\.xctest\/Frameworks\/XCTestCore\.framework\/XCTestCore: otool -L/);
});

test("built product: in the merge gate a missing app binary fails, and outside it that is a note", (t) => {
  const app = appFixture(t, { Parentodo: null });
  const gate = checkProduct(t, app, { MERGE_GATE: "true" });
  assert.equal(gate.status, 1, gate.out);
  assert.match(gate.stderr, /FAIL: no app binary at \S+Parentodo\.app\/Parentodo/);
  const lane = checkProduct(t, app);
  assert.equal(lane.status, 0, lane.out);
  assert.match(lane.stdout, /note: no app binary at \S+Parentodo\.app\/Parentodo/);
});

test("built product: a tool that cannot run is a failure, never a pass", (t) => {
  const bin = tempDir(t, "privacy-bin-");
  fs.writeFileSync(path.join(bin, "otool"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
  assertHit(checkProduct(t, appFixture(t), { PATH: bin + ":" + process.env.PATH }), /Parentodo\.app\/Parentodo: cannot run otool -L/);
});

test("built product: the Swift autolink of libswiftCoreLocation that import AppIntents adds is allowed, and each allowed line is printed", (t) => {
  const result = checkProduct(t, appFixture(t, { "Parentodo.debug.dylib": "swift-autolink" }));
  assert.equal(result.status, 0, result.out);
  assert.match(result.stdout, /allowed \S+Parentodo\.debug\.dylib: otool -L: \/usr\/lib\/swift\/libswiftCoreLocation\.dylib \(.*weak\)/);
  assert.match(result.stdout, /allowed \S+Parentodo\.debug\.dylib: nm -u: __swift_FORCE_LOAD_\$_swiftCoreLocation/);
});

test("built product: a Swift binary that creates a CLLocationManager is a hit beside the allowed autolink", (t) => {
  const result = checkProduct(t, appFixture(t, { "Parentodo.debug.dylib": "swift-cllocationmanager" }));
  assertHit(result, /Parentodo\.debug\.dylib: otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework\/CoreLocation/);
  assert.match(result.stderr, /Parentodo\.debug\.dylib: nm -u: _OBJC_CLASS_\$_CLLocationManager/);
  assert.match(result.stderr, /Parentodo\.debug\.dylib: strings: _\$sSo17CLLocationManager/);
});

test("built product: only the autolink's own names are allowed, not a CoreLocation module path from the SDK", (t) => {
  const sdkModule = "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk/System/Library/Frameworks/CoreLocation.framework/Modules/CoreLocation.swiftmodule";
  const app = appFixture(t, { "Parentodo.debug.dylib": Buffer.concat([binary("swift-autolink"), Buffer.from("\0" + sdkModule + "\0")]) });
  assertHit(checkProduct(t, app), /Parentodo\.debug\.dylib: strings: \S+CoreLocation\.framework\/Modules\/CoreLocation\.swiftmodule/);
});

test("built product: a strong link of libswiftCoreLocation is a hit; only the weak autolink is allowed", (t) => {
  const bytes = Buffer.from(binary("swift-autolink"));
  const at = bytes.indexOf("/usr/lib/swift/libswiftCoreLocation.dylib") - 24;
  assert.equal(bytes.readUInt32LE(at), 0x80000018, "the fixture loads the overlay with LC_LOAD_WEAK_DYLIB");
  bytes.writeUInt32LE(0xc, at);
  assertHit(checkProduct(t, appFixture(t, { "Parentodo.debug.dylib": bytes })),
    /Parentodo\.debug\.dylib: otool -L: \/usr\/lib\/swift\/libswiftCoreLocation\.dylib \(compatibility version [\d.]+, current version [\d.]+\)$/m);
});

test("built product: a .xctest folder anywhere in the app is read", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/Hidden.xctest/Hidden": "loc-link.dylib" })), /Frameworks\/Hidden\.xctest\/Hidden: otool -L/);
  assertHit(checkProduct(t, appFixture(t, { "PlugIns/Widget.appex/PlugIns/Inner.xctest/Inner": "loc-link.dylib" })), /Inner\.xctest\/Inner: otool -L/);
});

test("built product: in the merge gate PRIVACY_SCAN_DEVELOPER_DIR is ignored, so the environment cannot pick what counts as Xcode's copy", (t) => {
  const developerDir = tempDir(t, "privacy-xcode-");
  const xcodeCopy = path.join(developerDir, "Platforms/iPhoneSimulator.platform/Developer/Library/PrivateFrameworks/XCTestCore.framework/XCTestCore");
  fs.mkdirSync(path.dirname(xcodeCopy), { recursive: true });
  fs.copyFileSync(path.join(BINARIES, "loc-link.dylib"), xcodeCopy);
  const app = appFixture(t, { "Frameworks/XCTestCore.framework/XCTestCore": "loc-link.dylib" });
  const gate = checkProduct(t, app, { MERGE_GATE: "true", PRIVACY_SCAN_DEVELOPER_DIR: developerDir });
  assertHit(gate, /Frameworks\/XCTestCore\.framework\/XCTestCore: otool -L/);
  const lane = checkProduct(t, app, { PRIVACY_SCAN_DEVELOPER_DIR: developerDir });
  assert.match(lane.stdout, /PRIVACY_SCAN_DEVELOPER_DIR=\S+ stands in for Xcode/);
});

const selectedXcode = () => require("node:child_process").execFileSync("xcode-select", ["-p"], { encoding: "utf8", env: { ...process.env, DEVELOPER_DIR: "" } }).trim();

test("built product: the Xcode whose copies are skipped is the one xcode-select names with DEVELOPER_DIR unset", (t) => {
  const { developerDir } = xcodeWithCopy(t, "loc-link.dylib");
  const app = appFixture(t, { "Frameworks/XCTestCore.framework/XCTestCore": "loc-link.dylib" });
  assertHit(checkProduct(t, app, { PRIVACY_SCAN_DEVELOPER_DIR: "", DEVELOPER_DIR: developerDir }), /Frameworks\/XCTestCore\.framework\/XCTestCore: otool -L: \/System\/Library\/Frameworks\/CoreLocation/);
});

test("built product: in the merge gate a DEVELOPER_DIR other than xcode-select's Xcode is refused, naming both", (t) => {
  const other = tempDir(t, "privacy-other-xcode-");
  const refused = checkProduct(t, appFixture(t), { MERGE_GATE: "true", DEVELOPER_DIR: other });
  assert.equal(refused.status, 1, refused.out);
  assert.ok(refused.stderr.includes("DEVELOPER_DIR=" + other) && refused.stderr.includes(selectedXcode()), refused.out);
  const pinned = checkProduct(t, appFixture(t), { MERGE_GATE: "true", DEVELOPER_DIR: selectedXcode() });
  assert.equal(pinned.status, 0, pinned.out);
});

test("shipped app: --shipped skips nothing, so a file identical to Xcode's test support copy is a hit", (t) => {
  const { developerDir } = xcodeWithCopy(t, "loc-link.dylib");
  const app = appFixture(t, { "Frameworks/XCTestCore.framework/XCTestCore": "loc-link.dylib" });
  const result = checkProduct(t, app, { PRIVACY_SCAN_DEVELOPER_DIR: developerDir }, "--shipped");
  assertHit(result, /Frameworks\/XCTestCore\.framework\/XCTestCore: otool -L/);
  assert.doesNotMatch(result.out, /skipped|stands in for Xcode/);
});

test("shipped app: --shipped fails on a missing app binary or Info.plist without MERGE_GATE, and passes a clean app", (t) => {
  for (const files of [{ Parentodo: null }, { "Info.plist": null }]) {
    const app = appFixture(t, files);
    if (files["Info.plist"] === null) fs.rmSync(path.join(app, "Info.plist"));
    const result = checkProduct(t, app, {}, "--shipped");
    assert.equal(result.status, 1, result.out);
    assert.match(result.stderr, /FAIL: no (app binary|built Info\.plist) at /);
  }
  const clean = checkProduct(t, appFixture(t), {}, "--shipped");
  assert.equal(clean.status, 0, clean.out);
  assert.match(clean.stdout, /1 Mach-O file in the built app link and load no CoreLocation/);
});

test("shipped app: a test bundle in a shipped app is a failure naming it, whatever its bytes", (t) => {
  const result = checkProduct(t, appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "clean" }), {}, "--shipped");
  assertHit(result, /PlugIns\/ParentodoTests\.xctest: a test bundle in a shipped app/);
});

const LOCATION_PLIST = '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>NSLocationWhenInUseUsageDescription</key><string>map</string></dict></plist>\n';
const TRACKING_PLIST = '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>NSUserTrackingUsageDescription</key><string>ads</string></dict></plist>\n';

test("built product: every Info.plist in the app is read, an extension's and a nested framework's too", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "PlugIns/Widget.appex/Info.plist": Buffer.from(LOCATION_PLIST) })),
    /PlugIns\/Widget\.appex\/Info\.plist: NSLocationWhenInUseUsageDescription/);
  assertHit(checkProduct(t, appFixture(t, { "PlugIns/Widget.appex/Frameworks/Ads.framework/Info.plist": Buffer.from(TRACKING_PLIST) })),
    /Ads\.framework\/Info\.plist: NSUserTrackingUsageDescription/);
});

test("built product: an Info.plist the check cannot read is a failure, never a pass", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/Odd.framework/Info.plist": Buffer.from("not a plist") })),
    /Odd\.framework\/Info\.plist: cannot read it/);
});

test("built product: a MapKit link is a hit; the app imports no MapKit", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/Map.framework/Map": "mapkit-link.dylib" })),
    /Map\.framework\/Map: otool -L: \/System\/Library\/Frameworks\/MapKit\.framework/);
});

test("built product: an allowed autolink line names no source the check cannot know", (t) => {
  const result = checkProduct(t, appFixture(t, { "Parentodo.debug.dylib": "swift-autolink" }));
  assert.equal(result.status, 0, result.out);
  assert.match(result.stdout, /allowed \S+: otool -L: \/usr\/lib\/swift\/libswiftCoreLocation\.dylib .*\(a weak Swift autolink of the CoreLocation overlay with no CoreLocation call, allowed by lead decision 2026-11-28\)$/m);
  assert.doesNotMatch(result.stdout, /import AppIntents or Intents adds/);
});

test("built product: an IP-location endpoint, or a removed location or consent field name, in a binary is a hit", (t) => {
  assertHit(checkProduct(t, appFixture(t, { "Frameworks/Ip.framework/Ip": "ip-endpoint.dylib" })), /Ip\.framework\/Ip: strings: \S*freeipapi/);
  for (const name of ["lastLoginCity", "lastLoginCountry", "attConsentStatus"]) {
    const app = appFixture(t, { Parentodo: Buffer.concat([binary("clean"), Buffer.from("\0" + name + "\0")]) });
    assertHit(checkProduct(t, app), new RegExp("Parentodo\\.app\\/Parentodo: strings: " + name));
  }
});

test("built product: AdSupport is found by its link and by its ASIdentifierManager reference, as ATT is", (t) => {
  const result = checkProduct(t, appFixture(t, { "Frameworks/Ads.framework/Ads": "adsupport-link.dylib" }));
  assertHit(result, /Ads\.framework\/Ads: otool -L: \/System\/Library\/Frameworks\/AdSupport\.framework/);
  assert.match(result.stderr, /Ads\.framework\/Ads: nm -u: _OBJC_CLASS_\$_ASIdentifierManager/);
  const byName = appFixture(t, { Parentodo: Buffer.concat([binary("clean"), Buffer.from("\0advertisingIdentifier\0")]) });
  assertHit(checkProduct(t, byName), /Parentodo: strings: advertisingIdentifier/);
});

test("built product: AdSupport loaded by its path, with no AdSupport link, is a hit", (t) => {
  for (const mode of ["--built", "--shipped"]) {
    const result = checkProduct(t, appFixture(t, { "Frameworks/X.dylib": "ads-dlopen.dylib" }), {}, mode);
    assertHit(result, /Frameworks\/X\.dylib: strings: \/System\/Library\/Frameworks\/AdSupport\.framework\/AdSupport/);
    assert.doesNotMatch(result.stderr, /X\.dylib: otool -L/, mode);
  }
});

test("built product: MapKit loaded by its path, or MKMapView looked up by name, with no MapKit link, is a hit", (t) => {
  for (const mode of ["--built", "--shipped"]) {
    const loaded = checkProduct(t, appFixture(t, { "Frameworks/X.dylib": "mk-dlopen.dylib" }), {}, mode);
    assertHit(loaded, /Frameworks\/X\.dylib: strings: \/System\/Library\/Frameworks\/MapKit\.framework\/MapKit/);
    assert.doesNotMatch(loaded.stderr, /X\.dylib: otool -L/, mode);
    const byName = appFixture(t, { Parentodo: Buffer.concat([binary("clean"), Buffer.from("\0MKMapView\0")]) });
    assertHit(checkProduct(t, byName, {}, mode), /Parentodo: strings: MKMapView/);
  }
});

test("built product: the Firebase log line that names the AdSupport framework is not a hit", (t) => {
  const line = "The AdSupport Framework is not currently linked. Some features will not function properly.";
  const result = checkProduct(t, appFixture(t, { Parentodo: Buffer.concat([binary("clean"), Buffer.from("\0" + line + "\0")]) }));
  assert.equal(result.status, 0, result.out);
});

const gateEnv = (extra = {}) => ({ MERGE_GATE: "true", DEVELOPER_DIR: selectedXcode(), ...extra });
const escaped = (text) => text.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&");

test("merge gate: PlugIns/<T>.xctest of a project.yml test target is skipped, with one SKIP line per bundle naming the target", (t) => {
  const app = appFixture(t, {
    "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib",
    "PlugIns/ParentodoTests.xctest/Frameworks/Inner.framework/Inner": "loc-class.dylib",
    "PlugIns/ParentodoTests.xctest/Info.plist": Buffer.from(LOCATION_PLIST),
    "PlugIns/ParentodoUITests.xctest/ParentodoUITests": "loc-link.dylib",
  });
  const gate = checkProduct(t, app, gateEnv());
  assert.equal(gate.status, 0, gate.out);
  const skips = gate.stdout.match(/^privacy-code-scan: SKIP .*$/gm) || [];
  assert.equal(skips.length, 2, gate.out);
  assert.match(skips.join("\n"), /PlugIns\/ParentodoTests\.xctest: the project\.yml test target ParentodoTests \(bundle\.unit-test\)/);
  assert.match(skips.join("\n"), /PlugIns\/ParentodoUITests\.xctest: the project\.yml test target ParentodoUITests \(bundle\.ui-testing\)/);
});

test("merge gate: everything in PlugIns beside a skipped test target's bundle is read", (t) => {
  const app = appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib", "PlugIns/Widget.appex/Widget": "loc-class.dylib" });
  const gate = checkProduct(t, app, gateEnv());
  assertHit(gate, /PlugIns\/Widget\.appex\/Widget: nm -u: _OBJC_CLASS_\$_CLLocationManager/);
  assert.doesNotMatch(gate.stderr, /ParentodoTests\.xctest/);
});

test("merge gate: a folder beside a skipped test target's bundle whose name starts with the bundle's name is read", (t) => {
  const app = appFixture(t, {
    "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib",
    "PlugIns/ParentodoTests.xctestX/Y": "loc-link.dylib",
  });
  const gate = checkProduct(t, app, gateEnv());
  assert.match(gate.stdout, /SKIP \S+PlugIns\/ParentodoTests\.xctest: the project\.yml test target ParentodoTests/);
  assertHit(gate, /PlugIns\/ParentodoTests\.xctestX\/Y: otool -L/);
  assert.doesNotMatch(gate.stderr, /PlugIns\/ParentodoTests\.xctest\/ParentodoTests/);
});

test("merge gate: a bundle that is not PlugIns/<T>.xctest of a project.yml test target is read, whatever its name", (t) => {
  for (const rel of [
    "PlugIns/ParentodoSnapshotTests.xctest/ParentodoSnapshotTests",
    "PlugIns/ParentodoTestsHelper.xctest/ParentodoTestsHelper",
    "PlugIns/Parentodo.xctest/Parentodo",
    "PlugIns/parentodotests.xctest/parentodotests",
    "PlugIns/ParentodoTests.xctest.bak/ParentodoTests",
    "PlugIns/ParentodoTests/ParentodoTests",
    "PlugIns/ParentodoTests.xctest",
    "Frameworks/ParentodoTests.xctest/ParentodoTests",
    "PlugIns/Widget.appex/PlugIns/ParentodoTests.xctest/ParentodoTests",
  ]) {
    const gate = checkProduct(t, appFixture(t, { [rel]: "loc-link.dylib" }), gateEnv());
    assertHit(gate, new RegExp(escaped(rel) + ": otool -L"));
    assert.doesNotMatch(gate.stdout, /SKIP/, rel);
  }
});

test("merge gate: a test target's bundle that is a symlink, or holds one, never hides a file outside it", (t) => {
  const linked = appFixture(t, { "Zed.bundle/Zed": "loc-link.dylib" });
  fs.mkdirSync(path.join(linked, "PlugIns"));
  fs.symlinkSync("../Zed.bundle", path.join(linked, "PlugIns/ParentodoTests.xctest"));
  assertHit(checkProduct(t, linked, gateEnv()), /Zed: otool -L/);
  const holding = appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "clean", "Zed.bundle/Zed": "loc-link.dylib" });
  fs.symlinkSync("../../Zed.bundle", path.join(holding, "PlugIns/ParentodoTests.xctest/Hidden"));
  assertHit(checkProduct(t, holding, gateEnv()), /Zed: otool -L/);
});

test("merge gate: the test targets come from xcodegen on PATH, never PREFLIGHT_XCODEGEN, and a failed dump fails the gate", (t) => {
  const bin = tempDir(t, "privacy-xcodegen-");
  const fake = path.join(bin, "fake-xcodegen");
  fs.writeFileSync(fake, "#!/bin/sh\necho '{\"targets\":{\"ParentodoSnapshotTests\":{\"type\":\"bundle.unit-test\"}}}'\n", { mode: 0o755 });
  const app = appFixture(t, { "PlugIns/ParentodoSnapshotTests.xctest/ParentodoSnapshotTests": "loc-link.dylib" });
  assertHit(checkProduct(t, app, gateEnv({ PREFLIGHT_XCODEGEN: fake })), /ParentodoSnapshotTests: otool -L/);
  fs.writeFileSync(path.join(bin, "xcodegen"), "#!/bin/sh\necho broken >&2\nexit 1\n", { mode: 0o755 });
  const broken = checkProduct(t, appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib" }), gateEnv({ PATH: bin + ":" + process.env.PATH }));
  assert.notEqual(broken.status, 0, broken.out);
  assert.match(broken.stderr, /xcodegen dump failed/);
  assert.doesNotMatch(broken.stdout, /SKIP/);
});

test("shipped app: --shipped skips nothing in a test target's bundle, even with MERGE_GATE=true, and refuses it", (t) => {
  const app = appFixture(t, { "PlugIns/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib" });
  const shipped = checkProduct(t, app, gateEnv(), "--shipped");
  assertHit(shipped, /PlugIns\/ParentodoTests\.xctest\/ParentodoTests: otool -L/);
  assert.match(shipped.stderr, /PlugIns\/ParentodoTests\.xctest: a test bundle in a shipped app/);
  assert.doesNotMatch(shipped.out, /SKIP/);
});

test("merge gate: a test target's bundle reached through a symlinked PlugIns folder is read", (t) => {
  const app = appFixture(t, { "Frameworks/ParentodoTests.xctest/ParentodoTests": "loc-link.dylib" });
  fs.symlinkSync("Frameworks", path.join(app, "PlugIns"));
  const gate = checkProduct(t, app, gateEnv());
  assertHit(gate, /ParentodoTests\.xctest\/ParentodoTests: otool -L/);
  assert.doesNotMatch(gate.stdout, /SKIP/);
});
