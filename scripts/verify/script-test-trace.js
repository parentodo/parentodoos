"use strict";
// Preload for the script tests (script-test-deps.js sets NODE_OPTIONS="--require <this file>").
// It writes, per process and worker thread, the repo paths a test file loads or reads, so the gate can run only the
// tests a change can affect. Each record goes to PARENTODO_TRACE_DIR at once: a killed process loses nothing.
//   ["test", path]   the test file this process or thread works for (first line)
//   ["read", path]   a module it loaded or a file it read or probed; "dir/" is a folder it listed or probed
//   ["blind", name]  a command it started whose reads cannot be seen (not node, or a node child it cannot trace)
//   ["blindread", path]  a repo path that command names in its arguments or the environment it will see
//   ["blindopen", text]  why a blind command's reads cannot be enumerated, so no declaration can clear its "*"
//   ["error", text]  the tracer itself failed; script-test-deps.js fails the run
// How it sees: Module._extensions (every require of .js, .json and .node, at load time, because a test may delete
// modules from the module cache), the public fs read, list and probe calls, and child_process (a node child gets the
// tracer's variables and preload added whether or not it names an env; a command that is not node is blind), and
// worker_threads.Worker (a worker gets the same variables and preload).
// Module._resolveFilename: the names a relative require tried before the file it found (a file added there wins).
// A command that is not node is "blind" unless it provably cannot read the repo: it runs with a working folder
// outside the repo, and none of its arguments, an outside file it is handed or is itself, or the environment it will
// see names a repo path. An explicit env is the test's own and is handed over as set; only an inherited one is
// scrubbed. A blind command records each repo path its arguments or that environment name, so a test can declare
// those inputs. A command that runs inside the repo, or whose environment or a file it is handed names it, records
// "blindopen" instead: its reads cannot be enumerated, so a declaration never clears its "*".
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
  const optionsAt = (args) => args.findIndex((one) => one !== null && typeof one === "object" && !Array.isArray(one));
  const childCwd = (args) => {
    const options = optionsOf(args);
    return path.resolve(options && typeof options.cwd === "string" ? options.cwd : process.cwd());
  };
  function commandStrings(command, args) {
    const out = [String(command)];
    for (const one of args) {
      if (typeof one === "string") out.push(one);
      else if (Array.isArray(one)) for (const item of one) if (typeof item === "string") out.push(item);
    }
    return out;
  }
  const stringArgs = (args) => args.flatMap((one) => (Array.isArray(one) ? one : typeof one === "string" ? [one] : []));
  const PATH_WORDS = /[\s"'`;|&<>()$=,:]+/;
  // An explicit env is the test's own and is handed to the child exactly as set. Only an inherited environment is
  // scrubbed, because the harness sets names that point at the machine that records; the child then gets the scanned
  // copy. rewritten says which of the two the child needs.
  function childEnvironment(options, cwd) {
    const own = options && options.env !== null && typeof options.env === "object" && !Array.isArray(options.env) ? options.env : null;
    if (own) return { env: own, rewritten: false };
    const env = { ...process.env };
    delete env.CLAUDE_PROJECT_DIR;
    delete env.INIT_CWD;
    delete env.OLDPWD;
    env.PWD = cwd;
    return { env, rewritten: true };
  }
  // A shell sets PWD from its own folder at startup, and git finds its repository from the working folder and its own
  // GIT_* and -C inputs, never PWD, so a stale PWD is not a path either reads. Any other value, and PWD for any other
  // command, is one the child can read and use.
  const PWD_SAFE = new Set(["bash", "sh", "zsh", "dash", "ksh", "git"]);
  const envNamesRepo = (command, env) => Object.entries(env).some(([name, value]) => typeof value === "string" && value.includes(root) && !(name === "PWD" && PWD_SAFE.has(path.basename(String(command)).replace(/\.exe$/, ""))));
  function mentionsRepo(text, cwd) {
    const value = String(text);
    if (value.includes(root)) return true;
    for (const token of value.split(PATH_WORDS)) {
      if (!token) continue;
      if (strictlyInside(path.isAbsolute(token) ? token : path.resolve(cwd, token))) return true;
    }
    return false;
  }
  // The command itself and any file it is handed can be a script under another name, so an outside file that names
  // the repo root is an input. Read it, up to 1 MiB, and look. A path that lies in the repo is caught by mentionsRepo.
  function fileReadsRepo(command, args, cwd) {
    for (const one of [String(command), ...stringArgs(args)]) {
      if (!one || one.startsWith("-")) continue;
      const file = path.isAbsolute(one) ? one : path.resolve(cwd, one);
      if (strictlyInside(file)) return true;
      let stat;
      try { stat = real.stat(file); } catch { continue; }
      if (!stat.isFile() || stat.size > 1024 * 1024) continue;
      let text;
      try { text = String(real.read(file, "utf8")); } catch { continue; }
      if (text.includes(root)) return true;
    }
    return false;
  }
  // True when a command that is not node cannot read the repo: it runs outside the repo, and its command line, any
  // outside file it is handed or is itself, and the environment it will see name no repo path.
  function containment(command, args, environment) {
    const cwd = childCwd(args);
    if (strictlyInside(cwd)) return false;
    if (commandStrings(command, args).some((text) => mentionsRepo(text, cwd))) return false;
    if (fileReadsRepo(command, args, cwd)) return false;
    if (envNamesRepo(command, environment.env)) return false;
    return true;
  }
  // The repo paths a blind command names, so a test can declare them as its inputs. A directory keeps its trailing
  // slash, which is how a declaration covers a folder. "*" is a value that names the repo root without a path a
  // declaration could cover.
  function blindReads(command, args, env) {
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
        let folder = false;
        try { folder = real.stat(target).isDirectory(); } catch {}
        out.add(rel === "" ? "*" : folder ? rel + "/" : rel);
        found = true;
      }
      if (!found && String(text).includes(root)) out.add("*");
    };
    for (const text of commandStrings(command, args)) add(text);
    for (const value of Object.values(env)) if (typeof value === "string") add(value);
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
  // Give the child the exact environment containment examined, so nothing it can read was left unscanned.
  function withEnvironment(args, env) {
    const at = optionsAt(args);
    if (at !== -1) { args[at] = { ...args[at], env }; return args; }
    if (args.length > 0 && typeof args[0] === "function") return [{ env }, ...args];
    return [...args, { env }];
  }
  function wrapSpawn(name, shell) {
    const original = childProcess[name];
    if (typeof original !== "function") return;
    const wrapped = function (command, ...rest) {
      const base = path.basename(String(command)).replace(/\.exe$/, "");
      const isNode = name === "fork" || command === process.execPath || base === "node";
      if (!isNode) {
        const cwd = childCwd(rest);
        const environment = childEnvironment(optionsOf(rest), cwd);
        if (!containment(command, rest, environment)) {
          emit("blind", shell ? "sh -c (" + name + ")" : base);
          if (strictlyInside(cwd) || envNamesRepo(command, environment.env) || fileReadsRepo(command, rest, cwd)) emit("blindopen", "reads cannot be enumerated");
          for (const one of blindReads(command, rest, environment.env)) emit("blindread", one);
        }
        if (environment.rewritten) rest = withEnvironment(rest, environment.env);
      }
      if (!isNode) return Reflect.apply(original, this, [command, ...rest]);
      const at = rest.findIndex(isOptions);
      if (at !== -1) {
        const own = rest[at].env;
        // A nested tool that names its own trace folder owns its children: it gets none of the tracer's files or
        // variables, so a test that runs a traced suite of its own sees its own settings. Its reads go to that folder,
        // which the test chose, so they are not seen here and no declaration can bound them.
        if (isOptions(own) && own.PARENTODO_TRACE_DIR && own.PARENTODO_TRACE_DIR !== dir) {
          emit("blind", "node (its own trace folder)");
          emit("blindopen", "a node child that names its own trace folder");
          return Reflect.apply(original, this, [command, ...rest]);
        }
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

  // A worker thread starts with a copy of this scrubbed environment, and an execArgv of its own drops the preload, so
  // it would run untraced. Hand it the trace variables and the preload. One that shares this environment cannot be.
  const workerThreads = require("node:worker_threads");
  const BaseWorker = workerThreads.Worker;
  if (typeof BaseWorker === "function") {
    workerThreads.Worker = class Worker extends BaseWorker {
      constructor(filename, options) {
        const own = isOptions(options) ? options : {};
        if (own.env === workerThreads.SHARE_ENV) {
          emit("blind", "worker_threads (SHARE_ENV)");
          emit("blindopen", "a worker thread that shares the scrubbed environment");
          super(filename, options);
          return;
        }
        const traced = { ...own, env: tracedEnv(isOptions(own.env) ? own.env : null) };
        // With no execArgv the worker inherits this process's options, the preload among them.
        if (Array.isArray(own.execArgv) && !own.execArgv.includes(__filename)) traced.execArgv = [...own.execArgv, "--require", __filename];
        super(filename, traced);
      }
    };
  }
})();
