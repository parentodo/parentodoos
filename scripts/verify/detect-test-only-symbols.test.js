const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const checker = path.join(__dirname, "../../parentodo-ios/scripts/detect-test-only-symbols.sh");

test("test-only gate covers ViewModels: a new test-only ViewModel fails, a known one is a ratchet entry", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-vm-gate-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const sources = path.join(root, "Sources");
  const tests = path.join(root, "Tests");
  fs.mkdirSync(path.join(sources, "ViewModels"), { recursive: true });
  fs.mkdirSync(tests);
  fs.writeFileSync(path.join(sources, "ViewModels", "ShinyViewModel.swift"), "final class ShinyViewModel {}\n");
  fs.writeFileSync(path.join(tests, "ShinyTests.swift"), "let vm = ShinyViewModel()\n");
  const result = spawnSync("python3", [checker, sources, tests], { encoding: "utf8" });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.ok(result.stdout.includes("[ARCH:TEST_ONLY_SYMBOL] ShinyViewModel"));
  // The three dead ViewModels are listed; with none of them present the stale-entry rule names each.
  assert.ok(result.stdout.includes("HomeViewModel no longer exists"));
});

for (const [label, declaration, expectedStatus] of [
  ["system AppIntent", "struct SystemAction: AppIntent {}", 0],
  ["AppIntent with another protocol", "struct SystemAction: Sendable, AppIntent {}", 0],
  ["system ToolIntent", "struct SystemAction: ToolIntent {}", 0],
  ["ordinary test-only type", "struct SystemAction {}", 1],
  ["similarly named protocol", "struct SystemAction: NotAppIntent {}", 1],
]) {
  test(`test-only gate classifies ${label}`, (t) => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-intent-gate-"));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const sources = path.join(root, "Sources");
    const tests = path.join(root, "Tests");
    fs.mkdirSync(path.join(sources, "App"), { recursive: true });
    fs.mkdirSync(tests);
    fs.writeFileSync(path.join(sources, "App", "Action.swift"), `${declaration}\n`);
    fs.writeFileSync(path.join(tests, "ActionTests.swift"), "let action = SystemAction()\n");

    const result = spawnSync("python3", [checker, sources, tests], { encoding: "utf8" });

    assert.equal(result.status, expectedStatus, result.stdout + result.stderr);
    assert.equal(result.stdout.includes("[ARCH:TEST_ONLY_SYMBOL] SystemAction"), expectedStatus === 1);
  });
}
