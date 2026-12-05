// The harness the train tests share: a bare origin, a dev/build clone with fake gh, push and gate scripts, and the
// helpers that make a lane, an APPROVE receipt and a train. Kept here so train.test.js and train-trust.test.js both
// stay inside the modularity budget.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const HERE = __dirname;
const TRAIN = path.join(HERE, "train.sh");
const RISK_TIER = path.join(HERE, "risk-tier.js");
const GATE_STAMP = path.join(HERE, "lib", "gate-stamp.js");
const gateStamp = require(GATE_STAMP);

function run(cwd, argv, env) {
  return spawnSync("bash", [TRAIN, ...argv], { cwd, encoding: "utf8", env });
}
function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(r.status, 0, "git " + args.join(" ") + "\n" + r.stdout + r.stderr);
  return r.stdout.trim();
}
function write(cwd, file, text) {
  fs.mkdirSync(path.dirname(path.join(cwd, file)), { recursive: true });
  fs.writeFileSync(path.join(cwd, file), text);
}
function commit(cwd, file, text, message) {
  write(cwd, file, text);
  git(cwd, "add", "-A");
  git(cwd, "commit", "-q", "-m", message);
  return git(cwd, "rev-parse", "HEAD");
}
function receiptsDir(cwd) {
  return path.join(git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir"), "parentodo-review-receipts");
}
function approve(cwd, base, reviewed, { kind = "independent", verdict = "APPROVE" } = {}) {
  fs.mkdirSync(receiptsDir(cwd), { recursive: true });
  const file = path.join(receiptsDir(cwd), reviewed + (kind === "self" ? ".self" : "") + ".json");
  fs.writeFileSync(file, JSON.stringify({ baseSha: base, headSha: reviewed, range: base + ".." + reviewed, reviewer: "human:r", kind, verdict }));
  return file;
}

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-train-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const origin = path.join(dir, "origin.git");
  const repo = path.join(dir, "repo");
  const root = path.join(dir, "root");
  const hooks = path.join(dir, "hooks");
  const gateLog = path.join(dir, "gate.log");
  git(dir, "init", "-q", "--bare", origin);
  git(dir, "init", "-q", "-b", "dev/build", repo);
  for (const [key, value] of [["user.email", "t@example.invalid"], ["user.name", "t"], ["commit.gpgsign", "false"], ["core.hooksPath", hooks]]) git(repo, "config", key, value);
  fs.mkdirSync(hooks);
  fs.mkdirSync(path.join(repo, "scripts", "verify"), { recursive: true });
  fs.copyFileSync(RISK_TIER, path.join(repo, "scripts", "verify", "risk-tier.js"));
  fs.mkdirSync(path.join(repo, "scripts", "verify", "lib"), { recursive: true });
  fs.copyFileSync(path.join(HERE, "lib", "changed-paths.js"), path.join(repo, "scripts", "verify", "lib", "changed-paths.js"));
  commit(repo, "docs/base.md", "base\n", "docs: base");
  git(repo, "remote", "add", "origin", origin);
  git(repo, "push", "-q", "-u", "origin", "dev/build");

  const push = path.join(dir, "push.sh");
  fs.writeFileSync(push, '#!/bin/sh\nprintf "%s\\n" "$*" >> "$PUSH_LOG"\nexec git push "$@"\n', { mode: 0o755 });
  const gh = path.join(dir, "gh.sh");
  fs.writeFileSync(gh, [
    "#!/bin/sh",
    'printf "%s\\n" "$*" >> "$GH_LOG"',
    'case "$1 $2" in',
    '  "pr view") [ ! -f "$GH_VIEW" ] || cat "$GH_VIEW" ;;',
    '  "pr create") cat >> "$GH_CREATE_BODY"; printf \'{"number":7,"url":"https://example.invalid/pr/7"}\\n\' > "$GH_VIEW"; printf "https://example.invalid/pr/7\\n" ;;',
    '  "pr comment"|"issue comment") cat >> "$GH_BODY" ;;',
    "esac",
    "exit 0",
    "",
  ].join("\n"), { mode: 0o755 });
  const gate = path.join(dir, "gate.sh");
  fs.writeFileSync(gate, [
    "#!/bin/sh",
    "set -e",
    'printf "%s\\n" "$*" >> "$GATE_LOG"',
    'tree="$(git rev-parse "HEAD^{tree}")"',
    'GATE_STAMP="$GATE_STAMP" node -e "const g = require(process.env.GATE_STAMP); if (!g.write(process.cwd(), \'refs/gates/full/\' + process.argv[1], \'HEAD\')) process.exit(1)" "$tree"',
    'git push -q origin "refs/gates/full/$tree"',
    "",
  ].join("\n"), { mode: 0o755 });

  const env = () => {
    const out = { ...process.env };
    for (const key of Object.keys(out)) if (/^GIT_/.test(key) || /^PARENTODO_/.test(key) || /^MERGE_GATE$/.test(key)) delete out[key];
    return {
      ...out,
      PARENTODO_TRAIN_ROOT: root,
      PARENTODO_AUTOPILOT_DIR: path.join(dir, "autopilot"),
      PARENTODO_TRAIN_GH: gh,
      PARENTODO_TRAIN_PUSH: push,
      PARENTODO_TRAIN_GATE: gate,
      GATE_STAMP,
      GATE_LOG: gateLog,
      GH_LOG: path.join(dir, "gh.log"),
      GH_BODY: path.join(dir, "gh.body"),
      GH_VIEW: path.join(dir, "gh.view.json"),
      GH_CREATE_BODY: path.join(dir, "gh.create.json"),
      PUSH_LOG: path.join(dir, "push.log"),
    };
  };
  const train = (cwd, ...argv) => run(cwd, argv, env());
  return { dir, origin, repo, root, gateLog, train, env, ghLog: path.join(dir, "gh.log"), ghBody: path.join(dir, "gh.body"), ghView: path.join(dir, "gh.view.json"), ghCreate: path.join(dir, "gh.create.json"), pushLog: path.join(dir, "push.log") };
}

function lane(f, name, file, text, { message = "feat: " + name, receipt = true } = {}) {
  const base = git(f.repo, "rev-parse", "dev/build");
  git(f.repo, "checkout", "-q", "-b", "feat/" + name, "dev/build");
  const head = commit(f.repo, file, text, message);
  git(f.repo, "checkout", "-q", "dev/build");
  if (receipt) approve(f.repo, base, head);
  return { base, head, ref: "feat/" + name };
}

function startTrain(f, id = "T1") {
  const r = f.train(f.repo, "start", "--id", id);
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.trim().split("\n").pop();
}

function attestation(f) {
  const file = path.join(f.dir, "attestation.json");
  fs.writeFileSync(file, JSON.stringify({
    skip: "none",
    independentTest: { session: "agent:claude:r", cmd: "node --test scripts/verify/train.test.js", output: "/tmp/out" },
    angles: { "correctness/domain": "PASS", "security/data": "PASS", "tests/evidence": "PASS", "ui/ux/a11y": "PASS", "design/docs": "PASS" },
    liveProof: "verify-onboarding artifact=/tmp/proof",
    followUps: "none",
    openOwnerQuestions: "none",
  }));
  return file;
}

function cardOf(f, cwd, file) {
  const args = [path.join(HERE, "lib", "train-manifest.js"), "--card"];
  if (file) args.push(file);
  return spawnSync("node", args, { cwd, encoding: "utf8", env: f.env() });
}

module.exports = { HERE, TRAIN, gateStamp, run, git, commit, receiptsDir, approve, fixture, lane, startTrain, attestation, cardOf };
