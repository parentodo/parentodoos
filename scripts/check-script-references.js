const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const ROOT = execFileSync("git", ["rev-parse", "--show-toplevel"], { encoding: "utf8" }).trim();
const SCRIPTS = path.join(ROOT, "scripts");
const ALLOWLIST = path.join(SCRIPTS, "script-references-allowlist.json");

function trackedFiles() {
  return execFileSync("git", ["-c", "core.quotePath=false", "ls-files", "-z"], { cwd: ROOT, encoding: "utf8" })
    .split("\u0000")
    .filter(Boolean)
    .filter((f) => !f.startsWith("node_modules/"));
}

function allowlist() {
  if (!fs.existsSync(ALLOWLIST)) return {};
  return JSON.parse(fs.readFileSync(ALLOWLIST, "utf8"));
}

function main() {
  const files = trackedFiles();
  const contents = new Map();
  for (const f of files) {
    try {
      contents.set(f, fs.readFileSync(path.join(ROOT, f), "utf8"));
    } catch {
      continue;
    }
  }
  const allowed = allowlist();
  const scripts = fs.readdirSync(SCRIPTS).filter((f) => f.endsWith(".sh") || (f.endsWith(".js") && !f.endsWith(".test.js")));

  const failures = [];
  for (const name of scripts) {
    const self = `scripts/${name}`;
    const ownTest = `${self.replace(/\.(sh|js)$/, "")}.test.js`;
    const callers = [];
    for (const [file, body] of contents) {
      if (file === self || file === ownTest) continue;
      if (body.includes(name)) callers.push(file);
    }
    if (callers.length > 0) continue;
    const entry = allowed[self];
    if (entry && entry.reason && entry.reason.trim()) continue;
    failures.push(self);
  }

  const stale = Object.keys(allowed).filter((p) => !fs.existsSync(path.join(ROOT, p)));
  for (const p of stale) console.error(`stale allowlist entry (file gone): ${p}`);

  if (failures.length > 0 || stale.length > 0) {
    if (failures.length > 0) {
      console.error("unreferenced scripts (nothing outside their own test names them):");
      for (const f of failures) console.error(`  ${f}`);
      console.error("");
      console.error("Delete it, or add { \"reason\": \"...\" } for it in scripts/script-references-allowlist.json.");
      console.error("The reason must say what runs it: a hook, preflight, a documented entry point, or a human command.");
    }
    process.exit(1);
  }
  console.log(`script references ok (${scripts.length} scripts)`);
}

main();
