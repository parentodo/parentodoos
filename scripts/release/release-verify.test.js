const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");

const REPO = path.join(__dirname, "../..");
const BINARIES = path.join(REPO, "scripts", "verify", "fixtures", "privacy-binaries");

// A dev/build checkout with release-verify.sh and stubs that log what each gate runs. The xcodebuild stub leaves an app
// whose executable is the chosen fixture binary (or no app at all), so the post-app_build privacy check has a product to
// read. The ruby stub runs the command after "--"; the sealing step (/usr/bin/ruby) finds no checkpoint and fails, after
// every gate has run.
function fixture(t, binary, { seed } = {}) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "release-verify-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const repo = path.join(dir, "repo");
  const bin = path.join(dir, "bin");
  const log = path.join(dir, "calls.log");
  const put = (file, body, mode = 0o755) => {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, body, { mode });
  };
  const logger = (name) => "#!/bin/sh\necho \"" + name + " MERGE_GATE=${MERGE_GATE-unset} $*\" >> '" + log + "'\n";
  put(path.join(repo, "scripts/release/release-verify.sh"), fs.readFileSync(path.join(REPO, "scripts/release/release-verify.sh"), "utf8"));
  put(path.join(repo, "scripts/build/build-paths.sh"), fs.readFileSync(path.join(REPO, "scripts/build/build-paths.sh"), "utf8"));
  put(path.join(repo, "scripts/verify/privacy-code-scan.js"), fs.readFileSync(path.join(REPO, "scripts/verify/privacy-code-scan.js"), "utf8"));
  put(path.join(repo, "scripts/verify/privacy-files.js"), fs.readFileSync(path.join(REPO, "scripts/verify/privacy-files.js"), "utf8"));
  put(path.join(repo, "scripts/local-build.sh"), logger("local-build.sh"));
  put(path.join(repo, "scripts/verify/checks.d/11-architecture.sh"), logger("11-architecture.sh"));
  put(path.join(repo, "scripts/verify/run-functions-emulator-suite.sh"), logger("run-functions-emulator-suite.sh"));
  put(path.join(repo, "parentodo-ios/project.yml"), "name: Parentodo\n", 0o644);
  put(path.join(bin, "ruby"), '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n');
  put(path.join(bin, "xcodegen"), "#!/bin/sh\nexit 0\n");
  put(path.join(bin, "swiftlint"), logger("swiftlint"));
  put(path.join(bin, "xcodebuild"), [
    "#!/bin/sh",
    'while [ $# -gt 0 ]; do [ "$1" = -derivedDataPath ] && dd="$2"; shift; done',
    'echo "xcodebuild stamps=$(find -H "$dd" -name \'gate-*.stamp\' 2>/dev/null | wc -l | tr -d \' \')" >> \'' + log + '\'',
    '[ -z "$BUILT_BINARY" ] && exit 0',
    'app="$dd/Build/Products/Debug-iphoneos/Parentodo.app"',
    'mkdir -p "$app"',
    "printf '<?xml version=\"1.0\" encoding=\"UTF-8\"?>\\n<plist version=\"1.0\"><dict/></plist>\\n' > \"$app/Info.plist\"",
    'cp "$BUILT_BINARY" "$app/Parentodo"',
  ].join("\n") + "\n");
  put(path.join(bin, "swift"), logger("swift") + "exit 1\n");
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: repo, encoding: "utf8" }).status, 0, "git " + args.join(" "));
  git("init", "-q", "-b", "dev/build");
  git("-c", "user.email=t@example.com", "-c", "user.name=T", "add", ".");
  git("-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "base");
  if (seed) seed(path.join(dir, "volume", "DerivedData", "release-gate-dd-" + spawnSync("git", ["rev-parse", "HEAD"], { cwd: repo, encoding: "utf8" }).stdout.trim()));
  const result = spawnSync("bash", [path.join(repo, "scripts/release/release-verify.sh")], {
    cwd: repo,
    encoding: "utf8",
    env: sealedEnv({
      PATH: bin + path.delimiter + process.env.PATH,
      PARENTODO_SIMULATOR_ID: "SIM",
      PARENTODO_BUILD_VOLUME_ROOT: path.join(dir, "volume"),
      RELEASE_EVIDENCE_DIR: path.join(dir, "evidence"),
      BUILT_BINARY: binary ? path.join(BINARIES, binary) : "",
    }),
  });
  return { result, out: result.stdout + result.stderr, calls: fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n") : [] };
}

// Pre-review attack of gate-no-stamp F5: the release gate ran local-build.sh without --gate, so it read every stamp and
// pass a lane build reads, and ran a cached architecture checker. A pass is a file its own user can write.
test("the release gate runs local-build.sh --gate and the architecture check under MERGE_GATE=true", (t) => {
  const { result, out, calls } = fixture(t, "clean");
  assert.ok(calls.includes("11-architecture.sh MERGE_GATE=true --all"), out + calls.join("\n"));
  assert.ok(calls.includes("local-build.sh MERGE_GATE=unset --gate"), out + calls.join("\n"));
  assert.ok(!calls.some((line) => line.startsWith("swift ")), "the release gate built or ran a checker outside check 11: " + calls.join("\n"));
  assert.match(result.stdout, /gate=app_build ok/);
});

test("the release gate passes the device build's privacy check before it seals", (t) => {
  const { out } = fixture(t, "clean");
  assert.match(out, /privacy-code-scan: 1 Mach-O file in the built app link and load no CoreLocation/);
});

test("a device build that links CoreLocation, or that left no app, fails release-verify on the privacy check", (t) => {
  for (const [binary, evidence] of [
    ["loc-link.dylib", /otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/],
    [null, /FAIL: no app binary at \S+Debug-iphoneos\/Parentodo\.app\/Parentodo/],
  ]) {
    const { out } = fixture(t, binary);
    assert.match(out, evidence, String(binary));
    assert.match(out, /the device build failed the privacy check/, String(binary));
  }
});

// Review r1 of gate-no-stamp, N1: SwiftLint's own cache is keyed on path and mtime, and strict_lint lints the real
// checkout, so a file whose old mtime was put back passed from the cache.
test("the release gate's strict_lint runs SwiftLint with --no-cache", (t) => {
  const { result, calls } = fixture(t);
  const lint = calls.filter((line) => line.startsWith("swiftlint "));
  assert.equal(lint.length, 1, result.stdout + result.stderr + calls.join("\n"));
  assert.match(lint[0], /(^| )--no-cache( |$)/);
});

// Pre-review attack r3 of gate-no-stamp, G7: the app_build row runs xcodebuild into its own DerivedData, outside
// local-build.sh, so a second run for the same sha built over the first run's gate-stamp.sh stamps.
test("the release gate removes the gate-stamp.sh stamps of its own DerivedData before app_build", (t) => {
  const { result, calls } = fixture(t, null, {
    seed: (dd) => {
      const stamp = path.join(dd, "Build", "Intermediates.noindex", "Parentodo.build", "gate-swiftlint.stamp");
      fs.mkdirSync(path.dirname(stamp), { recursive: true });
      fs.writeFileSync(stamp, "digest\n");
    },
  });
  assert.ok(calls.includes("xcodebuild stamps=0"), result.stdout + result.stderr + calls.join("\n"));
});
