const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const script = path.join(__dirname, "generate-tokens.js");
const repoRoot = path.join(__dirname, "../..");
const tokensDir = "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens";
const generated = ["DSColor.swift", "DSFont.swift", "DSDimension.swift"];

function run(args, cwd = repoRoot) {
  return spawnSync(process.execPath, [script, ...args], { cwd, encoding: "utf8" });
}

function makeFixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-tokens-"));
  fs.mkdirSync(path.join(root, "tokens"), { recursive: true });
  fs.mkdirSync(path.join(root, tokensDir), { recursive: true });
  fs.copyFileSync(path.join(repoRoot, "tokens/tokens.json"), path.join(root, "tokens/tokens.json"));
  for (const name of generated) {
    fs.copyFileSync(path.join(repoRoot, tokensDir, name), path.join(root, tokensDir, name));
  }
  return root;
}

test("checked-in token files match tokens/tokens.json", () => {
  const result = run(["--check"]);
  assert.equal(result.status, 0, result.stderr);
});

test("generating into a fixture leaves --check clean", () => {
  const root = makeFixture();
  assert.equal(run(["--root", root]).status, 0);
  const check = run(["--check", "--root", root]);
  assert.equal(check.status, 0, check.stderr);
});

test("a malformed hex color fails with a readable error", () => {
  const root = makeFixture();
  const source = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(source, "utf8"));
  tokens.color[2][0].dark = "#FFF";
  fs.writeFileSync(source, JSON.stringify(tokens, null, 2) + "\n");

  const result = run(["--check", "--root", root]);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /invalid hex color '#FFF'/);
});

test("--root without a value fails instead of crashing", () => {
  const result = run(["--check", "--root"]);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /--root requires a directory/);
});

test("check fails when a generated file is hand edited", () => {
  const root = makeFixture();
  const file = path.join(root, tokensDir, "DSColor.swift");
  const before = fs.readFileSync(file, "utf8");
  fs.writeFileSync(file, before.replace("red: 0.380", "red: 0.381"));
  assert.notEqual(fs.readFileSync(file, "utf8"), before);

  const check = run(["--check", "--root", root]);
  assert.equal(check.status, 1);
  assert.match(check.stderr, /DSColor\.swift does not match tokens\/tokens\.json/);
});

test("a hand edit of a generated file names the fix", () => {
  const root = makeFixture();
  const file = path.join(root, tokensDir, "DSColor.swift");
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").replace("red: 0.380", "red: 0.381"));
  const check = run(["--check", "--root", root]);
  assert.match(check.stderr, /DSColor\.swift is generated\. Do not edit it\. Change tokens\/tokens\.json, then run: node scripts\/tools\/generate-tokens\.js\. Commit tokens\.json and the 3 generated files together\./);
});

test("check fails when the source changes without regenerating", () => {
  const root = makeFixture();
  const source = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(source, "utf8"));
  tokens.font[0].size += 1;
  fs.writeFileSync(source, JSON.stringify(tokens, null, 2) + "\n");

  const check = run(["--check", "--root", root]);
  assert.equal(check.status, 1);
  assert.match(check.stderr, /DSFont\.swift does not match tokens\/tokens\.json/);
});

function mutatedFixture(mutate) {
  const root = makeFixture();
  const source = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(source, "utf8"));
  mutate(tokens);
  fs.writeFileSync(source, JSON.stringify(tokens, null, 2) + "\n");
  return root;
}

function readGenerated(root, name) {
  return fs.readFileSync(path.join(root, tokensDir, name), "utf8");
}

test("an alias emits a reference to the target role", () => {
  const root = mutatedFixture((tokens) => {
    tokens.color[0].push({ token: "legacy.sample.color", alias: "ink.body" });
  });
  assert.equal(run(["--root", root]).status, 0);
  assert.match(readGenerated(root, "DSColor.swift"), /\/\/\/ legacy\.sample\.color -> ink\.body\n  public static let legacySampleColor = inkBody\n/);
});

test("an unknown alias target fails with a readable error", () => {
  const root = mutatedFixture((tokens) => {
    tokens.color[0].push({ token: "legacy.sample.color", alias: "ink.missing" });
  });
  const result = run(["--root", root]);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /color 'legacy\.sample\.color' aliases unknown token 'ink\.missing'/);
});

test("an alias to an alias and an alias with hex values fail", () => {
  const chained = mutatedFixture((tokens) => {
    tokens.color[0].push({ token: "legacy.a.color", alias: "surface.background.default.color" });
  });
  assert.match(run(["--root", chained]).stderr, /itself an alias/);
  const mixed = mutatedFixture((tokens) => {
    tokens.color[0].push({ token: "legacy.b.color", alias: "ink.body", light: "#000000" });
  });
  assert.match(run(["--root", mixed]).stderr, /both alias and hex values/);
});

test("every color branches on dark, then increased contrast, then light", () => {
  const root = mutatedFixture((tokens) => {
    tokens.color[2].push({ token: "ink.probe", light: "#000000", dark: "#FFFFFF", highLight: "#FF0000" });
  });
  assert.equal(run(["--root", root]).status, 0);
  assert.ok(
    readGenerated(root, "DSColor.swift").includes(
      "  public static let inkProbe = Color(uiColor: UIColor { trait in\n" +
        "    if trait.userInterfaceStyle == .dark {\n" +
        "      return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.000)\n" +
        "    } else if trait.accessibilityContrast == .high {\n" +
        "      return UIColor(red: 1.000, green: 0.000, blue: 0.000, alpha: 1.000)\n" +
        "    } else {\n" +
        "      return UIColor(red: 0.000, green: 0.000, blue: 0.000, alpha: 1.000)\n" +
        "    }\n" +
        "  })",
    ),
  );
});

test("dark and highLight default to light for a fill role", () => {
  const root = mutatedFixture((tokens) => {
    tokens.color[2].push({ token: "fill.flat", light: "#336699" });
  });
  assert.equal(run(["--root", root]).status, 0);
  const block = readGenerated(root, "DSColor.swift").split("public static let fillFlat")[1].split("})")[0];
  assert.equal(block.match(/red: 0\.200, green: 0\.400, blue: 0\.600, alpha: 1\.000/g).length, 3);
});

test("a foreground role without an explicit highLight fails", () => {
  for (const token of ["icon.probe", "ink.probe", "stroke.probe"]) {
    const root = mutatedFixture((tokens) => {
      tokens.color[2].push({ token, light: "#336699" });
    });
    const result = run(["--check", "--root", root]);
    assert.equal(result.status, 2, `${token} should be refused`);
    assert.match(result.stderr, new RegExp(`foreground color '${token.replace(".", "\\.")}' needs an explicit highLight`));
  }
});

test("shadows generate a DSShadowStyle with the Figma blur as-is", () => {
  const color = readGenerated(makeFixture(), "DSColor.swift");
  assert.match(color, /public struct DSShadowStyle: Sendable \{/);
  assert.match(color, /SwiftUI `shadow\(radius:\)` takes `blur \/ 2`/);
  assert.match(
    color,
    /public static let dialog = DSShadowStyle\(\n    color: Color\(\.sRGB, red: 0\.710, green: 0\.200, blue: 0\.200, opacity: 0\.13\),\n    x: 0,\n    y: 7,\n    blur: 20\.4,\n    spread: -7\n  \)/,
  );
});

test("felt widths and type roles are generated", () => {
  const root = makeFixture();
  assert.equal(run(["--root", root]).status, 0);
  const dimension = readGenerated(root, "DSDimension.swift");
  assert.match(dimension, /public enum DSFeltWidth \{[\s\S]*public static let dialog: CGFloat = 34/);
  assert.match(dimension, /public static let space36: CGFloat = 36/);
  const font = readGenerated(root, "DSFont.swift");
  assert.match(font, /public static let captionTag = DSFontConfig\(\n    family: "Zen Maru Gothic",\n    size: 12,\n    weight: 700,\n    lineHeight: 1\.45,/);
});
