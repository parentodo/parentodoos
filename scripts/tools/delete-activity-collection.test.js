const test = require("node:test");
const assert = require("node:assert/strict");
const {
  DEFAULT_DATABASE,
  documentsBase,
  formatReport,
  parseArgs,
  run,
} = require("./delete-activity-collection");

const BASE = "https://firestore.googleapis.com/v1/projects/p/databases/d/documents";

function fakeFirestore(families) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const method = init.method || "GET";
    calls.push({ method, url });
    const path = url.split("/documents/")[1].split("?")[0];
    if (method === "DELETE") return { ok: true, status: 200, json: async () => ({}) };
    if (path === "family") {
      return {
        ok: true,
        status: 200,
        json: async () => ({ documents: families.map((family) => ({ name: `${BASE}/family/${family.id}` })) }),
      };
    }
    const match = /^family\/([^/]+)\/activities$/.exec(path);
    assert.ok(match, `unexpected path ${path}`);
    const family = families.find((row) => row.id === match[1]);
    return {
      ok: true,
      status: 200,
      json: async () => ({
        documents: family.activities.map((id) => ({ name: `${BASE}/family/${family.id}/activities/${id}` })),
      }),
    };
  };
  return { calls, fetchImpl };
}

test("dry run counts per family and never issues a DELETE", async () => {
  const store = fakeFirestore([
    { id: "fam-a", activities: ["a1", "a2"] },
    { id: "fam-b", activities: [] },
  ]);
  const report = await run({ apply: false, project: "p", database: "d", emulator: null }, store.fetchImpl, "token");

  assert.deepEqual(report.families, [
    { familyId: "fam-a", count: 2 },
    { familyId: "fam-b", count: 0 },
  ]);
  assert.equal(report.total, 2);
  assert.equal(report.applied, false);
  assert.equal(store.calls.filter((call) => call.method === "DELETE").length, 0);
  assert.equal(store.calls.every((call) => call.url.startsWith(BASE)), true);

  const output = formatReport({ project: "p", database: "d", emulator: null }, report);
  assert.match(output, /DRY RUN/);
  assert.match(output, /family\/fam-a\t2 activity documents/);
  assert.match(output, /total activity documents: 2/);
});

test("apply deletes every listed document exactly once", async () => {
  const store = fakeFirestore([
    { id: "fam-a", activities: ["a1", "a2"] },
    { id: "fam-b", activities: ["b1"] },
  ]);
  const report = await run({ apply: true, project: "p", database: "d", emulator: null }, store.fetchImpl, "token");

  assert.equal(report.total, 3);
  assert.deepEqual(
    store.calls.filter((call) => call.method === "DELETE").map((call) => call.url.replace(`${BASE}/`, "")).sort(),
    ["family/fam-a/activities/a1", "family/fam-a/activities/a2", "family/fam-b/activities/b1"],
  );
  assert.match(formatReport({ project: "p", database: "d", emulator: null }, report), /APPLY/);
});

test("flags default to a dry run against the dev database", () => {
  const options = parseArgs([]);
  assert.equal(options.apply, false);
  assert.equal(options.database, DEFAULT_DATABASE);
  assert.equal(parseArgs(["--apply"]).apply, true);
  assert.equal(parseArgs(["--apply", "--dry-run"]).apply, false);
  assert.throws(() => parseArgs(["--unknown"]), /unknown argument/);
});

test("the emulator path always targets the default database", () => {
  assert.equal(
    documentsBase({ project: "p", database: "parentodo-prod", emulator: "127.0.0.1:8080" }),
    "http://127.0.0.1:8080/v1/projects/p/databases/(default)/documents",
  );
});
