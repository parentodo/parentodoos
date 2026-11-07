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
    timeout: 20000,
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
