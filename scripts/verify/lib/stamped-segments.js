"use strict";
// stampedSegments(root, range): the gated tips on the first-parent line of range (rev-list arguments, for example
// ["HEAD", "--not", base]), oldest first, as { base, tip, tree, rows }: base is the previous gated tip (null for the
// first), tree the tip's tree, rows the gate rows its stamp records. A tip is gated when refs/gates/<tier>/<tree>
// points to it. Stand-in for the stamp lookup of fix/devbuild-push-ready (check 74), which replaces this file: it reads
// the rows from the note refs/notes/gate-rows on the tip, one row per line.
const { spawnSync } = require("node:child_process");

const git = (root, args) => {
  const result = spawnSync("git", args, { cwd: root, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return result.status === 0 ? result.stdout : null;
};

function stampedSegments(root, range) {
  const stamps = new Map();
  for (const row of (git(root, ["for-each-ref", "--format=%(objectname) %(refname)", "refs/gates/"]) || "").split("\n").filter(Boolean)) {
    const [oid, ref] = row.split(" ");
    const tree = ref.slice(ref.lastIndexOf("/") + 1);
    if (!stamps.has(oid)) stamps.set(oid, tree);
  }
  if (!stamps.size) return [];
  const line = (git(root, ["rev-list", "--reverse", "--first-parent", "--format=%H %T", "--no-commit-header", ...range]) || "").split("\n").filter(Boolean);
  const segments = [];
  for (const row of line) {
    const [tip, tree] = row.split(" ");
    if (stamps.get(tip) !== tree) continue;
    const rows = (git(root, ["notes", "--ref=gate-rows", "show", tip]) || "").split("\n").filter(Boolean);
    segments.push({ base: segments.length ? segments[segments.length - 1].tip : null, tip, tree, rows });
  }
  return segments;
}

module.exports = { stampedSegments };
