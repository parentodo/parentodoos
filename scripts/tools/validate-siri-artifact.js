const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { execFileSync } = require("node:child_process");

function digestApp(root) {
  const digest = createHash("sha256");
  function visit(directory) {
    for (const name of fs.readdirSync(directory).sort()) {
      const file = path.join(directory, name);
      const stat = fs.lstatSync(file);
      if (stat.isDirectory()) {
        visit(file);
      } else {
        const kind = stat.isSymbolicLink() ? "link" : "file";
        const bytes = kind === "link" ? Buffer.from(fs.readlinkSync(file)) : fs.readFileSync(file);
        digest.update(`${path.relative(root, file)}\0${kind}\0${bytes.length}\0`).update(bytes);
      }
    }
  }
  visit(root);
  return digest.digest("hex");
}

// Skills.skillsc is compiled only by Xcode 27. Intel build Macs run Xcode 26 and cannot produce it;
// release builds run on Xcode 27, where every check below applies.
const FIRST_SIRI_SKILLS_XCODE = 2700;

function validate() {
  assert.equal(process.argv.length, 3, "Usage: node validate-siri-artifact.js <Parentodo.app>");
  const appPath = fs.realpathSync(process.argv[2]);
  const sha256 = digestApp(appPath);
  const info = JSON.parse(execFileSync("plutil", ["-convert", "json", "-o", "-", path.join(appPath, "Info.plist")], { encoding: "utf8" }));
  assert.equal(info.CFBundleIdentifier, "com.2pac.parentodo.dev", "Unexpected local-build bundle identifier");
  if (Number(info.DTXcode) < FIRST_SIRI_SKILLS_XCODE) {
    console.error(`Siri artifact check skipped: built with Xcode ${info.DTXcode}; Siri skills need Xcode 27`);
    return { appPath, sha256, bundleIdentifier: info.CFBundleIdentifier, xcode: info.DTXcode, xcodeBuild: info.DTXcodeBuild, skipped: "Siri skills need Xcode 27" };
  }
  const metadataPath = path.join(appPath, "Metadata.appintents");
  for (const relative of [
    "Metadata.appintents/extract.actionsdata",
    "Metadata.appintents/version.json",
    "Metadata.appintents/Skills.skillsc",
    ...["en", "ko", "ja"].map((locale) => `${locale}.lproj/nlu.appintents/nlu.lzfse`),
  ]) {
    assert.ok(fs.statSync(path.join(appPath, relative)).size > 0, `Missing or empty ${relative}`);
  }
  assert.equal(fs.existsSync(path.join(appPath, "Skills.skillsbundle")), false, "Raw skill bundle was copied instead of compiled");
  const version = JSON.parse(fs.readFileSync(path.join(metadataPath, "version.json"), "utf8"));
  assert.equal(version.toolsVersion, info.DTXcodeBuild, "Metadata and app were built by different Xcode versions");
  const metadata = JSON.parse(fs.readFileSync(path.join(metadataPath, "extract.actionsdata"), "utf8"));
  const requiredActions = ["CaptureFuzzyTodoIntent", "OpenParentodoIntent", "CaptureFuzzyTodoToolIntent", "CaptureExactTodoToolIntent"];
  for (const identifier of requiredActions) {
    assert.equal(metadata.actions?.[identifier]?.identifier, identifier, `Missing action ${identifier}`);
  }
  assert.ok(metadata.autoShortcutProviderMangledName?.trim(), "Missing App Shortcuts provider");
  const requiredShortcuts = ["CaptureFuzzyTodoIntent", "OpenParentodoIntent"];
  for (const identifier of requiredShortcuts) {
    const shortcut = metadata.autoShortcuts?.find((entry) => entry.actionIdentifier === identifier);
    assert.ok(shortcut?.phraseTemplates?.some((phrase) => phrase.key?.trim()), `Missing shortcut phrases for ${identifier}`);
  }
  const captureShortcut = metadata.autoShortcuts?.find((entry) => entry.actionIdentifier === "CaptureFuzzyTodoIntent");
  assert.ok(
    captureShortcut?.phraseTemplates?.some((phrase) => phrase.key === "${applicationName}에 투두 추가하고 싶어"),
    "Missing the Korean add-a-Todo app phrase"
  );
  execFileSync("codesign", ["--verify", "--deep", "--strict", appPath], { encoding: "utf8" });
  const analysis = JSON.parse(execFileSync("xcrun", ["sirimetadataanalyzer", appPath, "--format", "json"], { encoding: "utf8" }));
  const requiredTools = ["CaptureFuzzyTodoToolIntent", "CaptureExactTodoToolIntent"];
  for (const identifier of requiredTools) {
    assert.ok(analysis.toolbox?.tools?.some((tool) => tool.identifier === identifier), `Missing Siri tool ${identifier}`);
  }
  const requiredSkills = ["fuzzy-period-capture", "add-todo-exact-day"];
  for (const identifier of requiredSkills) {
    assert.ok(
      analysis.toolbox?.skills?.some((skill) => skill.identifier === identifier),
      `Missing skill ${identifier}`
    );
  }
  assert.equal(digestApp(appPath), sha256, "App changed during validation");
  return {
    appPath, sha256,
    executableModifiedAt: fs.statSync(path.join(appPath, info.CFBundleExecutable)).mtime.toISOString(),
    bundleIdentifier: info.CFBundleIdentifier,
    xcodeBuild: info.DTXcodeBuild,
    actions: requiredActions, shortcuts: requiredShortcuts, tools: requiredTools,
    skills: requiredSkills, findings: analysis.summary.findingCounts,
  };
}

try {
  console.log(JSON.stringify(validate(), null, 2));
} catch (error) {
  console.error(`Siri artifact rejected: ${error.message}`);
  process.exitCode = 1;
}
