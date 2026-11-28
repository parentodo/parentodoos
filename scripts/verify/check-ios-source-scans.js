#!/usr/bin/env node
// IOS-SCAN: text rules over the iOS app sources (parentodo-ios/Parentodo/Sources) and UI tests (ParentodoUITests).
// They were Swift test suites that ran only in an xcodebuild unit pass, so a lane that ran selected suites could land
// a head that broke one (train 4: fix/account-deletion-ios at e104fcbb). Here they run with no build, in the commit hook
// and, through verify-arch.sh, in the merge gate, which is where a tree that only a merge makes gets scanned.
//
//   node scripts/verify/check-ios-source-scans.js --staged | --all
//
// --staged scans the whole tree, but only when the change touches a scanned folder or this check.

const fs = require("node:fs");
const path = require("node:path");

const ID = "IOS-SCAN";
const TOOL = "scripts/verify/check-ios-source-scans.js";
const SOURCES = "parentodo-ios/Parentodo/Sources";
const UI_TESTS = "parentodo-ios/ParentodoUITests";
const SCANNED = [SOURCES, UI_TESTS];
const TRIGGERS = [...SCANNED.map((dir) => `${dir}/`), TOOL, "scripts/verify/checks.d/15-ios-source-scans.sh"];

// Session.signOut(reason:) is the single sign-out path (account deletion design, section 5): it erases the device and
// rebuilds the session graph. A new caller of the raw Auth sign-out would skip both.
const RAW_SIGN_OUT_FILES = new Set([
  "AuthRepository.swift",
  "DeviceDataEraser.swift",
  // DEBUG --resetAuth runs at launch, before a session or any user data exists.
  "ParentodoApp.swift",
]);
// Session.swift also calls it, on itself, when the SDK signs the user out (".signOut(reason:" does not match that call).
// SignInService calls it 3 times: prepareSession (.sessionInvalid when the signed-in session cannot be prepared),
// refuseDeletedAccount (an already-requested deletion) and validatedSession (the launch found the session ended: account gone or invalid).
const SESSION_SIGN_OUT_CALLERS = {
  "AccountDeletionService.swift": 1,
  "SettingViewModel.swift": 1,
  "SignInService.swift": 3,
};

// Alerts are notifications, not destinations, so they are left out.
const PRESENTATION_MARKERS = [".sheet(", ".fullScreenCover(", ".popover(", "navigationDestination(", "NavigationLink {", "NavigationLink(destination:"];
const UNTRACKED_PRESENTATIONS = {
  "Views/Onboarding/ChildProfileView.swift": "the date picker is a control inside the form, not a screen",
  "Views/Onboarding/TodoSetSelectionView.swift": "the preview uses an inline conditional, so no presentation is tracked",
  "Views/Setting/SettingPresentationModifiers.swift": "the share sheet is a system activity sheet, not a screen",
};

const SELECTOR_PREFIXES = ["buttons", "cells", "collectionViews", "images", "otherElements", "pickers", "scrollViews",
  "secureTextFields", "segmentedControls", "staticTexts", "switches", "tables", "tabBars.buttons", "textFields", "textViews"]
  .map((query) => `app.${query}["`);

const count = (text, needle) => text.split(needle).length - 1;
const beforeComment = (line) => line.split("//")[0];

// Whole-line // comments become empty and every "..." literal becomes "", so code words inside copy do not count.
function stripCommentsAndStrings(text) {
  return text.split("\n").map((line) => (line.trimStart().startsWith("//") ? "" : line)).join("\n")
    .replace(/"(?:[^"\\]|\\.)*"/g, '""');
}

// A stable identifier is lower-case kebab/snake text, optionally with Swift interpolation between those static segments.
// Interpolation at the start, unbalanced or empty interpolation, or any uppercase, space or punctuation in a static
// segment marks the literal as visible copy.
function looksLikeAccessibilityIdentifier(literal) {
  if (!literal) return false;
  const chars = [...literal];
  const segments = [];
  let segment = "";
  for (let i = 0; i < chars.length;) {
    if (chars[i] === "\\" && chars[i + 1] === "(") {
      segments.push(segment);
      segment = "";
      let depth = 1;
      let expression = "";
      let cursor = i + 2;
      for (; cursor < chars.length && depth > 0; cursor += 1) {
        if (chars[cursor] === "(") depth += 1;
        else if (chars[cursor] === ")" && --depth === 0) break;
        expression += chars[cursor];
      }
      if (depth !== 0 || !expression.replace(/[\p{Zs}\t]/gu, "")) return false;
      i = cursor + 1;
      continue;
    }
    segment += chars[i];
    i += 1;
  }
  segments.push(segment);
  return /^\p{Ll}/u.test(segments[0]) && segments.every((part) => /^[\p{Ll}\p{N}_.-]*$/u.test(part));
}

// Why the scan cannot read through the link at full ("" when it can): the Swift suites read a linked .swift file, so
// the scan reads it too, but only a file inside the scanned folders. A file elsewhere in the repo (docs/x.md) would be
// app source whose own path puts its edits in a tier that need not run this check (review r2 of 09ace64d).
function linkProblem(repo, full) {
  let real;
  try {
    real = fs.realpathSync.native(full);
  } catch {
    return "does not exist";
  }
  if (!real.startsWith(repo + path.sep)) return "is outside the repo";
  const stat = fs.statSync(real);
  if (stat.isDirectory()) return "is a folder";
  if (!stat.isFile()) return "is not a file";
  return SCANNED.some((dir) => real.startsWith(path.join(repo, dir) + path.sep)) ? "" : "is outside the scanned folders";
}

// The .swift files under dir (repo-relative), sorted, and the symlinks under it that cannot be read as one
// ({file, target, why}). hidden: false skips dot files and dot folders, as the suites that enumerated with
// .skipsHiddenFiles did.
function swiftFiles(root, dir, { hidden }) {
  const repo = fs.realpathSync.native(root);
  const files = [];
  const refused = [];
  const walk = (rel) => {
    for (const entry of fs.readdirSync(path.join(root, rel), { withFileTypes: true })) {
      if (!hidden && entry.name.startsWith(".")) continue;
      const child = `${rel}/${entry.name}`;
      if (entry.isDirectory()) walk(child);
      else if (entry.isSymbolicLink()) {
        const why = linkProblem(repo, path.join(root, child));
        if (why) refused.push({ file: child, target: fs.readlinkSync(path.join(root, child)), why });
        else if (entry.name.endsWith(".swift")) files.push(child);
      } else if (entry.isFile() && entry.name.endsWith(".swift")) files.push(child);
    }
  };
  walk(dir);
  return { files: files.sort(), refused };
}

function tree(root) {
  const texts = new Map();
  const read = (file) => {
    if (!texts.has(file)) texts.set(file, fs.readFileSync(path.join(root, file), "utf8"));
    return texts.get(file);
  };
  const exists = (file) => fs.existsSync(path.join(root, file));
  const isFolder = (dir) => fs.statSync(path.join(root, dir), { throwIfNoEntry: false })?.isDirectory() ?? false;
  // realpathSync.native asks the OS; the JS realpathSync drops "a/.." as text before it follows the link a.
  const real = fs.realpathSync.native(root);
  const isLinked = (dir) => fs.realpathSync.native(path.join(root, dir)) !== path.join(real, dir);
  const files = (dir, opts) => {
    const { files: found, refused } = swiftFiles(root, dir, opts);
    return { files: found.map((file) => ({ file, name: path.basename(file), text: read(file) })), refused };
  };
  return { read, exists, isFolder, isLinked, files };
}

// The 1-based lines of text where test(line) holds.
const linesWhere = (text, test) => text.split("\n").flatMap((line, index) => (test(line) ? [index + 1] : []));
const firstLine = (text, test) => linesWhere(text, test)[0] || 1;
const toolLine = (needle) => firstLine(fs.readFileSync(__filename, "utf8"), (line) => line.includes(needle));

// Each rule: id, the Swift test it replaces, and run(tree, files) returning findings {file, line, what, fix}. A rule
// with a root scans the .swift files under it (files), hidden ones too when hidden is true.
const RULES = [
  {
    id: "RAW_SIGN_OUT",
    swift: "SignOutCallSiteTests.rawSignOutIsConfined",
    root: SOURCES, hidden: true,
    run: (t, files) => files
      .filter(({ name }) => !RAW_SIGN_OUT_FILES.has(name))
      .flatMap(({ file, text }) => linesWhere(text, (line) => beforeComment(line).includes(".signOut()")).map((line) => ({
        file, line,
        what: "the raw Auth sign-out is called outside the Auth repository, the eraser and the DEBUG reset, so the device is not erased and the session graph is not rebuilt",
        fix: "call Session.signOut(reason:) instead of the raw sign-out",
      }))),
  },
  {
    id: "SESSION_SIGN_OUT_CALLERS",
    swift: "SignOutCallSiteTests.sessionSignOutCallersAreListed",
    root: SOURCES, hidden: true,
    run: (t, files) => {
      const calls = new Map();
      for (const { file, name, text } of files) {
        const lines = linesWhere(text, (line) => beforeComment(line).includes(".signOut(reason:"));
        if (!lines.length) continue;
        const seen = calls.get(name) || { file, line: lines[0], count: 0, files: [] };
        seen.count += lines.length;
        seen.files.push(file);
        calls.set(name, seen);
      }
      const names = [...new Set([...calls.keys(), ...Object.keys(SESSION_SIGN_OUT_CALLERS)])].sort();
      return names.flatMap((name) => {
        const have = calls.get(name);
        const want = SESSION_SIGN_OUT_CALLERS[name] || 0;
        if (have && have.files.length > 1) {
          return [{
            file: have.file, line: have.line,
            what: `${have.files.length} Sources files named ${name} call Session.signOut(reason:) (${have.files.join(", ")}), but the caller list in ${TOOL} keys on the file name`,
            fix: "rename one of the files, so each caller has its own entry in SESSION_SIGN_OUT_CALLERS",
          }];
        }
        if ((have ? have.count : 0) === want) return [];
        return [have ? {
          file: have.file, line: have.line,
          what: `${name} calls Session.signOut(reason:) ${have.count} time(s), but the caller list in ${TOOL} says ${want}`,
          fix: `if that count is meant, set "${name}": ${have.count} in SESSION_SIGN_OUT_CALLERS in ${TOOL} and keep the comment above it naming each caller; otherwise restore or remove the call`,
        } : {
          file: TOOL, line: toolLine(`"${name}":`),
          what: `the caller list says ${name} calls Session.signOut(reason:) ${want} time(s), but no Sources file of that name calls it`,
          fix: `delete the "${name}" entry from SESSION_SIGN_OUT_CALLERS, or restore the call`,
        }];
      });
    },
  },
  {
    id: "PASTEBOARD",
    swift: "ForbiddenAPIsTests.noPasteboardReferencesInSources",
    root: SOURCES, hidden: false,
    run: (t, files) => files.flatMap(({ file, text }) => linesWhere(text, (line) => line.includes("UIPasteboard")).map((line) => ({
      file, line,
      what: "the forbidden API UIPasteboard is referenced in Sources (Issue #50); pasteboard access triggers App Store Required-Reasons-API rejection unless declared in PrivacyInfo.xcprivacy",
      fix: "remove the reference; do not use UIPasteboard, rely on Universal Links or the custom scheme for invite tokens",
    }))),
  },
  {
    id: "UI_TEST_VISIBLE_COPY",
    swift: "ForbiddenAPIsTests.uiTestsUseAccessibilityIdentifiersForAppElements",
    root: UI_TESTS, hidden: false,
    run: (t, files) => files.flatMap(({ file, text }) => text.split("\n").flatMap((line, index) => SELECTOR_PREFIXES.flatMap((prefix) => {
      const found = [];
      for (let at = line.indexOf(prefix); at !== -1; at = line.indexOf(prefix, at)) {
        const start = at + prefix.length;
        const end = line.indexOf('"', start);
        if (end === -1) break;
        const literal = line.slice(start, end);
        if (!looksLikeAccessibilityIdentifier(literal)) {
          found.push({
            file, line: index + 1,
            what: `the UI test finds an app element by visible copy, ${prefix.slice(0, -1)}"${literal}"], which is localized and may change`,
            fix: "query a stable kebab-case accessibility identifier instead, or fix the app view to expose one",
          });
        }
        at = end + 1;
      }
      return found;
    }))),
  },
  {
    id: "ANALYTICS_SCREEN",
    swift: "AnalyticsCoverageTests.presentedDestinationsAreTracked",
    root: `${SOURCES}/Views`, hidden: false,
    run: (t, files) => files.flatMap(({ file, text }) => {
      const relative = file.slice(SOURCES.length + 1);
      const code = stripCommentsAndStrings(text);
      const presentations = PRESENTATION_MARKERS.reduce((total, marker) => total + count(code, marker), 0);
      if (!presentations || UNTRACKED_PRESENTATIONS[relative]) return [];
      const declared = count(code, ".analyticsScreen(");
      if (declared >= presentations) return [];
      return [{
        file, line: firstLine(code, (line) => PRESENTATION_MARKERS.some((marker) => line.includes(marker))),
        what: `a view presents a destination without declaring its screen: ${relative} presents ${presentations}, declares ${declared}`,
        fix: "add .analyticsScreen(<screen>) to each presented destination",
      }];
    }),
  },
  {
    id: "ANALYTICS_ALLOWLIST",
    swift: "AnalyticsCoverageTests.allowlistMatchesReality",
    run: (t) => Object.keys(UNTRACKED_PRESENTATIONS).sort().flatMap((relative) => {
      const file = `${SOURCES}/${relative}`;
      const gone = !t.exists(file);
      if (!gone && PRESENTATION_MARKERS.some((marker) => stripCommentsAndStrings(t.read(file)).includes(marker))) return [];
      return [{
        file: TOOL, line: toolLine(`"${relative}":`),
        what: gone ? `${relative}: file is gone` : `${relative}: no presentation left, so the exception is stale`,
        fix: `remove the "${relative}" entry from UNTRACKED_PRESENTATIONS in ${TOOL}`,
      }];
    }),
  },
  {
    id: "ANALYTICS_COLLECTION",
    swift: "AnalyticsCoverageTests.collectionFollowsTheEmulatorFlag",
    run: (t) => {
      const file = `${SOURCES}/App/ParentodoApp.swift`;
      if (!t.exists(file)) {
        return [{ file, line: 1, what: "the app entry point is gone, so where analytics collection is switched cannot be checked", fix: `restore ${file}, or point this rule in ${TOOL} at the new entry point` }];
      }
      const code = stripCommentsAndStrings(t.read(file));
      const line = firstLine(code, (text) => text.includes("disableCollection()"));
      const findings = [];
      const sites = count(code, "disableCollection()");
      if (sites !== 1) {
        findings.push({ file, line, what: `collection must be switched off in exactly one place, found ${sites}`, fix: "keep exactly one FirebaseAnalyticsRepository.disableCollection() call" });
      }
      if (!/if UserRepository\.useEmulators \{\s*FirebaseAnalyticsRepository\.disableCollection\(\)/.test(code)) {
        findings.push({ file, line, what: "disabling collection must sit behind UserRepository.useEmulators, or every dev TestFlight build collects nothing", fix: "make FirebaseAnalyticsRepository.disableCollection() the first statement of if UserRepository.useEmulators {" });
      }
      if (!code.includes("FirebaseAnalyticsRepository.enableCollection()")) {
        findings.push({ file, line, what: "a build that previously ran against the emulator leaves collection off on that device, so the app must re-enable it", fix: "call FirebaseAnalyticsRepository.enableCollection() when the app does not use the emulators" });
      }
      return findings;
    },
  },
  {
    id: "ANALYTICS_RAW_VALUE",
    swift: "AnalyticsCoverageTests.noRawValueConstruction",
    root: SOURCES, hidden: false,
    run: (t, files) => files.flatMap(({ file, text }) => linesWhere(stripCommentsAndStrings(text), (line) => line.includes("AnalyticsScreen(rawValue:")).map((line) => ({
      file, line,
      what: "AnalyticsScreen(rawValue:) bypasses the typed vocabulary",
      fix: "use an AnalyticsScreen case",
    }))),
  },
  {
    id: "GOOGLE_SILENT_RESTORE",
    swift: "AccountDeletionContractTests.googleRestoreIsNeverCalled",
    root: SOURCES, hidden: true,
    run: (t, files) => files.flatMap(({ file, text }) => linesWhere(text, (line) => line.includes("restorePreviousSignIn")).map((line) => ({
      file, line,
      what: "restorePreviousSignIn would satisfy the account deletion re-auth gate with no user present (Google re-authentication is interactive)",
      fix: "remove it and use the interactive Google sign-in",
    }))),
  },
  {
    id: "FIRESTORE_FACTORY",
    swift: "FirestoreFactoryTests.onlyTheFactoryCallsTheSDK",
    root: SOURCES, hidden: true,
    run: (t, files) => files
      .filter(({ name }) => name !== "FirestoreFactory.swift")
      .flatMap(({ file, text }) => linesWhere(text, (line) => beforeComment(line).includes("Firestore.firestore(")).map((line) => ({
        file, line,
        what: "a Firestore instance is made outside FirestoreFactory, so it misses the cache and emulator settings, and the device eraser cannot terminate it",
        fix: "call FirestoreFactory.configured(database:)",
      }))),
  },
];

// Every finding in the tree at root: {rule, file, line, what, fix}. A missing root is a finding, as the Swift suites
// threw when theirs was gone: a rule that scans no file passes whatever the tree holds.
function scan(root) {
  const t = tree(root);
  return RULES.flatMap((rule) => {
    if (rule.root && !t.isFolder(rule.root)) {
      return [{
        rule: rule.id, file: rule.root, line: 1,
        what: `${rule.root} is not a folder, so ${rule.id} checks nothing`,
        fix: `restore the folder, or point ${rule.id} in ${TOOL} at the folder that replaced it`,
      }];
    }
    // A linked folder would let a file whose own path is elsewhere (docs/uit/X.swift) be scanned under the root's path.
    if (rule.root && t.isLinked(rule.root)) {
      return [{
        rule: rule.id, file: rule.root, line: 1,
        what: `${rule.root} is reached through a symlink, so ${rule.id} would scan files whose own paths are outside it`,
        fix: "replace the link with the folder itself (check 14 allows no symlink there)",
      }];
    }
    const { files, refused } = rule.root ? t.files(rule.root, { hidden: rule.hidden }) : { files: [], refused: [] };
    return [
      ...refused.map(({ file, target, why }) => ({
        file, line: 1,
        what: `${file} is a symlink to ${target}, which ${why}, so ${rule.id} cannot scan it`,
        fix: "replace the link with the file it points to (check 14 allows no symlink there)",
      })),
      ...rule.run(t, files),
    ].map((finding) => ({ rule: rule.id, ...finding }));
  });
}

function main(args) {
  const mode = args[0];
  if (args.length !== 1 || (mode !== "--staged" && mode !== "--all")) {
    console.error("usage: check-ios-source-scans.js --staged | --all");
    return 2;
  }
  const root = path.resolve(__dirname, "../..");
  if (mode === "--staged") {
    const { changedPaths } = require("./lib/changed-paths");
    const staged = changedPaths({ root, staged: true });
    if (!staged.some((file) => TRIGGERS.some((trigger) => (trigger.endsWith("/") ? file.startsWith(trigger) : file === trigger)))) return 0;
  }
  const findings = scan(root);
  for (const { rule, file, line, what, fix } of findings) console.log(`${ID}:${rule}: ${what} at ${file}:${line}. Fix: ${fix}.`);
  return findings.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));

module.exports = { scan, RULES, looksLikeAccessibilityIdentifier, TRIGGERS, RAW_SIGN_OUT_FILES, UNTRACKED_PRESENTATIONS };
