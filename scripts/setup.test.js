// Tests for scripts/setup.sh (make setup) and the --warm mode of the checks it calls.
// Past mistake these guard against: guard/hooks 92778398 had no setup command. The first commit on a machine waited about
// 5 minutes for the architecture checker and the first push about a minute for npm ci, and each missing tool printed a
// fix line that did not say "make setup". The last test fails on that commit's checks.d.
"use strict";

const nodeTest = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const { parallelCases } = require("./build/lib/parallel-cases");

// Each case runs the real setup.sh, about 0.4 s on an idle Intel Mac, and the cases ran one after another: 26 s for
// the file on opti, and over the 120 s per-file limit of the preflight script-test rerun on a loaded imac, where it
// was reported as a hang (output is discarded there) and a lane had to use --skip-preflight. Every case has its own
// clone, tools folder and HOME, so they run 4 at a time.
const { test, run: runCases } = parallelCases(nodeTest, "setup.sh", 4);

// No child here should take more than a few seconds; one that does is stuck (a prompt, a probe of this Mac's own
// tools). It is killed and the case fails with the command named, instead of holding the file until the outer limit.
const CHILD_LIMIT_MS = 300000;
// A caller inside a git hook exports GIT_DIR, GIT_INDEX_FILE and the like; the throwaway repos must not inherit them.
const ownEnv = () => Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_")));
const stuck = (cmd, args, limitMs) => new Error(`${cmd} ${args.join(" ")} did not finish within ${limitMs / 1000}s and was killed. Fix: run it by hand in a fresh clone (make setup) and see what it waits for`);

const repo = path.resolve(__dirname, "..");
const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";

function tmp(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "setup-test-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}
function put(file, body, mode = 0o755) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, body, { mode });
}
// System folders without ruby, so a test decides whether ruby exists (macOS ships /usr/bin/ruby).
let noRubyDir;
function noRuby() {
  if (noRubyDir) return noRubyDir;
  noRubyDir = fs.mkdtempSync(path.join(os.tmpdir(), "setup-sysbin-"));
  process.on("exit", () => fs.rmSync(noRubyDir, { recursive: true, force: true }));
  for (const dir of SYSTEM_PATH.split(":")) {
    for (const name of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
      if (name === "ruby" || fs.existsSync(path.join(noRubyDir, name))) continue;
      try { fs.symlinkSync(path.join(dir, name), path.join(noRubyDir, name)); } catch {}
    }
  }
  return noRubyDir;
}
// macOS checks every newly written executable the first time it runs, and remembers the answer for that file: the first
// run waits about 40 ms on an M4 and 0.3 to 4 s on the Intel imac (more when the Mac is busy), while a later run of the
// same file, or of a symlink to it, takes under 10 ms, in any process. Running a file with "sh file" is not checked.
// Each test used to write and run its own copy of every stub and hook script, about 500 checked runs, so the file took
// 164 s on the imac and failed the preflight's 120 s per-file limit. Each distinct body is now one file, named by its
// sha256, in a folder kept across runs, and every test gets symlinks to it: a Mac waits once per body, not once per test.
// A stub that varies by test (the node and java versions) reads a file next to its link, so it stays one body.
// Execute nothing a test wrote with put(); link it with libLink().
let stubLib;
function libFile(body) {
  if (!stubLib) {
    stubLib = path.join(os.tmpdir(), `setup-test-stub-bodies-${process.getuid()}`);
    fs.mkdirSync(stubLib, { recursive: true, mode: 0o700 });
    const st = fs.lstatSync(stubLib);
    // Another user's folder could hold other bodies under these names: use a folder of this run's own instead.
    if (!st.isDirectory() || st.uid !== process.getuid() || (st.mode & 0o022) !== 0) {
      stubLib = fs.mkdtempSync(path.join(os.tmpdir(), "setup-stubs-"));
      const own = stubLib;
      process.on("exit", () => fs.rmSync(own, { recursive: true, force: true }));
    }
    stubLib = fs.realpathSync(stubLib);
  }
  const file = path.join(stubLib, require("node:crypto").createHash("sha256").update(body).digest("hex"));
  let same = false;
  try { same = fs.readFileSync(file, "utf8") === body && (fs.statSync(file).mode & 0o777) === 0o755; } catch {}
  if (!same) {
    // Write then rename, so a parallel run never executes a half-written file.
    const part = `${file}.${process.pid}.part`;
    fs.writeFileSync(part, body, { mode: 0o755 });
    fs.chmodSync(part, 0o755);
    fs.renameSync(part, file);
  }
  return file;
}
// An executable at file whose body is body, shared with every other test that runs the same body.
function libLink(file, body) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.symlinkSync(libFile(body), file);
}
function sh(cmd, args, { limitMs = CHILD_LIMIT_MS, ...opts } = {}) {
  const r = spawnSync(cmd, args, { encoding: "utf8", env: ownEnv(), stdio: ["ignore", "pipe", "pipe"], timeout: limitMs, killSignal: "SIGKILL", ...opts });
  if (r.error?.code === "ETIMEDOUT") throw stuck(cmd, args, limitMs);
  return r;
}
// sh without blocking the event loop, so the other cases run meanwhile. The child gets its own process group, and
// the whole group is killed at the limit.
function shAsync(cmd, args, { limitMs = CHILD_LIMIT_MS, ...opts } = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(cmd, args, { stdio: ["ignore", "pipe", "pipe"], detached: true, ...opts });
    let stdout = "";
    let stderr = "";
    child.stdout.setEncoding("utf8").on("data", (chunk) => { stdout += chunk; });
    child.stderr.setEncoding("utf8").on("data", (chunk) => { stderr += chunk; });
    const timer = setTimeout(() => {
      try { process.kill(-child.pid, "SIGKILL"); } catch {}
      reject(stuck(cmd, args, limitMs));
    }, limitMs);
    child.on("error", (error) => { clearTimeout(timer); reject(error); });
    child.on("close", (status, signal) => { clearTimeout(timer); resolve({ status, signal, stdout, stderr }); });
  });
}

const EXPORT = ".agents/skills/formal-date-scheduler/export-traces.sh";
const STUB_JAR_SHA = require("node:crypto").createHash("sha256").update("stub\n").digest("hex");
const V174_URL = "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar";

// A clone with the real setup and hook scripts, and stub checks that log every call.
function makeClone(t, nodePin = "22") {
  const root = tmp(t);
  sh("git", ["init", "-q"], { cwd: root });
  // setup.sh is run with bash, not executed, so a plain copy is fine; the hook scripts are executed and so are links.
  put(path.join(root, "scripts/setup.sh"), fs.readFileSync(path.join(repo, "scripts/setup.sh"), "utf8"));
  for (const f of ["scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh"]) {
    libLink(path.join(root, f), fs.readFileSync(path.join(repo, f), "utf8"));
  }
  for (const hook of ["pre-commit", "commit-msg", "pre-merge-commit", "pre-push", "post-merge"]) {
    put(path.join(root, "scripts/build/git-hooks", hook), "#!/bin/sh\nexit 0\n");
  }
  put(path.join(root, "functions/package.json"), `{ "engines": { "node": "${nodePin}" } }\n`, 0o644);
  // The pin is the sha256 of the stub jar that makeTools writes, so a stub jar counts as the pinned one.
  put(path.join(root, EXPORT), `PINNED_JAR_SHA256=${STUB_JAR_SHA} # stub\n`, 0o644);
  const log = path.join(root, "warm.log");
  // setup.sh runs each check with PARENTODO_CHECK_ROOT set to the clone, so one shared stub logs to this clone's log.
  for (const check of ["11-architecture.sh", "50-functions-tests.sh"]) {
    libLink(path.join(root, "scripts/verify/checks.d", check), '#!/bin/sh\necho "$(basename "$0") $1" >> "$PARENTODO_CHECK_ROOT/warm.log"\n');
  }
  return { root, log };
}

// A PATH folder with stub tools; a name in "without" is left out. The java stub prints its version the way java -version
// does, on stderr; the tla2tools.jar stub is not on PATH: setup() points TLA2TOOLS at it, so no test reads the machine's
// own jar or JDK.
function makeTools(t, { without = [], node = "v22.3.0", xcode = true, ruby = false, xcodeDir = null, java = "17.0.17" } = {}) {
  const dir = tmp(t);
  const stub = (name, body) => !without.includes(name) && libLink(path.join(dir, name), `#!/bin/sh\n${body}\n`);
  for (const name of ["swiftlint", "yq", "xcodegen"]) stub(name, "exit 0");
  put(path.join(dir, "node.version"), `${node}\n`, 0o644);
  stub("node", 'cat "$(dirname "$0")/node.version"');
  put(path.join(dir, "java.version"), `${java}\n`, 0o644);
  stub("java", 'printf \'openjdk version "%s" 2025-10-21\\n\' "$(cat "$(dirname "$0")/java.version")" >&2');
  put(path.join(dir, "jar", "tla2tools.jar"), "stub\n", 0o644);
  if (ruby) stub("ruby", "exit 0");
  stub("brew", 'echo "$@" >> "$BREW_LOG"; for p in "$@"; do [ "$p" = install ] || ln -s "$STUB_OK" "$STUB_DIR/$p"; done');
  // With no xcodeDir the selected Xcode is this tools folder: the folder of the link, not of the shared file.
  libLink(path.join(dir, "xcode-select"), xcode ? `#!/bin/sh\n${xcodeDir ? `echo ${xcodeDir}` : 'dirname "$0"'}\n` : "#!/bin/sh\nexit 2\n");
  libLink(path.join(dir, "xcrun"), xcode ? "#!/bin/sh\nexit 0\n" : "#!/bin/sh\nexit 1\n");
  return dir;
}

// extraEnv entries set to undefined are removed, so a test can drop TLA2TOOLS and let setup look in HOME.
function setup(clone, tools, args = [], extraEnv = {}) {
  const env = { PATH: `${tools}:${noRuby()}`, HOME: clone.root, STUB_DIR: tools, STUB_OK: libFile("#!/bin/sh\nexit 0\n"), BREW_LOG: path.join(clone.root, "brew.log"), TLA2TOOLS: path.join(tools, "jar", "tla2tools.jar"), ...extraEnv };
  for (const k of Object.keys(env)) if (env[k] === undefined) delete env[k];
  return shAsync("bash", [path.join(clone.root, "scripts/setup.sh"), ...args], { cwd: clone.root, env });
}
const warmCalls = (clone) => (fs.existsSync(clone.log) ? fs.readFileSync(clone.log, "utf8").trim().split("\n") : []);
const hooksPath = (clone) => sh("git", ["config", "--get", "core.hooksPath"], { cwd: clone.root }).stdout.trim();

test("a missing tool is named with the exact install command and the make setup way", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t, { without: ["swiftlint"] }));
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: swiftlint is not installed.*Fix: brew install swiftlint, or run: make setup INSTALL=1/);
  assert.match(r.stdout, /setup NOT DONE, 1 thing\(s\) left/);
  assert.doesNotMatch(r.stdout, /setup OK/);
  assert.equal(hooksPath(clone), "scripts/build/git-hooks", "the hooks are armed even when a tool is missing");
  assert.deepEqual(warmCalls(clone).sort(), ["11-architecture.sh --warm", "50-functions-tests.sh --warm"]);
});

test("without Homebrew the line points at the Homebrew page and never runs brew", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t, { without: ["swiftlint", "brew"] }), ["--install"]);
  assert.equal(r.status, 1);
  assert.match(r.stdout, /Homebrew is not installed either\. Fix: install Homebrew from https:\/\/brew\.sh, then run: brew install swiftlint/);
});

test("a missing Xcode is named, and the architecture checker is not built", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t, { xcode: false }));
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: Xcode is not installed or not selected.*xcode-select -s/);
  assert.match(r.stdout, /skipped the architecture checker \(needs xcode\)/);
  assert.ok(!warmCalls(clone).some((c) => c.startsWith("11-")));
});

test("a node older than the pinned major is a leftover", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t, { node: "v18.0.0" }));
  assert.equal(r.status, 1);
  assert.match(r.stdout, /node 18 is older than node 22, which functions\/package\.json pins/);
});

test("with every tool present: hooks armed, each cache warmed, setup OK", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t));
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /setup OK\n$/);
  assert.equal(hooksPath(clone), "scripts/build/git-hooks");
  assert.deepEqual(warmCalls(clone), ["11-architecture.sh --warm", "50-functions-tests.sh --warm"], "swiftlint is not warmed: a hook snapshot never hits that cache");
});

test("a second run changes nothing and prints only setup OK", async (t) => {
  const clone = makeClone(t);
  const tools = makeTools(t);
  const first = await setup(clone, tools);
  assert.match(first.stdout, /armed the git hooks/);
  const second = await setup(clone, tools);
  assert.equal(second.status, 0);
  assert.equal(second.stdout, "setup OK\n");
  assert.equal(second.stderr, "");
  assert.equal(hooksPath(clone), "scripts/build/git-hooks");
});

test("--install runs brew for a missing brew tool; without it nothing is installed", async (t) => {
  const clone = makeClone(t);
  const tools = makeTools(t, { without: ["yq"] });
  await setup(clone, tools);
  assert.ok(!fs.existsSync(path.join(clone.root, "brew.log")), "no --install, no brew");
  const r = await setup(clone, tools, ["--install"]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.readFileSync(path.join(clone.root, "brew.log"), "utf8").trim(), "install yq");
});

test("no yq but ruby present: setup OK, because 12-project-yml.sh reads project.yml with ruby", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t, { without: ["yq"], ruby: true }), ["--install"]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /setup OK\n$/);
  assert.doesNotMatch(r.stdout, /yq/);
  assert.ok(!fs.existsSync(path.join(clone.root, "brew.log")), "nothing to install");
});

test("no yq and no ruby: yq is a leftover with the install command", async (t) => {
  const r = await setup(makeClone(t), makeTools(t, { without: ["yq"] }));
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: yq is not installed.*Fix: brew install yq/);
});

for (const [pin, ok] of [["22", true], ["22.x", true], ["^22", true], ["~22.1", true], [">=22", true], ["22.1.0", true], ["latest", false], [">=20 <23", false], ["", false]]) {
  test(`node pin "${pin}" is ${ok ? "read" : "refused with a fix"}; node 18 is older than a readable pin`, async (t) => {
    const r = await setup(makeClone(t, pin), makeTools(t, { node: "v18.0.0" }));
    assert.equal(r.status, 1);
    if (ok) assert.match(r.stdout, /node 18(\.\d+)* is older than node 22/);
    else assert.match(r.stdout, /LEFT: the node pin in functions\/package\.json .* is not a version setup can read\. Fix: write it as "22"/);
    const fine = await setup(makeClone(t, pin), makeTools(t));
    assert.equal(fine.status, ok ? 0 : 1, fine.stdout);
  });
}

for (const [pin, have, ok] of [["~22.1", "v22.0.9", false], ["~22.1", "v22.1.0", true], ["~22.1", "v22.5.0", true], ["22.1.0", "v22.0.9", false], ["22.4.2", "v22.4.1", false], ["22.x", "v22.0.0", true], ["22", "v23.0.0", true]]) {
  test(`node pin "${pin}" with node ${have} is ${ok ? "accepted" : "a leftover"}: the whole pin counts, not only the major`, async (t) => {
    const r = await setup(makeClone(t, pin), makeTools(t, { node: have }));
    assert.equal(r.status, ok ? 0 : 1, r.stdout);
    if (!ok) assert.match(r.stdout, /LEFT: node 22\.\d+(\.\d+)? is older than node 22\.\d+/);
  });
}

const NO_TOOLS = { JAVA: "/nonexistent/java", TLA2TOOLS: "/nonexistent/tla2tools.jar" };

test("without --full-gate, missing Java and tla2tools.jar are a note, not a leftover: a design-gate Mac needs neither", async (t) => {
  const r = await setup(makeClone(t), makeTools(t), [], NO_TOOLS);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /setup: the formal model tools are not ready \(Java 17 or later, tla2tools\.jar\)\. Only a Mac that runs the full merge gate needs them; on that Mac run: make setup FULL_GATE=1\n/);
  assert.match(r.stdout, /setup OK\n$/);
});

test("--full-gate with Java 17 on PATH and the jar at ~/.local/share/tla: setup OK, the same lookup as check.sh", async (t) => {
  const clone = makeClone(t);
  put(path.join(clone.root, ".local/share/tla/tla2tools.jar"), "stub\n", 0o644);
  const r = await setup(clone, makeTools(t), ["--full-gate"], { TLA2TOOLS: undefined });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.doesNotMatch(r.stdout, /LEFT|formal model/);
});

test("--full-gate with no working Java is a leftover whose fix sets JAVA, because brew's openjdk@17 is not on PATH", async (t) => {
  const r = await setup(makeClone(t), makeTools(t), ["--full-gate"], { JAVA: "/nonexistent/java" });
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: no working Java 17 or later \(tried \/nonexistent\/java\), which the full merge gate's formal model check needs\. Fix: brew install openjdk@17, then add export JAVA="\$\(brew --prefix openjdk@17\)\/bin\/java" to ~\/\.zprofile/);
  assert.match(r.stdout, /setup NOT DONE, 1 thing\(s\) left .* make setup FULL_GATE=1\n$/);
});

test("--full-gate without Homebrew: the Java fix starts at the Homebrew page", async (t) => {
  const r = await setup(makeClone(t), makeTools(t, { without: ["brew"] }), ["--full-gate"], { JAVA: "/nonexistent/java" });
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: no working Java 17 or later .*Fix: install Homebrew from https:\/\/brew\.sh, then brew install openjdk@17.*or install any JDK 17 or later and set JAVA/);
});

test("--full-gate honours JAVA the way check.sh does: a java off PATH counts when JAVA names it", async (t) => {
  const tools = makeTools(t, { without: ["java"] });
  const elsewhere = makeTools(t);
  const r = await setup(makeClone(t), tools, ["--full-gate"], { JAVA: path.join(elsewhere, "java") });
  assert.equal(r.status, 0, r.stdout);
});

for (const [version, ok] of [["1.8.0_292", false], ["11.0.2", false], ["17.0.17", true], ["21", true], ["25.0.1", true]]) {
  test(`--full-gate with java "${version}" is ${ok ? "accepted" : "a leftover: Java 17 or later is required"}`, async (t) => {
    const r = await setup(makeClone(t), makeTools(t, { java: version }), ["--full-gate"]);
    assert.equal(r.status, ok ? 0 : 1, r.stdout);
    if (!ok) assert.match(r.stdout, new RegExp(`LEFT: .*java is Java ${version.startsWith("1.") ? 8 : 11}, older than the Java 17`));
  });
}

test("--full-gate with no tla2tools.jar is a leftover naming where it looked and the v1.7.4 download with its sha256", async (t) => {
  const r = await setup(makeClone(t), makeTools(t), ["--full-gate"], { TLA2TOOLS: "/nonexistent/tla2tools.jar" });
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: tla2tools\.jar is not at \/nonexistent\/tla2tools\.jar.*Fix: the pinned tla2tools\.jar is TLC 2\.19 from GitHub release v1\.7\.4, not the latest release: mkdir -p ~\/\.local\/share\/tla && curl -fL -o ~\/\.local\/share\/tla\/tla2tools\.jar /);
  assert.ok(r.stdout.includes(`${V174_URL} && shasum -a 256 ~/.local/share/tla/tla2tools.jar (it must print ${STUB_JAR_SHA})`), r.stdout);
});

// Review r1 Blocker 2: setup only tested -f, so the Toolbox jar gave "setup OK" and then every covered push was refused.
test("--full-gate with a jar of other bytes in TLA2TOOLS is a leftover whose fix also clears TLA2TOOLS", async (t) => {
  const tools = makeTools(t);
  const other = path.join(tools, "jar", "other.jar");
  put(other, "other bytes\n", 0o644);
  const r = await setup(makeClone(t), tools, ["--full-gate"], { TLA2TOOLS: other });
  assert.equal(r.status, 1, r.stdout);
  assert.ok(r.stdout.includes(`LEFT: ${other} is not the pinned tla2tools.jar (sha256 `), r.stdout);
  assert.match(r.stdout, new RegExp(`pinned ${STUB_JAR_SHA}\\), the jar the full merge gate's formal checks refuse\\. Fix: the pinned tla2tools\\.jar is TLC 2\\.19 from GitHub release v1\\.7\\.4`));
  assert.ok(r.stdout.includes(`then unset TLA2TOOLS (it points at ${other}, which is found first)`), r.stdout);
});

test("--full-gate with another build at ~/.local/share/tla is a leftover; replacing it as the fix says gives setup OK", async (t) => {
  const clone = makeClone(t);
  const tools = makeTools(t);
  const jar = path.join(clone.root, ".local/share/tla/tla2tools.jar");
  put(jar, "other bytes\n", 0o644);
  const r = await setup(clone, tools, ["--full-gate"], { TLA2TOOLS: undefined });
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stdout, /LEFT: .*\.local\/share\/tla\/tla2tools\.jar is not the pinned tla2tools\.jar/);
  assert.doesNotMatch(r.stdout, /unset TLA2TOOLS/, "with TLA2TOOLS unset the ~/.local copy is the one found");
  put(jar, "stub\n", 0o644);
  const fixed = await setup(clone, tools, ["--full-gate"], { TLA2TOOLS: undefined });
  assert.equal(fixed.status, 0, fixed.stdout);
});

test("without --full-gate a jar of other bytes is a note that says so, not that the jar is missing", async (t) => {
  const tools = makeTools(t);
  put(path.join(tools, "jar", "other.jar"), "other bytes\n", 0o644);
  const r = await setup(makeClone(t), tools, [], { TLA2TOOLS: path.join(tools, "jar", "other.jar") });
  assert.equal(r.status, 0, r.stdout);
  assert.match(r.stdout, /setup: the formal model tools are not ready \(the pinned tla2tools\.jar: .*other\.jar is another build\)\./);
});

test("--full-gate with no pin to compare with is a leftover, never OK", async (t) => {
  const clone = makeClone(t);
  fs.rmSync(path.join(clone.root, EXPORT));
  const r = await setup(clone, makeTools(t), ["--full-gate"]);
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stdout, /LEFT: \.agents\/skills\/formal-date-scheduler\/export-traces\.sh has no PINNED_JAR_SHA256, so tla2tools\.jar cannot be checked\. Fix: git checkout dev\/build -- \.agents\/skills\/formal-date-scheduler\/export-traces\.sh/);
});

test("--full-gate --install runs brew install openjdk@17 for a missing Java, and the jar is never downloaded", async (t) => {
  const clone = makeClone(t);
  const r = await setup(clone, makeTools(t), ["--full-gate", "--install"], NO_TOOLS);
  assert.equal(r.status, 1, "the stub brew puts no java where the lookup finds it");
  assert.equal(fs.readFileSync(path.join(clone.root, "brew.log"), "utf8").trim(), "install openjdk@17");
  assert.match(r.stdout, /LEFT: no working Java.*export JAVA=/);
  assert.match(r.stdout, /LEFT: tla2tools\.jar is not at/);
});

test("make setup passes --full-gate only for FULL_GATE=1", async () => {
  for (const [value, full] of [["1", true], ["0", false], ["", false], ["yes", false]]) {
    const r = sh("make", ["-n", "setup", `FULL_GATE=${value}`], { cwd: repo });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout.includes("--full-gate"), full, `FULL_GATE=${value}: ${r.stdout}`);
  }
});

test("make setup installs only for INSTALL=1: INSTALL=0, empty or any other value does not", async () => {
  for (const [value, installs] of [["1", true], ["0", false], ["", false], ["yes", false], ["10", false]]) {
    const r = sh("make", ["-n", "setup", `INSTALL=${value}`], { cwd: repo });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout.includes("--install"), installs, `INSTALL=${value}: ${r.stdout}`);
  }
});

test("only the Command Line Tools selected is a leftover: the iOS app cannot be built", async (t) => {
  const r = await setup(makeClone(t), makeTools(t, { xcodeDir: "/Library/Developer/CommandLineTools" }));
  assert.equal(r.status, 1);
  assert.match(r.stdout, /LEFT: Xcode is not installed or not selected \(the Command Line Tools alone/);
});

test("--no-warm skips the caches; an unknown flag is refused", async (t) => {
  const clone = makeClone(t);
  const tools = makeTools(t);
  assert.equal((await setup(clone, tools, ["--no-warm"])).status, 0);
  assert.deepEqual(warmCalls(clone), []);
  const bad = await setup(clone, tools, ["--bogus"]);
  assert.equal(bad.status, 2);
  assert.match(bad.stderr, /usage: scripts\/setup\.sh/);
});

test("50-functions-tests.sh --warm fills the shared cache once, links nothing and runs no test", async (t) => {
  const root = tmp(t);
  const volume = tmp(t);
  const bin = tmp(t);
  sh("git", ["init", "-q"], { cwd: root });
  put(path.join(root, "scripts/verify/checks.d/50-functions-tests.sh"), fs.readFileSync(path.join(repo, "scripts/verify/checks.d/50-functions-tests.sh"), "utf8"));
  libLink(path.join(root, "scripts/build/build-paths.sh"), fs.readFileSync(path.join(repo, "scripts/build/build-paths.sh"), "utf8"));
  put(path.join(root, "scripts/build/lib/functions-deps.sh"), fs.readFileSync(path.join(repo, "scripts/build/lib/functions-deps.sh"), "utf8"), 0o644);
  put(path.join(root, "scripts/build/lib/proc-start.sh"), fs.readFileSync(path.join(repo, "scripts/build/lib/proc-start.sh"), "utf8"), 0o644);
  put(path.join(root, "functions/package.json"), "{}\n", 0o644);
  put(path.join(root, "functions/package-lock.json"), "{}\n", 0o644);
  const npmLog = path.join(root, "npm.log");
  libLink(path.join(bin, "npm"), `#!/bin/sh\necho run >> "$PARENTODO_CHECK_ROOT/npm.log"\nmkdir -p node_modules/firebase-admin && echo '{}' > node_modules/firebase-admin/package.json && echo '{}' > node_modules/.package-lock.json\n`);
  const env = { PATH: `${bin}:${path.dirname(process.execPath)}:${SYSTEM_PATH}`, PARENTODO_BUILD_VOLUME_ROOT: volume, PARENTODO_CHECK_ROOT: root };
  const run = () => shAsync("bash", [path.join(root, "scripts/verify/checks.d/50-functions-tests.sh"), "--warm"], { cwd: root, env });
  const first = await run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.match(first.stderr, /installing the functions dependencies once/);
  assert.ok(!fs.existsSync(path.join(root, "functions/node_modules")), "--warm links nothing into the tree");
  const second = await run();
  assert.equal(second.status, 0);
  assert.equal(second.stderr, "");
  assert.equal(fs.readFileSync(npmLog, "utf8").trim().split("\n").length, 1, "npm ci ran once");
});

test("11-architecture.sh --warm builds the cached checker, then stops before checking", async (t) => {
  const root = tmp(t);
  const volume = tmp(t);
  const bin = tmp(t);
  sh("git", ["init", "-q"], { cwd: root });
  put(path.join(root, "scripts/verify/checks.d/11-architecture.sh"), fs.readFileSync(path.join(repo, "scripts/verify/checks.d/11-architecture.sh"), "utf8"));
  libLink(path.join(root, "scripts/build/build-paths.sh"), fs.readFileSync(path.join(repo, "scripts/build/build-paths.sh"), "utf8"));
  put(path.join(root, "parentodo-ios/ArchitectureRules/Package.swift"), "// stub\n", 0o644);
  sh("git", ["add", "-A"], { cwd: root });
  const swiftLog = path.join(root, "swift.log");
  libLink(path.join(bin, "xcrun"), "#!/bin/sh\necho /sdk\n");
  libLink(path.join(bin, "swift"), `#!/bin/sh\n[ "$1" = build ] || exit 0\necho build >> "$PARENTODO_CHECK_ROOT/swift.log"\nwhile [ $# -gt 0 ]; do [ "$1" = --scratch-path ] && s="$2"; shift; done\nmkdir -p "$s/release"\nprintf '#!/bin/sh\\necho CHECKER-RAN\\nexit 1\\n' > "$s/release/architecture-check"\nchmod +x "$s/release/architecture-check"\n`);
  const env = { PATH: `${bin}:${SYSTEM_PATH}`, PARENTODO_BUILD_VOLUME_ROOT: volume, PARENTODO_CHECK_ROOT: root };
  const run = () => shAsync("bash", [path.join(root, "scripts/verify/checks.d/11-architecture.sh"), "--warm"], { cwd: root, env });
  const first = await run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.doesNotMatch(first.stdout + first.stderr, /CHECKER-RAN/);
  const second = await run();
  assert.equal(second.status, 0);
  assert.equal(fs.readFileSync(swiftLog, "utf8").trim().split("\n").length, 1, "the checker was built once");
});

test("every missing-tool Fix line in checks.d also says: make setup (fails on guard/hooks 92778398)", async () => {
  const dir = path.join(repo, "scripts/verify/checks.d");
  const lines = [];
  for (const name of fs.readdirSync(dir).filter((n) => n.endsWith(".sh"))) {
    fs.readFileSync(path.join(dir, name), "utf8").split("\n").forEach((line, i) => {
      if (/is not installed|NODE_MISSING|neither yq nor ruby/.test(line) && /brew install|install Xcode/.test(line)) lines.push({ name, n: i + 1, line });
    });
  }
  assert.ok(lines.length >= 5, "found the missing-tool lines: " + lines.length);
  for (const { name, n, line } of lines) assert.match(line, /make setup/i, `${name}:${n} names no make setup`);
});

test("a child that does not finish is killed at the limit and the case fails naming it, instead of hanging", async () => {
  const started = Date.now();
  // The child sleeps far longer than the wide bound, so the bound still proves the kill and load cannot fail it.
  await assert.rejects(shAsync("sleep", ["600"], { limitMs: 300 }), /^Error: sleep 600 did not finish within 0\.3s and was killed\. Fix: /);
  assert.throws(() => sh("sleep", ["600"], { limitMs: 300 }), /^Error: sleep 600 did not finish within 0\.3s and was killed/);
  assert.ok(Date.now() - started < 120000, "the guard waited for the child instead of killing it");
});

runCases();
