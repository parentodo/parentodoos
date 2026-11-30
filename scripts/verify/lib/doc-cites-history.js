"use strict";
// Rename following for check 14 (scripts/verify/check-doc-line-cites.js): the changed paths and the doc renames of a
// diff, and the walk of a doc's paths through the push (writerOf) that finds the commit that wrote a number and the
// doc's paths on the landing side.
const { spawnSync } = require("node:child_process");
const { git, gitOk, isCiteDoc, lines, openTree, parseCites, resolver } = require("./doc-cites-parse.js");

// Through scripts/verify/lib/changed-paths.js, the one lister the CHANGED_PATHS guard allows (train 1, hooks-targeted).
function changedPaths(root, args) {
  const { changedPaths: listChanged } = require("./changed-paths.js");
  return args[0] === "--cached" ? listChanged({ root, staged: true }) : listChanged({ root, from: args[0], to: args[1] });
}

// Rename and copy pairing for git diff and git diff-tree. -B breaks a path rewritten by more than half into a delete
// and an add, so a doc moved over another doc (git mv -f, or a copy over it and a delete) pairs as a rename. A doc
// that takes in a longer doc is then paired with that doc, so each diff is also read without -B (PLAIN), and a doc is
// read at the path either pairing gives. -B is costly (it scores every modified file), so it reads only DOC_PATHS.
// -C also pairs a doc moved away from a path that a new file (a stub) then takes. -l0 lifts diff.renameLimit, which
// would switch pairing off with a note on stderr only.
const PAIRING = ["-z", "-B", "-M", "-C", "-l0", "--raw", "--diff-filter=RC"];
const PLAIN = PAIRING.filter((flag) => flag !== "-B");
const DOC_PATHS = ["--", "docs", ".agents"];

// The cite docs a diff renames or copies, as a map from the new path to { file: the old path }. git diff --raw (-z: ":modes shas
// R082\0old\0new\0"), because a list of changed paths (changedPaths) drops the pair.
function docRenames(root, args, flags = PAIRING) {
  const fields = git(root, ["diff", ...flags, ...args, ...(flags === PAIRING ? DOC_PATHS : [])]).toString("utf8").split("\0");
  const renamed = new Map();
  for (let i = 0; i + 2 < fields.length; i += 3) if (isCiteDoc(fields[i + 2])) renamed.set(fields[i + 2], { file: fields[i + 1] });
  return renamed;
}

// Per "<from tree> <to tree>" of git diff-tree --stdin -z --raw output (the header ends with a newline, not a NUL):
// { wrote, gone }. wrote maps each path the change writes to the path it came from (itself when modified, the old path
// when renamed or copied, null when added); gone holds each path it removes (deleted or renamed away).
function changesByTreePair(raw) {
  const fields = raw.toString("utf8").split("\0");
  const byPair = new Map();
  let change = null;
  for (let i = 0; i < fields.length; i += 1) {
    let field = fields[i];
    // A pair of equal trees prints a bare header, so the next pair's header follows it in the same field.
    for (let header; (header = /^([0-9a-f]{40,64} [0-9a-f]{40,64})\n/.exec(field)); field = field.slice(header[0].length)) {
      change = { wrote: new Map(), gone: new Set() };
      byPair.set(header[1], change);
    }
    if (!field.startsWith(":") || !change) continue;
    const status = field.split(" ")[4][0];
    if (status === "R" || status === "C") {
      change.wrote.set(fields[i + 2], fields[i + 1]);
      if (status === "R") change.gone.add(fields[i + 1]);
      i += 2;
      continue;
    }
    if (status === "D") change.gone.add(fields[i + 1]);
    else change.wrote.set(fields[i + 1], status === "A" ? null : fields[i + 1]);
    i += 1;
  }
  return byPair;
}

function parentsOf(root, rev) {
  return git(root, ["rev-list", "--parents", "-n", "1", rev]).toString("utf8").trim().split(" ").slice(1);
}

// writer(doc, cite, item): the first commit of the push (in HEAD, in none of the landing bases) whose doc holds that
// cite as written with those numbers: { sha, tree, file (the cited path resolved in that tree, or null) }, or null when
// no commit holds it (a number not committed yet). In a shallow clone the push's history may be cut, so a number the
// push wrote cannot be judged: { fail } (fail closed).
function writerOf(root, landing) {
  const shallow = gitOk(root, ["rev-parse", "--is-shallow-repository"]).stdout.trim() === "true";
  const commitsOf = new Map();
  const trees = new Map();
  const keysAt = new Map();
  // { history, landed } of a doc: history, the commits of the push that wrote it, oldest first, each with the path the
  // doc had there; landed, { sha, file } for each parent outside the push (the landing side) and the doc's path there. The walk goes from HEAD
  // to the parents of each commit (children first, so through every branch of a merge), and each parent gets the doc's
  // path as the diff from it gives it: a rename or copy leads to the old path (any path, also one that is not a cite
  // doc). Where the diff adds the doc, the doc did not exist in that parent: the walk goes on without reading the path,
  // up to a commit that deleted it or renamed it away, and reads on from there as the same doc (a doc restored at its
  // old path, or after a revert).
  let push = null;
  const historyOf = (doc) => {
    if (!push) {
      const rows = lines(git(root, ["log", "--topo-order", "--format=%H %T %P", "HEAD", "--not", ...landing]).toString("utf8")).filter(Boolean).map((row) => row.split(" ").filter(Boolean));
      const treeOf = new Map(rows.map(([sha, tree]) => [sha, tree]));
      const outside = [...new Set(rows.flatMap(([, , ...parents]) => parents))].filter((parent) => !treeOf.has(parent));
      if (outside.length) lines(git(root, ["rev-parse", ...outside.map((parent) => `${parent}^{tree}`)]).toString("utf8")).forEach((tree, i) => treeOf.set(outside[i], tree));
      const pairs = [...new Set(rows.flatMap(([, tree, ...parents]) => parents.map((parent) => `${treeOf.get(parent)} ${tree}`)))];
      const diffOf = (flags, paths = []) => (pairs.length ? changesByTreePair(git(root, ["diff-tree", "--stdin", "-r", ...flags.filter((flag) => !flag.startsWith("--diff-filter")), ...paths], `${pairs.join("\n")}\n`)) : new Map());
      push = { rows, treeOf, changes: diffOf(PLAIN), broken: diffOf(PAIRING, DOC_PATHS) };
    }
    const none = { wrote: new Map(), gone: new Set() };
    const at = new Map(push.rows.length ? [[push.rows[0][0], new Map([[doc, true]])]] : []);
    const history = [];
    for (const [sha, tree, ...parents] of push.rows) {
      for (const [file, present] of at.get(sha) || []) {
        let wrote = false;
        for (const parent of parents) {
          const change = push.changes.get(`${push.treeOf.get(parent)} ${tree}`) || none;
          let next = file;
          let there = present;
          if (present && change.wrote.has(file)) {
            wrote = true;
            next = change.wrote.get(file) ?? file;
            there = change.wrote.get(file) !== null;
          } else if (!present && change.gone.has(file)) there = true;
          if (!at.has(parent)) at.set(parent, new Map());
          const paths = at.get(parent);
          paths.set(next, paths.get(next) || there);
          // With -B the diff may give the doc another source (a doc moved over it): the walk follows that one too.
          const broken = (push.broken.get(`${push.treeOf.get(parent)} ${tree}`) || none).wrote;
          if (present && broken.has(file) && (broken.get(file) ?? file) !== next) {
            const other = broken.get(file) ?? file;
            paths.set(other, paths.get(other) || broken.get(file) !== null);
          }
        }
        if (wrote) history.push({ sha, file });
      }
    }
    const inPush = new Set(push.rows.map(([sha]) => sha));
    const landed = [...at].filter(([sha]) => !inPush.has(sha)).flatMap(([sha, paths]) => [...paths].filter(([, present]) => present).map(([file]) => ({ sha, file })));
    return { history: history.reverse(), landed };
  };
  const writer = (doc, cite, item) => {
    if (shallow) {
      return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites ${cite.cited}:${item.raw}, a number this push wrote, but this clone is shallow, so the check cannot find the commit that wrote it, at ${cite.doc}:${cite.line}. Fix: git fetch --unshallow (or fetch enough history to reach dev/build) and push again.` };
    }
    if (!commitsOf.has(doc)) commitsOf.set(doc, historyOf(doc));
    const key = `${cite.cited}:${item.a}-${item.b}`;
    for (const { sha, file } of commitsOf.get(doc).history) {
      const at = `${sha}:${file}`;
      if (!keysAt.has(at)) {
        const shown = spawnSync("git", ["show", at], { cwd: root, encoding: "utf8", maxBuffer: 512 * 1024 * 1024 });
        const keys = new Set();
        if (shown.status === 0) for (const found of parseCites(doc, shown.stdout, (cited) => ({ file: cited }))) for (const it of found.items) keys.add(`${found.cited}:${it.a}-${it.b}`);
        keysAt.set(at, keys);
      }
      if (!keysAt.get(at).has(key)) continue;
      if (!trees.has(sha)) { const tree = openTree(root, sha); trees.set(sha, { tree, resolve: resolver(tree.paths) }); }
      const { tree, resolve } = trees.get(sha);
      return { sha, tree, file: resolve(cite.cited).file || null };
    }
    return null;
  };
  // Where a doc is on the landing side of the push: a doc renamed in one commit and rewritten in a later one is paired
  // by no single diff from the landing base, but the walk reaches its old path.
  writer.landed = (doc) => {
    if (!commitsOf.has(doc)) commitsOf.set(doc, historyOf(doc));
    return commitsOf.get(doc).landed;
  };
  return writer;
}


module.exports = { changedPaths, PAIRING, PLAIN, DOC_PATHS, docRenames, changesByTreePair, parentsOf, writerOf };
