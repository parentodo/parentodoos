"use strict";
// The gate stamps check 14 (scripts/verify/check-doc-line-cites.js) takes as a landing base.
const { gitOk } = require("./doc-cites-parse.js");
const { parentsOf } = require("./doc-cites-history.js");

// The gate row that runs every check of run-checks.sh, check 14 included.
const ALL_CHECKS_ROW = "scripts/verify/run-checks.sh --all";

// The rows the gate of a stamp ran: GATES[tier] of scripts/verify/diff-risk.js at the stamped commit (the gate
// refuses a dirty tree, so that file is what ran). The file runs in a context of its own that holds no object of this
// process (its require returns an empty object, and only a JSON string comes back); null when it cannot be read or
// loaded there, or lists no rows for tier.
function gateRowsAt(root, tip, tier) {
  const shown = gitOk(root, ["show", `${tip}:scripts/verify/diff-risk.js`]);
  if (shown.status !== 0) return null;
  const source = `var module = { exports: {} }; var exports = module.exports; var require = function () { return {}; };\n${shown.stdout.replace(/^#!.*/, "")}\n;JSON.stringify(module.exports && module.exports.GATES && module.exports.GATES[${JSON.stringify(tier)}])`;
  let rows;
  try { rows = JSON.parse(require("node:vm").runInNewContext(source, Object.create(null)) ?? "null"); } catch { return null; }
  return Array.isArray(rows) ? rows : null;
}

// trustedTip(root, landing): the newest tip of an unbroken chain of stamps, or null. A stamped tip on HEAD's
// first-parent line stands in for the landing base when its gate ran every check (check 14 too) against the landing
// base it records (refs/gates/base/<tier>/<tree>), and that recorded base is the landing base or the previous such tip:
// the chain of judged segments is unbroken, so those gates judged the push up to it. A stamp with no recorded base,
// without the all-checks row, or whose recorded base is any other commit (a dev/build commit no gate judged, or a lane
// commit from before the lane merged dev/build) ends the chain. A stamp is a ref any local process can write, the same
// trust as check 74's. lib/gate-stamps.js loads diff-risk.js of the working tree (its RANK), which is code of the push,
// so it is loaded only when there are stamps at all.
// Inside the merge gate (MERGE_GATE=true) no stamp is read: the gate's own run judges from the landing base, which is
// what its stamp then stands for (check 76).
function trustedTip(root, landing) {
  if (process.env.MERGE_GATE === "true" || gitOk(root, ["for-each-ref", "--count=1", "refs/gates/"]).stdout.trim() === "") return null;
  let trusted = null;
  for (const { tip, tree, tier } of require("./gate-stamps.js").stampedSegments(root, landing)) {
    const ref = (name) => (tier === null ? "" : gitOk(root, ["rev-parse", "--verify", "--quiet", `${name}^{commit}`]).stdout.trim());
    const from = trusted || landing;
    const gated = ref(`refs/gates/${tier}/${tree}`);
    // The stamp is keyed by tree, but drift depends on history: it counts for the commit its gate ran on, or for a
    // --no-ff merge of that commit onto its recorded base.
    const ranOn = gated === tip || (gated !== "" && parentsOf(root, tip).join(" ") === `${from} ${gated}`);
    if (!ranOn || ref(`refs/gates/base/${tier}/${tree}`) !== from || !(gateRowsAt(root, tip, tier) || []).includes(ALL_CHECKS_ROW)) break;
    trusted = tip;
  }
  return trusted;
}

module.exports = { ALL_CHECKS_ROW, gateRowsAt, trustedTip };
