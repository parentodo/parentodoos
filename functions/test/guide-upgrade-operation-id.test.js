const test = require("node:test");
const assert = require("node:assert/strict");
const { deterministicOperationId, digest } = require("../src/lifecycle-operations");
const { resolveGuideUpgradeOperation } = require("../src/guide-upgrade-apply");

const inputs = { familyId: "family-1", guideId: "guide-1", toVersion: 2, publicationHash: "v2", clientOperationId: "client-op" };

function idBeforeSuccessorRule({ familyId, guideId, toVersion, publicationHash, clientOperationId }) {
  const payloadHash = digest({ guideId, toVersion, publicationHash, clientOperationId });
  return deterministicOperationId(`guide-upgrade-${guideId}-${toVersion}`, familyId, guideId, toVersion, publicationHash, payloadHash);
}

function reader(states) {
  const reads = [];
  const read = async (operationId) => {
    reads.push(operationId);
    const state = states.get(operationId);
    return { exists: state != null, data: () => (state == null ? undefined : { state }) };
  };
  return { read, reads };
}

test("an upgrade staged before the successor rule resumes under the id it was created with", async () => {
  const legacyId = idBeforeSuccessorRule(inputs);
  for (const state of [undefined, "prepared", "running", "finalizing", "completed", "failedPermanent"]) {
    const { read } = reader(new Map(state ? [[legacyId, state]] : []));
    const resolved = await resolveGuideUpgradeOperation(read, inputs);
    assert.equal(resolved.operationId, legacyId, `state ${state}`);
  }
});

test("a superseded upgrade operation hands the same inputs to a new successor id, link by link", async () => {
  const legacyId = idBeforeSuccessorRule(inputs);
  const first = reader(new Map([[legacyId, "superseded"]]));
  const successor = await resolveGuideUpgradeOperation(first.read, inputs);
  assert.notEqual(successor.operationId, legacyId);
  assert.deepEqual(first.reads, [legacyId, successor.operationId]);

  const second = reader(new Map([[legacyId, "superseded"], [successor.operationId, "superseded"]]));
  const next = await resolveGuideUpgradeOperation(second.read, inputs);
  assert.equal(new Set([legacyId, successor.operationId, next.operationId]).size, 3);

  const again = await resolveGuideUpgradeOperation(reader(new Map([[legacyId, "superseded"]])).read, inputs);
  assert.equal(again.operationId, successor.operationId);
});
