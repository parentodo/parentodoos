"use strict";
// The commits a branch lands on: every best common ancestor of HEAD and the landing refs (dev/build,
// origin/dev/build), as "git merge-base --all HEAD <ref> <ref>" prints them. When the two refs have diverged and HEAD
// holds both tips, there are two bases; a caller judges HEAD against each one, so a test or an entry that only one tip
// carries is still compared.
// A ref never vouches for the commit that is pushed to it:
// - a push to refs/heads/<ref> (PARENTODO_PUSH_REF, set by pre-push) uses the remote side of that push
//   (PARENTODO_PUSH_BASE), else the remote-tracking ref;
// - a push to a lane ref (any ref but dev/build, main and prod/build) keeps local refs/heads/dev/build when it is HEAD:
//   HEAD has then already landed on the local landing line, so it is its own base and adds nothing to judge. The push
//   of dev/build to the remote judges that content against the remote side. No other ref at HEAD is kept;
// - otherwise (by hand, CI, a push of main or prod/build) a local ref that is HEAD itself is left out.
// Returns { commits, refs } or { error, refs }: "no-ref" (none of the refs exists), "head-is-ref" (the only ref
// left is HEAD itself) or "no-merge-base". A caller must fail on an error: passing with an unknown base checks nothing.
const { spawnSync } = require("node:child_process");

const LANDING_REFS = ["dev/build", "origin/dev/build"];
const PROTECTED_PUSH_REFS = ["refs/heads/dev/build", "refs/heads/main", "refs/heads/prod/build"];
// git resolves a short name to refs/<name> or a tag before the branch, and "origin/dev/build" to a local branch of that
// name before the remote-tracking ref, so a ref of the same name could stand in for the landing line.
const FULL_NAMES = { "dev/build": "refs/heads/dev/build", "origin/dev/build": "refs/remotes/origin/dev/build" };
const fullName = (ref) => FULL_NAMES[ref] || ref;

function landingBase(root, refs = LANDING_REFS, env = process.env) {
  const git = (args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });
  const commitOf = (rev) => {
    if (!rev || /^0+$/.test(rev)) return null;
    const found = git(["rev-parse", "--verify", "--quiet", `${rev}^{commit}`]);
    return found.status === 0 ? found.stdout.trim() : null;
  };
  const head = commitOf("HEAD");
  const existing = refs.filter((ref) => commitOf(fullName(ref)));
  if (!existing.length) return { error: "no-ref", refs };
  const pushed = refs.find((ref) => !ref.startsWith("origin/") && env.PARENTODO_PUSH_REF === `refs/heads/${ref}`);
  let found;
  if (pushed) {
    const remote = commitOf(env.PARENTODO_PUSH_BASE);
    found = remote ? [remote] : existing.filter((ref) => ref === `origin/${pushed}`);
  } else {
    const lanePush = Boolean(env.PARENTODO_PUSH_REF) && !PROTECTED_PUSH_REFS.includes(env.PARENTODO_PUSH_REF);
    found = existing.filter((ref) => (lanePush && fullName(ref) === "refs/heads/dev/build") || ref.startsWith("origin/") || commitOf(fullName(ref)) !== head);
  }
  if (!found.length) return { error: "head-is-ref", refs: existing };
  const base = git(["merge-base", "--all", "HEAD", ...found.map(fullName)]);
  const commits = base.status === 0 ? base.stdout.split("\n").filter(Boolean) : [];
  return commits.length ? { commits, refs: found } : { error: "no-merge-base", refs: found };
}

module.exports = { landingBase, LANDING_REFS };
