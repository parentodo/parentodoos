"use strict";
// DOC_LINE_DRIFT for check 14 (scripts/verify/check-doc-line-cites.js): the judgement of each cite into a changed file
// against a base tree, with its Fix or by-hand message.
const { isCiteDoc, lines, parseCites, resolver, spec } = require("./doc-cites-parse.js");

// For each line of to (1-based), the line of from that the diff keeps it from (the same text without trailing space),
// or 0 when the diff adds or edits it. null when the changed middle is too large to diff here (over 4M line pairs).
function lineMap(from, to) {
  const a = lines(from).map((line) => line.trimEnd());
  const b = lines(to).map((line) => line.trimEnd());
  let pre = 0;
  while (pre < a.length && pre < b.length && a[pre] === b[pre]) pre += 1;
  let suf = 0;
  while (suf < a.length - pre && suf < b.length - pre && a[a.length - 1 - suf] === b[b.length - 1 - suf]) suf += 1;
  const n = a.length - pre - suf;
  const m = b.length - pre - suf;
  if (n * m > 4e6) return null;
  const lcs = Array.from({ length: n + 1 }, () => new Int32Array(m + 1));
  for (let i = n - 1; i >= 0; i -= 1) for (let j = m - 1; j >= 0; j -= 1) lcs[i][j] = a[pre + i] === b[pre + j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
  const map = new Array(b.length + 1).fill(0);
  for (let k = 1; k <= pre; k += 1) map[k] = k;
  for (let k = 0; k < suf; k += 1) map[b.length - k] = a.length - k;
  for (let i = 0, j = 0; i < n && j < m;) {
    if (a[pre + i] === b[pre + j]) { map[pre + j + 1] = pre + i + 1; i += 1; j += 1; }
    else if (lcs[i][j + 1] >= lcs[i + 1][j]) j += 1;
    else i += 1;
  }
  return map;
}

// Where block (an array of lines) occurs in text, as 1-based start lines.
function occurrences(text, block) {
  const all = lines(text).map((line) => line.trimEnd());
  const want = block.map((line) => line.trimEnd());
  const found = [];
  for (let i = 0; i + want.length <= all.length; i += 1) {
    let same = true;
    for (let j = 0; j < want.length && same; j += 1) same = all[i + j] === want[j];
    if (same) found.push(i + 1);
  }
  return found;
}

// Drift of the cites into the changed files between two trees. cites come from the head tree. When an item's doc is
// edited in this change and the doc's parent has no cite of that file with those numbers (compared as numbers, so :07
// and :7-7 are :7), the change wrote that number: it is judged against the tree of the first commit of the push whose
// doc holds that number (writer(doc, cite, item)), so code that a later commit or a merge moves is read, also after the
// doc line moves or a merge rewords it; with no such commit (a number not committed yet) only DOC_LINE_EOF checks it.
// only(cite, item), when given, picks the items this base judges.
function driftFindings(base, head, changed, cites, only = null, writer = null, renamed = new Map()) {
  const touched = new Set(changed.filter((file) => base.has(file) && !isCiteDoc(file)));
  const editedDocs = new Set(changed.filter(isCiteDoc));
  const relevant = cites.filter((cite) => cite.file && !cite.pin
    && (touched.has(cite.file) || (writer && editedDocs.has(cite.doc) && !isCiteDoc(cite.file))));
  if (!relevant.length) return { failures: [], notes: [] };
  base.load([...touched, ...[...editedDocs].filter((doc) => base.has(doc))]);
  head.load([...touched]);
  // A doc read at a landing parent: load that parent's doc and cited files in one cat-file each.
  const readFrom = new Map();
  for (const cite of relevant) {
    const pair = renamed.get(cite.doc);
    if (!pair || !pair.tree) continue;
    if (!readFrom.has(pair.tree)) readFrom.set(pair.tree, []);
    readFrom.get(pair.tree).push(pair.file, pair.resolve(cite.cited).file || cite.file);
  }
  for (const [tree, files] of readFrom) tree.load(files);
  const baseResolve = resolver(base.paths);
  // Per doc, from the base: its cite keys and its lines.
  const baseDocs = new Map();
  const baseDoc = (doc) => {
    if (!baseDocs.has(doc)) {
      const { file: was, tree: from = base } = renamed.get(doc) || { file: doc };
      const source = from.has(was) ? from.read(was) || "" : "";
      const keys = new Set();
      for (const cite of parseCites(doc, source, baseResolve)) for (const item of cite.items) keys.add(`${cite.file}:${item.a}-${item.b}`);
      baseDocs.set(doc, { keys, lines: new Set(lines(source)), source, atLine: lineKeys(doc, source, baseResolve) });
    }
    return baseDocs.get(doc);
  };
  // The cite keys on the line of from that the diff keeps a head doc line from, or null when it adds or edits it (or
  // the diff is too large).
  const lineKeys = (doc, from, resolve) => {
    let map;
    let byLine;
    return (line) => {
      if (map === undefined) {
        map = lineMap(from, head.has(doc) ? head.read(doc) || "" : "");
        byLine = new Map();
        for (const cite of parseCites(doc, from, resolve)) {
          if (!byLine.has(cite.line)) byLine.set(cite.line, new Set());
          for (const item of cite.items) byLine.get(cite.line).add(`${cite.file}:${item.a}-${item.b}`);
        }
      }
      return map && map[line] ? byLine.get(map[line]) || new Set() : null;
    };
  };
  // A reading at an older landing parent leaves a number to the landing base when the diff from the landing base's doc
  // keeps the doc line from a line that has that number there, and the diff from this reading's doc does not keep it
  // from a line that has it here: then the line is dev/build's as it is (dev/build may have renumbered it).
  const vouchedFor = new Map();
  const vouched = (cite, key) => {
    const reading = renamed.get(cite.doc);
    if (!reading || reading.vouchFrom === undefined) return false;
    if (!vouchedFor.has(cite.doc)) vouchedFor.set(cite.doc, lineKeys(cite.doc, reading.vouchFrom, baseResolve));
    return Boolean(vouchedFor.get(cite.doc)(cite.line)?.has(key)) && !baseDoc(cite.doc).atLine(cite.line)?.has(key);
  };
  // One item: null (not judged, or right), { note }, { moved } or { fail }. The in-memory re-judge of a Fix passes
  // written = false: a number the Fix writes has no writer yet.
  // A number of an edited doc that the base doc had is judged against the base (a doc read at a landing parent,
  // against that parent); one the change wrote, against the commit of the push that wrote it (writer). A doc read at
  // another path (renamed) is judged both ways: the base doc at that path may be another doc, which a merge carried in,
  // with the same number. When only the writer finds it moved, the two disagree (the code may have moved back), so the
  // failure is by hand, with no Fix.
  const judge = (cite, item, docEdited = editedDocs.has(cite.doc), written = true) => {
    if (only && !only(cite, item)) return null;
    if (vouched(cite, `${cite.file}:${item.a}-${item.b}`)) return null;
    const atWriter = () => {
      const found = written && writer ? writer(cite.doc, cite, item) : null;
      if (!found || found.fail) return found;
      if (!found.file) return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites ${cite.cited}:${item.raw}, but in ${found.sha.slice(0, 8)}, the commit that wrote that number, no single tracked file is ${cite.cited}, so the check cannot read what it pointed at, at ${cite.doc}:${cite.line}. Fix: write the cite as the full path of the file that holds the text now, with its line number.` };
      return verdict(cite, item, found.tree, found.file);
    };
    if (docEdited && !baseDoc(cite.doc).keys.has(`${cite.file}:${item.a}-${item.b}`)) return atWriter();
    const pair = renamed.get(cite.doc);
    const fromBase = pair && pair.tree ? verdict(cite, item, pair.tree, pair.resolve(cite.cited).file || cite.file)
      : touched.has(cite.file) ? verdict(cite, item, base, cite.file) : null;
    if (fromBase || !docEdited || !renamed.has(cite.doc)) return fromBase;
    const fromWriter = atWriter();
    if (!fromWriter || !fromWriter.moved) return fromWriter;
    return { fail: `DOC_LINE_DRIFT: ${cite.doc} cites as ${cite.cited}:${item.raw} the text at that line for the base doc ${renamed.get(cite.doc).file}, but not for the commit of this push that wrote ${cite.doc}, at ${cite.doc}:${cite.line}. No safe automatic fix: read the cite and point it at the text it means (by symbol if you can).` };
  };
  // The judgement of one item against the cited file as it was in one tree.
  const verdict = (cite, item, from, fromFile) => {
    if (!from.has(fromFile)) return null;
    const before = from.read(fromFile);
    const after = head.has(cite.file) ? head.read(cite.file) : null;
    const old = lines(before);
    if (item.a < 1 || item.b < item.a || item.b > old.length) return null;
    const block = old.slice(item.a - 1, item.b);
    const where = `${cite.doc}:${cite.line}`;
    const was = occurrences(before, block).length;
    const now = after === null ? [] : occurrences(after, block);
    if (now.includes(item.a)) return null;
    if (was === 1 && now.length === 1) return { moved: spec(now[0], now[0] + item.b - item.a) };
    // The cited text left the cited line and has no one new place. A range whose first line stays is an edit inside the
    // cited code: still right. Anything else fails, by hand (train 3 B1: these were notes, and 13 stale cites passed).
    const first = after === null ? [] : occurrences(after, [old[item.a - 1]]);
    if (item.b > item.a && first.includes(item.a)) return null;
    // A line edited in place (its neighbours above and below stay at their lines) is still the cited line.
    const now0 = after === null ? [] : lines(after);
    const same = (n) => n >= 1 && n <= old.length && now0[n - 1] !== undefined && now0[n - 1].trimEnd() === old[n - 1].trimEnd();
    if (item.a === item.b && same(item.a - 1) && same(item.a + 1)) return null;
    const why = now.length > 1 ? `is now in ${now.length} places (lines ${now.join(", ")}) and no longer at that line`
      : was !== 1 ? `is in ${was} places in the parent and is no longer at that line`
        : after === null ? `is gone with ${cite.file}`
          : first.length === 1 && occurrences(before, [old[item.a - 1]]).length === 1 ? `changed in this change; its first line is now line ${first[0]}`
            : `is gone from ${cite.file} in this change`;
    return { fail: `DOC_LINE_DRIFT: the text that ${where} cites as ${cite.cited}:${item.raw} ${why}, at ${where}. No safe automatic fix: read the cite and point it at the text it means (by symbol if you can).` };
  };
  const failures = [];
  const notes = [];
  const byLine = new Map();
  for (const cite of relevant) {
    const at = `${cite.doc}:${cite.line}`;
    if (!byLine.has(at)) byLine.set(at, []);
    byLine.get(at).push(cite);
  }
  for (const group of byLine.values()) {
    const { doc, line, text } = group[0];
    const edited = editedDocs.has(doc) && !baseDoc(doc).lines.has(text);
    const moves = [];
    for (const cite of group) for (const item of cite.items) {
      const found = judge(cite, item);
      if (found && found.fail) failures.push(found.fail);
      if (found && found.note) notes.push(found.note);
      if (found && found.moved) moves.push({ cite, item, moved: found.moved });
    }
    if (!moves.length) continue;
    // The Fix is one edit of the line: the span from the first to the last moved cite, as written, with every moved item
    // renumbered. It is printed only for a line the change did not edit, and only when the line, fixed in memory, is
    // judged again as an edited line with no move left and no item twice, and when the quoted old text occurs once on
    // the line (so "src/a.js:7" is not also the start of "src/a.js:70"); else the line needs a person. So the check
    // never prints a Fix that it would itself read as stale, and it never prints one where a number the change wrote
    // may be right (an edited line, or a number that another cite of the doc had in the parent).
    const from = Math.min(...moves.map(({ cite }) => cite.start));
    const to = Math.max(...moves.map(({ cite }) => cite.end));
    let fixed = text;
    for (const { item, moved } of [...moves].sort((x, y) => y.item.column - x.item.column)) fixed = fixed.slice(0, item.column) + moved + fixed.slice(item.column + item.raw.length);
    const shift = fixed.length - text.length;
    const what = moves.map(({ cite, item, moved }) => `${cite.cited}:${item.raw} to line ${moved} of ${cite.file}`).join(", and ");
    const fileOf = new Map(group.map((cite) => [cite.cited, cite.file]));
    const again = parseCites(doc, fixed, (cited) => ({ file: fileOf.get(cited) || null }))
      .filter((cite) => cite.file).map((cite) => ({ ...cite, line }));
    const keys = again.flatMap((cite) => cite.items.map((item) => `${cite.file}:${item.a}-${item.b}`));
    const quoted = text.slice(from, to);
    const safe = !edited && text.split(quoted).length === 2 && new Set(keys).size === keys.length && again.every((cite) => cite.items.every((item) => !judge(cite, item, true, false)));
    failures.push(`DOC_LINE_DRIFT: this change moves the text that ${doc} cites as ${what}, at ${doc}:${line}. `
      + (safe ? `Fix: in ${doc} line ${line}, change "${text.slice(from, to)}" to "${fixed.slice(from, to + shift)}".`
        : `No safe automatic fix: check this cite by hand (renumbering it would leave the line wrong).`));
  }
  return { failures, notes };
}


module.exports = { lineMap, occurrences, driftFindings };
