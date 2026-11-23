#!/usr/bin/env node
// GUIDE_RULES (seam GS10 of the M-GUIDE design): the grammar of the bundled Guide rules, and the rules list the
// calendar oracle reads.
//
//   node scripts/tools/gen-guide-rules.mjs --check            refuse any rule outside the grammar; exit 1 on a finding
//   node scripts/tools/gen-guide-rules.mjs --report           the check, then per rule the anchors that reach it
//   node scripts/tools/gen-guide-rules.mjs --out <file>       the check, then write the rules as JSON to <file>
//   --dir <folder>                                            another bundle folder (tests); default: the app bundle
//
// The grammar is what the oracle defines (design section 3.1) plus the owner decisions of 2026-11-22: calendar
// gregorian; distance in year, month, weekOfYear, day; target null or one of day 1-31, weekOfMonth 1-5 (a month
// target is invalid); duration null, early, mid, late, or year, month, weekOfYear, day with a total above zero
// (weekOfMonth in a duration is refused); a school_entry_date Guide has school_system. Two shapes the code still gets
// wrong are refused while they are reachable: a year+month distance on an anchor that can be Feb 29 (F1, Swift
// clamps twice; remove after GS3) and a weekOfMonth target whose base day can fall inside the week (F11; remove
// after GS4).
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
export const BUNDLE_DIR = "parentodo-ios/Parentodo/Resources/guides";
const ANCHOR_KINDS = new Set(["birth_date", "due_date", "school_entry_date"]);
const BIRTH_KINDS = new Set(["birth_date", "due_date"]);
const RULE_KEYS = new Set(["calendar", "distance", "target", "window_duration"]);
const COMPONENT_KEYS = new Set(["year", "month", "weekOfYear", "day"]);
const PORTIONS = new Set(["early", "mid", "late"]);
const isObject = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
const daysIn = (month) => [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1];

function lineOf(text, needle) {
  const at = text.indexOf(needle);
  return at < 0 ? 1 : text.slice(0, at).split("\n").length;
}

function componentFindings(value, where, extraFix) {
  const out = [];
  for (const [key, amount] of Object.entries(value)) {
    if (key === "weekOfMonth") out.push([`${where} uses weekOfMonth`, "a week in a duration or distance is weekOfYear (7 days); weekOfMonth is refused there (owner decision 2026-11-22)"]);
    else if (!COMPONENT_KEYS.has(key)) out.push([`${where} has unknown key ${JSON.stringify(key)}`, `use only year, month, weekOfYear, day${extraFix}`]);
    else if (!Number.isInteger(amount)) out.push([`${where}.${key} is ${JSON.stringify(amount)}, not a whole number`, "write a whole number"]);
  }
  return out;
}

export function ruleFindings(rule) {
  if (!isObject(rule)) return [["schedule_rule is missing", "give the item a schedule_rule object"]];
  const out = [];
  for (const key of Object.keys(rule)) {
    if (!RULE_KEYS.has(key)) out.push([`schedule_rule has unknown key ${JSON.stringify(key)}`, "use only calendar, distance, target, window_duration"]);
  }
  if (rule.calendar !== "gregorian") out.push([`calendar is ${JSON.stringify(rule.calendar)}`, "set calendar to \"gregorian\", the only calendar the resolvers define"]);
  if (!isObject(rule.distance)) out.push(["distance is not an object", "write distance as an object such as {\"month\": 2} ({} for none)"]);
  else out.push(...componentFindings(rule.distance, "distance", ""));

  const target = rule.target ?? null;
  if (target !== null) {
    if (!isObject(target)) out.push(["target is not an object or null", "write target as null, {\"day\": N} or {\"weekOfMonth\": N}"]);
    else {
      const keys = Object.keys(target);
      for (const key of keys) {
        if (key === "month") out.push(["target has month", "a month target is invalid (owner decision 2026-11-22); move the month into distance and keep only day or weekOfMonth"]);
        else if (key === "weekday") out.push(["target has weekday", "the resolvers do not define a weekday target; use day or weekOfMonth"]);
        else if (key !== "day" && key !== "weekOfMonth") out.push([`target has unknown key ${JSON.stringify(key)}`, "use only day or weekOfMonth"]);
      }
      if (keys.length === 0) out.push(["target is an empty object", "write target as null"]);
      if ("day" in target && "weekOfMonth" in target) out.push(["target has both day and weekOfMonth", "keep one of them"]);
      if ("day" in target && !(Number.isInteger(target.day) && target.day >= 1 && target.day <= 31)) out.push([`target.day is ${JSON.stringify(target.day)}`, "use a day from 1 to 31"]);
      if ("weekOfMonth" in target && !(Number.isInteger(target.weekOfMonth) && target.weekOfMonth >= 1 && target.weekOfMonth <= 5)) out.push([`target.weekOfMonth is ${JSON.stringify(target.weekOfMonth)}`, "use a week from 1 to 5"]);
    }
  }

  const duration = rule.window_duration ?? null;
  if (duration !== null && !PORTIONS.has(duration)) {
    if (!isObject(duration)) out.push([`window_duration is ${JSON.stringify(duration)}`, "use null, \"early\", \"mid\", \"late\" or an object such as {\"day\": 7}"]);
    else {
      out.push(...componentFindings(duration, "window_duration", ""));
      const amounts = Object.entries(duration).filter(([key]) => COMPONENT_KEYS.has(key)).map(([, amount]) => amount);
      if (amounts.some((amount) => Number.isInteger(amount) && amount < 0)) out.push(["window_duration has a negative part", "a duration is a length: write every part as 0 or more"]);
      else if (!amounts.some((amount) => Number.isInteger(amount) && amount > 0)) out.push(["window_duration is zero or less", "write a positive length, or null for a one-day window"]);
    }
  }
  return out;
}

// What a rule's base day (anchor + distance) can be, from the Guide's anchor kind. Reachability is decided by the
// kind and the school entry day (design section 3.1).
export function reach(guide, rule) {
  const distance = isObject(rule?.distance) ? rule.distance : {};
  const school = guide.anchor_type === "school_entry_date" ? guide.school_system : null;
  const anchorDays = school ? [school.entry_day] : "any";
  const canBeFeb29 = BIRTH_KINDS.has(guide.anchor_type) || (school?.entry_month === 2 && school?.entry_day === 29);
  const yearAndMonth = (distance.year ?? 0) !== 0 && (distance.month ?? 0) !== 0;
  // A base on day 1 is never strictly inside a week of the month: week 1 starts on day 1, week 2 or later after it.
  const baseAlwaysDayOne = school?.entry_day === 1 && !distance.weekOfYear && !distance.day;
  return {
    anchor_kind: guide.anchor_type,
    anchor_days: anchorDays,
    f1_double_clamp: canBeFeb29 && yearAndMonth,
    f11_week_jump: Number.isInteger(rule?.target?.weekOfMonth) && !baseAlwaysDayOne,
  };
}

export function guideFindings(file, guide, text = "") {
  const out = [];
  const at = (needle) => `${BUNDLE_DIR}/${file}:${lineOf(text, needle)}`;
  const add = (where, [what, fix]) => out.push(`GUIDE_RULES: ${what} at ${where}. Fix: ${fix}.`);
  if (!isObject(guide)) return [`GUIDE_RULES: the file is not a Guide object at ${BUNDLE_DIR}/${file}:1. Fix: restore the Guide JSON.`];
  if (guide.id !== path.basename(file, ".json")) add(at('"id"'), [`Guide id ${JSON.stringify(guide.id)} differs from the file name`, `set id to "${path.basename(file, ".json")}" or rename the file`]);
  if (!ANCHOR_KINDS.has(guide.anchor_type)) add(at('"anchor_type"'), [`anchor_type is ${JSON.stringify(guide.anchor_type)}`, "use birth_date, due_date or school_entry_date"]);
  if (guide.anchor_type === "school_entry_date") {
    const school = guide.school_system;
    if (!isObject(school)) {
      add(at('"anchor_type"'), ["a school_entry_date Guide has no school_system", "add school_system with entry_month, entry_day and birth_year_offset; without it the apps fall back to a default school"]);
    } else {
      const monthOk = Number.isInteger(school.entry_month) && school.entry_month >= 1 && school.entry_month <= 12;
      if (!monthOk) add(at('"school_system"'), [`school_system.entry_month is ${JSON.stringify(school.entry_month)}`, "use a month from 1 to 12"]);
      if (!(Number.isInteger(school.entry_day) && school.entry_day >= 1 && (!monthOk || school.entry_day <= daysIn(school.entry_month)))) {
        add(at('"school_system"'), [`school_system.entry_day is ${JSON.stringify(school.entry_day)}`, "use a day that exists in entry_month"]);
      }
      if (!(Number.isInteger(school.birth_year_offset) && school.birth_year_offset >= 0)) add(at('"school_system"'), [`school_system.birth_year_offset is ${JSON.stringify(school.birth_year_offset)}`, "use a whole number of years, 0 or more"]);
    }
  }
  if (!Array.isArray(guide.items) || guide.items.length === 0) {
    add(at('"items"'), ["the Guide has no items", "add at least one item"]);
    return out;
  }
  const seen = new Set();
  guide.items.forEach((item, index) => {
    const id = item?.id;
    const where = at(typeof id === "string" ? `"id": ${JSON.stringify(id)}` : '"items"');
    const name = typeof id === "string" ? `item ${id}` : `item #${index + 1}`;
    if (typeof id !== "string" || !id || id.includes("/")) add(where, [`${name} has id ${JSON.stringify(id)}`, "give every item a non-empty id without \"/\" (Todo ids are <subscription>__<item>)"]);
    else if (seen.has(id)) add(where, [`item id ${id} appears twice`, "give every item of a Guide its own id; one Todo exists per (subscription, item)"]);
    seen.add(id);
    for (const finding of ruleFindings(item?.schedule_rule)) add(where, [`${name}: ${finding[0]}`, finding[1]]);
    if (!isObject(item?.schedule_rule)) return;
    const reached = reach(guide, item.schedule_rule);
    if (reached.f1_double_clamp) add(where, [`${name}: a year+month distance on an anchor that can be Feb 29 reaches finding F1 (iOS clamps twice)`, "split the distance into months only, or land seam GS3 first and then remove this refusal from scripts/tools/gen-guide-rules.mjs"]);
    if (reached.f11_week_jump) add(where, [`${name}: a weekOfMonth target whose base day can fall inside the week reaches finding F11 (both resolvers jump about four weeks)`, "use a day target, or land seam GS4 first and then remove this refusal from scripts/tools/gen-guide-rules.mjs"]);
  });
  return out;
}

export function loadBundle(dir = path.join(ROOT, BUNDLE_DIR)) {
  const guides = [];
  const findings = [];
  const files = fs.readdirSync(dir).filter((name) => name.endsWith(".json")).sort();
  if (files.length === 0) findings.push(`GUIDE_RULES: no Guide file found at ${BUNDLE_DIR}:1. Fix: run from the repo, or pass --dir with the bundle folder.`);
  for (const file of files) {
    const text = fs.readFileSync(path.join(dir, file), "utf8");
    let guide;
    try {
      guide = JSON.parse(text);
    } catch (error) {
      findings.push(`GUIDE_RULES: the file is not valid JSON (${error.message}) at ${BUNDLE_DIR}/${file}:1. Fix: correct the JSON syntax.`);
      continue;
    }
    findings.push(...guideFindings(file, guide, text));
    guides.push(guide);
  }
  return { guides, findings };
}

export function guideRules(guides) {
  return guides.flatMap((guide) => (guide.items || []).map((item) => ({
    guide_id: guide.id,
    item_id: item.id,
    anchor_kind: guide.anchor_type,
    school_system: guide.anchor_type === "school_entry_date" ? guide.school_system : null,
    schedule_rule: item.schedule_rule,
    reach: reach(guide, item.schedule_rule),
  })));
}

function main(argv) {
  const args = [...argv];
  const take = (flag) => {
    const at = args.indexOf(flag);
    if (at < 0) return null;
    const [, value] = args.splice(at, 2);
    if (!value) throw new Error(`${flag} needs a value`);
    return value;
  };
  let dir;
  let out;
  try {
    dir = take("--dir");
    out = take("--out");
  } catch (error) {
    console.error(`usage: gen-guide-rules.mjs --check | --report | --out <file> [--dir <folder>] (${error.message})`);
    return 2;
  }
  const mode = out ? "--out" : args.shift();
  if (!["--check", "--report", "--out"].includes(mode) || args.length) {
    console.error("usage: gen-guide-rules.mjs --check | --report | --out <file> [--dir <folder>]");
    return 2;
  }
  const { guides, findings } = loadBundle(dir ? path.resolve(dir) : undefined);
  if (findings.length) {
    for (const line of findings) console.log(line);
    return 1;
  }
  const rules = guideRules(guides);
  if (mode === "--out") fs.writeFileSync(out, `${JSON.stringify(rules, null, 2)}\n`);
  if (mode === "--report") {
    for (const rule of rules) {
      const days = rule.reach.anchor_days === "any" ? "any day" : `entry day ${rule.reach.anchor_days.join(",")}`;
      console.log(`${rule.guide_id}/${rule.item_id}\t${rule.anchor_kind}\t${days}\t${JSON.stringify(rule.schedule_rule)}`);
    }
  }
  console.log(`GUIDE_RULES: ok, ${guides.length} Guides, ${rules.length} rules`);
  return 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
