'use strict';
// Runs the calendar oracle's Python checks from the script-test pass (preflight check_script_tests),
// so a hand edit of goldens.json, small.json or wire-expect.json, or a rules change without
// regeneration, fails locally. The chunk files (digests, anchored, sequences) need the full
// `calendar-oracle.py --check` (about 11 minutes), which this does not run.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const DIR = __dirname;

function py(args) {
  const r = spawnSync('python3', ['-I', ...args], { cwd: DIR, encoding: 'utf8', timeout: 300000 });
  assert.equal(r.error, undefined, `python3 did not run: ${r.error}`);
  return r;
}

test('selfcheck.py passes: cross-check, rule examples, tz guard and --check comparison cases', () => {
  const r = py([path.join(DIR, 'selfcheck.py')]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('calendar-oracle.py --check-quick: goldens, small and wire-expect equal a fresh rebuild', () => {
  const r = py([path.join(DIR, 'calendar-oracle.py'), '--check-quick']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stderr, /check: same, 0 differences/);
});
