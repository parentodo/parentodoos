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
const HARNESS = /^refs\/gates\/harness\//;

function git(cwd, args, input) {
  const result = spawnSync("git", args, { cwd, input, encoding: "utf8" });
  return result.status === 0 ? result.stdout.trim() : null;
}

// The track a ref's family must name: A for every product gate, B for the harness gate. expectedTrack names the
// default a caller without a track gets.
const expectedTrack = (ref) => (HARNESS.test(ref) ? "B" : "A");
const TRACKS = ["A", "B", "MIXED"];

// Records that a merge gate passed for ref: writes the tag and points ref at it. meta.track is A|B|MIXED (A when
// omitted); meta.impact is the sha256 of the impact manifest, written when the caller has one; meta.skipped is the
// sorted active quarantine ids at run time, one comma-separated line; meta.delta ({ parent, stamp }) names the gated
// parent a delta run reused. Returns the tag, or null.
function write(cwd, ref, commit = "HEAD", meta = {}) {
  const track = meta.track === undefined ? "A" : meta.track;
  if (!TRACKS.includes(track)) return null;
  if (meta.impact !== undefined && !/^[0-9a-f]{64}$/.test(meta.impact)) return null;
  if (meta.skipped !== undefined && (!Array.isArray(meta.skipped) || meta.skipped.some((id) => typeof id !== "string" || /[,\n\r]/.test(id)))) return null;
  if (meta.delta !== undefined && (!meta.delta || !/^[0-9a-f]{40}$/.test(meta.delta.parent || "") || !/^refs\/gates\/\S+$/.test(meta.delta.stamp || ""))) return null;
  const sha = git(cwd, ["rev-parse", "--verify", "--quiet", commit + "^{commit}"]);
  if (!sha) return null;
  const text = [
    MARK, "ref=" + ref, "pid=" + process.pid, "track=" + track,
    ...(meta.impact === undefined ? [] : ["impact=" + meta.impact]),
    ...(meta.skipped === undefined ? [] : ["skipped=" + meta.skipped.join(",")]),
    ...(meta.delta === undefined ? [] : ["delta=" + meta.delta.parent, "delta-stamp=" + meta.delta.stamp]),
  ].join("\n");
  const tag = git(cwd, ["mktag"], "object " + sha + "\ntype commit\ntag gate-record\ntagger merge-gate <merge-gate@parentodo.invalid> " + Math.floor(Date.now() / 1000) + " +0000\n\n" + text + "\n");
  return tag && git(cwd, ["update-ref", ref, tag]) !== null ? tag : null;
}

// "stamp": object (default: what the full ref name ref points at here) is a tag this file wrote for ref, and its track
// names the ref's family (a product ref accepts A; a harness ref accepts B or MIXED; a legacy tag with no track line
// stands for a product ref only). "foreign": it is something else, including a track that belongs to another family.
// "none": the ref does not exist.
// show-ref --verify takes the full ref name only. rev-parse would also find a branch named refs/gates/<tier>/<tree>
// (refs/heads/refs/gates/...), which anyone can make. A merge gate row (MERGE_GATE=true) trusts no stamp: there every
// ref reads as "none". write() still records.
function state(cwd, ref, object = git(cwd, ["show-ref", "--verify", "--hash", ref])) {
  if (process.env.MERGE_GATE === "true") return "none";
  if (!object) return "none";
  if (git(cwd, ["cat-file", "-t", object]) !== "tag") return "foreign";
  const lines = (git(cwd, ["cat-file", "tag", object]) || "").split("\n");
  const text = lines.slice(lines.indexOf("") + 1);
  if (text[0] !== MARK || text[1] !== "ref=" + ref) return "foreign";
  const tracks = text.filter((line) => line.startsWith("track="));
  if (tracks.length > 1) return "foreign";
  const impacts = text.filter((line) => line.startsWith("impact="));
  if (impacts.length > 1 || (impacts.length && !/^impact=[0-9a-f]{64}$/.test(impacts[0]))) return "foreign";
  // A harness record carries the manifest's sha: without it the record does not describe what ran.
  if (HARNESS.test(ref) && !impacts.length) return "foreign";
  if (!tracks.length) return expectedTrack(ref) === "A" ? "stamp" : "foreign";
  const track = tracks[0].slice("track=".length);
  const fits = HARNESS.test(ref) ? track === "B" || track === "MIXED" : track === "A";
  return fits ? "stamp" : "foreign";
}

module.exports = { MARK, expectedTrack, write, state };

if (require.main === module) {
  const [verb, ref, object] = process.argv.slice(2);
  if (verb !== "check" || !ref || !object) {
    console.error("usage: gate-stamp.js check <ref> <object>");
    process.exit(2);
  }
  process.exit(state(process.cwd(), ref, object) === "stamp" ? 0 : 1);
}
