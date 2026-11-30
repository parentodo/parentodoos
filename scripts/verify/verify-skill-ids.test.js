const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const repo = path.join(__dirname, "..", "..");
const sourcesDir = path.join(repo, "parentodo-ios", "Parentodo", "Sources");
const skillsDir = path.join(repo, ".agents", "skills");
const HOLE = "\x00";

function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else out.push(full);
  }
  return out;
}

function stripSwiftComments(source) {
  let out = "";
  const modes = [{ kind: "code", depth: 0 }];
  let i = 0;
  const at = (text) => source.startsWith(text, i);
  while (i < source.length) {
    const mode = modes[modes.length - 1];
    if (mode.kind === "string") {
      if (at("\\(")) {
        modes.push({ kind: "code", depth: 1 });
        out += "\\(";
        i += 2;
      } else if (source[i] === "\\") {
        out += source.slice(i, i + 2);
        i += 2;
      } else if (at(mode.delimiter)) {
        modes.pop();
        out += mode.delimiter;
        i += mode.delimiter.length;
      } else out += source[i++];
    } else if (at("//")) {
      while (i < source.length && source[i] !== "\n") i++;
    } else if (at("/*")) {
      let depth = 0;
      do {
        if (at("/*")) (depth++, (i += 2));
        else if (at("*/")) (depth--, (i += 2));
        else if (source[i++] === "\n") out += "\n";
      } while (depth > 0 && i < source.length);
    } else if (source[i] === '"') {
      const delimiter = at('"""') ? '"""' : '"';
      modes.push({ kind: "string", delimiter });
      out += delimiter;
      i += delimiter.length;
    } else {
      if (modes.length > 1 && source[i] === "(") mode.depth++;
      else if (modes.length > 1 && source[i] === ")" && --mode.depth === 0) modes.pop();
      out += source[i++];
    }
  }
  return out;
}

const swift = walk(sourcesDir)
  .filter((f) => f.endsWith(".swift"))
  .map((f) => ({ rel: path.relative(repo, f), lines: stripSwiftComments(fs.readFileSync(f, "utf8")).split("\n") }));

function* swiftStringLiterals(line) {
  let i = 0;
  while ((i = line.indexOf('"', i)) !== -1) {
    let body = "";
    let j = i + 1;
    for (; j < line.length && line[j] !== '"'; j++) {
      if (line[j] === "\\" && line[j + 1] === "(") {
        let depth = 0;
        for (j += 1; j < line.length; j++) {
          if (line[j] === "(") depth++;
          else if (line[j] === ")" && --depth === 0) break;
        }
        body += HOLE;
      } else if (line[j] === "\\") {
        body += line[++j] ?? "";
      } else body += line[j];
    }
    yield body;
    i = j + 1;
  }
}

const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const startsLikeIdentifier = (literal) => /^[a-z][a-z0-9_]*-/.test(literal);
const interpolationMatchesAnyText = (literal) => new RegExp("^" + literal.split(HOLE).map(escapeRegex).join(".+") + "$");

function identifierLiteralRegexes() {
  return swift.flatMap(({ lines }) =>
    lines.flatMap((line) => [...swiftStringLiterals(line)].filter(startsLikeIdentifier).map(interpolationMatchesAnyText))
  );
}

const ID = /^[a-z][a-z0-9_]*(?:-[a-z0-9_]+)*(?:-[a-z0-9_]+|-<[^<>]+>)$/;

const skillNames = new Set(fs.readdirSync(skillsDir));
const isSkillName = (token) => skillNames.has(token);
const isNamedAsCapture = (textBefore) => /(?:capture|attach(?: it)? as)\s+$/.test(textBefore);
const isDisclaimedIdentifier = (textAfter) => textAfter.startsWith(" is not an app identifier");

function verifySkillDocs() {
  return [...skillNames].filter((n) => n.startsWith("verify-")).sort().flatMap((skill) => {
    const features = path.join(skillsDir, skill, "features");
    const featureDocs = fs.existsSync(features)
      ? fs.readdirSync(features).filter((n) => n.endsWith(".md")).sort().map((n) => path.join(features, n))
      : [];
    return [path.join(skillsDir, skill, "SKILL.md"), ...featureDocs];
  });
}

function featureIds() {
  const ids = [];
  for (const doc of verifySkillDocs()) {
    const rel = path.relative(repo, doc);
    fs.readFileSync(doc, "utf8").split("\n").forEach((line, i) => {
      for (const m of line.matchAll(/`([^`]+)`/g)) {
        const token = m[1];
        if (!ID.test(token) || isSkillName(token)) continue;
        if (isNamedAsCapture(line.slice(0, m.index))) continue;
        if (isDisclaimedIdentifier(line.slice(m.index + m[0].length))) continue;
        ids.push({ token, at: rel + ":" + (i + 1) });
      }
    });
  }
  return ids;
}

test("every accessibility identifier a verify skill feature names exists in Sources", () => {
  const patterns = identifierLiteralRegexes();
  const ids = featureIds();
  assert.ok(ids.length > 30, "found only " + ids.length + " identifiers; the token rule no longer reads the feature docs");
  const missing = ids
    .filter(({ token }) => !patterns.some((p) => p.test(token.replace(/<[^<>]+>/g, "x"))))
    .map(({ token, at }) => token + " at " + at);
  assert.deepEqual(missing, [], "these identifiers are in no Sources string literal; fix the doc or the view");
});

function actionRowList(line) {
  const view = line.match(/`([A-Za-z0-9_]+\.swift)`/);
  const list = line.replace(/`[^`]*`/g, "").replace(/\([^)]*\)/g, "").match(/action row: (.+?)(?:[,;] with |[.;]|$)/);
  if (!list) return null;
  const words = list[1]
    .split(",")
    .map((part) => part.trim().match(/^([A-Z][A-Za-z]*)/)?.[1])
    .filter(Boolean);
  return { view: view && view[1], words };
}

function missingActionButtons(words, viewSource) {
  const code = stripSwiftComments(viewSource);
  return words
    .filter((word) => !code.includes("todo-" + word.toLowerCase() + "-button"))
    .map((word) => word + " has no todo-" + word.toLowerCase() + "-button");
}

test("the action-row read ignores comments, prose tails and the action-less row", () => {
  assert.deepEqual(
    actionRowList("- **Expand** reveals the action row: Archive, Complete, and a memo at the end.").words,
    ["Archive", "Complete"],
  );
  assert.deepEqual(
    actionRowList("- **Expand** reveals the action row: Edit (custom Todos only), Archive, Complete, with a memo (`TodoExpansionPanelView.swift`).").words,
    ["Edit", "Archive", "Complete"],
  );
  const view = '// todo-delete-button in a comment\nlet complete = "todo-complete-button"\n';
  assert.deepEqual(missingActionButtons(["Archive", "Delete", "Complete"], view), [
    "Archive has no todo-archive-button",
    "Delete has no todo-delete-button",
  ]);
});

test("every action a verify feature doc lists in the expansion row has a button in the view it names", () => {
  const views = new Map();
  const findings = [];
  let rows = 0;
  for (const doc of verifySkillDocs()) {
    const rel = path.relative(repo, doc);
    fs.readFileSync(doc, "utf8").split("\n").forEach((line, i) => {
      const row = actionRowList(line);
      if (!row) return;
      const at = rel + ":" + (i + 1);
      rows += 1;
      if (row.words.length === 0) {
        findings.push("the action row at " + at + " names no action");
        return;
      }
      if (!row.view) {
        findings.push("the action row at " + at + " names no view");
        return;
      }
      if (!views.has(row.view)) {
        const file = walk(sourcesDir).find((f) => path.basename(f) === row.view);
        views.set(row.view, file ? fs.readFileSync(file, "utf8") : null);
      }
      const source = views.get(row.view);
      if (source === null) {
        findings.push(row.view + " at " + at + " is not a Sources file");
        return;
      }
      findings.push(...missingActionButtons(row.words, source).map((f) => f + " at " + at + " in " + row.view));
    });
  }
  assert.ok(rows > 0, "no doc carries an expansion action row; the read no longer works");
  assert.deepEqual(findings, [], "these actions are not buttons in the view their doc names; fix the doc or the view");
});

test("every request*Confirmation func in Sources has a caller in Sources", () => {
  const declared = [];
  for (const { rel, lines } of swift) {
    lines.forEach((line, i) => {
      const m = line.match(/\bfunc (request[A-Za-z0-9_]*Confirmation)\s*\(/);
      if (m) declared.push({ name: m[1], at: rel + ":" + (i + 1) });
    });
  }
  assert.ok(declared.length > 0, "no request*Confirmation func found; the scan no longer reads Sources");
  const uncalled = declared
    .filter(({ name }) =>
      !swift.some(({ lines }) =>
        lines.some((line) => !/\bfunc /.test(line) && new RegExp("\\b" + name + "\\s*\\(").test(line))
      )
    )
    .map(({ name, at }) => name + " at " + at);
  assert.deepEqual(uncalled, [], "these confirmation requests have no caller in Sources, so the dialog they open is unreachable");
});
