// Account deletion Rules (design section 6): the fence on users and family create, the fence and request
// read and write limits, and the rename denial for an account-deleted Member (S8).
const {
  s,
  ts,
  b,
  signUp,
  seedAdmin,
  readAdmin,
  firestore,
  commit,
  expectAllowed,
  expectDenied,
  familyDoc,
  memberDoc,
  userDoc,
  bootstrapParentDoc,
  bootstrapChildDoc,
  markPassed,
} = require("./rules-test-harness");

const fenceDoc = () => ({ created_at: ts(), database_done: b(false) });

async function expectPermissionDenied(label, promise) {
  const res = await promise;
  if (res.status !== 403) throw new Error(`${label}: expected 403, got ${res.status} ${await res.text()}`);
  const body = await res.json();
  if (body?.error?.status !== "PERMISSION_DENIED") throw new Error(`${label}: expected PERMISSION_DENIED, got ${JSON.stringify(body)}`);
  markPassed();
  console.log(`✓ ${label}`);
}

async function run() {
  const owner = await signUp("deleting-owner");
  const other = await signUp("deleting-other");
  await seedAdmin(`accountDeletions/${owner.localId}`, fenceDoc());
  await seedAdmin(`accountDeletionRequests/${owner.localId}`, { source: s("app"), requested_at: ts() });

  await expectAllowed("the owner can get its own fence", firestore("GET", `accountDeletions/${owner.localId}`, owner.idToken));
  await expectDenied("another uid cannot read the fence", firestore("GET", `accountDeletions/${owner.localId}`, other.idToken));
  await expectDenied("the owner cannot list fences", firestore("GET", "accountDeletions", owner.idToken));
  await expectDenied("the owner cannot delete its fence", firestore("DELETE", `accountDeletions/${owner.localId}`, owner.idToken));
  await expectDenied("another uid cannot write a fence for someone else", firestore("PATCH", `accountDeletions/${owner.localId}`, other.idToken, fenceDoc()));
  await expectDenied("another uid cannot create a fence for itself either", firestore("PATCH", `accountDeletions/${other.localId}`, other.idToken, fenceDoc()));
  await expectDenied("the owner cannot read its request record", firestore("GET", `accountDeletionRequests/${owner.localId}`, owner.idToken));
  await expectDenied("another uid cannot read the request record", firestore("GET", `accountDeletionRequests/${owner.localId}`, other.idToken));
  await expectDenied("another uid cannot trigger a deletion by writing a request record",
    firestore("PATCH", `accountDeletionRequests/${owner.localId}`, other.idToken, { source: s("app") }));
  if (!await readAdmin(`accountDeletionRequests/${owner.localId}`)) throw new Error("the request record was changed");

  // A re-sign-in mid-deletion: the app's SignInService.finalize writes users/{uid}, which the fence refuses.
  const reSignIn = await signUp("deleting-resignin");
  await seedAdmin(`accountDeletions/${reSignIn.localId}`, fenceDoc());
  await expectPermissionDenied("re-sign-in mid-deletion: users create hits the fence",
    firestore("PATCH", `users/${reSignIn.localId}`, reSignIn.idToken, userDoc(null, null, { uid: s(reSignIn.localId) })));
  await seedAdmin(`users/${reSignIn.localId}`, userDoc(null, null, { uid: s(reSignIn.localId) }));
  await expectPermissionDenied("re-sign-in mid-deletion: users update hits the fence",
    firestore("PATCH", `users/${reSignIn.localId}?updateMask.fieldPaths=lastLoginDate&updateMask.fieldPaths=updated_at`, reSignIn.idToken, { lastLoginDate: ts(), updated_at: ts() }));
  await expectAllowed("re-sign-in mid-deletion: the app can still read its fence",
    firestore("GET", `accountDeletions/${reSignIn.localId}`, reSignIn.idToken));

  const fenced = await signUp("deleting-bootstrap");
  const familyId = `fenced-bootstrap-${fenced.localId}`;
  const initialUser = userDoc(null, null, { uid: s(fenced.localId) });
  await seedAdmin(`users/${fenced.localId}`, initialUser);
  const bootstrap = [
    { path: `family/${familyId}`, fields: familyDoc(fenced.localId) },
    { path: `family/${familyId}/members/${fenced.localId}`, fields: bootstrapParentDoc(fenced.localId) },
    { path: `family/${familyId}/members/child-0`, fields: bootstrapChildDoc() },
    { path: `users/${fenced.localId}`, fields: { ...initialUser, family_id: s(familyId), member_id: s(fenced.localId), updated_at: ts() } },
  ];
  await seedAdmin(`accountDeletions/${fenced.localId}`, fenceDoc());
  await expectDenied("a fenced uid cannot bootstrap a family", commit(bootstrap, fenced.idToken));
  if (await readAdmin(`family/${familyId}`)) throw new Error("the fenced bootstrap left a family document");

  const parent = await signUp("surviving-parent");
  const root = `family/rules-deleted-member-${parent.localId}`;
  await seedAdmin(root, familyDoc(parent.localId));
  await seedAdmin(`users/${parent.localId}`, userDoc(root.slice("family/".length), "parent-1", { uid: s(parent.localId) }));
  await seedAdmin(`${root}/members/parent-1`, memberDoc(parent.localId));
  await seedAdmin(`${root}/members/deleted-parent`, memberDoc("gone", "parent", {
    name: s(""), user_id: { nullValue: null }, archived_at: ts(), archived_by: s("system"), deletion_reason: s("accountDeleted"),
  }));
  await seedAdmin(`${root}/members/child-1`, memberDoc(null, "child"));
  const rename = { name: s("Mom"), updated_at: ts() };
  const renameMask = "updateMask.fieldPaths=name&updateMask.fieldPaths=updated_at";
  await expectDenied("S8: the other parent cannot rename an account-deleted Member",
    firestore("PATCH", `${root}/members/deleted-parent?${renameMask}`, parent.idToken, rename));
  await expectAllowed("S8 control: the same rename of a child is allowed",
    firestore("PATCH", `${root}/members/child-1?${renameMask}`, parent.idToken, rename));
}

module.exports = { run };
