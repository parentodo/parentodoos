"use strict";
// The runtime proof for the red entries of scripts/verify/red-fixtures.js. Not written yet: this accepts every entry,
// so the tests of the proof in checks-red-fixtures.test.js fail on what they assert.
const proveDelegated = () => ({ ok: true, seconds: 0 });
const proveLocal = () => ({ ok: true });
const exitZero = (script) => script;

module.exports = { proveDelegated, proveLocal, exitZero };
