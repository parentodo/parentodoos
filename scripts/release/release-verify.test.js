// release-verify.sh with every gate command stubbed: the device build of the app_build gate must pass the privacy check
// of the built product before the release gate is sealed, so tf-deploy never finds a gate for an app that fails it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const REPO = path.join(__dirname, "../..");
const BINARIES = path.join(REPO, "scripts", "verify", "fixtures", "privacy-binaries");

function executable(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content, { mode: 0o755 });
}

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
}

// binary: the fixture the device build leaves as Parentodo.app/Parentodo, or null for a build that leaves no app.
function runReleaseVerify(t, binary) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "release-verify-"));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const repo = path.join(tmp, "repo");
  const bin = path.join(tmp, "bin");
  const calls = path.join(tmp, "calls.log");
  for (const rel of ["scripts/release/release-verify.sh", "scripts/build/build-paths.sh", "scripts/verify/privacy-code-scan.js", "scripts/verify/privacy-files.js"]) {
    executable(path.join(repo, rel), fs.readFileSync(path.join(REPO, rel)));
  }
  executable(path.join(repo, "scripts/local-build.sh"), "#!/bin/sh\n");
  executable(path.join(repo, "scripts/verify/run-functions-emulator-suite.sh"), "#!/bin/sh\n");
  executable(path.join(repo, "parentodo-ios/ArchitectureRules/.build/release/architecture-check"), "#!/bin/sh\n");
  executable(path.join(repo, "parentodo-ios/fastlane/family_create_release_checkpoint.rb"),
    "module FamilyCreateReleaseCheckpoint\n  def self.prepare_gate!(**)\n    File.write(ENV.fetch('CALL_LOG'), \"sealed\\n\", mode: 'a')\n  end\nend\n");
  fs.writeFileSync(path.join(repo, ".gitignore"), "*\n");
  git(repo, "init", "-q");
  git(repo, "checkout", "-qb", "dev/build");
  git(repo, "-c", "user.email=t@example.com", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "initial");
  executable(path.join(bin, "ruby"), '#!/bin/sh\nprintf "gate %s\\n" "$3" >> "$CALL_LOG"\nshift 4\nexec "$@"\n');
  for (const name of ["xcodegen", "swiftlint"]) executable(path.join(bin, name), "#!/bin/sh\n");
  executable(path.join(bin, "xcodebuild"), `#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = -derivedDataPath ] && dd="$2"; shift; done
[ -z "$BUILT_BINARY" ] && exit 0
app="$dd/Build/Products/Debug-iphoneos/Parentodo.app"
mkdir -p "$app"
printf '<?xml version="1.0" encoding="UTF-8"?>\\n<plist version="1.0"><dict/></plist>\\n' > "$app/Info.plist"
cp "$BUILT_BINARY" "$app/Parentodo"
`);
  const result = spawnSync("bash", [path.join(repo, "scripts/release/release-verify.sh")], {
    cwd: repo,
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: bin + ":" + process.env.PATH,
      CALL_LOG: calls,
      PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000000",
      PARENTODO_BUILD_VOLUME_ROOT: tmp,
      RELEASE_EVIDENCE_DIR: path.join(tmp, "evidence"),
      LATEST_EVIDENCE_FILE: path.join(tmp, "latest"),
      MERGE_GATE: "",
      BUILT_BINARY: binary ? path.join(BINARIES, binary) : "",
    },
  });
  return { result, out: result.stdout + result.stderr, calls: fs.existsSync(calls) ? fs.readFileSync(calls, "utf8") : "" };
}

test("release-verify seals the gate only after the device build passes the privacy check", (t) => {
  const { result, out, calls } = runReleaseVerify(t, "clean");
  assert.equal(result.status, 0, out);
  assert.match(out, /privacy-code-scan: 1 Mach-O file in the built app link and load no CoreLocation/);
  assert.match(calls, /gate app_build\nsealed\n$/);
});

test("a device build that links CoreLocation, or that left no app, fails release-verify before the gate is sealed", (t) => {
  for (const [binary, evidence] of [["loc-link.dylib", /otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/], [null, /FAIL: no app binary at \S+Debug-iphoneos\/Parentodo\.app\/Parentodo/]]) {
    const { result, out, calls } = runReleaseVerify(t, binary);
    assert.notEqual(result.status, 0, out);
    assert.match(out, evidence);
    assert.doesNotMatch(calls, /sealed/, String(binary));
  }
});
