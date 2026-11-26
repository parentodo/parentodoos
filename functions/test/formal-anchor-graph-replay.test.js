// Replays every server edge of the three M-ANCHOR graphs (AnchorGraph.tla over shift.cfg, shapes.cfg and recalc.cfg,
// fixtures in parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/) through the real server code: shifts through
// commitChainShift, member writes through memberUpdatedHandler (and restoreMember), Todo restores through restoreTodo,
// recalculation steps through resumeAnchorRecalculation. The other client edges (NOT_RUN) are counted, not run. Reanchor edges (NO_HANDLER) run no code:
// each must change nothing in the model either (unchanged) or differ under AR-09/AR-10. formal-anchor-graph.js has
// the edge-to-code mapping and the rules. check-anchor-graph-current.sh (.agents/skills/formal-anchor-replay) proves
// the fixtures are current.
//
// Every run or no-handler edge must give the model's outcome and post-state, unless rules of formal-anchor-graph.js
// own it: then each difference must be a field that a matching rule explains (one edge may carry two rules, as in
// "G36+AR-08 t2.end,ops"), and the edges of each rule and difference signature must be exactly the pinned set below
// (count and sha256 of the edge numbers). So a fix, a new kind of difference, or one more or one fewer differing edge
// fails. A lane that lands a fix deletes its pins here and, when no cfg pins it any more, its rule there.
const test = require("node:test");
const assert = require("node:assert/strict");

const { OPEN_RULES, loadGraph, replayGraph, knownSummary } = require("./formal-anchor-graph");

const KNOWN_DIFFERENCES = {
  shift: {
    "AR-09 t2.end": { edges: 11, sha256: "274afa501ed900a247edaaf84757ad785893e37461bfd758da1ec821f1362cae" },
    "AR-09 t2.start,t2.end": { edges: 27, sha256: "32696f0c73d14917600e9db8d788e36ec44cba2d5fc8f619a274439559f9c892" },
    "AR-11 outcome:guide_anchor_conflict>ok": { edges: 19392, sha256: "9f75663516d927f1a5fc9719c0128c580d4c8b67d08f580006cee1f7246a6b63" },
  },
  shapes: {
    "AR-07 ops": { edges: 565, sha256: "8f464fcb15db3cd98545d3854e311225f05eac2fa5df17e868c79014335276e2" },
    "AR-08 anchors": { edges: 2846, sha256: "838a76ade4b3d5f5bb9854b29016b56375072e4614af700ee77026787dd20e5e" },
    "AR-08 ops": { edges: 2719, sha256: "7810c8a2f4680999c723973e487bab885299008f5c25dd25ca21563aacb28d4e" },
    "AR-09 t1.start,t1.end": { edges: 74, sha256: "2a67d1e473041871ddbdf04c22cf1460773d0c56d6f9bc05d486652eb447a474" },
    "AR-09 t2.start,t2.end": { edges: 208, sha256: "449002244ead98f1a966712a576269ce98512209ec2b3902228ed927fcd51824" },
    "G36 t2.end": { edges: 260, sha256: "19f88f7aea22232b8de5863c8cc9061e37a8c1ba37c053ed07e6c4a0540ed507" },
    "G36+AR-08 t2.end,ops": { edges: 63, sha256: "b3e92abfeb448c963b92838c8861c436a3d2a09c52431aa59e04857fa0214522" },
  },
  recalc: {
    "AR-07 ops": { edges: 39946, sha256: "a26b305951807d1ab03d8000c053d89b334c5015ab2e13df28e654f622a9424e" },
    "AR-08 anchors": { edges: 94182, sha256: "7afcf98de7aa0f8af8f749e63018850947720455c65f86f48cb47aeaa23cebf0" },
    "AR-08 ops": { edges: 51535, sha256: "7bfd3a285f5e12223bf5c88eee6966597c4cf08e5574b79b4205c1f76707064a" },
    "AR-09 t1.start,t1.end": { edges: 6694, sha256: "049ad972fcaaba53d3eeda4e53a4ec3ffa025012d7cdef7566deac3426a20cf2" },
    "AR-09 t2.end": { edges: 349, sha256: "f72f668f8ee45ae0425b1ae198fab6cf41881a9a382a42a0c50ee18140ae2100" },
    "AR-09 t2.start,t2.end": { edges: 5355, sha256: "ca3a64a82a3dcf7e187577e0fc6c6343c8961554cc02b22aa021fb2476ca1b3f" },
    "AR-10 t2.end": { edges: 109, sha256: "22dfcb731fa36e9143d847abbb71a83381ae1426bb15cc5bd7482ba9cd5758ad" },
    "AR-10 t2.start": { edges: 78, sha256: "072ac8a795187db0618e41d158ccb5e9054e28334313dfcb4fa75dd2a43c586b" },
    "AR-10 t2.start,t2.end": { edges: 8001, sha256: "de8b151dd59b40ff0f5f8126baf230da6aafa21e033f4decc5e66b43ad143773" },
    "G36 t2.end": { edges: 36, sha256: "33a73ff06c66f2b467b320c9f677e11998e7114a8c3c05f486f16d832865776d" },
    "LC-PROV t1.byCascade": { edges: 35907, sha256: "90bad571d3247de3242c72dca9d7cdaad75bd17726be02f3e7427bbbfec92e08" },
    "LC-PROV t2.byCascade": { edges: 35956, sha256: "47bf2c11216718367efd55e6dbc0f55fe8fbab6d17b8d1228b6ff25be1f52c05" },
    "LC-PROV t3.byCascade": { edges: 40103, sha256: "5b00660b44b8c27030aa8630a68470a2660c704cf942039f432662b5a5bc2763" },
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
  const pinned = new Set(Object.values(KNOWN_DIFFERENCES).flatMap((pins) => Object.keys(pins).flatMap((key) => key.split(" ")[0].split("+"))));
  assert.deepEqual([...pinned].sort(), OPEN_RULES, "a rule no cfg pins is fixed: delete it from formal-anchor-graph.js");
});
