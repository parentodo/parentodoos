const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");

const { scan, looksLikeAccessibilityIdentifier, RAW_SIGN_OUT_FILES, UNTRACKED_PRESENTATIONS } = require("./check-ios-source-scans.js");
const { sealedEnv } = require("../build/lib/test-env");

const SOURCES = "parentodo-ios/Parentodo/Sources";
const UI_TESTS = "parentodo-ios/ParentodoUITests";
const TOOL = "scripts/verify/check-ios-source-scans.js";

// A tree that breaks no rule. The LoginViewModel lines are the three callers of 8756773e. Each file the analytics
// allowlist excuses gets a presentation, so no exception is stale.
const CLEAN = {
  ...Object.fromEntries(Object.keys(UNTRACKED_PRESENTATIONS).map((file) => [`${SOURCES}/${file}`, "        .sheet(isPresented: $shown) { Detail() }\n"])),
  [`${SOURCES}/App/ParentodoApp.swift`]: [
    "@main struct ParentodoApp: App {",
    "    init() {",
    "        if UserRepository.useEmulators {",
    "            FirebaseAnalyticsRepository.disableCollection()",
    "        } else {",
    "            FirebaseAnalyticsRepository.enableCollection()",
    "        }",
    "        try? Auth.auth().signOut()",
    "    }",
    "}",
  ].join("\n"),
  [`${SOURCES}/App/Session.swift`]: "    func signOut(reason: SignOutReason) async throws {\n            try await signOut(reason: .signedOutBySDK)\n",
  [`${SOURCES}/App/DeviceDataEraser.swift`]: "                try authRepository.signOut()\n",
  [`${SOURCES}/App/FirestoreFactory.swift`]: "        let firestore = Firestore.firestore(database: database)\n",
  [`${SOURCES}/Repositories/AuthRepository.swift`]: "            try Auth.auth().signOut()\n            GIDSignIn.sharedInstance.signOut()\n",
  [`${SOURCES}/ViewModels/LoginViewModel.swift`]: [
    "            try? await session.signOut(reason: .sessionInvalid)",
    "            try await session.signOut(reason: .accountDeleted(AccountDeletionNotice(state: .alreadyRequested)))",
    "            try? await session.signOut(reason: ended.accountGone ? .accountGone : .sessionInvalid)",
  ].join("\n"),
  [`${SOURCES}/ViewModels/AccountDeletionViewModel.swift`]: "            try await session.signOut(reason: .accountDeleted(notice))\n",
  [`${SOURCES}/ViewModels/SettingViewModel.swift`]: "            try await session.signOut(reason: .userRequested)\n",
  [`${SOURCES}/Views/Home/HomeView.swift`]: [
    "        .sheet(isPresented: $adding) {",
    "            AddTodoView().analyticsScreen(.addTodo)",
    "        }",
    "        // .fullScreenCover(isPresented: $old) { OldView() }",
    '        Text("NavigationLink { AnalyticsScreen(rawValue: x) }")',
  ].join("\n"),
  [`${SOURCES}/Models/AnalyticsScreen.swift`]: "enum AnalyticsScreen: String { case addTodo }\n",
  [`${UI_TESTS}/HomeUITests.swift`]: 'app.tabBars.buttons["tab-home"].tap()\napp.staticTexts["todo-row-\\(id)"].tap()\n',
};

function makeTree(t, overrides = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ios-scan-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const [file, text] of Object.entries({ ...CLEAN, ...overrides })) {
    if (text === null) continue;
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    if (typeof text === "object") fs.symlinkSync(text.link, path.join(root, file));
    else fs.writeFileSync(path.join(root, file), text);
  }
  return root;
}

const found = (root) => scan(root).map(({ rule, file, line }) => `${rule} ${file}:${line}`);
const lineOfTool = (needle) => fs.readFileSync(path.join(__dirname, "check-ios-source-scans.js"), "utf8").split("\n").findIndex((line) => line.includes(needle)) + 1;

test("the clean fixture and today's tree break no rule", (t) => {
  assert.deepEqual(found(makeTree(t)), []);
  assert.deepEqual(found(path.resolve(__dirname, "../..")), []);
});

test("RAW_SIGN_OUT: a raw Auth sign-out outside the three allowed files fails; one behind // does not", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Views/Setting/SettingView.swift`]: "// Auth.auth().signOut() was here\n        try? Auth.auth().signOut()\n" });
  assert.deepEqual(found(root), [`RAW_SIGN_OUT ${SOURCES}/Views/Setting/SettingView.swift:2`]);
});

test("SESSION_SIGN_OUT_CALLERS: a caller added without the list fails, as 030eae87 added the third LoginViewModel call", (t) => {
  const login = CLEAN[`${SOURCES}/ViewModels/LoginViewModel.swift`];
  const added = makeTree(t, { [`${SOURCES}/ViewModels/LoginViewModel.swift`]: `${login}\n            try? await session.signOut(reason: .sessionInvalid)` });
  assert.deepEqual(scan(added).map(({ rule, what }) => `${rule} ${what}`),
    [`SESSION_SIGN_OUT_CALLERS LoginViewModel.swift calls Session.signOut(reason:) 4 time(s), but the caller list in ${TOOL} says 3`]);
  const newFile = makeTree(t, { [`${SOURCES}/ViewModels/FamilyViewModel.swift`]: "\n  try await session.signOut(reason: .userRequested)\n" });
  assert.deepEqual(found(newFile), [`SESSION_SIGN_OUT_CALLERS ${SOURCES}/ViewModels/FamilyViewModel.swift:2`]);
});

test("SESSION_SIGN_OUT_CALLERS: a pinned call site that is removed fails, and a pinned file that is gone names the list", (t) => {
  const removed = makeTree(t, { [`${SOURCES}/ViewModels/LoginViewModel.swift`]: "            try? await session.signOut(reason: .sessionInvalid)\n            // try await session.signOut(reason: .accountDeleted(n))\n" });
  assert.deepEqual(found(removed), [`SESSION_SIGN_OUT_CALLERS ${SOURCES}/ViewModels/LoginViewModel.swift:1`]);
  const gone = makeTree(t, { [`${SOURCES}/ViewModels/SettingViewModel.swift`]: null });
  assert.deepEqual(found(gone), [`SESSION_SIGN_OUT_CALLERS ${TOOL}:${lineOfTool('"SettingViewModel.swift":')}`]);
});

test("PASTEBOARD: UIPasteboard anywhere in Sources fails, comments included", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Views/Invite/InviteView.swift`]: "let token = UIPasteboard.general.string\n// UIPasteboard is banned\n" });
  assert.deepEqual(found(root), [`PASTEBOARD ${SOURCES}/Views/Invite/InviteView.swift:1`, `PASTEBOARD ${SOURCES}/Views/Invite/InviteView.swift:2`]);
});

test("UI_TEST_VISIBLE_COPY: a UI test that finds an app element by visible copy fails", (t) => {
  const root = makeTree(t, { [`${UI_TESTS}/LoginUITests.swift`]: 'app.buttons["tab-home"].tap(); app.buttons["Continue"].tap()\n\napp.tabBars.buttons["Home"].tap()\n' });
  assert.deepEqual(scan(root).map(({ rule, file, line, what }) => `${rule} ${file}:${line} ${what.split(", ")[1]}`), [
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/LoginUITests.swift:1 app.buttons["Continue"]`,
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/LoginUITests.swift:3 app.tabBars.buttons["Home"]`,
  ]);
});

test("UI_TEST_VISIBLE_COPY: the classifier accepts stable identifiers and rejects visible copy", () => {
  const cases = [
    ["todo-row-custom-id", true], ["tab-home", true], ["contents-guide-child-\\(guide.memberId)", true],
    ["6 todos\nwere added.", false], ["Hello \\(name)", false], ["todo \\(count) items", false], ["\\(name)", false],
    ["", false], ["parentodo-child-\\(name", false], ["Todo-Row-\\(id)", false], ["todo-row-\\( )", false],
  ];
  for (const [literal, accepted] of cases) {
    assert.equal(looksLikeAccessibilityIdentifier(literal), accepted, `literal '${literal}' must be classed as ${accepted ? "stable" : "visible copy"}`);
  }
});

test("ANALYTICS_SCREEN: a presented destination without a screen fails; markers in comments and strings do not count", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Views/Home/TodoDetailView.swift`]: [
    "        // .analyticsScreen(.todoDetail)",
    "        .navigationDestination(for: Todo.self) { TodoEditView(todo: $0) }",
    '        Text(".analyticsScreen(")',
  ].join("\n") });
  assert.deepEqual(scan(root).map(({ rule, file, line, what }) => `${rule} ${file}:${line} ${what.split(": ")[1]}`),
    [`ANALYTICS_SCREEN ${SOURCES}/Views/Home/TodoDetailView.swift:2 Views/Home/TodoDetailView.swift presents 1, declares 0`]);
});

test("ANALYTICS_ALLOWLIST: an exception whose file lost its presentation, or is gone, fails", (t) => {
  const root = makeTree(t, {
    [`${SOURCES}/Views/Onboarding/ChildProfileView.swift`]: '        // .sheet(isPresented: $showPicker)\n        Text(".sheet(")\n',
    [`${SOURCES}/Views/Setting/SettingPresentationModifiers.swift`]: null,
  });
  assert.deepEqual(scan(root).map(({ rule, file, line, what }) => `${rule} ${file}:${line} ${what}`), [
    `ANALYTICS_ALLOWLIST ${TOOL}:${lineOfTool('"Views/Onboarding/ChildProfileView.swift":')} Views/Onboarding/ChildProfileView.swift: no presentation left, so the exception is stale`,
    `ANALYTICS_ALLOWLIST ${TOOL}:${lineOfTool('"Views/Setting/SettingPresentationModifiers.swift":')} Views/Setting/SettingPresentationModifiers.swift: file is gone`,
  ]);
});

test("ANALYTICS_COLLECTION: collection must be off in one place, behind the emulator flag, and switched back on", (t) => {
  const app = `${SOURCES}/App/ParentodoApp.swift`;
  const ungated = makeTree(t, { [app]: "FirebaseAnalyticsRepository.disableCollection()\nFirebaseAnalyticsRepository.enableCollection()\n" });
  assert.deepEqual(scan(ungated).map(({ rule, what }) => `${rule} ${what.slice(0, 40)}`), ["ANALYTICS_COLLECTION disabling collection must sit behind Use"]);
  const twice = makeTree(t, { [app]: `${CLEAN[app]}\nFirebaseAnalyticsRepository.disableCollection()\n` });
  assert.deepEqual(scan(twice).map(({ what }) => what), ["collection must be switched off in exactly one place, found 2"]);
  const neverOn = makeTree(t, { [app]: "if UserRepository.useEmulators {\n    FirebaseAnalyticsRepository.disableCollection()\n}\n// FirebaseAnalyticsRepository.enableCollection()\n" });
  assert.deepEqual(scan(neverOn).map(({ rule, file, line }) => `${rule} ${file}:${line}`), [`ANALYTICS_COLLECTION ${app}:2`]);
});

test("ANALYTICS_RAW_VALUE: AnalyticsScreen(rawValue:) in code fails, in a comment or a string it does not", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Services/Tracker.swift`]: "// AnalyticsScreen(rawValue: name)\nlet screen = AnalyticsScreen(rawValue: name)\n" });
  assert.deepEqual(found(root), [`ANALYTICS_RAW_VALUE ${SOURCES}/Services/Tracker.swift:2`]);
});

test("GOOGLE_SILENT_RESTORE: restorePreviousSignIn anywhere in Sources fails", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Repositories/GoogleReauth.swift`]: "\n\nGIDSignIn.sharedInstance.restorePreviousSignIn { _, _ in }\n" });
  assert.deepEqual(found(root), [`GOOGLE_SILENT_RESTORE ${SOURCES}/Repositories/GoogleReauth.swift:3`]);
});

test("FIRESTORE_FACTORY: Firestore.firestore( outside FirestoreFactory.swift fails; one behind // does not", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Repositories/TodoRepository.swift`]: "// Firestore.firestore() is wrapped\nlet db = Firestore.firestore()\n" });
  assert.deepEqual(found(root), [`FIRESTORE_FACTORY ${SOURCES}/Repositories/TodoRepository.swift:2`]);
});

// Pre-review attack on 8f5fc252: six edits that weaken a rule left every test above green. The tests below pin what
// they changed: the exceptions, the presentation markers, the selector queries, the declare count and hidden files.
test("the exceptions are exactly those of the Swift suites at 8756773e", () => {
  assert.deepEqual([...RAW_SIGN_OUT_FILES].sort(), ["AuthRepository.swift", "DeviceDataEraser.swift", "ParentodoApp.swift"]);
  assert.deepEqual(Object.keys(UNTRACKED_PRESENTATIONS).sort(), [
    "Views/Onboarding/ChildProfileView.swift",
    "Views/Onboarding/TodoSetSelectionView.swift",
    "Views/Setting/SettingPresentationModifiers.swift",
  ]);
});

test("ANALYTICS_SCREEN: each presentation marker counts, and every presentation needs its own screen", (t) => {
  const presentations = [
    ".sheet(isPresented: $a) { A() }",
    ".fullScreenCover(isPresented: $a) { A() }",
    ".popover(isPresented: $a) { A() }",
    ".navigationDestination(for: Todo.self) { A(todo: $0) }",
    "NavigationLink { A() } label: { Text(title) }",
    "NavigationLink(destination: A()) { Text(title) }",
  ];
  for (const presentation of presentations) {
    const root = makeTree(t, { [`${SOURCES}/Views/Home/AView.swift`]: `${presentation}\n` });
    assert.deepEqual(scan(root).map(({ rule, what }) => `${rule} ${what.split(": ")[1]}`), ["ANALYTICS_SCREEN Views/Home/AView.swift presents 1, declares 0"], presentation);
  }
  const short = makeTree(t, { [`${SOURCES}/Views/Home/AView.swift`]: ".sheet(isPresented: $a) { A().analyticsScreen(.a) }\n.sheet(isPresented: $b) { B() }\n" });
  assert.deepEqual(scan(short).map(({ rule, what }) => `${rule} ${what.split(": ")[1]}`), ["ANALYTICS_SCREEN Views/Home/AView.swift presents 2, declares 1"]);
});

test("UI_TEST_VISIBLE_COPY: every element query of the Swift suite is scanned", (t) => {
  const queries = ["buttons", "cells", "collectionViews", "images", "otherElements", "pickers", "scrollViews", "secureTextFields",
    "segmentedControls", "staticTexts", "switches", "tables", "tabBars.buttons", "textFields", "textViews"];
  const root = makeTree(t, { [`${UI_TESTS}/LoginUITests.swift`]: queries.map((query) => `app.${query}["Continue"].tap()`).join("\n") });
  assert.deepEqual(found(root), queries.map((_, i) => `UI_TEST_VISIBLE_COPY ${UI_TESTS}/LoginUITests.swift:${i + 1}`));
});

test("hidden files: the sign-out, Google restore and Firestore rules scan them, as their Swift suites did", (t) => {
  const root = makeTree(t, {
    [`${SOURCES}/App/.RawSignOut.swift`]: "try? Auth.auth().signOut()\n",
    [`${SOURCES}/App/.SessionCaller.swift`]: "try await session.signOut(reason: .userRequested)\n",
    [`${SOURCES}/App/.GoogleRestore.swift`]: "GIDSignIn.sharedInstance.restorePreviousSignIn { _, _ in }\n",
    [`${SOURCES}/App/.Database.swift`]: "let db = Firestore.firestore()\n",
  });
  assert.deepEqual(found(root).sort(), [
    `FIRESTORE_FACTORY ${SOURCES}/App/.Database.swift:1`,
    `GOOGLE_SILENT_RESTORE ${SOURCES}/App/.GoogleRestore.swift:1`,
    `RAW_SIGN_OUT ${SOURCES}/App/.RawSignOut.swift:1`,
    `SESSION_SIGN_OUT_CALLERS ${SOURCES}/App/.SessionCaller.swift:1`,
  ]);
});

// Pre-review attack on 8f5fc252: with ParentodoUITests renamed, the UI test rule found no file and passed. The Swift
// suite threw (uiTestsRootNotFound) and went red.
test("a scanned folder that is missing is a finding of each rule that scans it", (t) => {
  const missing = (root) => scan(root).filter(({ what }) => what.includes("is not a folder")).map(({ rule, file, line }) => `${rule} ${file}:${line}`);
  assert.deepEqual(missing(makeTree(t, { [`${UI_TESTS}/HomeUITests.swift`]: null })), [`UI_TEST_VISIBLE_COPY ${UI_TESTS}:1`]);
  const views = Object.fromEntries(Object.keys(CLEAN).filter((file) => file.startsWith(`${SOURCES}/Views/`)).map((file) => [file, null]));
  assert.deepEqual(missing(makeTree(t, views)), [`ANALYTICS_SCREEN ${SOURCES}/Views:1`]);
  const sources = Object.fromEntries(Object.keys(CLEAN).filter((file) => file.startsWith(`${SOURCES}/`)).map((file) => [file, null]));
  assert.deepEqual(missing(makeTree(t, sources)).sort(), ["ANALYTICS_RAW_VALUE", "ANALYTICS_SCREEN", "FIRESTORE_FACTORY", "GOOGLE_SILENT_RESTORE", "PASTEBOARD", "RAW_SIGN_OUT", "SESSION_SIGN_OUT_CALLERS"]
    .map((rule) => `${rule} ${rule === "ANALYTICS_SCREEN" ? `${SOURCES}/Views` : SOURCES}:1`));
});

// Pre-review attack on 8f5fc252: the caller list keys on file names. The Swift suite kept the count of whichever file
// it enumerated last, so a split call site was red or green by enumeration order; a sum hides it the other way.
test("SESSION_SIGN_OUT_CALLERS: two callers that share a file name fail, whatever their counts", (t) => {
  const root = makeTree(t, {
    [`${SOURCES}/ViewModels/LoginViewModel.swift`]: "try? await session.signOut(reason: .sessionInvalid)\ntry? await session.signOut(reason: .sessionInvalid)\n",
    [`${SOURCES}/Views/Login/LoginViewModel.swift`]: "try? await session.signOut(reason: .userRequested)\n",
  });
  assert.deepEqual(scan(root).map(({ rule, file, line, what }) => `${rule} ${file}:${line} ${what}`), [
    `SESSION_SIGN_OUT_CALLERS ${SOURCES}/ViewModels/LoginViewModel.swift:1 2 Sources files named LoginViewModel.swift call Session.signOut(reason:) (${SOURCES}/ViewModels/LoginViewModel.swift, ${SOURCES}/Views/Login/LoginViewModel.swift), but the caller list in ${TOOL} keys on the file name`,
  ]);
});

test("a tree reached through a symlink still yields Sources-relative paths and honors the exceptions", (t) => {
  const real = makeTree(t, { [`${SOURCES}/Views/A.swift`]: ".sheet(isPresented: $x) { B() }\n" });
  const link = path.join(os.tmpdir(), `ios-scan-link-${process.pid}-${Date.now()}`);
  fs.symlinkSync(real, link);
  t.after(() => fs.rmSync(link, { force: true }));
  assert.deepEqual(scan(link).map(({ rule, what }) => `${rule} ${what.split(": ")[1]}`), ["ANALYTICS_SCREEN Views/A.swift presents 1, declares 0"]);
});

// Review r1 of b11d2f8a: check 15 skipped a symlinked .swift file, and the Swift suites read it through the link.
test("a symlinked .swift file under either scanned root is scanned through the link", (t) => {
  const root = makeTree(t, {
    [`${UI_TESTS}/Shared/Paste.swift`]: "let p = UIPasteboard.general\n",
    [`${UI_TESTS}/Shared/SignOut.swift`]: "\ntry? Auth.auth().signOut()\n",
    [`${UI_TESTS}/Shared/Clean.swift`]: "let x = 1\n",
    [`${SOURCES}/Shared/Copy.swift`]: 'app.buttons["Continue"].tap()\n',
    [`${SOURCES}/Views/Paste.swift`]: { link: "../../../ParentodoUITests/Shared/Paste.swift" },
    [`${SOURCES}/Views/SignOut.swift`]: { link: "../../../ParentodoUITests/Shared/SignOut.swift" },
    [`${SOURCES}/Views/Clean.swift`]: { link: "../../../ParentodoUITests/Shared/Clean.swift" },
    [`${UI_TESTS}/Copy.swift`]: { link: "../Parentodo/Sources/Shared/Copy.swift" },
    [`${UI_TESTS}/Clean.swift`]: { link: "../ParentodoUITests/Shared/Clean.swift" },
  });
  assert.deepEqual(found(root).sort(), [
    `PASTEBOARD ${SOURCES}/Views/Paste.swift:1`,
    `RAW_SIGN_OUT ${SOURCES}/Views/SignOut.swift:2`,
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/Copy.swift:1`,
  ]);
});

test("a symlink under a scanned root that is broken, leaves the repo or names a folder is a finding of each rule that scans it", (t) => {
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "ios-scan-outside-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  fs.writeFileSync(path.join(outside, "Out.swift"), "let x = 1\n");
  const root = makeTree(t, {
    "shared/Folder/A.swift": "let x = 1\n",
    [`${SOURCES}/App/Gone.swift`]: { link: "Missing.swift" },
    [`${UI_TESTS}/Out.swift`]: { link: path.join(outside, "Out.swift") },
    [`${UI_TESTS}/Folder`]: { link: "../../shared/Folder" },
  });
  const findings = scan(root).map(({ rule, file, what }) => `${rule} ${file} ${what.split(", which ")[1]}`);
  assert.deepEqual(findings.sort(), [
    ...["ANALYTICS_RAW_VALUE", "FIRESTORE_FACTORY", "GOOGLE_SILENT_RESTORE", "PASTEBOARD", "RAW_SIGN_OUT", "SESSION_SIGN_OUT_CALLERS"]
      .map((rule) => `${rule} ${SOURCES}/App/Gone.swift does not exist, so ${rule} cannot scan it`),
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/Folder is a folder, so UI_TEST_VISIBLE_COPY cannot scan it`,
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/Out.swift is outside the repo, so UI_TEST_VISIBLE_COPY cannot scan it`,
  ]);
});

// Review r2 of 09ace64d: Sources/Views/Z.swift -> docs/x.md passed check 15, and diff-risk.js put a later edit of
// docs/x.md in the docs tier, which runs no gate row.
test("a symlink under a scanned root whose file is outside the scanned folders is a finding of each rule that scans it", (t) => {
  const root = makeTree(t, {
    "docs/x.md": "struct Z {}\n",
    "scripts/y.swift": "let y = 1\n",
    [`${SOURCES}/Views/Z.swift`]: { link: "../../../../docs/x.md" },
    [`${UI_TESTS}/Y.swift`]: { link: "../../scripts/y.swift" },
  });
  const findings = scan(root).map(({ rule, file, what }) => `${rule} ${file} ${what.split(", which ")[1]}`);
  assert.deepEqual(findings.sort(), [
    ...["ANALYTICS_RAW_VALUE", "ANALYTICS_SCREEN", "FIRESTORE_FACTORY", "GOOGLE_SILENT_RESTORE", "PASTEBOARD", "RAW_SIGN_OUT", "SESSION_SIGN_OUT_CALLERS"]
      .map((rule) => `${rule} ${SOURCES}/Views/Z.swift is outside the scanned folders, so ${rule} cannot scan it`),
    `UI_TEST_VISIBLE_COPY ${UI_TESTS}/Y.swift is outside the scanned folders, so UI_TEST_VISIBLE_COPY cannot scan it`,
  ]);
});

// Pre-review attack 3 on 09787d63: a scanned folder that is itself a link (or sits under one) was walked through the
// link, so a file whose own path is docs/uit/X.swift was scanned as parentodo-ios/ParentodoUITests/X.swift.
test("a scanned folder reached through a symlink is a finding of each rule that scans it", (t) => {
  const uiLinked = makeTree(t, {
    [`${UI_TESTS}/HomeUITests.swift`]: null,
    "docs/uit/HomeUITests.swift": CLEAN[`${UI_TESTS}/HomeUITests.swift`],
    [UI_TESTS]: { link: "../docs/uit/" },
  });
  assert.deepEqual(scan(uiLinked).map(({ rule, file, what }) => `${rule} ${file} ${what.split(", so ")[0]}`),
    [`UI_TEST_VISIBLE_COPY ${UI_TESTS} ${UI_TESTS} is reached through a symlink`]);
  const moved = Object.fromEntries(Object.entries(CLEAN).filter(([file]) => file.startsWith("parentodo-ios/Parentodo/"))
    .flatMap(([file, text]) => [[file, null], [file.replace("parentodo-ios/Parentodo/", "app/Parentodo/"), text]]));
  const appLinked = makeTree(t, { ...moved, "parentodo-ios/Parentodo": { link: "../app/Parentodo" } });
  assert.deepEqual(scan(appLinked).map(({ rule, file, what }) => `${rule} ${file} ${what.split(", so ")[0]}`).sort(),
    ["ANALYTICS_RAW_VALUE", "ANALYTICS_SCREEN", "FIRESTORE_FACTORY", "GOOGLE_SILENT_RESTORE", "PASTEBOARD", "RAW_SIGN_OUT", "SESSION_SIGN_OUT_CALLERS"]
      .map((rule) => { const root = rule === "ANALYTICS_SCREEN" ? `${SOURCES}/Views` : SOURCES; return `${rule} ${root} ${root} is reached through a symlink`; }));
});

// Replay of attack 3 variant F on 05c74361: node's JS realpathSync drops "hop/.." as text before it follows the link
// docs/hop -> a/b, so it named a file other than the one the OS reads.
const HOP = { "docs/a/b/keep.txt": "", "docs/hop": { link: "a/b" } };

test("a scanned folder linked with .. after a linked folder is judged by the folder the OS reads", (t) => {
  const root = makeTree(t, {
    ...HOP,
    [`${UI_TESTS}/HomeUITests.swift`]: null,
    "docs/a/real/HomeUITests.swift": CLEAN[`${UI_TESTS}/HomeUITests.swift`],
    [UI_TESTS]: { link: "../docs/hop/../real" },
  });
  assert.deepEqual(scan(root).map(({ rule, file, what }) => `${rule} ${file} ${what.split(", so ")[0]}`),
    [`UI_TEST_VISIBLE_COPY ${UI_TESTS} ${UI_TESTS} is reached through a symlink`]);
});

test("a .swift link with .. after a linked folder is judged by the file the OS reads", (t) => {
  const root = makeTree(t, {
    ...HOP,
    "docs/parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift": "let x = 1\n",
    [`${SOURCES}/Views/Z.swift`]: { link: "../../../../docs/hop/../../parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift" },
  });
  assert.deepEqual(scan(root).map(({ rule, what }) => `${rule} ${what.split(", which ")[1]}`).sort(),
    ["ANALYTICS_RAW_VALUE", "ANALYTICS_SCREEN", "FIRESTORE_FACTORY", "GOOGLE_SILENT_RESTORE", "PASTEBOARD", "RAW_SIGN_OUT", "SESSION_SIGN_OUT_CALLERS"]
      .map((rule) => `${rule} is outside the scanned folders, so ${rule} cannot scan it`));
});

test("the hook and the gate's --all fail on a linked .swift file under either root", (t) => {
  const cases = [
    [`${SOURCES}/Views/Paste.swift`, "../../../ParentodoUITests/Shared/Paste.swift", "PASTEBOARD", "the forbidden API UIPasteboard is referenced"],
    [`${UI_TESTS}/Copy.swift`, "../Parentodo/Sources/Shared/Copy.swift", "UI_TEST_VISIBLE_COPY", "the UI test finds an app element by visible copy"],
  ];
  for (const [link, target, rule, what] of cases) {
    const root = makeTree(t, { [`${UI_TESTS}/Shared/Paste.swift`]: "let p = UIPasteboard.general\n", [`${SOURCES}/Shared/Copy.swift`]: 'app.buttons["Continue"].tap()\n' });
    for (const file of ["check-ios-source-scans.js", "lib/changed-paths.js"]) {
      fs.mkdirSync(path.join(root, "scripts/verify/lib"), { recursive: true });
      fs.copyFileSync(path.join(__dirname, file), path.join(root, "scripts/verify", file));
    }
    const git = (...args) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd: root, encoding: "utf8" });
    const run = (mode) => spawnSync("node", ["scripts/verify/check-ios-source-scans.js", mode], { cwd: root, encoding: "utf8" });
    git("init", "-q");
    git("add", "-A");
    git("commit", "-q", "-m", "base");
    assert.equal(run("--all").status, 0, "the base is clean");

    fs.symlinkSync(target, path.join(root, link));
    git("add", link);
    const staged = run("--staged");
    assert.equal(staged.status, 1, `staging only the link ${link} runs the scan and fails`);
    assert.ok(staged.stdout.includes(`IOS-SCAN:${rule}: ${what}`) && staged.stdout.includes(` at ${link}:1. Fix: `), staged.stdout);

    git("commit", "-q", "-m", "link");
    assert.equal(run("--all").status, 1, "--all, the mode verify-arch.sh gives check 15 in the merge gate, fails on the committed link");
  }
});

test("the hook check: --staged runs only for a change to a scanned folder or the check, --all always", (t) => {
  const root = makeTree(t, { [`${SOURCES}/Views/Invite/InviteView.swift`]: "let token = UIPasteboard.general.string\n" });
  for (const file of ["check-ios-source-scans.js", "lib/changed-paths.js"]) {
    fs.mkdirSync(path.join(root, "scripts/verify/lib"), { recursive: true });
    fs.copyFileSync(path.join(__dirname, file), path.join(root, "scripts/verify", file));
  }
  const git = (...args) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd: root, encoding: "utf8" });
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  const run = (mode) => spawnSync("node", ["scripts/verify/check-ios-source-scans.js", mode], { cwd: root, encoding: "utf8" });

  fs.mkdirSync(path.join(root, "docs"));
  fs.writeFileSync(path.join(root, "docs/note.md"), "x\n");
  git("add", "docs/note.md");
  assert.equal(run("--staged").status, 0, "a change outside the scanned folders runs nothing");

  fs.appendFileSync(path.join(root, `${UI_TESTS}/HomeUITests.swift`), "\n");
  git("add", "-A");
  const staged = run("--staged");
  assert.equal(staged.status, 1);
  assert.match(staged.stdout, /^IOS-SCAN:PASTEBOARD: .* at parentodo-ios\/Parentodo\/Sources\/Views\/Invite\/InviteView.swift:1\. Fix: .+\.$/m);

  git("commit", "-q", "-m", "ui test");
  assert.equal(run("--all").status, 1, "--all scans the whole tree");
  assert.equal(run("--bogus").status, 2);
});

// Review r3 of cb2c244b: each of these links passed every row of the design and full gates, and a later docs-tier
// change (a retarget of docs/hop, an edit of docs/research/z.md, a bump of docs/sub) then turned docs content into app
// or server code. Only check 14 refuses them, so the line verify-arch.sh runs in those gates must run it.
const ROUTED_LINE = /^"\$SCRIPT_DIR\/run-checks\.sh" --all --only (\S+) \|\| status=1$/m.exec(fs.readFileSync(path.join(__dirname, "verify-arch.sh"), "utf8"));
const R3_LINKS = {
  "F1, a Sources link through a docs link": {
    files: { [`${SOURCES}/Real/X.swift`]: "struct X {}\n", "docs/evil/Real/X.swift": "let p = UIPasteboard.general\n" },
    links: { "docs/hop": "../parentodo-ios/Parentodo/Sources", [`${SOURCES}/Views/A.swift`]: "../../../../docs/hop/Real/X.swift" },
  },
  "F2, a functions link that spells docs in another case": {
    files: { "docs/research/z.md": "struct Z {}\n" },
    links: { "functions/src/evil2.js": "../../Docs/research/z.md" },
  },
  "S, a functions link into a docs gitlink": { gitlink: "docs/sub", links: { "functions/src/s.js": "../../docs/sub/x.js" } },
};

test("the checks verify-arch.sh runs refuse each link of review r3, under --all, a clean --all and --commit HEAD", (t) => {
  assert.ok(ROUTED_LINE, "verify-arch.sh has no run-checks.sh --only line; update the pattern in this test");
  const routed = ROUTED_LINE[1];
  const real = ["14-symlinks", "15-ios-source-scans"];
  for (const [name, { files = {}, links, gitlink }] of Object.entries(R3_LINKS)) {
    const root = makeTree(t, { ...files, ...Object.fromEntries(Object.entries(links).map(([rel, link]) => [rel, { link }])) });
    for (const file of ["run-checks.sh", "check-stamps.js", "check-ios-source-scans.js", "lib/changed-paths.js", ...real.map((id) => `checks.d/${id}.sh`)]) {
      fs.mkdirSync(path.dirname(path.join(root, "scripts/verify", file)), { recursive: true });
      fs.copyFileSync(path.join(__dirname, file), path.join(root, "scripts/verify", file));
      fs.chmodSync(path.join(root, "scripts/verify", file), 0o755);
    }
    // Checks 10 and 11 need SwiftLint and a Swift build; verify-arch.test.js runs them.
    for (const id of routed.split(",").filter((id) => !real.includes(id))) {
      fs.writeFileSync(path.join(root, `scripts/verify/checks.d/${id}.sh`), "#!/bin/bash\n# run-checks: tree\nexit 0\n", { mode: 0o755 });
    }
    const env = (extra = {}) => {
      const sealed = sealedEnv({ GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", ...extra });
      for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete sealed[name];
      return sealed;
    };
    const git = (...args) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd: root, encoding: "utf8", env: env() });
    git("init", "-q");
    git("add", "-A");
    if (gitlink) git("update-index", "--add", "--cacheinfo", `160000,${"1".repeat(40)},${gitlink}`);
    git("commit", "-q", "-m", "r3 links");
    const run = (args, extra) => spawnSync("bash", [path.join(root, "scripts/verify/run-checks.sh"), ...args, "--only", routed], { cwd: root, encoding: "utf8", env: env(extra) });
    const untracked = path.join(root, "untracked.txt");
    const modes = {
      "--all on a clean checkout, which hands its tree checks to --commit HEAD": () => run(["--all"]),
      "--all on a checkout with an untracked file, which reads its index": () => {
        fs.writeFileSync(untracked, "x\n");
        try { return run(["--all"]); } finally { fs.rmSync(untracked); }
      },
      "--commit HEAD": () => run(["--commit", "HEAD"], { PARENTODO_GATE_NO_CACHE: "1" }),
    };
    for (const [mode, go] of Object.entries(modes)) {
      const result = go();
      const out = result.stdout + result.stderr;
      assert.equal(result.status, 1, `${name}: run-checks.sh ${mode} --only ${routed} must fail\n${out}`);
      for (const [rel, target] of Object.entries(links)) {
        assert.ok(out.includes(`SYMLINK: ${rel} is a symlink to ${target},`), `${name}: ${mode} names ${rel}\n${out}`);
      }
    }
  }
});
