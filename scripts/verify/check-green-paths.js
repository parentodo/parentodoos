#!/usr/bin/env node
"use strict";
// Check 22: a gate script may not go green without a verdict.
// GREEN-PATH         in a scripts/verify/checks.d script, an "exit 0", a bare "exit" or an "exit <expansion>" that is not
//                    the script's last top-level statement. It ends the check before, or instead of, its verdict.
//                    "Nothing staged to judge" goes through select_staged (scripts/verify/lib/select.sh), and a
//                    success is written as a fall-through to the end of the script.
// SWALLOWED-RESULT   in checks.d, run-checks.sh, run-merge-gate.sh, scripts/build/local-build.sh, lib/select.sh and
//                    preflight/script-test-files.sh (the list of script tests the gate and the red proof share),
//                    "A || B" where B erases A's status (true, :, exit 0, return 0, an assignment that keeps no
//                    failure, a print) and A is a command whose status is a result. "|| status=$?" and "|| rc=1"
//                    keep it only when the variable is read afterwards. Kept by construction: a test, a print or a
//                    cleanup on the left (so the descriptor-3 idiom, { printf ... >&3; } 2>/dev/null || printf ...
//                    >&2), and a print inside a command substitution, where it is data (x="$(cmd || echo dirty)").
//                    A number printed there is not data: "$(cmd || echo 0)" turns an error into a count.
//                    "|| rc=1" inside a subshell, a pipeline element, a command or process substitution or a
//                    background job keeps the status only when rc is read inside that part: the variable is gone
//                    when the part ends. "! cmd" as a statement of its own is a hit: set -e never stops on it.
//                    "set +e" and "set +o errexit" are hits of this rule too: every later failure would pass. Its
//                    marker silences every later line of the file, so the reason must hold the words "every later
//                    line". A checks.d script whose first command is not "set -e" (-euo pipefail, -o errexit) is a
//                    hit that no marker silences.
// Either is silenced only by "# green-ok: <reason>" at the end of the line where the flagged statement ends, and the
// number of silenced hits per rule per file must equal scripts/verify/green-ok-counts.json, so a new marker fails
// until the same commit raises the count. A marker never silences an exit that a staged listing guards (git diff
// --cached, changed-paths.js --staged, a variable assigned from one, SELECTED, SELECT_SCOPE): select_staged is the one
// way to skip.
// A marker that silences nothing is a finding too.
// Not seen: a swap in one commit (one silenced site fixed, another silenced, the count unchanged); an early return
// inside a node script that a check execs; "return 0" in a checks.d function; a sourced scripts/build/lib file; a
// result lost without "||": "cmd && ...", "if ! cmd; then <no failure>; fi", "local x=$(cmd)"; a print through a
// function ("cmd || say ..."); a status saved in a function that is called from a pipeline or a subshell.
//   --staged   runs when a scoped file, the count file or this checker is staged; then reads the whole scope from the index
//   --all      the scope as the files of PARENTODO_CHECK_ROOT hold it
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { visit, literal, parseShell, markedBy, markerReason } = require("./lib/shell-ast");
const { selectStaged, SelectError } = require("./lib/select");
const { duplicateKey } = require("./check-arch-ratchet-raise");

const ROOT = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
const CHECKS = "scripts/verify/checks.d/*.sh";
// Git pathspecs, the one list: the files to scan and the --staged trigger both come from it.
const SCOPE = {
  "GREEN-PATH": [CHECKS],
  "SWALLOWED-RESULT": [CHECKS, "scripts/verify/run-checks.sh", "scripts/verify/run-merge-gate.sh", "scripts/build/local-build.sh", "scripts/verify/lib/select.sh", "scripts/verify/preflight/script-test-files.sh"],
};
const COUNTS = "scripts/verify/green-ok-counts.json";
const SELF = ["scripts/verify/check-green-paths.js", "scripts/verify/lib/shell-ast.js", "scripts/verify/shell-parser"];
const MARKER = "green-ok";

const TESTS = new Set(["[", "test"]);
const PRINTS = new Set(["echo", "printf"]);
const CLEANUPS = new Set(["rm", "rmdir", "touch", "kill"]);

// A word as text, with "$" where an expansion sits.
function rough(word) {
  const text = (parts) => parts.map((part) => (part.type === "Lit" || part.type === "SglQuoted" ? part.value : part.type === "DblQuoted" ? text(part.parts) : "$")).join("");
  return text(word.parts);
}
const nameOf = (call) => (call.args.length > 0 ? (literal(call.args[0]) ?? "").replace(/^.*\//, "") : "");

// The name of the first command in x whose exit status is a result, or null: a test, a print, a cleanup, and a list,
// group or pipeline of only those, are not results.
function resultIn(x, ops) {
  if (x === null || typeof x !== "object") return null;
  if (Array.isArray(x)) { for (const one of x) { const found = resultIn(one, ops); if (found) return found; } return null; }
  if (x.type === "Stmt") return resultIn(x.cmd, ops);
  if (x.type === "TestClause" || x.type === "ArithmCmd") return null;
  if (x.type === "BinaryCmd") return resultIn(x.x, ops) ?? resultIn(x.y, ops);
  if (x.type === "Block" || x.type === "Subshell") return resultIn(x.stmts, ops);
  if (x.type !== "CallExpr") return "the " + x.type.replace(/Clause$|Cmd$/, "").toLowerCase() + " before it";
  if (x.args.length === 0) {
    let inner = null;
    visit(x.assigns, (node) => { if (inner === null && node.type === "CmdSubst") inner = resultIn(node.stmts, ops) ?? "the command substitution"; });
    return inner;
  }
  const name = nameOf(x);
  const words = x.args.map(literal);
  if (TESTS.has(name) || PRINTS.has(name) || CLEANUPS.has(name)) return null;
  if (name === "git" && words[1] === "worktree" && (words[2] === "remove" || words[2] === "prune")) return null;
  if (name === "git" && words[1] === "-C" && words[3] === "worktree" && (words[4] === "remove" || words[4] === "prune")) return null;
  return name || "the command before it";
}

// What "|| y" writes when y erases the status before it, or null when y keeps a failure or does other work.
function eraser(y) {
  const call = y.cmd;
  if (!call || call.type !== "CallExpr") return null;
  if (call.args.length === 0) {
    const keeps = (assign) => {
      if (!assign.value) return false;
      let reads = false;
      visit(assign.value, (node) => { if (node.type === "ParamExp" && node.param && node.param.value === "?") reads = true; });
      return reads || /^[1-9][0-9]*$/.test(literal(assign.value) ?? "");
    };
    if (call.assigns.length === 0 || call.assigns.some(keeps)) return null;
    return call.assigns.map((assign) => assign.name.value + "=" + (assign.value ? rough(assign.value) : "")).join(" ");
  }
  const words = call.args.map(literal);
  if (words.length === 1 && (words[0] === "true" || words[0] === ":")) return words[0];
  if ((words[0] === "exit" || words[0] === "return") && words.length === 2 && words[1] === "0") return words[0] + " 0";
  if (PRINTS.has(nameOf(call))) return nameOf(call) + " ...";
  return null;
}

// The names "|| y" saves a failure in ("|| status=$?", "|| rc=1"): the status is kept only if one of them is read later.
function savedIn(y) {
  const call = y.cmd;
  if (!call || call.type !== "CallExpr" || call.args.length > 0) return [];
  return call.assigns.filter((assign) => assign.name).map((assign) => assign.name.value);
}

// The number a print writes and nothing else ("echo 0", "printf '%s\n' 0"), or null.
function printedNumber(call) {
  let words = call.args.slice(1).map(literal);
  while (/^-[neE]+$/.test(words[0] ?? "")) words = words.slice(1);
  if (nameOf(call) === "printf" && (words[0] ?? "").includes("%")) words = words.slice(1);
  return words.length > 0 && words.every((word) => /^-?\d+$/.test(word ?? "")) ? words.join(" ") : null;
}

// True for a statement that turns errexit on: "set -e", "set -euo pipefail", "set -o errexit".
function errexitOn(stmt) {
  if (stmt.negated || stmt.background || !stmt.cmd || stmt.cmd.type !== "CallExpr") return false;
  const words = stmt.cmd.args.map(literal);
  return words[0] === "set" && words.slice(1).some((word, i, rest) => /^-[A-Za-z]*e[A-Za-z]*$/.test(word ?? "") || (word === "-o" && rest[i + 1] === "errexit"));
}

// "set +e", "set +eu" or "set +o errexit".
function errexitOff(call) {
  const words = call.args.map(literal);
  if (words[0] !== "set") return null;
  for (let i = 1; i < words.length; i += 1) {
    if (words[i] === "+o" && words[i + 1] === "errexit") return "set +o errexit";
    if (/^\+[A-Za-z]*e/.test(words[i] ?? "") && words[i] !== "+o") return "set " + words[i];
  }
  return null;
}

// Every finding in one file. Pure: source text in, findings out.
//   { rule, file, line, kind, what, of, silenced }
//   kind  "exit" | "swallow" | "unread" | "lost" | "count" | "negated" | "errexit-off": a hit, silenced or not;
//         "staged-exit" | "staged-swallow" | "no-errexit": a hit no marker silences;
//         "orphan" | "no-reason": a marker that silences nothing; "unparsable"
// rules: the rules that scan this file; problems with the file itself go under the first.
function findings(file, source, rules) {
  const parsed = parseShell(source, rules[0]);
  if (!parsed.ok) return [{ rule: rules[0], file, line: parsed.line, kind: "unparsable", what: parsed.error, silenced: false }];
  const { tree, ops, parent, lineAt } = parsed;

  const stagedCall = (call) => {
    const words = call.args.map(rough);
    return (nameOf(call) === "git" && words.includes("diff") && (words.includes("--cached") || words.includes("--staged")))
      || (words.some((word) => /(^|\/)changed-paths\.js$/.test(word)) && words.includes("--staged"));
  };
  const holds = (node, test) => { let found = false; visit(node, (inner) => { if (!found && test(inner)) found = true; }); return found; };
  const listsStaged = (node) => holds(node, (inner) => inner.type === "CallExpr" && inner.args.length > 0 && stagedCall(inner));
  const stagedNames = new Set(["SELECTED", "SELECT_SCOPE"]);
  visit(tree, (node) => {
    if (node.type === "Assign" && node.name && node.value && holds(node.value, (inner) => inner.type === "CmdSubst" && listsStaged(inner))) stagedNames.add(node.name.value);
  });
  const readsStaged = (node) => listsStaged(node) || holds(node, (inner) => inner.type === "ParamExp" && inner.param && stagedNames.has(inner.param.value));
  // True when a condition on the way to node (the left of its && or ||, an enclosing if, case or loop) reads a staged listing.
  const stagedGuard = (node) => {
    for (let below = node, up = parent(node); up !== null; below = up, up = parent(up)) {
      if (up.type === "BinaryCmd" && (up.op === ops.or || up.op === ops.and) && up.y === below && readsStaged(up.x)) return true;
      if (up.type === "IfClause" && !(up.cond || []).includes(below) && readsStaged(up.cond)) return true;
      if (up.type === "CaseClause" && readsStaged(up.word)) return true;
      if (up.type === "WhileClause" && !(up.cond || []).includes(below) && readsStaged(up.cond)) return true;
    }
    return false;
  };

  const above = (node, test) => { for (let up = parent(node); up !== null; up = parent(up)) if (test(up)) return up; return null; };
  // True when name is read where the statement at node can reach it: after it, anywhere in a loop around it, or, for
  // a statement in a function, anywhere in the file (a function runs where it is called, not where it is written).
  // within: the part of the script whose variables are gone when it ends (partAround), or null. Only a read inside it counts.
  const readLater = (node, name, within) => {
    const loop = above(node, (up) => up.type === "WhileClause" || up.type === "ForClause");
    const everywhere = above(node, (up) => up.type === "FuncDecl") !== null;
    const inside = (read) => within === null || (read.start >= within.start && read.end <= within.end);
    const reaches = (read) => inside(read) && (everywhere || read.start >= node.end || (loop !== null && read.start >= loop.start && read.end <= loop.end));
    return holds(tree, (inner) => {
      if (inner.type === "ParamExp") return Boolean(inner.param) && inner.param.value === name && reaches(inner);
      return inner.type === "Word" && literal(inner) === name && above(inner, (up) => /Arithm/.test(up.type)) !== null && reaches(inner);
    });
  };

  // The part around node that runs in a shell of its own, so a variable set in it is gone when it ends: bash runs
  // every element of a pipeline that way too. A loop fed by a redirect ("done < <(cmd)") is not one.
  const PARTS = { Subshell: "a subshell", CmdSubst: "a command substitution", ProcSubst: "a process substitution" };
  const piped = (up) => up.type === "BinaryCmd" && (up.op === ops.pipe || up.op === ops.pipeAll);
  const partAround = (node) => above(node, (up) => Object.hasOwn(PARTS, up.type) || piped(up) || (up.type === "Stmt" && up.background));
  const partName = (part) => PARTS[part.type] ?? (piped(part) ? "a pipeline" : "a background job");

  const hits = [];
  const out = [];
  if (rules.includes("SWALLOWED-RESULT")) {
    if (file.startsWith("scripts/verify/checks.d/") && (tree.stmts.length === 0 || !errexitOn(tree.stmts[0]))) {
      out.push({ rule: "SWALLOWED-RESULT", file, line: tree.stmts.length > 0 ? lineAt(tree.stmts[0].start) : 1, kind: "no-errexit", what: "", of: null, silenced: false });
    }
    visit(tree, (node, up) => {
      if (node.type === "Stmt" && node.negated) {
        // "! cmd" is read when it is a condition or an operand of && or ||.
        if (up.type === "BinaryCmd" && (up.op === ops.and || up.op === ops.or)) return;
        if ((up.type === "IfClause" || up.type === "WhileClause") && (up.cond || []).includes(node)) return;
        const of = resultIn(node.cmd, ops);
        if (of !== null) hits.push({ rule: "SWALLOWED-RESULT", node, kind: "negated", what: '"! ' + of + ' ..."', of });
        return;
      }
      if (node.type !== "BinaryCmd" || node.op !== ops.or) return;
      const of = resultIn(node.x, ops);
      if (of === null) return;
      const erased = eraser(node.y);
      if (erased === null) {
        const saved = savedIn(node.y);
        if (saved.length === 0) return;
        const part = partAround(node);
        if (saved.some((name) => readLater(node, name, part))) return;
        const what = '"|| ' + saved[0] + '=..."';
        if (part === null) hits.push({ rule: "SWALLOWED-RESULT", node, kind: "unread", what, of, name: saved[0] });
        else hits.push({ rule: "SWALLOWED-RESULT", node, kind: "lost", what, of, name: saved[0], where: partName(part) });
        return;
      }
      // A print inside a command substitution is data for the caller (x="$(cmd || echo dirty)"), not a lost status,
      // unless it prints a number: "$(grep -c x f || echo 0)" reads a grep error as a count of 0.
      if (PRINTS.has(nameOf(node.y.cmd)) && above(node, (up) => up.type === "CmdSubst" || up.type === "ProcSubst")) {
        const number = printedNumber(node.y.cmd);
        if (number !== null) hits.push({ rule: "SWALLOWED-RESULT", node, kind: "count", what: '"|| ' + nameOf(node.y.cmd) + " " + number + '"', of, number });
        return;
      }
      const staged = erased === "exit 0" && (readsStaged(node.x) || stagedGuard(node));
      hits.push({ rule: "SWALLOWED-RESULT", node, kind: staged ? "staged-swallow" : "swallow", what: '"|| ' + erased + '"', of });
    });
    for (const call of parsed.calls) {
      const off = errexitOff(call);
      if (off !== null) hits.push({ rule: "SWALLOWED-RESULT", node: call, kind: "errexit-off", what: '"' + off + '"', of: null });
    }
  }
  if (rules.includes("GREEN-PATH")) {
    const last = tree.stmts[tree.stmts.length - 1];
    for (const call of parsed.calls) {
      if (literal(call.args[0]) !== "exit") continue;
      const status = call.args.length === 1 ? "" : literal(call.args[1]);
      if (status !== null && status !== "" && status !== "0") continue;
      const stmt = parent(call);
      if (stmt === last) continue;
      const list = parent(stmt);
      if (list !== null && list.type === "BinaryCmd" && list.op === ops.or && list.y === stmt) {
        // "x || exit" leaves with x's failure, and "result || exit 0" is SWALLOWED-RESULT's hit.
        if (status === "" || (status === "0" && rules.includes("SWALLOWED-RESULT") && resultIn(list.x, ops) !== null)) continue;
      }
      const what = status === "" ? 'a bare "exit"' : status === "0" ? '"exit 0"' : '"exit ' + rough(call.args[1]) + '"';
      hits.push({ rule: "GREEN-PATH", node: call, kind: stagedGuard(call) ? "staged-exit" : "exit", what, of: null });
    }
  }

  // One marker silences one hit: the last one that ends before it on its line.
  const silenced = new Set();
  const weak = new Set();
  for (const comment of parsed.comments) {
    const reason = markerReason(comment, MARKER);
    if (reason === null) continue;
    const line = lineAt(comment.hash.offset);
    if (reason === "") { out.push({ rule: rules[0], file, line, kind: "no-reason", what: "", of: null, silenced: false }); continue; }
    const marked = hits.filter((hit) => markedBy(parsed, hit.node, MARKER) === comment).sort((a, b) => b.node.end - a.node.end)[0];
    if (!marked) out.push({ rule: rules[0], file, line, kind: "orphan", what: "", of: null, silenced: false });
    // A marker on "set +e" silences every later line of the file, so its reason has to say so.
    else if (marked.kind === "errexit-off" && !/every later line/i.test(reason)) weak.add(marked);
    else if (!marked.kind.startsWith("staged-")) silenced.add(marked);
  }
  for (const hit of hits) out.push({ rule: hit.rule, file, line: lineAt(hit.node.start), kind: hit.kind, what: hit.what, of: hit.of, name: hit.name, where: hit.where, number: hit.number, weak: weak.has(hit), silenced: silenced.has(hit) });
  return out.sort((a, b) => a.line - b.line);
}

const RAISE = 'end the line with "# green-ok: <why>" and raise this file\'s count in ' + COUNTS + " in the same commit";
function message(found) {
  const at = "at " + found.file + ":" + found.line;
  const selectFix = "call select_staged <ID> -- <pathspec> in the --staged arm (source scripts/verify/lib/select.sh), which records the skip";
  switch (found.kind) {
    case "unparsable":
      return found.rule + ": the shell parser cannot read this file (" + found.what + "), so its exits and its \"||\" lists cannot be checked, " + at + ". Fix: correct the syntax there (bash -n " + found.file + " shows bash's reading).";
    case "exit":
      return "GREEN-PATH: " + found.what + " ends the check before its last statement, so a mistake on this path reads as green, " + at + ". Fix: when nothing is staged to judge, " + selectFix + "; for a success, let the script fall through to its end (if [ \"$status\" -ne 0 ]; then ...; exit 1; fi); when the exit is right, " + RAISE + " (rules > GREEN-PATH).";
    case "staged-exit":
      return "GREEN-PATH: " + found.what + " under a staged listing ends the check when nothing is staged, and no \"# green-ok\" marker silences that, " + at + ". Fix: " + selectFix + ".";
    case "swallow":
      return "SWALLOWED-RESULT: " + found.what + " throws away the exit of " + found.of + ", so its failure reads as success, " + at + ". Fix: keep the status (out=\"$(cmd)\" || rc=$?) and fail on the values that mean an error (for grep: 2 or more); when the result decides nothing (a print, a cache), " + RAISE + " (rules > SWALLOWED-RESULT).";
    case "unread":
      return "SWALLOWED-RESULT: " + found.what + " saves the exit of " + found.of + " in " + found.name + ", and nothing reads " + found.name + " after it, so its failure reads as success, " + at + ". Fix: fail on the saved status (if [ \"$" + found.name + "\" -ne 0 ]; then ...; exit 1; fi), or end the script with exit \"$" + found.name + "\"; when the result decides nothing, " + RAISE + " (rules > SWALLOWED-RESULT).";
    case "lost":
      return "SWALLOWED-RESULT: " + found.what + " saves the exit of " + found.of + " in " + found.name + " inside " + found.where + ", and a variable set there is gone when that part ends, so its failure reads as success, " + at + ". Fix: keep the assignment in the script's own shell (feed a loop with \"done < <(cmd)\" in place of \"cmd | while\", write { ...; } in place of ( ... )), or read " + found.name + " inside that part and end the part with it; when the result decides nothing, " + RAISE + " (rules > SWALLOWED-RESULT).";
    case "count":
      return "SWALLOWED-RESULT: " + found.what + " turns a failure of " + found.of + " into the number " + found.number + ", so an error reads as a count, " + at + ". Fix: keep the status (n=\"$(cmd)\" || rc=$?) and fail on the values that mean an error (for grep: 2 or more; 1 is \"no match\"); when the number is right for every failure, " + RAISE + " (rules > SWALLOWED-RESULT).";
    case "negated":
      return "SWALLOWED-RESULT: " + found.what + " is a statement of its own, and set -e never stops on a \"!\" statement, so the script goes on whether " + found.of + " passed or failed, " + at + ". Fix: say what a failure means (if ! cmd; then <print the finding>; exit 1; fi), or drop the \"!\" when the command has to pass; when the result decides nothing, " + RAISE + " (rules > SWALLOWED-RESULT).";
    case "no-errexit":
      return "SWALLOWED-RESULT: the check does not start with \"set -e\", so a command that fails in it does not stop it and the check can end green, " + at + ". Fix: make \"set -euo pipefail\" the first command of " + found.file + ".";
    case "errexit-off":
      return "SWALLOWED-RESULT: " + found.what + " lets every command after it fail without stopping the script, so a failure reads as success" + (found.weak ? ", and its \"# green-ok\" reason does not say that the marker silences every later line of this file" : "") + ", " + at + ". Fix: keep set -e and take the one status that is a result (out=\"$(cmd)\" || rc=$?); when the script must go on past failures, end the line with \"# green-ok: every later line ...\" and say how each status after it is still read (the marker silences every later line of this file, so the reason must hold those three words), then raise this file's count in " + COUNTS + " in the same commit (rules > SWALLOWED-RESULT).";
    case "staged-swallow":
      return "SWALLOWED-RESULT: " + found.what + " after " + found.of + " on a staged listing ends the check when nothing matches and when " + found.of + " fails alike, and no \"# green-ok\" marker silences that, " + at + ". Fix: " + selectFix + ".";
    case "no-reason":
      return found.rule + ": the \"# green-ok\" comment gives no reason, so it silences nothing, " + at + ". Fix: write \"# green-ok: <why this exit or this || is right>\", or delete the comment.";
    default:
      return found.rule + ": the \"# green-ok\" comment silences nothing: no GREEN-PATH or SWALLOWED-RESULT hit ends on its line before it, " + at + ". Fix: delete the comment and lower this file's count in " + COUNTS + "; a marker goes at the end of the line where the flagged statement ends.";
  }
}

const key = (rule, file) => rule + "\n" + file;

// Silenced hits per rule per file, as Map<"rule\nfile", count>.
function silencedCounts(all) {
  const counts = new Map();
  for (const found of all) if (found.silenced) counts.set(key(found.rule, found.file), (counts.get(key(found.rule, found.file)) ?? 0) + 1);
  return counts;
}

// The count file: { comment, rules: { <rule>: { <file>: { count: <int >= 1> } } } }. { counts, lineOf } or { problem }.
function parseCounts(text) {
  const bad = (what, line = 1) => ({ problem: "GREEN-PATH: " + COUNTS + " " + what + ", so the green-ok markers cannot be counted, at " + COUNTS + ":" + line + ". Fix: keep the shape { \"rules\": { \"<rule>\": { \"<file>\": { \"count\": <number of markers> } } } } with one entry per file." });
  let doc;
  try { doc = JSON.parse(text); } catch (error) { return bad("is not JSON (" + error.message + ")"); }
  const twice = duplicateKey(text);
  if (twice) return bad("lists \"" + twice.key + "\" twice under " + (twice.path || "the top level"), twice.line);
  if (doc === null || typeof doc !== "object" || doc.rules === null || typeof doc.rules !== "object" || Array.isArray(doc.rules)) return bad("has no \"rules\" object");
  const counts = new Map();
  const lineOf = (rule, file) => {
    const from = text.indexOf(JSON.stringify(rule));
    const at = from < 0 ? -1 : text.indexOf(JSON.stringify(file), from);
    return at < 0 ? 1 : text.slice(0, at).split("\n").length;
  };
  for (const [rule, files] of Object.entries(doc.rules)) {
    if (!Object.hasOwn(SCOPE, rule)) return bad("names the rule \"" + rule + "\", which is not GREEN-PATH or SWALLOWED-RESULT", lineOf(rule, rule));
    for (const [file, entry] of Object.entries(files ?? {})) {
      if (entry === null || typeof entry !== "object" || !Number.isInteger(entry.count) || entry.count < 1) return bad("gives " + file + " a count that is not a whole number of 1 or more (a file with no marker has no entry)", lineOf(rule, file));
      counts.set(key(rule, file), entry.count);
    }
  }
  return { counts, lineOf };
}

// The ratchet. Pure: for every (rule, file) on either side, the silenced hits must equal the declared count.
function ratchet({ all, declared, lineOf }) {
  const actual = silencedCounts(all);
  const messages = [];
  for (const id of [...new Set([...actual.keys(), ...declared.keys()])].sort()) {
    const [rule, file] = id.split("\n");
    const has = actual.get(id) ?? 0;
    const says = declared.get(id) ?? 0;
    if (has === says) continue;
    const fix = has === 0 ? "delete that entry (the file has no such marker now)"
      : has > says ? "set the count to " + has + " in the same commit as the marker (rules > " + rule + " > " + file + " > count)"
      : "lower the count to " + has + " in the same commit that removed the marker";
    messages.push(rule + ": " + file + " has " + has + " \"# green-ok\" on a " + rule + " hit and " + COUNTS + " says " + says + ", at " + COUNTS + ":" + lineOf(rule, file) + ". Fix: " + fix + ".");
  }
  return messages;
}

function git(args) {
  return execFileSync("git", args, { cwd: ROOT, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}

// The content of a file git lists. A file that cannot be read throws: it is never an empty file with no finding.
function read(mode, file) {
  return mode === "--staged" ? git(["show", ":" + file]) : fs.readFileSync(path.join(ROOT, file), "utf8");
}

const unread = (rule, file, error) => rule + ": " + file + " could not be read (" + String(error.stderr || error.message).trim().split("\n")[0] + "), so nothing in it was checked, at " + file + ":1. Fix: run git status, restore the file (git checkout -- " + file + ") or stage its removal, then run the same command again.";

function run(mode) {
  if (mode === "--staged") {
    const selection = selectStaged({ root: ROOT, id: "GREEN-PATH", pathspecs: [...new Set(Object.values(SCOPE).flat()), COUNTS, ...SELF] });
    if (selection.kind === "skip") return [];
  }
  const messages = [];
  const rulesOf = new Map();
  for (const [rule, pathspecs] of Object.entries(SCOPE)) {
    for (const pathspec of pathspecs) {
      const files = git(["ls-files", "-z", "--", pathspec]).split("\0").filter(Boolean);
      // --all only: a staged tree under test may hold one check and nothing else.
      if (files.length === 0 && mode === "--all") {
        messages.push(rule + ": the pathspec " + pathspec + " matches no tracked file, so nothing there is scanned and a silent green in it would pass, at scripts/verify/check-green-paths.js:1. Fix: write the path the file has now in SCOPE of scripts/verify/check-green-paths.js.");
      }
      for (const file of files) rulesOf.set(file, [...(rulesOf.get(file) ?? []), rule]);
    }
  }
  const all = [];
  for (const [file, rules] of [...rulesOf].sort(([a], [b]) => (a < b ? -1 : 1))) {
    try {
      all.push(...findings(file, read(mode, file), rules));
    } catch (error) {
      if (/^[A-Z-]+:PARSER_/.test(error.message)) throw error;
      messages.push(unread(rules[0], file, error));
    }
  }
  for (const found of all) if (!found.silenced) messages.push(message(found));
  // No count file is the same as one with no entry: every marker then fails the ratchet.
  let counts = '{ "rules": {} }';
  try {
    if (git(["ls-files", "--", COUNTS]).trim() !== "") counts = read(mode, COUNTS);
  } catch (error) {
    return [...messages, unread("GREEN-PATH", COUNTS, error)];
  }
  const parsed = parseCounts(counts);
  if (parsed.problem) messages.push(parsed.problem);
  else messages.push(...ratchet({ all, declared: parsed.counts, lineOf: parsed.lineOf }));
  return messages;
}

function main(argv) {
  const mode = argv[0];
  if (argv.length !== 1 || (mode !== "--staged" && mode !== "--all")) {
    console.error("usage: check-green-paths.js --staged|--all");
    return 2;
  }
  let messages;
  try {
    messages = run(mode);
  } catch (error) {
    // A parser that cannot be installed or trusted, and a staged listing that failed, are already one finding line.
    if (!(error instanceof SelectError) && !/^[A-Z-]+:PARSER_/.test(error.message)) throw error;
    messages = [error.message];
  }
  for (const line of messages) console.log(line);
  return messages.length > 0 ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { findings, message, silencedCounts, parseCounts, ratchet, SCOPE, COUNTS };
