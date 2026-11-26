"use strict";

// Q-03 for shifts (SR-006, lead decision 2026-11-25): a shift request names the device's IANA time zone (time_zone),
// and the server judges window_end_before_today on the civil date of its own clock in that zone when it evaluates the
// request. A day the client stamps goes stale when the request crosses the device's local midnight on the way (in
// flight, or sent hours later by a suspended app), so a "today" field is no longer read.

const test = require("node:test");
const assert = require("node:assert/strict");

const { FAMILY, UID, memoryDb, realModulesOn, seedDocs } = require("./formal-replay-harness");

const EPOCH = "2026-11-25";

// c1 is a Custom Todo, which moves alone; t1 and t2 are Guide Todos of one subscription.
function docsWith(start) {
  return seedDocs({
    epoch: EPOCH,
    todos: [
      { id: "c1", kind: "custom", sortOrder: 0, status: "pending", window: { start, end: start }, intent: null },
      { id: "t1", kind: "guide", sortOrder: 0, status: "pending", window: { start, end: start }, intent: null },
      { id: "t2", kind: "guide", sortOrder: 1, status: "pending", window: { start: 9, end: 9 }, intent: null },
    ],
  });
}

let operation = 0;

// Runs the real commitChainShift callable over an in-memory Firestore with the server clock at `at`. The Todo starts
// on day `start` (day 0 is 2026-11-25) and moves by `by` days; the result is "accepted" or the refusal reason.
async function shiftAt(t, { at, start = -2, by = 1, target = "c1", ids, data = {}, chainIntent, mode = "chain", docs = docsWith(start) }) {
  t.mock.timers.enable({ apis: ["Date"], now: new Date(at) });
  const callable = realModulesOn(memoryDb(docs), ["index-todos"])["index-todos"].commitChainShift;
  const requested = ids ?? (target === "t1" ? ["t1", "t2"] : [target]);
  const expected = Object.fromEntries(requested.map((id) => [id, docs.get(`family/${FAMILY}/todos/${id}`)?.updated_at ?? "2030-12-01T00:00:00.000Z"]));
  operation += 1;
  try {
    await callable.run({
      auth: { uid: UID },
      data: {
        operationId: `op-zone-${operation}`, targetTodoId: target, chainIntent: chainIntent ?? { kind: "relativeOffset", offset: { day: by } },
        expectedUpdatedAtByTodoId: expected, mode, ...data,
      },
    });
    return "accepted";
  } catch (error) {
    return error.message;
  } finally {
    t.mock.timers.reset();
  }
}

const windowOf = (docs, id) => docs.get(`family/${FAMILY}/todos/${id}`).window_end;

// Each shift form: a chain shift, a solo relative and a solo pinned shift of a Guide Todo, and a Custom Todo shift.
const MOVES = {
  "a chain shift": { target: "t1" },
  "a solo relative shift": { target: "t1", mode: "soloRelative", ids: ["t1"] },
  "a solo pinned shift": { target: "t1", mode: "soloPinned", ids: ["t1"], pinned: true },
  "a Custom Todo shift": { target: "c1" },
};

for (const [name, move] of Object.entries(MOVES)) {
  test(`Q-03 zone: ${name} in flight across the device's local midnight is judged on the new day, not on the day it was built`, async (t) => {
    // Built at 23:59:50 PST on 11-24 (an old build would stamp today 11-24); evaluated at 00:00:30 PST on 11-25.
    const at = "2026-11-25T08:00:30Z";
    const data = { time_zone: "America/Los_Angeles", today: "2026-11-24" };
    const pinnedTo = (day) => (move.pinned ? { chainIntent: { kind: "pinned", window_start: day, window_end: day } } : {});
    const docs = docsWith(-2);
    assert.equal(await shiftAt(t, { at, data, docs, ...move, ...pinnedTo("2026-11-24") }), "window_end_before_today",
      "a move ending 11-24 is in the past on 11-25");
    assert.equal(windowOf(docs, move.target), "2026-11-23", "nothing written");
    assert.equal(await shiftAt(t, { at, data, by: 2, ...move, ...pinnedTo("2026-11-25") }), "accepted", "a move ending 11-25 is current");
  });
}

test("Q-03 zone: a send delayed by hours across local midnight (built 23:50 on D, evaluated 05:00 on D+1) is judged on D+1", async (t) => {
  // Built 23:50 KST on 11-25 (stamp 11-25), sent by a resumed app at 05:00 KST on 11-26 = 20:00 UTC on 11-25.
  const at = "2026-11-25T20:00:00Z";
  const data = { time_zone: "Asia/Seoul", today: "2026-11-25" };
  const docs = docsWith(-1);
  assert.equal(await shiftAt(t, { at, data, docs, start: -1 }), "window_end_before_today", "a move ending 11-25 (D) is in the past on 11-26");
  assert.equal(windowOf(docs, "c1"), "2026-11-24", "nothing written");
  assert.equal(await shiftAt(t, { at, data, start: -1, by: 2 }), "accepted", "a move ending 11-26 is current");
  assert.equal(await shiftAt(t, { at, data, start: -1, mode: "soloPinned", target: "c1",
    chainIntent: { kind: "pinned", window_start: "2026-11-25", window_end: "2026-11-25" } }), "window_end_before_today", "a pinned move too");
});

test("Q-03 zone: a UTC-12 user just after local midnight gets the true date: no past write and no false refusal", async (t) => {
  // 00:00:30 on 11-25 in Etc/GMT+12 is 12:00:30 UTC on 11-25; the request was built a minute before (stamp 11-24).
  const at = "2026-11-25T12:00:30Z";
  const data = { time_zone: "Etc/GMT+12", today: "2026-11-24" };
  assert.equal(await shiftAt(t, { at, data }), "window_end_before_today", "a move ending 11-24 is in the past");
  assert.equal(await shiftAt(t, { at, data, by: 2 }), "accepted", "a move ending 11-25 is current");
  // 20:00 PST on 11-24 is 04:00 UTC on 11-25: a move ending 11-24 is still current for this user.
  assert.equal(await shiftAt(t, { at: "2026-11-25T04:00:00Z", data: { time_zone: "America/Los_Angeles" } }), "accepted",
    "a user west of UTC is not refused while the UTC date is ahead of theirs");
});

test("Q-03 zone: a UTC+14 user just after local midnight gets the true date: no past write and no false refusal", async (t) => {
  // 00:00:30 on 11-25 in Pacific/Kiritimati is 10:00:30 UTC on 11-24; the request was built a minute before (stamp 11-24).
  const at = "2026-11-24T10:00:30Z";
  const data = { time_zone: "Pacific/Kiritimati", today: "2026-11-24" };
  assert.equal(await shiftAt(t, { at, data }), "window_end_before_today", "a move ending 11-24 is in the past");
  assert.equal(await shiftAt(t, { at, data, by: 2 }), "accepted", "a move ending 11-25 is current, a day ahead of UTC");
});

test("Q-03 zone: a present time_zone that is not a readable IANA id is refused as invalid_client_time_zone (invalid-argument) before any Todo is read", async (t) => {
  const at = "2026-11-25T12:00:00Z";
  const bad = ["Not/AZone", "", " UTC", "Asia/Seoul" + String.fromCharCode(0), "+05:00", "-23:59",
    "America/Los_Angeles".padEnd(65, "x"), "UTC".padEnd(65, " "), "GMT+1500", "GMT-1300", "GMT+0560", "GMT+5:30", "GMT-08:00",
    null, 9, {}, ["UTC"], true,
    // Review of 0bc47124 (B1): Node 22, 25 and 26 Intl read an offset that starts with U+2212 MINUS SIGN, up to 23:59
    // behind UTC, a day before any real zone's.
    ...["23:59", "13:00", "23", "05:00"].map((offset) => String.fromCharCode(0x2212) + offset),
    "Etc/" + String.fromCharCode(0x2212) + "12", "America/Los Angeles", "Asia//Seoul", "/UTC", "UTC/"];
  for (const timeZone of bad) {
    const label = JSON.stringify(timeZone);
    assert.equal(await shiftAt(t, { at, start: 5, data: { time_zone: timeZone } }), "invalid_client_time_zone", label);
    assert.equal(await shiftAt(t, { at, start: 5, target: "missing", data: { time_zone: timeZone } }), "invalid_client_time_zone",
      `${label}: before the Todo read`);
  }
  const { HttpsError } = require("firebase-functions/v2/https");
  t.mock.timers.enable({ apis: ["Date"], now: new Date(at) });
  const docs = docsWith(5);
  const callable = realModulesOn(memoryDb(docs), ["index-todos"])["index-todos"].commitChainShift;
  await assert.rejects(callable.run({ auth: { uid: UID }, data: { operationId: "op-bad-zone", targetTodoId: "c1",
    chainIntent: { kind: "relativeOffset", offset: { day: 1 } }, expectedUpdatedAtByTodoId: { c1: docs.get(`family/${FAMILY}/todos/c1`).updated_at }, time_zone: "Not/AZone" } }),
  (error) => error instanceof HttpsError && error.code === "invalid-argument" && error.message === "invalid_client_time_zone");
  t.mock.timers.reset();
});

test("Q-03 zone: Foundation's fixed-offset ids (TimeZone(secondsFromGMT:), \"GMT+0530\", \"GMT-0800\") and \"GMT\" are read, within real zone offsets", async (t) => {
  const { shiftCivilToday } = require("../src/client-civil-today");
  const at = new Date("2026-11-25T20:00:00Z");
  assert.equal(shiftCivilToday("GMT", at), "2026-11-25");
  assert.equal(shiftCivilToday("GMT+0530", at), "2026-11-26", "01:30 on 11-26");
  assert.equal(shiftCivilToday("GMT+0329", at), "2026-11-25", "23:29 on 11-25");
  assert.equal(shiftCivilToday("GMT-0800", new Date("2026-11-25T07:59:00Z")), "2026-11-24", "23:59 on 11-24");
  assert.equal(shiftCivilToday("GMT+1400", new Date("2026-11-25T10:00:00Z")), "2026-11-26");
  assert.equal(shiftCivilToday("GMT-1200", new Date("2026-11-25T11:59:00Z")), "2026-11-24");
  // A suspended app built the call at 23:50 on 11-24 in GMT-0800; it is evaluated at 00:10 on 11-25 there.
  assert.equal(await shiftAt(t, { at: "2026-11-25T08:10:00Z", data: { time_zone: "GMT-0800", today: "2026-11-24" } }),
    "window_end_before_today", "a move ending 11-24 is in the past");
  assert.equal(await shiftAt(t, { at: "2026-11-25T08:10:00Z", by: 2, data: { time_zone: "GMT-0800" } }), "accepted");
});

test("Q-03 zone: a pinned chain request is refused as invalid_chain_intent before its time_zone is read (the model's order)", async (t) => {
  assert.equal(await shiftAt(t, { at: "2026-11-25T12:00:00Z", start: 5, target: "t1", data: { time_zone: "Not/AZone" },
    chainIntent: { kind: "pinned", window_start: "2026-12-01", window_end: "2026-12-01" } }), "invalid_chain_intent");
});

test("Q-03 zone transition (SR-006, same rule as SR-029): a request with no time_zone checks with the earliest civil today (UTC-12), and a today field is not read", async (t) => {
  // 09:00 UTC on 11-25 is 21:00 on 11-24 at UTC-12.
  const at = "2026-11-25T09:00:00Z";
  assert.equal(await shiftAt(t, { at }), "accepted", "a move ending 11-24 is current at UTC-12");
  assert.equal(await shiftAt(t, { at, start: -3 }), "window_end_before_today", "a move ending 11-23 is not");
  assert.equal(await shiftAt(t, { at, data: { today: "2026-11-25" } }), "accepted", "today 11-25 is ignored");
  assert.equal(await shiftAt(t, { at, data: { today: "garbage" } }), "accepted", "a malformed today is ignored, not refused");
});

test("Q-03 zone: time_zone is not part of the durable registration compare (a retry from another zone is the same request)", async () => {
  const docs = docsWith(5);
  const revisions = { t1: docs.get(`family/${FAMILY}/todos/t1`).updated_at, t2: docs.get(`family/${FAMILY}/todos/t2`).updated_at };
  const { commitChainShift } = realModulesOn(memoryDb(docs), ["chain-shift"])["chain-shift"];
  docs.set(`family/${FAMILY}/operations/op-retry`, {
    schema_version: 1, type: "scheduleShift", actor_uid: UID, actor_member_id: "parent-1",
    payload: { actor_member_id: "parent-1", target_todo_id: "t1", offset: { day: 2 }, mode: "chain",
      expected_updated_at_by_todo_id: revisions, affected_todo_ids: ["t1", "t2"] },
  });
  const result = await commitChainShift("parentodo-dev", UID, "t1", { kind: "relativeOffset", offset: { day: 2 } }, revisions,
    "op-retry", "chain", new Date("2026-11-25T12:00:00Z"), "Europe/Berlin");
  assert.equal(result.ok, true);
});

test("Q-03 zone (review B1): a U+2212 offset id cannot write a window that is past in every real zone", async (t) => {
  // 12:30 UTC on 11-25: the earliest civil today anywhere is 11-25. A U+2212 "23:59" id read as an offset gives 11-24.
  const at = "2026-11-25T12:30:00Z";
  const docs = docsWith(-2);
  assert.equal(await shiftAt(t, { at, docs, data: { time_zone: String.fromCharCode(0x2212) + "23:59" } }), "invalid_client_time_zone");
  assert.equal(windowOf(docs, "c1"), "2026-11-23", "nothing written");
  assert.equal(await shiftAt(t, { at, data: { time_zone: "Etc/GMT+12" } }), "window_end_before_today", "the earliest real zone");
});

test("Q-03 zone: an id the runtime reads to a day outside UTC-12..UTC+14 is refused, whatever the runtime accepts", (t) => {
  const { shiftCivilToday } = require("../src/client-civil-today");
  const real = Intl.DateTimeFormat;
  // A runtime that reads "Test/Far_West" as UTC-23:59 and "Test/Far_East" as UTC+15, as a future Intl could.
  const offsets = { "Test/Far_West": -(23 * 60 + 59), "Test/Far_East": 15 * 60 };
  t.mock.method(Intl, "DateTimeFormat", function DateTimeFormat(locale, options) {
    if (!(options.timeZone in offsets)) return new real(locale, options);
    const shifted = { ...options, timeZone: "UTC" };
    const format = new real(locale, shifted);
    return { formatToParts: (now) => format.formatToParts(new Date(now.getTime() + offsets[options.timeZone] * 60000)) };
  });
  const now = new Date("2026-11-25T12:30:00Z");
  assert.throws(() => shiftCivilToday("Test/Far_West", now), /invalid_client_time_zone/, "11-24 is before UTC-12's 11-25");
  assert.throws(() => shiftCivilToday("Test/Far_East", new Date("2026-11-25T09:30:00Z")), /invalid_client_time_zone/, "11-26 is after UTC+14's 11-25");
  assert.equal(shiftCivilToday("Etc/GMT+12", now), "2026-11-25");
});

test("Q-03 zone: every IANA zone the runtime knows gives a date between the UTC-12 date and the UTC+14 date", () => {
  const { shiftCivilToday } = require("../src/client-civil-today");
  const zones = Intl.supportedValuesOf("timeZone");
  assert.ok(zones.length > 300, `${zones.length} zones`);
  for (const instant of ["2026-11-25T00:00:00Z", "2026-11-25T11:59:59Z", "2026-11-25T12:00:00Z", "2026-11-25T23:59:59Z"]) {
    const now = new Date(instant);
    const utc = instant.slice(0, 10);
    // The real range of zone offsets, not the UTC date +-1 day: a -23:59 zone would pass that wider bound.
    const bounds = [new Date(now.getTime() - 12 * 3600000).toISOString().slice(0, 10), new Date(now.getTime() + 14 * 3600000).toISOString().slice(0, 10)];
    for (const zone of [...zones, "Etc/GMT+12", "Etc/GMT-14"]) {
      const day = shiftCivilToday(zone, now);
      assert.match(day, /^\d{4}-\d{2}-\d{2}$/, zone);
      assert.ok(day >= bounds[0] && day <= bounds[1], `${zone} at ${instant}: ${day} vs UTC ${utc}`);
    }
  }
  for (const alias of ["Asia/Calcutta", "US/Pacific", "Europe/Kiev", "America/Buenos_Aires", "GMT", "Etc/UTC", "Asia/Saigon"]) {
    assert.match(shiftCivilToday(alias, new Date("2026-11-25T12:00:00Z")), /^2026-11-2[56]$/, `${alias}: a backward-link id iOS can report is accepted`);
  }
  assert.equal(shiftCivilToday("Etc/GMT+12", new Date("2026-11-25T11:59:59Z")), "2026-11-24");
  assert.equal(shiftCivilToday("Pacific/Kiritimati", new Date("2026-11-25T10:00:00Z")), "2026-11-26");
});
