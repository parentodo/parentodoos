"use strict";
// Preload for the Cloud Functions unit tests (functions-test-deps.js sets NODE_OPTIONS="--require <this file>").
// It writes, per process and worker thread, the repo paths a test file loads or reads, so the git hooks can run only
// the tests a change can affect. Each record goes to PARENTODO_TRACE_DIR at once: a killed process loses nothing.
//   ["test", path]   the test file this process or thread works for (first line)
//   ["read", path]   a module it loaded or a file it read or probed; "dir/" is a folder it listed or probed
//   ["blind", name]  a command it started whose reads cannot be seen (anything but node)
//   ["child", {cmd, cwd, paths}]  the same command: cwd is true when it starts inside the repo, paths the repo files
//                    and folders its arguments name (scripts/verify/script-test-deps.js lists these, see lib/test-deps.js)
//   ["error", text]  the tracer itself failed; functions-test-deps.js fails the run
// How it sees: Module._extensions (every require of .js, .json and .node, at load time, because
// functions/test/formal-replay-harness.js deletes modules from require.cache), the public fs read, list and probe
// calls, and child_process (a child started with an env of its own gets the tracer's variables added).
// Module._resolveFilename: the names a relative require tried before the file it found (a file added there wins).
// Blind spots, each one named in scripts/verify/checks.d/README: a command that is not node (recorded as "blind", the
// test is then always selected), dynamic import() of an ES module, a test that replaces an fs function, and reads made
// through a file descriptor that this file did not see opened. functions-test-deps.test.js proves the last three are
// absent from functions/ today. Node's own reads of package.json, .npmrc and node_modules are not seen either; any
// change to such a file selects the full set (RESOLUTION in functions-test-deps.js).
(() => {
  const dir = process.env.PARENTODO_TRACE_DIR;
  const rootArg = process.env.PARENTODO_TRACE_ROOT;
  if (!dir || !rootArg) return;
  const fs = require("node:fs");
  const path = require("node:path");
  const Module = require("node:module");
  const childProcess = require("node:child_process");
  const { fileURLToPath } = require("node:url");
  const { threadId, isMainThread } = require("node:worker_threads");

  const real = { append: fs.appendFileSync, realpath: fs.realpathSync.native, stat: fs.statSync };
  let root;
  // A root that does not exist (a test that sets every PARENTODO_ switch to "1") is no traced run.
  try { root = real.realpath(rootArg); } catch { return; }
  // Only the tracer of the traced tree records. A test of the selector runs a traced run of its own on a fake repo,
  // whose processes then load this file too (through the outer NODE_OPTIONS): here it stays out of that run.
  try {
    if (real.realpath(__filename) !== real.realpath(path.join(root, "scripts/verify/functions-test-trace.js"))) return;
  } catch {
    return;
  }
  // The repo path of an absolute path, through symlinks (a snapshot lives under /var, which is /private/var, and
  // functions/node_modules links to a cache outside the repo). null: outside the repo, or under node_modules or .git.
  function repoPath(file) {
    let at = path.resolve(file);
    let rest = "";
    for (;;) {
      try { at = real.realpath(at); break; } catch {
        const up = path.dirname(at);
        if (up === at) return null;
        rest = path.join(path.basename(at), rest);
        at = up;
      }
    }
    const rel = path.relative(root, path.join(at, rest));
    if (rel.startsWith("..") || path.isAbsolute(rel)) return null;
    const parts = rel.split(path.sep);
    if (parts.includes("node_modules") || parts[0] === ".git") return null;
    return parts.join("/");
  }

  if (!process.env.PARENTODO_TRACE_TEST) {
    // node --test starts each test file as a child with NODE_TEST_CONTEXT; the runner itself has --test and no test.
    if (!isMainThread || process.execArgv.includes("--test") || !process.env.NODE_TEST_CONTEXT || !process.argv[1]) return;
    const test = repoPath(process.argv[1]);
    if (!test) return;
    // Worker threads and child processes copy the environment, so their records name the same test.
    process.env.PARENTODO_TRACE_TEST = test;
  }

  const out = path.join(dir, process.pid + "-" + threadId + ".trace");
  const seen = new Set();
  function emit(kind, value) {
    const key = kind + "\t" + (typeof value === "string" ? value : JSON.stringify(value));
    if (seen.has(key)) return;
    seen.add(key);
    try {
      real.append(out, JSON.stringify([kind, value]) + "\n");
    } catch (error) {
      // The run is over and its folder is gone: a child that outlived its test has nobody left to tell.
      if (!error || error.code !== "ENOENT") throw error;
    }
  }
  emit("test", process.env.PARENTODO_TRACE_TEST);

  const known = new Map();
  function note(target, listed) {
    try {
      if (target instanceof URL) target = fileURLToPath(target);
      else if (Buffer.isBuffer(target)) target = target.toString();
      if (typeof target !== "string") return;
      const key = (listed ? "d" : "f") + path.resolve(target);
      if (known.has(key)) return;
      known.set(key, true);
      let rel = repoPath(target);
      if (rel === null) return;
      let folder = listed;
      if (!folder) try { folder = real.stat(path.join(root, rel)).isDirectory(); } catch {}
      // A probe or a listing of the repo root: every change counts.
      if (rel === "") rel = "*";
      else if (folder) rel += "/";
      emit("read", rel);
    } catch (error) {
      emit("error", "note " + String(target) + ": " + (error && error.message));
    }
  }

  function wrap(object, name, listed) {
    const original = object[name];
    if (typeof original !== "function") return;
    const wrapped = function (target, ...rest) {
      note(target, listed);
      return Reflect.apply(original, this, [target, ...rest]);
    };
    for (const key of Reflect.ownKeys(original)) {
      if (key === "length" || key === "name" || key === "prototype") continue;
      Object.defineProperty(wrapped, key, Object.getOwnPropertyDescriptor(original, key));
    }
    Object.defineProperty(wrapped, "name", { value: name });
    object[name] = wrapped;
  }
  const READS = ["readFile", "stat", "lstat", "access", "open", "copyFile", "cp", "readlink"];
  const LISTS = ["readdir", "opendir"];
  for (const name of READS) { wrap(fs, name, false); wrap(fs, name + "Sync", false); wrap(fs.promises, name, false); }
  for (const name of LISTS) { wrap(fs, name, true); wrap(fs, name + "Sync", true); wrap(fs.promises, name, true); }
  for (const name of ["exists", "existsSync", "createReadStream"]) wrap(fs, name, false);

  const extensions = Module._extensions;
  if (!extensions || typeof extensions[".js"] !== "function" || typeof extensions[".json"] !== "function") {
    emit("error", "this node (" + process.version + ") has no Module._extensions to wrap, so loaded modules cannot be recorded");
  } else {
    for (const ext of Object.keys(extensions)) {
      const load = extensions[ext];
      extensions[ext] = function (module, filename) {
        note(filename, false);
        return Reflect.apply(load, this, arguments);
      };
    }
  }

  // The resolver tries require("./x") as x, x.js, x.json, x.node, x/package.json, x/index.js, ... and takes the first
  // that exists, through its own stat calls. The names it tried before the one it took are inputs too: a file added
  // there takes its place.
  const resolveFilename = Module._resolveFilename;
  if (typeof resolveFilename !== "function") {
    emit("error", "this node (" + process.version + ") has no Module._resolveFilename to wrap, so the names a require tried cannot be recorded");
  } else {
    Module._resolveFilename = function (request, parent) {
      const resolved = Reflect.apply(resolveFilename, this, arguments);
      try {
        if (typeof request === "string" && typeof resolved === "string" && (path.isAbsolute(request) || /^\.\.?(\/|$)/.test(request))) {
          const base = path.resolve(parent && parent.filename ? path.dirname(parent.filename) : process.cwd(), request);
          const exts = Object.keys(Module._extensions);
          const target = repoPath(resolved);
          for (const candidate of [base, ...exts.map((ext) => base + ext), path.join(base, "package.json"), ...exts.map((ext) => path.join(base, "index" + ext))]) {
            if (repoPath(candidate) === target) break;
            note(candidate, false);
          }
        }
      } catch (error) {
        emit("error", "resolve " + String(request) + ": " + (error && error.message));
      }
      return resolved;
    };
  }

  // What a command that is not node can reach in the repo: its working folder, and the repo files and folders its
  // arguments name (a word with no space, as written or from that folder). The repo top itself is the cwd case.
  function childRecord(words, cmd, options) {
    const cwd = options.cwd ? String(options.cwd instanceof URL ? fileURLToPath(options.cwd) : options.cwd) : process.cwd();
    const paths = new Set();
    for (let word of words) {
      word = word.replace(/^['"]|['";]+$/g, "");
      if (!word || /\s/.test(word) || !(word.includes("/") || word.includes("."))) continue;
      const rel = repoPath(path.resolve(cwd, word));
      if (!rel) continue;
      let folder = false;
      try { folder = real.stat(path.join(root, rel)).isDirectory(); } catch { continue; }
      paths.add(folder ? rel + "/" : rel);
    }
    return { cmd, cwd: repoPath(cwd) !== null, paths: [...paths].sort() };
  }

  const preload = "--require " + JSON.stringify(__filename);
  const mine = { PARENTODO_TRACE_DIR: dir, PARENTODO_TRACE_ROOT: rootArg, PARENTODO_TRACE_TEST: process.env.PARENTODO_TRACE_TEST };
  const isOptions = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
  function wrapSpawn(name, shell) {
    const original = childProcess[name];
    if (typeof original !== "function") return;
    const wrapped = function (command, ...rest) {
      const base = path.basename(String(command)).replace(/\.exe$/, "");
      if (shell) emit("blind", "sh -c (" + name + ")");
      else if (name !== "fork" && command !== process.execPath && base !== "node") emit("blind", base);
      const at = rest.findIndex(isOptions);
      if (shell || (name !== "fork" && command !== process.execPath && base !== "node")) {
        try {
          emit("child", childRecord(shell ? String(command).split(/\s+/) : [String(command), ...(Array.isArray(rest[0]) ? rest[0].map(String) : [])], shell ? "sh" : base, at === -1 ? {} : rest[at]));
        } catch (error) {
          emit("error", "child " + String(command) + ": " + (error && error.message));
        }
      }
      // A child that runs a traced run of its own (a test of the selector) keeps its trace folder and its test.
      const nested = at !== -1 && isOptions(rest[at].env) && rest[at].env.PARENTODO_TRACE_DIR && rest[at].env.PARENTODO_TRACE_DIR !== dir;
      if (at !== -1 && isOptions(rest[at].env) && !nested) {
        const env = { ...rest[at].env, ...mine };
        const options = String(rest[at].env.NODE_OPTIONS || "");
        env.NODE_OPTIONS = options.includes(preload) ? options : (options + " " + preload).trim();
        rest[at] = { ...rest[at], env };
      }
      return Reflect.apply(original, this, [command, ...rest]);
    };
    for (const key of Reflect.ownKeys(original)) {
      if (key === "length" || key === "name" || key === "prototype") continue;
      Object.defineProperty(wrapped, key, Object.getOwnPropertyDescriptor(original, key));
    }
    childProcess[name] = wrapped;
  }
  for (const name of ["spawn", "spawnSync", "execFile", "execFileSync", "fork"]) wrapSpawn(name, false);
  for (const name of ["exec", "execSync"]) wrapSpawn(name, true);
})();
