const assert = require("node:assert/strict");
const test = require("node:test");

const { tableForKey } = require("./split-localization-catalog.js");

test("product prefixes map to their domain table", () => {
  assert.equal(tableForKey("onboarding.error.generic"), "Onboarding");
  assert.equal(tableForKey("settings.sort.by_label"), "Settings");
  assert.equal(tableForKey("home.accessibility.row.selected"), "Home");
  assert.equal(tableForKey("schedule.period.day"), "Guides");
  assert.equal(tableForKey("new_edit.error.title_required"), "Todos");
  assert.equal(tableForKey("auth.sign_in.title"), "Auth");
  assert.equal(tableForKey("invite.code.title"), "Family");
});

test("chrome strings fall back to Common", () => {
  assert.equal(tableForKey("app.action.cancel"), "Common");
  assert.equal(tableForKey("tutorial.intro.title"), "Common");
  assert.equal(tableForKey("unknown.prefix.key"), "Common");
});
