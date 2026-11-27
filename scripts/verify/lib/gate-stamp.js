#!/usr/bin/env node
// The object a merge-gate stamp ref (refs/gates/...) points at, and the one place that writes and checks it.
// The ref used to point at the gated commit, so everything that makes a ref made a stamp: update-ref, a push or fetch
// refspec, a line in packed-refs. Now it points at an annotated tag that tags the gated commit. The tag text starts
// with MARK and names the ref it was written for. A ref on anything else is no stamp, and neither is a real stamp under
// another name (the stamp of a design gate copied to the full name).
// It is no signature: whoever runs this code can write such a tag. It ends the stamps that plain git commands make;
// the agent command guard (agent-command-rules.js, PASS_STORE) refuses the commands that would copy this.
//   node scripts/verify/lib/gate-stamp.js check <ref> <object>     exit 0 when <object> is a stamp for <ref>, 1 when not
"use strict";

const { spawnSync } = require("node:child_process");

const MARK = "parentodo-gate-record 1";

function git(cwd, args, input) {
  const result = spawnSync("git", args, { cwd, input, encoding: "utf8" });
  return result.status === 0 ? result.stdout.trim() : null;
}

// Records that a merge gate passed for ref: writes the tag and points ref at it. Returns the tag, or null.
function write(cwd, ref, commit = "HEAD") {
  const sha = git(cwd, ["rev-parse", "--verify", "--quiet", commit + "^{commit}"]);
  if (!sha) return null;
  // The session is evidence for a reader of the tag; nothing checks it.
  const text = [MARK, "ref=" + ref, "session=" + (process.env.PARENTODO_DEV_LOCK_SESSION || "-"), "pid=" + process.pid].join("\n");
  const tag = git(cwd, ["mktag"], "object " + sha + "\ntype commit\ntag gate-record\ntagger merge-gate <merge-gate@parentodo.invalid> " + Math.floor(Date.now() / 1000) + " +0000\n\n" + text + "\n");
  return tag && git(cwd, ["update-ref", ref, tag]) !== null ? tag : null;
}

// "stamp": object (default: what the full ref name ref points at here) is a tag this file wrote for ref.
// "foreign": it is something else. "none": the ref does not exist.
// show-ref --verify takes the full ref name only. rev-parse would also find a branch named refs/gates/<tier>/<tree>
// (refs/heads/refs/gates/...), which anyone can make. A merge gate row (MERGE_GATE=true) trusts no stamp: there every
// ref reads as "none". write() still records.
function state(cwd, ref, object = git(cwd, ["show-ref", "--verify", "--hash", ref])) {
  if (process.env.MERGE_GATE === "true") return "none";
  if (!object) return "none";
  if (git(cwd, ["cat-file", "-t", object]) !== "tag") return "foreign";
  const lines = (git(cwd, ["cat-file", "tag", object]) || "").split("\n");
  const text = lines.slice(lines.indexOf("") + 1);
  return text[0] === MARK && text[1] === "ref=" + ref ? "stamp" : "foreign";
}

module.exports = { MARK, write, state };

if (require.main === module) {
  const [verb, ref, object] = process.argv.slice(2);
  if (verb !== "check" || !ref || !object) {
    console.error("usage: gate-stamp.js check <ref> <object>");
    process.exit(2);
  }
  process.exit(state(process.cwd(), ref, object) === "stamp" ? 0 : 1);
}
