#!/usr/bin/env node
"use strict";
// Small single-report guards that stop a repeated agent mistake. Each rule prints "<ID>: <what> at <file:line>. Fix: <fix>."
//   node scripts/verify/check-repo-guards.js [--staged|--all]
// FN_OTEL_PIN            functions/package.json keeps @opentelemetry/api at exact 1.9.0
// EMULATOR_PORT_LITERAL  emulator host and ports live only in EmulatorEndpoints.swift
// DISPLAY_NAME           every localized CFBundleDisplayName equals project.yml (Siri matches the app by that name)
// FONT_REGISTERED        every bundled font file is in Info.plist UIAppFonts, and every UIAppFonts entry exists
// TOOL_WORDS             orca/omo/omx/omc (agent-tool names) do not leak into scripts or AGENTS/CLAUDE docs
// TEST_REFERENCE         "-only-testing:Target/Class/method" in docs and skills names a test that exists
// RULES_LATEST_TODAY     firestore.rules bounds occurred_on at today in UTC+14 (request.time + 14 h); the rules suite
//                        can prove the accept side only from 10:00 to 24:00 UTC, so this pins it at every hour
const fs = require("node:fs");
const path = require("node:path");
const { REPO_ROOT, parseMode, listFiles, readFile } = require("./lib/repo-files");

const SOURCES = "parentodo-ios/Parentodo/Sources/";
const ENDPOINTS = "parentodo-ios/Parentodo/Sources/Models/EmulatorEndpoints.swift";
const PROJECT_YML = "parentodo-ios/project.yml";
const INFO_PLIST = "parentodo-ios/Parentodo/Resources/Info.plist";
const FONT_DIR = "parentodo-ios/Parentodo/Resources/Fonts/";
const RULES_FILE = "parentodo-ios/firestore.rules";
const LATEST_TODAY_FUNCTION = "civilDateNotAfterLatestToday";
const LATEST_TODAY_BOUND = "request.time + duration.value(14, 'h')";

const TOOL_WORDS = /\b(orca|omo|omx|omc)\b|\.omos?\//i;
// A line that names a tool directory because a walker must skip it, not because the repo depends on the tool.
const TOOL_WORDS_ALLOW = [
  { file: /^scripts\/verify\/check-modularity\.js$/, re: /"\.om[cx]"/, reason: "IGNORED_DIRECTORIES: the walker must skip tool state folders" },
  { file: /^scripts\/verify\/(check-modularity\.test|check-repo-guards(\.test)?)\.js$/, re: /./, reason: "tests and this checker name the words they ban" },
  { file: /^scripts\/review\/review-receipt-identity\.test\.js$/, re: /omo-native-code-reviewer/, reason: "a free-text reviewer name that really sits in old receipts; the test proves record refuses it" },
];
const TOOL_WORDS_SCOPE = /^scripts\/|(^|\/)(AGENTS|CLAUDE)\.md$/;
const REF_SCOPE = /^(AGENTS|CLAUDE)\.md$|\/(AGENTS|CLAUDE)\.md$|^docs\/policies\/|^\.agents\/skills\/(verify-|local-|formal-|jpark)/;
const REF_SELF = /^scripts\/verify\/check-repo-guards(\.test)?\.js$/;

function lineOf(text, index) {
  return text.slice(0, index).split("\n").length;
}

function otelPin(ctx) {
  const rel = "functions/package.json";
  const text = ctx.read(rel);
  if (text === null) return [];
  const at = text.indexOf('"@opentelemetry/api"');
  const version = (JSON.parse(text).dependencies || {})["@opentelemetry/api"];
  if (version === "1.9.0") return [];
  return [`FN_OTEL_PIN: @opentelemetry/api is '${version}', not exact 1.9.0 at ${rel}:${at < 0 ? 1 : lineOf(text, at)}. Fix: set "@opentelemetry/api": "1.9.0" without ^ or ~, then run: cd functions && npm install`];
}

function emulatorLiterals(ctx) {
  const out = [];
  for (const rel of ctx.files) {
    if (!rel.startsWith(SOURCES) || !rel.endsWith(".swift") || rel === ENDPOINTS) continue;
    const text = ctx.read(rel);
    if (text === null) continue;
    text.split("\n").forEach((line, i) => {
      if (/^\s*\/\//.test(line)) return;
      const m = /\b(9099|8080|5001|9199)\b|"127\.0\.0\.1"|"localhost"/.exec(line);
      if (m) out.push(`EMULATOR_PORT_LITERAL: emulator address ${m[0]} written in code at ${rel}:${i + 1}. Fix: use EmulatorEndpoints.host and EmulatorEndpoints.*Port, so a second worktree's port offset still works`);
    });
  }
  return out;
}

function displayName(ctx) {
  const yml = ctx.read(PROJECT_YML);
  if (yml === null) return [];
  const m = /INFOPLIST_KEY_CFBundleDisplayName:\s*"([^"]+)"/.exec(yml);
  if (!m) return [];
  const out = [];
  for (const rel of ctx.files.filter((f) => /^parentodo-ios\/Parentodo\/Resources\/[^/]+\.lproj\/InfoPlist\.strings$/.test(f))) {
    const text = ctx.read(rel);
    const n = text && /"CFBundleDisplayName"\s*=\s*"([^"]*)"/.exec(text);
    if (n && n[1] !== m[1]) {
      out.push(`DISPLAY_NAME: ${rel} names the app '${n[1]}' but ${PROJECT_YML} says '${m[1]}' at ${rel}:${lineOf(text, n.index)}. Fix: use '${m[1]}' in every language; Siri matches the app by this name`);
    }
  }
  return out;
}

function fonts(ctx) {
  const plist = ctx.read(INFO_PLIST);
  if (plist === null) return [];
  const block = /<key>UIAppFonts<\/key>\s*<array>([\s\S]*?)<\/array>/.exec(plist);
  const listed = block ? [...block[1].matchAll(/<string>([^<]+)<\/string>/g)].map((x) => x[1]) : [];
  const onDisk = ctx.files.filter((f) => f.startsWith(FONT_DIR) && /\.(ttf|otf)$/i.test(f)).map((f) => path.basename(f));
  const out = [];
  for (const f of onDisk) if (!listed.includes(f)) out.push(`FONT_REGISTERED: font ${f} is bundled but not in UIAppFonts at ${INFO_PLIST}:1. Fix: add <string>${f}</string> to UIAppFonts, or UIFont silently falls back to the system font`);
  for (const f of listed) if (!onDisk.includes(f)) out.push(`FONT_REGISTERED: UIAppFonts lists ${f}, which is not in ${FONT_DIR} at ${INFO_PLIST}:1. Fix: add the file or remove the entry`);
  return out;
}

function toolWords(ctx) {
  const out = [];
  for (const rel of ctx.files) {
    if (!TOOL_WORDS_SCOPE.test(rel)) continue;
    const text = ctx.read(rel);
    if (text === null) continue;
    text.split("\n").forEach((line, i) => {
      // Remove only the allowed part, so a banned word elsewhere on the same line still counts.
      const rest = TOOL_WORDS_ALLOW.reduce((s, a) => (a.file.test(rel) ? s.replace(new RegExp(a.re.source, a.re.flags.replace("g", "") + "g"), " ") : s), line);
      if (!TOOL_WORDS.test(rest)) return;
      out.push(`TOOL_WORDS: '${TOOL_WORDS.exec(rest)[0]}' names an agent tool at ${rel}:${i + 1}. Fix: scripts and AGENTS/CLAUDE docs stay agent-neutral; say what the step does, not which tool does it`);
    });
  }
  return out;
}

function testReferences(ctx) {
  const testFiles = { ParentodoTests: [], ParentodoUITests: [] };
  for (const f of ctx.files) {
    for (const t of Object.keys(testFiles)) if (f.startsWith(`parentodo-ios/${t}/`) && f.endsWith(".swift")) testFiles[t].push(f);
  }
  const bodies = {};
  const body = (t) => (bodies[t] ??= testFiles[t].map((f) => ctx.read(f) || "").join("\n"));
  const out = [];
  for (const rel of ctx.files) {
    if (!REF_SCOPE.test(rel) || REF_SELF.test(rel) || !/\.(md|sh|js)$/.test(rel)) continue;
    const text = ctx.read(rel);
    if (text === null || !text.includes("-only-testing:")) continue;
    for (const m of text.matchAll(/-only-testing:(ParentodoTests|ParentodoUITests)\/([A-Za-z0-9_]+)(?:\/([A-Za-z0-9_]+))?/g)) {
      const [, target, cls, method] = m;
      const src = body(target);
      const line = lineOf(text, m.index);
      if (!new RegExp(`\\b(class|struct|actor|enum|extension)\\s+${cls}\\b`).test(src)) {
        out.push(`TEST_REFERENCE: ${cls} is not a test type in ${target} at ${rel}:${line}. Fix: name a test that exists (the class or file was renamed or deleted)`);
      } else if (method && !new RegExp(`\\bfunc\\s+${method}\\b`).test(src)) {
        out.push(`TEST_REFERENCE: ${cls}/${method} does not exist in ${target} at ${rel}:${line}. Fix: name a test function that exists`);
      }
    }
  }
  return out;
}

function functionBody(text, name) {
  const start = new RegExp(`\\bfunction\\s+${name}\\s*\\(`).exec(text);
  if (!start) return null;
  const open = text.indexOf("{", start.index);
  let depth = 0;
  for (let i = open; open >= 0 && i < text.length; i++) {
    if (text[i] === "{") depth++;
    else if (text[i] === "}" && --depth === 0) return { at: start.index, body: text.slice(open + 1, i) };
  }
  return null;
}

function latestToday(ctx) {
  const text = ctx.read(RULES_FILE);
  if (text === null) return [];
  const found = functionBody(text, LATEST_TODAY_FUNCTION);
  const fix = `Fix: bound occurred_on with "let latest = ${LATEST_TODAY_BOUND};" inside ${LATEST_TODAY_FUNCTION} and compare against latest only. Rules do not know the device zone, so today in UTC+14 is the latest legal date; +0 h refuses a morning completion in Korea, and more than +14 h lets a future date through (Q-06, SR-090)`;
  if (!found) return [`RULES_LATEST_TODAY: ${LATEST_TODAY_FUNCTION} is missing at ${RULES_FILE}:1. ${fix}`];
  const flat = found.body.replace(/\s+/g, "");
  const timeReads = flat.split("request.time").length - 1;
  if (flat.includes(`letlatest=${LATEST_TODAY_BOUND.replace(/\s+/g, "")};`) && timeReads === 1) return [];
  return [`RULES_LATEST_TODAY: ${LATEST_TODAY_FUNCTION} does not bound the date at exactly ${LATEST_TODAY_BOUND} at ${RULES_FILE}:${lineOf(text, found.at)}. ${fix}`];
}

const RULES = [otelPin, emulatorLiterals, displayName, fonts, toolWords, testReferences, latestToday];

function run(ctx) {
  return RULES.flatMap((rule) => rule(ctx));
}

function main(argv, root = REPO_ROOT) {
  const mode = parseMode(argv);
  // Rules compare files with each other (fonts vs plist, class vs doc), so they always see the whole tree;
  // --staged only decides whether the check has anything to say about this commit; content then comes from the index.
  const files = listFiles("all", root);
  if (mode === "staged" && listFiles("staged", root).length === 0) return 0;
  const problems = run({ files, read: (rel) => readFile(mode, rel, root) });
  for (const p of problems) console.error(p);
  return problems.length ? 1 : 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { main, run, otelPin, emulatorLiterals, displayName, fonts, toolWords, testReferences, latestToday };
