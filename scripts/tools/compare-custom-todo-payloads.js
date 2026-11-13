#!/usr/bin/env node
// Equivalence harness: runs the server window resolver and diffs it against the client Todo
// document builder output (produced by ParentodoTests/CustomTodoPayloadEquivalenceTests).
// Usage: node scripts/tools/compare-custom-todo-payloads.js --client <output.json> [--drop-key <key>]
"use strict";

const fs = require("node:fs");
const { resolveCustomWindow } = require("../../functions/src/lifecycle-selection");
const { digest } = require("../../functions/src/lifecycle-operations");

const NOW = new Date("2026-11-07T12:00:00.000Z");
const SERVER_TIMESTAMP = "<serverTimestamp>";
const SORT_ORDER = 9007199254740991;

const FIXTURES = [
  {
    name: "today-family",
    operationId: "operation-eq-1",
    title: "Custom todo",
    subjectKind: "family",
    subjectMemberId: null,
    selection: { kind: "today" },
    today: "2026-11-07",
    firstWeekday: 1,
    dueAt: null,
  },
  {
    name: "this-week-member",
    operationId: "operation-eq-2",
    title: "Week todo",
    subjectKind: "member",
    subjectMemberId: "child-1",
    selection: { kind: "thisWeek" },
    today: "2026-11-07",
    firstWeekday: 2,
    dueAt: null,
  },
  {
    name: "month-date-due",
    operationId: "operation-eq-3",
    title: "Month todo",
    subjectKind: "family",
    subjectMemberId: null,
    selection: { kind: "month", year: 2026, month: 11, portion: "date", day: 21 },
    today: "2026-11-07",
    firstWeekday: 1,
    dueAt: "2026-11-21T00:00:00.000Z",
  },
];

function customTodoId(operationId, subjectMemberId) {
  return `custom-${digest({ operationId, subjectMemberId }).slice(0, 40)}`;
}

function expectedDocument(fixture, actorMemberId = "parent-1") {
  const dueAt = fixture.dueAt == null ? null : new Date(fixture.dueAt).toISOString();
  const window = resolveCustomWindow({
    selection: fixture.selection,
    today: fixture.today,
    firstWeekday: fixture.firstWeekday,
    windowStart: null,
    windowEnd: null,
    precision: null,
    hasDueAt: dueAt != null,
    now: NOW,
  });
  return {
    todoId: customTodoId(fixture.operationId, fixture.subjectMemberId),
    values: {
      title: fixture.title.trim(),
      guide_id: null,
      source_guide_id: null,
      source_guide_item_id: null,
      subscription_id: null,
      guide_version: null,
      subject_kind: fixture.subjectKind,
      subject_member_id: fixture.subjectMemberId,
      anchor_ref: null,
      anchor_offset: null,
      schedule_rule: null,
      shift_intent: {
        kind: "pinned",
        start: window.window_start,
        end: window.window_end,
        precision: window.precision,
      },
      sort_order: SORT_ORDER,
      window_start: window.window_start,
      window_end: window.window_end,
      precision: window.precision,
      due_at: dueAt,
      status: "pending",
      memo: null,
      completed_at: null,
      completed_by: null,
      archived_at: null,
      archived_by: null,
      deleted_at: null,
      pending_purge_at: null,
      previous_status: null,
      task_type: null,
      created_at: SERVER_TIMESTAMP,
      updated_at: SERVER_TIMESTAMP,
      updated_by: actorMemberId,
    },
  };
}

function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonical(value[key])]));
  }
  return value;
}

function compareDocuments(expected, actual) {
  const differences = [];
  const expectedKeys = Object.keys(expected).sort();
  const actualKeys = Object.keys(actual).sort();
  for (const key of expectedKeys.filter((key) => !actualKeys.includes(key))) {
    differences.push(`missing key: ${key}`);
  }
  for (const key of actualKeys.filter((key) => !expectedKeys.includes(key))) {
    differences.push(`unexpected key: ${key}`);
  }
  for (const key of expectedKeys.filter((key) => actualKeys.includes(key))) {
    const left = JSON.stringify(canonical(expected[key]));
    const right = JSON.stringify(canonical(actual[key]));
    if (left !== right) differences.push(`${key}: server ${left} != client ${right}`);
  }
  return differences;
}

function compareClientOutput(client, { dropKey = null } = {}) {
  if (!client || !Array.isArray(client.fixtures)) {
    return { differences: ["client output has no fixtures array"], compared: 0 };
  }
  const byName = new Map(client.fixtures.map((fixture) => [fixture.name, fixture]));
  const differences = [];
  for (const fixture of FIXTURES) {
    const actualFixture = byName.get(fixture.name);
    if (!actualFixture) {
      differences.push(`${fixture.name}: missing client fixture`);
      continue;
    }
    const expected = expectedDocument(fixture);
    if (actualFixture.todoId !== expected.todoId) {
      differences.push(`${fixture.name}.todoId: server ${expected.todoId} != client ${actualFixture.todoId}`);
    }
    const actualValues = { ...(actualFixture.values || {}) };
    if (dropKey) delete actualValues[dropKey];
    for (const difference of compareDocuments(expected.values, actualValues)) {
      differences.push(`${fixture.name}: ${difference}`);
    }
  }
  for (const name of byName.keys()) {
    if (!FIXTURES.some((fixture) => fixture.name === name)) differences.push(`${name}: unexpected client fixture`);
  }
  return { differences, compared: FIXTURES.length };
}

function parseArguments(argv) {
  const options = { client: null, dropKey: null };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--client") options.client = argv[++index];
    else if (arg === "--drop-key") options.dropKey = argv[++index];
    else if (arg === "--help") options.help = true;
    else throw new Error(`unknown argument: ${arg}`);
  }
  return options;
}

function parseClientPayload(text) {
  const marker = "CUSTOM_TODO_EQUIVALENCE_OUTPUT ";
  const markerIndex = text.lastIndexOf(marker);
  if (markerIndex < 0) return JSON.parse(text);
  const line = text.slice(markerIndex + marker.length).split("\n")[0];
  return JSON.parse(line);
}

function main(argv) {
  const options = parseArguments(argv);
  if (options.help || !options.client) {
    console.error("usage: node scripts/tools/compare-custom-todo-payloads.js --client <output.json|test.log> [--drop-key <key>]");
    process.exitCode = 2;
    return;
  }
  const client = parseClientPayload(fs.readFileSync(options.client, "utf8"));
  const { differences, compared } = compareClientOutput(client, options);
  if (differences.length > 0) {
    for (const difference of differences) console.error(`✗ ${difference}`);
    console.error(`custom Todo payload equivalence failed: ${differences.length} difference(s)`);
    process.exitCode = 1;
    return;
  }
  console.log(`custom Todo payload equivalence passed: ${compared} fixtures`);
}

if (require.main === module) main(process.argv.slice(2));

module.exports = {
  FIXTURES,
  SERVER_TIMESTAMP,
  SORT_ORDER,
  customTodoId,
  expectedDocument,
  compareDocuments,
  compareClientOutput,
  canonical,
  parseArguments,
  parseClientPayload,
  main,
};
