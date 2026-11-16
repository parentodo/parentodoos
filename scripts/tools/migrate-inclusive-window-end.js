#!/usr/bin/env node
"use strict";

const {
  accessToken, documentsBase, listDocuments, listFamilies, parseArgs,
} = require("./delete-activity-collection");
const { randomBytes } = require("crypto");
const { classifyGuideWindowEnd } = require("../../functions/src/guide-window-end");
const { toDate } = require("../../functions/src/lifecycle-retention");

const MIGRATION_ID = "adr-0001-inclusive-window-end";
const SAMPLE_LIMIT = 20;
const WRITES_PER_RECORD_CHUNK = 400;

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

function isSkippablePatchFailure(status, body) {
  if (status === 404 || status === 412) return true;
  if (status !== 400) return false;
  try {
    return JSON.parse(body).error?.status === "FAILED_PRECONDITION";
  } catch {
    return false;
  }
}

async function patchDocument(fetchImpl, base, token, path, fields, precondition = null) {
  const query = Object.keys(fields).map((key) => `updateMask.fieldPaths=${encodeURIComponent(key)}`);
  if (precondition) query.push(`${precondition[0]}=${encodeURIComponent(precondition[1])}`);
  const response = await fetchImpl(`${base}/${path}?${query.join("&")}`, {
    method: "PATCH",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify({ fields: Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, toValue(v)])) }),
  });
  if (response.ok) return;
  const body = await response.text();
  throw Object.assign(new Error(`patch ${path}: HTTP ${response.status} ${body}`), {
    skippable: isSkippablePatchFailure(response.status, body),
  });
}

// The anchor the server resolved before ADR 0002, which produced the windows this migration classifies.
function legacyMemberAnchorDate(member, kind, memberId) {
  const anchors = Array.isArray(member.anchors) ? member.anchors : [];
  const row = anchors.find((anchor) => anchor && anchor.kind === kind && (!anchor.member_id || anchor.member_id === memberId));
  const explicit = row ? toDate(row.date) : null;
  if (kind === "birth_date") return toDate(member.birth_date) || explicit;
  if (explicit) return explicit;
  if (kind === "due_date") return toDate(member.birth_date);
  if (kind === "school_entry_date") {
    const birthDate = toDate(member.birth_date);
    return toDate(member.school_entry_date)
      || (birthDate && new Date(Date.UTC(birthDate.getUTCFullYear() + 7, 2, 1, 12)));
  }
  return null;
}

function anchorDateFor(todo, members) {
  const memberId = todo.anchor_ref?.owner_member_id || todo.anchor_ref?.member_id;
  const member = memberId && members.get(memberId);
  return member ? legacyMemberAnchorDate(member, todo.anchor_ref.kind, memberId) : null;
}

async function migrateFamilies(options, fetchImpl, base, token, now, report) {
  for (const familyId of await listFamilies(fetchImpl, base, token)) {
    const familyPath = `family/${encodeURIComponent(familyId)}`;
    const members = new Map((await listDocuments(fetchImpl, base, `${familyPath}/members`, token))
      .map((document) => [document.name.split("/").pop(), fromFields(document.fields)]));
    for (const document of await listDocuments(fetchImpl, base, `${familyPath}/todos`, token)) {
      const todo = fromFields(document.fields);
      const result = classifyGuideWindowEnd(todo, anchorDateFor(todo, members));
      report.counts[result.kind] += 1;
      const path = relativePath(document.name);
      if (report.samples[result.kind] && report.samples[result.kind].length < SAMPLE_LIMIT) {
        report.samples[result.kind].push({ path, window_start: todo.window_start, window_end: todo.window_end, fields: result.fields });
      }
      if (!options.apply || result.kind !== "exclusive") continue;
      try {
        await patchDocument(fetchImpl, base, token, path, { ...result.fields, updated_at: now, updated_by: "system" },
          ["currentDocument.updateTime", document.updateTime]);
      } catch (error) {
        if (!error.skippable) throw error;
        report.skipped.push(path);
        continue;
      }
      report.writes.push({ path, old_window_end: todo.window_end, new_window_end: result.fields.window_end });
    }
  }
}

async function writeRunRecord(options, fetchImpl, base, token, now, report, failure) {
  const runPath = `migrations/${MIGRATION_ID}/runs/${report.runId}`;
  const created = ["currentDocument.exists", "false"];
  const chunkCount = Math.ceil(report.writes.length / WRITES_PER_RECORD_CHUNK);
  for (let index = 0; index < chunkCount; index += 1) {
    const entries = report.writes.slice(index * WRITES_PER_RECORD_CHUNK, (index + 1) * WRITES_PER_RECORD_CHUNK);
    await patchDocument(fetchImpl, base, token, `${runPath}/writes/${String(index).padStart(4, "0")}`, { entries }, created);
  }
  await patchDocument(fetchImpl, base, token, runPath, {
    ran_at: now,
    database: options.emulator ? "(default)" : options.database,
    counts: report.counts,
    skipped: report.skipped,
    write_chunks: chunkCount,
    error: failure ? failure.message : null,
  }, created);
}

// Each --apply run gets its own record under runs/, with the path and old and new
// window_end of every Todo it wrote, so a rollback never has to guess from content.
async function run(options, fetchImpl = fetch, token = accessToken(options.emulator), now = new Date()) {
  const base = documentsBase(options);
  const report = {
    applied: options.apply,
    runId: options.apply ? `${now.toISOString().replace(/[-:.]/g, "")}-${randomBytes(4).toString("hex")}` : null,
    counts: { notGuide: 0, notComponent: 0, emptyWindow: 0, pinned: 0, inclusive: 0, exclusive: 0, unmatched: 0 },
    samples: { pinned: [], exclusive: [], unmatched: [] },
    skipped: [],
    writes: [],
  };
  let failure = null;
  try {
    await migrateFamilies(options, fetchImpl, base, token, now, report);
  } catch (error) {
    failure = error;
  }
  if (options.apply) {
    try {
      await writeRunRecord(options, fetchImpl, base, token, now, report, failure);
    } catch (recordError) {
      if (!failure) throw recordError;
      failure.message += `; run record ${report.runId} not written: ${recordError.message}`;
    }
  }
  if (failure) throw failure;
  return report;
}

function formatReport(options, report) {
  const lines = [report.applied ? "APPLY (exclusive ends are rewritten)" : "DRY RUN (nothing is written)"];
  lines.push(`project=${options.project} database=${options.emulator ? "(default) emulator" : options.database}`);
  for (const [kind, count] of Object.entries(report.counts)) lines.push(`${kind}\t${count}`);
  for (const [kind, rows] of Object.entries(report.samples)) {
    for (const row of rows) lines.push(`${kind}\t${row.path}\t${row.window_start}..${row.window_end}${row.fields ? ` -> ${row.fields.window_end}` : ""}`);
  }
  for (const path of report.skipped) lines.push(`skipped (changed or deleted during the run)\t${path}`);
  if (report.applied) lines.push(`run record: migrations/${MIGRATION_ID}/runs/${report.runId} (${report.writes.length} writes)`);
  else lines.push("rerun with --apply to rewrite the exclusive ends; pinned and unmatched rows are never written");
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

module.exports = { MIGRATION_ID, formatReport, fromFields, patchDocument, relativePath, run, toValue };
