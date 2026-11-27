"use strict";
// The red table: for every check in scripts/verify/checks.d, the input that must turn it red. A check written and
// tested only on passing input can go green for ever without judging anything; this table is what makes each one
// fail once, in checks-red-fixtures.test.js (the whole table, in preflight's script tests) and in check 65 (at commit
// time, the delegated rows a staged file can change).
// One row per checks.d file, keyed by its file name. The keys are compared with the folder (parity), so a check with
// no row and a row with no check both fail by name. A new check is one new row.
//   local(red, ...more)   the check runs directly on a lane clone (PARENTODO_CHECK_ROOT), green before the breaks and
//                         red after. One red:
//     id        the finding ID the red line starts with
//     breaks    data, applied in order, then staged with git add -A:
//                 { copy: <file under scripts/verify/fixtures>, to: <repo path> }
//                 { edit: <repo path>, find, replace }    find must occur exactly once, so a stale break fails
//                 { remove: <repo path> }
//                 { write: <new repo path>, text, mode }   the path must not exist yet
//                 { link: <new repo path>, target }        a symlink
//     says      text only this break makes the check print, on the red line
//     at        the repo path the red line names after " at " (default: the target of the first break)
//     args      what the check gets after the breaks (default --staged)
//     control   what it gets before them (default --all); this run must pass and must not record a skip
//   delegated({ file, name, why })   the red case is the test <name> of the script test <file>; lib/red-proof.js
//                         proves it by running that test, then again with the check replaced by "exit 0"
const fs = require("node:fs");
const path = require("node:path");

const local = (...reds) => ({ kind: "local", reds: reds.map((red) => ({ args: ["--staged"], control: ["--all"], ...red })) });
const delegated = ({ file, name, why }) => ({ kind: "delegated", file, name, why });

const RED = {};

const CHECK_NAME = /^\d\d-[a-z0-9-]+\.sh$/;
const TABLE = "scripts/verify/red-fixtures.js";

// The folder and the table name the same checks. Returns one { at, problem, fix } per difference.
function parity(root, table = RED) {
  const dir = path.join(root, "scripts/verify/checks.d");
  const checks = fs.existsSync(dir) ? fs.readdirSync(dir).filter((name) => CHECK_NAME.test(name)).sort() : [];
  const problems = [];
  if (checks.length === 0) problems.push({ at: "scripts/verify/checks.d", problem: "scripts/verify/checks.d holds no check, so no red entry can be compared", fix: "restore the checks with git checkout dev/build -- scripts/verify/checks.d" });
  for (const check of checks) {
    if (!Object.hasOwn(table, check)) problems.push({ at: "scripts/verify/checks.d/" + check, problem: `${check} has no red entry, so nothing shows that it can fail`, fix: `add a row for ${check} to RED in ${TABLE}: local(...) with a break that turns it red, or delegated(...) naming the test that fails when the check is replaced by "exit 0"` });
  }
  for (const key of Object.keys(table)) {
    if (!checks.includes(key)) problems.push({ at: TABLE, problem: `the red entry ${key} names no check in scripts/verify/checks.d`, fix: `delete the row ${key} from RED in ${TABLE}, or restore scripts/verify/checks.d/${key}` });
  }
  return problems;
}

module.exports = { RED, local, delegated, parity };
