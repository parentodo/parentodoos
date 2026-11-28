const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { attackRepo, oldTool, commitFiles, forgeAttack, runTool, outputOf } = require("./review-receipt.fixture.js");

const FORK_TOOL = "e4752bcd537bb6360b6d17ca8b127ce7fee74f2d";

function attackSuffix() {
  const out = spawnSync("bash", ["-c", 'source "$1"; receipt_suffix attack', "_", path.join(__dirname, "lib", "receipt-kinds.sh")], { encoding: "utf8" });
  assert.equal(out.status, 0, out.stderr);
  return out.stdout;
}

function oldToolWithAttack(t, name) {
  const { repo, base } = attackRepo(t, null, { tool: oldTool(t, FORK_TOOL) });
  const head = commitFiles(repo, "lane work", { "docs/a.md": "a\n" });
  const forged = forgeAttack(repo, base, head);
  fs.renameSync(forged, path.join(path.dirname(forged), head + name));
  return { repo, base, head };
}

test("a tool from before attack receipts counts an attack receipt as no receipt", (t) => {
  const { repo, base, head } = oldToolWithAttack(t, attackSuffix());
  const verified = runTool(repo, ["verify", "--base", base, head]);
  assert.notEqual(verified.status, 0);
  assert.match(outputOf(verified), /no receipt for/);
  const reported = runTool(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0);
  assert.match(outputOf(reported), /no APPROVE receipt names/);
});

test("a tool from before attack receipts takes any <head>*.json in the store as an independent receipt", (t) => {
  const { repo, base, head } = oldToolWithAttack(t, ".attack.json");
  const verified = runTool(repo, ["verify", "--base", base, head]);
  assert.equal(verified.status, 0, outputOf(verified));
  assert.match(outputOf(verified), /APPROVE receipt [0-9a-f]{40} covers/);
});
