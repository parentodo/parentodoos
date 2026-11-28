// Finds every place the iOS app could take on App Tracking Transparency or location use.
// A usage description enters the app through project.yml INFOPLIST_KEY_* settings (any target, config or settings group),
// an Info.plist or InfoPlist.strings file, an xcconfig file or the generated pbxproj; an API enters through any Swift,
// Objective-C or header file a shipping target compiles. Config files are scanned across parentodo-ios. Source files are
// the source paths of every target that is not a test bundle, as xcodegen dump resolves project.yml, and every local
// Swift package folder, so a new source folder is scanned once it compiles. Not read: remote packages, binary
// frameworks, Swift a build script writes, and projectReferences. Every file is scanned for the same tokens,
// case-insensitively, so no place can be forgotten.
//   node scripts/verify/privacy-code-scan.js            scans the checkout (preflight check_privacy_code)
//   node scripts/verify/privacy-code-scan.js --built APP  scans APP/Info.plist (local-build.sh, after each app build).
//     With MERGE_GATE=true a missing Info.plist fails; elsewhere it is a note.
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const KEY_TOKENS = [
  "NSUserTrackingUsageDescription",
  "NSLocation\\w*UsageDescription",
  "AppTrackingTransparency",
  "ATTrackingManager",
  "requestTrackingAuthorization",
  "CoreLocation",
  "CLLocationManager",
];
const SOURCE_ONLY_TOKENS = ["attConsentStatus", "lastLoginCity", "lastLoginCountry", "freeipapi"];
const BACKGROUND_LOCATION = /UIBackgroundModes[\s\S]{0,400}?(?:["'>\s-])location(?:["'<\s,\]]|$)/i;
const KEY_REGEX = new RegExp(KEY_TOKENS.join("|"), "i");
const SOURCE_REGEX = new RegExp([...KEY_TOKENS, ...SOURCE_ONLY_TOKENS].join("|"), "i");

const SOURCE_EXT = [".swift", ".h", ".m", ".mm"];
const CONFIG_EXT = [".yml", ".yaml", ".plist", ".strings", ".xcstrings", ".xcconfig", ".pbxproj", ".entitlements"];
const TEST_TYPES = new Set(["bundle.unit-test", "bundle.ui-testing"]);
// Left out of the config sweep: build output and package checkouts at the parentodo-ios root, node_modules and .git
// anywhere. A source folder is walked whole, because Xcode compiles every source file in it.
const ROOT_SKIP_DIRS = new Set(["build", "DerivedData", ".build", "Pods"]);
const SKIP_DIRS = new Set(["node_modules", ".git"]);
const configSkip = (name, rel) => SKIP_DIRS.has(name) || (rel === "" && ROOT_SKIP_DIRS.has(name));
const SKIP_FILES = /^GoogleService-Info.*\.plist$/;

// skip(name, rel): true leaves the folder name, found in rel, out. A symlinked folder is followed, as Xcode
// compiles what it holds; seen stops a symlink cycle.
function listFiles(dir, skip = () => false, rel = "", seen = new Set([fs.realpathSync(dir)])) {
  const out = [];
  for (const entry of fs.readdirSync(path.join(dir, rel), { withFileTypes: true })) {
    const next = path.join(rel, entry.name);
    const folder = entry.isDirectory() || (entry.isSymbolicLink() && isFolder(path.join(dir, next)));
    if (!folder) out.push(next);
    else if (!skip(entry.name, rel)) {
      const real = fs.realpathSync(path.join(dir, next));
      if (seen.has(real)) continue;
      seen.add(real);
      out.push(...listFiles(dir, skip, next, seen));
    }
  }
  return out;
}

function isFolder(file) {
  try {
    return fs.statSync(file).isDirectory();
  } catch {
    return false;
  }
}

// project.yml as XcodeGen resolves it: include files, targetTemplates and any YAML layout.
function resolvedSpec(iosDir, xcodegen) {
  try {
    const json = execFileSync(xcodegen, ["dump", "--type", "parsed-json", "--no-env", "--spec", path.join(iosDir, "project.yml")],
      { cwd: iosDir, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], maxBuffer: 64 * 1024 * 1024 });
    return JSON.parse(json);
  } catch (error) {
    const said = [error.stdout, error.stderr].filter(Boolean).join(" ").trim() || error.message;
    throw new Error("xcodegen dump failed, so the compiled sources are unknown: " + said +
      ". Fix: install xcodegen (scripts/setup.sh), or fix project.yml until xcodegen dump runs");
  }
}

// Every source path of every target that is not a test bundle, and every local Swift package folder, relative to
// iosDir. Throws when it cannot tell, so a project.yml change can never turn into an empty scan.
function appSourceRoots(iosDir, xcodegen) {
  const spec = resolvedSpec(iosDir, xcodegen);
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
  return { sources: existing(sources), packages: existing(packages) };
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

// overrides: relative path -> text, replacing or adding a file. A project.yml the scan cannot read is a hit.
function scan(iosDir, { overrides = {}, xcodegen = "xcodegen" } = {}) {
  const texts = new Map();
  let inputs;
  try {
    inputs = scanInputs(iosDir, xcodegen);
  } catch (error) {
    return { hits: ["project.yml: " + error.message], files: 0 };
  }
  for (const rel of inputs) texts.set(rel, fs.readFileSync(path.join(iosDir, rel), "utf8"));
  for (const [rel, text] of Object.entries(overrides)) texts.set(rel, text);
  return { hits: [...texts].flatMap(([rel, text]) => hitsIn(rel, text)), files: inputs.length };
}

// The Info.plist of a built Parentodo.app, converted to XML first because Xcode writes it binary.
function scanBuilt(plist) {
  if (!fs.existsSync(plist)) return { missing: true, hits: [] };
  const xml = execFileSync("plutil", ["-convert", "xml1", "-o", "-", plist], { encoding: "utf8" });
  return { missing: false, hits: hitsIn("<built>" + plist, xml) };
}

const FIX = "remove it: the app ships with no App Tracking Transparency and no location use (owner decision 2026-11-26)";

function main(args) {
  if (args[0] === "--built") {
    if (!args[1]) throw new Error("--built needs the path of a built Parentodo.app");
    const plist = path.join(args[1], "Info.plist");
    const { missing, hits } = scanBuilt(plist);
    if (missing && process.env.MERGE_GATE === "true") {
      console.error("privacy-code-scan: FAIL: no built Info.plist at " + plist + ", so the merge gate cannot check the product. Fix: find why the app build left no Info.plist, then rerun the gate.");
      return 1;
    }
    if (missing) {
      console.log("privacy-code-scan: note: no built Info.plist at " + plist + ": the built-product check was skipped");
      return 0;
    }
    if (hits.length) {
      console.error("privacy-code-scan: the built app takes on tracking or location use:\n  " + hits.join("\n  ") + "\nFix: " + FIX);
      return 1;
    }
    console.log("privacy-code-scan: the built Info.plist asks for no tracking or location use");
    return 0;
  }
  const iosDir = path.resolve(__dirname, "../../parentodo-ios");
  const { hits, files } = scan(iosDir);
  if (hits.length) {
    console.error("privacy-code-scan: tracking or location use found:\n  " + hits.join("\n  ") + "\nFix: " + FIX);
    return 1;
  }
  console.log("privacy-code-scan: " + files + " files, no tracking or location use");
  return 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { scan, scanBuilt, scanInputs };
