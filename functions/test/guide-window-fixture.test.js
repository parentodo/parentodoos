const test = require("node:test");
const assert = require("node:assert/strict");
const fixture = require("./fixtures/guide-window-fixture.json");
const { resolveWindow } = require("../src/lifecycle-dates");

fixture.cases.forEach((row, index) => {
  test(`server window matches the iOS creation path: #${index} ${row.source} from ${row.anchor}`, () => {
    const window = resolveWindow(new Date(`${row.anchor}T12:00:00.000Z`), row.rule, 0);
    assert.deepEqual(window, {
      window_start: row.window_start,
      window_end: row.window_end,
      precision: row.precision,
    });
  });
});
