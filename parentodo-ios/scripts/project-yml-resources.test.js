const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const spec = path.join(__dirname, "..", "project.yml");
const hasXcodegen = spawnSync("xcodegen", ["--version"], { encoding: "utf8" }).status === 0;

function generateFreshCheckout(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-project-yml-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const dir of ["Parentodo/Sources", "Parentodo/Resources/Skills.skillsbundle", "ParentodoTests", "ParentodoTests/Fixtures", "ParentodoUITests"]) {
    fs.mkdirSync(path.join(root, dir), { recursive: true });
  }
  fs.writeFileSync(path.join(root, "Parentodo.xctestplan"), "{}\n");
  fs.copyFileSync(spec, path.join(root, "project.yml"));
  const result = spawnSync("xcodegen", ["generate", "--quiet"], { cwd: root, encoding: "utf8" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  return fs.readFileSync(path.join(root, "Parentodo.xcodeproj", "project.pbxproj"), "utf8");
}

test("a project generated before the Firebase copy phase runs still bundles GoogleService-Info.plist",
  { skip: !hasXcodegen && "xcodegen is not installed" }, (t) => {
    const pbxproj = generateFreshCheckout(t);
    const bundled = pbxproj.match(/GoogleService-Info\.plist in Resources/g) ?? [];
    assert.ok(bundled.length > 0, "the Parentodo resources phase has no GoogleService-Info.plist entry");
  });
