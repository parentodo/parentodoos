"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const TABLE = path.join(__dirname, "clean-env.allow");
const SCOPES = new Set(["all", "row", "hook", "dropped", "machine", "path"]);

const entries = fs.readFileSync(TABLE, "utf8").split("\n").flatMap((line, i) => {
  if (!line.trim() || line.startsWith("#")) return [];
  const [name, scope, ...reason] = line.trim().split(/\s+/);
  if (!SCOPES.has(scope) || !reason.length) throw new Error(TABLE + ":" + (i + 1) + ": a line is <name> <all|row|hook|dropped|machine|path> <reason>, got: " + line);
  return [{ name, scope, reason: reason.join(" ") }];
});

const MACHINE = { PATH: entries.filter((e) => e.scope === "path").map((e) => e.name).join(":"), HOME: os.userInfo().homedir };
const machineNames = entries.filter((e) => e.scope === "machine").map((e) => e.name).sort().join(" ");
if (machineNames !== "HOME PATH") throw new Error(TABLE + ": the machine lines are HOME and PATH, got: " + machineNames);

const matches = (entry, name) => (entry.name.endsWith("*") ? name.startsWith(entry.name.slice(0, -1)) : name === entry.name);
const allowed = (name, scope) => !entries.some((e) => e.scope === "dropped" && matches(e, name))
  && entries.some((e) => (e.scope === "all" || e.scope === scope) && matches(e, name));
const cleanEnv = (env, scope) => ({ ...Object.fromEntries(Object.entries(env).filter(([name]) => allowed(name, scope))), ...MACHINE });

module.exports = { entries, matches, allowed, cleanEnv };
