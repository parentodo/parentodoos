const fs = require("fs");
const path = require("path");
const {
  FIRESTORE_URL,
  PROJECT_ID,
  s,
  i,
  b,
  ts,
  arr,
  map,
  n,
  minutesFromNow,
  signUp,
  seedAdmin,
  commit,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
} = require("./rules-test-harness");

const RULES_PATH = path.join(__dirname, "../../parentodo-ios/firestore.rules");

// The emulator caps each write's rule evaluation at 1000 expressions, and the last parent's departure batch is the
// largest Member batch. Each name is the predicate that one write of that batch evaluates exactly once (family, Member,
// User), so a pad placed at the start of its return measures the margin left on that write's real path.
const DEPARTURE_PREDICATES = [
  "validSelfParentDepartureFamilyUpdate",
  "validSelfParentDepartureMemberUpdate",
  "validUserDepartureUpdate",
];
const HEADROOM_CLAUSES = 100;

// The rules compiler refuses one chain of about 70 `1 == 1` clauses, so the pad is built from groups of 25.
function padExpression(clauses) {
  const groups = [];
  for (let left = clauses; left > 0; left -= 25) {
    groups.push(`(${Array(Math.min(25, left)).fill("1 == 1").join(" && ")})`);
  }
  return groups.join(" && ");
}

function padRules(rules, predicates, expression) {
  return predicates.reduce((padded, name) => {
    const pattern = new RegExp(`(function ${name}\\([^)]*\\) \\{(?:\\s*let [^;]*;)*\\s*return )`, "g");
    const matches = padded.match(pattern) || [];
    if (matches.length !== 1) throw new Error(`headroom anchor ${name} matched ${matches.length} times`);
    return padded.replace(pattern, (head) => `${head}${expression} && `);
  }, rules);
}

async function loadRules(content) {
  const res = await fetch(`${FIRESTORE_URL}/emulator/v1/projects/${PROJECT_ID}:securityRules`, {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ rules: { files: [{ name: "firestore.rules", content }] } }),
  });
  if (!res.ok) throw new Error(`loading rules failed: ${res.status} ${await res.text()}`);
}

async function lastParentDeparture(tag, memberFields = {}, memberMask = []) {
  const leaver = await signUp(tag);
  const familyId = `${tag}-${Date.now()}`;
  const root = `family/${familyId}`;
  const me = leaver.localId;
  await seedAdmin(`users/${me}`, userDoc(familyId, "parent-0", { uid: s(me) }));
  await seedAdmin(`${root}/members/parent-0`, memberDoc(me, "parent", {
    is_born: b(true),
    birth_date: ts("2024-01-01T00:00:00Z"),
    birth_civil_date: s("2024-01-01"),
    anchors: arr([map({ member_id: s("parent-0"), kind: s("birthDate"), date: ts("2024-01-01T00:00:00Z") })]),
    deleted_at: n(),
    scheduled_hard_delete_at: n(),
    archived_by: n(),
    deletion_reason: n(),
    revision: i(2),
    restoring_archived_at: ts(),
  }));
  await seedAdmin(root, familyDoc(me, [], [me], [me]));
  return commit([
    {
      path: root,
      fields: {
        user_ids: arr([]),
        active_parent_user_ids: arr([]),
        archived_parent_user_ids: arr([s(me)]),
        deleted_at: ts(),
        scheduled_hard_delete_at: ts(minutesFromNow(30 * 24 * 60)),
        deletion_requested_by: s(me),
        updated_at: ts(),
      },
      updateMask: [
        "user_ids", "active_parent_user_ids", "archived_parent_user_ids",
        "deleted_at", "scheduled_hard_delete_at", "deletion_requested_by", "updated_at",
      ],
    },
    {
      path: `${root}/members/parent-0`,
      fields: {
        archived_at: ts(), archived_by: s(me), deletion_reason: s("selfLeft"),
        deleted_at: n(), scheduled_hard_delete_at: n(), updated_at: ts(), ...memberFields,
      },
      updateMask: [
        "archived_at", "archived_by", "deletion_reason", "deleted_at", "scheduled_hard_delete_at", "updated_at",
        ...memberMask,
      ],
    },
    { path: `users/${me}`, fields: { family_id: n(), member_id: n(), updated_at: ts() }, updateMask: ["family_id", "member_id", "updated_at"] },
  ], leaver.idToken);
}

async function run() {
  const rules = fs.readFileSync(RULES_PATH, "utf8");
  try {
    for (const name of DEPARTURE_PREDICATES) {
      await loadRules(padRules(rules, [name], "false"));
      await expectDenied(`#135 ${name} gates the last parent's departure`, lastParentDeparture(`headroom-gate-${name}`));
    }
    await loadRules(padRules(rules, DEPARTURE_PREDICATES, padExpression(HEADROOM_CLAUSES)));
    await expectAllowed(
      `#135 the last parent's departure stays allowed with ${HEADROOM_CLAUSES} more clauses on each write's path`,
      lastParentDeparture("headroom-depart"),
    );
    await expectDenied(
      "#135 the padded rules still refuse a departure that changes the Member revision",
      lastParentDeparture("headroom-bad-depart", { revision: i(3) }, ["revision"]),
    );
  } finally {
    await loadRules(rules);
  }
}

module.exports = { run, padRules, padExpression, DEPARTURE_PREDICATES, HEADROOM_CLAUSES };
