"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const TABLE = path.join(__dirname, "clean-env.allow");
const SCOPES = new Set(["all", "row", "hook", "runner", "dropped", "machine", "path"]);
const FENCE_SCOPES = new Set(["row", "hook", "runner"]);

const entries = fs.readFileSync(TABLE, "utf8").split("\n").flatMap((line, i) => {
  if (!line.trim() || line.startsWith("#")) return [];
  const [name, scope, ...words] = line.trim().split(/\s+/);
  const fence = scope.startsWith("fence:") ? scope.slice("fence:".length).split(",") : null;
  const reason = fence ? words.slice(1) : words;
  if (!(fence ? fence.every((s) => FENCE_SCOPES.has(s)) : SCOPES.has(scope)) || !reason.length) {
    throw new Error(TABLE + ":" + (i + 1) + ": a line is <name> <all|row|hook|runner|dropped|machine|path> <reason> or <name> fence:<row|hook|runner>,... <value> <reason>, got: " + line);
  }
  if (fence && (!/^~?\//.test(words[0]) || path.posix.normalize(words[0]) !== words[0] || words[0].endsWith("/"))) {
    throw new Error(TABLE + ":" + (i + 1) + ": a fence value is a normalized absolute path, with no ., .. or / at the end, since a link in it is followed, got: " + line);
  }
  return [fence ? { name, scope: "fence", fence, value: words[0], reason: reason.join(" ") } : { name, scope, reason: reason.join(" ") }];
});

const HOME = os.userInfo().homedir;
const underHome = (value) => (value.startsWith("~/") ? path.join(HOME, value.slice(2)) : value);
const MACHINE = { PATH: entries.filter((e) => e.scope === "path").map((e) => underHome(e.name)).join(":"), HOME };
const machineNames = entries.filter((e) => e.scope === "machine").map((e) => e.name).sort().join(" ");
if (machineNames !== "HOME PATH") throw new Error(TABLE + ": the machine lines are HOME and PATH, got: " + machineNames);

const matches = (entry, name) => {
  if (entry.name.endsWith("*")) return name.startsWith(entry.name.slice(0, -1));
  if (entry.name.startsWith("*")) return name.endsWith(entry.name.slice(1));
  return name === entry.name;
};
const allowed = (name, scope) => !entries.some((e) => e.scope === "dropped" && matches(e, name))
  && entries.some((e) => (e.scope === "all" || e.scope === scope || (scope === "runner" && e.scope === "row")) && matches(e, name));
const fences = (scope) => Object.fromEntries(entries.filter((e) => e.scope === "fence" && e.fence.includes(scope)).map((e) => [e.name, underHome(e.value)]));
const cleanEnv = (env, scope) => ({ ...Object.fromEntries(Object.entries(env).filter(([name]) => allowed(name, scope))), ...MACHINE, ...fences(scope) });

module.exports = { entries, matches, allowed, cleanEnv };
