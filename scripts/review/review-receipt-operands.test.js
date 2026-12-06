// Review r4 and r5 of fix/receipt-status-line: awk reads an operand like x=y.md as an assignment, and grep reads one
// like -v as an option; both then read stdin. So the receipt scripts read every file a variable names through a
// redirect (< "$path"), and never pass a variable as a file operand of grep, awk, sed, od, head, tail, wc, cut, sort,
// cat, sha256sum or shasum. This test scans every shell file under scripts/review for such an operand.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const READERS = new Set(["grep", "awk", "sed", "od", "head", "tail", "wc", "cut", "sort", "cat", "sha256sum", "shasum"]);
// Options that take the next word as their value, per reader.
const VALUE_OPTIONS = { grep: "efmABC", awk: "vFf", sed: "ef", od: "AtjN", head: "nc", tail: "nc", cut: "dfcb", sort: "kto", shasum: "a" };
// Readers whose first operand is a program or a pattern, not a file (unless -e or -f gave it).
const PROGRAM_FIRST = new Set(["grep", "awk", "sed"]);
// The only variable file operands allowed, each with the guard that makes it safe.
const ALLOWED = [
  { file: "scripts/review/lib/covering-candidates.sh", word: '"$@"', why: "awk needs FILENAME; covering_candidates returns 1 for any operand that is not an absolute path before awk runs" },
  { file: "scripts/review/lib/receipt-field.sh", word: '"${files[@]}"', why: "awk needs FILENAME; receipt_index puts ./ before every path that is not absolute, so none starts with = or -" },
  { file: "scripts/review/lib/merge-shape.sh", word: '"$@"', why: "awk needs FILENAME; marker_lookalike is called only with mktemp paths, and mktemp names never start with = or -" },
  { file: "scripts/review/lib/merge-shape.sh", word: '"$f_merged"', why: "f_merged is a mktemp path, which never starts with = or -" },
  { file: "scripts/review/lib/merge-shape.sh", word: '"$f_res"', why: "f_res is a mktemp path, which never starts with = or -" },
];

// One pass over the shell text with a stack of contexts (top, "..." and $( ... )). Returns the text with the inside
// of single quotes and comments blanked (same length, so offsets keep their line), and which offsets are literal text
// inside double quotes, where a reader name is a word of a message, not a command.
function scanShell(source) {
  const chars = source.split("");
  const quoted = new Uint8Array(source.length);
  const stack = ["top"];
  for (let i = 0; i < chars.length; i += 1) {
    const ctx = stack[stack.length - 1];
    const c = chars[i];
    if (ctx === "dq") quoted[i] = 1;
    if (c === "\\") { if (ctx === "dq") quoted[i + 1] = 1; i += 1; continue; }
    if (ctx !== "dq" && c === "'") {
      let j = i + 1;
      while (j < chars.length && chars[j] !== "'") { if (chars[j] !== "\n") chars[j] = "x"; else chars[j] = "x"; j += 1; }
      i = j;
      continue;
    }
    if (ctx !== "dq" && c === "#" && (i === 0 || /\s/.test(chars[i - 1]))) {
      while (i < chars.length && chars[i] !== "\n") { chars[i] = " "; i += 1; }
      i -= 1;
      continue;
    }
    if (c === '"') { if (ctx === "dq") stack.pop(); else stack.push("dq"); continue; }
    if (c === "$" && chars[i + 1] === "(") { stack.push("paren"); i += 1; continue; }
    if (ctx !== "dq" && c === "(") { stack.push("paren"); continue; }
    if (ctx === "paren" && c === ")") { stack.pop(); continue; }
  }
  return { text: chars.join(""), quoted };
}

// The words of one simple command that starts at from, up to |, ;, &, a newline or the ) that closes its $( ... ).
function commandWords(text, from) {
  const words = [];
  let word = "";
  let inDouble = false;
  let depth = 0;
  const flush = () => { if (word) words.push(word); word = ""; };
  for (let i = from; i < text.length; i += 1) {
    const c = text[i];
    if (c === "\\") {
      if (text[i + 1] === "\n" && !inDouble) { flush(); i += 1; continue; }
      word += text.slice(i, i + 2); i += 1; continue;
    }
    if (inDouble) {
      if (c === '"' && depth === 0) inDouble = false;
      else if (c === "(" && text[i - 1] === "$") depth += 1;
      else if (c === ")" && depth > 0) depth -= 1;
      word += c;
      continue;
    }
    if (c === '"') { inDouble = true; word += c; continue; }
    if (c === "$" && text[i + 1] === "(") {
      let level = 0;
      let j = i + 1;
      for (; j < text.length; j += 1) { if (text[j] === "(") level += 1; if (text[j] === ")" && --level === 0) break; }
      word += text.slice(i, j + 1); i = j; continue;
    }
    if (c === "<" && text[i + 1] === "(") {
      let level = 0;
      let j = i + 1;
      for (; j < text.length; j += 1) { if (text[j] === "(") level += 1; if (text[j] === ")" && --level === 0) break; }
      word += text.slice(i, j + 1); i = j; continue;
    }
    if ("|;&\n)".includes(c)) break;
    if (c === " " || c === "\t") { flush(); continue; }
    word += c;
  }
  flush();
  return words;
}

const expands = (word) => /\$/.test(word.replace(/\\\$/g, ""));

function operandFindings(file, source) {
  const { text, quoted } = scanShell(source);
  const findings = [];
  const start = /(^|[\s|;&(!{}])(?:LC_ALL=C\s+)?(grep|awk|sed|od|head|tail|wc|cut|sort|cat|sha256sum|shasum)(?=\s)/gm;
  for (const match of text.matchAll(start)) {
    const reader = match[2];
    if (!READERS.has(reader) || quoted[match.index + match[0].length - reader.length]) continue;
    const at = match.index + match[0].length;
    const words = commandWords(text, at);
    let programGiven = !PROGRAM_FIRST.has(reader);
    let optionsDone = false;
    for (let k = 0; k < words.length; k += 1) {
      const word = words[k];
      if (/^\d*(<<<|<|>>|>)/.test(word)) {
        if (/^\d*(<<<|<|>>|>)&?$/.test(word)) k += 1;
        continue;
      }
      if (!optionsDone && word === "--") { optionsDone = true; continue; }
      if (!optionsDone && /^-./.test(word) && !expands(word)) {
        const letters = word.slice(1);
        const value = VALUE_OPTIONS[reader] || "";
        if (letters.length === 1 && value.includes(letters)) {
          if ("ef".includes(letters) && PROGRAM_FIRST.has(reader) && !(reader === "awk" && letters === "e")) programGiven = true;
          if (reader === "grep" && letters === "f" || reader === "sed" && letters === "f" || reader === "awk" && letters === "f") {
            if (expands(words[k + 1] || "")) findings.push({ file, line: source.slice(0, match.index + match[1].length).split("\n").length, reader, word: words[k + 1] });
          }
          k += 1;
        }
        continue;
      }
      if (!programGiven) { programGiven = true; continue; }
      if (!expands(word)) continue;
      if (ALLOWED.some((allowed) => allowed.file === file && allowed.word === word)) continue;
      findings.push({ file, line: source.slice(0, match.index + match[1].length).split("\n").length, reader, word });
    }
  }
  return findings;
}

const repoRoot = path.join(__dirname, "..", "..");
const shellFiles = () => {
  const out = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".sh") || ["pre-commit", "pre-merge-commit", "pre-push", "commit-msg"].includes(entry.name)) out.push(full);
    }
  };
  walk(__dirname);
  return out.map((full) => path.relative(repoRoot, full));
};

test("no shell file under scripts/review passes a variable as a file operand of a reader", () => {
  const files = shellFiles();
  assert.ok(files.includes("scripts/review/review-receipt.sh"));
  const findings = files.flatMap((file) => operandFindings(file, fs.readFileSync(path.join(repoRoot, file), "utf8")));
  assert.deepEqual(findings.map((f) => `${f.file}:${f.line} ${f.reader} ${f.word}`), [],
    "read the file with < \"$path\" instead (an operand like x=y.md or -v makes the reader read stdin)");
});

// The operand shapes found in review-receipt.sh before these rules (3fed26f3 and ff05db75), and the shapes that replace them.
test("the scan flags the operand shapes of 3fed26f3 and ff05db75 and passes their redirect forms", () => {
  const flagged = [
    ["awk", `  last="$(awk '/[^[:space:]]/ { n = NR; s = $0 } END { if (n) print n ":" s }' "$path")"`],
    ["grep", `  grep -qaE 'APPROVE|approve|APPROVED' "$report_path" \\\n    || fail "no approval"`],
    ["od", `  bad="$(LC_ALL=C od -An -tu1 -v "$path" 2>/dev/null | LC_ALL=C awk '{ print }')"`],
    ["sed", `field() { sed -n "s/.*\\"$1\\": *\\"\\([^\\"]*\\)\\".*/\\1/p" "$2" | head -n 1; }`],
    ["grep", `  grep -qaF -- "$reviewer" "$report"`],
    ["awk", `  LC_ALL=C awk '\n    { line = $0 }\n    END { print }' "$1"`],
    ["sha256sum", `  sum="$( { sha256sum "$receipt" 2>/dev/null || shasum -a 256 "$receipt"; } | cut -d' ' -f1)"`],
    ["grep", `  done < <(grep -aoE '[0-9a-f]{7,64}' "$report" | sort -u)`],
  ];
  for (const [reader, line] of flagged) {
    const findings = operandFindings("x.sh", line);
    assert.ok(findings.some((f) => f.reader === reader), `not flagged: ${line}`);
  }
  const passed = [
    `  last="$(awk '/[^[:space:]]/ { n = NR }' < "$path")"`,
    `  grep -qaE 'APPROVE|approve|APPROVED' < "$report_path" \\\n    || fail "no approval"`,
    `  bad="$(LC_ALL=C od -An -tu1 -v 2>/dev/null < "$path" | LC_ALL=C awk '{ print }')"`,
    `field() { sed -n "s/.*\\"$1\\": *\\"\\([^\\"]*\\)\\".*/\\1/p" < "$2" | head -n 1; }`,
    `  grep -qaF -- "$reviewer" < "$report"`,
    `  grep -qxF "$(basename "$receipt") $sum" 2>/dev/null < "$list"`,
    `  git -c core.quotePath=false diff-tree -p "$1" | LC_ALL=C awk -v n="$((parents - 1))" '{ print }'`,
    `  grep -qxF "$head" <<<"$landed" || continue`,
    `  if [ "$(wc -l <"$report_path")" -lt 5 ]; then`,
    `  printf '%s\\n' "$problems" | sed -n 's/^unproven //p'`,
  ];
  for (const line of passed) assert.deepEqual(operandFindings("x.sh", line), [], line);
});

module.exports = { operandFindings };
