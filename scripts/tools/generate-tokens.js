#!/usr/bin/env node
"use strict";

const fs = require("node:fs");
const path = require("node:path");

const TOKENS_REL = "tokens/tokens.json";
const OUT_DIR = "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens";
const HEADER = "// Auto-generated from DTCG tokens. Do not edit.\n";

const swiftName = (token) =>
  token
    .split(/[.-]/)
    .map((part, i) => (i === 0 ? part : part[0].toUpperCase() + part.slice(1)))
    .join("");

const rgba = (hex) => {
  if (!/^#[0-9A-Fa-f]{6}$/.test(hex)) throw new Error(`invalid hex color '${hex}' (expected #RRGGBB)`);
  const n = hex.replace("#", "");
  const channel = (i) => (parseInt(n.slice(i, i + 2), 16) / 255).toFixed(3);
  return `red: ${channel(0)}, green: ${channel(2)}, blue: ${channel(4)}, alpha: 1.000`;
};

function renderColor(tokens) {
  const blocks = tokens.color.map((entries, index) => {
    const decl = index === 0 ? "public enum DSColor {" : "extension DSColor {";
    const body = entries
      .map(
        (e) =>
          `  /// ${e.token}\n` +
          `  public static let ${swiftName(e.token)} = Color(uiColor: UIColor { trait in\n` +
          `    trait.userInterfaceStyle == .dark\n` +
          `      ? UIColor(${rgba(e.dark)})\n` +
          `      : UIColor(${rgba(e.light)})\n` +
          `  })`,
      )
      .join("\n");
    return `\n${decl}\n${body}\n}`;
  });
  return `${HEADER}import SwiftUI\nimport UIKit\n${blocks.join("\n")}\n`;
}

function renderFont(tokens) {
  const body = tokens.font
    .map(
      (f) =>
        `  public static let ${f.name} = DSFontConfig(\n` +
        `    family: "${f.family}",\n` +
        `    size: ${f.size},\n` +
        `    weight: ${f.weight},\n` +
        `    lineHeight: ${f.lineHeight},\n` +
        `    letterSpacing: ${f.letterSpacing}\n` +
        `  )`,
    )
    .join("\n");
  return (
    `${HEADER}import SwiftUI\n\n` +
    "public struct DSFontConfig {\n" +
    "  public let family: String\n" +
    "  public let size: CGFloat\n" +
    "  public let weight: Int\n" +
    "  public let lineHeight: CGFloat\n" +
    "  public let letterSpacing: CGFloat\n" +
    "  public init(family: String, size: CGFloat, weight: Int, lineHeight: CGFloat, letterSpacing: CGFloat) {\n" +
    "    self.family = family\n" +
    "    self.size = size\n" +
    "    self.weight = weight\n" +
    "    self.lineHeight = lineHeight\n" +
    "    self.letterSpacing = letterSpacing\n" +
    "  }\n" +
    "}\n\n" +
    `public enum DSFont {\n${body}\n}\n`
  );
}

function renderDimension(tokens) {
  const body = tokens.dimension
    .map((group) => {
      const blocks = group.blocks
        .map((entries) =>
          entries
            .map((e) => {
              const decl = `  public static let ${e.name}: CGFloat = ${e.value}`;
              return e.token ? `  /// ${e.token}\n${decl}` : decl;
            })
            .join("\n"),
        )
        .join("\n\n");
      return `\npublic enum ${group.type} {\n${blocks}\n}`;
    })
    .join("\n");
  return `${HEADER}import CoreGraphics\n${body}\n`;
}

const OUTPUTS = [
  ["DSColor.swift", renderColor],
  ["DSFont.swift", renderFont],
  ["DSDimension.swift", renderDimension],
];

function main(argv) {
  const check = argv.includes("--check");
  const rootIndex = argv.indexOf("--root");
  const unknown = argv.filter((a, i) => a !== "--check" && a !== "--root" && argv[i - 1] !== "--root");
  if (unknown.length) {
    console.error(`error: [TOKENS] unknown argument '${unknown[0]}'`);
    return 2;
  }
  if (rootIndex >= 0 && !argv[rootIndex + 1]) {
    console.error("error: [TOKENS] --root requires a directory");
    return 2;
  }
  const root = rootIndex >= 0 ? path.resolve(argv[rootIndex + 1]) : path.resolve(__dirname, "../..");
  const tokens = JSON.parse(fs.readFileSync(path.join(root, TOKENS_REL), "utf8"));

  const drift = [];
  try {
    for (const [name, render] of OUTPUTS) {
      const file = path.join(root, OUT_DIR, name);
      const want = render(tokens);
      const have = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null;
      if (have === want) continue;
      if (check) drift.push(path.join(OUT_DIR, name));
      else fs.writeFileSync(file, want);
    }
  } catch (error) {
    console.error(`error: [TOKENS] ${error.message}`);
    return 2;
  }

  if (!check) return 0;
  if (drift.length) {
    for (const file of drift) console.error(`error: [TOKENS] ${file} does not match ${TOKENS_REL}.`);
    console.error("note: [TOKENS] run 'node scripts/tools/generate-tokens.js' and commit the result.");
    return 1;
  }
  console.log(`note: [TOKENS] generated token files match ${TOKENS_REL}.`);
  return 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, renderColor, renderFont, renderDimension, swiftName };
