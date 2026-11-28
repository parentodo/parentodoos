#!/usr/bin/env node
"use strict";
// Generates every TLC cfg of this folder from cfgs.txt (review fsched-pins r2 finding A). A cfg is never edited by
// hand: check.sh runs this with --check before TLC and refuses a cfg that differs from what cfgs.txt gives, a cfg
// file cfgs.txt does not describe, and a cfgs.txt that disagrees with expected.txt, mutations.txt or the spec.
//   node gen-cfgs.js           write every cfg
//   node gen-cfgs.js --check   exit 0 when every cfg is current and the manifest agrees, 1 otherwise
//
// cfgs.txt, line by line ("#" starts a comment; a reason is the comment on the same line):
//   invariants <Name>...                     every invariant of the model, in the order the cfgs list them
//   cfg <Name> [export]                      starts a cfg; it checks every invariant but the omit set OMITS gives
//                                            it by name; "export" marks a cfg an export script reads (no row)
//       note <text>                          a comment line at the top of the cfg
//       <Constant> = <value>                 one per constant of SCHEMA below, in any order, each with its shape
// Nothing else is a key (review fsched-pins r3 finding 2): no substitution can get into a cfg, and no value, note
// or operand may hold <-, (*, *) or \*, because TLC's cfg parser is token based.

// The cfg schema: every constant of RescheduleCoordinator.tla's cfgs and the shape its value must have.
const SHAPES = {
  integer: /^[0-9]+$/,
  boolean: /^(TRUE|FALSE)$/,
  string: /^"[A-Za-z]+"$/,
  "set of strings": /^\{("[A-Za-z]+"(, "[A-Za-z]+")*)?\}$/,
};
const SCHEMA = [
  ["NTodos", "integer"], ["MaxPasses", "integer"], ["MaxChanges", "integer"], ["MaxResets", "integer"],
  ["MaxFlips", "integer"], ["MaxAddFail", "integer"], ["MaxDays", "integer"], ["MaxRelaunch", "integer"],
  ["FIX", "set of strings"], ["REFRESH", "string"], ["PRIO", "boolean"],
];
// Omit sets and CONSTRAINT lines, fixed here by cfg name with their reasons (review r5). cfgs.txt cannot add or move
// one. Each omit set also states the precondition its reason rests on, and render refuses a cfg that does not meet it.
const OMITS = {
  noday: {
    invariants: ["NoStaleDayWhileReady"],
    reason: "MaxDays = 0 (or no dayArm for a suspended app): no day passes that I10 could check",
    holds: (v) => v.get("MaxDays") === "0" || !v.get("FIX").includes('"dayArm"'),
    cfgs: ["ActivationCtxFix","CodeTodayActivation","CodeTodayDrop","CodeTodayRace","CodeTodayWide","DayRefreshSuspended","Decided","Decided3","DropRaceBothFixes","DropRaceCtxFixOnly","GraphPermission","GraphRace","GraphSession","K_Core","K_CoreFg","K_Fail","K_L4","K_M12","K_Perm","LaunchWipeNoKeep","TraceExport"],
  },
  noprio: {
    invariants: ["NoLostDay", "NoBlindWipe", "NoStaleDayWhileReady"],
    reason: "the PRIO-off variants check I1-I7 only (SKILL.md:76)",
    holds: (v) => v.get("PRIO") === "FALSE",
    cfgs: ["GraphPermissionNoPrio","GraphRaceNoPrio","GraphSessionNoPrio"],
  },
  noI4: {
    invariants: ["QuiescentExactMatch", "NoStaleDayWhileReady"],
    reason: "the M15x baseline without I4 (SKILL.md:101), MaxDays = 0",
    holds: (v) => v.get("MaxDays") === "0",
    cfgs: ["K_Core_noI4"],
  },
};
const CONSTRAINTS = {
  CodeTodayRace: ["OnlyReadyStarts", "the F1 seed shape: a pass starts only in a ready session (SKILL.md:63)"],
  CodeTodayDrop: ["OnlyReadyStarts", "the F2 seed shape: a pass starts only in a ready session (SKILL.md:65)"],
};

// Review fsched-pins r6. Each pass cfg's vacuity mutants, by cfg name: [block id, the invariant that block names in
// mutations.txt]. check.sh requires each to fail the cfg on exactly that invariant, not by the initial state.
const MUTANTS = {
  // The two seed cfgs carry their whole measured fingerprint (review r8): every mutant that kills them, each on the
  // invariant its block names, so a constant trade that keeps the state count (PRIO, MaxFlips) still shows.
  CodeTodayRace: [["M1", "NoDuplicateChannel"], ["M8", "NoDuplicateChannel"], ["M10", "LaunchCleanupOnce"], ["M13", "NoLostChange"], ["M15", "QuiescentExactMatch"], ["M16", "QuiescentClaimsMatchOS"], ["R1", "NoBlindWipe"], ["M18", "NoBlindWipe"]],
  CodeTodayActivation: [["M10", "LaunchCleanupOnce"]],
  CodeTodayDrop: [["M2", "QuiescentDeniedEmpty"], ["M3", "QuiescentDeniedEmpty"], ["M10", "LaunchCleanupOnce"], ["M14", "NoLostChange"], ["R1", "NoBlindWipe"], ["M18", "NoBlindWipe"], ["M22", "QuiescentExactMatch"]],
  CodeTodayDay: [["M20", "NoStaleDayWhileReady"]],
  CodeTodayWide: [["M1", "NoDuplicateChannel"]],
  ActivationCtxFix: [["M10", "LaunchCleanupOnce"]],
  DayRefresh: [["M20", "NoStaleDayWhileReady"]],
  DayRefreshSuspended: [["R2", "NoLostDay"]],
  DropRaceBothFixes: [["M2", "QuiescentDeniedEmpty"]],
  K_Core: [["M1", "NoDuplicateChannel"], ["M21", "QuiescentSessionIsolation"], ["M15", "QuiescentExactMatch"], ["M13", "NoLostChange"], ["M19", "NoBlindWipe"]],
  K_Core_noI4: [["M16", "QuiescentClaimsMatchOS"]],
  K_CoreFg: [["M4f", "QuiescentSessionIsolation"]],
  K_Perm: [["M2", "QuiescentDeniedEmpty"]],
  K_Fail: [["M7", "QuiescentClaimsMatchOS"]],
  K_M12: [["M12", "QuiescentClaimsMatchOS"]],
  K_L4: [["L4", "NoDuplicateChannel"]],
  GraphRefresh: [["M20", "NoStaleDayWhileReady"]],
  GraphRace: [["M1", "NoDuplicateChannel"]],
  GraphSession: [["M1", "NoDuplicateChannel"]],
  GraphPermission: [["M2", "QuiescentDeniedEmpty"]],
  GraphRaceNoPrio: [["M1", "NoDuplicateChannel"]],
  GraphSessionNoPrio: [["M1", "NoDuplicateChannel"]],
  GraphPermissionNoPrio: [["M2", "QuiescentDeniedEmpty"]],
  Decided: [["M1", "NoDuplicateChannel"]],
  Decided3: [["M1", "NoDuplicateChannel"]],
  DecidedLife: [["M20", "NoStaleDayWhileReady"]],
};
// The fast set (the gate), fixed by name: removing a cfg from it in expected.txt is refused. It holds every cfg whose
// mutant is the only fast one for an invariant, the three day cfgs, and the defect rows.
const FAST = ["CodeTodayRace", "CodeTodayActivation", "CodeTodayDrop", "CodeTodayDay", "CodeTodayWide", "DropRaceCtxFixOnly", "LaunchWipeNoKeep", "DayOpenNoArm", "ActivationCtxFix", "DayRefresh", "DayRefreshSuspended", "DropRaceBothFixes", "K_Core", "K_Perm", "K_Fail", "K_L4", "GraphRefresh", "GraphRace", "GraphSession", "GraphPermission"];
// Per-cfg floors of the integer bounds: a value below its floor is refused (a lowered bound shrinks what TLC explores).
const FLOORS = {
  ActivationCtxFix: { NTodos: 2, MaxPasses: 2, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  CodeTodayActivation: { NTodos: 2, MaxPasses: 2, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  CodeTodayDay: { NTodos: 2, MaxPasses: 1, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 0 },
  CodeTodayDrop: { NTodos: 2, MaxPasses: 3, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  CodeTodayRace: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  CodeTodayWide: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 1, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  DayOpenNoArm: { NTodos: 2, MaxPasses: 1, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 0 },
  DayRefresh: { NTodos: 2, MaxPasses: 1, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 0 },
  DayRefreshSuspended: { NTodos: 2, MaxPasses: 1, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 0 },
  Decided: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 2, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  Decided3: { NTodos: 2, MaxPasses: 3, MaxChanges: 1, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  DecidedLife: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 1 },
  DropRaceBothFixes: { NTodos: 2, MaxPasses: 3, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  DropRaceCtxFixOnly: { NTodos: 2, MaxPasses: 3, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  GraphPermission: { NTodos: 2, MaxPasses: 3, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  GraphPermissionNoPrio: { NTodos: 2, MaxPasses: 3, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  GraphRace: { NTodos: 2, MaxPasses: 3, MaxChanges: 1, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  GraphRaceNoPrio: { NTodos: 2, MaxPasses: 3, MaxChanges: 1, MaxResets: 0, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  GraphRefresh: { NTodos: 2, MaxPasses: 1, MaxChanges: 0, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 1, MaxRelaunch: 1 },
  GraphSession: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  GraphSessionNoPrio: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  K_Core_noI4: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  K_Core: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  K_CoreFg: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  K_Fail: { NTodos: 2, MaxPasses: 2, MaxChanges: 0, MaxResets: 0, MaxFlips: 0, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  K_L4: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 0, MaxFlips: 0, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
  K_M12: { NTodos: 2, MaxPasses: 3, MaxChanges: 1, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  K_Perm: { NTodos: 2, MaxPasses: 2, MaxChanges: 0, MaxResets: 0, MaxFlips: 2, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  LaunchWipeNoKeep: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 0, MaxAddFail: 0, MaxDays: 0, MaxRelaunch: 0 },
  TraceExport: { NTodos: 2, MaxPasses: 2, MaxChanges: 1, MaxResets: 1, MaxFlips: 2, MaxAddFail: 1, MaxDays: 0, MaxRelaunch: 0 },
};
// Each cfg's distinct-state count from a real TLC run (review r7): check.sh fails a run that explores fewer than 90%
// of it, whatever weakened it (a bound, a constraint, an omit, a rewritten mutant). More is fine; an intended change
// updates the number here, which prints a POLICY line.
const DISTINCT = {
  CodeTodayRace: 63468,
  CodeTodayActivation: 9005,
  CodeTodayDrop: 401697,
  CodeTodayDay: 2086,
  CodeTodayWide: 10003975,
  DropRaceCtxFixOnly: 301037,
  LaunchWipeNoKeep: 26,
  DayOpenNoArm: 1714,
  ActivationCtxFix: 3109,
  DayRefresh: 2086,
  DayRefreshSuspended: 2086,
  DropRaceBothFixes: 366867,
  K_Core: 840816,
  K_Core_noI4: 840816,
  K_CoreFg: 318509,
  K_Perm: 74492,
  K_Fail: 15659,
  K_M12: 5636839,
  K_L4: 52115,
  GraphRefresh: 65914,
  GraphRace: 317887,
  GraphSession: 308159,
  GraphPermission: 355451,
  GraphRaceNoPrio: 354857,
  GraphSessionNoPrio: 318509,
  GraphPermissionNoPrio: 732451,
  Decided: 15910428,
  Decided3: 32278011,
  DecidedLife: 29223249,
};
const omitOf = (name) => Object.entries(OMITS).find(([, set]) => set.cfgs.includes(name)) || null;
const IDENT = /^[A-Za-z][A-Za-z0-9_]*$/;
const UNSAFE = /<-|\(\*|\*\)|\\\*/;

const crypto = require("node:crypto");
const { execFileSync } = require("node:child_process");
const os = require("node:os");
const fs = require("node:fs");
const path = require("node:path");

const DIR = __dirname;
const HEADER = "\\* GENERATED by gen-cfgs.js from cfgs.txt. Do not edit: check.sh regenerates every cfg and refuses a difference.";

function parse(text) {
  const spec = { invariants: [], constants: SCHEMA.map(([name]) => name), cfgs: new Map(), problems: [] };
  const shapeOf = new Map(SCHEMA);
  let cfg = null;
  const bad = (n, msg) => spec.problems.push(`cfgs.txt:${n}: ${msg}`);
  text.split("\n").forEach((raw, index) => {
    const n = index + 1;
    const hash = raw.indexOf("#");
    const body = (hash < 0 ? raw : raw.slice(0, hash)).trim();
    const reason = hash < 0 ? "" : raw.slice(hash + 1).trim();
    if (!body) return;
    const words = body.split(/\s+/);
    const indented = /^\s/.test(raw);
    if (!indented) {
      cfg = null;
      if (words[0] === "invariants") {
        if (spec.invariants.length) bad(n, "the invariants line is given twice");
        spec.invariants = words.slice(1);
        for (const w of spec.invariants) if (!IDENT.test(w)) bad(n, `invariant ${w} is not a plain identifier`);
      } else if (words[0] === "cfg") {
        const known = words.length <= 3 && (words.length < 3 || words[2] === "export");
        if (!IDENT.test(words[1] || "") || !known) bad(n, `"${body}" is not "cfg <Name> [export]"`);
        if (spec.cfgs.has(words[1])) bad(n, `cfg ${words[1]} is described twice`);
        cfg = { name: words[1], export: words.includes("export"), line: n, notes: [], values: new Map() };
        spec.cfgs.set(words[1], cfg);
      } else bad(n, `unknown line "${body}"`);
      return;
    }
    if (!cfg) return bad(n, "an indented line outside a cfg block");
    if (words[0] === "note") {
      const note = raw.trim().slice(5);
      if (UNSAFE.test(note)) bad(n, "a note may not hold <-, (*, *) or \\*");
      cfg.notes.push(note);
    } else if (shapeOf.has(words[0]) && words[1] === "=") {
      const value = body.slice(body.indexOf("=") + 1).trim();
      const shape = shapeOf.get(words[0]);
      if (!SHAPES[shape].test(value)) bad(n, `${words[0]} = ${value} is not a${shape === "integer" ? "n" : ""} ${shape}`);
      if (cfg.values.has(words[0])) bad(n, `${cfg.name} sets ${words[0]} twice`);
      cfg.values.set(words[0], value);
      const floor = FLOORS[cfg.name] && FLOORS[cfg.name][words[0]];
      if (floor !== undefined && SHAPES.integer.test(value) && Number(value) < floor) {
        bad(n, `${cfg.name} ${words[0]} = ${value} is below its floor ${floor} (gen-cfgs.js FLOORS)`);
      }
    } else bad(n, `"${words[0]}" is not a key of the cfg schema (${[...shapeOf.keys(), "note"].join(", ")})`);
  });
  return spec;
}

function render(spec, cfg) {
  const problems = [];
  for (const name of spec.constants) if (!cfg.values.has(name)) problems.push(`cfgs.txt:${cfg.line}: ${cfg.name} does not set ${name}`);
  const omit = omitOf(cfg.name);
  const omitted = omit ? omit[1].invariants : [];
  if (omit && spec.constants.every((name) => cfg.values.has(name)) && !omit[1].holds(cfg.values)) {
    problems.push(`cfgs.txt:${cfg.line}: ${cfg.name} omits ${omitted.join(", ")} (omit set ${omit[0]}), but its constants break the set's reason: ${omit[1].reason}`);
  }
  const constraint = CONSTRAINTS[cfg.name];
  const invariants = spec.invariants.filter((name) => !omitted.includes(name));
  // Notes never reach a cfg (review r4 finding 1): only a fixed comment with their hash, so no note byte can become
  // a cfg token.
  const notes = cfg.notes.length
    ? [`\\* notes: in cfgs.txt, sha256 ${crypto.createHash("sha256").update(cfg.notes.join("\n")).digest("hex").slice(0, 12)}`]
    : [];
  const lines = [HEADER, ...notes, "INIT Init", "NEXT Next", "CONSTANTS"];
  for (const name of spec.constants) if (cfg.values.has(name)) lines.push(`    ${name} = ${cfg.values.get(name)}`);
  lines.push("INVARIANTS", ...invariants.map((name) => `    ${name}`));
  if (constraint) lines.push("CONSTRAINT", `    ${constraint[0]}`);
  lines.push("CHECK_DEADLOCK FALSE", "");
  return { text: lines.join("\n"), invariants, problems };
}

function readRows() {
  const rows = new Map();
  for (const line of fs.readFileSync(path.join(DIR, "expected.txt"), "utf8").split("\n")) {
    if (!line.trim() || line.startsWith("#")) continue;
    const [name, expected, , set] = line.trim().split(/\s+/);
    rows.set(name, { expected, set });
  }
  return rows;
}

function manifestProblems(spec, rendered) {
  const problems = [];
  const tla = fs.readFileSync(path.join(DIR, "RescheduleCoordinator.tla"), "utf8");
  const defined = new Set([...tla.matchAll(/^([A-Za-z0-9_]+) ==/gm)].map((m) => m[1]));
  for (const [name, [op]] of Object.entries(CONSTRAINTS)) {
    if (!spec.cfgs.has(name)) problems.push(`gen-cfgs.js CONSTRAINTS names ${name}, which cfgs.txt does not describe at gen-cfgs.js:1. Fix: drop the entry`);
    if (!defined.has(op) || spec.invariants.includes(op)) problems.push(`gen-cfgs.js CONSTRAINTS gives ${name} ${op}, which is not a state constraint RescheduleCoordinator.tla defines at gen-cfgs.js:1`);
  }
  for (const [set, { invariants, cfgs }] of Object.entries(OMITS)) {
    for (const name of cfgs) if (!spec.cfgs.has(name)) problems.push(`gen-cfgs.js OMITS ${set} names ${name}, which cfgs.txt does not describe at gen-cfgs.js:1. Fix: drop it`);
    for (const inv of invariants) if (!spec.invariants.includes(inv)) problems.push(`gen-cfgs.js OMITS ${set} omits ${inv}, which cfgs.txt does not list at gen-cfgs.js:1`);
  }
  const blocks = mutantBlocks();
  for (const [id, block] of blocks) {
    if (block.control) continue;
    for (const [oldText] of block.pairs) {
      const defined = spec.invariants.find((inv) => new RegExp(`^${inv} ==`, "m").test(oldText));
      if (defined) problems.push(`mutations.txt block ${id} rewrites the definition of invariant ${defined} at mutations.txt:1. Fix: a mutant breaks the model, not the property; mutate an action`);
    }
  }
  for (const [name, pairs] of Object.entries(MUTANTS)) {
    if (!spec.cfgs.has(name)) problems.push(`gen-cfgs.js MUTANTS names ${name}, which cfgs.txt does not describe at gen-cfgs.js:1`);
    for (const [id, inv] of pairs) {
      const block = blocks.get(id);
      if (!block) problems.push(`${name}'s mutant ${id} is not a block of mutations.txt at gen-cfgs.js:1`);
      else if (block.control) problems.push(`${name}'s mutant ${id} is a control block (NONE), which no cfg may fail on at gen-cfgs.js:1. Fix: name a mutant the cfg fails on`);
      else if (block.invariant !== inv) problems.push(`${name}'s mutant ${id} names ${block.invariant} in mutations.txt, not ${inv} at gen-cfgs.js:1`);
    }
  }
  for (const name of Object.keys(FLOORS)) if (!spec.cfgs.has(name)) problems.push(`gen-cfgs.js FLOORS names ${name}, which cfgs.txt does not describe at gen-cfgs.js:1`);
  for (const name of spec.cfgs.keys()) if (!FLOORS[name]) problems.push(`${name} has no floors in gen-cfgs.js FLOORS at gen-cfgs.js:1`);
  for (const name of spec.invariants) {
    if (!defined.has(name)) problems.push(`cfgs.txt lists ${name}, which RescheduleCoordinator.tla does not define at cfgs.txt:1. Fix: restore the definition, or remove the invariant from cfgs.txt and mutations.txt together`);
  }
  for (const line of fs.readFileSync(path.join(DIR, "mutations.txt"), "utf8").split("\n")) {
    if (!line.startsWith("## ")) continue;
    const kill = (line.split("|")[2] || "").trim();
    if (kill && !kill.startsWith("NONE") && !spec.invariants.includes(kill)) {
      problems.push(`mutations.txt kills with ${kill}, which cfgs.txt does not list at cfgs.txt:1. Fix: list it, or remove its mutant blocks with it`);
    }
  }
  const rows = readRows();
  for (const name of FAST) {
    const row = rows.get(name);
    if (!row || row.set !== "fast") problems.push(`gen-cfgs.js FAST names ${name}, which has no fast row in expected.txt at expected.txt:1. Fix: restore its fast row`);
  }
  for (const [name, n] of Object.entries(DISTINCT)) {
    if (!Number.isSafeInteger(n) || n < 1) problems.push(`gen-cfgs.js DISTINCT gives ${name} ${n}, which is not a positive safe integer at gen-cfgs.js:1. Fix: record the count of a real run`);
  }
  for (const name of rows.keys()) {
    if (!(name in DISTINCT)) problems.push(`${name} has no recorded distinct-state count in gen-cfgs.js DISTINCT at gen-cfgs.js:1. Fix: record the count of a real TLC run`);
  }
  const fastChecks = new Set();
  const fastTargets = new Set();
  for (const [name, row] of rows) {
    if (row.expected === "pass" && !(MUTANTS[name] || []).length) {
      problems.push(`${name} passes in expected.txt but MUTANTS names no mutant for it at gen-cfgs.js:1. Fix: add a pair [block, invariant] it fails on`);
    }
    if (FAST.includes(name) && row.set !== "fast") problems.push(`${name} must stay in the fast set (gen-cfgs.js FAST) at expected.txt:1`);
    if (row.set === "fast" && !FAST.includes(name)) problems.push(`${name} is fast in expected.txt but not in gen-cfgs.js FAST at expected.txt:1. Fix: name it in FAST`);
    if (row.set === "fast" && row.expected === "pass") for (const [, inv] of MUTANTS[name] || []) fastTargets.add(inv);
    if (spec.cfgs.get(name)?.export) problems.push(`${name} is marked export in cfgs.txt but has an expected.txt row at expected.txt:1. Fix: keep one`);
    if (!spec.cfgs.has(name)) { problems.push(`expected.txt names ${name}, which cfgs.txt does not describe at expected.txt:1. Fix: describe the cfg in cfgs.txt or remove its row`); continue; }
    if (row.expected !== "pass") {
      if (!spec.invariants.includes(row.expected)) problems.push(`${name} expects ${row.expected}, which cfgs.txt does not list at expected.txt:1. Fix: list it`);
      if (row.set !== "fast") problems.push(`${name} expects ${row.expected} but is not in the fast set at expected.txt:1. Fix: a pinned defect stays in the gate: set it to fast`);
    }
    if (row.set === "fast") for (const inv of rendered.get(name).invariants) fastChecks.add(inv);
  }
  for (const name of spec.cfgs.keys()) {
    if (!rows.has(name) && !spec.cfgs.get(name).export) problems.push(`${name} has no row in expected.txt at expected.txt:1. Fix: add its row (cfg, expected, workers, set)`);
  }
  for (const inv of spec.invariants) if (!fastTargets.has(inv)) problems.push(`no fast pass cfg's mutant targets ${inv} at gen-cfgs.js:1. Fix: give a fast pass cfg a MUTANTS pair for it`);
  for (const inv of spec.invariants) if (!fastChecks.has(inv)) problems.push(`no fast cfg checks ${inv} at expected.txt:1. Fix: keep at least one fast cfg that checks it`);
  return problems;
}

// cfgs.txt must be UTF-8 with no control byte but tab and LF (review r4 finding 1: TLC ends a \\* comment at a CR).
function byteProblems(bytes) {
  const problems = [];
  try {
    new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    problems.push("cfgs.txt is not valid UTF-8 at cfgs.txt:1. Fix: save it as UTF-8");
  }
  let line = 1;
  for (const byte of bytes) {
    if (byte === 0x0a) { line += 1; continue; }
    if ((byte < 0x20 && byte !== 0x09) || byte === 0x7f) {
      problems.push(`cfgs.txt:${line}: byte 0x${byte.toString(16).padStart(2, "0")} is a control character; cfgs.txt allows only tab and LF`);
    }
  }
  return problems;
}

// The blocks of mutations.txt, as mutations.sh reads them: "## <ID> <Name> | <kill cfg> | <invariant> | <site>", then
// "--- old" / "+++ new" pairs applied to RescheduleCoordinator.tla, each old text exactly once.
function mutantBlocks() {
  const text = fs.readFileSync(path.join(DIR, "mutations.txt"), "utf8");
  const blocks = new Map();
  for (const chunk of text.split(/\n## /).slice(1)) {
    const [head, ...rest] = chunk.split("\n");
    const [idName, , invariant] = head.split(" | ");
    const id = idName.split(" ")[0];
    const pairs = [...rest.join("\n").matchAll(/--- old\n([\s\S]*?)\n\+\+\+ new\n([\s\S]*?)(?=\n--- old\n|\n*$)/g)].map((m) => [m[1], m[2]]);
    blocks.set(id, { control: (invariant || "").startsWith("NONE"), invariant: (invariant || "").trim(), pairs });
  }
  return blocks;
}

// Writes the spec with one mutant applied to OUT/RescheduleCoordinator.tla (check.sh's vacuity run).
function applyMutant(id, out) {
  const block = mutantBlocks().get(id);
  if (!block) throw new Error(`mutations.txt has no block ${id}`);
  let spec = fs.readFileSync(path.join(DIR, "RescheduleCoordinator.tla"), "utf8");
  for (const [oldText, newText] of block.pairs) {
    if (spec.split(oldText).length !== 2) throw new Error(`mutant ${id}: an old text does not occur exactly once`);
    spec = spec.replace(oldText, () => newText);
  }
  fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, "RescheduleCoordinator.tla"), spec);
}


// Policy summary (review r6): cfgs.txt, gen-cfgs.js's schema, expected.txt and mutations.txt are policy. --check
// compares them with the committed HEAD and prints one POLICY line per change, saying whether it is weaker, so the
// hook output and the lane report show what a commit relaxed. It never refuses; the reviewer judges.
function cfgFacts(text) {
  const facts = { invariants: new Set(), values: new Map(), constraints: new Set() };
  let block = "";
  for (const line of text.split("\n")) {
    if (/^[A-Z_]+/.test(line)) { block = line.split(/\s/)[0]; continue; }
    const m = line.match(/^    (\S+)(?: = (.*))?$/);
    if (!m) continue;
    if (block === "INVARIANTS") facts.invariants.add(m[1]);
    if (block === "CONSTANTS" && m[2] !== undefined) facts.values.set(m[1], m[2]);
    if (block === "CONSTRAINT") facts.constraints.add(m[1]);
  }
  return facts;
}

function policySummary(rendered) {
  const git = (...args) => execFileSync("git", ["-C", DIR, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  let prefix;
  try { prefix = git("rev-parse", "--show-prefix").trim(); git("rev-parse", "--verify", "HEAD"); } catch { return ["no committed base to compare"]; }
  // The landing range (review r7): compare with the merge base with dev/build, not HEAD, so the hook, the push and
  // the gate all show what the branch relaxed. FORMAL_POLICY_BASE names another base.
  let base = null;
  let baseName = process.env.FORMAL_POLICY_BASE || "";
  // Full ref names, so a tag named dev/build cannot stand in for the branch.
  const candidates = baseName
    ? [[baseName, baseName]]
    : [["refs/heads/dev/build", "dev/build"], ["refs/remotes/origin/dev/build", "origin/dev/build"]];
  for (const [ref, name] of candidates) {
    try { base = git("merge-base", "HEAD", ref).trim(); baseName = name; break; } catch { /* next */ }
  }
  if (!base) return [`no merge base with ${candidates.map(([, name]) => name).join(" or ")}; set FORMAL_POLICY_BASE`];
  const old = (file) => { try { return git("show", `${base}:${prefix}${file}`); } catch { return null; } };
  const lines = [`base ${base.slice(0, 12)} (merge base with ${baseName})`];
  // Generated cfgs: the effect of cfgs.txt and the OMITS, CONSTRAINTS and FLOORS schema.
  for (const [name, out] of rendered) {
    const before = old(`${name}.cfg`);
    if (before === null) { lines.push(`${name} is a new cfg`); continue; }
    if (before === out.text) continue;
    const a = cfgFacts(before), b = cfgFacts(out.text);
    for (const inv of a.invariants) if (!b.invariants.has(inv)) lines.push(`${name} no longer checks ${inv} (weaker)`);
    for (const inv of b.invariants) if (!a.invariants.has(inv)) lines.push(`${name} now checks ${inv} (stronger)`);
    for (const [k, v] of b.values) {
      const w = a.values.get(k);
      if (w === undefined || w === v) continue;
      const kind = /^\d+$/.test(v) && /^\d+$/.test(w) ? (Number(v) < Number(w) ? "weaker" : "stronger") : "changed";
      lines.push(`${name} ${k} ${w} -> ${v} (${kind})`);
    }
    const sameConstraints = a.constraints.size === b.constraints.size && [...a.constraints].every((c) => b.constraints.has(c));
    if (!sameConstraints) {
      lines.push(`${name} CONSTRAINT {${[...a.constraints].join(", ")}} -> {${[...b.constraints].join(", ")}} (weaker unless removed)`);
    }
  }
  // The mutant map and the fast set.
  const oldGen = old("gen-cfgs.js");
  let before = {};
  if (oldGen !== null) {
    const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "gen-cfgs-base-")), "gen-cfgs.js");
    fs.writeFileSync(tmp, oldGen);
    try { before = require(tmp); } catch { before = {}; }
  }
  if (oldGen === null || !before.MUTANTS) lines.push("the base has no readable gen-cfgs.js MUTANTS schema, so every mutant pair is new");
  if (before.MUTANTS) {
    const key = ([id, inv]) => `${id} (${inv})`;
    for (const name of new Set([...Object.keys(before.MUTANTS), ...Object.keys(MUTANTS)])) {
      const a = new Set((before.MUTANTS[name] || []).map(key)), b = new Set((MUTANTS[name] || []).map(key));
      for (const k of a) if (!b.has(k)) lines.push(`${name} loses mutant ${k} (weaker)`);
      for (const k of b) if (!a.has(k)) lines.push(`${name} gains mutant ${k}`);
    }
  }
  if (before.FAST) for (const name of before.FAST) if (!FAST.includes(name)) lines.push(`${name} leaves the fast set (weaker)`);
  if (before.DISTINCT) {
    for (const [name, n] of Object.entries(DISTINCT)) {
      const was = before.DISTINCT[name];
      if (was !== undefined && was !== n) lines.push(`${name} DISTINCT ${was} -> ${n} (${n < was ? "weaker" : "stronger"})`);
    }
  } else {
    lines.push("the base has no DISTINCT schema, so every distinct-state pin is new");
  }
  const oldRows = old("expected.txt");
  if (oldRows !== null) {
    const rowsOf = (t) => new Map(t.split("\n").filter((l) => l.trim() && !l.startsWith("#")).map((l) => { const w = l.trim().split(/\s+/); return [w[0], w]; }));
    const a = rowsOf(oldRows), b = rowsOf(fs.readFileSync(path.join(DIR, "expected.txt"), "utf8"));
    for (const [name, w] of a) {
      const v = b.get(name);
      if (!v) lines.push(`expected.txt drops ${name} (weaker)`);
      else if (w[1] !== v[1]) lines.push(`${name} expects ${v[1]} instead of ${w[1]}`);
      else if (w[3] === "fast" && v[3] !== "fast") lines.push(`${name} moves to ${v[3]} (weaker)`);
    }
  }
  const oldMut = old("mutations.txt");
  if (oldMut !== null) {
    // The whole block text by id (review r7): a rewritten body is a policy change too.
    const blocksOf = (t) => new Map(t.split(/\n(?=## )/).filter((c) => c.startsWith("## ")).map((c) => [c.split(" ")[1], c.trim()]));
    const a = blocksOf(oldMut), b = blocksOf(fs.readFileSync(path.join(DIR, "mutations.txt"), "utf8"));
    for (const [id, text] of a) {
      if (!b.has(id)) lines.push(`mutations.txt drops block ${id} (weaker)`);
      else if (b.get(id) !== text) lines.push(`mutations.txt block ${id} changed (weaker unless reviewed)`);
    }
    for (const id of b.keys()) if (!a.has(id)) lines.push(`mutations.txt adds block ${id}`);
  }
  return lines.length ? lines : ["no change to cfgs.txt, the schema, expected.txt or mutations.txt against HEAD"];
}

function main(argv) {
  if (argv[0] === "--apply-mutant") {
    applyMutant(argv[1], argv[2]);
    return 0;
  }
  if (argv[0] === "--mutant-of") {
    for (const [id, inv] of MUTANTS[argv[1]] || []) console.log(`${id} ${inv}`);
    return 0;
  }
  if (argv[0] === "--distinct-of") {
    if (DISTINCT[argv[1]] !== undefined) console.log(DISTINCT[argv[1]]);
    return 0;
  }
  const check = argv.includes("--check");
  const bytes = fs.readFileSync(path.join(DIR, "cfgs.txt"));
  const early = byteProblems(bytes);
  if (early.length) {
    for (const p of early) (check ? console.log : console.error)(`MANIFEST: ${p}`);
    return 1;
  }
  const spec = parse(bytes.toString("utf8"));
  const problems = [...spec.problems];
  const rendered = new Map();
  for (const cfg of spec.cfgs.values()) {
    const out = render(spec, cfg);
    rendered.set(cfg.name, out);
    problems.push(...out.problems);
  }
  if (!check) {
    if (problems.length) { for (const p of problems) console.error(`MANIFEST: ${p}`); return 1; }
    for (const [name, out] of rendered) fs.writeFileSync(path.join(DIR, `${name}.cfg`), out.text);
    console.log(`wrote ${rendered.size} cfgs`);
    return 0;
  }
  for (const [name, out] of rendered) {
    const file = path.join(DIR, `${name}.cfg`);
    const current = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null;
    if (current !== out.text) problems.push(`${name}.cfg is not what cfgs.txt generates at ${name}.cfg:1. Fix: change cfgs.txt, not the cfg, and run node .agents/skills/formal-scheduler/gen-cfgs.js`);
  }
  for (const file of fs.readdirSync(DIR).filter((f) => f.endsWith(".cfg"))) {
    if (!rendered.has(file.slice(0, -4))) problems.push(`${file} is not described in cfgs.txt at ${file}:1. Fix: describe it in cfgs.txt and generate it, or delete it`);
  }
  for (const line of policySummary(rendered)) console.log(`POLICY: ${line}`);
  problems.push(...manifestProblems(spec, rendered));
  if (problems.length) { for (const p of problems.sort()) console.log(`MANIFEST: ${p}`); return 1; }
  console.log(`MANIFEST: OK (${rendered.size} cfgs are what cfgs.txt generates; expected.txt, mutations.txt and the spec agree)`);
  return 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));
module.exports = { parse, render, OMITS, CONSTRAINTS, MUTANTS, FAST, FLOORS, DISTINCT };
