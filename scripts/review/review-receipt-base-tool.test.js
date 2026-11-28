const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { git, gitEnv, SETUP_COMMIT } = require("./review-receipt.fixture.js");

const PARENT_TOOL = "TOOL OF PARENT";
const RUNNING_TOOL = "RUNNING COPY";
const stub = (marker) => `#!/usr/bin/env bash\necho "${marker} $*"\n`;

function put(dir, file, content) {
  fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
  fs.writeFileSync(path.join(dir, file), content);
}

function step(repo, files, message) {
  for (const [file, content] of Object.entries(files)) put(repo, file, content);
  git(repo, "add", "-A");
  git(repo, ...SETUP_COMMIT, "-m", message);
  return git(repo, "rev-parse", "HEAD");
}

function history(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-base-tool-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const running = path.join(root, "running");
  put(running, "base-tool.sh", fs.readFileSync(path.join(__dirname, "base-tool.sh")));
  put(running, "review-receipt.sh", stub(RUNNING_TOOL));
  fs.mkdirSync(repo);
  git(repo, "init", "-q", "-b", "dev/build");
  const beforeBaseTool = step(repo, { "scripts/review/review-receipt.sh": stub(PARENT_TOOL), "scripts/verify/x.sh": "\n" }, "tool before base-tool.sh");
  const withBaseTool = step(repo, { "scripts/review/base-tool.sh": fs.readFileSync(path.join(__dirname, "base-tool.sh")) }, "add base-tool.sh");
  git(repo, "checkout", "-q", "-b", "lane");
  const lane = step(repo, { "lane.txt": "lane\n" }, "lane work");
  git(repo, "checkout", "-q", "dev/build");
  const integ = step(repo, { "integ.txt": "integ\n" }, "dev/build moves on");
  const judge = (parent) => {
    const result = spawnSync("bash", [path.join(running, "base-tool.sh"), parent, "verify"], { cwd: repo, encoding: "utf8", env: gitEnv() });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  return { beforeBaseTool, withBaseTool, lane, integ, judge };
}

test("a first parent on the dev/build line that holds base-tool.sh judges with its own tool", (t) => {
  const { withBaseTool, integ, judge } = history(t);
  assert.equal(judge(integ), `${PARENT_TOOL} verify`);
  assert.equal(judge(withBaseTool), `${PARENT_TOOL} verify`);
});

test("a lane that merges dev/build into itself is judged by the running copy, not by the lane's committed tool", (t) => {
  const { lane, judge } = history(t);
  assert.equal(judge(lane), `${RUNNING_TOOL} verify`);
});

test("a first parent from before base-tool.sh is judged by the running copy", (t) => {
  const { beforeBaseTool, judge } = history(t);
  assert.equal(judge(beforeBaseTool), `${RUNNING_TOOL} verify`);
});
