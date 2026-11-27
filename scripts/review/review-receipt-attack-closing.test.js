// The closing message of an attack receipt (lib/attack-receipt.sh, attack_verdict_rule): the verdict line and what an
// APPROVE closing block may hold after its Proved line. The closing block read on every path is in
// review-receipt-attack.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const fx = require("./review-receipt.fixture.js");
const { commitFiles, receiptDir, outputOf, attackRepo, recordAttack } = fx;

const refused = (result, pattern) => {
  assert.notEqual(result.status, 0, "must be refused: " + outputOf(result));
  assert.match(outputOf(result), pattern);
};

// A T1 docs lane in an attackRepo: the range an author records.
function docsLane(t, tierRules = { "server/": "T3", "*": "T1" }, files = { "docs/a.md": "a\n" }) {
  const { repo, base } = attackRepo(t, tierRules);
  const head = commitFiles(repo, "lane work", files);
  return { repo, base, head, range: base + ".." + head, file: path.join(receiptDir(repo), head + ".attack") };
}

test("the closing message must carry the verdict line for this head, Proved: none, and a clean report", (t) => {
  const { repo, range, head, base } = docsLane(t);
  const lines = (change) => ({ closing: change(["Attacked head: " + head, "Tried: probes", "Proved: none", "Unproven: none", "Out of scope: none", "Attack-Verdict: APPROVE head=" + head]).join("\n") });
  const cases = [
    [(l) => l.slice(0, 5), /ATTACK-VERDICT: .*not "Attack-Verdict: APPROVE head=/],
    [(l) => [...l.slice(0, 5), "Attack-Verdict: REQUEST_CHANGES head=" + head], /ATTACK-VERDICT/],
    [(l) => [...l.slice(0, 5), "Attack-Verdict: APPROVE head=" + base], /ATTACK-VERDICT/],
    [(l) => [...l, "PS: fine"], /ATTACK-VERDICT/],
    [(l) => l.map((x) => x.replace("Proved: none", "Proved: verify accepts a forged receipt")), /ATTACK-PROVED/],
    [(l) => l.map((x) => x.replace("Unproven: none", "Unproven: the import path")), /REPORT-UNPROVEN/],
    [(l) => l.map((x) => x.replace("Out of scope: none", "Out of scope:\n- the iOS app")), /REPORT-OUT-OF-SCOPE/],
    [(l) => ["Verdict: TBD", ...l], /REPORT-PLACEHOLDER/],
  ];
  for (const [change, why] of cases) refused(recordAttack(repo, range, { attack: lines(change) }), why);
});

test("an APPROVE closing block holds nothing after Proved but the Unproven and Out of scope lines, their bullets and the verdict", (t) => {
  const { repo, range, head, file } = docsLane(t);
  const block = (tail) => ({ closing: ["Attacked head: " + head, "Tried: probes", "Proved: none", ...tail, "Attack-Verdict: APPROVE head=" + head].join("\n") });
  const strays = [
    ["Unproven:", "I could not rule out that the hook path loses the copy under load.", "Out of scope: none"],
    ["Unproven:", "  the hook path under load was not run", "Out of scope: none"],
    ["Unproven: none", "Out of scope:", "the merge hook accepts a forged bundle"],
    ["Unproven: none", "Out of scope: none", "One more doubt: the import path"],
    ["Unproven: none", "Out of scope: none", "Out of scope: none"],
    ["Unproven: none"],
  ];
  for (const tail of strays) refused(recordAttack(repo, range, { attack: block(tail) }), /ATTACK-PROVED/);
  refused(recordAttack(repo, range, { attack: block(["Unproven:", "- the hook path under load was not run", "Out of scope: none"]) }), /REPORT-UNPROVEN/);
  assert.equal(fs.existsSync(file), false);
  const kept = recordAttack(repo, range, { attack: block(["", "Unproven: none", "", "Out of scope:", "- the iOS app: this change holds no Swift file", ""]) });
  assert.equal(kept.status, 0, "blank lines and a reasoned bullet are part of the shape: " + outputOf(kept));
});

test("an APPROVE takes Proved: none in any letter case, with one period or spaces after it", (t) => {
  const { repo, range, head, file } = docsLane(t);
  const withProved = (proved) => recordAttack(repo, range, { attack: { closing: ["Attacked head: " + head, "Tried: probes", proved, "Unproven: none", "Out of scope: none", "Attack-Verdict: APPROVE head=" + head].join("\n") } });
  for (const proved of ["Proved: None", "Proved: none.", "Proved: none ", "Proved: NONE. "]) {
    const recorded = withProved(proved);
    assert.equal(recorded.status, 0, JSON.stringify(proved) + ": " + outputOf(recorded));
    fs.rmSync(file);
  }
  for (const proved of ["Proved: none..", "Proved: none of the probes failed", "Proved: no"]) refused(withProved(proved), /ATTACK-PROVED/);
});
