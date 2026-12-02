const assert = require("node:assert/strict");
const test = require("node:test");
const { assertVerdict } = require("./lib/assert-verdict");


test("assertVerdict refuses a checker that prints its finding and then crashes", () => {
  const finding = "SHELL-PIPEFAIL: scripts/tools/count.sh runs a pipeline at scripts/tools/count.sh:2. Fix: add set -o pipefail.\n";
  const crashes = [
    "node:internal/modules/cjs/loader:1228\n  throw err;\nError: Cannot find module '/x/scripts/verify/shell-parser/package.json'\n    at Module._resolveFilename (node:internal/modules/cjs/loader:1225:15)\n\nNode.js v22.0.0\n",
    "Error: ENOENT: no such file or directory, open '/x/scripts/verify/shell-parser/package.json'\n",
    "SHELL-EARLY-EXIT:PARSER_MISSING: npm ci could not install the pinned shell parser\n",
  ];
  for (const stderr of crashes) assert.throws(() => assertVerdict({ status: 1, stdout: finding, stderr }, "SHELL-PIPEFAIL", "mutant"), assert.AssertionError, stderr);
  assert.throws(() => assertVerdict({ status: 0, stdout: finding, stderr: "" }, "SHELL-PIPEFAIL", "wrong exit"), assert.AssertionError);
  assert.doesNotThrow(() => assertVerdict({ status: 1, stdout: finding, stderr: "" }, "SHELL-PIPEFAIL", "clean"));
});
