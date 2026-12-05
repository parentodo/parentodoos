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
const fs = require("node:fs");
const path = require("node:path");

const MARK = "parentodo-gate-record 1";
const HARNESS = /^refs\/gates\/harness\//;
const SHORT = ["t0", "t1", "t2"];
const KINDS = [...SHORT, "design", "full", "calendar", "harness"];
const RANGE_BOUND = SHORT.concat("harness");

function git(cwd, args, input) {
  const result = spawnSync("git", args, { cwd, input, encoding: "utf8", env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" } });
  return result.status === 0 ? result.stdout.trim() : null;
}

const SHA = /^[0-9a-f]{40}$/;
const evidenceOk = (value) => {
  try {
    const evidence = JSON.parse(value);
    return Boolean(evidence) && typeof evidence === "object" && Array.isArray(evidence.rows) && Array.isArray(evidence.skipped);
  } catch {
    return false;
  }
};
const field = (text, name) => {
  const hit = text.filter((line) => line.startsWith(name + "="));
  return { dup: hit.length > 1, value: hit.length === 1 ? hit[0].slice(name.length + 1) : null };
};

// The track a ref's family must name: A for every product gate, B for the harness gate. expectedTrack names the
// default a caller without a track gets.
const expectedTrack = (ref) => (HARNESS.test(ref) ? "B" : "A");
const TRACKS = ["A", "B", "MIXED"];

// Records that a merge gate passed for ref: writes the tag and points ref at it. meta.track is A|B|MIXED (A when
// omitted); meta.base is the sha the gated range starts at; meta.impact is the sha256 of the impact manifest, written
// when the caller has one; meta.skipped is the sorted active quarantine ids at run time, one comma-separated line.
// meta.delta ({ parent, stamp, base, evidence }) names the gated parent a delta run reused, the whole-range base it
// covered and the rows and skipped reasons, so the record reads the same on another Mac without the local manifest.
// Returns the tag, or null.
function write(cwd, ref, commit = "HEAD", meta = {}) {
  const track = meta.track === undefined ? "A" : meta.track;
  if (!TRACKS.includes(track)) return null;
  if (meta.base !== undefined && !SHA.test(meta.base)) return null;
  if (meta.impact !== undefined && !/^[0-9a-f]{64}$/.test(meta.impact)) return null;
  if (meta.skipped !== undefined && (!Array.isArray(meta.skipped) || meta.skipped.some((id) => typeof id !== "string" || /[,\n\r]/.test(id)))) return null;
  if (meta.delta !== undefined) {
    const delta = meta.delta;
    if (!delta || !SHA.test(delta.parent || "") || !/^refs\/gates\/\S+$/.test(delta.stamp || "")) return null;
    if (!SHA.test(delta.base || "")) return null;
    if (!delta.evidence || typeof delta.evidence !== "object" || !Array.isArray(delta.evidence.rows) || !Array.isArray(delta.evidence.skipped)) return null;
  }
  const sha = git(cwd, ["rev-parse", "--verify", "--quiet", commit + "^{commit}"]);
  if (!sha) return null;
  const text = [
    MARK, "ref=" + ref, "pid=" + process.pid, "track=" + track,
    ...(meta.base === undefined ? [] : ["base=" + meta.base]),
    ...(meta.impact === undefined ? [] : ["impact=" + meta.impact]),
    ...(meta.skipped === undefined ? [] : ["skipped=" + meta.skipped.join(",")]),
    ...(meta.delta === undefined ? [] : ["delta=" + meta.delta.parent, "delta-stamp=" + meta.delta.stamp, "delta-base=" + meta.delta.base, "delta-evidence=" + JSON.stringify(meta.delta.evidence)]),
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
  const bases = field(text, "base");
  if (bases.dup || (bases.value !== null && !SHA.test(bases.value))) return "foreign";
  const deltas = field(text, "delta");
  if (deltas.dup) return "foreign";
  if (deltas.value !== null) {
    const dRef = field(text, "delta-stamp");
    const dBase = field(text, "delta-base");
    const dEvidence = field(text, "delta-evidence");
    if (dRef.dup || dBase.dup || dEvidence.dup) return "foreign";
    if (!SHA.test(deltas.value) || !dRef.value || !/^refs\/gates\/\S+$/.test(dRef.value) || !dBase.value || !SHA.test(dBase.value)) return "foreign";
    if (!dEvidence.value || !evidenceOk(dEvidence.value)) return "foreign";
  }
  // A harness record carries the manifest's sha: without it the record does not describe what ran.
  if (HARNESS.test(ref) && !impacts.length) return "foreign";
  if (!tracks.length) return expectedTrack(ref) === "A" ? "stamp" : "foreign";
  const track = tracks[0].slice("track=".length);
  const fits = HARNESS.test(ref) ? track === "B" || track === "MIXED" : track === "A";
  return fits ? "stamp" : "foreign";
}

// The fields of a record that state() reads as "stamp" for ref, or null. A delta record's evidence holds the rows it
// ran and the rows it skipped with their reasons, so a reader on another Mac needs no local manifest.
function read(cwd, ref) {
  if (state(cwd, ref) !== "stamp") return null;
  const object = git(cwd, ["show-ref", "--verify", "--hash", ref]);
  const lines = (git(cwd, ["cat-file", "tag", object]) || "").split("\n");
  const text = lines.slice(lines.indexOf("") + 1);
  const value = (name) => {
    const hit = text.filter((line) => line.startsWith(name + "="));
    return hit.length === 1 ? hit[0].slice(name.length + 1) : null;
  };
  const parent = value("delta");
  const delta = parent === null ? null : { parent, ref: value("delta-stamp"), base: value("delta-base"), evidence: JSON.parse(value("delta-evidence")) };
  const skipped = value("skipped");
  return { track: value("track"), impact: value("impact"), skipped: skipped === null ? undefined : skipped.split(",").filter(Boolean), base: value("base") || "", delta };
}

// The ref a record of kind is written at: a short or harness kind names the range's base, the others do not.
const stampRef = (kind, tree, base) => "refs/gates/" + kind + "/" + tree + (RANGE_BOUND.includes(kind) ? "/" + base : "");

// A read that runs git itself (changed-paths.js, symlinks) with the caller's process env, so the switch is set there
// for the synchronous call and the caller's value is restored after it.
function noReplace(run) {
  const saved = process.env.GIT_NO_REPLACE_OBJECTS;
  process.env.GIT_NO_REPLACE_OBJECTS = "1";
  try {
    return run();
  } finally {
    if (saved === undefined) delete process.env.GIT_NO_REPLACE_OBJECTS; else process.env.GIT_NO_REPLACE_OBJECTS = saved;
  }
}

const reachesBase = (cwd, from, base) => Boolean(from) && git(cwd, ["merge-base", "--is-ancestor", from, base]) !== null;

// A grafts file, or GIT_GRAFT_FILE, rewrites commit parents and is local state an agent can create; the replace switch
// does not cover it. Every deciding read refuses while one is present.
function graftProblem(cwd) {
  if (process.env.GIT_GRAFT_FILE) return "MERGE-GATE: GIT_GRAFT_FILE is set, so git may rewrite commit parents. Fix: unset it, then rerun.";
  const file = git(cwd, ["rev-parse", "--git-path", "info/grafts"]);
  if (!file) return "MERGE-GATE: git cannot name its grafts path, so the gate cannot trust ancestry. Fix: repair the checkout, then rerun.";
  try {
    if (fs.readFileSync(path.resolve(cwd, file), "utf8").trim()) return "MERGE-GATE: " + file + " rewrites commit parents, so the gate cannot trust ancestry. Fix: remove " + file + ", then rerun.";
  } catch {}
  return "";
}

// Whether the rows a recorded gate ran cover the range from base..head. The record's own range must start at or before
// base; a delta record's rows count only when the parent record it names covers the delta's whole-range base too.
function recordCovers(cwd, ref, base, seen = new Set()) {
  if (graftProblem(cwd)) return false;
  if (seen.has(ref)) return false;
  seen.add(ref);
  const record = read(cwd, ref);
  if (!record) return false;
  const range = record.delta ? record.delta.base : record.base;
  if (!range || !reachesBase(cwd, range, base)) return false;
  return record.delta ? recordCovers(cwd, record.delta.ref, range, seen) : true;
}

// A record without a delta covers by its kind, but its own `base=` must still reach the admission base; a legacy record
// with no base keeps the old kind-only answer. A delta record must show the chain that reached base.
function recordDeltaCovers(cwd, ref, base) {
  if (graftProblem(cwd)) return false;
  const record = read(cwd, ref);
  if (!record) return true;
  if (record.delta) return recordCovers(cwd, ref, base);
  return !record.base || reachesBase(cwd, record.base, base);
}

const covered = (cwd, kinds, tree, base) => kinds.some((kind) => state(cwd, stampRef(kind, tree, base)) === "stamp" && recordDeltaCovers(cwd, stampRef(kind, tree, base), base));

// The base of the range a record's rows were sized from, or "" when the record does not say.
function recordRangeBase(cwd, ref) {
  const record = read(cwd, ref);
  if (!record) return "";
  return record.delta ? record.delta.base : record.base || "";
}

/** Records that the gate of this kind passed on HEAD's tree for the range that starts at base. track: A, B or MIXED.
 *  extra.delta ({ parent, stamp }) names the gated parent a delta run reused; the record then needs the impact
 *  manifest, and the tag carries the parent, the whole-range base and the rows and skipped reasons. manifestWriter is
 *  the caller's impact module, passed in so a hook that carries only this file loads no other module. */
function recordStamp(cwd, kind, base, manifest = null, skipped, track, extra = {}, manifestWriter = null) {
  if (!KINDS.includes(kind)) throw new Error("gate-stamp.js: '" + kind + "' is not a gate kind (" + KINDS.join(", ") + ")");
  const chosen = track === undefined ? (kind === "harness" ? "B" : "A") : track;
  if (!TRACKS.includes(chosen)) throw new Error("gate-stamp.js: '" + chosen + "' is not a track (A, B or MIXED)");
  if (kind === "harness" ? !["B", "MIXED"].includes(chosen) : chosen !== "A") {
    throw new Error("gate-stamp.js: the " + kind + " gate takes " + (kind === "harness" ? "track B or MIXED" : "track A") + ", not " + chosen);
  }
  // A harness record describes what ran, and a delta record carries the rows it ran: both need the manifest.
  if ((kind === "harness" || extra.delta !== undefined) && !manifest) throw new Error("gate-stamp.js: a " + (kind === "harness" ? "harness" : "delta") + " record needs an impact manifest");
  const graft = graftProblem(cwd);
  if (graft) throw new Error(graft);
  const tree = git(cwd, ["rev-parse", "HEAD^{tree}"]);
  if (!tree) throw new Error("gate-stamp.js: HEAD has no tree, so no record can be written");
  const ref = stampRef(kind, tree, base);
  const meta = { track: chosen, base };
  if (manifest) {
    if (!manifestWriter) throw new Error("gate-stamp.js: the manifest of " + ref + " needs a writer; pass the impact module");
    const written = manifestWriter.write(cwd, kind, tree, base, manifest);
    if (!written) throw new Error("the impact manifest of " + ref + " could not be written");
    meta.impact = written.sha;
  }
  if (skipped !== undefined) meta.skipped = [...skipped].sort();
  if (extra && extra.delta !== undefined) {
    if (!manifest.delta) throw new Error("gate-stamp.js: a delta record needs the impact manifest that names the rows it ran");
    meta.delta = { parent: extra.delta.parent, stamp: extra.delta.stamp, base: manifest.delta.base, evidence: manifest.delta };
  }
  if (!write(cwd, ref, "HEAD", meta)) throw new Error("the gate record " + ref + " could not be written");
  return ref;
}

module.exports = { MARK, expectedTrack, write, state, read, recordStamp, stampRef, noReplace, recordCovers, recordDeltaCovers, covered, recordRangeBase, graftProblem, SHORT, KINDS, RANGE_BOUND };

if (require.main === module) {
  const [verb, ref, object] = process.argv.slice(2);
  if (verb !== "check" || !ref || !object) {
    console.error("usage: gate-stamp.js check <ref> <object>");
    process.exit(2);
  }
  process.exit(state(process.cwd(), ref, object) === "stamp" ? 0 : 1);
}
