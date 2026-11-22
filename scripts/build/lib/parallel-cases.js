// Collects node:test cases while a file defines them and runs them together inside one describe with a
// concurrency limit. A case keeps the node:test call forms: test(name, fn) and test(name, { timeout }, fn).
// The first version of this wrapper took (name, fn) only, so test(name, { timeout }, fn) stored the options
// object as the function, and node:test reported the case as passed without running its body.
"use strict";

function parallelCases(nodeTest, suiteName, concurrency) {
  const cases = [];
  return {
    test: (name, ...rest) => cases.push([name, ...rest]),
    run: () => nodeTest.describe(suiteName, { concurrency }, () => {
      for (const [name, ...rest] of cases) nodeTest(name, ...rest);
    }),
  };
}

module.exports = { parallelCases };
