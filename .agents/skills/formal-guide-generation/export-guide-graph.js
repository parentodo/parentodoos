// Converts the edge tuples GuideGraph.tla prints (one tuple per generated transition, duplicates allowed; the tuple
// layout is at the top of GuideGraph.tla) into the M-GUIDE graph fixtures the Node and Swift replays read, and checks
// the export before it writes anything (design-mguide-v2 7.1):
//   graph.json          the static facts and cfg constants from the header, TLC's counts, counts per action, outcome
//                       and code path, and the sha256 of both tables and of the Table rows
//   states.txt.deflate  raw DEFLATE of states.txt: line k is state k, "<scenario>|<state>"
//   edges.txt.deflate   raw DEFLATE of edges.txt: "<src> <act> <dev> <item> <kind> <anchor> <outcome> <shown> <dst>"
// State text (days count from 2031-01-01, day 0), space separated:
//   sub     "-" or "<a|u>,<anchor>,<version>,<g|->" (active or unsubscribed; g = a staged generation)
//   i1..i4  "x" (no document) or "<p|d|a>,<start>,<end>,<prev -|p|d|a>,<intent>,<rule>,<version>,<flags>,<by>,<rev>,<crev>"
//           intent - | r<months>:<days> | p<start>:<end>; flags: the letters of hidden h, ch c, pg g, trig t, or -;
//           by c (current), l (legacy), s (server)
//   op d1, op d2      "-" or "<q|k|r>,<anchor>,<c|l>,<bundle>,<-|m>" (queued, acknowledged, rejected; code anchor_mismatch)
//   cache d1, d2      "<n|a|u>,<anchor|->,<item numbers|->" (the subscription and the Todo ids the device last saw)
//   stage   "-" or one entry per item joined by ";": - | u<start>:<end>:<rule> | r<prev> | a
//   today, alerts     alerts "<d1>,<d2>", each "-" or the letters m (anchor_mismatch), o (date_out_of_range)
// The ghosts (pre, last, steps, shown, op.seen, op.tapToday) are not in a state. shown in an edge is the item numbers
// the screen counted on an ok Tap ("none" when empty) and "-" on every other step.
// Both tables are sorted by code point, so the same model gives the same bytes before compression.
// Checks: one printed tuple per transition TLC generated; one outcome and one successor per step from one state;
// every source state holds an edge for each action instance the cfg's Next enables there (enabledActions mirrors the
// guards of GuideGeneration.tla); a refused step changes nothing but the op and alerts it records; every day lies in
// 2031-2033; every field is inside its code.
//   node export-guide-graph.js <tlc.log> <out-dir> <cfg-name> <jar-sha256>
//   node export-guide-graph.js --coverage <graph-dir>    every code path of PATHS has an edge in some cfg
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");
const readline = require("node:readline");

const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const fail = (message) => { throw new Error(message); };

const ITEMS = ["i1", "i2", "i3", "i4"];
const DEVICES = ["d1", "d2"];
const CFGS = ["create", "resub", "upgrade"];
const LAST_DAY = 1094; // 2033-12-31
const STATE_LEN = 32;
const TUPLE_LEN = 1 + STATE_LEN + 7 + STATE_LEN;
const STATUS = ["none", "p", "d", "a"];
const ANCHOR = ["none", "B", "S0", "S1"];
const RULE = ["none", "RA", "RB", "RC", "RA2", "RD"];
const OUTCOMES = {
  Tap: ["ok", "anchor_mismatch"], Drain: ["ok", "anchor_mismatch", "not_queued"], Sync: ["ok"],
  CreateTrigger: ["ok", "hidden"], UserWrite: ["ok"], Purge: ["ok"], Unsubscribe: ["ok"],
  UpgradeCall: ["ok", "guide_upgrade_superseded", "subscription_inactive"], UpgradeInterrupted: ["ok"],
  UpgradeResume: ["ok", "guide_target_missing", "guide_upgrade_superseded", "subscription_inactive"],
  UpgradeRacing: ["ok"], DayPasses: ["ok"],
};
// A refused step writes nothing; anchor_mismatch records itself on the op (a drain) and in the device's alerts.
// guide_upgrade_superseded refuses a resume (the finalizer throws before any write), but a superseded UpgradeCall
// stages first (F10), so it is a refusal only on UpgradeResume.
const REFUSALS = new Set(["anchor_mismatch", "not_queued", "guide_target_missing", "subscription_inactive"]);
const isRefusal = (act, outcome) => REFUSALS.has(outcome) || (act === "UpgradeResume" && outcome === "guide_upgrade_superseded");

const digits = (code, radixes) => {
  const out = [];
  let rest = code;
  for (const radix of radixes) { out.push(rest % radix); rest = Math.floor(rest / radix); }
  out.push(rest);
  return out;
};
const pick = (list, index, what) => (index < list.length ? list[index] : fail(what + " code out of contract: " + index));
const maskItems = (mask) => ITEMS.filter((_, index) => mask & (1 << index));
const itemNumbers = (ids) => (ids.length ? ids.map((id) => id.slice(1)).join("") : "-");

// ---------------------------------------------------------------- integers -> state text
function todoText([flags, window, rest, pin]) {
  const [status, prev, kind, hidden, ch, pg, trig, by, exists] = digits(flags, [4, 4, 3, 2, 2, 2, 2, 4]);
  const [months, days, rule, version, rev, crev] = digits(rest, [8, 8, 6, 3, 64]);
  const [start, end] = digits(window, [1024]);
  const [pinStart, pinEnd] = digits(pin, [1024]);
  if (exists > 1 || flags < 0 || window < 0 || rest < 0 || pin < 0) fail("Todo out of contract: " + [flags, window, rest, pin]);
  if (!exists) {
    if (flags || window || rest || pin) fail("an absent Todo carries fields: " + [flags, window, rest, pin]);
    return "x";
  }
  if (!status || !rule || !by) fail("a Todo without status, rule or writer: " + [flags, window, rest, pin]);
  const intent = ["-", "r" + months + ":" + days, "p" + pinStart + ":" + pinEnd][kind];
  if (kind === undefined || (kind !== 1 && (months || days)) || (kind !== 2 && (pinStart || pinEnd))) {
    fail("Todo intent out of contract: " + [flags, window, rest, pin]);
  }
  const letters = ["h", "c", "g", "t"].filter((_, index) => [hidden, ch, pg, trig][index]).join("") || "-";
  return [STATUS[status], start, end, prev ? STATUS[prev] : "-", intent, pick(RULE, rule, "rule"), version, letters,
    pick(["none", "c", "l", "s"], by, "writer"), rev, crev].join(",");
}
function subText(code) {
  const [state, anchor, version, gen] = digits(code, [3, 4, 3]);
  if (gen > 1) fail("subscription out of contract: " + code);
  if (!state) { if (code) fail("an absent subscription carries fields: " + code); return "-"; }
  if (!anchor) fail("a subscription without anchor: " + code);
  return ["au"[state - 1], ANCHOR[anchor], version, gen ? "g" : "-"].join(",");
}
function opText(code) {
  const [state, anchor, client, bundle, refusal] = digits(code, [4, 4, 3, 3]);
  if (refusal > 1) fail("op out of contract: " + code);
  if (!state) { if (code) fail("an absent op carries fields: " + code); return "-"; }
  if (!anchor || !client || !bundle) fail("op out of contract: " + code);
  return ["qkr"[state - 1], ANCHOR[anchor], "cl"[client - 1], bundle, refusal ? "m" : "-"].join(",");
}
function cacheText(code) {
  const [state, anchor, mask] = digits(code, [3, 4]);
  if (mask > 15 || (state === 0) !== (anchor === 0)) fail("cache out of contract: " + code);
  return ["nau"[state], anchor ? ANCHOR[anchor] : "-", itemNumbers(maskItems(mask))].join(",");
}
function stageText(fields) {
  const [on, ...entries] = fields;
  if (on > 1) fail("stage out of contract: " + fields);
  const texts = [];
  for (let at = 0; at < 8; at += 2) {
    const [kind, rule, prev] = digits(entries[at], [4, 6]);
    const [start, end] = digits(entries[at + 1], [1024]);
    if (prev > 3) fail("stage entry out of contract: " + fields);
    if (kind === 0 && (entries[at] || entries[at + 1])) fail("an empty stage entry carries fields: " + fields);
    if (kind === 1 && (prev || !rule)) fail("an upd entry out of contract: " + fields);
    if (kind === 2 && (rule || entries[at + 1] || !prev)) fail("a rem entry out of contract: " + fields);
    if (kind === 3 && (entries[at] !== 3 || entries[at + 1])) fail("an add entry out of contract: " + fields);
    texts.push(["-", "u" + start + ":" + end + ":" + RULE[rule], "r" + STATUS[prev], "a"][kind]);
  }
  if (!on) { if (fields.some(Boolean)) fail("an empty stage carries entries: " + fields); return "-"; }
  return texts.join(";");
}
const alertText = (mask) => (["m", "o"].filter((_, index) => mask & (1 << index)).join("") || "-");
function stateText(fields) {
  if (fields.length !== STATE_LEN || !fields.every(Number.isInteger)) fail("state out of contract: " + fields);
  const todos = [0, 4, 8, 12].map((at) => todoText(fields.slice(at, at + 4)));
  const [sub, op1, op2, cache1, cache2] = fields.slice(16, 21);
  const [today, alerts] = fields.slice(30);
  if (alerts > 15) fail("alerts out of contract: " + alerts);
  return [subText(sub), ...todos, opText(op1), opText(op2), cacheText(cache1), cacheText(cache2),
    stageText(fields.slice(21, 30)), today, alertText(alerts & 3) + "," + alertText(alerts >> 2)].join(" ");
}

// ---------------------------------------------------------------- state text -> object (enabledActions, PATHS)
function parseState(text) {
  const parts = text.split(" ");
  if (parts.length !== 12) fail("state out of contract: " + text);
  const [sub, t1, t2, t3, t4, op1, op2, c1, c2, stage, today, alerts] = parts;
  const subParts = sub.split(",");
  const todos = Object.fromEntries([t1, t2, t3, t4].map((t, index) => {
    if (t === "x") return [ITEMS[index], null];
    const [status, start, end, prev, intent, rule, version, flags, by, rev, crev] = t.split(",");
    const kind = intent === "-" ? "none" : intent[0] === "r" ? "rel" : "pin";
    const [a, b] = kind === "none" ? [0, 0] : intent.slice(1).split(":").map(Number);
    return [ITEMS[index], { status, s: +start, e: +end, prev, intent: kind, off: kind === "rel" ? [a, b] : [0, 0],
      pin: kind === "pin" ? [a, b] : null, rule, version: +version, hidden: flags.includes("h"), ch: flags.includes("c"),
      pg: flags.includes("g"), trig: flags.includes("t"), by, rev: +rev, crev: +crev }];
  }));
  const opOf = (o) => {
    if (o === "-") return null;
    const [state, anchor, client, bundle, code] = o.split(",");
    return { state, anchor, client, bundle: +bundle, code };
  };
  const cacheOf = (c) => { const [state, anchor, ids] = c.split(","); return { state, anchor, ids }; };
  const days = [Number(today)];
  for (const t of Object.values(todos)) if (t) days.push(t.s, t.e, ...(t.pin || []));
  const entries = stage === "-" ? null : stage.split(";");
  for (const entry of entries || []) if (entry[0] === "u") days.push(...entry.slice(1).split(":").slice(0, 2).map(Number));
  return {
    sub: sub === "-" ? { state: "none", anchor: "none", version: 0, gen: false }
      : { state: subParts[0], anchor: subParts[1], version: +subParts[2], gen: subParts[3] === "g" },
    todos, op: { d1: opOf(op1), d2: opOf(op2) }, cache: { d1: cacheOf(c1), d2: cacheOf(c2) },
    stage: entries && Object.fromEntries(ITEMS.map((item, index) => [item, entries[index]])),
    today: Number(today), alerts, days,
  };
}

// ---------------------------------------------------------------- header
function ruleOf(text) {
  const rule = {};
  for (const pair of text.split(",")) {
    const [key, value] = pair.split(":");
    const parsed = value === "-" ? null : value.includes("=")
      ? Object.fromEntries(value.split("+").map((unit) => { const [u, n] = unit.split("="); return [u, Number(n)]; }))
      : value;
    rule[key === "duration" ? "window_duration" : key] = parsed;
  }
  return rule;
}
const sorted = (list) => [...list].sort();
function parseHeader(line) {
  const fields = {};
  for (const token of line.split(" ").slice(1)) {
    const at = token.indexOf("=");
    if (at < 1) fail("header token out of contract: " + token);
    fields[token.slice(0, at)] = token.slice(at + 1);
  }
  const listOf = (value) => (value ? sorted(value.split("+")) : []);
  const itemsOf = (value) => Object.fromEntries(value.split(",").map((pair) => pair.split(":")).sort());
  const table = fields.table.split(",").map((row) => row.split("/"))
    .map(([a, r, m, d, s, e]) => ({ key: [a, r, +m, +d], text: [a, r, m, d, s, e].join(" ") }))
    .sort((x, y) => (x.key[0] + x.key[1] < y.key[0] + y.key[1] ? -1 : x.key[0] + x.key[1] > y.key[0] + y.key[1] ? 1
      : x.key[2] - y.key[2] || x.key[3] - y.key[3])).map((row) => row.text);
  const header = {
    epoch: fields.epoch,
    items: { v1: itemsOf(fields.items1), v2: itemsOf(fields.items2) },
    anchors: Object.fromEntries(fields.anchors.split(",").map((a) => { const [name, date, day] = a.split(":"); return [name, { date, day: +day }]; })),
    rules: Object.fromEntries(fields.rules.split(";").map((r) => { const [name, text] = r.split("/"); return [name, ruleOf(text)]; })),
    portionRules: listOf(fields.portion),
    scenarios: Object.fromEntries(fields.scenarios.split(";").map((s) => {
      const [name, family, anchor, today, client, taps] = s.split(":");
      const tapAnchors = Object.fromEntries(taps.split("/").map((t) => t.split("=")).filter(([, a]) => a !== "-")
        .map(([d, a]) => [d, listOf(a)]));
      return [name, { family, anchor, today: +today, client, tapAnchors }];
    }).sort()),
    families: Object.fromEntries(fields.families.split(";").map((f) => {
      const [name, actions, userKinds, devices, bundles, maxSteps] = f.split(":");
      return [name, { actions: listOf(actions), userKinds: listOf(userKinds), devices: listOf(devices),
        bundles: listOf(bundles).map(Number), maxSteps: +maxSteps }];
    })),
    racingKinds: listOf(fields.racing),
    flags: Object.fromEntries(fields.flags.split(",").map((f) => { const [name, bit] = f.split(":"); return [name, bit === "1"]; })),
    table,
  };
  if (header.epoch !== "2031-01-01") fail("epoch out of contract: " + header.epoch);
  if (table.length !== new Set(table.map((row) => row.split(" ").slice(0, 4).join(" "))).size) fail("a Table row appears twice");
  for (const [name, { date, day }] of Object.entries(header.anchors)) {
    if ((Date.parse(date + "T00:00:00Z") - Date.parse("2031-01-01T00:00:00Z")) / 86400000 !== day) fail("anchor " + name + " day out of contract");
  }
  return header;
}

// ---------------------------------------------------------------- the guards of GuideGeneration.tla
function userEnabled(state, t, kind) {
  if (!t || t.hidden) return false;
  if (kind === "complete" || kind === "pin1d") return t.status === "p";
  if (kind === "revert") return t.status === "d";
  if (kind === "archive") return t.status === "p" || t.status === "d";
  if (kind === "shift1d" || kind === "shift1m") return t.status === "p" && t.intent !== "pin" && state.sub.anchor !== "none";
  return fail("unknown user write " + kind);
}
function serverView(state) {
  const ids = ITEMS.filter((item) => { const t = state.todos[item]; return t && !t.hidden && !t.pg; });
  return { state: state.sub.state === "none" ? "n" : state.sub.state, anchor: state.sub.anchor === "none" ? "-" : state.sub.anchor, ids: itemNumbers(ids) };
}
function enabledActions(header, scen, state) {
  const sc = header.scenarios[scen] || fail("scenario out of contract: " + scen);
  const family = header.families[sc.family];
  const on = new Set(family.actions);
  const out = [];
  const add = (...step) => out.push(step.join(" "));
  const upgradeGuard = !state.stage && state.sub.version === 1
    && (state.sub.state === "a" || (state.sub.state === "u" && !header.flags.InactiveSkip));
  for (const d of family.devices) {
    const op = state.op[d];
    if (on.has("Tap") && (!op || op.state !== "q")) {
      for (const a of sc.tapAnchors[d]) for (const b of family.bundles) add("Tap", d, "v" + b, sc.client, a);
    }
    if (on.has("Drain") && op) add("Drain", d, "-", "-", op.anchor);
    const view = serverView(state);
    const cache = state.cache[d];
    if (on.has("Sync") && (cache.state !== view.state || cache.anchor !== view.anchor || cache.ids !== view.ids)) add("Sync", d, "-", "-", "-");
  }
  for (const item of ITEMS) {
    const t = state.todos[item];
    if (on.has("CreateTrigger") && t && t.trig) add("CreateTrigger", "-", item, "-", "-");
    if (on.has("Purge") && t && t.status === "a") add("Purge", "-", item, "-", "-");
    if (on.has("UserWrite")) for (const k of family.userKinds) if (userEnabled(state, t, k)) add("UserWrite", "-", item, k, "-");
    if (on.has("UpgradeRacing") && upgradeGuard && state.sub.state === "a") {
      for (const k of header.racingKinds) if (userEnabled(state, t, k)) add("UpgradeRacing", "-", item, k, "-");
    }
  }
  if (on.has("Unsubscribe") && state.sub.state === "a") add("Unsubscribe", "-", "-", "-", "-");
  // UpgradeCall and UpgradeResume run on an unsubscribed subscription too. With InactiveSkip both are refused; without
  // it UpgradeCall stages (F10) and UpgradeResume is guide_upgrade_superseded with no write.
  const callable = !state.stage && state.sub.version === 1 && (state.sub.state === "a" || state.sub.state === "u");
  if (on.has("UpgradeCall") && callable) add("UpgradeCall", "-", "-", "-", "-");
  if (on.has("UpgradeInterrupted") && upgradeGuard) add("UpgradeInterrupted", "-", "-", "-", "-");
  const resumable = state.stage && state.sub.version === 1 && (state.sub.state === "a" || state.sub.state === "u");
  if (on.has("UpgradeResume") && resumable) add("UpgradeResume", "-", "-", "-", "-");
  if (on.has("DayPasses") && state.today === sc.today) add("DayPasses", "-", "-", "-", "-");
  return out.sort();
}

// ---------------------------------------------------------------- code paths (design 4.3 and 7.2)
// Each path names the production code an edge of that kind runs, and the edges that reach it. --coverage requires
// every path to have at least one edge in some cfg, so a model change that loses one fails the export.
const v2Items = (header) => Object.keys(header.items.v2);
const isNew = (e, item) => !e.src.todos[item] && e.dst.todos[item];
const tableEnd = (e, anchor, rule) => Number((e.header.table.find((row) => row.startsWith(anchor + " " + rule + " 0 0 ")) || fail("no Table row " + anchor + " " + rule)).split(" ")[5]);
const PATHS = [
  ["tap.firstAdd", "GuideDetailView.saveGuide :206-221 and OnboardingFlowViewModel :219-229 -> guideCreatePayload TodoRepositoryGuides.swift:194-249 (no subscription)",
    (e) => e.act === "Tap" && e.outcome === "ok" && e.src.cache[e.dev].state === "n"],
  ["tap.reAdd", "GuideDetailView save on an unsubscribed child (cached subscription unsubscribed)",
    (e) => e.act === "Tap" && e.outcome === "ok" && e.src.cache[e.dev].state === "u"],
  ["tap.count", "GuideDetailView preview and count :85-97, :210 (an ok Tap that counts a strict subset of its bundle)",
    (e) => e.act === "Tap" && e.outcome === "ok" && e.shown !== "-" && (e.shown === "none" ? 0 : e.shown.length) < 3],
  ["tap.onActiveCache", "a Tap on a device whose cache holds an active subscription (onboarding or a stale second device, design 0)",
    (e) => e.act === "Tap" && e.outcome === "ok" && e.src.cache[e.dev].state === "a"],
  ["tap.bundleV2", "guideCreatePayload from an updated app bundle (v2 items)", (e) => e.act === "Tap" && e.item === "v2"],
  ["tap.refuse", "GR-05 pre-check on the cached subscription (GS1 planner)", (e) => e.act === "Tap" && e.outcome === "anchor_mismatch"],
  ["drain.notQueued", "applyGuideOperationTransaction context :80-89 (op not queued: no write)", (e) => e.act === "Drain" && e.outcome === "not_queued"],
  ["drain.createSubscription", "TodoRepositoryGuidesOperation+Feature.swift:119-139 new subscription + Todos :188-203 + ack :72",
    (e) => e.act === "Drain" && e.outcome === "ok" && e.src.sub.state === "none"],
  ["drain.reactivate", "TodoRepositoryGuidesOperation+Feature.swift:119-139 reactivation of an unsubscribed subscription",
    (e) => e.act === "Drain" && e.outcome === "ok" && e.src.sub.state === "u"],
  ["drain.onActive", "TodoRepositoryGuidesOperation+Feature.swift:119-139 on an active subscription (re-add of missing Todos)",
    (e) => e.act === "Drain" && e.outcome === "ok" && e.src.sub.state === "a"],
  ["drain.versionFromSubscription", "TodoRepositoryGuidesOperation+Feature.swift:55-56 guide_version read from a version-2 subscription",
    (e) => e.act === "Drain" && e.outcome === "ok" && e.src.sub.version === 2],
  ["drain.writesTodos", "TodoRepositoryGuidesOperation+Feature.swift:188-203 writes the missing Todos", (e) => e.act === "Drain" && e.outcome === "ok" && ITEMS.some((i) => isNew(e, i))],
  ["drain.skipsEnded", "GR-03 drain filter: an absent bundle item whose window ended is not written",
    (e) => e.act === "Drain" && e.outcome === "ok" && Object.keys(e.header.items["v" + e.src.op[e.dev].bundle]).some((i) => !e.src.todos[i] && !e.dst.todos[i])],
  ["drain.besideExisting", "TodoRepositoryGuidesOperation+Feature.swift:188-203 writes some bundle items while another already exists (F14 pairing by index)",
    (e) => e.act === "Drain" && e.outcome === "ok" && ITEMS.some((i) => isNew(e, i))
      && Object.keys(e.header.items["v" + e.src.op[e.dev].bundle]).some((i) => e.src.todos[i])],
  ["drain.endsToday", "GR-03 boundary GG12: the drain writes an item whose window ends on the drain day",
    (e) => e.act === "Drain" && e.outcome === "ok" && ITEMS.some((i) => isNew(e, i) && tableEnd(e, e.src.op[e.dev].anchor, e.dst.todos[i].rule) === e.src.today)],
  ["drain.endedYesterday", "GR-03 boundary GG13: the drain leaves out an item whose window ended the day before",
    (e) => e.act === "Drain" && e.outcome === "ok" && Object.entries(e.header.items["v" + e.src.op[e.dev].bundle])
      .some(([i, rule]) => !e.src.todos[i] && !e.dst.todos[i] && tableEnd(e, e.src.op[e.dev].anchor, rule) === e.src.today - 1)],
  ["drain.legacyClient", "a legacy client's payload (exclusive end, pre ADR 0001)",
    (e) => e.act === "Drain" && e.outcome === "ok" && ITEMS.some((i) => isNew(e, i) && e.dst.todos[i].by === "l")],
  ["drain.refuse", "GR-05 drain refusal: op rejected anchor_mismatch, nothing written", (e) => e.act === "Drain" && e.outcome === "anchor_mismatch"],
  ["sync.listener", "Firestore listener into the device cache", (e) => e.act === "Sync"],
  ["trigger.hiddenSnapshot", "normalizeCreatedGuideTodo guide-window-end.js:53-66 on a staged hidden create snapshot (GR-09)",
    (e) => e.act === "CreateTrigger" && e.outcome === "hidden"],
  ["trigger.stillHidden", "the create trigger on a document that is still a hidden staged add (GR-09 skip; emulator pick in design 7.2)",
    (e) => e.act === "CreateTrigger" && e.src.todos[e.item].hidden],
  ["trigger.legacyShorten", "guide-window-end.js:53-66 legacy exclusive end, unchanged since create (GR-08a)",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && (({ by, rev, crev, rule }) => by === "l" && rev === crev && !e.header.portionRules.includes(rule))(e.src.todos[e.item])],
  ["trigger.legacyChanged", "guide-window-end.js:56-60 lastUpdateTime precondition (legacy document changed since create)",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && e.src.todos[e.item].by === "l" && e.src.todos[e.item].rev !== e.src.todos[e.item].crev],
  ["trigger.legacyTrimsChanged", "F15 (owner 2026-11-23): the trigger trims the legacy end of a document changed since create (completed) whose window is the created one",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && e.src.todos[e.item].by === "l" && e.src.todos[e.item].rev !== e.src.todos[e.item].crev
      && e.dst.todos[e.item].e === e.src.todos[e.item].e - 1],
  ["trigger.legacyPortion", "guide-window-end.js classifier: a month-portion legacy window is not shortened",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && e.src.todos[e.item].by === "l" && e.header.portionRules.includes(e.src.todos[e.item].rule)],
  ["trigger.moves", "create re-resolve (GR-08b, M-ANCHOR S4) moves the window",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && (e.src.todos[e.item].s !== e.dst.todos[e.item].s || e.src.todos[e.item].e !== e.dst.todos[e.item].e)],
  ["trigger.keeps", "create trigger on a Todo it leaves as it is (done, pinned or already on the grid)",
    (e) => e.act === "CreateTrigger" && e.outcome === "ok" && e.src.todos[e.item].s === e.dst.todos[e.item].s && e.src.todos[e.item].e === e.dst.todos[e.item].e],
  ...["complete", "revert", "archive", "shift1d", "shift1m", "pin1d"].map((k) => [
    "user." + k, { complete: "toggleTodo FamilyDataStore+TodoToggle.swift:15", revert: "toggleTodo FamilyDataStore+TodoToggle.swift:15 (revert)",
      archive: "client archive (TodoRepositoryClientLifecycle)", shift1d: "commitChainShift chain-shift.js:111-216 solo relative +1 day",
      shift1m: "commitChainShift chain-shift.js:111-216 solo relative +1 month", pin1d: "commitChainShift solo pinned +1 day" }[k],
    (e) => e.act === "UserWrite" && e.kind === k]),
  ["purge", "retention purge maintenance.js:16, lifecycle-retention.js:57", (e) => e.act === "Purge"],
  ["unsubscribe", "unsubscribeGuide subscriptions.js:49-120", (e) => e.act === "Unsubscribe"],
  ["upgrade.update", "upgradeGuide -> planCriticalGuideUpgrade lifecycle.js:94-184 upd + finalizer guide-upgrade-apply.js:277-350",
    (e) => e.act === "UpgradeCall" && e.outcome === "ok" && v2Items(e.header).some((i) => e.src.todos[i] && e.dst.todos[i] && e.src.todos[i].rule !== e.dst.todos[i].rule)],
  ["upgrade.remove", "upgrade removal: archive with previous_status (guide-upgrade-apply.js:336-345)",
    (e) => e.act === "UpgradeCall" && e.outcome === "ok" && ITEMS.some((i) => e.src.todos[i] && e.src.todos[i].status !== "a" && e.dst.todos[i] && e.dst.todos[i].status === "a")],
  ["upgrade.add", "upgrade add loop guide-upgrade-apply.js:142-183 (staged add, then finalize)",
    (e) => e.act === "UpgradeCall" && e.outcome === "ok" && v2Items(e.header).some((i) => isNew(e, i))],
  ["upgrade.skipsEnded", "GR-06c: an ended v2 item is not added (GS5)",
    (e) => e.act === "UpgradeCall" && e.outcome === "ok" && v2Items(e.header).some((i) => !e.src.todos[i] && !e.dst.todos[i])],
  ["upgrade.sparesDoneOrPinned", "activeTodoForGuideUpgrade lifecycle.js:90-92 skips a done or pinned Todo",
    (e) => e.act === "UpgradeCall" && e.outcome === "ok" && ITEMS.some((i) => e.src.todos[i] && (e.src.todos[i].status === "d" || e.src.todos[i].intent === "pin"))],
  ["upgrade.callInactive", "upgradeGuide on an unsubscribed subscription: query guide-upgrade-apply.js:29-38, guide-upgrade.js:105-120 (GS7)",
    (e) => e.act === "UpgradeCall" && e.src.sub.state === "u"],
  ["upgrade.resumeInactive", "the retried call on a subscription unsubscribed since the interruption (GS7)",
    (e) => e.act === "UpgradeResume" && e.src.sub.state === "u"],
  ["upgrade.resumeAfterShift", "resume over a staged upd whose Todo has a relative intent (F4b, GS6; emulator pick in design 7.2)",
    (e) => e.act === "UpgradeResume" && e.outcome === "ok" && ITEMS.some((i) => e.src.stage[i][0] === "u" && e.src.todos[i] && e.src.todos[i].intent === "rel")],
  ["upgrade.interrupted", "staging guide-upgrade-apply.js:252-275, then a failure before the finalizer", (e) => e.act === "UpgradeInterrupted"],
  ["upgrade.resume", "the retried call: staged overlay :98-117, restore :118-141, finalizer", (e) => e.act === "UpgradeResume" && e.outcome === "ok"],
  ["upgrade.addEndsToday", "GR-06c boundary GS5: an upgrade adds a v2 item whose window ends on the step's day (the 9.2 mutant '<=' for '<')",
    (e) => ["UpgradeCall", "UpgradeRacing", "UpgradeResume"].includes(e.act) && e.outcome === "ok"
      && v2Items(e.header).some((i) => (!e.src.todos[i] || e.src.todos[i].hidden) && e.dst.todos[i] && !e.dst.todos[i].hidden
        && tableEnd(e, e.src.sub.anchor, e.header.items.v2[i]) === e.src.today)],
  ["upgrade.resumeDropsEnded", "F16 (owner 2026-11-23): a resume on a later day drops a staged add that ended in between and deletes its hidden staged document",
    (e) => e.act === "UpgradeResume" && e.outcome === "ok" && ITEMS.some((i) => e.src.todos[i] && e.src.todos[i].hidden && !e.dst.todos[i])],
  ["upgrade.resumeSuperseded", "the retried call after an Unsubscribe superseded its operation (subscriptions.js:92-111) and a drain reactivated the subscription: claim lifecycle-operations-store.js:53-57, :94, finalizer guide-upgrade-apply.js:306-310 throws guide_upgrade_superseded (F17)",
    (e) => e.act === "UpgradeResume" && e.outcome === "guide_upgrade_superseded" && e.src.sub.state === "a"],
  ["upgrade.resumeTargetMissing", "guide-upgrade-apply.js:197-201 guide_target_missing", (e) => e.act === "UpgradeResume" && e.outcome === "guide_target_missing"],
  ["upgrade.resumeReaddsPurged", "add loop :147-148 re-adds a purged upd target on resume",
    (e) => e.act === "UpgradeResume" && e.outcome === "ok" && ITEMS.some((i) => e.src.stage[i][0] === "u" && isNew(e, i))],
  ...["complete", "shift1m", "pin1d"].map((k) => ["upgrade.racing." + k,
    "guideFinalizerPage hook guide-upgrade-apply.js:289-295 with a " + k + " between the read and the finalizer",
    (e) => e.act === "UpgradeRacing" && e.kind === k]),
];

// Code the graph does not reach, each with the reason; --coverage prints them so the gap stays visible.
const NOT_REACHED = [
  ["sync.hidesPending", "TodoRepositoryMapping+Feature.swift:116-169 hides a document with pending_generation",
    "the upgrade family has no Sync (design section 6), and Sync runs no code on either platform (design 7.2)"],
  ["range.refuse", "date_out_of_range refusal (GR-10, LC-G8)",
    "every model anchor is in 1900-2100; covered by the oracle column and the planner unit test GG14 (design section 5)"],
  ["anchor.civilDate", "GuideDetailView.resolvedAnchorDate and baseEntryYear :59-83 (GR-01, GS9)",
    "anchors are constants of the model; covered by the GS1 planner unit test (design section 5)"],
  ["display", "window string to screen text", "in no model; a boundary named in SKILL.md (design 7.2)"],
  ["guide.weekOfMonthAndClamp", "weekOfMonth targets and the year+month double clamp (GS3, GS4, F1, F11)",
    "no model rule has them; they are oracle rows with the real resolvers (design section 3)"],
  ["server.anchorMissing", "member_anchor_missing (subscriptions.js:29-30) and incomplete_guide_anchor (lifecycle.js:153) (LC-G4)",
    "every model member has a civil date; anchors are constants (design 4.1)"],
];

// ---------------------------------------------------------------- conversion
function parseTuple(text) {
  const body = text.trim();
  if (!body.startsWith("<<") || !body.endsWith(">>")) fail("edge tuple out of contract: " + text.slice(0, 200));
  const values = body.slice(2, -2).split(",").map((item) => JSON.parse(item.trim()));
  if (values.length !== TUPLE_LEN) fail("edge tuple has " + values.length + " elements, not " + TUPLE_LEN);
  return values;
}
function edgeOf(values) {
  const [scen] = values;
  const before = values.slice(1, 1 + STATE_LEN);
  const [act, dev, item, kind, anchor, outcome, shown] = values.slice(1 + STATE_LEN, 8 + STATE_LEN);
  const after = values.slice(8 + STATE_LEN);
  if (typeof scen !== "string" || ![act, dev, item, kind, anchor, outcome].every((v) => typeof v === "string")) fail("edge tuple out of contract");
  if (!OUTCOMES[act] || !OUTCOMES[act].includes(outcome)) fail("outcome out of contract: " + act + " " + outcome);
  const okTap = act === "Tap" && outcome === "ok";
  if (!Number.isInteger(shown) || (okTap ? shown < 0 || shown > 15 : shown !== -1)) fail("shown out of contract: " + act + " " + shown);
  const shownText = okTap ? (shown ? maskItems(shown).map((i) => i.slice(1)).join("") : "none") : "-";
  return { scen, src: stateText(before), step: [act, dev, item, kind, anchor].join(" "), outcome, shown: shownText, dst: stateText(after) };
}
function refusalKeeps(act, src, dst, outcome) {
  if (!isRefusal(act, outcome)) return true;
  const a = src.split(" ");
  const b = dst.split(" ");
  // fields 5, 6: op d1, op d2; field 11: alerts. anchor_mismatch may record itself there, nothing else may change.
  return a.every((field, index) => field === b[index] || (outcome === "anchor_mismatch" && [5, 6, 11].includes(index)));
}

// lines: an async iterable of TLC log lines. Returns the fixtures in memory.
async function convertLines(lines) {
  let header = null;
  let headerLine = null;
  let printed = 0;
  let generated = null;
  let distinct = null;
  let initial = null;
  let noError = false;
  const stateIds = new Map();
  const edgeKeys = new Set();
  const intern = (text) => {
    let id = stateIds.get(text);
    if (id === undefined) { id = stateIds.size; stateIds.set(text, id); }
    return id;
  };
  const pending = [];
  const addEdge = (tupleText) => {
    const edge = edgeOf(parseTuple(tupleText));
    if (!header.scenarios[edge.scen]) fail("scenario out of contract: " + edge.scen);
    if (!refusalKeeps(edge.step.split(" ")[0], edge.src, edge.dst, edge.outcome)) fail("a refused step changed the state: " + JSON.stringify(edge));
    const src = intern(edge.scen + "|" + edge.src);
    const dst = intern(edge.scen + "|" + edge.dst);
    edgeKeys.add(src + " " + edge.step + " " + edge.outcome + " " + edge.shown + " " + dst);
  };
  let tuple = null;
  for await (const line of lines) {
    if (tuple !== null || line.startsWith("<<")) {
      tuple = tuple === null ? line : tuple + " " + line;
      if (line.trimEnd().endsWith(">>")) {
        printed += 1;
        if (header) addEdge(tuple); else pending.push(tuple);
        tuple = null;
      }
      continue;
    }
    if (line.startsWith('"#header ')) {
      const text = JSON.parse(line);
      if (headerLine !== null && headerLine !== text) fail("two different header lines");
      headerLine = text;
      header = parseHeader(text);
      for (const waiting of pending.splice(0)) addEdge(waiting);
      continue;
    }
    if (line.startsWith('"')) fail("unexpected printed line: " + line.slice(0, 200));
    const total = /^(\d+) states generated, (\d+) distinct states found, 0 states left on queue\.$/.exec(line);
    if (total) { generated = Number(total[1]); distinct = Number(total[2]); }
    const init = /^Finished computing initial states: (\d+) distinct states? generated/.exec(line);
    if (init) initial = Number(init[1]);
    if (line.startsWith("Model checking completed. No error has been found.")) noError = true;
  }
  if (tuple !== null) fail("the log ends inside an edge tuple");
  if (!header) fail("no header line in the log");
  if (!noError) fail("TLC did not report 'No error has been found'");
  if (generated === null || initial === null) fail("no TLC state counts in the log");
  // Each generated state but the initial ones is one transition, and ExportEdge prints each transition once.
  if (printed !== generated - initial) fail("printed " + printed + " edge tuples for " + (generated - initial) + " generated transitions");

  const stateList = [...stateIds.keys()].sort();
  const finalId = new Int32Array(stateIds.size);
  stateList.forEach((state, index) => { finalId[stateIds.get(state)] = index; });
  stateIds.clear();
  const bySource = new Map();
  for (const key of edgeKeys) {
    const fields = key.split(" ");
    const src = finalId[Number(fields[0])];
    const step = fields.slice(1, 6).join(" ");
    const result = fields[6] + " " + fields[7] + " " + finalId[Number(fields[8])];
    if (!bySource.has(src)) bySource.set(src, new Map());
    const steps = bySource.get(src);
    if (steps.has(step) && steps.get(step) !== result) fail("two outcomes for one step from one state: " + stateList[src] + " " + step);
    steps.set(step, result);
  }
  edgeKeys.clear();
  const lines_ = [];
  const actions = {};
  const outcomes = {};
  const paths = Object.fromEntries(PATHS.map(([id]) => [id, 0]));
  const parsed = new Map();
  const stateOf = (id) => {
    let state = parsed.get(id);
    if (!state) {
      state = parseState(stateList[id].split("|")[1]);
      for (const day of state.days) if (day < 0 || day > LAST_DAY) fail("day " + day + " outside 2031-2033: " + stateList[id]);
      parsed.set(id, state);
    }
    return state;
  };
  for (const src of [...bySource.keys()].sort((a, b) => a - b)) {
    const steps = bySource.get(src);
    const scen = stateList[src].split("|")[0];
    const state = stateOf(src);
    const expected = enabledActions(header, scen, state);
    const found = [...steps.keys()].sort();
    if (JSON.stringify(found) !== JSON.stringify(expected)) {
      const missing = expected.filter((step) => !steps.has(step));
      const extra = found.filter((step) => !expected.includes(step));
      fail("state " + src + " (" + stateList[src] + ") lacks " + JSON.stringify(missing) + ", has extra " + JSON.stringify(extra));
    }
    for (const step of found) {
      const [outcome, shown, dst] = steps.get(step).split(" ");
      lines_.push(src + " " + step + " " + outcome + " " + shown + " " + dst);
      const [act, dev, item, kind] = step.split(" ");
      actions[act] = (actions[act] || 0) + 1;
      outcomes[outcome] = (outcomes[outcome] || 0) + 1;
      const e = { header, act, dev, item, kind, outcome, shown, src: state, dst: stateOf(Number(dst)) };
      for (const [id, , test] of PATHS) if (test(e)) paths[id] += 1;
    }
    parsed.delete(src);
  }
  const sortKeys = (object) => Object.fromEntries(Object.entries(object).sort(([a], [b]) => (a < b ? -1 : 1)));
  const statesText = stateList.join("\n") + "\n";
  const edgesText = lines_.join("\n") + "\n";
  return {
    header, statesText, edgesText,
    counts: { states: stateList.length, sources: bySource.size, edges: lines_.length, transitions: printed,
      actions: sortKeys(actions), outcomes: sortKeys(outcomes) },
    tlc: { initial, generated, distinct },
    paths,
  };
}

function graphJson(result, cfgName, jarSha) {
  const { header } = result;
  return {
    version: 1,
    model: "GuideGeneration",
    cfg: cfgName + ".cfg",
    ...header,
    tableSha256: sha(header.table.join("\n") + "\n"),
    tla2toolsSha256: jarSha,
    tlc: result.tlc,
    counts: result.counts,
    paths: result.paths,
    sha256: { states: sha(result.statesText), edges: sha(result.edgesText) },
  };
}

function writeGraph(outDir, result, cfgName, jarSha) {
  const graph = graphJson(result, cfgName, jarSha);
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(path.join(outDir, "graph.json"), JSON.stringify(graph, null, 2) + "\n");
  fs.writeFileSync(path.join(outDir, "states.txt.deflate"), zlib.deflateRawSync(result.statesText, { level: 9 }));
  fs.writeFileSync(path.join(outDir, "edges.txt.deflate"), zlib.deflateRawSync(result.edgesText, { level: 9 }));
  return graph;
}

// Every path of PATHS has an edge in at least one cfg of graphDir.
function coverage(graphDir) {
  const graphs = CFGS.map((cfg) => JSON.parse(fs.readFileSync(path.join(graphDir, cfg, "graph.json"), "utf8")));
  const rows = PATHS.map(([id, code]) => {
    const counts = graphs.map((graph) => (graph.paths[id] === undefined ? fail(graph.cfg + " has no count for path " + id) : graph.paths[id]));
    return { id, code, counts };
  });
  return { rows, missing: rows.filter((row) => row.counts.every((count) => count === 0)).map((row) => row.id) };
}

async function main(argv) {
  if (argv[0] === "--coverage") {
    if (!argv[1]) fail("usage: export-guide-graph.js --coverage <graph-dir>");
    const { rows, missing } = coverage(argv[1]);
    console.log("| path | " + CFGS.join(" | ") + " | code |");
    console.log("|---|" + CFGS.map(() => "---").join("|") + "|---|");
    for (const row of rows) console.log("| " + row.id + " | " + row.counts.join(" | ") + " | " + row.code + " |");
    for (const [id, code, why] of NOT_REACHED) console.log("| " + id + " | " + CFGS.map(() => "-").join(" | ") + " | " + code + " (not in the graph: " + why + ") |");
    if (missing.length) fail("no edge reaches " + missing.join(", "));
    console.log("COVERAGE: every one of " + rows.length + " code paths has an edge");
    return;
  }
  const [logPath, outDir, cfgName, jarSha] = argv;
  if (!logPath || !outDir || !CFGS.includes(cfgName) || !/^[0-9a-f]{64}$/.test(jarSha || "")) {
    fail("usage: export-guide-graph.js <tlc.log> <out-dir> <create|resub|upgrade> <jar-sha256>");
  }
  const input = readline.createInterface({ input: fs.createReadStream(logPath), crlfDelay: Infinity });
  const result = await convertLines(input);
  const graph = writeGraph(outDir, result, cfgName, jarSha);
  console.log("EXPORT " + cfgName + ": " + graph.counts.transitions + " transitions, " + graph.counts.edges + " edges from "
    + graph.counts.sources + " source states, " + graph.counts.states + " states; " + JSON.stringify(graph.counts.outcomes));
}

module.exports = { parseHeader, parseState, stateText, edgeOf, enabledActions, convertLines, graphJson, writeGraph, coverage, PATHS, NOT_REACHED, TUPLE_LEN };

if (require.main === module) {
  main(process.argv.slice(2)).catch((error) => { console.error("ERROR: " + error.message); process.exit(1); });
}
