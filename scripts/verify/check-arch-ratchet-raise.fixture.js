"use strict";
// Fixtures of the ratchet-raise tests: a scratch git repo (scratchRepo), the checker run against it (runCheck), and the
// ratcheted-set source it reads (layerConfig, repoWithConfig).
const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const SCRIPT = path.join(__dirname, "check-arch-ratchet-raise.js");
const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const SOURCES = "parentodo-ios/Parentodo/Sources";
const entry = (count) => ({ count, reason: "old" });
const doc = (rules) => JSON.stringify({ rules });

// A hook may run this test with GIT_DIR and GIT_INDEX_FILE set; they must not reach the scratch repos.
const cleanEnv = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_")));

/** A scratch repo whose first commit, on branch `branch`, holds Models/A.swift and a baseline of one site. */
function scratchRepo(t, branch) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ratchet-raise-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) =>
    execFileSync("git", ["-c", "core.hooksPath=/dev/null", "-c", "user.name=t", "-c", "user.email=t@t", ...args], {
      cwd: root,
      env: cleanEnv,
      encoding: "utf8",
    });
  const put = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), text);
  };
  git("init", "-q", "-b", branch);
  put(`${SOURCES}/Models/A.swift`, "struct A {\n    let made = Date()\n    let name = \"a\"\n    let size = 1\n}\n");
  put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }));
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  return { root, git, put };
}

function runCheck(root, mode, env = {}) {
  const result = spawnSync("node", [SCRIPT, mode], { env: { ...cleanEnv, PARENTODO_CHECK_ROOT: root, ...env }, encoding: "utf8" });
  return { status: result.status, out: result.stdout + result.stderr };
}

const LAYER_CONFIG = "parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerConfig+Sources.swift";
const layerConfig = (ids) =>
  `extension LayerConfig {\n    static let ratchetedRuleIDs: Set<String> = [\n${ids.map((id) => `        "${id}",\n`).join("")}    ]\n}\n`;
const newEntries = { UI_NEW_RULE: { "Models/A.swift": entry(2) } };

/** A scratch repo whose base commit ratchets `ids` and whose baseline holds NO_RAW_NOW for Models/A.swift. */
function repoWithConfig(t, ids, branch = "dev/build") {
  const repo = scratchRepo(t, branch);
  repo.put(LAYER_CONFIG, layerConfig(ids));
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "config");
  return repo;
}

module.exports = { SCRIPT, BASELINE, SOURCES, entry, doc, scratchRepo, runCheck, LAYER_CONFIG, layerConfig, newEntries, repoWithConfig };
