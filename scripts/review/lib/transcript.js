#!/usr/bin/env node
"use strict";
// Claude Code writes a subagent transcript to <config>/projects/<cwd-slug>/<parent-session>/subagents/agent-<id>.jsonl,
// next to agent-<id>.meta.json, where <config> is CLAUDE_CONFIG_DIR or ~/.claude.
const fs = require("fs");
const os = require("os");
const path = require("path");
const crypto = require("crypto");

const sha256 = (buf) => crypto.createHash("sha256").update(buf).digest("hex");
const fail = (msg, code = 1) => { process.stderr.write(msg + "\n"); process.exit(code); };

function locate(id) {
  if (!/^[A-Za-z0-9_-]+$/.test(id)) fail(`attacker id "${id}" has characters a transcript name cannot have`);
  const root = path.join(process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), ".claude"), "projects");
  const found = [];
  for (const project of fs.existsSync(root) ? fs.readdirSync(root) : []) {
    const projectDir = path.join(root, project);
    if (!fs.statSync(projectDir).isDirectory()) continue;
    for (const session of fs.readdirSync(projectDir)) {
      const file = path.join(projectDir, session, "subagents", `agent-${id}.jsonl`);
      if (fs.existsSync(file)) found.push(file);
    }
  }
  return { root, found };
}

function promptText(message) {
  const content = message && message.content;
  if (typeof content === "string") return content;
  return Array.isArray(content) ? content.filter((p) => p && p.type === "text").map((p) => p.text).join("\n") : "";
}

// A harness may wrap the prompt and indent every line of it (Code Mode does both).
function briefBlock(first, brief, file) {
  const text = fs.readFileSync(brief, "utf8");
  const marker = `prereview-brief: ${sha256(Buffer.from(text, "utf8"))}`;
  const lines = first.split("\n");
  const at = lines.findIndex((line) => line.trim() === marker);
  if (at < 0) fail(`the first prompt in ${file} has no line "${marker}", so it did not get the standard brief`);
  const prefix = lines[at].slice(0, lines[at].indexOf(marker));
  let next = at + 1;
  while (next < lines.length && lines[next].trim() === "") next += 1;
  for (const want of text.replace(/^\n+|\s+$/g, "").split("\n")) {
    const got = lines[next];
    const same = got !== undefined && (want.trim() === "" ? got.trim() === "" : got.trimEnd() === (prefix + want).trimEnd());
    if (!same) fail(`the first prompt in ${file} names the brief digest but not its text, so the brief was replaced`);
    next += 1;
  }
  return { lines, prefix, next };
}

function readTranscript(id, given) {
  let file = given;
  if (!file) {
    const { root, found } = locate(id);
    if (found.length === 0) fail(`no transcript agent-${id}.jsonl under ${root}/*/*/subagents`);
    if (found.length > 1) fail(`${found.length} transcripts named agent-${id}.jsonl under ${root}: ${found.join(", ")}`);
    file = found[0];
  }
  const buf = fs.readFileSync(file);
  const entries = [];
  let sidechain = false;
  for (const [index, raw] of buf.toString("utf8").split("\n").entries()) {
    if (!raw.trim()) continue;
    let entry;
    try { entry = JSON.parse(raw); } catch { fail(`${file}:${index + 1} is not JSON`); }
    if (entry.agentId !== undefined && entry.agentId !== id) fail(`${file}:${index + 1} belongs to agent ${entry.agentId}, not ${id}`);
    if (entry.isSidechain === true) sidechain = true;
    entries.push({ raw, entry });
  }
  if (!sidechain) fail(`${file} is not a subagent transcript (no isSidechain line)`);
  const first = entries.findIndex(({ entry }) => entry.type === "user");
  if (first < 0) fail(`${file} has no prompt`);
  return { file, buf, entries, first };
}

function find(id, head, brief, given) {
  const { file, buf, entries, first } = readTranscript(id, given);
  const prompt = promptText(entries[first].entry.message);
  briefBlock(prompt, brief, file);
  if (!prompt.includes(head)) fail(`the first prompt in ${file} does not name head ${head}`);
  let model = "unknown";
  try { model = JSON.parse(fs.readFileSync(file.replace(/\.jsonl$/, ".meta.json"), "utf8")).pickedEffortModel || "unknown"; } catch {}
  process.stdout.write(`${sha256(buf)} ${buf.length} ${String(model).replace(/\s+/g, "_")} ${file}\n`);
}

const closingText = (entry) => {
  const text = promptText(entry.message);
  return text.trim() ? text.replace(/\n*$/, "\n") : "";
};
const isClosing = (entry) => entry.type === "assistant" && entry.message && entry.message.stop_reason === "end_turn" && closingText(entry) !== "";

// Claude Code can write an empty end_turn entry before the real closing message.
function closingEntry(entries, file) {
  const found = entries.filter(({ entry }) => isClosing(entry)).pop();
  if (!found) fail(`${file} has no closing message (no assistant entry that ended its turn with text)`);
  return found;
}

function closing(id, given) {
  const { file, entries } = readTranscript(id, given);
  process.stdout.write(closingText(closingEntry(entries, file).entry));
}

// A message that reaches a subagent mid-run has one of three shapes: a user entry with text that is not a runtime note
// (isMeta), an isMeta user entry that starts "The user sent a new message", or an attachment entry of type
// queued_command.
function isLaterMessage(entry) {
  if (entry.type === "attachment") return Boolean(entry.attachment && entry.attachment.type === "queued_command");
  if (entry.type !== "user") return false;
  const text = promptText(entry.message);
  return entry.isMeta === true ? text.trimStart().startsWith("The user sent a new message") : text.trim() !== "";
}

function attackBlockLines(verdictFile, head, range) {
  const verdict = fs.readFileSync(verdictFile, "utf8");
  return [`Head: ${head}`, `attack-verdict: ${sha256(Buffer.from(verdict, "utf8"))}`, `Range: ${range}`, ...verdict.replace(/^\n+|\s+$/g, "").split("\n")].filter((line) => line.trim() !== "");
}

function attackPromptRule(prompt, brief, verdict, head, range, file) {
  const { lines, prefix, next } = briefBlock(prompt, brief, file);
  const rest = lines.slice(next).filter((line) => line.trim() !== "");
  const wanted = attackBlockLines(verdict, head, range);
  if (!wanted.every((want, index) => rest[index] !== undefined && rest[index].trimEnd() === prefix + want)) {
    fail(`the first prompt in ${file} has no attack block for head ${head} and range ${range} after the brief (the output of "prereview-brief --head ${head}", unchanged)`);
  }
  if (rest.length > wanted.length) fail(`the first prompt in ${file} holds text after the attack block ("${rest[wanted.length].trim().slice(0, 80)}"), so the attacker got more than the standard prompt`);
}

function attackProof(id, head, range, brief, verdict, extractOut, closingOut, given) {
  const { file, entries, first } = readTranscript(id, given);
  attackPromptRule(promptText(entries[first].entry.message), brief, verdict, head, range, file);
  if (entries.slice(first + 1).some(({ entry }) => isLaterMessage(entry))) fail(`agent:claude:${id} received a later message after the brief`);
  const last = closingEntry(entries, file);
  fs.writeFileSync(extractOut, `${entries[first].raw}\n${last.raw}\n`);
  fs.writeFileSync(closingOut, closingText(last.entry));
  process.stdout.write(`${file}\n`);
}

function checkProof(extract, id, head, range, brief, verdict, copy) {
  const rows = fs.readFileSync(extract, "utf8").split("\n").filter((line) => line.trim());
  if (rows.length !== 2) fail(`the attack proof ${extract} is not two transcript entries`);
  let prompt, last;
  try { [prompt, last] = rows.map((row) => JSON.parse(row)); } catch { fail(`the attack proof ${extract} is not JSON lines`); }
  for (const entry of [prompt, last]) {
    if (entry.agentId !== id || entry.isSidechain !== true) fail(`the attack proof ${extract} holds an entry that is not subagent ${id}'s`);
  }
  if (prompt.type !== "user") fail(`the attack proof ${extract} does not start with the attacker's prompt`);
  attackPromptRule(promptText(prompt.message), brief, verdict, head, range, extract);
  if (!isClosing(last) || closingText(last) !== fs.readFileSync(copy, "utf8")) fail(`the closing entry in the attack proof ${extract} does not hold the stored review ${copy}`);
}

function prefix(id, bytes, sum) {
  const { found } = locate(id);
  if (found.length === 0) process.exit(3);
  for (const file of found) {
    const buf = fs.readFileSync(file);
    if (buf.length < Number(bytes) || sha256(buf.subarray(0, Number(bytes))) !== sum) {
      fail(`${file} no longer starts with the transcript that was recorded (${bytes} bytes, sha256 ${sum})`);
    }
  }
}

function readFile(session, target) {
  let files = [];
  if (session.includes("/")) files = fs.existsSync(session) ? [session] : [];
  else {
    if (!/^[A-Za-z0-9_-]+$/.test(session)) fail("session id " + session + " has characters a transcript name cannot have");
    const root = path.join(process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), ".claude"), "projects");
    for (const project of fs.existsSync(root) ? fs.readdirSync(root) : []) {
      const file = path.join(root, project, session + ".jsonl");
      if (fs.existsSync(file)) files.push(file);
    }
  }
  if (files.length === 0) process.exit(3);
  for (const file of files) {
    for (const raw of fs.readFileSync(file, "utf8").split("\n")) {
      if (!raw.includes(target)) continue;
      let entry;
      try { entry = JSON.parse(raw); } catch { continue; }
      const parts = entry.type === "assistant" && entry.isSidechain !== true && entry.message && Array.isArray(entry.message.content) ? entry.message.content : [];
      if (parts.some((p) => p && p.type === "tool_use" && p.name === "Read" && p.input && p.input.file_path === target)) process.exit(0);
    }
  }
  fail(files.join(", ") + " holds no Read of " + target);
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === "find" && (args.length === 3 || args.length === 4)) find(...args);
else if (cmd === "prefix" && args.length === 3) prefix(...args);
else if (cmd === "closing" && (args.length === 1 || args.length === 2)) closing(...args);
else if (cmd === "attack-proof" && (args.length === 7 || args.length === 8)) attackProof(...args);
else if (cmd === "check-proof" && args.length === 7) checkProof(...args);
else if (cmd === "read-file" && args.length === 2) readFile(...args);
else fail("usage: transcript.js find <id> <head> <brief> [<transcript>] | prefix <id> <bytes> <sha256> | read-file <session-id|jsonl> <path> | closing <id> [<transcript>] | attack-proof <id> <head> <range> <brief> <verdict> <extract out> <closing out> [<transcript>] | check-proof <extract> <id> <head> <range> <brief> <verdict> <closing copy>", 2);
