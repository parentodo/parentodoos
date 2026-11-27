"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const backfill = require("./backfill-family-tombstones");
const { run } = backfill;
const check = require("./check-family-id-reuse");
const fs = require("node:fs");
const { parseArgs, LAST_APPLY_RULE, ROLLOUT_WAIT_SECONDS, ROLLOUT_POINT_HOW, LOG_SEARCH_RULE } = require("./family-id-tombstone-queries");
const { fakeDb } = require("./family-id-tombstone-fake-db");

const ROLLOUT_POINT_WORDS = `the old Functions revisions of deleteAccount, the account deletion sweep and the daily deleted-family purge serve no instances, and at least ${ROLLOUT_WAIT_SECONDS} s have passed since the Functions deploy finished`;
const REPO = path.join(__dirname, "../..");
const exportedTimeout = (file, name) => {
  const endpoint = require(path.join(REPO, "functions/src", file))[name]?.__endpoint;
  assert.ok(endpoint, `functions/src/${file} exports ${name} as a Cloud Function`);
  const { timeoutSeconds } = endpoint;
  if (typeof timeoutSeconds === "number") return timeoutSeconds;
  assert.ok(timeoutSeconds === undefined || timeoutSeconds?.constructor?.name === "ResetValue", `${name} sets timeoutSeconds to a value this test cannot read: ${String(timeoutSeconds)}`);
  return null;
};

const PURGED_AT = new Date("2026-11-01T00:00:00Z");
function seed() {
  return {
    accountDeletions: {
      pending: { database_done: false, families: {
        gone: { case: "lastParent", purged: true, member_ids: ["m"] },
        unflagged: { case: "lastParent", purged: false, member_ids: ["m"] },
        kept: { case: "shared", purged: false, member_ids: ["m"] },
      } },
      tombstoned: { database_done: false, families: { already: { case: "lastParent", purged: true } } },
      done: { database_done: true, families: {} },
      doneStale: { database_done: true, families: { finished: { case: "lastParent", purged: true } } },
    },
    purgedFamilies: { already: { purged_at: PURGED_AT } },
  };
}
const NOW = new Date("2026-11-27T00:00:00Z");
const options = (apply) => ({ project: "fake", databases: ["parentodo-dev"], apply });

test("the dry run writes nothing and lists every lastParent family of an unfinished deletion without a tombstone", async () => {
  const { db, writes } = fakeDb(seed());
  const report = await run(options(false), () => db, NOW);
  assert.deepEqual(writes, []);
  assert.deepEqual(report["parentodo-dev"], { pending: 3, wouldWrite: ["finished", "gone", "unflagged"], needsOwnerDecision: [] }, "purged == false is not trusted");
});

test("--apply writes exactly the missing tombstones, with purged_at and no recheck_after, and a rerun writes nothing", async () => {
  const { db, writes, store } = fakeDb(seed());
  const first = await run(options(true), () => db, NOW);
  assert.deepEqual(first["parentodo-dev"], { pending: 3, written: ["finished", "gone", "unflagged"], needsOwnerDecision: [] });
  assert.deepEqual(writes.map(({ path, data, options: opts }) => [path, data, opts]), [
    ["purgedFamilies/finished", { purged_at: NOW }, { merge: true }],
    ["purgedFamilies/gone", { purged_at: NOW }, { merge: true }],
    ["purgedFamilies/unflagged", { purged_at: NOW }, { merge: true }],
  ]);
  assert.deepEqual(store.purgedFamilies.get("already"), { purged_at: PURGED_AT }, "an existing tombstone is not rewritten");

  const again = await run(options(true), () => db, new Date(NOW.getTime() + 60000));
  assert.deepEqual(again["parentodo-dev"], { pending: 3, written: [], needsOwnerDecision: [] });
  assert.equal(writes.length, 3, "the rerun changed nothing");
});

test("each database is backfilled through its own injected db", async () => {
  const dbs = { "parentodo-dev": fakeDb(seed()), "parentodo-prod": fakeDb({}) };
  const report = await run({ project: "fake", databases: ["parentodo-dev", "parentodo-prod"], apply: true }, (name) => dbs[name].db, NOW);
  assert.deepEqual(report["parentodo-prod"], { pending: 0, written: [], needsOwnerDecision: [] });
  assert.equal(dbs["parentodo-prod"].writes.length, 0);
});

test("--project is required, there is no default project, and the dry run is the default", () => {
  assert.throws(() => parseArgs([]), /--project is required/);
  assert.throws(() => parseArgs(["--apply"]), /--project is required/);
  assert.throws(() => parseArgs(["--project", "--apply"]), /--project needs a project ID, got "--apply"/, "a flag is not a project ID");
  assert.deepEqual(parseArgs(["--project", "p"]), { project: "p", databases: ["parentodo-dev", "parentodo-prod"], apply: false, help: false });
  assert.equal(parseArgs(["--project", "p", "--apply"]).apply, true);
});

const rebornBeforeDeploy = () => ({
  accountDeletions: {
    u: { database_done: false, families: { f1: { case: "lastParent", purged: true }, f2: { case: "lastParent", purged: true } } },
    w: { database_done: false, families: { f3: { case: "lastParent", purged: false } } },
  },
  family: { f1: { created_by: "former", created_at: new Date("2026-11-20T00:00:00Z") }, f3: { created_by: "w" } },
});
const liveNow = [{ familyId: "f1", uid: "u", purged: true }, { familyId: "f3", uid: "w", purged: false }];

test("F1: a family that exists now at a pending ID gets no tombstone and is listed for the owner, by the check and the backfill", async () => {
  const { db, writes, store } = fakeDb(rebornBeforeDeploy());
  const applied = await run(options(true), () => db, NOW);
  assert.deepEqual(applied["parentodo-dev"].written, ["f2"], "only the gone family is tombstoned");
  assert.deepEqual(writes.map(({ path }) => path), ["purgedFamilies/f2"]);
  assert.equal(store.purgedFamilies.has("f1"), false, "the live family's ID is not tombstoned");
  assert.deepEqual(applied["parentodo-dev"].needsOwnerDecision, liveNow);

  const fresh = fakeDb(rebornBeforeDeploy()).db;
  assert.deepEqual((await run(options(false), () => fresh, NOW))["parentodo-dev"], { pending: 3, wouldWrite: ["f2"], needsOwnerDecision: liveNow });
  const checked = await check.run({ databases: ["parentodo-dev"] }, () => fresh);
  assert.deepEqual(checked["parentodo-dev"].pendingLiveNow, liveNow, "the check flags every pending ID whose family exists now");
});

for (const apply of [false, true]) {
  test(`F1: the backfill exits 2 and names the IDs when a pending family exists now (${apply ? "--apply" : "dry run"})`, async () => {
    const { db } = fakeDb(rebornBeforeDeploy());
    const out = [];
    const errors = [];
    const { log, error } = console;
    console.log = (line) => out.push(line);
    console.error = (line) => errors.push(line);
    let code;
    try {
      code = await backfill.main(["--project", "fake", "--database", "parentodo-dev", ...(apply ? ["--apply"] : [])], () => db);
    } finally {
      Object.assign(console, { log, error });
    }
    assert.equal(code, 2);
    assert.match(out.join("\n"), /"needsOwnerDecision"/, "the report is printed before the exit");
    const stderr = errors.join("\n");
    assert.match(stderr, /parentodo-dev: f1 \(uid u, purged true\): if it does not name the deleting uid, its account deletion's final pass deletes it/);
    assert.match(stderr, /parentodo-dev: f3 \(uid w, purged false\): step 5 of its account deletion purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past/);
    assert.doesNotMatch(stderr, /purged false\)[^\n]*final pass deletes/, "a purged false row never claims the final pass deletes it");
    assert.match(errors.join("\n"), /stop and ask the owner/);
  });
}

test("F1: the backfill exits 0 when no pending family exists now", async () => {
  const { db } = fakeDb(seed());
  const { log } = console;
  console.log = () => {};
  try {
    assert.equal(await backfill.main(["--project", "fake", "--database", "parentodo-dev"], () => db), 0);
  } finally {
    console.log = log;
  }
});

const CLI = path.join(__dirname, "backfill-family-tombstones.js");
const PRELOAD = path.join(__dirname, "family-id-tombstone-cli-fake.js");
function spawnCli(args, seeds) {
  return spawnSync(process.execPath, ["--require", PRELOAD, CLI, ...args], {
    encoding: "utf8",
    env: { ...process.env, FAMILY_ID_TOMBSTONE_SEEDS: JSON.stringify(seeds) },
  });
}
const livePending = () => ({
  accountDeletions: { b: { database_done: false, families: { f: { case: "lastParent", purged: true } } } },
  family: { f: { created_by: "x" } },
});
const cleanPending = () => ({ accountDeletions: { a: { database_done: false, families: { g: { case: "lastParent", purged: true } } } } });

test("the real CLI process exits 2 on a live pending family in a dry run, and 0 when there is none", () => {
  const live = spawnCli(["--project", "fake", "--database", "parentodo-dev"], { "parentodo-dev": livePending() });
  assert.equal(live.status, 2, live.stderr);
  assert.match(live.stderr, /parentodo-dev: f \(uid b, purged true\)/);
  assert.match(live.stdout, /"applied": false/);
  const clean = spawnCli(["--project", "fake", "--database", "parentodo-dev"], { "parentodo-dev": cleanPending() });
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.stdout, /"wouldWrite": \[\n\s+"g"/);
});

test("a live family only in the second default database (prod) still exits 2 and names prod", async () => {
  const dbs = { "parentodo-dev": fakeDb(cleanPending()), "parentodo-prod": fakeDb(livePending()) };
  const errors = [];
  const { log, error } = console;
  console.log = () => {};
  console.error = (line) => errors.push(line);
  let code;
  try {
    code = await backfill.main(["--project", "fake"], (name) => dbs[name].db);
  } finally {
    Object.assign(console, { log, error });
  }
  assert.equal(code, 2);
  assert.match(errors.join("\n"), /parentodo-prod: f \(uid b, purged true\)/);
  assert.doesNotMatch(errors.join("\n"), /parentodo-dev:/);
});

test("P2: a family an old-instance purge deletes after the backfill read it gets its tombstone on a rerun", async () => {
  const { db, store } = fakeDb({
    accountDeletions: { u: { database_done: false, families: { F: { case: "lastParent", purged: false } } } },
    family: { F: { created_by: "u", deleted_at: new Date("2026-11-26T23:00:00Z") } },
  });
  const first = await run(options(true), () => db, NOW);
  assert.deepEqual(first["parentodo-dev"], { pending: 1, written: [], needsOwnerDecision: [{ familyId: "F", uid: "u", purged: false }] });
  store.family.delete("F");
  assert.equal(store.purgedFamilies?.has("F") ?? false, false, "the old purge finished with no tombstone");
  const rerun = await run(options(true), () => db, NOW);
  assert.deepEqual(rerun["parentodo-dev"], { pending: 1, written: ["F"], needsOwnerDecision: [] });
  assert.equal(store.purgedFamilies.has("F"), true);
});

test("the usage texts give each purged flag its own outcome and say when to rerun", () => {
  for (const usage of [backfill.USAGE, check.USAGE]) {
    assert.match(usage, /purged true: if it does not name the deleting uid, its account deletion's final pass deletes it with everything under it; if it does, [^\n]*stop and ask the owner\./);
    assert.match(usage, /purged false: step 5 of its account deletion purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past; otherwise step 5 fails with family_purge_not_eligible and retries, and the final pass does not run while it fails\./);
    assert.doesNotMatch(usage, /created again; the final pass|if it was created again/, "no outcome is predicted from who created the family");
    assert.match(usage, /after the Rules deploy/i);
    assert.ok(usage.includes(LAST_APPLY_RULE), "both usage texts carry the rule for the last --apply run");
    assert.doesNotMatch(usage, /must start at least \d+ s after the Functions deploy/, "no text says the wait alone is enough");
    assert.match(usage, /purgedNoTombstone/);
    assert.ok(usage.includes(ROLLOUT_POINT_HOW), "both usage texts point at how the owner sees the old-revision point");
    assert.ok(usage.includes(LOG_SEARCH_RULE), "both usage texts carry the step 5 log search");
  }
  assert.equal(ROLLOUT_POINT_HOW, 'How the owner sees that the old revisions serve no instances: step 1 of "Family ID tombstone 배포 순서" in docs/policies/operations/firebase-deploy.md.');
  assert.equal(LOG_SEARCH_RULE, "After the Rules deploy, also search the logs from the start of the Functions deploy for final_pass_family_present and deleted_user_dangling_family, as step 5 of that section says. Any hit means stop and ask the owner.");
  assert.match(LAST_APPLY_RULE, new RegExp(`^The last backfill --apply run that exits 0 must start only after ${ROLLOUT_POINT_WORDS}\\. The ${ROLLOUT_WAIT_SECONDS} s timeoutSeconds of deleteAccount and the sweep is not enough on its own: Cloud Run does not stop an instance when a request times out`));
  assert.match(LAST_APPLY_RULE, /rerun check-family-id-reuse\.js; it must exit 0 before the Rules deploy\./);
  assert.match(check.USAGE, new RegExp(`Skip the backfill only if a check run that started after ${ROLLOUT_POINT_WORDS} shows no purgedNoTombstone row\\.`));
  assert.match(backfill.USAGE, /Rerun with --apply until it exits 0\./);
  assert.match(check.USAGE, /Exit 2 when any pendingLiveNow, purgedNoTombstone, reborn or danglingUserLinks row exists, and 0 only when all four are\n  empty\./);
});

test("parseArgs refuses an option-looking --database and a blank --project", () => {
  assert.throws(() => parseArgs(["--project", "p", "--database", "--apply"]), /--database needs a name, got "--apply"/);
  assert.throws(() => parseArgs(["--project", "p", "--database", "--project"]), /--database needs a name, got "--project"/);
  assert.throws(() => parseArgs(["--project", "p", "--database"]), /--database needs a name, got null/);
  assert.throws(() => parseArgs(["--project", "p", "--database", " "]), /--database needs a name/);
  assert.throws(() => parseArgs(["--project", " "]), /--project needs a project ID, got " "/);
  assert.throws(() => parseArgs(["--project", "\t"]), /--project needs a project ID/);
  assert.throws(() => parseArgs(["--project", "-h"]), /--project needs a project ID, got "-h"/);
  assert.deepEqual(parseArgs(["--help"]), { project: null, databases: ["parentodo-dev", "parentodo-prod"], apply: false, help: true });
  assert.deepEqual(parseArgs(["--project", "p", "--database", "parentodo-prod"]).databases, ["parentodo-prod"]);
});

test("A3: the purged false text follows the family's state, so a family created again whose last parent left is purged by step 5", async () => {
  const { familyHardDeleteEligibility } = require("../../functions/src/lifecycle-retention");
  const left = new Date("2026-11-26T11:00:00Z");
  const createdAgainThenLeft = {
    id: "F", created_by: "x", user_ids: [], active_parent_user_ids: [], archived_parent_user_ids: ["x"],
    created_at: new Date("2020-01-01T00:00:00Z"), deleted_at: left, scheduled_hard_delete_at: left, deletion_requested_by: "x",
  };
  assert.equal(familyHardDeleteEligibility(createdAgainThenLeft, NOW).eligible, true, "step 5's purgeFamily purges it");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, active_parent_user_ids: ["x"] }, NOW).reason, "active_parents_remaining");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, scheduled_hard_delete_at: new Date("2026-12-27T00:00:00Z") }, NOW).reason, "not_due");
  assert.equal(familyHardDeleteEligibility({ ...createdAgainThenLeft, deleted_at: null }, NOW).reason, "missing_deleted_at");
  const { LIVE_NOW_OUTCOME } = require("./family-id-tombstone-queries");
  assert.match(LIVE_NOW_OUTCOME.false, /purges it, whoever created it, if at that point it has no active parent, a deleted_at and a scheduled_hard_delete_at in the past/);
  assert.doesNotMatch(LIVE_NOW_OUTCOME.false, /created again/);

  const { db } = fakeDb({ accountDeletions: { x: { database_done: false, families: { F: { case: "lastParent", purged: false } } } }, family: { F: createdAgainThenLeft } });
  const errors = [];
  const { log, error } = console;
  console.log = () => {};
  console.error = (line) => errors.push(line);
  try {
    assert.equal(await backfill.main(["--project", "fake", "--database", "parentodo-dev"], () => db), 2);
  } finally {
    Object.assign(console, { log, error });
  }
  assert.match(errors.join("\n"), /F \(uid x, purged false\): step 5 of its account deletion purges it, whoever created it/);
});

test("the rollout wait is the timeoutSeconds of deleteAccount and the account deletion sweep, and the daily purge sets none above it", () => {
  assert.equal(exportedTimeout("index-account.js", "deleteAccount"), ROLLOUT_WAIT_SECONDS);
  assert.equal(exportedTimeout("index-notifications.js", "sweepAccountDeletions"), ROLLOUT_WAIT_SECONDS);
  const index = fs.readFileSync(path.join(REPO, "functions/index.js"), "utf8");
  for (const [name, line] of [["deleteAccount", "exports.deleteAccount = account.deleteAccount;"], ["sweepAccountDeletions", "exports.sweepAccountDeletions = notifications.sweepAccountDeletions;"], ["purgeExpiredDeletedFamilies", "exports.purgeExpiredDeletedFamilies = notifications.purgeExpiredDeletedFamilies;"]]) {
    assert.ok(index.split("\n").includes(line), `functions/index.js deploys the export this test reads: ${line}`);
    assert.equal(index.match(new RegExp(`\\bexports\\s*(?:\\.\\s*${name}\\b|\\[\\s*["'\`]${name}["'\`]\\s*\\])`, "g")).length, 1, `functions/index.js assigns ${name} once`);
  }
  assert.doesNotMatch(index, /module\.exports|Object\.assign\(\s*exports/, "functions/index.js binds its exports one assignment at a time");
  const sources = [path.join(REPO, "functions/index.js"), ...fs.readdirSync(path.join(REPO, "functions/src"), { recursive: true }).filter((f) => f.endsWith(".js")).map((f) => path.join(REPO, "functions/src", f))];
  for (const source of sources) {
    assert.doesNotMatch(fs.readFileSync(source, "utf8"), /setGlobalOptions/, `${path.relative(REPO, source)} sets no global options over these timeouts`);
  }
  const daily = exportedTimeout("index-notifications.js", "purgeExpiredDeletedFamilies");
  assert.ok(daily === null || daily <= ROLLOUT_WAIT_SECONDS, `the daily purge timeoutSeconds ${daily} fits in the wait`);
});

test("the deploy doc names the old-revision point, waits for it before the last --apply, and makes step 5 exit 0 and search the log", () => {
  const doc = fs.readFileSync(path.join(REPO, "docs/policies/operations/firebase-deploy.md"), "utf8");
  const section = doc.split("## Family ID tombstone 배포 순서")[1].split("\n## ")[0];
  const step = (n) => section.split("\n").find((line) => line.startsWith(`${n}. `)) || "";
  const N = ROLLOUT_WAIT_SECONDS;
  assert.ok(step(1).includes(`**이전 리비전 종료 시점**은 \`deleteAccount\`, 계정 삭제 sweep(\`sweepAccountDeletions\`), 매일 퍼지(\`purgeExpiredDeletedFamilies\`)의 이전 리비전이 띄운 인스턴스가 하나도 없고, Functions 배포가 끝나고 ${N}초 이상 지난 때다.`), "step 1 defines the point");
  assert.ok(step(1).includes(`${N}초는 \`deleteAccount\`와 sweep의 \`timeoutSeconds\`지만 그것만으로는 부족하다. Cloud Run은 요청 시간이 초과돼도 인스턴스를 멈추지 않는다.`), "step 1 says the wait alone is not enough");
  assert.match(step(1), /Container instance count/, "step 1 names how the owner sees the instances");
  assert.ok(step(1).includes("Functions 배포를 시작한 시각과 끝난 시각을 적어 둔다."), "step 1 notes the deploy start time");
  assert.ok(step(1).includes("`service_name`을 세 함수의 Cloud Run 서비스로 거른 뒤 `revision_name`으로 묶는다."), "step 1 filters the three services and groups by revision_name");
  assert.ok(step(1).includes("`state`(active, idle)를 합친 값이 0이고, 0이 된 뒤 3분 이상 0으로 남아야 한다."), "step 1 sums active and idle and holds 3 minutes");  assert.ok(step(3).startsWith("3. **backfill**: **이전 리비전 종료 시점** 뒤에 시작한 점검에서 모든 DB의 `purgedNoTombstone`이 비어 있으면 건너뛴다."), "the skip needs a check after the point");
  assert.ok(step(3).includes("exit 0으로 끝난 마지막 `--apply` 실행은 **이전 리비전 종료 시점** 뒤에 시작해야 한다."), "the last --apply starts after the point");
  assert.ok(step(3).includes("그 뒤 2단계의 사전 점검을 다시 실행한다. exit 0이어야 Rules를 배포한다."), "the check reruns after the point, before the Rules");
  assert.ok(step(5).includes("exit 0이어야 한다."), "step 5 needs exit 0");
  assert.ok(step(5).includes("이어서 소유자가 Functions 배포를 시작한 시각 이후의 로그에서 `final_pass_family_present`와 `deleted_user_dangling_family`를 찾는다."), "step 5 searches the log from the deploy start for both names");
  assert.ok(step(5).includes(`'("final_pass_family_present" OR "deleted_user_dangling_family") AND timestamp>="<Functions 배포를 시작한 시각, RFC 3339>"'`), "the gcloud filter names both and starts at the deploy start");
  assert.ok(step(5).includes("`deleted_user_dangling_family`는 계정 삭제가 없는 Family를 `family_id`로 가리키는 사용자 문서를 지울 때 남는다. 그 삭제가 `danglingUserLinks` 항목을 없애므로 그때는 이 로그가 신호다."), "step 5 says what the account deletion log means");
  assert.doesNotMatch(step(5), /끝난 시각 이후|배포가 끝난 시각, RFC/, "the log window does not start at a deploy end");
  assert.ok(step(5).includes("`danglingUserLinks`"), "step 5 reads the dangling user links row");
  assert.ok(step(5).includes("**이전 리비전 종료 시점** 전에 이전 리비전의 final pass가 퍼지한 ID에 다시 만들어진 Family를 지우면 로그가 남지 않는다. 그때는 점검의 `danglingUserLinks`가 신호다."), "step 5 says an old final pass leaves no log line");
  assert.ok(step(5).includes("한 건이라도 있으면 배포를 멈추고 소유자에게 묻는다."), "a log hit means stop and ask");
  assert.ok(step(2).includes("`danglingUserLinks` 항목이 있으면 묻기 전에 점검을 한 번 더 실행한다."), "a dangling row is rerun once before asking");
  assert.ok(step(2).includes("다시 실행해도 남아 있으면 아래 **남은 `danglingUserLinks` 항목**대로 멈추고 묻는다."), "a row that stays means stop and ask");
  const stale = section.split("**남은 `danglingUserLinks` 항목.**")[1]?.split("\n**")[0] || "";
  assert.ok(stale.includes("그 링크를 지울지, 어떻게 지울지는 소유자가 정한다. 에이전트와 점검 스크립트는 사용자 문서를 고치지 않는다."), "the owner decides a stale row");
  for (const fact of ["`users/{uid}`의 `family_id`, `member_id`", "`purgedFamilies/{familyId}`의 `purged_at`", "`family/{familyId}` 아래에 남은 하위 문서", "`accountDeletionRequests/{uid}`"]) {
    assert.ok(stale.includes(fact), `the stale row facts name ${fact}`);
  }
  assert.match(section, /\*\*선택: 기준선 점검\.\*\* 배포 일정과 상관없이 지금 2단계의 점검을 한 번 실행해 결과를 적어 둘 수 있다\. 읽기 전용이다\./, "an optional baseline run of the read-only check");
  const seconds = [...section.matchAll(/(\d+)\s*(?:초|s\b)/g)].map((m) => Number(m[1]));
  assert.ok(seconds.length > 0 && seconds.every((s) => s === N), `every wait in the section is ${N}: ${seconds}`);
});
