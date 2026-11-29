// A mutation runner proves a model's checks can fail only by running mutants. A run that judges none (an id filter that
// selects nothing, an empty or unreadable mutations.txt) once printed the success line and exited 0, so every runner
// here must fail such a run before any model check starts.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("../../build/lib/test-env");

const ROOT = path.join(__dirname, "..", "..", "..");
const SKILLS = path.join(ROOT, ".agents", "skills");
const RUNNERS = fs
  .readdirSync(SKILLS)
  .filter((skill) => fs.existsSync(path.join(SKILLS, skill, "mutations.sh")))
  .sort();

const JAVA_STUB = '#!/bin/sh\nprintf "%s\\n" "$*" >> "$JAVA_LOG"\nexit 0\n';

function pinnedSha(root) {
  for (const rel of ["scripts/verify/lib/tla-toolchain.sh", ".agents/skills/formal-sync-scheduler/lib.sh"]) {
    const file = path.join(root, rel);
    const hit = fs.existsSync(file) && fs.readFileSync(file, "utf8").match(/^PINNED_JAR_SHA256=([0-9a-f]{64})$/m);
    if (hit) return hit[1];
  }
  throw new Error("no PINNED_JAR_SHA256 in the sandbox");
}

function sandbox(t, skill) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "mutation-runs-"));
  t.after(() => {
    fs.chmodSync(path.join(root, ".agents", "skills", skill, "mutations.txt"), 0o644);
    fs.rmSync(root, { recursive: true, force: true });
  });
  fs.cpSync(SKILLS, path.join(root, ".agents", "skills"), { recursive: true });
  fs.cpSync(path.join(ROOT, "scripts", "verify", "lib"), path.join(root, "scripts", "verify", "lib"), { recursive: true });
  const bin = path.join(root, "stub-bin");
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, "java"), JAVA_STUB, { mode: 0o755 });
  fs.writeFileSync(path.join(bin, "shasum"), "#!/bin/sh\necho \"" + pinnedSha(root) + "  $3\"\n", { mode: 0o755 });
  const jar = path.join(root, "tla2tools.jar");
  fs.writeFileSync(jar, "not a jar");
  const javaLog = path.join(root, "java.log");
  fs.writeFileSync(javaLog, "");
  const dir = path.join(root, ".agents", "skills", skill);
  const runner = path.join(dir, "mutations.sh");
  const usesOut = /--out/.test(fs.readFileSync(runner, "utf8").split("\n").find((line) => line.includes("mutations.sh [")) || "");
  const out = path.join(root, "out");
  const env = sealedEnv({ PATH: bin + ":" + process.env.PATH, JAVA: path.join(bin, "java"), JAVA_LOG: javaLog, TLA2TOOLS: jar, TMPDIR: root });
  const run = (ids) => {
    const args = usesOut ? ["--out", out, ...ids] : [out, ...ids];
    const r = spawnSync("bash", [runner, ...args], { env, encoding: "utf8", timeout: 600000 });
    return { status: r.status, signal: r.signal, output: r.stdout + r.stderr, java: fs.readFileSync(javaLog, "utf8") };
  };
  const firstId = (fs.readFileSync(path.join(dir, "mutations.txt"), "utf8").match(/^## (\S+)/m) || [null, "1"])[1];
  return { dir, run, firstId };
}

function assertJudgedNothing(r, cause, what) {
  assert.notEqual(r.status, 0, what + " exited 0 (signal " + r.signal + "):\n" + r.output);
  assert.notEqual(r.status, null, what + " did not finish (signal " + r.signal + "):\n" + r.output);
  assert.doesNotMatch(r.output, /^MUTATIONS: (all|every)/m, what + " printed the success line");
  assert.doesNotMatch(r.java, /tlc2\.TLC|tla2sany/, what + " started a model check:\n" + r.java);
  assert.match(r.output, cause, what + " did not name its cause:\n" + r.output);
}

const FILTER = /no mutant numbered|no block/;

for (const skill of RUNNERS) {
  test(skill + ": an id filter that selects no mutant fails before any model check", { timeout: 600000 }, (t) => {
    const s = sandbox(t, skill);
    for (const ids of [["99"], ["01"], [s.firstId, "99"]]) {
      assertJudgedNothing(s.run(ids), FILTER, skill + " with ids " + ids.join(" "));
    }
  });

  test(skill + ": a mutations.txt with no mutant fails", { timeout: 600000 }, (t) => {
    const s = sandbox(t, skill);
    fs.writeFileSync(path.join(s.dir, "mutations.txt"), "# no mutants\n");
    assertJudgedNothing(s.run([]), /no mutants/, skill + " with an empty mutations.txt");
  });

  test(skill + ": a judged mutant that no check catches still fails the run", { timeout: 600000 }, (t) => {
    const s = sandbox(t, skill);
    const r = s.run([s.firstId]);
    assert.notEqual(r.status, 0, skill + " exited 0 on a mutant the stub did not kill:\n" + r.output);
    if (r.status === 1) {
      assert.match(r.output, /^MUTATIONS: judged 1 of \d+ mutants$/m, skill + " did not print its judged count:\n" + r.output);
      assert.doesNotMatch(r.output, /^MUTATIONS: all /m, skill + " printed the success line:\n" + r.output);
    }
  });

  test(skill + ": an unreadable mutations.txt fails", { timeout: 600000 }, (t) => {
    const s = sandbox(t, skill);
    fs.chmodSync(path.join(s.dir, "mutations.txt"), 0);
    assertJudgedNothing(s.run([]), /mutations\.txt/, skill + " with an unreadable mutations.txt");
  });
}
