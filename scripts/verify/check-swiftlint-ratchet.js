#!/usr/bin/env node
// Usage:
//   node scripts/verify/check-swiftlint-ratchet.js [--all|--staged]   fail on drift
//   node scripts/verify/check-swiftlint-ratchet.js --update           lower counts after a fix
//
// Some SwiftLint rules in parentodo-ios/.swiftlint.yml still have old sites. Those files are
// listed in the rule's "excluded:" block so the Xcode build passes, and swiftlint-ratchet.json
// records how many sites each file has and why. This check lints those files without the
// exclusions and fails when a count grows, when it shrinks without the JSON being lowered, when
// a reason is missing, or when the excluded block and the JSON disagree.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");

const REPO_ROOT = path.resolve(__dirname, "../..");
const IOS_DIR = path.join(REPO_ROOT, "parentodo-ios");
const CONFIG_PATH = path.join(IOS_DIR, ".swiftlint.yml");
const SOURCES_DIR = path.join(IOS_DIR, "Parentodo/Sources");
const RATCHET_PATH = path.join(__dirname, "swiftlint-ratchet.json");
const RATCHET_REL = "scripts/verify/swiftlint-ratchet.json";
const CONFIG_REL = "parentodo-ios/.swiftlint.yml";
const EXCLUDED_MARKER = "    # Ratchet: scripts/verify/swiftlint-ratchet.json owns this list. Lower it, never add to it.";

function parseCustomRules(yml) {
  const lines = yml.split("\n");
  const start = lines.indexOf("custom_rules:");
  if (start === -1) return new Map();
  const rules = new Map();
  let current = null;
  for (let i = start + 1; i < lines.length; i += 1) {
    const line = lines[i];
    if (/^\S/.test(line)) break;
    const head = /^  ([a-z0-9_]+):\s*$/.exec(line);
    if (head) {
      current = { id: head[1], start: i, end: i + 1 };
      rules.set(current.id, current);
      continue;
    }
    if (current && (line.startsWith("    ") || line.trim() === "")) {
      if (line.trim() !== "") current.end = i + 1;
      continue;
    }
    if (/^  #/.test(line)) current = null;
  }
  for (const rule of rules.values()) {
    rule.lines = lines.slice(rule.start, rule.end);
    rule.text = rule.lines.join("\n");
    const severity = /^    severity:\s*(\w+)/m.exec(rule.text);
    rule.severity = severity ? severity[1] : null;
    rule.message = messageOf(rule.lines);
  }
  return rules;
}

function messageOf(ruleLines) {
  const at = ruleLines.findIndex((line) => /^    message:\s*\|\s*$/.test(line));
  if (at === -1) {
    const inline = ruleLines.map((line) => /^    message:\s*"(.*)"\s*$/.exec(line)).find(Boolean);
    return inline ? inline[1] : "";
  }
  const body = [];
  for (const line of ruleLines.slice(at + 1)) {
    if (!line.startsWith("      ")) break;
    body.push(line.slice(6));
  }
  return body.join("\n");
}

function fixTextOf(message) {
  const at = message.indexOf("Fix:");
  if (at === -1) return "see the rule message in " + CONFIG_REL + ".";
  const rest = message.slice(at + 4).split(/\n(?=Example:|Why:)/)[0];
  return rest.replace(/\s+/g, " ").trim();
}

function excludedBlock(files) {
  const out = [EXCLUDED_MARKER, "    excluded:"];
  for (const file of Object.keys(files).sort()) {
    out.push('      - ".*/Parentodo/Sources/' + file.replace(/\./g, "\\\\.") + '$"');
  }
  return out;
}

function currentExcluded(rule) {
  const at = rule.lines.indexOf(EXCLUDED_MARKER);
  if (at === -1) return null;
  const out = rule.lines.slice(at, at + 2);
  for (const line of rule.lines.slice(at + 2)) {
    if (!line.startsWith("      - ")) break;
    out.push(line);
  }
  return out;
}

function probeConfig(rules, ids) {
  const out = ["only_rules:", "  - custom_rules", "custom_rules:"];
  for (const id of ids) {
    const rule = rules.get(id);
    const block = currentExcluded(rule);
    const drop = new Set();
    if (block) {
      const at = rule.lines.indexOf(EXCLUDED_MARKER);
      for (let i = at; i < at + block.length; i += 1) drop.add(i);
    }
    rule.lines.forEach((line, i) => {
      if (!drop.has(i)) out.push(line);
    });
  }
  return out.join("\n") + "\n";
}

function lintCounts(rules, ids, sourcesDir = SOURCES_DIR) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "swiftlint-ratchet-"));
  const config = path.join(dir, "probe.yml");
  fs.writeFileSync(config, probeConfig(rules, ids));
  const run = spawnSync("swiftlint", ["lint", "--quiet", "--no-cache", "--reporter", "json", "--config", config, sourcesDir], {
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  fs.rmSync(dir, { recursive: true, force: true });
  if (run.error) throw new Error("SWIFTLINT_RATCHET: swiftlint did not run (" + run.error.message + "). Fix: brew install swiftlint.");
  if (run.status !== 0 && run.status !== 2) {
    throw new Error("SWIFTLINT_RATCHET: swiftlint exited " + run.status + ". Output: " + (run.stderr || run.stdout).slice(0, 500));
  }
  if (!run.stdout || !run.stdout.trim().startsWith("[")) {
    throw new Error("SWIFTLINT_RATCHET: swiftlint printed no JSON. Fix: run 'swiftlint version' and 'brew install swiftlint'.");
  }
  let violations;
  try {
    violations = JSON.parse(run.stdout || "[]");
  } catch {
    throw new Error("SWIFTLINT_RATCHET: swiftlint printed no JSON. Output: " + (run.stderr || run.stdout).slice(0, 500));
  }
  const counts = {};
  const base = fs.realpathSync(sourcesDir);
  for (const v of violations) {
    const file = path.relative(base, fs.realpathSync(v.file)).split(path.sep).join("/");
    counts[v.rule_id] ??= {};
    counts[v.rule_id][file] ??= { count: 0, lines: [] };
    counts[v.rule_id][file].count += 1;
    counts[v.rule_id][file].lines.push(v.line);
  }
  return counts;
}

function compare(ratchet, counts, rules) {
  const problems = [];
  const lowerable = [];
  for (const [id, files] of Object.entries(ratchet.rules)) {
    const rule = rules.get(id);
    if (!rule) {
      problems.push("SWIFTLINT_RATCHET: rule " + id + " is in " + RATCHET_REL + " but not in " + CONFIG_REL + ". Fix: delete the rule's entry from " + RATCHET_REL + ".");
      continue;
    }
    const fix = fixTextOf(rule.message);
    const got = counts[id] || {};
    for (const [file, entry] of Object.entries(files)) {
      if (typeof entry.reason !== "string" || entry.reason.trim() === "") {
        problems.push("SWIFTLINT_RATCHET: " + id + " has no reason for " + file + " at " + RATCHET_REL + ". Fix: write one factual sentence: what the site is and why it is not fixed yet.");
      }
      const now = got[file] ? got[file].count : 0;
      if (now > entry.count) {
        const where = got[file].lines.map((line) => "Parentodo/Sources/" + file + ":" + line).join(", ");
        problems.push("SWIFTLINT_RATCHET: " + id + " grew in " + file + " from " + entry.count + " to " + now + " at " + where + ". Fix: " + fix + " Do not raise the count in " + RATCHET_REL + ".");
      } else if (now < entry.count) {
        lowerable.push({ id, file, from: entry.count, to: now });
        problems.push("SWIFTLINT_RATCHET: " + id + " has " + now + " sites in " + file + " but " + RATCHET_REL + " says " + entry.count + ". Fix: run 'node scripts/verify/check-swiftlint-ratchet.js --update' to lower it and commit the result.");
      }
    }
    for (const [file, hit] of Object.entries(got)) {
      if (files[file]) continue;
      const where = hit.lines.map((line) => "Parentodo/Sources/" + file + ":" + line).join(", ");
      problems.push("SWIFTLINT_RATCHET: " + id + " has a new site at " + where + ". Fix: " + fix + " Do not add the file to " + RATCHET_REL + ".");
    }
    const want = excludedBlock(files);
    const have = currentExcluded(rule);
    if (!have || have.join("\n") !== want.join("\n")) {
      problems.push("SWIFTLINT_RATCHET: the excluded list of " + id + " in " + CONFIG_REL + " does not match " + RATCHET_REL + ". Fix: run 'node scripts/verify/check-swiftlint-ratchet.js --update'.");
    }
  }
  return { problems, lowerable };
}

function rewriteConfig(yml, ratchet) {
  let rules = parseCustomRules(yml);
  let lines = yml.split("\n");
  const ids = Object.keys(ratchet.rules).sort((a, b) => rules.get(b).start - rules.get(a).start);
  for (const id of ids) {
    const rule = rules.get(id);
    const have = currentExcluded(rule);
    const files = ratchet.rules[id];
    const want = Object.keys(files).length ? excludedBlock(files) : [];
    if (have) {
      const at = rule.start + rule.lines.indexOf(EXCLUDED_MARKER);
      lines.splice(at, have.length, ...want);
    } else {
      lines.splice(rule.end, 0, ...want);
    }
  }
  return lines.join("\n");
}

function update(ratchet, counts) {
  const next = JSON.parse(JSON.stringify(ratchet));
  const refused = [];
  for (const [id, files] of Object.entries(next.rules)) {
    const got = counts[id] || {};
    for (const [file, entry] of Object.entries(files)) {
      const now = got[file] ? got[file].count : 0;
      if (now > entry.count) refused.push(id + " " + file + " " + entry.count + " -> " + now);
      else if (now === 0) delete files[file];
      else entry.count = now;
    }
    for (const file of Object.keys(got)) {
      if (!files[file]) refused.push(id + " new file " + file);
    }
  }
  return { next, refused };
}

function stagedPaths() {
  const out = execFileSync("git", ["diff", "--cached", "--name-only", "-z"], { cwd: REPO_ROOT, encoding: "utf8" });
  return out.split("\0").filter(Boolean);
}

function relevant(paths) {
  return paths.some(
    (p) => (p.startsWith("parentodo-ios/Parentodo/Sources/") && p.endsWith(".swift")) || p === CONFIG_REL || p === RATCHET_REL || p === "scripts/verify/check-swiftlint-ratchet.js",
  );
}

function main(argv) {
  if (argv.includes("--staged") && !relevant(stagedPaths())) return 0;
  const yml = fs.readFileSync(CONFIG_PATH, "utf8");
  const ratchet = JSON.parse(fs.readFileSync(RATCHET_PATH, "utf8"));
  const rules = parseCustomRules(yml);
  const ids = Object.keys(ratchet.rules).filter((id) => rules.has(id));
  const counts = lintCounts(rules, ids);
  if (argv.includes("--update")) {
    const { next, refused } = update(ratchet, counts);
    if (refused.length) {
      console.error("SWIFTLINT_RATCHET: --update only lowers counts. These grew: " + refused.join("; ") + ". Fix: remove the new sites, then run --update again.");
      return 1;
    }
    fs.writeFileSync(RATCHET_PATH, JSON.stringify(next, null, 2) + "\n");
    fs.writeFileSync(CONFIG_PATH, rewriteConfig(yml, next));
    console.log("swiftlint-ratchet: updated " + RATCHET_REL + " and " + CONFIG_REL);
    return 0;
  }
  const { problems } = compare(ratchet, counts, rules);
  for (const problem of problems) console.error(problem);
  if (problems.length) return 1;
  const total = Object.values(ratchet.rules).reduce((sum, files) => sum + Object.values(files).reduce((s, e) => s + e.count, 0), 0);
  console.log("swiftlint-ratchet: " + ids.length + " rules, " + total + " recorded sites, no drift");
  return 0;
}

module.exports = { relevant, parseCustomRules, messageOf, fixTextOf, excludedBlock, currentExcluded, probeConfig, lintCounts, compare, rewriteConfig, update, EXCLUDED_MARKER };

if (require.main === module) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
