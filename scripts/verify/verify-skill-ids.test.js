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

const swift = walk(sourcesDir)
  .filter((f) => f.endsWith(".swift"))
  .map((f) => ({ rel: path.relative(repo, f), lines: fs.readFileSync(f, "utf8").split("\n") }));

// Each single-line Swift string literal that starts like an identifier, as a regex; an interpolation matches any text.
function literalPatterns() {
  const patterns = [];
  for (const { lines } of swift) {
    for (const line of lines) {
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
        if (/^[a-z][a-z0-9_]*-/.test(body)) {
          const source = body.split(HOLE).map((s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".+");
          patterns.push(new RegExp("^" + source + "$"));
        }
        i = j + 1;
      }
    }
  }
  return patterns;
}

const ID = /^[a-z][a-z0-9_]*(?:-[a-z0-9_]+)*(?:-[a-z0-9_]+|-<[^<>]+>)$/;

// A backticked kebab-case token in a verify skill's features/*.md is an accessibility identifier, unless the
// line names it as a capture ("capture `x`", "attach it as `x`"), says "`x` is not an app identifier", or it is a skill name.
function featureIds() {
  const skills = new Set(fs.readdirSync(skillsDir));
  const ids = [];
  for (const skill of [...skills].filter((n) => n.startsWith("verify-")).sort()) {
    const dir = path.join(skillsDir, skill, "features");
    if (!fs.existsSync(dir)) continue;
    for (const name of fs.readdirSync(dir).filter((n) => n.endsWith(".md")).sort()) {
      const rel = path.relative(repo, path.join(dir, name));
      fs.readFileSync(path.join(dir, name), "utf8").split("\n").forEach((line, i) => {
        for (const m of line.matchAll(/`([^`]+)`/g)) {
          const token = m[1];
          if (!ID.test(token) || skills.has(token)) continue;
          if (/(?:capture|attach(?: it)? as)\s+$/.test(line.slice(0, m.index))) continue;
          if (line.slice(m.index + m[0].length).startsWith(" is not an app identifier")) continue;
          ids.push({ token, at: rel + ":" + (i + 1) });
        }
      });
    }
  }
  return ids;
}

test("every accessibility identifier a verify skill feature names exists in Sources", () => {
  const patterns = literalPatterns();
  const ids = featureIds();
  assert.ok(ids.length > 30, "found only " + ids.length + " identifiers; the token rule no longer reads the feature docs");
  const missing = ids
    .filter(({ token }) => !patterns.some((p) => p.test(token.replace(/<[^<>]+>/g, "x"))))
    .map(({ token, at }) => token + " at " + at);
  assert.deepEqual(missing, [], "these identifiers are in no Sources string literal; fix the doc or the view");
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
        lines.some((line) => {
          const code = line.replace(/\/\/.*$/, "");
          return !/\bfunc /.test(code) && new RegExp("\\b" + name + "\\s*\\(").test(code);
        })
      )
    )
    .map(({ name, at }) => name + " at " + at);
  assert.deepEqual(uncalled, [], "these confirmation requests have no caller in Sources, so the dialog they open is unreachable");
});
