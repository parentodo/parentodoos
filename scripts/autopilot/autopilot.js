"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const { SIX_HOURS_MS, loadWorkAreas, scanIssues, filterIssues, claimMarker } = require("./lib/backlog");
const { pickNext } = require("./lib/next");

function defaultExec(argv) {
  const result = spawnSync(argv[0], argv.slice(1), { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) {
    const stderr = (result.stderr || "").trim();
    const cause = result.error ? result.error.code || result.error.message : `exit ${result.status}`;
    throw new Error(stderr ? `${cause}: ${stderr}` : cause);
  }
  return result.stdout;
}

function hasHoldLabel(exec, repo) {
  const argv = ["gh","issue","list","--repo",repo,"--state","open","--label","HOLD","--json","number","--limit","1"];
  return JSON.parse(exec(argv)).length > 0;
}

function openBlockerCount(exec, { repo, number }) {
  const argv = ["gh","api",`repos/${repo}/issues/${number}`,"--jq",".issue_dependencies_summary.blocked_by"];
  return Number(exec(argv).trim()) || 0;
}

function laneOf(spec) {
  return `${spec.type}/${spec.area}-${spec.slug}`;
}

function claimIssue(exec, { repo, item, lane, machine, retry = 0 }) {
  if (item.claim && !item.reclaim) return { claimed: false, reason: "already-claimed", actions: [] };
  const marker = claimMarker({ number: item.issue.number, lane, machine, retry });
  const body = item.reclaim ? `Reclaiming a stale claim (was lane=${item.claim.lane}).\n\n${marker}` : marker;
  exec(["gh","issue","comment",String(item.issue.number),"--repo",repo,"--body",body]);
  const edit = ["gh","issue","edit",String(item.issue.number),"--repo",repo,"--add-label","agent:running","--add-assignee","@me"];
  if (item.issue.labels.includes("ready-for-agent")) edit.push("--remove-label","ready-for-agent");
  exec(edit);
  return { claimed: true, actions: [{ kind: "comment" }, { kind: "edit" }] };
}

function triageNeedsInfo(exec, { repo, item }) {
  const number = item.issue.number;
  const marker = `<!-- autopilot:needs-info issue=${number} -->`;
  const triaged = (item.issue.comments || []).some((comment) => (comment.body || "").includes(marker));
  const edit = ["gh","issue","edit",String(number),"--repo",repo,"--add-label","needs-info"];
  if (item.issue.labels.includes("ready-for-agent")) edit.push("--remove-label","ready-for-agent");
  const labelsConverged = item.issue.labels.includes("needs-info") && !item.issue.labels.includes("ready-for-agent");
  if (triaged) {
    if (labelsConverged) return { actioned: false, reason: "already-triaged", actions: [] };
    exec(edit);
    return { actioned: true, reason: "labels-converged", actions: [{ kind: "edit" }] };
  }
  const body = `Autopilot cannot start: the issue spec is incomplete.\n\nMissing: ${item.missing.join(", ")}\n\n${marker}`;
  exec(["gh","issue","comment",String(number),"--repo",repo,"--body",body]);
  exec(edit);
  return { actioned: true, actions: [{ kind: "comment" }, { kind: "edit" }] };
}

function tick({ exec, repo, machine, workAreas, now = new Date(), order = "oldest", claimTtlMs = SIX_HOURS_MS, hold = false, capacity = true, dryRun = false, limit = 100 }) {
  const at = now instanceof Date ? now : new Date(now);
  const issues = scanIssues(exec, { repo, limit });
  const filtered = filterIssues(issues, {
    workAreas,
    now: at,
    claimTtlMs,
    openBlockers: (issue) => openBlockerCount(exec, { repo, number: issue.number }),
  });
  const result = {
    at: at.toISOString(),
    repo,
    machine,
    hold,
    capacity,
    scanned: issues.length,
    eligible: filtered.eligible.map((item) => item.issue.number),
    needsInfo: filtered.needsInfo.map((item) => ({ number: item.issue.number, missing: item.missing })),
    skipped: filtered.skipped.map((item) => ({ number: item.issue.number, reason: item.reason })),
    claimed: null,
    noClaimReason: null,
    actions: [],
  };
  if (hold) {
    result.noClaimReason = "hold";
    return result;
  }
  if (!capacity) {
    result.noClaimReason = "no-capacity";
    return result;
  }
  for (const item of filtered.needsInfo) {
    if (dryRun) {
      result.actions.push({ issue: item.issue.number, kind: "needs-info", actioned: false, reason: "dry-run" });
      continue;
    }
    const out = triageNeedsInfo(exec, { repo, item, now });
    result.actions.push({ issue: item.issue.number, kind: "needs-info", actioned: out.actioned, reason: out.reason });
  }
  const choice = pickNext(filtered.eligible, { order, capacity });
  if (!choice) {
    result.noClaimReason = "nothing-eligible";
    return result;
  }
  const lane = laneOf(choice.spec);
  if (dryRun) {
    result.claimed = { number: choice.issue.number, title: choice.issue.title, lane, dryRun: true };
    return result;
  }
  const out = claimIssue(exec, { repo, item: choice, lane, machine, retry: choice.claim ? choice.claim.retry : 0 });
  if (!out.claimed) {
    result.noClaimReason = out.reason;
    return result;
  }
  result.claimed = { number: choice.issue.number, title: choice.issue.title, lane };
  for (const action of out.actions) result.actions.push({ issue: choice.issue.number, ...action });
  return result;
}

function morningReport(result) {
  const needs = [...result.needsInfo].sort((a, b) => a.number - b.number);
  const skipped = [...result.skipped].sort((a, b) => a.number - b.number);
  const eligible = [...result.eligible].sort((a, b) => a - b);
  return [
    `Autopilot morning report ${result.at}`,
    `HOLD: ${result.hold ? "yes" : "no"}`,
    `Capacity: ${result.capacity ? "ok" : "none"}`,
    `Scanned: ${result.scanned}`,
    result.claimed
      ? `Claimed: #${result.claimed.number} ${result.claimed.title} lane=${result.claimed.lane}`
      : `Claimed: none (${result.noClaimReason || "none"})`,
    needs.length ? `Needs info: ${needs.map((item) => `#${item.number} (${item.missing.join(", ")})`).join("; ")}` : "Needs info: none",
    skipped.length ? `Skipped: ${skipped.map((item) => `#${item.number} ${item.reason}`).join("; ")}` : "Skipped: none",
    eligible.length ? `Eligible left: ${eligible.map((number) => `#${number}`).join(", ")}` : "Eligible left: none",
  ].join("\n");
}

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--json" || arg === "--dry-run" || arg === "--no-capacity" || arg === "--hold") {
      args[arg] = true;
    } else if (arg.startsWith("--")) {
      args[arg] = argv[i + 1];
      i += 1;
    } else {
      args._.push(arg);
    }
  }
  return args;
}

function truthy(value) {
  return value !== undefined && value !== "" && value !== "0" && value !== "false";
}

function main(argv, { exec = defaultExec, env = process.env, now = new Date() } = {}) {
  try {
    const args = parseArgs(argv);
    const command = args._[0] || "tick";
    if (command !== "tick") throw new Error(`unknown subcommand: ${command}`);
    const repo = args["--repo"] || env.AUTOPILOT_REPO || "parentodo/parentodoos";
    const machine = args["--machine"] || os.hostname();
    const order = args["--order"] || env.AUTOPILOT_ORDER || "oldest";
    const ttlHours = Number(args["--ttl-hours"] || env.AUTOPILOT_CLAIM_TTL || 6);
    const workAreasPath = args["--work-areas"] || path.resolve(__dirname, "..", "..", "scripts/dev/work-areas.txt");
    let hold = Boolean(args["--hold"]) || truthy(env.AUTOPILOT_HOLD);
    if (args["--hold-file"] && fs.existsSync(args["--hold-file"])) hold = true;
    if (fs.existsSync(path.join(os.homedir(), ".claude/orchestrate/parentodo-autopilot/HOLD"))) hold = true;
    if (!hold) hold = hasHoldLabel(exec, repo);
    const result = tick({
      exec,
      repo,
      machine,
      workAreas: loadWorkAreas(workAreasPath),
      now,
      order,
      claimTtlMs: ttlHours * 60 * 60 * 1000,
      hold,
      capacity: !args["--no-capacity"],
      dryRun: Boolean(args["--dry-run"]),
      limit: args["--limit"] ? Number(args["--limit"]) : 100,
    });
    process.stdout.write((args["--json"] ? JSON.stringify(result, null, 2) : morningReport(result)) + "\n");
    return 0;
  } catch (error) {
    process.stderr.write(`autopilot: ${error.message}\n`);
    return 1;
  }
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));

module.exports = { defaultExec, hasHoldLabel, openBlockerCount, laneOf, claimIssue, triageNeedsInfo, tick, morningReport, main };
