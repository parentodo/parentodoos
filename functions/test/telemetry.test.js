const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");

const telemetryPath = path.resolve(__dirname, "../src/telemetry.js");
const apiPath = require.resolve("@opentelemetry/api");
const functionsRoot = path.resolve(__dirname, "..");

const probeSource = `
const telemetry = require(${JSON.stringify(telemetryPath)});
const { trace } = require(${JSON.stringify(apiPath)});
const tp = trace.getTracerProvider();
const delegate = typeof tp.getDelegate === "function" ? (tp.getDelegate() || null) : null;
const registered = Boolean(delegate) && delegate.constructor.name !== "NoopTracerProvider";
const result = {
  enabled: telemetry.enabled,
  error: telemetry.error,
  delegate: registered ? "registered" : null,
  sigterm: process.listenerCount("SIGTERM"),
};
Promise.resolve(telemetry.shutdown()).then(() => {
  process.stdout.write(JSON.stringify(result), () => process.exit(0));
}, (error) => {
  process.stderr.write(String((error && error.stack) || error));
  process.exit(1);
});
`;

function probe(overrides) {
  const env = { ...process.env };
  delete env.K_SERVICE;
  delete env.FUNCTIONS_EMULATOR;
  delete env.GOOGLE_APPLICATION_CREDENTIALS;
  delete env.GCP_PROJECT;
  delete env.GOOGLE_CLOUD_PROJECT;
  delete env.GCLOUD_PROJECT;
  delete env.OTEL_EXPORTER_OTLP_ENDPOINT;
  delete env.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT;
  Object.assign(env, overrides);
  const child = spawnSync(process.execPath, ["-e", probeSource], {
    encoding: "utf8",
    timeout: 300000,
    cwd: functionsRoot,
    env,
  });
  assert.equal(child.status, 0, child.stderr);
  return { ...JSON.parse(child.stdout), stderr: child.stderr };
}

test("telemetry stays disabled without K_SERVICE", () => {
  const result = probe({});
  assert.equal(result.enabled, false);
  assert.equal(result.error, null);
  assert.equal(result.delegate, null);
  assert.equal(result.sigterm, 0);
});

test("telemetry stays disabled in the Functions emulator", () => {
  const result = probe({ K_SERVICE: "telemetry-probe", FUNCTIONS_EMULATOR: "true" });
  assert.equal(result.enabled, false);
  assert.equal(result.error, null);
  assert.equal(result.delegate, null);
  assert.equal(result.sigterm, 0);
});

test("telemetry reports a startup failure without a project id", () => {
  const result = probe({ K_SERVICE: "telemetry-probe" });
  assert.equal(result.enabled, false);
  assert.match(result.error, /GCP_PROJECT or GOOGLE_CLOUD_PROJECT/);
  assert.match(result.stderr, /telemetry disabled/);
  assert.equal(result.delegate, null);
  assert.equal(result.sigterm, 0);
});

const correlationProbeSource = `
const telemetry = require(${JSON.stringify(telemetryPath)});
const { trace, context } = require(${JSON.stringify(apiPath)});
if (!telemetry.enabled) { process.stdout.write("NOT_ENABLED"); process.exit(0); }
const span = trace.getTracer("correlation-probe").startSpan("probe-span");
context.with(trace.setSpan(context.active(), span), () => {
  process.stdout.write(JSON.stringify({ severity: "INFO", message: "callable-verification" }) + "\\n");
  console.log(JSON.stringify({ severity: "INFO", message: "console-line" }));
});
setTimeout(() => process.exit(0), 50);
`;

test("stdout JSON written inside a span carries the trace and span id", () => {
  const child = spawnSync(process.execPath, ["-e", correlationProbeSource], {
    cwd: functionsRoot,
    encoding: "utf8",
    timeout: 300000,
    env: {
      PATH: process.env.PATH,
      HOME: process.env.HOME,
      K_SERVICE: "telemetry-probe",
      GCLOUD_PROJECT: "parentodo-probe",
    },
  });
  assert.equal(child.status, 0, child.stderr);
  assert.ok(
    !child.stdout.startsWith("NOT_ENABLED"),
    "telemetry must be enabled when K_SERVICE and GCLOUD_PROJECT are set",
  );
  const lines = child.stdout.trim().split("\n").filter(Boolean);
  const callable = lines.find((line) => line.includes("callable-verification"));
  assert.ok(callable, "the callable line must reach stdout");
  const parsed = JSON.parse(callable);
  assert.match(parsed["logging.googleapis.com/trace"], /^projects\/parentodo-probe\/traces\/[0-9a-f]{32}$/);
  assert.match(parsed["logging.googleapis.com/spanId"], /^[0-9a-f]{16}$/);
  const consoleLine = JSON.parse(lines.find((line) => line.includes("console-line")));
  assert.match(consoleLine["logging.googleapis.com/trace"], /^projects\/parentodo-probe\/traces\/[0-9a-f]{32}$/);
  assert.match(consoleLine["logging.googleapis.com/spanId"], /^[0-9a-f]{16}$/);
});
