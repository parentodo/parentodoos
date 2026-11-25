const test = require("node:test");
const assert = require("node:assert/strict");
const { acceptedClientCivilToday } = require("../src/client-civil-today");
const { earliestCivilToday } = require("../src/lifecycle-shift");
const { upgradeGuide } = require("../src/index-todos");

const at0800Kst = new Date("2026-11-24T23:00:00Z");

test("Q-03: a client civil today within one day of the server UTC date is accepted as sent", () => {
  for (const today of ["2026-11-23", "2026-11-24", "2026-11-25"]) {
    assert.equal(acceptedClientCivilToday(today, at0800Kst), today);
  }
});

test("Q-03: a client civil today two days from the server UTC date, or not a strict YYYY-MM-DD, is refused", () => {
  for (const today of ["2026-11-22", "2026-11-26", "2026-11-25T08:00", "2026-11-31", "20261125", "", null, 20261125]) {
    assert.throws(() => acceptedClientCivilToday(today, at0800Kst), /invalid_client_today/, String(today));
  }
});

const upgradeRequest = (data) => ({
  auth: { uid: "parent-uid" },
  data: { operationId: "op-1", guideId: "guide-1", subjectMemberId: "child-1", toVersion: 2, ...data },
});

test("Q-03 transition: a request with no civil today, from an app build older than the field, gets the earliest civil today (UTC-12)", () => {
  assert.equal(acceptedClientCivilToday(undefined, at0800Kst), "2026-11-24");
  assert.equal(acceptedClientCivilToday(undefined, at0800Kst), earliestCivilToday(at0800Kst));
  const at0900Utc = new Date("2026-11-25T09:00:00Z");
  assert.equal(acceptedClientCivilToday(undefined, at0900Utc), "2026-11-24", "the UTC-12 day, not the UTC date");
});

test("F16 (Q-03): the upgradeGuide callable refuses a request whose civil today is present but out of range or malformed", async () => {
  for (const data of [{ today: "2000-01-01" }, { today: "2026-11-31" }, { today: null }]) {
    await assert.rejects(upgradeGuide.run(upgradeRequest(data)), (error) => {
      assert.equal(error.code, "invalid-argument", JSON.stringify(data));
      return true;
    });
  }
});
