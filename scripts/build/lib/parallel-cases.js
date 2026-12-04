// Collects node:test cases while a file defines them and runs them together inside one describe with a
// concurrency limit. A case keeps the node:test call forms: test(name, fn) and test(name, { timeout }, fn).
// The first version of this wrapper took (name, fn) only, so test(name, { timeout }, fn) stored the options
// object as the function, and node:test reported the case as passed without running its body.
// A file that registers cases and never calls run() (or registers more after it) also passed with nothing run,
// so the process fails at exit when a registered case was never handed to node:test.
"use strict";

function parallelCases(nodeTest, suiteName, concurrency) {
  const cases = [];
  let handed = 0;
  process.on("exit", () => {
    if (handed === cases.length) return;
    process.stderr.write(`parallelCases("${suiteName}"): ${cases.length - handed} registered case(s) never ran, first "${cases[handed][0]}". Fix: call run() once, after the last test().\n`);
    process.exitCode = 1;
  });
  return {
    test: (name, ...rest) => cases.push([name, ...rest]),
    run: () => {
      const batch = cases.slice(handed);
      handed = cases.length;
      return nodeTest.describe(suiteName, { concurrency }, () => {
        for (const [name, ...rest] of batch) nodeTest(name, ...rest);
      });
    },
  };
}

module.exports = { parallelCases };
