// Node tries "./x" as the file x before x.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const ENTRIES = ["merge-gate.js", "diff-risk.js", "gate-runner.js", "check-split-equivalence.js", "check-pinned-test-values.js", "lib/changed-paths.js", "lib/landing-base.js", "lib/tree-bytes.js", "lib/gate-stamp.js"];
const RELATIVE_REQUIRE = /require\("(\.{1,2}\/[^"]+)"\)/g;

test("no helper of the merge gate or the receipt checks loads an untracked file named like it without .js", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "untracked-shadow-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const decoys = new Set();
  for (const entry of ENTRIES) {
    const source = fs.readFileSync(path.join(__dirname, entry), "utf8");
    fs.mkdirSync(path.dirname(path.join(dir, entry)), { recursive: true });
    fs.writeFileSync(path.join(dir, entry), source);
    for (const [, spec] of source.matchAll(RELATIVE_REQUIRE)) {
      const target = path.join(path.dirname(entry), spec.replace(/\.js$/, ""));
      decoys.add(target);
      // The real module it names, so the load below finds it and the decoy beside it stays unused.
      const real = path.join(__dirname, path.dirname(entry), spec);
      if (spec.endsWith(".js") && fs.existsSync(real)) {
        const dest = path.join(dir, path.dirname(entry), spec);
        fs.mkdirSync(path.dirname(dest), { recursive: true });
        fs.copyFileSync(real, dest);
        // A module that reads data beside it, such as clean-env.allow or m4-simulator.sh, needs that file too.
        for (const suffix of [".allow", ".json", ".sh"]) {
          if (fs.existsSync(real.replace(/\.js$/, "") + suffix)) fs.copyFileSync(real.replace(/\.js$/, "") + suffix, dest.replace(/\.js$/, "") + suffix);
        }
      }
    }
  }
  assert.ok(decoys.has("diff-risk") && decoys.has(path.join("lib", "changed-paths")), [...decoys].join(", "));
  for (const decoy of decoys) {
    fs.mkdirSync(path.dirname(path.join(dir, decoy)), { recursive: true });
    fs.writeFileSync(path.join(dir, decoy), `process.stdout.write("DECOY ${decoy}\\n"); module.exports = {};\n`);
  }
  const load = ENTRIES.map((entry) => `require(${JSON.stringify(path.join(dir, entry))});`).join("");
  const r = spawnSync("node", ["-e", load], { cwd: dir, encoding: "utf8" });
  assert.doesNotMatch(r.stdout, /DECOY/, r.stdout);
  assert.equal(r.status, 0, r.stderr);
});
