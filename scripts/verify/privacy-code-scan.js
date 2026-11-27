// Finds every place the iOS app could take on App Tracking Transparency or location use.
// A usage description enters the app through project.yml INFOPLIST_KEY_* settings (any target, config or settings group),
// an Info.plist or InfoPlist.strings file, an xcconfig file or the generated pbxproj; an API enters through any Swift,
// Objective-C or header file a shipping target compiles. Config files are scanned across parentodo-ios. Source files are
// the ones project.yml lists for every target that is not a test bundle, so a new source folder is scanned once it
// compiles. Every file is scanned for the same tokens, case-insensitively, so no place can be forgotten.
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

// skip(name, rel): true leaves the folder name, found in rel, out.
function listFiles(dir, skip = () => false, rel = "") {
  const out = [];
  for (const entry of fs.readdirSync(path.join(dir, rel), { withFileTypes: true })) {
    const next = path.join(rel, entry.name);
    if (entry.isDirectory()) {
      if (!skip(entry.name, rel)) out.push(...listFiles(dir, skip, next));
    } else out.push(next);
  }
  return out;
}

const unquote = (value) => value.trim().replace(/^(["'])(.*)\1$/, "$2");
const indentOf = (line) => line.length - line.trimStart().length;

// The source paths of every targets or targetTemplates entry in project.yml whose type is not a test bundle.
// Throws on a shape it cannot read, so a project.yml change can never turn into an empty scan.
function appSourcePaths(iosDir) {
  const lines = fs.readFileSync(path.join(iosDir, "project.yml"), "utf8").split("\n")
    .map((line) => line.replace(/\s+#.*$/, "")).filter((line) => line.trim() !== "" && !/^\s*#/.test(line));
  const targets = [];
  let section = null;
  let target = null;
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const indent = indentOf(line);
    if (indent === 0) {
      section = /^(targets|targetTemplates):\s*$/.test(line) ? line : null;
      target = null;
      continue;
    }
    if (!section) continue;
    if (indent === 2 && /^\s*[^\s-][^:]*:\s*$/.test(line)) {
      target = { name: line.trim().slice(0, -1), type: null, sources: [] };
      targets.push(target);
      continue;
    }
    if (!target || indent !== 4) continue;
    const field = /^\s*(type|sources):\s*(.*)$/.exec(line);
    if (!field) continue;
    if (field[1] === "type") {
      target.type = unquote(field[2]);
      continue;
    }
    if (field[2] !== "") {
      const flow = /^\[(.*)\]$/.exec(field[2].trim());
      for (const item of flow ? flow[1].split(",") : [field[2]]) target.sources.push({ path: unquote(item), optional: false });
      continue;
    }
    while (i + 1 < lines.length && indentOf(lines[i + 1]) > 4) {
      const item = /^(\s*)-\s*(.*)$/.exec(lines[i + 1]);
      if (!item) throw new Error("project.yml target " + target.name + ": cannot read the sources line '" + lines[i + 1].trim() + "'");
      const body = [item[2]];
      i += 1;
      while (i + 1 < lines.length && indentOf(lines[i + 1]) > item[1].length) body.push(lines[++i].trim());
      const keyed = body.map((part) => /^([A-Za-z]+):\s*(.*)$/.exec(part)).filter(Boolean);
      const pathField = keyed.find(([, key]) => key === "path");
      if (pathField) {
        target.sources.push({ path: unquote(pathField[2]), optional: keyed.some(([, key, value]) => key === "optional" && unquote(value) === "true") });
      } else if (keyed.length === 0 && body.length === 1) {
        target.sources.push({ path: unquote(body[0]), optional: false });
      } else {
        throw new Error("project.yml target " + target.name + ": a sources entry has no path: '" + body.join(" ") + "'");
      }
    }
  }
  const shipping = targets.filter((t) => !TEST_TYPES.has(t.type));
  const sources = shipping.flatMap((t) => t.sources);
  if (sources.length === 0) throw new Error("project.yml lists no source path for any target that is not a test bundle");
  for (const source of sources) {
    if (!source.optional && !fs.existsSync(path.join(iosDir, source.path))) {
      throw new Error("project.yml lists the source path " + source.path + ", which does not exist");
    }
  }
  return [...new Set(sources.map((s) => path.normalize(s.path)))].filter((p) => fs.existsSync(path.join(iosDir, p)));
}

function sourceFiles(iosDir) {
  const files = [];
  for (const root of appSourcePaths(iosDir)) {
    const absolute = path.join(iosDir, root);
    const inside = fs.statSync(absolute).isDirectory() ? listFiles(absolute).map((rel) => path.join(root, rel)) : [root];
    files.push(...inside.filter((rel) => SOURCE_EXT.includes(path.extname(rel).toLowerCase())));
  }
  return files;
}

// Every file the scan reads, relative to iosDir.
function scanInputs(iosDir) {
  const inputs = new Set(sourceFiles(iosDir));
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
function scan(iosDir, { overrides = {} } = {}) {
  const texts = new Map();
  let inputs;
  try {
    inputs = scanInputs(iosDir);
  } catch (error) {
    return { hits: ["project.yml: " + error.message] };
  }
  for (const rel of inputs) texts.set(rel, fs.readFileSync(path.join(iosDir, rel), "utf8"));
  for (const [rel, text] of Object.entries(overrides)) texts.set(rel, text);
  return { hits: [...texts].flatMap(([rel, text]) => hitsIn(rel, text)) };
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
  const { hits } = scan(iosDir);
  if (hits.length) {
    console.error("privacy-code-scan: tracking or location use found:\n  " + hits.join("\n  ") + "\nFix: " + FIX);
    return 1;
  }
  console.log("privacy-code-scan: " + scanInputs(iosDir).length + " files, no tracking or location use");
  return 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { scan, scanBuilt, scanInputs };
