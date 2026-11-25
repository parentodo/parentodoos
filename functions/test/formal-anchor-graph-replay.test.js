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
    "AR-09 t2.end": { edges: 11, sha256: "ffb61230b13da6e5630e5943eafbbe0089545774400c8c9607a6b189d15b3bd5" },
    "AR-09 t2.start,t2.end": { edges: 27, sha256: "6b7b8df7c0ea755453aa4b984102a1b92bd1a980258ce5a62eb9586a6590a684" },
    "AR-11 outcome:guide_anchor_conflict>ok": { edges: 20172, sha256: "ee010a0c669f83dc24eb65f85551f6e43af8bcdd3fbea1f8be85123c82ff4f78" },
    "G36 outcome:past_window>ok": { edges: 172, sha256: "00fa23e885541b00120cd96912bd1b0918cd08f7d4d18b977b9d1a29f069f96c" },
    "G36 outcome:ok>past_window": { edges: 155, sha256: "2cd52bf258d128743bbfae590ee8744633b7d4382cdc11b1c9f064718e008761" },
    "G36 t2.end": { edges: 33690, sha256: "f1053da119b91b0b6b1e75b67f71cd5363348362c7efef1fe22376cec1ae3d0e" },
  },
  shapes: {
    "AR-07 ops": { edges: 565, sha256: "0785cd4ef4c310c73763a0d5654ea7c9ce993288b640105ca425289df1131cc7" },
    "AR-08 anchors": { edges: 2848, sha256: "79a4b557068f4889ef545c0154a6a79e61f0764d1c16e28b7053f9d8a5a5c49b" },
    "AR-08 ops": { edges: 2688, sha256: "c71e2d0d138c7f7aa5abb5af7d0764c5a82a5ad0544d76bd49e28beeaee7b770" },
    "AR-09 t1.start,t1.end": { edges: 74, sha256: "cd74c4e52642a94d7f6e5418740435b66c25d21c8cfbdb630f5db481450b8553" },
    "AR-09 t2.start,t2.end": { edges: 208, sha256: "a82c7e9c9f2315691fda5b3e36e397d117137ca2bc701f7d161a564fd43703e8" },
    "G36 outcome:ok>past_window": { edges: 120, sha256: "8d7876921693a5ce42dbec8f4c0b14ff1f9695e9de7df4df93f2e6756b5bff31" },
    "G36 t2.end": { edges: 2714, sha256: "aabe3fa9ea954dc943b64967f3d0dcbb080227a3ef043ca8f6d2d38c0bfe4cf5" },
    "G36+AR-08 t2.end,ops": { edges: 96, sha256: "64ca13c75e7bf94848aef3f9738dddca2bacebc1d0209366eb9de06d36dc5717" },
  },
  recalc: {
    "AR-07 ops": { edges: 39946, sha256: "8e1daed357314c2d528e6576b3107e2add997693221a2d3e6f3b1e994ce5968d" },
    "AR-08 anchors": { edges: 94182, sha256: "46f9db9d42c913d4bdce76db0303992027c1d30cc219c26468135a1905ed2cf5" },
    "AR-08 ops": { edges: 50812, sha256: "3e6b875f7f35ad8b0451fcd81f3404ec0f293ecef2d2768bf0149f47ee424c18" },
    "AR-09 t1.start,t1.end": { edges: 6694, sha256: "049ad972fcaaba53d3eeda4e53a4ec3ffa025012d7cdef7566deac3426a20cf2" },
    "AR-09 t2.end": { edges: 349, sha256: "f72f668f8ee45ae0425b1ae198fab6cf41881a9a382a42a0c50ee18140ae2100" },
    "AR-09 t2.start,t2.end": { edges: 5355, sha256: "ca3a64a82a3dcf7e187577e0fc6c6343c8961554cc02b22aa021fb2476ca1b3f" },
    "AR-10 t2.end": { edges: 109, sha256: "23c425f97ca9617f105f53ed6e921eb14192afcded799d082764426f8cb2df93" },
    "AR-10 t2.start": { edges: 78, sha256: "072ac8a795187db0618e41d158ccb5e9054e28334313dfcb4fa75dd2a43c586b" },
    "AR-10 t2.start,t2.end": { edges: 8001, sha256: "0ee21a53aa22c0dd020cb89c3e5b45510cdbae003caeca9ea7e99f59bad44e43" },
    "G36 t2.end": { edges: 10734, sha256: "9a073d0b640061101b6c151f3145fbb9cf4aec32e5ad5f26fd561722b9af183f" },
    "G36+AR-08 t2.end,ops": { edges: 723, sha256: "eceef4537232f8072c5effea676676e49a535eb5412212927795ac4c4fa080a9" },
    "G36+LC-PROV t2.end,t2.byCascade": { edges: 723, sha256: "8cdd9038e838005096ff54349163b6544aee8f12f9fdd213a5f80a9d026da44a" },
    "LC-PROV t1.byCascade": { edges: 35907, sha256: "7740bad3711d8d4d208b6034289751564c2b7881b37247b7ecdd202dd9199429" },
    "LC-PROV t2.byCascade": { edges: 35233, sha256: "5675e3cac7ba869195bdb700619c39c3b9940481ead21e3ff31e86d6e48f5fbf" },
    "LC-PROV t3.byCascade": { edges: 40103, sha256: "378186f474da2d37299421e46c8463fed6f3a01aa1adbadc40e69451fdcef1ff" },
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
