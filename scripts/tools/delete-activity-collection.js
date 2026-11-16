#!/usr/bin/env node
"use strict";

// Deletes the retired `family/{familyId}/activities/{activityId}` collection.
// Default is a dry run that only counts documents.
//
//   node scripts/tools/delete-activity-collection.js [--dry-run] [--apply]
//   node scripts/tools/delete-activity-collection.js --emulator
//
// Auth: gcloud auth print-access-token. REST is used because firebase-admin is
// not installed at the repo root (AGENTS.md, "Firestore 데이터 직접 조회").

const { execFileSync } = require("child_process");

const DEFAULT_PROJECT = "parentodo-4e4c6";
const DEFAULT_DATABASE = "parentodo-dev";
const DEFAULT_EMULATOR = "127.0.0.1:8080";
const PAGE_SIZE = 300;

function parseArgs(argv = []) {
  const options = {
    apply: false,
    help: false,
    project: process.env.GCLOUD_PROJECT || DEFAULT_PROJECT,
    database: DEFAULT_DATABASE,
    emulator: null,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--apply") options.apply = true;
    else if (arg === "--dry-run") options.apply = false;
    else if (arg === "--help" || arg === "-h") options.help = true;
    else if (arg === "--emulator") options.emulator = DEFAULT_EMULATOR;
    else if (arg === "--project") options.project = argv[++index];
    else if (arg === "--database") options.database = argv[++index];
    else if (arg.startsWith("--emulator=")) options.emulator = arg.slice("--emulator=".length);
    else throw new Error(`unknown argument: ${arg}`);
  }
  if (options.project == null) throw new Error("--project requires a value");
  if (options.database == null) throw new Error("--database requires a value");
  return options;
}

function documentsBase({ project, database, emulator }) {
  if (emulator) {
    // The emulator rejects named-database paths, so it is always (default).
    return `http://${emulator}/v1/projects/${project}/databases/(default)/documents`;
  }
  return `https://firestore.googleapis.com/v1/projects/${project}/databases/${database}/documents`;
}

function accessToken(emulator) {
  if (emulator) return "owner";
  return execFileSync("gcloud", ["auth", "print-access-token"], { encoding: "utf8" }).trim();
}

function pagedUrl(base, path, pageToken) {
  const query = pageToken ? `?pageSize=${PAGE_SIZE}&pageToken=${encodeURIComponent(pageToken)}` : `?pageSize=${PAGE_SIZE}`;
  return `${base}/${path}${query}`;
}

async function listDocuments(fetchImpl, base, path, token) {
  const documents = [];
  let pageToken = null;
  do {
    const response = await fetchImpl(pagedUrl(base, path, pageToken), {
      headers: { authorization: `Bearer ${token}` },
    });
    if (response.status === 404) break;
    if (!response.ok) throw new Error(`list ${path}: HTTP ${response.status} ${await response.text()}`);
    const body = await response.json();
    documents.push(...(body.documents || []));
    pageToken = body.nextPageToken || null;
  } while (pageToken);
  return documents;
}

async function listFamilies(fetchImpl, base, token) {
  const documents = await listDocuments(fetchImpl, base, "family", token);
  return documents.map((document) => document.name.split("/").pop());
}

async function listActivities(fetchImpl, base, token, familyId) {
  return listDocuments(fetchImpl, base, `family/${encodeURIComponent(familyId)}/activities`, token);
}

async function deleteDocument(fetchImpl, base, token, name) {
  const response = await fetchImpl(`${base}/${name.split("/documents/").pop()}`, {
    method: "DELETE",
    headers: { authorization: `Bearer ${token}` },
  });
  if (!response.ok && response.status !== 404) {
    throw new Error(`delete ${name}: HTTP ${response.status} ${await response.text()}`);
  }
}

async function run(options, fetchImpl = fetch, token = accessToken(options.emulator)) {
  const base = documentsBase(options);
  const families = await listFamilies(fetchImpl, base, token);
  const report = { families: [], total: 0, applied: options.apply };
  for (const familyId of families) {
    const activities = await listActivities(fetchImpl, base, token, familyId);
    report.families.push({ familyId, count: activities.length });
    report.total += activities.length;
    if (options.apply) {
      for (const document of activities) await deleteDocument(fetchImpl, base, token, document.name);
    }
  }
  return report;
}

function formatReport(options, report) {
  const lines = [];
  lines.push(report.applied ? "APPLY (documents are deleted)" : "DRY RUN (no documents are deleted)");
  lines.push(`project=${options.project} database=${options.emulator ? "(default) emulator" : options.database}`);
  for (const family of report.families) {
    lines.push(`family/${family.familyId}\t${family.count} activity documents`);
  }
  lines.push(`families scanned: ${report.families.length}`);
  lines.push(`total activity documents: ${report.total}`);
  if (!report.applied) lines.push("rerun with --apply to delete them");
  return lines.join("\n");
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  if (options.help) {
    console.log("usage: node scripts/tools/delete-activity-collection.js [--dry-run] [--apply] [--project ID] [--database NAME] [--emulator[=HOST:PORT]]");
    return 0;
  }
  const report = await run(options);
  console.log(formatReport(options, report));
  return 0;
}

if (require.main === module) {
  main().then(
    (code) => { process.exitCode = code; },
    (error) => { console.error(error.message); process.exitCode = 1; },
  );
}

module.exports = {
  DEFAULT_DATABASE,
  DEFAULT_EMULATOR,
  DEFAULT_PROJECT,
  accessToken,
  documentsBase,
  formatReport,
  listActivities,
  listDocuments,
  listFamilies,
  parseArgs,
  run,
};
