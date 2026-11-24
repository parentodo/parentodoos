// Replays every server edge of the three M-ANCHOR graphs (AnchorGraph.tla over shift.cfg, shapes.cfg and recalc.cfg,
// fixtures in parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/) through the real server code: shifts through
// commitChainShift, member writes through memberUpdatedHandler (and restoreMember), recalculation steps through
// resumeAnchorRecalculation. Client edges (NOT_RUN) are counted, not run. Reanchor edges (NO_HANDLER) run no code:
// each must change nothing in the model either (unchanged) or differ under AR-09/AR-10. formal-anchor-graph.js has
// the edge-to-code mapping and the rules. check-anchor-graph-current.sh (.agents/skills/formal-anchor-replay) proves
// the fixtures are current.
//
// Every run or no-handler edge must give the model's outcome and post-state, unless a rule of formal-anchor-graph.js
// owns it:
// then its differences must be fields that rule explains, and the edges of each rule and difference signature must
// be exactly the pinned set below (count and sha256 of the edge numbers). So a fix, a new kind of difference, or one
// more or one fewer differing edge fails. A lane that lands a fix deletes its pins here and, when no cfg pins it any
// more, its rule there.
const test = require("node:test");
const assert = require("node:assert/strict");

const { OPEN_RULES, loadGraph, replayGraph, knownSummary } = require("./formal-anchor-graph");

const KNOWN_DIFFERENCES = {
  shift: {
    "AR-09 t2.end": { edges: 11, sha256: "ffb61230b13da6e5630e5943eafbbe0089545774400c8c9607a6b189d15b3bd5" },
    "AR-09 t2.start,t2.end": { edges: 27, sha256: "6b7b8df7c0ea755453aa4b984102a1b92bd1a980258ce5a62eb9586a6590a684" },
    "AR-11 outcome:guide_anchor_conflict>ok": { edges: 20172, sha256: "ee010a0c669f83dc24eb65f85551f6e43af8bcdd3fbea1f8be85123c82ff4f78" },
    "G36 outcome:past_window>ok": { edges: 172, sha256: "00fa23e885541b00120cd96912bd1b0918cd08f7d4d18b977b9d1a29f069f96c" },
    "G36 outcome:ok>past_window": { edges: 155, sha256: "2cd52bf258d128743bbfae590ee8744633b7d4382cdc11b1c9f064718e008761" },
    "G36 t2.end": { edges: 33690, sha256: "f1053da119b91b0b6b1e75b67f71cd5363348362c7efef1fe22376cec1ae3d0e" },
  },
  shapes: {
    "AR-07 ops": { edges: 482, sha256: "770b81029422b78e374a25d67b66ed35f7e966c697bf40357bccfe6c09e5afb4" },
    "AR-09 t1.start,t1.end": { edges: 26, sha256: "34ccf44572849872e935e0ede494dc385c72383b664bc66d6b3b4ffd10138ef3" },
    "AR-09 t2.start,t2.end": { edges: 125, sha256: "4216b94174b47170a0fa487d489ecd37bb0f2990056820571c5ce07549e6f012" },
    "G36 outcome:ok>past_window": { edges: 117, sha256: "26c95dc1fbf5983dac73140c36b7fb64f0f1a6a4d76824bae71c9535ed2aaf3e" },
    "G36 t2.end": { edges: 2509, sha256: "339370f52cebfe1f12ce6adcbc5660b7e5092d8ecb6f4d146c8c1fb8e1733a3f" },
  },
  recalc: {
    "AR-07 ops": { edges: 37902, sha256: "2c56e31a7e8cee631379f7aeb9ddf5174a7bd104badfd573a18d925f59de8934" },
    "AR-08 anchors": { edges: 89276, sha256: "7902b7bc08cbf5cdc9d51245d2f9857bd68ccea68a3355386147cbe16ae21369" },
    "AR-08 ops": { edges: 48111, sha256: "5e3f31c380c78b1017fd1c61fbd629cfc5055fd191d10cd42104ca3d562cc2a1" },
    "AR-09 t1.start,t1.end": { edges: 9281, sha256: "d103b5bf8a691eda680362ea635f5841547ac551ffdeef00861f816cae0baeab" },
    "AR-09 t2.end": { edges: 1456, sha256: "4a88b9c573dd0d72c7d1f30789defc7dba74c59c26487873f8c31440d007b1ac" },
    "AR-09 t2.start,t2.end": { edges: 8172, sha256: "7117961b41a89e87e66c58b93172c28db269b416ffdccf288c4dc0bb9632370d" },
    "AR-10 t2.end": { edges: 109, sha256: "84287d84152dbfa0ee882fe8c7cb168a887b1e574fab80a61bb8710b2a674669" },
    "AR-10 t2.start": { edges: 78, sha256: "f5902247f2b0419889f9156e64b63fb09f38b1fb47c97ab56812ec2fe8a737e8" },
    "AR-10 t2.start,t2.end": { edges: 7971, sha256: "6b25f530ad29c07f759a5090d6752abb65a3881ad2854c52721b0bd4c0d6d91d" },
    "G36 t2.end": { edges: 5108, sha256: "7ef94953d15f52d85a3639562598d16298d77e9266f544fd3e0d1477b7b07976" },
  },
};

for (const cfg of ["shift", "shapes", "recalc"]) {
  test("every server edge of the " + cfg + " anchor graph with a handler replays through the real server code", async (t) => {
    const graph = loadGraph(cfg);
    assert.equal(graph.header.model, "AnchorReplay");
    assert.equal(graph.edgeCount, graph.header.counts.edges);
    assert.equal(graph.stateCount, graph.header.counts.states);
    const result = await replayGraph(cfg);
    const found = knownSummary(result);
    const total = (counts) => Object.values(counts).reduce((sum, count) => sum + count, 0);
    const notRun = total(result.notRun);
    const noHandler = total(result.noHandler);
    t.diagnostic("ANCHOR-GRAPH " + cfg + " edges=" + graph.edgeCount + " run=" + result.ran + " matched=" + result.matched
      + " notRun=" + JSON.stringify(result.notRun) + " noHandler=" + JSON.stringify(result.noHandler)
      + " unchanged=" + result.unchanged + " known=" + JSON.stringify(found) + " workers=" + result.shards
      + " seconds=" + result.seconds);
    assert.equal(result.ran + notRun + noHandler, graph.edgeCount, "every edge is run, a client write or a no-handler edge");
    const ownedByReanchorRules = Object.entries(found).filter(([key]) => /^AR-(09|10) /.test(key))
      .reduce((sum, [, pin]) => sum + pin.edges, 0);
    assert.equal(result.unchanged + ownedByReanchorRules, noHandler,
      "every no-handler edge changes nothing in the model or is owned by AR-09/AR-10");
    assert.deepEqual(result.unexplained, [], result.unexplainedCount + " edges differ from the model with no rule "
      + "that explains them (first 20 shown)");
    assert.deepEqual(found, KNOWN_DIFFERENCES[cfg], "the edges that differ under a rule are not the pinned set. A fix "
      + "moves edges out of it (delete its pins); a new difference moves edges in");
  });
}

test("the pinned differences name exactly the rules still open", () => {
  const pinned = new Set(Object.values(KNOWN_DIFFERENCES).flatMap((pins) => Object.keys(pins).map((key) => key.split(" ")[0])));
  assert.deepEqual([...pinned].sort(), OPEN_RULES, "a rule no cfg pins is fixed: delete it from formal-anchor-graph.js");
});
