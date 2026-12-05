"use strict";
// Preload for the script tests (script-test-deps.js sets NODE_OPTIONS="--require <this file>").
// It writes, per process and worker thread, the repo paths a test file loads or reads, so the gate can run only the
// tests a change can affect. Each record goes to PARENTODO_TRACE_DIR at once: a killed process loses nothing.
//   ["test", path]   the test file this process or thread works for (first line)
//   ["read", path]   a module it loaded or a file it read or probed; "dir/" is a folder it listed or probed
//   ["blind", name]  a command it started whose reads cannot be seen (not node, or a node child it cannot trace)
//   ["blindread", path]  a repo path that command names in its arguments or its own environment
//   ["error", text]  the tracer itself failed; script-test-deps.js fails the run
// How it sees: Module._extensions (every require of .js, .json and .node, at load time, because a test may delete
// modules from the module cache), the public fs read, list and probe calls, and child_process (a node child gets the
// tracer's variables and preload added whether or not it names an env; a command that is not node is blind).
// Module._resolveFilename: the names a relative require tried before the file it found (a file added there wins).
// A command that is not node is "blind" unless it provably cannot read the repo: it runs with a working folder
// outside the repo and no argument or environment value it passes names a repo path. A blind command also records
// each repo path its arguments or its own environment name, so a test can declare those inputs.
// Blind spots: a command that is not node, or a node child whose arguments cannot take an injected env (both recorded
// as "blind", the test is then always selected), a repo path a contained command computes at run time instead of
// naming, dynamic import()
// of an ES module, a test that replaces an fs function, and reads made through a file descriptor that this file did
// not see opened. Node's own reads of package.json, .npmrc and node_modules are not seen either; any change to such a
// file selects the full set (RESOLUTION in lib/script-test-deps.js).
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

  const real = { append: fs.appendFileSync, realpath: fs.realpathSync.native, stat: fs.statSync, exists: fs.existsSync, read: fs.readFileSync };
  const root = real.realpath(rootArg);
  // The repo path of an absolute path, through symlinks. null: outside the repo, or under node_modules or .git.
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

  // The real path of file, resolving its nearest existing ancestor when it does not exist yet.
  function realSpec(file) {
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
    return path.join(at, rest);
  }
  // True when file is the repo or lies under it, node_modules and .git included: a command there can climb into the repo.
  function strictlyInside(file) {
    const spec = realSpec(file);
    if (!spec) return false;
    const rel = path.relative(root, spec);
    return rel === "" || (!rel.startsWith("..") && !path.isAbsolute(rel));
  }

  const optionsOf = (args) => args.find((one) => one !== null && typeof one === "object" && !Array.isArray(one));
  const childCwd = (args) => {
    const options = optionsOf(args);
    return path.resolve(options && typeof options.cwd === "string" ? options.cwd : process.cwd());
  };
  // The strings of a command line: the command, each string argument, and each string of an array argument.
  function commandStrings(command, args) {
    const out = [String(command)];
    for (const one of args) {
      if (typeof one === "string") out.push(one);
      else if (Array.isArray(one)) for (const item of one) if (typeof item === "string") out.push(item);
    }
    return out;
  }
  const PATH_WORDS = /[\s"'`;|&<>()$=,:]+/;
  // PWD and OLDPWD are reset by the child's own shell, and these names belong to the harness, not the test, so a
  // recording does not depend on the machine that made it.
  const HARNESS_ENV = (name) => name === "PWD" || name === "OLDPWD" || name === "CLAUDE_PROJECT_DIR" || name === "INIT_CWD" || name.startsWith("PARENTODO_");
  // True when the text names the repo or a path under it, as an absolute path or relative to cwd.
  function mentionsRepo(text, cwd) {
    const value = String(text);
    if (value.includes(root)) return true;
    for (const token of value.split(PATH_WORDS)) {
      if (!token) continue;
      if (strictlyInside(path.isAbsolute(token) ? token : path.resolve(cwd, token))) return true;
    }
    return false;
  }
  // A shell or a scripting language reads a script file it is given, so a script outside the repo that names the repo
  // root is not contained. An inline script ("bash -c ...") is already in the command line.
  const INTERPRETERS = new Set(["bash", "sh", "zsh", "dash", "python", "python3", "ruby", "perl"]);
  function scriptReadsRepo(command, args, cwd) {
    if (!INTERPRETERS.has(path.basename(String(command)).replace(/\.exe$/, ""))) return false;
    for (const one of args.flatMap((arg) => (Array.isArray(arg) ? arg : typeof arg === "string" ? [arg] : []))) {
      if (typeof one !== "string" || one.startsWith("-")) continue;
      const file = path.resolve(cwd, one);
      if (strictlyInside(file)) return true;
      let text;
      try { text = String(real.read(file, "utf8")); } catch { continue; }
      if (text.includes(root)) return true;
    }
    return false;
  }
  // A command that is not node is contained when it cannot read the repo: it runs outside the repo and neither its
  // command line, the script it is given, nor the environment it is given names a repo path.
  function contained(command, args) {
    const cwd = childCwd(args);
    if (strictlyInside(cwd)) return false;
    if (commandStrings(command, args).some((text) => mentionsRepo(text, cwd))) return false;
    if (scriptReadsRepo(command, args, cwd)) return false;
    const options = optionsOf(args);
    const env = options && options.env !== null && typeof options.env === "object" && !Array.isArray(options.env) ? options.env : null;
    if (env) for (const [name, value] of Object.entries(env)) if (!HARNESS_ENV(name) && typeof value === "string" && value.includes(root)) return false;
    return true;
  }
  // The repo paths a blind command names, so a test can declare them as its inputs. "*" is a value that names the
  // repo root without a path a declaration could cover.
  function blindReads(command, args) {
    const cwd = childCwd(args);
    const out = new Set();
    const add = (text) => {
      let found = false;
      for (const token of String(text).split(PATH_WORDS)) {
        if (!token) continue;
        const absolute = path.isAbsolute(token);
        const target = absolute ? token : path.resolve(cwd, token);
        const rel = repoPath(target);
        if (rel === null) continue;
        // A bare word such as "true" or "sh" is not a path: only an absolute path or one that exists counts.
        if (!absolute && !real.exists(target)) continue;
        out.add(rel === "" ? "*" : rel);
        found = true;
      }
      if (!found && String(text).includes(root)) out.add("*");
    };
    for (const text of commandStrings(command, args)) add(text);
    const options = optionsOf(args);
    const env = options && options.env !== null && typeof options.env === "object" && !Array.isArray(options.env) ? options.env : null;
    if (env) for (const [name, value] of Object.entries(env)) if (!HARNESS_ENV(name) && typeof value === "string" && value.includes(root)) add(value);
    return out;
  }

  if (!process.env.PARENTODO_TRACE_TEST) {
    // node --test starts each test file as a child with NODE_TEST_CONTEXT; the runner itself has --test and no test.
    if (!isMainThread || process.execArgv.includes("--test") || !process.env.NODE_TEST_CONTEXT || !process.argv[1]) return;
    const test = repoPath(process.argv[1]);
    if (!test) return;
    // Worker threads and child processes copy the environment, so their records name the same test.
    process.env.PARENTODO_TRACE_TEST = test;
  }
  const testId = process.env.PARENTODO_TRACE_TEST;
  // The trace settings are the tool's own, not context a test inspects: capture them, then take them out of the
  // environment and take this preload out of NODE_OPTIONS (a spawned node child gets both back below).
  const preloadFlag = "--require " + JSON.stringify(__filename);
  delete process.env.PARENTODO_TRACE_DIR;
  delete process.env.PARENTODO_TRACE_ROOT;
  delete process.env.PARENTODO_TRACE_TEST;
  process.env.NODE_OPTIONS = String(process.env.NODE_OPTIONS || "").split(preloadFlag).join(" ").split("--require " + __filename).join(" ").trim();
  if (!process.env.NODE_OPTIONS) delete process.env.NODE_OPTIONS;

  const out = path.join(dir, process.pid + "-" + threadId + ".trace");
  const seen = new Set();
  function emit(kind, value) {
    const key = kind + "\t" + value;
    if (seen.has(key)) return;
    seen.add(key);
    try {
      real.append(out, JSON.stringify([kind, value]) + "\n");
    } catch (error) {
      // The run is over and its folder is gone: a child that outlived its test has nobody left to tell.
      if (!error || error.code !== "ENOENT") throw error;
    }
  }
  emit("test", testId);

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
  // that exists, through its own stat calls. The names it tried before the one it took are inputs too.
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

  const mine = { PARENTODO_TRACE_DIR: dir, PARENTODO_TRACE_ROOT: rootArg, PARENTODO_TRACE_TEST: testId };
  const isOptions = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
  // A node child that names no env inherits this process's, which the tracer has already scrubbed, so the child would
  // run untraced. Give it the trace variables and the preload as if it had inherited them.
  function tracedEnv(own) {
    const env = own ? { ...own, ...mine } : { ...process.env, ...mine };
    const options = String(own ? own.NODE_OPTIONS || "" : process.env.NODE_OPTIONS || "");
    env.NODE_OPTIONS = options.includes(preloadFlag) ? options : (options + " " + preloadFlag).trim();
    return env;
  }
  function wrapSpawn(name, shell) {
    const original = childProcess[name];
    if (typeof original !== "function") return;
    const wrapped = function (command, ...rest) {
      const base = path.basename(String(command)).replace(/\.exe$/, "");
      const isNode = name === "fork" || command === process.execPath || base === "node";
      if (!isNode && !contained(command, rest)) {
        emit("blind", shell ? "sh -c (" + name + ")" : base);
        for (const one of blindReads(command, rest)) emit("blindread", one);
      }
      if (!isNode) return Reflect.apply(original, this, [command, ...rest]);
      const at = rest.findIndex(isOptions);
      if (at !== -1) {
        const own = rest[at].env;
        // A nested tool that names its own trace folder owns its children: it gets none of the tracer's files or
        // variables, so a test that runs a traced suite of its own sees its own settings.
        if (isOptions(own) && own.PARENTODO_TRACE_DIR && own.PARENTODO_TRACE_DIR !== dir) return Reflect.apply(original, this, [command, ...rest]);
        rest[at] = { ...rest[at], env: tracedEnv(isOptions(own) ? own : null) };
        return Reflect.apply(original, this, [command, ...rest]);
      }
      if (rest.length === 0 || (rest.length === 1 && Array.isArray(rest[0]))) {
        return Reflect.apply(original, this, [command, ...rest, { env: tracedEnv(null) }]);
      }
      emit("blind", "node (" + name + " options shape)");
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
