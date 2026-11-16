#!/usr/bin/env node
"use strict";

// ADR 0001 stored-window migration: moves exclusive Guide window ends back one day.
// Default is a dry run that only classifies documents.
//
//   node scripts/tools/migrate-inclusive-window-end.js [--dry-run] [--apply] [--database NAME]
//   node scripts/tools/migrate-inclusive-window-end.js --emulator

const {
  accessToken, documentsBase, listDocuments, listFamilies, parseArgs,
} = require("./delete-activity-collection");
const { classifyGuideWindowEnd } = require("../../functions/src/guide-window-end");

const MIGRATION_ID = "adr-0001-inclusive-window-end";
const SAMPLE_LIMIT = 20;

function fromValue(value = {}) {
  if ("stringValue" in value) return value.stringValue;
  if ("integerValue" in value) return Number(value.integerValue);
  if ("doubleValue" in value) return value.doubleValue;
  if ("booleanValue" in value) return value.booleanValue;
  if ("nullValue" in value) return null;
  if ("timestampValue" in value) return value.timestampValue;
  if ("mapValue" in value) return fromFields(value.mapValue.fields || {});
  if ("arrayValue" in value) return (value.arrayValue.values || []).map(fromValue);
  return undefined;
}

function fromFields(fields = {}) {
  return Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, fromValue(value)]));
}

function toValue(value) {
  if (value === null || value === undefined) return { nullValue: null };
  if (typeof value === "string") return { stringValue: value };
  if (typeof value === "boolean") return { booleanValue: value };
  if (typeof value === "number") return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
  if (value instanceof Date) return { timestampValue: value.toISOString() };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(toValue) } };
  return { mapValue: { fields: Object.fromEntries(Object.entries(value).map(([k, v]) => [k, toValue(v)])) } };
}

function relativePath(name) {
  return name.split("/documents/").pop();
}

async function patchDocument(fetchImpl, base, token, path, fields, updateTime) {
  const mask = Object.keys(fields).map((key) => `updateMask.fieldPaths=${encodeURIComponent(key)}`);
  if (updateTime) mask.push(`currentDocument.updateTime=${encodeURIComponent(updateTime)}`);
  const response = await fetchImpl(`${base}/${path}?${mask.join("&")}`, {
    method: "PATCH",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify({ fields: Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, toValue(v)])) }),
  });
  if (!response.ok) throw new Error(`patch ${path}: HTTP ${response.status} ${await response.text()}`);
}

async function run(options, fetchImpl = fetch, token = accessToken(options.emulator), now = new Date()) {
  const base = documentsBase(options);
  const counts = { notGuide: 0, notComponent: 0, inclusive: 0, exclusive: 0, unmatched: 0 };
  const samples = { exclusive: [], unmatched: [] };
  for (const familyId of await listFamilies(fetchImpl, base, token)) {
    const todos = await listDocuments(fetchImpl, base, `family/${encodeURIComponent(familyId)}/todos`, token);
    for (const document of todos) {
      const todo = fromFields(document.fields);
      const result = classifyGuideWindowEnd(todo);
      counts[result.kind] += 1;
      const path = relativePath(document.name);
      if (samples[result.kind] && samples[result.kind].length < SAMPLE_LIMIT) {
        samples[result.kind].push({ path, window_start: todo.window_start, window_end: todo.window_end, fields: result.fields });
      }
      if (options.apply && result.kind === "exclusive") {
        await patchDocument(fetchImpl, base, token, path,
          { ...result.fields, updated_at: now, updated_by: "system" }, document.updateTime);
      }
    }
  }
  if (options.apply) {
    await patchDocument(fetchImpl, base, token, `migrations/${MIGRATION_ID}`,
      { ran_at: now, counts, database: options.emulator ? "(default)" : options.database });
  }
  return { applied: options.apply, counts, samples };
}

function formatReport(options, report) {
  const lines = [report.applied ? "APPLY (exclusive ends are rewritten)" : "DRY RUN (nothing is written)"];
  lines.push(`project=${options.project} database=${options.emulator ? "(default) emulator" : options.database}`);
  for (const [kind, count] of Object.entries(report.counts)) lines.push(`${kind}\t${count}`);
  for (const [kind, rows] of Object.entries(report.samples)) {
    for (const row of rows) lines.push(`${kind}\t${row.path}\t${row.window_start}..${row.window_end}${row.fields ? ` -> ${row.fields.window_end}` : ""}`);
  }
  if (!report.applied) lines.push("rerun with --apply to rewrite the exclusive ends; unmatched rows are never written");
  return lines.join("\n");
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  if (options.help) {
    console.log("usage: node scripts/tools/migrate-inclusive-window-end.js [--dry-run] [--apply] [--project ID] [--database NAME] [--emulator[=HOST:PORT]]");
    return 0;
  }
  console.log(formatReport(options, await run(options)));
  return 0;
}

if (require.main === module) {
  main().then(
    (code) => { process.exitCode = code; },
    (error) => { console.error(error.message); process.exitCode = 1; },
  );
}

module.exports = { MIGRATION_ID, formatReport, fromFields, run, toValue };
