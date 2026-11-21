#!/usr/bin/env node
"use strict";
// TOKEN_CONTRAST: WCAG 2.x contrast for the role pairs in token-contrast-pairs.json, read from tokens/tokens.json.
//   node scripts/tools/check-token-contrast.js [--root <dir>]
// Existing failures are a ratchet in token-contrast-baseline.json (measured ratio + reason); a ratio may not drop.
const fs = require("node:fs");
const path = require("node:path");

const NEEDS = { text: 4.5, nontext: 3 };
const TOKENS_REL = "tokens/tokens.json";
const PAIRS_REL = "scripts/tools/token-contrast-pairs.json";
const BASELINE_REL = "scripts/tools/token-contrast-baseline.json";

function resolveColors(tokens) {
  const index = new Map(tokens.color.flat().map((e) => [e.token, e]));
  return (name) => {
    let e = index.get(name);
    if (!e) throw new Error(`unknown color token '${name}'`);
    for (let n = 0; e.alias !== undefined; n += 1) {
      if (n > 5) throw new Error(`alias loop at '${name}'`);
      e = index.get(e.alias);
      if (!e) throw new Error(`'${name}' aliases an unknown token`);
    }
    return { light: e.light, dark: e.dark ?? e.light, high: e.highLight ?? e.light };
  };
}

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function ratio(a, b) {
  const x = luminance(a);
  const y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}

function measure(tokens, pairs) {
  const color = resolveColors(tokens);
  const rows = [];
  for (const kind of ["text", "nontext"]) {
    for (const group of pairs[kind] || []) {
      for (const fg of group.fg) for (const bg of group.bg) for (const mode of group.modes) {
        rows.push({ id: `${fg}|${bg}|${mode}`, fg, bg, mode, kind, ratio: ratio(color(fg)[mode], color(bg)[mode]), needs: NEEDS[kind] });
      }
    }
  }
  const same = [];
  for (const d of pairs.distinct || []) {
    for (const mode of d.modes) {
      if (color(d.a)[mode].toLowerCase() === color(d.b)[mode].toLowerCase()) same.push({ id: `${d.a}|${d.b}|${mode}`, a: d.a, b: d.b, mode, why: d.why });
    }
  }
  return { rows, same };
}

function uncovered(tokens, pairs) {
  const covered = new Set([...(pairs.text || []), ...(pairs.nontext || [])].flatMap((g) => g.fg));
  for (const e of pairs.exempt || []) covered.add(e.token);
  return tokens.color
    .flat()
    .filter((e) => e.alias === undefined && /^(ink|stroke|icon)\./.test(e.token) && !covered.has(e.token))
    .map((e) => e.token);
}

function evaluate(tokens, pairs, baseline = {}) {
  const { rows, same } = measure(tokens, pairs);
  const problems = [];
  for (const token of uncovered(tokens, pairs)) {
    problems.push(`TOKEN_CONTRAST: ${token} is in no contrast pair at ${PAIRS_REL}. Fix: add it as a fg in token-contrast-pairs.json (text or nontext), or list it under exempt with a reason`);
  }
  for (const e of pairs.exempt || []) {
    if (!(typeof e.reason === "string" && e.reason.trim())) problems.push(`TOKEN_CONTRAST: exempt token ${e.token} needs a reason at ${PAIRS_REL}`);
  }
  const fix = `Fix: change one of the two colors in ${TOKENS_REL}, then run: node scripts/tools/generate-tokens.js`;
  const known = baseline.contrast || {};
  const seen = new Set();
  for (const r of rows) {
    const k = known[r.id];
    if (r.ratio >= r.needs) {
      if (k) problems.push(`TOKEN_CONTRAST: ${r.fg} on ${r.bg} (${r.mode}) now passes at ${r.ratio.toFixed(2)}:1 at ${BASELINE_REL}. Fix: delete the entry "${r.id}"`);
      continue;
    }
    seen.add(r.id);
    if (!k) {
      problems.push(`TOKEN_CONTRAST: contrast ${r.fg} on ${r.bg} (${r.mode}) is ${r.ratio.toFixed(2)}:1, needs ${r.needs}:1 at ${TOKENS_REL}. ${fix}`);
    } else if (r.ratio < k.ratio - 0.005) {
      problems.push(`TOKEN_CONTRAST: contrast ${r.fg} on ${r.bg} (${r.mode}) fell to ${r.ratio.toFixed(2)}:1 from ${k.ratio.toFixed(2)}:1, needs ${r.needs}:1 at ${TOKENS_REL}. ${fix}`);
    } else if (r.ratio > k.ratio + 0.005) {
      problems.push(`TOKEN_CONTRAST: ${r.fg} on ${r.bg} (${r.mode}) improved to ${r.ratio.toFixed(2)}:1 at ${BASELINE_REL}. Fix: raise "ratio" of "${r.id}" to ${r.ratio.toFixed(2)}`);
    }
  }
  for (const id of Object.keys(known)) if (!seen.has(id) && !rows.some((r) => r.id === id)) problems.push(`TOKEN_CONTRAST: baseline entry "${id}" matches no pair at ${BASELINE_REL}. Fix: delete it`);
  const knownSame = baseline.distinct || {};
  const sameIds = new Set(same.map((s) => s.id));
  for (const s of same) {
    if (!knownSame[s.id]) problems.push(`TOKEN_CONTRAST: ${s.a} equals ${s.b} in ${s.mode} (${s.why}) at ${TOKENS_REL}. Fix: give ${s.a} its own color in ${TOKENS_REL}, then run: node scripts/tools/generate-tokens.js`);
  }
  for (const id of Object.keys(knownSame)) if (!sameIds.has(id)) problems.push(`TOKEN_CONTRAST: ${id} is no longer equal at ${BASELINE_REL}. Fix: delete the entry`);
  for (const [id, e] of [...Object.entries(known), ...Object.entries(knownSame)]) {
    if (!(e && typeof e.reason === "string" && e.reason.trim())) problems.push(`TOKEN_CONTRAST: baseline entry "${id}" needs a reason at ${BASELINE_REL}`);
  }
  return problems;
}

function main(argv) {
  const i = argv.indexOf("--root");
  const root = i >= 0 ? path.resolve(argv[i + 1]) : path.resolve(__dirname, "../..");
  const read = (rel) => JSON.parse(fs.readFileSync(path.join(root, rel), "utf8"));
  const baselinePath = path.join(root, BASELINE_REL);
  const problems = evaluate(read(TOKENS_REL), read(PAIRS_REL), fs.existsSync(baselinePath) ? read(BASELINE_REL) : {});
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, evaluate, uncovered, measure, ratio };
