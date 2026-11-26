#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const { m4Destination } = require("../build/lib/m4-simulator");

const DEFAULT_DESTINATION = "platform=iOS Simulator,name=iPhone 17 Pro";
const DEFAULT_TIMEOUT_MS = 1500000;

function commandExists(command) {
  const result = spawnSync("sh", ["-c", `command -v ${command}`], {
    encoding: "utf8",
  });
  return result.status === 0;
}

function parseCount(pattern, output) {
  const match = output.match(pattern);
  return match ? Number(match[1]) : null;
}

function unique(values) {
  return [...new Set(values.filter(Boolean))];
}

function extractFailures(output) {
  const failures = [];

  for (const match of output.matchAll(/Test Case '([^']+)' failed/g)) {
    failures.push(match[1]);
  }

  for (const match of output.matchAll(/^\s*✘\s+(.+?)(?:\s+\(|$)/gm)) {
    failures.push(match[1].trim());
  }

  for (const match of output.matchAll(/FAIL:\s*(.+)$/gm)) {
    failures.push(match[1].trim());
  }

  return unique(failures);
}

function inferBlockedReason(output) {
  const blockers = [
    [/xcodebuild: command not found|xcrun: error|unable to find utility "xcodebuild"/i, "xcodebuild is unavailable"],
    [/xcode-select: error|invalid active developer path/i, "Xcode command line tools are unavailable"],
    [/Unable to find a destination|Failed to create simulator|No devices are booted|iOS Simulator.*unavailable|CoreSimulatorService connection became invalid|Failed to initialize simulator device set/i, "requested iOS simulator destination is unavailable"],
    [/xcodebuild timed out|timed out waiting for/i, "iOS simulator validation timed out"],
  ];

  for (const [pattern, reason] of blockers) {
    if (pattern.test(output)) return reason;
  }

  return null;
}

function parseSimulatorValidationResult({
  exitCode,
  stdout = "",
  stderr = "",
  durationMs = null,
  command = "",
} = {}) {
  const output = [stdout, stderr].filter(Boolean).join("\n");
  const blockedReason = inferBlockedReason(output);
  const successMarker = /\*\* TEST SUCCEEDED \*\*|Test Suite '.+' passed/i.test(output);
  const failureMarker = /\*\* TEST FAILED \*\*|Test Case '.+' failed|Failing tests:|^\s*✘\s+/im.test(output);
  const testsRun =
    parseCount(/Executed\s+(\d+)\s+tests?/i, output) ??
    parseCount(/Test Suite '.+' passed.+?(\d+)\s+tests?/is, output);
  const testsFailed =
    parseCount(/with\s+(\d+)\s+failures?/i, output) ??
    (failureMarker ? extractFailures(output).length || null : 0);

  if (blockedReason) {
    return {
      status: "blocked",
      passed: false,
      exitCode,
      testsRun,
      testsFailed,
      failures: extractFailures(output),
      blockedReason,
      durationMs,
      command,
    };
  }

  if (exitCode === 0 && successMarker && !failureMarker) {
    return {
      status: "passed",
      passed: true,
      exitCode,
      testsRun,
      testsFailed: testsFailed ?? 0,
      failures: [],
      blockedReason: null,
      durationMs,
      command,
    };
  }

  return {
    status: "failed",
    passed: false,
    exitCode,
    testsRun,
    testsFailed,
    failures: extractFailures(output),
    blockedReason: null,
    durationMs,
    command,
  };
}

function buildXcodebuildArgs({
  resultBundlePath,
  destination = DEFAULT_DESTINATION,
} = {}) {
  return [
    "test",
    "-project",
    "Parentodo.xcodeproj",
    "-scheme",
    "Parentodo",
    "-testPlan",
    "Parentodo",
    "-destination",
    destination,
    "-resultBundlePath",
    resultBundlePath,
    "CODE_SIGNING_ALLOWED=NO",
  ];
}

function createBlockedResult({ reason, command = "", exitCode = 2 }) {
  return {
    status: "blocked",
    passed: false,
    exitCode,
    testsRun: null,
    testsFailed: null,
    failures: [],
    blockedReason: reason,
    durationMs: 0,
    command,
  };
}

function verifySimulatorRuntimeAvailable() {
  const result = spawnSync("xcrun", ["simctl", "list", "devices", "available"], {
    encoding: "utf8",
    timeout: 300000,
    maxBuffer: 1024 * 1024,
  });

  if (result.status === 0) return null;

  return (
    inferBlockedReason([result.stdout || "", result.stderr || ""].join("\n")) ||
    "iOS simulator runtime is unavailable"
  );
}

function runIosSimulatorValidation({
  repoDir = path.resolve(__dirname, "../.."),
  destination = process.env.IOS_SIMULATOR_DESTINATION || DEFAULT_DESTINATION,
  resultBundlePath = process.env.IOS_SIMULATOR_RESULT_BUNDLE ||
    path.join(repoDir, "parentodo-ios", "build", "test_output", "Parentodo-simulator-validation.xcresult"),
  timeoutMs = Number(process.env.IOS_SIMULATOR_VALIDATION_TIMEOUT_MS || DEFAULT_TIMEOUT_MS),
} = {}) {
  const iosDir = path.join(repoDir, "parentodo-ios");
  const args = buildXcodebuildArgs({ resultBundlePath, destination });
  const command = `xcodebuild ${args.join(" ")}`;

  if (!fs.existsSync(iosDir)) {
    return createBlockedResult({ reason: `Missing iOS project directory: ${iosDir}`, command });
  }

  if (!commandExists("xcodebuild") || !commandExists("xcrun")) {
    return createBlockedResult({ reason: "Xcode command line tools are unavailable", command });
  }

  const simulatorBlocker = verifySimulatorRuntimeAvailable();
  if (simulatorBlocker) {
    return createBlockedResult({ reason: simulatorBlocker, command });
  }

  m4Destination("validate-ios-simulator-results", destination, "pass --destination 'platform=iOS Simulator,id={udid}' (the iPhone Duo)");
  fs.rmSync(resultBundlePath, { recursive: true, force: true });
  fs.mkdirSync(path.dirname(resultBundlePath), { recursive: true });

  const startedAt = Date.now();
  const result = spawnSync("xcodebuild", args, {
    cwd: iosDir,
    encoding: "utf8",
    timeout: timeoutMs,
    maxBuffer: 1024 * 1024 * 30,
  });

  const stdout = result.stdout || "";
  const stderr = [
    result.stderr || "",
    result.error && result.error.code === "ETIMEDOUT" ? "xcodebuild timed out" : "",
  ]
    .filter(Boolean)
    .join("\n");

  return parseSimulatorValidationResult({
    exitCode: result.status ?? (result.error ? 1 : 0),
    stdout,
    stderr,
    durationMs: Date.now() - startedAt,
    command,
  });
}

function parseArgs(argv) {
  const options = { json: false };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--json") {
      options.json = true;
    } else if (arg === "--destination") {
      options.destination = argv[++index];
    } else if (arg === "--result-bundle") {
      options.resultBundlePath = path.resolve(argv[++index]);
    } else if (arg === "--timeout-ms") {
      options.timeoutMs = Number(argv[++index]);
    } else if (arg === "-h" || arg === "--help") {
      options.help = true;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return options;
}

function printHuman(result) {
  const statusLine =
    result.status === "passed"
      ? "iOS simulator validation passed."
      : result.status === "blocked"
        ? `iOS simulator validation blocked: ${result.blockedReason}`
        : "iOS simulator validation failed.";

  console.log(statusLine);
  if (result.testsRun !== null) console.log(`Tests run: ${result.testsRun}`);
  if (result.testsFailed !== null) console.log(`Tests failed: ${result.testsFailed}`);
  if (result.failures.length) {
    console.log("Failures:");
    for (const failure of result.failures) console.log(`- ${failure}`);
  }
  console.log(`Command: ${result.command}`);
}

function main(argv = process.argv.slice(2)) {
  const options = parseArgs(argv);
  if (options.help) {
    console.log("Usage: node scripts/tools/validate-ios-simulator-results.js [--json] [--destination DEST] [--result-bundle PATH] [--timeout-ms N]");
    return 0;
  }

  const result = runIosSimulatorValidation(options);
  if (options.json) {
    console.log(JSON.stringify(result, null, 2));
  } else {
    printHuman(result);
  }
  return result.passed ? 0 : result.status === "blocked" ? 2 : 1;
}

if (require.main === module) {
  try {
    process.exitCode = main();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = {
  buildXcodebuildArgs,
  parseSimulatorValidationResult,
  runIosSimulatorValidation,
};
