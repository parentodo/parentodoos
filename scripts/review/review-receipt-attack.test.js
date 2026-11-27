// The attack receipt kind (record --kind attack): the kind table, record, the review lifted from the attacker's closing
// message, the transcript proof, identity, and export/import. The acceptance paths are in review-receipt-attack-land.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const fx = require("./review-receipt.fixture.js");
const { git, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, checkRange, outputOf, gitEnv } = fx;

const refused = (result, pattern) => {
  assert.notEqual(result.status, 0, "must be refused: " + outputOf(result));
  assert.match(outputOf(result), pattern);
};
const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const readJson = (file) => JSON.parse(fs.readFileSync(file, "utf8"));

// A lane with one commit on dev/build's base and an independent APPROVE receipt.
function independentLane(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const recorded = record(repo, base + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  return { repo, base, head, file: path.join(receiptDir(repo), head + ".json") };
}

test("a receipt whose kind field and file name disagree covers nothing, in verify, verify-report, the range check and import", (t) => {
  const { repo, base, head, file } = independentLane(t);
  const good = readJson(file);
  const write = (name, kind) => {
    for (const old of fs.readdirSync(receiptDir(repo))) if (old !== "reports") fs.rmSync(path.join(receiptDir(repo), old));
    fs.writeFileSync(path.join(receiptDir(repo), name), JSON.stringify({ ...good, kind }, null, 2));
  };
  for (const [name, kind] of [[head + ".json", "attack"], [head + ".json", "foo"], [head + ".json", "self"], [head + ".attack", "independent"], [head + ".self.json", "independent"]]) {
    write(name, kind);
    refused(run(repo, ["verify", "--base", base, head]), /RECEIPT-KIND: .*kind field says/);
    refused(run(repo, ["verify-report", head]), /RECEIPT-KIND/);
    refused(checkRange(repo, base + ".." + head), /RECEIPT-KIND/);
  }
  write(head + ".json", "independent");
  assert.equal(run(repo, ["verify", "--base", base, head]).status, 0);
  const bundle = path.join(tmpDir(t, "parentodo-kind-"), "b.tar");
  assert.equal(run(repo, ["export", base + ".." + head, "--out", bundle]).status, 0);
  const unpacked = tmpDir(t, "parentodo-kind-x-");
  assert.equal(spawnSync("tar", ["-xf", bundle, "-C", unpacked]).status, 0);
  fs.writeFileSync(path.join(unpacked, head + ".json"), JSON.stringify({ ...good, kind: "attack" }, null, 2));
  assert.equal(spawnSync("tar", ["-cf", bundle, "-C", unpacked, head + ".json", "reports"]).status, 0);
  fs.rmSync(receiptDir(repo), { recursive: true });
  const imported = run(repo, ["import", bundle]);
  refused(imported, /RECEIPT-KIND: .*kind field says "attack".*nothing was imported/s);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), head + ".json")), false);
});

test("a file in the store that is no receipt name is not read as a receipt", (t) => {
  const { repo, base, head, file } = independentLane(t);
  fs.renameSync(file, path.join(receiptDir(repo), "copy-of-" + head + ".json"));
  refused(run(repo, ["verify", "--base", base, head]), /no receipt for/);
});

test("record --self and record --kind self write the same receipt, and an unknown kind is refused", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/a.md": "a\n" });
  const file = path.join(receiptDir(repo), head + ".self.json");
  const bytes = () => fs.readFileSync(file, "utf8").replace(/"recordedAt": "[^"]*"/, "");
  assert.equal(recordSelf(repo, base + ".." + head).status, 0);
  const viaSelf = bytes();
  fs.rmSync(file);
  const viaKind = run(repo, ["record", "--kind", "self", "--range", base + ".." + head, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "report.md")]);
  assert.equal(viaKind.status, 0, viaKind.stderr);
  assert.equal(bytes(), viaSelf);
  refused(run(repo, ["record", "--kind", "foo", "--range", base + ".." + head]), /--kind must be independent, attack or self/);
  refused(run(repo, ["record", "--kind", "independent", "--self", "--range", base + ".." + head]), /--self is --kind self/);
});

// The kind policy has one home. These names are where it may live; anywhere else is a second copy that can disagree.
test("kind policy lives in the kind table: no reader names a kind, globs the store or calls the tier tool on its own", () => {
  const root = __dirname;
  const files = fs.readdirSync(root, { recursive: true }).map(String).filter((name) => name.endsWith(".sh"));
  const allowed = {
    "is_self_receipt|independent_rejection": [],
    "field kind ": ["lib/receipt-kinds.sh", "lib/report-store.sh"],
    "\\*(\\.self)?\\.json|\\*\\.attack": ["lib/receipt-kinds.sh", "freeze-legacy-receipts.sh"],
    "risk_tier ": ["lib/risk-tier.sh", "lib/self-eligible.sh"],
  };
  const hits = [];
  for (const [pattern, homes] of Object.entries(allowed)) {
    for (const name of files) {
      if (homes.includes(name)) continue;
      fs.readFileSync(path.join(root, name), "utf8").split("\n").forEach((line, index) => {
        if (new RegExp(pattern).test(line.replace(/#.*$/, ""))) hits.push("scripts/review/" + name + ":" + (index + 1) + " " + line.trim().slice(0, 100));
      });
    }
  }
  assert.deepEqual(hits, []);
});
