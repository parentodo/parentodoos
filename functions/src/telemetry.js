"use strict";

const DEFAULT_SAMPLE_RATIO = 1;
const SHUTDOWN_TIMEOUT_MS = 2000;

const shouldStart = Boolean(process.env.K_SERVICE) && process.env.FUNCTIONS_EMULATOR !== "true";

let enabled = false;
let shutdown = async () => {};

function sampleRatio() {
  const raw = process.env.OTEL_TRACES_SAMPLER_ARG;
  const parsed = raw === undefined || raw === "" ? NaN : Number(raw);
  return Number.isFinite(parsed) ? Math.min(1, Math.max(0, parsed)) : DEFAULT_SAMPLE_RATIO;
}

function start() {
  const { NodeTracerProvider } = require("@opentelemetry/sdk-trace-node");
  const { BatchSpanProcessor, ParentBasedSampler, TraceIdRatioBasedSampler } = require("@opentelemetry/sdk-trace-base");
  const { resourceFromAttributes } = require("@opentelemetry/resources");
  const { registerInstrumentations } = require("@opentelemetry/instrumentation");
  const { HttpInstrumentation } = require("@opentelemetry/instrumentation-http");
  const { GrpcInstrumentation } = require("@opentelemetry/instrumentation-grpc");
  const { TraceExporter } = require("@google-cloud/opentelemetry-cloud-trace-exporter");

  const provider = new NodeTracerProvider({
    resource: resourceFromAttributes({ "service.name": process.env.K_SERVICE }),
    sampler: new ParentBasedSampler({ root: new TraceIdRatioBasedSampler(sampleRatio()) }),
    spanProcessors: [new BatchSpanProcessor(new TraceExporter())],
  });

  provider.register();
  registerInstrumentations({
    instrumentations: [new HttpInstrumentation(), new GrpcInstrumentation()],
  });

  enabled = true;
  shutdown = () =>
    Promise.race([
      provider.shutdown(),
      new Promise((resolve) => setTimeout(resolve, SHUTDOWN_TIMEOUT_MS).unref()),
    ]);
  process.once("SIGTERM", () => {
    shutdown().catch(() => {});
  });
}

if (shouldStart) {
  try {
    start();
  } catch (error) {
    enabled = false;
    console.warn("telemetry disabled: " + (error && error.message ? error.message : String(error)));
  }
}

module.exports = { enabled, shutdown };
