// xcode-project.sh: the checks local-build.sh runs before it waits for a build slot.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("./test-env");

const LIB = path.join(__dirname, "xcode-project.sh");

function prerequisites(t, pathDirs) {
  const ios = fs.mkdtempSync(path.join(os.tmpdir(), "xcode-project-"));
  t.after(() => fs.rmSync(ios, { recursive: true, force: true }));
  fs.mkdirSync(path.join(ios, "Parentodo", "Resources"), { recursive: true });
  fs.writeFileSync(path.join(ios, "Parentodo", "Resources", "GoogleService-Info.plist"), "{}\n");
  const script = 'IOS_DIR="$1"; REPO_DIR="$(dirname "$1")"; log() { printf "%s\\n" "$1"; }; source "$2"; xcode_build_prerequisites; echo ready';
  return spawnSync("/bin/bash", ["-c", script, "bash", ios, LIB], { encoding: "utf8", env: sealedEnv({ PATH: pathDirs.join(":") }) });
}

// A worktree on a Mac without xcodegen waited for a slot and then failed to generate (review of 4f47cdc9, finding 4).
test("xcode_build_prerequisites refuses a Mac without xcodegen and names the install", (t) => {
  assert.equal(fs.existsSync("/usr/bin/xcodegen") || fs.existsSync("/bin/xcodegen"), false, "this Mac has xcodegen in /usr/bin or /bin");
  const result = prerequisites(t, ["/usr/bin", "/bin"]);
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /ERROR: xcodegen is not installed, so the Xcode project cannot be generated\. Fix: brew install xcodegen/);
  assert.doesNotMatch(result.stdout, /ready/);
});

test("xcode_build_prerequisites passes with the plist and an xcodegen on PATH", (t) => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "xcode-project-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  fs.writeFileSync(path.join(bin, "xcodegen"), "#!/bin/sh\nexit 0\n", { mode: 0o755 });
  const result = prerequisites(t, [bin, "/usr/bin", "/bin"]);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /ready/);
});
