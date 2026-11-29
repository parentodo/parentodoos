#!/usr/bin/env node
"use strict";
// What a chain lands that no unlanded independent link changed (receipt-chain.sh, chain_landing_ok).
//   node chain-landing.js <from> <to> <kind> <base> <head> [<kind> <base> <head>...]   kind: self or independent
// <from>..<to> is what lands. Prints NUL-separated paths and then one closing record:
//   END-STALE  the paths that land and that no link changed (a stale copy that reverts <from>)
//   END-SELF   the paths that land and that no independent link changed in its part not yet under <from>; the caller
//              judges them as a self receipt is judged
// Any other ending is a failure. Paths are compared as git prints them with -z, so a newline in a name splits nothing.
const { execFileSync } = require("node:child_process");
const { changedPaths } = require("../../verify/lib/changed-paths.js");

const [from, to, ...rest] = process.argv.slice(2);
if (!from || !to || rest.length === 0 || rest.length % 3 !== 0) throw new Error("usage: chain-landing.js <from> <to> (<kind> <base> <head>)...");
const landed = changedPaths({ from, to });
const changed = new Set();
const independent = new Set();
for (let i = 0; i < rest.length; i += 3) {
  const [kind, base, head] = rest.slice(i, i + 3);
  if (kind !== "self" && kind !== "independent") throw new Error(`chain-landing.js: kind is self or independent, not ${kind}`);
  const own = changedPaths({ from: base, to: head });
  own.forEach((p) => changed.add(p));
  if (kind === "self") continue;
  // Only the part of the link not yet under <from> is new to this landing: a path its landed part changed has already
  // been judged, and what <from> did to it since is no part of this review.
  const start = execFileSync("git", ["merge-base", from, head], { encoding: "utf8" }).trim();
  const unlanded = new Set(changedPaths({ from: start, to: head }));
  own.filter((p) => unlanded.has(p)).forEach((p) => independent.add(p));
}
const stale = landed.filter((p) => !changed.has(p));
const out = stale.length ? [...stale, "END-STALE"] : [...landed.filter((p) => !independent.has(p)), "END-SELF"];
process.stdout.write(out.join("\0") + "\0");
