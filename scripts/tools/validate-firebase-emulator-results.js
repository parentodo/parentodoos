#!/usr/bin/env node
"use strict";

const path = require("path");
const { spawnSync } = require("child_process");

const DEFAULT_PROJECT_ID = "parentodo-4e4c6";
const DEFAULT_EMULATORS = "auth,firestore";
const DEFAULT_TIMEOUT_MS = 1500000;
const DEFAULT_RULES_TEST_SCRIPT = "scripts/verify/test-firestore-rules.js";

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

  for (const match of output.matchAll(/^\u2717\s+(.+)$/gm)) {
    failures.push(match[1].trim());
  }

  for (const match of output.matchAll(/^FAIL:\s*(.+)$/gm)) {
    failures.push(match[1].trim());
  }

  for (const match of output.matchAll(/Error:\s*([^"\n]+expected[^"\n]+)/g)) {
    failures.push(match[1].trim());
  }

  return unique(failures);
}

function inferBlockedReason(output) {
  const blockers = [
    [/firebase: command not found|firebase-tools.*not found|Cannot find module .*firebase/i, "Firebase CLI is unavailable"],
    [/No Java runtime|java(?:\(\d+\))?: command not found|Unable to locate a Java Runtime/i, "Java runtime is unavailable for Firebase emulators"],
    [/listen\s+EPERM|EACCES.*listen|permission denied.*(?:8080|9099|4400)/i, "Firebase emulator port binding is unavailable"],
    [/EADDRINUSE|address already in use|Port .* is not open/i, "Firebase emulator port is already in use"],
    [/Could not start (?:Cloud Firestore|Authentication|Firebase) Emulator|emulator.*failed to start/i, "Firebase emulator failed to start"],
    [/emulators:exec timed out|timed out waiting for/i, "Firebase emulator validation timed out"],
  ];

  for (const [pattern, reason] of blockers) {
    if (pattern.test(output)) return reason;
  }

  return null;
}

function parseFirebaseEmulatorValidationResult({
  exitCode,
  stdout = "",
  stderr = "",
  durationMs = null,
  command = "",
} = {}) {
  const output = [stdout, stderr].filter(Boolean).join("\n");
  const blockedReason = inferBlockedReason(output);
  const rulesAssertionsPassed = parseCount(/Firestore rules tests passed:\s*(\d+)/i, output);
  const successMarker =
    rulesAssertionsPassed !== null ||
    /Script exited successfully|emulators:exec.*completed successfully/i.test(output);
  const failureMarker =
    /Firestore rules test(?:s)? failed|expected (?:allowed|denied), got|Script exited with code [1-9]|\bERROR\b/i.test(output);
  const failures = extractFailures(output);

  if (blockedReason) {
    return {
      status: "blocked",
      passed: false,
      exitCode,
      assertionsPassed: rulesAssertionsPassed,
      failures,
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
      assertionsPassed: rulesAssertionsPassed,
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
    assertionsPassed: rulesAssertionsPassed,
    failures,
    blockedReason: null,
    durationMs,
    command,
  };
}

function buildFirebaseEmulatorArgs({
  projectId = DEFAULT_PROJECT_ID,
  emulators = DEFAULT_EMULATORS,
  rulesTestScript = DEFAULT_RULES_TEST_SCRIPT,
} = {}) {
  return [
    "emulators:exec",
    "--only",
    emulators,
    "--project",
    projectId,
    `node ${rulesTestScript}`,
  ];
}

function createBlockedResult({ reason, command = "", exitCode = 2 }) {
  return {
    status: "blocked",
    passed: false,
    exitCode,
    assertionsPassed: null,
    failures: [],
    blockedReason: reason,
    durationMs: 0,
    command,
  };
}

function runFirebaseEmulatorValidation({
  repoDir = path.resolve(__dirname, "../.."),
  projectId = process.env.FIREBASE_PROJECT_ID || DEFAULT_PROJECT_ID,
  emulators = process.env.FIREBASE_VALIDATION_EMULATORS || DEFAULT_EMULATORS,
  rulesTestScript = process.env.FIREBASE_RULES_TEST_SCRIPT || DEFAULT_RULES_TEST_SCRIPT,
  timeoutMs = Number(process.env.FIREBASE_EMULATOR_VALIDATION_TIMEOUT_MS || DEFAULT_TIMEOUT_MS),
} = {}) {
  const args = buildFirebaseEmulatorArgs({ projectId, emulators, rulesTestScript });
  const command = `firebase ${args.join(" ")}`;

  if (!commandExists("firebase")) {
    return createBlockedResult({ reason: "Firebase CLI is unavailable", command });
  }

  if (!commandExists("node")) {
    return createBlockedResult({ reason: "Node.js is unavailable", command });
  }

  const startedAt = Date.now();
  const result = spawnSync("firebase", args, {
    cwd: repoDir,
    encoding: "utf8",
    timeout: timeoutMs,
    maxBuffer: 1024 * 1024 * 30,
  });

  const stdout = result.stdout || "";
  const stderr = [
    result.stderr || "",
    result.error && result.error.code === "ETIMEDOUT" ? "firebase emulators:exec timed out" : "",
  ]
    .filter(Boolean)
    .join("\n");

  return parseFirebaseEmulatorValidationResult({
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
    } else if (arg === "--project") {
      options.projectId = argv[++index];
    } else if (arg === "--only") {
      options.emulators = argv[++index];
    } else if (arg === "--rules-test-script") {
      options.rulesTestScript = argv[++index];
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
      ? "Firebase emulator validation passed."
      : result.status === "blocked"
        ? `Firebase emulator validation blocked: ${result.blockedReason}`
        : "Firebase emulator validation failed.";

  console.log(statusLine);
  if (result.assertionsPassed !== null) {
    console.log(`Assertions passed: ${result.assertionsPassed}`);
  }
  if (result.failures.length) {
    console.log("Failures:");
    for (const failure of result.failures) console.log(`- ${failure}`);
  }
  console.log(`Command: ${result.command}`);
}

function main(argv = process.argv.slice(2)) {
  const options = parseArgs(argv);
  if (options.help) {
    console.log("Usage: node scripts/tools/validate-firebase-emulator-results.js [--json] [--project PROJECT] [--only LIST] [--rules-test-script PATH] [--timeout-ms N]");
    return 0;
  }

  const result = runFirebaseEmulatorValidation(options);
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
  buildFirebaseEmulatorArgs,
  parseFirebaseEmulatorValidationResult,
  runFirebaseEmulatorValidation,
};
