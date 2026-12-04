// Finds every place the iOS app could take on App Tracking Transparency or location use.
// A usage description enters the app through project.yml INFOPLIST_KEY_* settings (any target, config or settings group),
// an Info.plist or InfoPlist.strings file, an xcconfig file or the generated pbxproj; an API enters through any Swift,
// Objective-C or header file a shipping target compiles. Config files are scanned across parentodo-ios, and so is the
// spec xcodegen dump resolves, so a setting or Info.plist property from an include file anywhere is read. Source files
// are the source paths of every target that is not a test bundle, as xcodegen dump resolves project.yml, every local
// Swift package folder and every local package those manifests (Package.swift and each Package@swift-*.swift) name with
// .package(path:), so a new source folder is scanned once it compiles. xcodegen runs with --no-env, and a spec that an
// environment variable decides is a hit; build script text alone may hold a variable. Every file is scanned for the
// same tokens, case-insensitively, so no place can be forgotten. It needs xcodegen, so it runs on macOS only.
//
// This scan is defence in depth. The guarantee is the built-product check (--built): the built Info.plist, and every
// Mach-O file in the built app read with otool -L, nm -u and its raw bytes.
// Not read / not caught by the source scan, each with the check that catches it:
// - preGenCommand, and any build script that writes or copies a source file: the --built Mach-O check.
// - remote packages, binary frameworks and projectReferences: the --built Mach-O check.
// - a dependency named without a .package call, such as an unapplied Package.Dependency.package reference: the --built
//   Mach-O check.
// - a file of another extension that a source file #includes: the --built Mach-O check.
// - INFOPLIST_FILE outside the checkout: the --built scan.
// - an xcconfig outside parentodo-ios, through configFiles or #include: the --built scan for an Info.plist key, and the
//   --built Mach-O check for a link flag such as OTHER_LDFLAGS = -framework CoreLocation.
// - an Info.plist key built by INFOPLIST_PREFIX_HEADER macros: the --built scan.
// - UIBackgroundModes set through $(VAR): the --built scan.
// Not caught by the built-product check (known gaps, round 9):
// - Swift code that uses only CoreLocation value types such as CLLocationCoordinate2D, with no CoreLocation call. It
//   leaves the same weak libswiftCoreLocation link and FORCE_LOAD name as import AppIntents or import Intents, and those
//   exact lines are allowed because the app keeps AppIntents for Siri (lead decision 2026-11-28). The source scan catches
//   it when the file imports CoreLocation. A module that re-exports CoreLocation other than MapKit (a MapKit link, its
//   framework path or MKMapView by name is a hit) would hide it from both (inferred, not measured). Reading a location
//   needs CLLocationManager, which both catch.
// - a framework or class name built at runtime, such as a dlopen path or class name joined with strcat, or a Swift string
//   of 15 bytes or fewer (stored inline, so "CoreLocation" for Bundle(path:) leaves no full name in the bytes). Measured by
//   the round 8 attack: a strcat-built name and a 12-byte Swift literal passed. A name of 16 bytes or more, such as
//   CLLocationManager, stays in the bytes and is a hit.
// - code or a framework shipped compressed or encrypted as a resource and loaded at runtime (a gzip-compressed CoreLocation
//   dylib passed in the round 8 attack): only Mach-O files are read.
//   node scripts/verify/privacy-code-scan.js            scans the checkout (preflight check_privacy_code), with the
//     xcodegen PREFLIGHT_XCODEGEN names, else the one on PATH
//   node scripts/verify/privacy-code-scan.js --built APP  scans every Info.plist and every Mach-O file in APP
//     (local-build.sh, after each app build). With MERGE_GATE=true a missing Info.plist or app binary fails; elsewhere
//     it is a note. A file is skipped only when its sha256 equals a test support file of the installed Xcode (xcode-select
//     -p with DEVELOPER_DIR unset, or PRIVACY_SCAN_DEVELOPER_DIR outside the merge gate only). With MERGE_GATE=true a
//     DEVELOPER_DIR that names another Xcode fails, and PlugIns/<T>.xctest is skipped, with a SKIP line, only when it is a
//     real folder and <T> is a unit or UI test target of project.yml (xcodegen dump from PATH).
//   node scripts/verify/privacy-code-scan.js --shipped APP  the same scan of an archived app before upload
//     (parentodo-ios/fastlane/privacy_product_check.rb): nothing is skipped, a test bundle in APP fails, and a missing
//     Info.plist or app binary fails.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const crypto = require("node:crypto");
const { listFiles, isFolder, realPath } = require("./privacy-files.js");

const KEY_TOKENS = [
  "NSUserTrackingUsageDescription",
  "NSLocation\\w*UsageDescription",
  "AppTrackingTransparency",
  "ATTrackingManager",
  "requestTrackingAuthorization",
  "CoreLocation",
  "CLLocationManager",
  "AdSupport",
  "ASIdentifierManager",
  "advertisingIdentifier",
];
const SOURCE_ONLY_TOKENS = ["attConsentStatus", "lastLoginCity", "lastLoginCountry", "freeipapi"];
const BACKGROUND_LOCATION = /UIBackgroundModes[\s\S]{0,400}?(?:["'>\s-])location(?:["'<\s,\]]|$)/i;
const KEY_REGEX = new RegExp(KEY_TOKENS.join("|"), "i");
const SOURCE_REGEX = new RegExp([...KEY_TOKENS, ...SOURCE_ONLY_TOKENS].join("|"), "i");
const IOS_DIR = path.resolve(__dirname, "../../parentodo-ios");

// What xcodegen 2.46.0 puts in a Sources phase, with the headers, prefix headers and module maps those files include.
// Compared lower-cased, so .S and .s both count.
const SOURCE_EXT = [".swift", ".m", ".mm", ".c", ".cc", ".cp", ".cpp", ".cxx", ".c++", ".s", ".metal", ".iig", ".gyb",
  ".h", ".hh", ".hp", ".hpp", ".hxx", ".h++", ".ipp", ".tpp", ".inc", ".def", ".pch", ".modulemap"];
const CONFIG_EXT = [".yml", ".yaml", ".plist", ".strings", ".xcstrings", ".xcconfig", ".pbxproj", ".entitlements"];
const TEST_TYPES = new Set(["bundle.unit-test", "bundle.ui-testing"]);
// Left out of the config sweep: build output and package checkouts at the parentodo-ios root, node_modules and .git
// anywhere. A source folder is walked whole, because Xcode compiles every source file in it.
// Compared lower-cased: a build that put its output at .derivedData (or DErivedData) is build output too, and a
// built .app carries NSUserTrackingUsageDescription and ATTrackingManager strings of its own.
const ROOT_SKIP_DIRS = new Set(["build", "deriveddata", ".build", ".deriveddata", "pods"]);
const SKIP_DIRS = new Set(["node_modules", ".git"]);
const configSkip = (name, rel) => SKIP_DIRS.has(name) || (rel === "" && ROOT_SKIP_DIRS.has(name.toLowerCase()));
const SKIP_FILES = /^GoogleService-Info.*\.plist$/;

// project.yml as XcodeGen resolves it, with no environment expansion: type "json" is the spec with every include file
// merged in, as written; "parsed-json" also resolves targetTemplates and any YAML layout.
function dumpSpec(iosDir, xcodegen, type) {
  try {
    const text = execFileSync(xcodegen, ["dump", "--type", type, "--no-env", "--spec", path.join(iosDir, "project.yml")],
      { cwd: iosDir, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], maxBuffer: 64 * 1024 * 1024 });
    return { text, spec: JSON.parse(text) };
  } catch (error) {
    const said = [error.stdout, error.stderr].filter(Boolean).join(" ").trim() || error.message;
    throw new Error("xcodegen dump failed (" + xcodegen + "), so the compiled sources are unknown: " + said +
      ". Fix: brew install xcodegen (macOS; scripts/setup.sh does it), or fix project.yml until xcodegen dump runs." +
      " The privacy scan and its tests need xcodegen, so they run on macOS only");
  }
}

// A Package.swift as two texts of its own length: code, with every comment blanked, and masked, with each string
// literal's contents blanked too, so a label, call or parenthesis is found only where Swift reads one. Swift block
// comments nest. A raw string, a regex literal (#/.../# or, in Swift 6 mode, /.../; any other / in code too), an
// interpolation or an unclosed string or comment throws, because the scan does not read them.
function swiftText(text, where) {
  const code = [...text];
  const masked = [...text];
  const blank = (from, to, list) => {
    for (let k = from; k < to; k++) if (text[k] !== "\n") list[k] = " ";
  };
  const refuse = (what) => {
    throw new Error(where + ": the scan cannot read " + what + ", so it cannot tell which packages it names." +
      " Fix: write each .package(path:) argument as one plain string literal");
  };
  let i = 0;
  while (i < text.length) {
    if (text.startsWith("//", i)) {
      const end = text.indexOf("\n", i) === -1 ? text.length : text.indexOf("\n", i);
      blank(i, end, code);
      blank(i, end, masked);
      i = end;
    } else if (text.startsWith("/*", i)) {
      let depth = 0;
      let end = i;
      do {
        if (text.startsWith("/*", end)) {
          depth++;
          end += 2;
        } else if (text.startsWith("*/", end)) {
          depth--;
          end += 2;
        } else if (end >= text.length) refuse("an unclosed block comment");
        else end++;
      } while (depth > 0);
      blank(i, end, code);
      blank(i, end, masked);
      i = end;
    } else if (/^#+"/.test(text.slice(i, i + 8))) refuse("a raw string");
    else if (/^#+\//.test(text.slice(i, i + 8)) || text[i] === "/") refuse("a regex literal (or a / outside a string or comment)");
    else if (text[i] === '"') {
      let end = i + 1;
      while (text[end] !== '"') {
        if (end >= text.length || text[end] === "\n") refuse("an unclosed string");
        if (text[end] === "\\" && text[end + 1] === "(") refuse("a string interpolation");
        end += text[end] === "\\" ? 2 : 1;
      }
      blank(i + 1, end, masked);
      i = end + 1;
    } else i++;
  }
  return { code: code.join(""), masked: masked.join("") };
}

// The text inside the parentheses that open at masked[open].
function callArguments(masked, open) {
  let depth = 0;
  for (let i = open; i < masked.length; i++) {
    if (masked[i] === "(") depth++;
    else if (masked[i] === ")" && --depth === 0) return masked.slice(open + 1, i);
  }
  return masked.slice(open + 1);
}

// The argument labels of a call, from its masked argument text: only a label at depth 0 belongs to the call itself.
function topLevelLabels(args) {
  const labels = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i <= args.length; i++) {
    const c = args[i];
    if ("([{".includes(c)) depth++;
    else if (")]}".includes(c)) depth--;
    else if ((c === "," && depth === 0) || i === args.length) {
      const label = /^\s*`?(\w+)`?\s*:/.exec(args.slice(start, i));
      if (label) labels.push(label[1]);
      start = i + 1;
    }
  }
  return labels;
}

// The local packages a package's manifests name with .package(path:), relative to iosDir. SwiftPM reads Package.swift
// or a Package@swift-<V>.swift, and which one depends on the toolchain, so every manifest counts. A remote dependency
// (a url: or id: label) is not read. Any other .package call throws, because the scan cannot tell where its sources are.
function packagePathDependencies(iosDir, packageRel) {
  const manifests = fs.readdirSync(path.join(iosDir, packageRel)).filter((name) => /^Package(@swift-.*)?\.swift$/.test(name));
  return manifests.flatMap((name) => manifestPathDependencies(iosDir, packageRel, name));
}

function manifestPathDependencies(iosDir, packageRel, name) {
  const where = path.join(packageRel, name);
  const { code, masked } = swiftText(fs.readFileSync(path.join(iosDir, where), "utf8"), where);
  const found = [];
  for (const call of masked.matchAll(/\.\s*`?package`?\s*\(/g)) {
    const open = call.index + call[0].length - 1;
    const masks = callArguments(masked, open);
    if (topLevelLabels(masks).some((label) => label === "url" || label === "id")) continue;
    const args = code.slice(open + 1, open + 1 + masks.length);
    const literal = /^\s*(?:name\s*:\s*"[^"\\]*"\s*,\s*)?path\s*:\s*"([^"\\]*)"\s*$/.exec(args);
    if (!literal) {
      throw new Error(where + ": the scan cannot read the dependency .package(" + args.trim() + ")" +
        ", so it cannot tell which sources it compiles. Fix: write a local package as .package(path: \"<one string literal>\")");
    }
    const rel = path.relative(iosDir, path.resolve(iosDir, packageRel, literal[1]));
    if (!fs.existsSync(path.join(iosDir, rel))) throw new Error(where + " lists the package path " + literal[1] + ", which does not exist");
    found.push(rel);
  }
  return found;
}

// The local packages project.yml lists and every local package they reach through .package(path:).
function localPackages(iosDir, listed) {
  const seen = new Set();
  const queue = [...listed];
  const out = [];
  while (queue.length) {
    const rel = queue.shift();
    const real = fs.realpathSync(path.join(iosDir, rel));
    if (seen.has(real)) continue;
    seen.add(real);
    out.push(rel);
    queue.push(...packagePathDependencies(iosDir, rel));
  }
  return out;
}

// Where XcodeGen reads build script text, as a path from the spec root: | separates the names a part may take, * is any
// name and # is a list index.
const SCRIPT_PLACES = [
  ["targets|targetTemplates|aggregateTargets", "*", "preBuildScripts|postCompileScripts|postBuildScripts|buildScripts|buildRules", "#", "script"],
  ["targets|targetTemplates", "*", "scheme", "preActions|postActions", "#", "script"],
  ["schemes", "*", "build|run|test|profile|analyze|archive", "preActions|postActions", "#", "script"],
].map((place) => place.map((part) => (part === "*" ? /^/ : part === "#" ? /^\d+$/ : new RegExp("^(?:" + part + ")$"))));
const isScriptText = (at) => SCRIPT_PLACES.some((place) => place.length === at.length && place.every((part, i) => part.test(at[i])));

// Where each ${NAME} that --no-env left sits in the spec. Build script text is left out: XcodeGen copies it as written
// and the script's shell expands it at build time. A setting, config or property that is only named script is spec.
function variablePlaces(value, at = []) {
  if (typeof value === "string") return /\$\{[^}]*\}/.test(value) ? [at.join(".") + " = " + value] : [];
  if (!value || typeof value !== "object") return [];
  return Object.entries(value).flatMap(([key, inner]) => {
    if (typeof inner === "string" && isScriptText([...at, key])) return [];
    return [...variablePlaces(key, at), ...variablePlaces(inner, [...at, key])];
  });
}

// The spec with every include merged in, as text, so a setting or Info.plist property is read whatever file it came
// from. Any other ${NAME} is a hit: an environment variable could add or drop a target or source (an include's
// enable:, a source path), and the scan cannot tell which.
function specHits(iosDir, xcodegen) {
  const { text, spec } = dumpSpec(iosDir, xcodegen, "json");
  const hits = variablePlaces(spec).map((place) => "project.yml: an environment variable decides " + place +
    ", so the scan, which reads the spec with --no-env, cannot tell which targets and sources ship. Fix: write the value out");
  return [...hits, ...hitsIn("<project.yml with its include files>", text)];
}

// Every source path of every target that is not a test bundle, and every local Swift package folder, relative to
// iosDir. Throws when it cannot tell, so a project.yml change can never turn into an empty scan.
function appSourceRoots(iosDir, xcodegen) {
  const { spec } = dumpSpec(iosDir, xcodegen, "parsed-json");
  const shipping = Object.values(spec.targets || {}).filter((target) => !TEST_TYPES.has(target.type));
  const sources = shipping.flatMap((target) => target.sources || []);
  if (sources.length === 0) throw new Error("project.yml lists no source path for any target that is not a test bundle");
  const packages = Object.values(spec.packages || {}).filter((pkg) => typeof pkg.path === "string").map((pkg) => ({ path: pkg.path }));
  for (const source of [...sources, ...packages]) {
    if (!source.optional && !fs.existsSync(path.resolve(iosDir, source.path))) {
      throw new Error("project.yml lists the source path " + source.path + ", which does not exist");
    }
  }
  const existing = (list) => [...new Set(list.map((s) => path.relative(iosDir, path.resolve(iosDir, s.path))))]
    .filter((rel) => fs.existsSync(path.join(iosDir, rel)));
  return { sources: existing(sources), packages: localPackages(iosDir, existing(packages)) };
}

function sourceFiles(iosDir, xcodegen) {
  const { sources, packages } = appSourceRoots(iosDir, xcodegen);
  const files = [];
  const walk = (root, skip) => {
    const inside = isFolder(path.join(iosDir, root)) ? listFiles(path.join(iosDir, root), skip).map((rel) => path.join(root, rel)) : [root];
    files.push(...inside.filter((rel) => SOURCE_EXT.includes(path.extname(rel).toLowerCase())));
  };
  for (const root of sources) walk(root);
  for (const root of packages) walk(root, (name, rel) => rel === "" && name === ".build");
  return files;
}

// Every file the scan reads, relative to iosDir.
function scanInputs(iosDir, xcodegen = "xcodegen") {
  const inputs = new Set(sourceFiles(iosDir, xcodegen));
  for (const rel of listFiles(iosDir, configSkip)) {
    const ext = path.extname(rel).toLowerCase();
    if (SOURCE_EXT.includes(ext) && /Bridging-Header\.h$/.test(rel)) inputs.add(rel);
    if (CONFIG_EXT.includes(ext) && !SKIP_FILES.test(path.basename(rel))) inputs.add(rel);
  }
  return [...inputs].sort();
}

function hitsIn(rel, text) {
  const hits = [];
  const isSource = SOURCE_EXT.includes(path.extname(rel).toLowerCase());
  const match = (isSource ? SOURCE_REGEX : KEY_REGEX).exec(text);
  if (match) hits.push(rel + ": " + match[0]);
  if (!isSource && BACKGROUND_LOCATION.test(text)) hits.push(rel + ": UIBackgroundModes location");
  return hits;
}

// overrides: relative path -> text, replacing or adding a file. A project.yml the scan cannot read is a hit, and so is a
// file it cannot read, such as a broken link.
function scan(iosDir, { overrides = {}, xcodegen = "xcodegen" } = {}) {
  const texts = new Map();
  const hits = [];
  let inputs;
  try {
    inputs = scanInputs(iosDir, xcodegen);
    hits.push(...specHits(iosDir, xcodegen));
  } catch (error) {
    return { hits: ["project.yml: " + error.message], files: 0 };
  }
  for (const rel of inputs) {
    try {
      texts.set(rel, fs.readFileSync(path.join(iosDir, rel), "utf8"));
    } catch (error) {
      hits.push(rel + ": cannot read it (" + (error.code || error.message) + "), so the scan cannot tell what it holds." +
        " Fix: remove the broken link or restore what it points at");
    }
  }
  for (const [rel, text] of Object.entries(overrides)) texts.set(rel, text);
  hits.push(...[...texts].flatMap(([rel, text]) => hitsIn(rel, text)));
  return { hits, files: inputs.length };
}

// An Info.plist of a built Parentodo.app, converted to XML first because Xcode writes it binary.
function scanBuilt(plist) {
  if (!fs.existsSync(plist)) return { missing: true, hits: [] };
  const xml = execFileSync("plutil", ["-convert", "xml1", "-o", "-", plist], { encoding: "utf8" });
  return { missing: false, hits: hitsIn("<built>" + plist, xml) };
}

// Every Info.plist in a built app below its own (each extension's and each framework's), so a usage key there is a hit.
// One the check cannot read is a hit too.
function nestedPlistHits(app, testBundles) {
  const hits = [];
  for (const rel of listFiles(app).filter((name) => path.basename(name) === "Info.plist" && name !== "Info.plist")) {
    const plist = path.join(app, rel);
    if (inTestBundle(testBundles, plist)) continue;
    try {
      hits.push(...scanBuilt(plist).hits);
    } catch (error) {
      hits.push("<built>" + plist + ": cannot read it (" + String(error.stderr || error.message).trim() + "), so the check cannot tell what it asks for");
    }
  }
  return hits;
}

// The built-product check: every Mach-O file in a built app, found by its first bytes. A hit is a link
// (otool -L), an undefined symbol (nm -u), or a name in the raw bytes, which also catches a dlopen path or a
// class looked up by string. Apple's strings -a reads only sections, not load commands or the symbol table.
const MACHO_MAGIC = new Set(["feedface", "cefaedfe", "feedfacf", "cffaedfe", "cafebabe", "bebafeca", "cafebabf", "bfbafeca"]);
const LINK = /CoreLocation|MapKit|AppTrackingTransparency|AdSupport/i;
const SYMBOL = /CoreLocation|AppTrackingTransparency|CLLocation|CLGeocoder|CLPlacemark|CLBeacon|CLRegion|CLCircularRegion|CLMonitor|CLVisit|CLHeading|CLFloor|CLServiceSession|CLBackgroundActivitySession|ATTrackingManager|ASIdentifierManager/;
// The bytes name AdSupport only by its framework path, since Firebase Analytics logs "The AdSupport Framework is not
// currently linked".
const BYTE_TOKENS = ["CoreLocation", "MapKit", "MKMapView", "AppTrackingTransparency", "CLLocationManager", "ATTrackingManager",
  "ASIdentifierManager", "advertisingIdentifier", "AdSupport\\.framework", ...SOURCE_ONLY_TOKENS];
const BYTES = new RegExp("[\\x20-\\x7e]*(?:" + BYTE_TOKENS.join("|") + ")[\\x20-\\x7e]*", "gi");

// import AppIntents or import Intents weak-links the Swift overlay libswiftCoreLocation and leaves these names, with no
// CoreLocation framework link and no CoreLocation symbol (measured in round 8). Only these exact lines are allowed.
const AUTOLINK = [
  /^otool -L: \/usr\/lib\/swift\/libswiftCoreLocation\.dylib \(compatibility version [\d.]+, current version [\d.]+, weak\)$/,
  /^(nm -u|strings): __swift_FORCE_LOAD_\$_swiftCoreLocation(_\$_[\w-]+)?$/,
  /^strings: \/usr\/lib\/swift\/libswiftCoreLocation\.dylib$/,
  /^strings: \/\S*\.xctoolchain\/usr\/lib\/swift\/[\w-]+\/prebuilt-modules\/[\d.]+\/CoreLocation\.swiftmodule\/[\w.-]+\.swiftmodule$/,
];

function isMachO(file) {
  const fd = fs.openSync(file, "r");
  try {
    const head = Buffer.alloc(4);
    return fs.readSync(fd, head, 0, 4, 0) === 4 && MACHO_MAGIC.has(head.toString("hex"));
  } finally {
    fs.closeSync(fd);
  }
}

// One Xcode: the one xcode-select names with DEVELOPER_DIR unset. No environment variable picks which otool and nm run or
// what counts as Xcode's copy; the merge gate pins DEVELOPER_DIR to that Xcode (local-build.sh) and refuses any other.
const TOOL_ENV = Object.fromEntries(Object.entries(process.env).filter(([name]) => name !== "DEVELOPER_DIR"));

function tool(command, args) {
  return execFileSync(command, args, { encoding: "utf8", maxBuffer: 1 << 30, stdio: ["ignore", "pipe", "pipe"], env: TOOL_ENV });
}

function selectedXcode() {
  try {
    return tool("xcode-select", ["-p"]).trim();
  } catch {
    return null;
  }
}

function gateXcodeRefusal() {
  const pinned = process.env.DEVELOPER_DIR;
  const selected = selectedXcode();
  if (!pinned || (selected && realPath(pinned) === realPath(selected))) return null;
  return "DEVELOPER_DIR=" + pinned + " is not the Xcode the merge gate records (xcode-select -p with DEVELOPER_DIR unset: " +
    selected + "). Fix: unset DEVELOPER_DIR or point xcode-select at that Xcode, then rerun the gate.";
}

function machOEvidence(file) {
  const evidence = [];
  const read = (label, command, args, lines) => {
    try {
      evidence.push(...lines(tool(command, args)).map((line) => label + ": " + line.trim()));
    } catch (error) {
      evidence.push("cannot run " + label + " (" + String(error.stderr || error.message).trim() + "), so the check cannot tell what it links");
    }
  };
  read("otool -L", "otool", ["-L", file], (out) => out.split("\n").filter((line) => /^\s/.test(line) && LINK.test(line)));
  read("nm -u", "nm", ["-u", file], (out) => out.split("\n").filter((line) => SYMBOL.test(line)));
  const names = new Set(fs.readFileSync(file).toString("latin1").match(BYTES) || []);
  evidence.push(...[...names].map((text) => "strings: " + text));
  return evidence;
}

// xcodebuild test copies XCTest and its frameworks into the test host app, and XCTestCore links CoreLocation. Such a
// file is skipped only when its sha256 equals that of a file in the installed Xcode's test support folders, wherever it
// sits and whatever its name. Files are indexed by size, so only a same-size file is hashed.
function sha256(bytes) {
  return crypto.createHash("sha256").update(bytes).digest("hex");
}

function xcodeFilesBySize(developerDir) {
  const bySize = new Map();
  const platforms = developerDir ? path.join(developerDir, "Platforms") : null;
  if (!platforms || !fs.existsSync(platforms)) return bySize;
  for (const platform of fs.readdirSync(platforms)) {
    for (const folder of ["Library/Frameworks", "Library/PrivateFrameworks", "usr/lib"]) {
      const root = path.join(platforms, platform, "Developer", folder);
      if (!isFolder(root)) continue;
      for (const rel of listFiles(root)) {
        const file = path.join(root, rel);
        const size = fs.statSync(file, { throwIfNoEntry: false })?.size;
        if (size === undefined) continue;
        if (!bySize.has(size)) bySize.set(size, []);
        bySize.get(size).push(file);
      }
    }
  }
  return bySize;
}

function xcodeCopy(bySize, bytes) {
  const candidates = bySize.get(bytes.length) || [];
  if (!candidates.length) return null;
  const digest = sha256(bytes);
  const copy = candidates.find((file) => sha256(fs.readFileSync(file)) === digest);
  return copy ? { copy, digest } : null;
}

function developerDirectory() {
  if (process.env.PRIVACY_SCAN_DEVELOPER_DIR && process.env.MERGE_GATE !== "true") {
    console.log("privacy-code-scan: PRIVACY_SCAN_DEVELOPER_DIR=" + process.env.PRIVACY_SCAN_DEVELOPER_DIR + " stands in for Xcode");
    return process.env.PRIVACY_SCAN_DEVELOPER_DIR;
  }
  return selectedXcode();
}

// A test run leaves the test bundles in the app that hosts them. In the merge gate PlugIns/<T>.xctest is left out when
// <T> is a unit or UI test target of project.yml and the bundle is a folder whose real path is that same place in the
// app; a file is left out only when its real path is inside that folder, so a symlink cannot hide anything else.
function gateTestBundles(app) {
  const plugIns = path.join(app, "PlugIns");
  const present = new Set(isFolder(plugIns) ? fs.readdirSync(plugIns).filter((name) => name.endsWith(".xctest")) : []);
  if (!present.size) return [];
  const { spec } = dumpSpec(IOS_DIR, "xcodegen", "parsed-json");
  return Object.entries(spec.targets || {})
    .filter(([name, target]) => TEST_TYPES.has(target.type) && present.has(name + ".xctest"))
    .map(([name, target]) => ({ name, type: target.type, dir: path.join(plugIns, name + ".xctest") }))
    .filter((bundle) => isFolder(bundle.dir) && realPath(bundle.dir) === path.join(realPath(app), "PlugIns", bundle.name + ".xctest"))
    .map((bundle) => ({ ...bundle, inside: realPath(bundle.dir) + path.sep }));
}

function inTestBundle(testBundles, file) {
  return testBundles.some((bundle) => realPath(file).startsWith(bundle.inside));
}

// shipped: an archived app on its way to upload. Nothing in it is skipped, since no test run puts files there, and a
// test bundle in it is itself a failure.
function scanProduct(app, { shipped = false, testBundles = [] } = {}) {
  const executable = path.join(app, path.basename(app, ".app"));
  if (!fs.existsSync(executable)) return { missing: true, executable, machos: 0, skipped: [], allowed: [], hits: [] };
  const hits = [];
  const skipped = [];
  const allowed = [];
  let machos = 0;
  let xcodeFiles = null;
  if (!isMachO(executable)) hits.push("<built>" + executable + ": the app executable is not a Mach-O file, so the check cannot read it");
  for (const rel of listFiles(app)) {
    const file = path.join(app, rel);
    if (inTestBundle(testBundles, file)) continue;
    try {
      if (!fs.statSync(file).isFile() || !isMachO(file)) continue;
    } catch (error) {
      hits.push("<built>" + file + ": cannot read it (" + (error.code || error.message) + "), so the check cannot tell what it holds");
      continue;
    }
    machos += 1;
    const evidence = machOEvidence(file);
    if (evidence.length && !shipped) {
      xcodeFiles ??= xcodeFilesBySize(developerDirectory());
      const match = xcodeCopy(xcodeFiles, fs.readFileSync(file));
      if (match) {
        skipped.push("<built>" + file + " (sha256 " + match.digest + " of Xcode's " + match.copy + ")");
        continue;
      }
    }
    for (const line of evidence) (AUTOLINK.some((rule) => rule.test(line)) ? allowed : hits).push("<built>" + file + ": " + line);
  }
  if (shipped) {
    const bundles = new Set(listFiles(app).map((rel) => rel.split(path.sep)).filter((parts) => parts.some((part) => part.endsWith(".xctest")))
      .map((parts) => parts.slice(0, parts.findIndex((part) => part.endsWith(".xctest")) + 1).join(path.sep)));
    for (const bundle of bundles) hits.push("<built>" + path.join(app, bundle) + ": a test bundle in a shipped app");
  }
  return { missing: false, executable, machos, skipped, allowed, hits };
}

const FIX = "remove it: the app ships with no App Tracking Transparency and no location use (owner decision 2026-11-26)";

function main(args) {
  if (args[0] === "--built" || args[0] === "--shipped") {
    if (!args[1]) throw new Error(args[0] + " needs the path of a built Parentodo.app");
    const shipped = args[0] === "--shipped";
    const gate = shipped || process.env.MERGE_GATE === "true";
    const refusal = gate ? gateXcodeRefusal() : null;
    if (refusal) {
      console.error("privacy-code-scan: FAIL: " + refusal);
      return 1;
    }
    const testBundles = !shipped && process.env.MERGE_GATE === "true" ? gateTestBundles(args[1]) : [];
    for (const bundle of testBundles) {
      console.log("privacy-code-scan: SKIP <built>" + bundle.dir + ": the project.yml test target " + bundle.name + " (" + bundle.type +
        "), left in the app by its test run; --shipped refuses any .xctest");
    }
    const plist = path.join(args[1], "Info.plist");
    const built = scanBuilt(plist);
    const product = scanProduct(args[1], { shipped, testBundles });
    let failed = false;
    for (const [missing, what, where] of [[built.missing, "built Info.plist", plist], [product.missing, "app binary", product.executable]]) {
      if (missing && gate) {
        console.error("privacy-code-scan: FAIL: no " + what + " at " + where + ", so the merge gate cannot check the product. Fix: find why the app build left no " + what + ", then rerun the gate.");
        failed = true;
      } else if (missing) {
        console.log("privacy-code-scan: note: no " + what + " at " + where + ": its built-product check was skipped");
      }
    }
    for (const line of product.skipped) console.log("privacy-code-scan: skipped " + line);
    for (const line of product.allowed) {
      console.log("privacy-code-scan: allowed " + line + " (a weak Swift autolink of the CoreLocation overlay with no CoreLocation call, allowed by lead decision 2026-11-28)");
    }
    const hits = [...built.hits, ...nestedPlistHits(args[1], testBundles), ...product.hits];
    if (hits.length) {
      console.error("privacy-code-scan: the built app takes on tracking or location use:\n  " + hits.join("\n  ") + "\nFix: " + FIX);
      return 1;
    }
    if (failed) return 1;
    if (!built.missing) console.log("privacy-code-scan: the built Info.plist asks for no tracking or location use");
    if (!product.missing) {
      console.log("privacy-code-scan: " + product.machos + " Mach-O file" + (product.machos === 1 ? "" : "s") +
        " in the built app link and load no CoreLocation and no AppTrackingTransparency");
    }
    return 0;
  }
  const { hits, files } = scan(IOS_DIR, { xcodegen: process.env.PREFLIGHT_XCODEGEN || "xcodegen" });
  if (hits.length) {
    console.error("privacy-code-scan: tracking or location use found:\n  " + hits.join("\n  ") + "\nFix: " + FIX);
    return 1;
  }
  console.log("privacy-code-scan: " + files + " files, no tracking or location use");
  return 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { scan, scanBuilt, scanInputs, SOURCE_EXT };
