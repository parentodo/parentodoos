const assert = require("node:assert/strict");

const CRASH = /^(?:Node\.js v\d|(?:\w+)?Error\b.*:)|^\s+at .+:\d+:\d+\)?$|node:internal|Cannot find module|ENOENT|:PARSER_/m;
function assertVerdict(result, id, label) {
  const text = result.stdout + result.stderr;
  assert.equal(result.status, 1, `${label}: ${text}`);
  assert.match(text, new RegExp(`^${id}: `, "m"), label);
  assert.doesNotMatch(text, CRASH, `${label} crashed after its finding: ${text}`);
}

module.exports = { assertVerdict, CRASH };
