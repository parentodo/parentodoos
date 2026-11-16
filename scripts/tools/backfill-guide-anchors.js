#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const {
  accessToken, documentsBase, listDocuments, listFamilies, parseArgs,
} = require("./delete-activity-collection");
const {
  MIGRATION_ID: INCLUSIVE_WINDOW_END_MIGRATION_ID, fromFields, patchDocument, relativePath,
} = require("./migrate-inclusive-window-end");
const { civilNoon, isStrictCivilDate, resolveWindow } = require("../../functions/src/lifecycle-dates");
const { relativeOffsetComponents } = require("../../functions/src/lifecycle");

const MIGRATION_ID = "adr-0002-guide-anchor-backfill";
const GUIDES_DIR = path.join(__dirname, "../../parentodo-ios/Parentodo/Resources/guides");
const YEAR_SPAN = 30;
const SAMPLE_LIMIT = 20;

function bundledSchoolSystems(dir = GUIDES_DIR) {
  const systems = new Map();
  for (const name of fs.readdirSync(dir).filter((file) => file.endsWith(".json"))) {
    const guide = JSON.parse(fs.readFileSync(path.join(dir, name), "utf8"));
    if (guide.anchor_type === "school_entry_date" && guide.school_system) systems.set(guide.id, guide.school_system);
  }
  return systems;
}

function entryDate(year, system) {
  return `${String(year).padStart(4, "0")}-${String(system.entry_month).padStart(2, "0")}-${String(system.entry_day).padStart(2, "0")}`;
}

function deriveSchoolEntryAnchor(todos, system) {
  const evidence = todos.filter((todo) => todo.status === "pending"
    && todo.shift_intent?.kind !== "pinned"
    && todo.anchor_ref?.kind === "school_entry_date"
    && todo.schedule_rule
    && isStrictCivilDate(todo.window_start)
    && isStrictCivilDate(todo.window_end));
  if (evidence.length === 0) return { kind: "noPendingTodo" };
  const years = evidence.map((todo) => Number(todo.window_start.slice(0, 4)));
  const matches = [];
  for (let year = Math.min(...years) - YEAR_SPAN; year <= Math.max(...years) + YEAR_SPAN; year += 1) {
    const anchor = civilNoon(entryDate(year, system));
    const reproduces = evidence.every((todo) => {
      const window = resolveWindow(anchor, todo.schedule_rule, relativeOffsetComponents(todo));
      return window.window_start === todo.window_start && window.window_end === todo.window_end;
    });
    if (reproduces) matches.push(year);
  }
  if (matches.length !== 1) return { kind: "conflict" };
  const [year] = matches;
  return {
    kind: "anchor",
    anchor: { kind: "school_entry_date", date: entryDate(year, system), school_system: system, entry_year: year },
  };
}

function classifySubscription(subscription, todos, schoolSystems) {
  if (subscription.anchor_ref?.kind !== "school_entry_date") return { kind: "notSchoolEntry" };
  if (subscription.anchor || subscription.anchor_backfill) return { kind: "alreadyAnchored" };
  const system = schoolSystems.get(subscription.guide_id);
  if (!system) return { kind: "unknownSchoolSystem" };
  return deriveSchoolEntryAnchor(todos, system);
}

// The ADR 0001 migration records each --apply run under runs/ and stores the failure, if any, as error.
async function missingPrerequisite(fetchImpl, base, token) {
  const runs = `migrations/${INCLUSIVE_WINDOW_END_MIGRATION_ID}/runs`;
  const completed = (await listDocuments(fetchImpl, base, runs, token))
    .some((document) => fromFields(document.fields || {}).error == null);
  if (completed) return null;
  return `no completed run in ${runs}: run scripts/tools/migrate-inclusive-window-end.js --apply first, `
    + "or the derived anchors are fitted to exclusive window ends";
}

async function run(options, fetchImpl = fetch, token = accessToken(options.emulator), now = new Date(), schoolSystems = bundledSchoolSystems()) {
  const base = documentsBase(options);
  const prerequisite = await missingPrerequisite(fetchImpl, base, token);
  if (options.apply && prerequisite) return { applied: false, refused: prerequisite };
  const counts = { notSchoolEntry: 0, alreadyAnchored: 0, unknownSchoolSystem: 0, noPendingTodo: 0, anchor: 0, conflict: 0 };
  const samples = { anchor: [], conflict: [] };
  for (const familyId of await listFamilies(fetchImpl, base, token)) {
    const family = `family/${encodeURIComponent(familyId)}`;
    const subscriptions = await listDocuments(fetchImpl, base, `${family}/guideSubscriptions`, token);
    if (subscriptions.length === 0) continue;
    const todosBySubscription = new Map();
    for (const document of await listDocuments(fetchImpl, base, `${family}/todos`, token)) {
      const todo = fromFields(document.fields);
      if (!todosBySubscription.has(todo.subscription_id)) todosBySubscription.set(todo.subscription_id, []);
      todosBySubscription.get(todo.subscription_id).push(todo);
    }
    for (const document of subscriptions) {
      const docPath = relativePath(document.name);
      const result = classifySubscription(
        fromFields(document.fields), todosBySubscription.get(docPath.split("/").pop()) || [], schoolSystems,
      );
      counts[result.kind] += 1;
      if (samples[result.kind] && samples[result.kind].length < SAMPLE_LIMIT) {
        samples[result.kind].push({ path: docPath, anchor: result.anchor });
      }
      if (!options.apply || !["anchor", "conflict"].includes(result.kind)) continue;
      const fields = result.kind === "anchor" ? { anchor: result.anchor } : { anchor_backfill: "conflict" };
      await patchDocument(fetchImpl, base, token, docPath, { ...fields, updated_at: now },
        ["currentDocument.updateTime", document.updateTime]);
    }
  }
  if (options.apply) {
    await patchDocument(fetchImpl, base, token, `migrations/${MIGRATION_ID}`,
      { ran_at: now, counts, database: options.emulator ? "(default)" : options.database });
  }
  return { applied: options.apply, counts, samples, warning: prerequisite };
}

function formatReport(options, report) {
  const target = `project=${options.project} database=${options.emulator ? "(default) emulator" : options.database}`;
  if (report.refused) return [`REFUSED (nothing is written): ${report.refused}`, target].join("\n");
  const lines = [report.applied ? "APPLY (anchors and conflict markers are written)" : "DRY RUN (nothing is written)"];
  if (report.warning) lines.push(`WARNING: ${report.warning}`);
  lines.push(target);
  for (const [kind, count] of Object.entries(report.counts)) lines.push(`${kind}\t${count}`);
  for (const [kind, rows] of Object.entries(report.samples)) {
    for (const row of rows) lines.push(`${kind}\t${row.path}${row.anchor ? `\t${row.anchor.date}` : ""}`);
  }
  if (!report.applied) lines.push("rerun with --apply to write the anchors and conflict markers");
  return lines.join("\n");
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  if (options.help) {
    console.log("usage: node scripts/tools/backfill-guide-anchors.js [--dry-run] [--apply] [--project ID] [--database NAME] [--emulator[=HOST:PORT]]");
    return 0;
  }
  const report = await run(options);
  console.log(formatReport(options, report));
  return report.refused ? 1 : 0;
}

if (require.main === module) {
  main().then(
    (code) => { process.exitCode = code; },
    (error) => { console.error(error.message); process.exitCode = 1; },
  );
}

module.exports = { MIGRATION_ID, bundledSchoolSystems, deriveSchoolEntryAnchor, formatReport, run };
