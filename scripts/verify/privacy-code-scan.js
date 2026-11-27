// Finds every place the iOS app could take on App Tracking Transparency or location use.
// A usage description enters the app through project.yml INFOPLIST_KEY_* settings (any target, config or settings group),
// an Info.plist or InfoPlist.strings file, an xcconfig file, the generated pbxproj, or the built Info.plist.
// Every text file of those kinds is scanned for the same tokens, case-insensitively, so no place can be forgotten.
const fs = require("node:fs");
const path = require("node:path");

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
const SKIP_DIRS = new Set(["build", "DerivedData", ".build", "node_modules", "Pods", ".git"]);
const SKIP_FILES = /^GoogleService-Info.*\.plist$/;

function listFiles(dir, rel = "") {
  const out = [];
  for (const entry of fs.readdirSync(path.join(dir, rel), { withFileTypes: true })) {
    const next = path.join(rel, entry.name);
    if (entry.isDirectory()) {
      if (!SKIP_DIRS.has(entry.name)) out.push(...listFiles(dir, next));
    } else out.push(next);
  }
  return out;
}

function builtInfoPlists() {
  const root = path.join(process.env.HOME || "", "Library/Developer/Xcode/DerivedData");
  if (!fs.existsSync(root)) return [];
  const found = [];
  for (const project of fs.readdirSync(root).filter((name) => name.startsWith("Parentodo-"))) {
    const products = path.join(root, project, "Build/Products");
    if (!fs.existsSync(products)) continue;
    for (const config of fs.readdirSync(products)) {
      const plist = path.join(products, config, "Parentodo.app/Info.plist");
      if (fs.existsSync(plist)) found.push(plist);
    }
  }
  return found;
}

// overrides: relative path -> text, replacing or adding a file. builtPlists: absolute paths, or null for the DerivedData lookup.
function scan(iosDir, { overrides = {}, builtPlists = null } = {}) {
  const texts = new Map();
  for (const rel of listFiles(iosDir)) {
    const ext = path.extname(rel).toLowerCase();
    const isSource = rel.startsWith("Parentodo" + path.sep + "Sources") && SOURCE_EXT.includes(ext);
    const isBridging = SOURCE_EXT.includes(ext) && /Bridging-Header\.h$/.test(rel);
    const isConfig = CONFIG_EXT.includes(ext) && !SKIP_FILES.test(path.basename(rel));
    if (isSource || isBridging || isConfig) texts.set(rel, fs.readFileSync(path.join(iosDir, rel), "utf8"));
  }
  for (const [rel, text] of Object.entries(overrides)) texts.set(rel, text);
  const notes = [];
  const built = builtPlists ?? builtInfoPlists();
  if (built.length === 0) notes.push("no built Info.plist found under DerivedData: the built-product check was skipped");
  for (const plist of built) texts.set("<built>" + plist, fs.existsSync(plist) ? fs.readFileSync(plist, "utf8") : "");
  const hits = [];
  for (const [rel, text] of texts) {
    const ext = path.extname(rel).toLowerCase();
    const isSource = SOURCE_EXT.includes(ext);
    const match = (isSource ? SOURCE_REGEX : KEY_REGEX).exec(text);
    if (match) hits.push(rel + ": " + match[0]);
    if (!isSource && BACKGROUND_LOCATION.test(text)) hits.push(rel + ": UIBackgroundModes location");
  }
  return { hits, notes };
}

module.exports = { scan };
