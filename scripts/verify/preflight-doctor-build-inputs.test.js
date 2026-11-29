const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { writeExecutable, makeFixture, runPreflight, readPayload, writeFunctionsFixture, writeInstalledFunctionsDeps } = require("./preflight-doctor.fixture");

// The rows that stop a build on a tree that cannot build: functions dependencies and the generated Xcode project.
test("preflight doctor refuses a functions package with no node_modules and names the fix", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }, { installed: false });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /functions\/node_modules missing or incomplete: no finished npm install with firebase-admin.*Run: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  const payload = readPayload(fixture);
  assert.ok(payload.refusals.some((entry) => entry.includes("functions/node_modules missing")));
});

// On the M4 an empty functions/node_modules passed this row, and the release rules suite then died with
// MODULE_NOT_FOUND firebase-admin.
test("preflight doctor refuses an empty functions/node_modules and links the main repo's install over it", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }, { installed: false });
  const modules = path.join(fixture.worktree, "functions", "node_modules");
  fs.mkdirSync(modules);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const empty = runPreflight(fixture, handoff);
  assert.equal(empty.status, 2, empty.stdout);
  assert.match(empty.stdout, /no finished npm install with firebase-admin.*Run: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);

  writeInstalledFunctionsDeps(path.join(fixture.root, "parentodoos", "functions", "node_modules"));
  runPreflight(fixture, handoff);
  const row = readPayload(fixture).checks.find((entry) => entry.id === "functions_dependencies");
  assert.deepEqual([row.passed, row.applied], [true, true], JSON.stringify(row));
  assert.ok(fs.lstatSync(modules).isSymbolicLink(), "the empty folder is replaced by the link");
});

// An interrupted npm ci can leave firebase-admin extracted with no hidden lockfile; the tests then die with
// MODULE_NOT_FOUND under a "fix each failing test" message.
test("preflight doctor refuses a functions/node_modules with firebase-admin but no .package-lock.json, and keeps it", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }, { installed: false });
  const modules = path.join(fixture.worktree, "functions", "node_modules");
  writeInstalledFunctionsDeps(modules);
  fs.unlinkSync(path.join(modules, ".package-lock.json"));
  writeInstalledFunctionsDeps(path.join(fixture.root, "parentodoos", "functions", "node_modules"));
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stdout);
  assert.match(result.stdout, /no finished npm install with firebase-admin.*Run: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.equal(fs.lstatSync(modules).isSymbolicLink(), false, "a folder with files is not replaced");
});

// The gate refuses an install made for another package-lock.json; preflight passed it, and local-build's functions
// phase then ran on the old deps (review of 2e8c8d06). Nor may the main checkout's old install be linked in.
test("preflight doctor refuses a functions/node_modules installed for another package-lock.json, and links only a current main install", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }, { installed: false });
  const versions = (v) => JSON.stringify({ lockfileVersion: 3, packages: { "": {}, "node_modules/firebase-admin": { version: v } } }) + "\n";
  fs.writeFileSync(path.join(fixture.worktree, "functions", "package-lock.json"), versions("2.0.0"));
  const modules = path.join(fixture.worktree, "functions", "node_modules");
  writeInstalledFunctionsDeps(modules);
  fs.writeFileSync(path.join(modules, ".package-lock.json"), versions("1.0.0"));
  const main = path.join(fixture.root, "parentodoos", "functions", "node_modules");
  writeInstalledFunctionsDeps(main);
  fs.writeFileSync(path.join(main, ".package-lock.json"), versions("1.0.0"));
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });
  const row = () => readPayload(fixture).checks.find((entry) => entry.id === "functions_dependencies");

  const stale = runPreflight(fixture, handoff);
  assert.equal(stale.status, 2, stale.stdout);
  assert.match(stale.stdout, /functions\/node_modules was installed for another package-lock\.json.*Run: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.equal(fs.lstatSync(modules).isSymbolicLink(), false, "a folder with files is not replaced");

  fs.rmSync(modules, { recursive: true });
  const oldMain = runPreflight(fixture, handoff);
  assert.equal(oldMain.status, 2, oldMain.stdout);
  assert.equal(fs.existsSync(modules), false, "the main checkout's install for another lock was linked");

  fs.writeFileSync(path.join(main, ".package-lock.json"), versions("2.0.0"));
  runPreflight(fixture, handoff);
  assert.deepEqual([row().passed, row().applied], [true, true], JSON.stringify(row()));
  assert.ok(fs.lstatSync(modules).isSymbolicLink(), "a current main install is linked");
});

test("preflight doctor refuses a Swift file that is not in the generated Xcode project", (t) => {
  const fixture = makeFixture(t);
  const ios = path.join(fixture.worktree, "parentodo-ios");
  fs.mkdirSync(path.join(ios, "Parentodo.xcodeproj"), { recursive: true });
  fs.mkdirSync(path.join(ios, "Parentodo", "Sources"), { recursive: true });
  fs.writeFileSync(path.join(ios, "Parentodo.xcodeproj", "project.pbxproj"), "/* Known.swift */\n");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Known.swift"), "");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Lost.swift"), "");
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff, { PREFLIGHT_XCODEGEN: "parentodo-no-such-xcodegen" });
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /Lost\.swift is not in the generated Xcode project, and xcodegen is not installed\. Run: brew install xcodegen && cd parentodo-ios && xcodegen generate/);
});

// On imac a reused worktree gained App/AppClock+Device.swift; the ignored project was not regenerated because the
// plist copy was fresh, and preflight stopped the gate.
function staleProject(t, listed, { xcodegenScript, prepare } = {}) {
  const fixture = makeFixture(t);
  const ios = path.join(fixture.worktree, "parentodo-ios");
  fs.mkdirSync(path.join(ios, "Parentodo.xcodeproj"), { recursive: true });
  fs.mkdirSync(path.join(ios, "Parentodo", "Sources"), { recursive: true });
  fs.writeFileSync(path.join(ios, "Parentodo.xcodeproj", "project.pbxproj"), "/* Known.swift */\n");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Known.swift"), "");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Lost.swift"), "");
  const xcodegen = path.join(fixture.binDir, "fake-xcodegen");
  writeExecutable(xcodegen, xcodegenScript ?? `#!/bin/bash\n[ "$1" = generate ] && printf '%s\\n' ${listed.map((name) => `'/* ${name} */'`).join(" ")} > Parentodo.xcodeproj/project.pbxproj\n`);
  if (prepare) prepare({ fixture, ios, xcodegen });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });
  const result = runPreflight(fixture, handoff, { PREFLIGHT_XCODEGEN: xcodegen });
  return { result, row: readPayload(fixture).checks.find((entry) => entry.id === "xcodegen_sources") };
}

test("preflight doctor regenerates a generated Xcode project that misses a Swift file", (t) => {
  const { result, row } = staleProject(t, ["Known.swift", "Lost.swift"]);
  assert.match(result.stdout, /fixing: xcodegen generate \(Parentodo\/Sources\/Lost\.swift is not in the generated Xcode project\)/);
  assert.deepEqual([row.passed, row.applied], [true, true], JSON.stringify(row));
  assert.doesNotMatch(result.stdout, /STOP.*Lost\.swift/);
});

test("preflight doctor refuses a Swift file that xcodegen generate still leaves out", (t) => {
  const { result, row } = staleProject(t, ["Known.swift"]);
  assert.equal(result.status, 2, result.stdout);
  assert.equal(row.passed, false);
  assert.match(result.stdout, /Lost\.swift is not in the Xcode project even after xcodegen generate\. Fix: add its folder to the target sources/);
});

test("preflight doctor names the fix when xcodegen generate fails", (t) => {
  const { result, row } = staleProject(t, [], { xcodegenScript: "#!/bin/bash\necho 'spec error' >&2\nexit 1\n" });
  assert.equal(result.status, 2, result.stdout);
  assert.equal(row.passed, false);
  assert.match(result.stdout, /xcodegen generate failed while adding Parentodo\/Sources\/Lost\.swift to the Xcode project\. Run: cd parentodo-ios && xcodegen generate, and fix the error it prints/);
});

// Round 1 refused here with "Run: xcodegen generate" whenever the Resources plist copy was missing, on the belief that
// such a project never bundles it. project.yml marks that copy optional (adda9a4b), so the row regenerates, and the
// missing source plist is refused by plist_present with its own text.
function plistMissing(t, { keepSource }) {
  return staleProject(t, ["Known.swift", "Lost.swift"], {
    prepare: ({ fixture, ios }) => {
      if (!keepSource) fs.unlinkSync(path.join(ios, "GoogleService-Info-dev.plist"));
      fs.unlinkSync(path.join(ios, "Parentodo", "Resources", "GoogleService-Info.plist"));
      // check_xcodegen_fresh runs xcodegen from PATH; this stub fails, so the plist copy stays missing.
      writeExecutable(path.join(fixture.binDir, "xcodegen"), "#!/bin/bash\nexit 1\n");
    },
  });
}

test("preflight doctor regenerates the Xcode project when the source plist is missing, and plist_present refuses", (t) => {
  const { result, row } = plistMissing(t, { keepSource: false });
  assert.deepEqual([row.passed, row.applied], [true, true], JSON.stringify(row));
  assert.match(result.stdout, /STOP missing GoogleService-Info-dev\.plist/);
  assert.doesNotMatch(result.stdout, /Lost\.swift is not in the generated Xcode project\. Run:/);
});

test("preflight doctor regenerates the Xcode project when only the Resources plist copy is missing", (t) => {
  const { result, row } = plistMissing(t, { keepSource: true });
  assert.deepEqual([row.passed, row.applied], [true, true], JSON.stringify(row));
  assert.doesNotMatch(result.stdout, /Lost\.swift is not in the generated Xcode project\. Run:/);
});
