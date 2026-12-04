"use strict";

// The Guide switch in App/Session.swift and the merge gate's anchor replay pass in
// scripts/build/local-build.sh must agree. Guides offered needs the anchor pass on; a parked
// Guide needs it off. One switch moving without the other is an error, not a preference.

const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const assert = require("node:assert/strict");

const ROOT = path.resolve(__dirname, "../..");
const SESSION = "parentodo-ios/Parentodo/Sources/App/Session.swift";
const BUILD = "scripts/build/local-build.sh";
const SESSION_LINE = /^[ \t]*guideAvailability:[ \t]*\.(offered|parked)[ \t]*,?[ \t]*$/gm;
const BUILD_LINE = /^[ \t]*GATE_ANCHOR_REPLAY_PASS=(on|off)[ \t]*$/gm;

function values(text, pattern) {
  if (typeof text !== "string") return null;
  return [...text.matchAll(pattern)].map((match) => match[1]);
}

function classify(sessionText, buildText) {
  const availability = values(sessionText, SESSION_LINE);
  const anchorPass = values(buildText, BUILD_LINE);
  if (availability === null) return { ok: false, error: `${SESSION} is missing or unreadable` };
  if (availability.length !== 1) {
    return { ok: false, error: `${SESSION} must hold one guideAvailability line, found ${availability.length}` };
  }
  if (anchorPass === null) return { ok: false, error: `${BUILD} is missing or unreadable` };
  if (anchorPass.length !== 1) {
    return { ok: false, error: `${BUILD} must hold one GATE_ANCHOR_REPLAY_PASS line, found ${anchorPass.length}` };
  }
  const pair = `${availability[0]}+${anchorPass[0]}`;
  if (pair !== "offered+on" && pair !== "parked+off") {
    return {
      ok: false,
      error: `${SESSION} is ${availability[0]} but ${BUILD} sets GATE_ANCHOR_REPLAY_PASS=${anchorPass[0]}`,
    };
  }
  return { ok: true, pair };
}

function read(relative) {
  try {
    return fs.readFileSync(path.join(ROOT, relative), "utf8");
  } catch {
    return null;
  }
}

test("Guides offered with the anchor replay pass on is consistent", () => {
  const result = classify("            guideAvailability: .offered\n", "GATE_ANCHOR_REPLAY_PASS=on\n");
  assert.deepEqual(result, { ok: true, pair: "offered+on" });
});

test("a parked Guide with the anchor replay pass off is consistent", () => {
  const result = classify("            guideAvailability: .parked\n", "GATE_ANCHOR_REPLAY_PASS=off\n");
  assert.deepEqual(result, { ok: true, pair: "parked+off" });
});

test("Guides offered with the anchor replay pass off fails", () => {
  const result = classify("            guideAvailability: .offered\n", "GATE_ANCHOR_REPLAY_PASS=off\n");
  assert.equal(result.ok, false);
  assert.match(result.error, /is offered.*GATE_ANCHOR_REPLAY_PASS=off/);
});

test("a parked Guide with the anchor replay pass on fails", () => {
  const result = classify("            guideAvailability: .parked\n", "GATE_ANCHOR_REPLAY_PASS=on\n");
  assert.equal(result.ok, false);
  assert.match(result.error, /is parked.*GATE_ANCHOR_REPLAY_PASS=on/);
});

test("a missing or unreadable Guide switch line fails", () => {
  assert.equal(classify(null, "GATE_ANCHOR_REPLAY_PASS=off\n").ok, false);
  assert.equal(classify("let guideAvailability = .parked\n", "GATE_ANCHOR_REPLAY_PASS=off\n").ok, false);
  assert.match(classify("\n", "GATE_ANCHOR_REPLAY_PASS=off\n").error, /must hold one guideAvailability line/);
});

test("a missing or unreadable anchor replay switch line fails", () => {
  assert.equal(classify("guideAvailability: .parked\n", null).ok, false);
  assert.equal(classify("guideAvailability: .parked\n", "GATE_ANCHOR_REPLAY_PASS=${X}\n").ok, false);
  assert.match(classify("guideAvailability: .parked\n", "\n").error, /must hold one GATE_ANCHOR_REPLAY_PASS line/);
});

test("a switch value that appears twice fails", () => {
  const twiceGuide = "guideAvailability: .parked\n    guideAvailability: .parked\n";
  assert.match(classify(twiceGuide, "GATE_ANCHOR_REPLAY_PASS=off\n").error, /found 2/);
  const twiceBuild = "GATE_ANCHOR_REPLAY_PASS=off\nGATE_ANCHOR_REPLAY_PASS=off\n";
  assert.match(classify("guideAvailability: .parked\n", twiceBuild).error, /found 2/);
});

test("the checked-in switches are one consistent pair", () => {
  const result = classify(read(SESSION), read(BUILD));
  assert.equal(result.ok, true, result.error);
});
