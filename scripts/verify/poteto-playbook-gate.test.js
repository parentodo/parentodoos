const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const repo = path.join(__dirname, "..", "..");
const gate = path.join(repo, ".claude", "hooks", "poteto-playbook-gate.sh");
const bundled = "/plugins/cache/m/pstack/1.2.3/skills/poteto-mode/playbooks/feature.md";
const project = path.join(repo, ".agents", "playbooks", "parentodo-lane.md");
const repoFile = path.join(repo, "docs", "x.md");

const dirsNamed = (root, name) => fs.readdirSync(root, { withFileTypes: true }).filter((e) => e.isDirectory()).flatMap((e) => {
  const full = path.join(root, e.name);
  return [...(e.name === name ? [full] : []), ...dirsNamed(full, name)];
});

function newHome(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "playbook-gate-"));
  t.after(() => {
    spawnSync("/bin/chmod", ["-R", "u+rwx", home]);
    fs.rmSync(home, { recursive: true, force: true });
  });
  return home;
}

const isolatedGateEnv = (home, env = {}) => ({ PATH: process.env.PATH, HOME: home, ...env });

function actor(home, { session = "s1", agent, env = {} } = {}) {
  const base = { session_id: session, cwd: repo, ...(agent ? { agent_id: agent, agent_type: "general-purpose" } : {}) };
  const options = { encoding: "utf8", env: isolatedGateEnv(home, env) };
  const run = (payload, args = []) => spawnSync("/bin/bash", [gate, ...args], { ...options, input: typeof payload === "string" ? payload : JSON.stringify({ ...base, ...payload }) });
  const readPayload = (file, extra) => ({ hook_event_name: "PostToolUse", tool_name: "Read", tool_input: { file_path: file, ...extra } });
  return {
    run,
    load: (skill = "pstack:poteto-mode") => run({ hook_event_name: "PostToolUse", tool_name: "Skill", tool_input: { skill } }),
    read: (file, extra = {}) => run(readPayload(file, extra)),
    readAsync: (file) => new Promise((resolve) => {
      const child = spawn("/bin/bash", [gate], { env: options.env, stdio: ["pipe", "ignore", "ignore"] });
      child.on("close", resolve);
      child.stdin.end(JSON.stringify({ ...base, ...readPayload(file) }));
    }),
    edit: (file = repoFile, tool = "Edit") => run({ hook_event_name: "PreToolUse", tool_name: tool, tool_input: tool === "NotebookEdit" ? { notebook_path: file } : { file_path: file } }),
    agentCall: (tool = "Agent") => run({ hook_event_name: "PreToolUse", tool_name: tool, tool_input: { description: "d", prompt: "p", subagent_type: "general-purpose" } }),
    sendMessage: () => run({ hook_event_name: "PreToolUse", tool_name: "SendMessage", tool_input: { to: "deleg1", message: "edit and commit" } }),
    compact: () => run({ hook_event_name: "SessionStart", source: "compact" }),
    commitVerdict: () => run({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "git commit -m x" } }, ["--commit-verdict"]),
  };
}

const ok = (result) => assert.equal(result.status, 0, result.stderr);
const namesBundled = /skills\/poteto-mode\/playbooks\//;
const namesProject = /\.agents\/playbooks\/parentodo-lane\.md/;

test("an agent that loaded poteto-mode is refused an edit of a repo file until it read both playbooks", (t) => {
  const a = actor(newHome(t));
  ok(a.load());
  const refused = a.edit();
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this edit to docs\/x\.md\./);
  assert.match(refused.stderr, namesBundled);
  assert.match(refused.stderr, namesProject);
  assert.match(refused.stderr, /"Playbooks" section of .*SKILL\.md/);
  assert.match(refused.stderr, /tools\.Read/);
  assert.match(refused.stderr, /Then retry the edit unchanged\.\n$/);

  ok(a.read(bundled));
  const half = a.edit();
  assert.equal(half.status, 2, half.stderr);
  assert.match(half.stderr, namesProject);
  assert.doesNotMatch(half.stderr, namesBundled);

  ok(a.read(project));
  for (const tool of ["Write", "Edit", "MultiEdit", "NotebookEdit"]) ok(a.edit(repoFile, tool));
});

test("the refusal names the newest installed poteto-mode folder", (t) => {
  const home = newHome(t);
  for (const version of ["0.9.9", "0.9.10"]) fs.mkdirSync(path.join(home, ".claude", "plugins", "cache", "m", "pstack", version, "skills", "poteto-mode", "playbooks"), { recursive: true });
  const a = actor(home);
  ok(a.load());
  const refused = a.edit();
  assert.match(refused.stderr, /pstack\/0\.9\.10\/skills\/poteto-mode\/SKILL\.md/);
  assert.doesNotMatch(refused.stderr, /0\.9\.9/);
});

test("a context compaction voids both reads, keeps the load, and prints one reminder line", (t) => {
  const a = actor(newHome(t));
  ok(a.load());
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.edit());
  const compact = a.compact();
  ok(compact);
  assert.deepEqual(compact.stdout.trim().split("\n").length, 1, compact.stdout);
  assert.match(compact.stdout, /^poteto playbook gate: re-read /);
  assert.ok(compact.stdout.includes(bundled) && compact.stdout.includes(project), compact.stdout);
  const refused = a.edit();
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, namesBundled);
  assert.match(refused.stderr, namesProject);
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.edit());
});

test("an armed agent cannot spawn a subagent until it read both playbooks, and an unarmed one spawns freely", (t) => {
  const free = actor(newHome(t));
  for (const tool of ["Agent", "Task"]) ok(free.agentCall(tool));
  const home = newHome(t);
  const a = actor(home);
  ok(a.load());
  for (const tool of ["Agent", "Task"]) {
    const refused = a.agentCall(tool);
    assert.equal(refused.status, 2, refused.stderr);
    assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this Agent call, which can hand edits and commits to a subagent\./);
    assert.match(refused.stderr, namesBundled);
    assert.match(refused.stderr, namesProject);
    assert.match(refused.stderr, /Then retry the Agent call unchanged\.\n$/);
  }
  ok(a.read(bundled));
  assert.equal(a.agentCall().status, 2);
  ok(a.read(project));
  for (const tool of ["Agent", "Task"]) ok(a.agentCall(tool));
  const kid = actor(home, { agent: "kid1" });
  ok(kid.agentCall());
  ok(kid.load());
  assert.equal(kid.agentCall().status, 2);
  ok(a.compact());
  assert.equal(a.agentCall().status, 2);
});

test("an armed agent cannot instruct an existing delegate until it read both playbooks, also after a compaction", (t) => {
  const free = actor(newHome(t));
  ok(free.sendMessage());
  const a = actor(newHome(t));
  ok(a.load());
  const refused = a.sendMessage();
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this SendMessage call, which can hand edits and commits to a running agent\./);
  assert.match(refused.stderr, namesBundled);
  assert.match(refused.stderr, namesProject);
  assert.match(refused.stderr, /Then retry the SendMessage call unchanged\.\n$/);
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.sendMessage());
  ok(a.compact());
  assert.equal(a.sendMessage().status, 2);
});

test("an agent that did not load poteto-mode is not gated and gets no reminder", (t) => {
  const a = actor(newHome(t));
  ok(a.edit());
  const verdict = a.commitVerdict();
  ok(verdict);
  assert.equal(verdict.stderr, "");
  const compact = a.compact();
  ok(compact);
  assert.equal(compact.stdout, "");
});

test("the commit verdict refuses a gated agent with the commit wording and opens after both reads", (t) => {
  const a = actor(newHome(t));
  ok(a.load());
  const refused = a.commitVerdict();
  assert.equal(refused.status, 2, refused.stderr);
  assert.match(refused.stderr, /^POTETO PLAYBOOK GATE: refusing this git command, which can make a commit\./);
  assert.match(refused.stderr, /Then retry the commit unchanged\.\n$/);
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.commitVerdict());
});

test("fails closed when it cannot run: no jq, an unreadable payload, no session id, an unwritable state folder", (t) => {
  const home = newHome(t);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "playbook-gate-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  for (const tool of ["cat", "tr", "mkdir", "rm", "mv", "mktemp", "dirname", "sort", "tail"]) {
    const found = spawnSync("/usr/bin/which", [tool], { encoding: "utf8" }).stdout.trim();
    if (found) fs.symlinkSync(found, path.join(bin, tool));
  }
  const noJq = actor(home, { env: { PATH: bin } }).edit();
  assert.equal(noJq.status, 2);
  assert.match(noJq.stderr, /^POTETO PLAYBOOK GATE: .*could not run: jq is not installed.*Fix: install it/);

  const a = actor(home);
  const notJson = a.run("not json");
  assert.equal(notJson.status, 2);
  assert.match(notJson.stderr, /could not run/);

  for (const result of [actor(home, { session: "" }).edit(), actor(home, { session: "" }).commitVerdict(), actor(home, { session: "" }).load()]) {
    assert.equal(result.status, 2);
    assert.match(result.stderr, /could not run: the hook payload has no session_id/);
  }

  fs.chmodSync(home, 0o555);
  for (const result of [a.load(), a.edit(), a.commitVerdict()]) {
    assert.equal(result.status, 2);
    assert.match(result.stderr, /could not run: .*not writable/);
  }
});

test("a gated edit whose payload names no file is refused, and an ungated one passes", (t) => {
  const a = actor(newHome(t));
  const noFile = { hook_event_name: "PreToolUse", tool_name: "Write", tool_input: {} };
  ok(a.run(noFile));
  ok(a.load());
  const refused = a.run(noFile);
  assert.equal(refused.status, 2);
  assert.match(refused.stderr, /could not run: the Write payload names no file/);
});

test("each agent of a session is gated by its own load and opened by its own reads", (t) => {
  const home = newHome(t);
  const main = actor(home);
  const a1 = actor(home, { agent: "a1" });
  const a2 = actor(home, { agent: "a2" });
  ok(a1.load());
  ok(main.edit());
  ok(a2.edit());
  assert.equal(a1.edit().status, 2);
  ok(main.read(bundled));
  ok(main.read(project));
  assert.equal(a1.edit().status, 2);
  ok(a1.read(bundled));
  ok(a1.read(project));
  ok(a1.edit());

  ok(main.load());
  ok(main.edit());
  ok(main.compact());
  assert.equal(main.edit().status, 2, "a compaction with no agent_id voids the main reads");
  assert.equal(a1.edit().status, 2, "and the reads of every agent of the session");
  ok(actor(home, { session: "s2" }).edit());
});

test("two playbook reads that finish at the same time are both recorded", async (t) => {
  const home = newHome(t);
  for (let round = 0; round < 8; round++) {
    const a = actor(home, { session: "race-" + round });
    ok(a.load());
    await Promise.all([a.readAsync(bundled), a.readAsync(project)]);
    ok(a.edit());
  }
});

test("only a whole-file Read of a playbook counts, and only the poteto-mode skill loads", (t) => {
  const home = newHome(t);
  const a = actor(home);
  ok(a.load("poteto-mode"));
  assert.equal(a.edit().status, 2, "the skill name without its plugin namespace loads");
  ok(a.read(bundled, { limit: 50 }));
  ok(a.read(project, { offset: 10 }));
  const partial = a.edit();
  assert.equal(partial.status, 2, partial.stderr);
  assert.match(partial.stderr, namesBundled);
  assert.match(partial.stderr, namesProject);
  ok(a.read(path.join(repo, ".agents", "playbooks", "other.md")));
  ok(a.read("/plugins/cache/m/pstack/1.2.3/skills/poteto-mode/SKILL.md"));
  assert.equal(a.edit().status, 2);

  const helper = actor(home, { session: "s2" });
  ok(helper.load("pstack:poteto-help"));
  ok(helper.read("/plugins/cache/m/pstack/1.2.3/skills/poteto-mode/SKILL.md"));
  ok(helper.edit());
});

test("gates a notebook and a relative path in the checkout, and leaves files outside it open", (t) => {
  const a = actor(newHome(t));
  ok(a.load());
  assert.equal(a.edit(path.join(repo, "notes.ipynb"), "NotebookEdit").status, 2);
  const relative = a.edit("scripts/verify/new-file.js");
  assert.equal(relative.status, 2);
  assert.match(relative.stderr, /refusing this edit to scripts\/verify\/new-file\.js\./);
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "playbook-gate-outside-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  ok(a.edit(path.join(outside, "lanes", "report.md"), "Write"));
});

test("Skill and SessionStart payloads, which carry no file path, are processed", (t) => {
  const a = actor(newHome(t));
  ok(a.run({ hook_event_name: "PostToolUse", tool_name: "Skill", tool_input: { skill: "pstack:poteto-mode", args: "" } }));
  assert.equal(a.edit().status, 2, "the Skill payload recorded the load");
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.edit());
  ok(a.run({ hook_event_name: "SessionStart", source: "compact" }));
  assert.equal(a.edit().status, 2, "the SessionStart payload voided the reads");
  ok(a.run({ hook_event_name: "SessionStart", source: "startup" }));
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.run({ hook_event_name: "SessionStart", source: "resume" }));
  ok(a.edit());
});

test("a compaction that cannot delete the reads still voids them, and one playbook read does not restore the other", (t) => {
  const home = newHome(t);
  const a = actor(home);
  ok(a.load());
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.edit());
  const locked = dirsNamed(home, "read");
  assert.equal(locked.length, 1);
  fs.chmodSync(locked[0], 0o555);
  ok(a.compact());
  const refused = a.edit();
  assert.equal(refused.status, 2, "the old reads must not count after a compaction");
  assert.match(refused.stderr, namesBundled);
  assert.match(refused.stderr, namesProject);
  assert.equal(a.commitVerdict().status, 2);

  ok(a.read(bundled));
  const half = a.edit();
  assert.equal(half.status, 2, "the project read from before the compaction must not count");
  assert.match(half.stderr, namesProject);
  assert.doesNotMatch(half.stderr, namesBundled);
  ok(a.read(project));
  ok(a.edit());
});

test("an unwritable actor folder fails closed: a compaction cannot void the reads, so the next edit is refused", (t) => {
  const home = newHome(t);
  const a = actor(home);
  ok(a.load());
  ok(a.read(bundled));
  ok(a.read(project));
  ok(a.edit());
  const [read] = dirsNamed(home, "read");
  fs.chmodSync(read, 0o555);
  fs.chmodSync(path.dirname(read), 0o555);
  assert.equal(a.compact().status, 2);
  for (const result of [a.edit(), a.commitVerdict()]) {
    assert.equal(result.status, 2, "the old reads must not open the gate");
    assert.match(result.stderr, /could not run: .*not writable/);
  }
});

test("an unwritable session folder fails closed: a load that cannot be recorded does not leave the edit open", (t) => {
  const home = newHome(t);
  ok(actor(home).load());
  const [main] = dirsNamed(home, "main");
  fs.chmodSync(path.dirname(main), 0o555);
  const helper = actor(home, { agent: "a1" });
  assert.equal(helper.load().status, 2);
  const refused = helper.edit();
  assert.equal(refused.status, 2, "an agent whose load was lost would edit freely");
  assert.match(refused.stderr, /could not run: .*not writable/);
});

async function adapterSession(t, home, sessionId = "adapter-s1") {
  const saved = process.env.HOME;
  process.env.HOME = home;
  t.after(() => { process.env.HOME = saved; });
  const handlers = {};
  const { default: register } = await import(path.join(repo, ".omo", "extensions", "poteto-playbook-gate.ts"));
  register({ on: (name, handler) => { handlers[name] = handler; } });
  const ctx = { cwd: repo, hasUI: false, sessionManager: { getSessionId: () => sessionId }, ui: { notify() {} } };
  await handlers.session_start({}, ctx);
  return {
    input: (text) => handlers.input({ type: "input", text, source: "interactive" }, ctx),
    read: (file, extra = {}) => handlers.tool_result({ toolName: "read", isError: false, input: { path: file, ...extra } }, ctx),
    write: (file = repoFile, toolName = "write") => handlers.tool_call({ toolName, input: { path: file } }, ctx),
    compact: (accepted = true) => handlers.session_compact({ type: "session_compact", accepted }, ctx),
  };
}

test("senpi adapter: a /skill:poteto-mode input arms the gate, a compaction voids the reads, playbook reads open it", async (t) => {
  const s = await adapterSession(t, newHome(t));
  assert.equal(await s.write(), undefined, "an unloaded session is not gated");
  assert.deepEqual(await s.input("/skill:pstack:poteto-mode go"), { action: "continue" });
  const refused = await s.write();
  assert.equal(refused.block, true);
  assert.match(refused.reason, /^POTETO PLAYBOOK GATE: refusing this edit to docs\/x\.md\./);
  await s.read(bundled);
  await s.read(project);
  assert.equal(await s.write(), undefined);
  await s.compact();
  assert.equal((await s.write(repoFile, "edit")).block, true, "a compaction voids the reads");
  await s.read(bundled);
  await s.read(project);
  assert.equal(await s.write(), undefined);
});

test("senpi adapter: the bare skill name arms the gate, other skills and a rejected compaction do not change it", async (t) => {
  const s = await adapterSession(t, newHome(t));
  await s.input("/skill:pstack:poteto-help");
  await s.input("please use /skill:poteto-mode");
  assert.equal(await s.write(), undefined, "only a leading /skill:poteto-mode loads the skill");
  await s.input("/skill:poteto-mode");
  assert.equal((await s.write()).block, true);
  await s.read(bundled);
  await s.read(project);
  await s.compact(false);
  assert.equal(await s.write(), undefined, "a compaction that was rejected leaves the context, and the reads, alone");
});
