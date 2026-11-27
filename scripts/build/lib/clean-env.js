"use strict";
const fs = require("node:fs");
const path = require("node:path");

const TABLE = path.join(__dirname, "clean-env.allow");
const SCOPES = new Set(["all", "row", "hook", "dropped"]);

const entries = fs.readFileSync(TABLE, "utf8").split("\n").flatMap((line, i) => {
  if (!line.trim() || line.startsWith("#")) return [];
  const [name, scope, ...reason] = line.trim().split(/\s+/);
  if (!SCOPES.has(scope) || !reason.length) throw new Error(TABLE + ":" + (i + 1) + ": a line is <name> <all|row|hook|dropped> <reason>, got: " + line);
  return [{ name, scope, reason: reason.join(" ") }];
});

const matches = (entry, name) => (entry.name.endsWith("*") ? name.startsWith(entry.name.slice(0, -1)) : name === entry.name);
const allowed = (name, scope) => entries.some((e) => (e.scope === "all" || e.scope === scope) && matches(e, name));
const cleanEnv = (env, scope) => Object.fromEntries(Object.entries(env).filter(([name]) => allowed(name, scope)));

module.exports = { entries, matches, allowed, cleanEnv };
