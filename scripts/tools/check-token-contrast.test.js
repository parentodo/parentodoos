"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const test = require("node:test");
const { evaluate, ratio, main } = require("./check-token-contrast");

const REPO = path.resolve(__dirname, "../..");
const tokens = JSON.parse(fs.readFileSync(path.join(REPO, "tokens/tokens.json"), "utf8"));
const pairs = JSON.parse(fs.readFileSync(path.join(__dirname, "token-contrast-pairs.json"), "utf8"));
const baseline = JSON.parse(fs.readFileSync(path.join(__dirname, "token-contrast-baseline.json"), "utf8"));

test("ratio matches the WCAG reference values", () => {
  assert.equal(ratio("#000000", "#FFFFFF").toFixed(2), "21.00");
  assert.equal(ratio("#777777", "#FFFFFF").toFixed(2), "4.48");
});

test("today's tokens pass with the recorded baseline", () => {
  assert.equal(main([]), 0);
  assert.deepEqual(evaluate(tokens, pairs, baseline), []);
});

test("lightening body ink breaks a text pair and the message names the fix", () => {
  const copy = JSON.parse(JSON.stringify(tokens));
  copy.color.flat().find((e) => e.token === "ink.body").light = "#999999";
  const problems = evaluate(copy, pairs, baseline);
  assert.ok(problems.some((p) => /^TOKEN_CONTRAST: contrast ink\.body on surface\.page \(light\) is \d\.\d\d:1, needs 4\.5:1/.test(p)));
  assert.ok(problems.every((p) => /Fix: /.test(p)));
});

test("a new ink, stroke or icon token that is in no pair fails", () => {
  const copy = JSON.parse(JSON.stringify(tokens));
  copy.color[1].push({ token: "ink.newThing", light: "#999999", highLight: "#999999" });
  const problems = evaluate(copy, pairs, baseline);
  assert.ok(problems.some((p) => /^TOKEN_CONTRAST: ink\.newThing is in no contrast pair .* Fix: add it as a fg/.test(p)));
});

test("a known failure that gets worse fails", () => {
  const copy = JSON.parse(JSON.stringify(tokens));
  copy.color.flat().find((e) => e.token === "stroke.selection").light = "#FFB0B0";
  assert.ok(evaluate(copy, pairs, baseline).some((p) => /stroke\.selection on surface\.page \(light\) fell to/.test(p)));
});

test("a card surface equal to the page in a new token pair fails", () => {
  const extra = { ...pairs, distinct: [...pairs.distinct, { a: "fill.cream", b: "fill.cream", modes: ["dark"], why: "same" }] };
  assert.ok(evaluate(tokens, extra, baseline).some((p) => /fill\.cream equals fill\.cream in dark/.test(p)));
});

// Past mistake: the parent of f88bf207 ("restore high-contrast outlines") shipped stroke.control and stroke.checkOff
// at 1.07:1 and 1.38:1 under Increase Contrast; f88bf207 raised them to 2.68:1.
function past() {
  try {
    return JSON.parse(execFileSync("git", ["show", "f88bf207^:tokens/tokens.json"], { cwd: REPO, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }));
  } catch {
    return null;
  }
}

test("real history: tokens before f88bf207 fail under Increase Contrast", { skip: !past() && "full git history needed" }, () => {
  const slim = JSON.parse(JSON.stringify(pairs));
  slim.nontext[0].fg = slim.nontext[0].fg.filter((t) => t !== "icon.primary"); // icon.primary did not exist yet
  const problems = evaluate(past(), slim, baseline).filter((p) => /stroke\.control on surface\.page \(high\)/.test(p));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /fell to 1\.07:1 from 2\.68:1/);
});
