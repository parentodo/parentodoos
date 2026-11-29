#!/usr/bin/env node
// W1-22. A test that pins a design value (a hex color or a size) must not change without a Figma
// node. The check lists every changed pinned value (old -> new) and blocks until the commit
// message cites the Figma node the new value comes from.
//
//   --staged             pre-commit: list the staged changes. Passes only when PARENTODO_FIGMA_NODE
//                        names the node. The env var alone proves nothing: the commit-msg hook (--commit-msg)
//                        and --all/--range (pre-push, CI) check that the message really cites a node.
//   --commit-msg FILE    commit-msg hook: staged changes against the message in FILE.
//   --range BASE..HEAD   every commit in the range needs its own Figma-Node line.
//   --all                pre-push and CI: the range from the newest commit HEAD shares with dev/build and
//                        origin/dev/build (else main) to HEAD.
//   --count              with --range BASE..HEAD: print the number of pinned values the range changes as a whole
//                        (merge commits included) and exit 0. self-eligible.sh needs 0 for a self receipt.
//
// A message cites a node with a line: "Figma-Node: 123:456" or "Figma-Node: <figma.com URL with node-id=123-456>".

const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");

const PINNED_PATH = [
  /^parentodo-ios\/ParentodoTests\/RenderTests\/.*\.swift$/,
  /^parentodo-ios\/ParentodoTests\/(?:DS|DesignSystem|DesignToken)\w*Tests\.swift$/,
];
// Timing lines only. Whole identifiers, so "timeoutPadding" is a design value, not a timing one.
const IGNORED_LINE = /Task\.sleep|\.milliseconds\(|\.seconds\(|\b(?:timeLimit|timeout|iterations|repeatCount)\b|\bmeasure\(/i;
// A tolerance (accuracy: 0.5) is not the pinned value; only the compared number is.
const TOLERANCE = /\b(?:accuracy|tolerance|within|delta)\s*:\s*-?\d+(?:\.\d+)?/g;
const FIGMA_NODE = /^Figma(?:-Node)?:\s*(?:https?:\/\/(?:www\.)?figma\.com\/\S*?[?&]node-id=)?\d+(?:[-:]|%3A)\d+/im;
const NODE_ENV = /^(?:https?:\/\/\S*node-id=)?\d+(?:[-:]|%3A)\d+/;

function isPinnedPath(file) {
  return PINNED_PATH.some((re) => re.test(file));
}

// Hex colors anywhere, and numbers other than 0 and 1 outside string literals and comments.
function literals(line) {
  const noComment = line.replace(/(^|\s)\/\/.*$/, "$1");
  const out = [];
  for (const m of noComment.matchAll(/0x[0-9A-Fa-f]{2,}|#[0-9A-Fa-f]{6,8}\b/g)) out.push(m[0].toLowerCase());
  const noStrings = noComment.replace(TOLERANCE, "").replace(/"(?:[^"\\]|\\.)*"/g, '""');
  for (const m of noStrings.matchAll(/(?<![\w.])\d+(?:\.\d+)?(?![\w.])/g)) {
    if (Number(m[0]) > 1) out.push(m[0]);
  }
  return out;
}

const key = (list) => [...list].sort().join(",");

// The path of a "+++ " line: b/<path>, C-quoted when it holds a quote, a backslash, a control byte or (core.quotePath)
// a byte outside ASCII, and followed by a tab when it holds a space.
function newPath(header) {
  let text = header.replace(/\t$/, "");
  if (text.length > 1 && text.startsWith('"') && text.endsWith('"')) text = unquote(text.slice(1, -1));
  return text.startsWith("b/") ? text.slice(2) : null;
}

const ESCAPES = { a: 7, b: 8, t: 9, n: 10, v: 11, f: 12, r: 13 };
function unquote(body) {
  const src = Buffer.from(body, "utf8");
  const out = [];
  for (let i = 0; i < src.length; i += 1) {
    if (src[i] !== 0x5c) {
      out.push(src[i]);
    } else if (/^[0-7]{3}$/.test(src.toString("latin1", i + 1, i + 4))) {
      out.push(parseInt(src.toString("latin1", i + 1, i + 4), 8));
      i += 3;
    } else {
      const next = String.fromCharCode(src[i + 1]);
      out.push(ESCAPES[next] ?? src[i + 1]);
      i += 1;
    }
  }
  return Buffer.from(out).toString("utf8");
}

// Parses a -U0 diff into pinned value changes: {file, line, old, next}.
function pinnedChanges(diff) {
  const changes = [];
  let file = null;
  let newLine = 0;
  let removed = [];
  let added = [];
  const flush = () => {
    const n = Math.max(removed.length, added.length);
    for (let i = 0; i < n; i += 1) {
      const rm = removed[i];
      const ad = added[i];
      const oldLits = rm ? literals(rm.text) : [];
      const newLits = ad ? literals(ad.text) : [];
      if (ad && IGNORED_LINE.test(ad.text)) continue;
      if (!ad && rm && IGNORED_LINE.test(rm.text)) continue;
      if (key(oldLits) === key(newLits)) continue;
      changes.push({
        file,
        line: ad ? ad.line : rm.line,
        old: oldLits.join(" ") || "(none)",
        next: newLits.join(" ") || "(removed)",
      });
    }
    removed = [];
    added = [];
  };
  // A "+++ " header comes only between "diff --git" and the first "@@": in a hunk, "+++ x" is the added line "++ x".
  let header = false;
  for (const raw of diff.split("\n")) {
    if (raw.startsWith("diff --git")) {
      flush();
      file = null;
      header = true;
    } else if (header && raw.startsWith("+++ ")) {
      file = newPath(raw.slice(4));
    } else if (raw.startsWith("@@")) {
      flush();
      header = false;
      const m = raw.match(/\+(\d+)/);
      newLine = m ? Number(m[1]) : 0;
    } else if (!header && file && isPinnedPath(file)) {
      if (raw.startsWith("-")) removed.push({ text: raw.slice(1), line: newLine });
      else if (raw.startsWith("+")) {
        added.push({ text: raw.slice(1), line: newLine });
        newLine += 1;
      }
    }
  }
  flush();
  return changes;
}

function hasFigmaNode(message) {
  return FIGMA_NODE.test(message || "");
}

function describe(c) {
  return c.file + ":" + c.line + " " + c.old + " -> " + c.next;
}

const FIX =
  "Fix: use a value that comes from Figma, then add a line to the commit message such as " +
  "'Figma-Node: 123:456' (the node of that value). An engineer must approve this change; a self review is not enough.";

function violationFor(changes, label) {
  const first = changes.slice(0, 8).map(describe).join("; ");
  const more = changes.length > 8 ? " and " + (changes.length - 8) + " more" : "";
  return (
    "TEST_PINNED_VALUE: " + (label ? label + " " : "") + "You changed what a test expects (" + first + more + "). " +
    "That is allowed only if the new value comes from Figma. at " + changes[0].file + ":" + changes[0].line + ". " + FIX
  );
}

// Porcelain git diff needs these, or diff.noprefix, diff.external, a textconv driver or a -diff attribute empties the
// parse. --text also for diff-tree, which still reads attributes.
const PLAIN_DIFF = ["-M", "--text", "--no-textconv", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "--no-relative"];

function git(args) {
  return execFileSync("git", args, { cwd: ROOT, encoding: "utf8", maxBuffer: 256 * 1024 * 1024, stdio: ["ignore", "pipe", "ignore"] });
}
const tryGit = (args) => {
  try {
    return git(args).trim();
  } catch {
    return null;
  }
};

function commitsIn(range) {
  const args = ["rev-list", "--no-merges", "--reverse", ...range.split(" ")];
  const introduced = tryGit(["log", "--diff-filter=A", "--format=%H", "-1", "--", "scripts/verify/check-pinned-test-values.js"]);
  if (introduced) args.push("--not", introduced);
  return git(args).trim().split("\n").filter(Boolean);
}

function checkRange(range) {
  const violations = [];
  for (const sha of commitsIn(range)) {
    const diff = git(["diff-tree", "-p", "-U0", "-M", "--root", "--no-commit-id", "--text", sha]);
    const changes = pinnedChanges(diff);
    if (!changes.length) continue;
    if (!hasFigmaNode(git(["show", "-s", "--format=%B", sha]))) {
      violations.push(violationFor(changes, "Commit " + sha.slice(0, 8) + ":"));
    }
  }
  return violations;
}

// The pinned values BASE..HEAD changes as a whole, merge commits included: the range self-eligible.sh judges.
function netCount(range) {
  const ends = /^(.+?)\.\.([^.].*)$/.exec(range);
  if (!ends) throw new Error("--count needs BASE..HEAD");
  return pinnedChanges(git(["diff-tree", "-p", "-U0", "-M", "--text", ends[1], ends[2]])).length;
}

// The commits of HEAD that no landing base holds (lib/landing-base.js: every merge base, the remote side of a push to
// dev/build, HEAD itself only for a lane push of a landed head), else the commits since the base with main, as
// rev-list arguments. { why } when there is no base: passing would check nothing. Required here so a copy of this
// file that runs only --staged needs no lib.
function allRange(env) {
  const { landingBase, LANDING_REFS } = require("./lib/landing-base.js");
  let landing = landingBase(ROOT, LANDING_REFS, env);
  if (landing.error === "no-ref") landing = landingBase(ROOT, ["origin/main", "main"], env);
  if (landing.error === "head-is-ref") return { why: "HEAD is the tip of " + landing.refs.join(" and ") + " and no remote side of the push is known" };
  if (landing.error) return { why: "no dev/build or main to compare with" };
  return { range: [...landing.commits.map((commit) => "^" + commit), "HEAD"].join(" ") };
}

function stagedChanges() {
  return pinnedChanges(git(["diff", "--cached", "-U0", "--no-color", "--diff-filter=ACMR", ...PLAIN_DIFF]));
}

function main(argv, env = process.env, out = console.log) {
  let violations = [];
  if (argv.includes("--staged")) {
    const changes = stagedChanges();
    if (changes.length && !NODE_ENV.test(env.PARENTODO_FIGMA_NODE || "")) {
      violations.push(
        violationFor(changes) + " To commit, run: PARENTODO_FIGMA_NODE=<node id> git commit ... (the commit-msg step then checks the message).",
      );
    }
  } else if (argv.includes("--commit-msg")) {
    const msg = fs
      .readFileSync(argv[argv.indexOf("--commit-msg") + 1], "utf8")
      .split("\n")
      .filter((l) => !l.startsWith("#"))
      .join("\n");
    const changes = stagedChanges();
    if (changes.length && !hasFigmaNode(msg)) violations.push(violationFor(changes));
  } else if (argv.includes("--range") || argv.includes("--all")) {
    const unusable = (why) => {
      out("TEST_PINNED_VALUE: cannot compute the commit range (" + why + "), so no commit was checked. Fix: run 'git fetch origin dev/build' (a shallow clone has no base), then run this check again.");
      return 1;
    };
    let range;
    if (argv.includes("--range")) {
      range = argv[argv.indexOf("--range") + 1];
      if (!/^[\w][\w./^~@{}-]*(?:\.\.\.?[\w][\w./^~@{}-]*)?$/.test(range || "")) return unusable("'" + range + "' is not a BASE..HEAD range");
    } else {
      const found = allRange(env);
      if (found.why) return unusable(found.why);
      range = found.range;
    }
    try {
      if (argv.includes("--count")) {
        out(String(netCount(range)));
        return 0;
      }
      violations = checkRange(range);
    } catch {
      return unusable("git could not read '" + range + "'");
    }
  } else {
    out("usage: --staged | --commit-msg FILE | --range BASE..HEAD [--count] | --all");
    return 2;
  }
  for (const v of violations) out(v);
  return violations.length ? 1 : 0;
}

module.exports = { pinnedChanges, hasFigmaNode, violationFor, literals, main };

if (require.main === module) process.exitCode = main(process.argv.slice(2));
