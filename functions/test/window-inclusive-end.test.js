const test = require("node:test");
const assert = require("node:assert/strict");
const { resolveWindow } = require("../src/lifecycle-dates");

const anchor = new Date("2027-03-01T00:00:00.000Z");

for (const [duration, end] of [
  [{ day: 7 }, "2027-03-07"],
  [{ day: 14 }, "2027-03-14"],
  [{ month: 1 }, "2027-03-31"],
]) {
  test(`Guide window ${JSON.stringify(duration)} ends on its last covered day`, () => {
    const window = resolveWindow(anchor, { calendar: "gregorian", distance: {}, window_duration: duration });
    assert.equal(window.window_start, "2027-03-01");
    assert.equal(window.window_end, end);
  });
}

test("a Guide window shifted by a delta keeps its inclusive length", () => {
  const window = resolveWindow(anchor, { calendar: "gregorian", distance: {}, window_duration: { day: 7 } }, 3);
  assert.equal(window.window_start, "2027-03-04");
  assert.equal(window.window_end, "2027-03-10");
});
