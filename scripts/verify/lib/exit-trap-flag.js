"use strict";
// SHELL-EXIT-TRAP (#139). macOS /bin/bash 3.2 under set -e enters an EXIT trap with $? = 0 after a set -u death (an
// unbound variable), and the script exits with the trap's last status, so a trap that ends in a command that succeeds
// turns the death into exit 0. The fix is a completion flag: the script sets NAME=true once it reaches its verdict,
// and the trap turns a 0 status into 1 while NAME is not true (LOCAL_BUILD_DONE in scripts/build/local-build.sh).
//
// The rule, per shell file read with the shell parser (scripts/verify/lib/shell-ast.js):
//   - the file turns on errexit: a "set" word -<letters with e> or "-o errexit" before any "--", or a #! line with
//     such a word;
//   - and it runs "trap <action> ... EXIT" (EXIT, SIGEXIT or 0, any case), an action other than "" and "-", outside a
//     $( ), which bash 3.2 runs without errexit.
// Each such trap must read the status and a completion flag: its action, or a function of this file that the action
// calls (and the functions those call), reads $? and a variable that this file sets to the literal true somewhere. An
// action that is not a literal (it holds an expansion) cannot be read and is refused. The escape is
// "# exit-trap-ok: <reason>" after the trap on its last line (a reason is required), for a flag the file cannot show
// (a handler in a sourced file) or a trap that a "set +e" covers.
// Not caught: a flag that is read but never tested against the trap's status, a trap set through eval or a variable
// command, errexit turned on by a caller (SHELLOPTS, bash -e script) or by a "set -e" inside a $( ), and a "set +e"
// that covers the trap.
const { visit, literal, parseShell, markedBy } = require("./shell-ast");

const ERREXIT_WORD = /^-[A-Za-z]*e[A-Za-z]*$/;

function setsErrexit(source, calls) {
  const first = source.replace(/^﻿/, "").split("\n", 1)[0];
  if (first.startsWith("#!") && first.slice(2).trim().split(/\s+/).slice(1).some((word) => ERREXIT_WORD.test(word))) return true;
  return calls.some((call) => {
    const words = call.args.map(literal);
    if (words[0] !== "set") return false;
    for (let i = 1; i < words.length && words[i] !== "--"; i += 1) {
      if (words[i] !== null && ERREXIT_WORD.test(words[i])) return true;
      if (words[i] !== null && /^-[A-Za-z]*o$/.test(words[i]) && words[i + 1] === "errexit") return true;
    }
    return false;
  });
}

// The words of an EXIT trap after "trap" and any "--": [action, ...signals], or null for another command.
function exitTrap(call) {
  const words = call.args.map(literal);
  if (words[0] !== "trap") return null;
  let at = 1;
  if (words[at] === "--") at += 1;
  if (at >= words.length - 1) return null;
  if (words[at] === "-" || words[at] === "" || (words[at] !== null && /^-[lp]$/.test(words[at]))) return null;
  return words.slice(at + 1).some((signal) => signal !== null && /^(?:(?:SIG)?EXIT|0)$/i.test(signal)) ? words.slice(at) : null;
}

// bash 3.2 runs a $( ) without errexit, so a set -u death there exits 1 whatever its EXIT trap does (measured).
function inCommandSubstitution(parsed, node) {
  for (let up = parsed.parent(node); up !== null; up = parsed.parent(up)) if (up.type === "CmdSubst") return true;
  return false;
}

// The variable names a piece of code reads and the commands it calls.
function readsAndCalls(node) {
  const reads = new Set();
  const calls = new Set();
  visit(node, (inner) => {
    if (inner.type === "ParamExp" && inner.param) reads.add(inner.param.value);
    if (inner.type === "CallExpr" && inner.args.length > 0) {
      const name = literal(inner.args[0]);
      if (name !== null) calls.add(name);
    }
  });
  return { reads, calls };
}

// [{line, why}] for each EXIT trap of a set -e file that reads no completion flag. A file the parser cannot read has
// no hit here; SHELL-EARLY-EXIT refuses it.
function exitTrapHits(source) {
  const parsed = parseShell(source, "SHELL-EXIT-TRAP");
  if (!parsed.ok || !setsErrexit(source, parsed.calls)) return [];
  const functions = new Map();
  const flags = new Set();
  visit(parsed.tree, (node) => {
    if (node.type === "FuncDecl") functions.set(node.name.value, node.body);
    if (node.type === "Assign" && node.name && node.value && !node.append && literal(node.value) === "true") flags.add(node.name.value);
  });
  const hits = [];
  for (const call of parsed.calls) {
    const trap = exitTrap(call);
    if (trap === null || inCommandSubstitution(parsed, call) || markedBy(parsed, call, "exit-trap-ok") !== null) continue;
    const line = parsed.lineAt(call.start);
    if (trap[0] === null) { hits.push({ line, why: "its action holds an expansion, so the lint cannot read it" }); continue; }
    const action = parseShell(trap[0], "SHELL-EXIT-TRAP");
    if (!action.ok) { hits.push({ line, why: "its action is not shell the parser reads (" + action.error + ")" }); continue; }
    const reads = new Set();
    const seen = new Set();
    const queue = [action.tree];
    while (queue.length > 0) {
      const found = readsAndCalls(queue.shift());
      found.reads.forEach((name) => reads.add(name));
      for (const name of found.calls) if (functions.has(name) && !seen.has(name)) { seen.add(name); queue.push(functions.get(name)); }
    }
    if (!reads.has("?")) hits.push({ line, why: "neither its action nor a function it calls reads $?" });
    else if (![...reads].some((name) => flags.has(name))) hits.push({ line, why: "neither its action nor a function it calls reads a variable this file sets to true" });
  }
  return hits;
}

function exitTrapMessage(file, line, why) {
  return `SHELL-EXIT-TRAP: this set -e script sets an EXIT trap that reads no completion flag (${why}), so under macOS /bin/bash 3.2 a set -u death enters the trap with $? = 0 and the script exits 0 (#139), at ${file}:${line}. Fix: set NAME=false before the trap and NAME=true once the run reaches its verdict (before each exit 0 and at the end), and in the trap turn a 0 status into 1 while NAME is not true, as LOCAL_BUILD_DONE does in scripts/build/local-build.sh; when the file cannot show the flag (the handler lives in a sourced file), end the trap's line with "# exit-trap-ok: <reason>".`;
}

module.exports = { exitTrapHits, exitTrapMessage };
