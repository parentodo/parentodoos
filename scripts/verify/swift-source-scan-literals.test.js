// The source-scan pins (parentodo-ios/ParentodoTests/SwiftSourceScan.swift) skip what they read as a string or regex
// literal. If the scan reads a literal longer than swiftc does, the code in between is skipped too and a pin can read
// green over a call it never saw (review source-scan-pins r1: #"""# read as a multi-line raw string). This test checks
// the property the review asked for: in every file the scan accepts and swiftc parses, each literal the scan skips,
// on its own as "let _ = <literal>", parses under swiftc as one string, interpolated string or regex literal.
// The corpus is the attack cases in fixtures/swift-source-scan-literals and every .swift file under parentodo-ios.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const ROOT = path.join(__dirname, "..", "..");
const SCANNER = path.join(ROOT, "parentodo-ios", "ParentodoTests", "SwiftSourceScan.swift");
const CLI = path.join(__dirname, "swift-source-scan-literals", "main.swift");
const FIXTURES = path.join(__dirname, "fixtures", "swift-source-scan-literals");
const LITERAL_NODES = new Set(["string_literal_expr", "interpolated_string_literal_expr", "regex_literal_expr"]);
const BATCH = 500;
// Errors that say nothing about how a file lexes: $0 in a literal taken from a closure, and top-level code, which is
// valid in main.swift (where the attack cases ran) but not in a primary file of a batch.
const NOT_LEXING = new Set([
  "anonymous closure argument not contained in a closure",
  "expressions are not allowed at the top level",
  "statements are not allowed at the top level",
]);

const swiftc = spawnSync("sh", ["-c", "command -v swiftc"], { encoding: "utf8" }).stdout.trim();
if (!swiftc) console.log("swift-source-scan-literals: swiftc is not on PATH, so the literal check cannot run");

function swiftFiles(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) return swiftFiles(full);
    return entry.isFile() && entry.name.endsWith(".swift") ? [full] : [];
  });
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: "utf8", maxBuffer: 1 << 30, ...options });
  if (result.error) throw result.error;
  return result;
}

// One frontend for a batch (the driver would start one per file). Each file is a primary file, lexed on its own.
// Returns the first error that bears on lexing in each file, by path.
function frontend(action, files) {
  const result = run(swiftc, ["-frontend", action, "-swift-version", "6", ...files.flatMap((file) => ["-primary-file", file])]);
  assert.ok(result.status === 0 || /: error: /.test(result.stderr), `swiftc ${action} failed:\n${result.stderr.trim()}`);
  const named = new Set(files);
  const failed = new Map();
  for (const match of result.stderr.matchAll(/^(.*?\.swift):\d+:\d+: error: (.*)$/gm)) {
    if (named.has(match[1]) && !failed.has(match[1]) && !NOT_LEXING.has(match[2])) failed.set(match[1], match[2]);
  }
  return { stdout: result.stdout, failed };
}

function inBatches(files, each) {
  for (let start = 0; start < files.length; start += BATCH) each(files.slice(start, start + BATCH));
}

// swiftc checks a regex literal's body only when it type-checks, so -parse passes a file with a regex no compiler
// accepts. That file is not Swift, so a literal that fails only there is no failure.
function hasBadRegex(file) {
  const sdk = run("xcrun", ["--show-sdk-path"]).stdout.trim();
  const result = run(swiftc, ["-frontend", "-typecheck", "-sdk", sdk, "-swift-version", "6", "-primary-file", file]);
  return /: error: cannot parse regular expression/.test(result.stderr);
}

test("every literal the source scan skips parses under swiftc as one literal", { skip: !swiftc && "swiftc is not on PATH" }, () => {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), "swift-source-scan-literals-"));
  try {
    const binary = path.join(work, "literals");
    fs.copyFileSync(SCANNER, path.join(work, "SwiftSourceScan.swift"));
    fs.copyFileSync(CLI, path.join(work, "main.swift"));
    const build = run(swiftc, ["-swift-version", "6", "SwiftSourceScan.swift", "main.swift", "-o", binary], { cwd: work });
    assert.equal(build.status, 0, `the scan CLI does not compile:\n${build.stdout}${build.stderr}`);

    const corpus = [...swiftFiles(FIXTURES), ...swiftFiles(path.join(ROOT, "parentodo-ios"))];
    const scanned = run(binary, [], { input: corpus.join("\n") + "\n" });
    assert.equal(scanned.status, 0, `the scan CLI failed:\n${scanned.stderr}`);
    const reports = scanned.stdout.trim().split("\n").map((line) => JSON.parse(line));
    assert.equal(reports.length, corpus.length);

    // Only valid Swift has literals to compare: a file swiftc cannot parse, or one the scan refuses (a pin fails on
    // it), is left out.
    const unparsed = new Set();
    inBatches(corpus, (files) => {
      for (const file of frontend("-parse", files).failed.keys()) unparsed.add(file);
    });
    const origins = new Map();
    let refused = 0;
    for (const report of reports) {
      if (report.error || report.diagnostics > 0) {
        refused += 1;
        continue;
      }
      if (unparsed.has(report.path)) continue;
      for (const literal of report.literals) origins.set(literal, [...(origins.get(literal) ?? []), report.path]);
    }

    const literals = [...origins.keys()];
    const probes = literals.map((literal, n) => {
      const probe = path.join(work, `literal-${n}.swift`);
      fs.writeFileSync(probe, `let _ = ${literal}\n`);
      return probe;
    });
    const failures = [];
    inBatches(probes, (files) => {
      const dumped = frontend("-dump-parse", files);
      // The dump lists each file's top-level items at an indent of two, and each names its file in range=[...].
      const items = new Map(files.map((file) => [file, []]));
      for (const item of dumped.stdout.split(/^(?=  \()/m).slice(1)) {
        const file = /range=\[(.*?\.swift):/.exec(item.slice(0, item.indexOf("\n")))?.[1];
        assert.ok(items.has(file), `a top-level item names no file of this batch: ${item.slice(0, 200)}`);
        items.get(file).push(item);
      }
      for (const file of files) {
        const [item, ...more] = items.get(file);
        const init = item && /\(original_init=(\w+)/.exec(item)?.[1];
        const whole = more.length === 0 && item.startsWith("  (pattern_binding_decl") &&
          item.match(/^    \(pattern_entry/gm)?.length === 1 && LITERAL_NODES.has(init);
        if (dumped.failed.has(file) || !whole) {
          const literal = literals[probes.indexOf(file)];
          failures.push({ literal, reading: dumped.failed.get(file) ?? `${more.length + 1} item(s), ${init}` });
        }
      }
    });
    const badRegex = new Map();
    const real = failures.filter(({ literal }) =>
      origins.get(literal).some((file) => {
        if (!badRegex.has(file)) badRegex.set(file, hasBadRegex(file));
        return !badRegex.get(file);
      })
    );
    console.log(
      `swift-source-scan-literals: ${corpus.length} files, ${unparsed.size} swiftc cannot parse, ${refused} the scan ` +
        `refuses, ${literals.length} distinct literals checked, ${failures.length - real.length} only in a file with a ` +
        `regex swiftc rejects, ${real.length} not one literal`
    );
    assert.ok(literals.length > 0, "no literal was checked");
    assert.deepEqual(
      real.map(({ literal, reading }) =>
        `${path.relative(ROOT, origins.get(literal)[0])}: ${JSON.stringify(literal.slice(0, 160))} reads as ${reading}`
      ),
      []
    );
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
});
