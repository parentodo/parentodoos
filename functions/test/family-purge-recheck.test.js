"use strict";
// recheckPurgedFamilies (D6) against a fake Firestore: a due marker re-checks only a family whose purge finished.
// A marker written before a purge that then died (r2 B3) must leave the family, its user links and short codes
// to the next daily purge, which purges and re-marks it.
const test = require("node:test");
const assert = require("node:assert/strict");
const { recheckPurgedFamilies } = require("../src/family-purge");

function fakeDb({ families, markers }) {
  const deleted = { families: [], markers: [] };
  const db = {
    collection(name) {
      if (name === "purgedFamilies") {
        return {
          where: () => ({
            limit: () => ({
              get: async () => {
                const docs = markers.map((id) => ({ id, ref: { delete: async () => { deleted.markers.push(id); } } }));
                return { docs, size: docs.length };
              },
            }),
          }),
        };
      }
      if (name === "family") return { doc: (id) => ({ id, path: "family/" + id, get: async () => ({ exists: families.includes(id) }) }) };
      throw new Error("unexpected collection " + name);
    },
    recursiveDelete: async (ref) => { deleted.families.push(ref.id); },
  };
  return { db, deleted };
}

test("r2 B3: a due marker on a family that still exists keeps the family and the marker", async () => {
  const { db, deleted } = fakeDb({ families: ["live"], markers: ["live", "gone"] });
  await recheckPurgedFamilies(db, new Date("2026-01-06T09:00:00Z"));
  assert.deepEqual(deleted.families, ["gone"], "only the purged family's path is swept again");
  assert.deepEqual(deleted.markers, ["gone"], "the live family's marker stays for the next daily purge");
});
