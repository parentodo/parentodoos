"use strict";

const DEFAULT_SAMPLE_RATIO = 1;
const SHUTDOWN_TIMEOUT_MS = 2000;
const DEFAULT_OTLP_ENDPOINT = "https://telemetry.googleapis.com";

const shouldStart = Boolean(process.env.K_SERVICE) && process.env.FUNCTIONS_EMULATOR !== "true";

let enabled = false;
let failure = null;
let shutdown = async () => {};

function sampleRatio() {
  const raw = process.env.OTEL_TRACES_SAMPLER_ARG;
  const parsed = raw === undefined || raw === "" ? NaN : Number(raw);
  return Number.isFinite(parsed) ? Math.min(1, Math.max(0, parsed)) : DEFAULT_SAMPLE_RATIO;
}

function projectId() {
  const id = process.env.GCP_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || process.env.GCLOUD_PROJECT;
  if (!id) {
    throw new Error("Cloud Trace export requires GCP_PROJECT or GOOGLE_CLOUD_PROJECT");
  }
  return id;
}

function channelCredentials() {
  const grpc = require("@grpc/grpc-js");
  const { GoogleAuth } = require("google-auth-library");
  const auth = new GoogleAuth({ scopes: "https://www.googleapis.com/auth/cloud-platform" });
  return grpc.credentials.combineChannelCredentials(
    grpc.credentials.createSsl(),
    grpc.credentials.createFromGoogleCredential({
      getRequestHeaders: async (url) => {
        const client = await auth.getClient();
        return Object.fromEntries((await client.getRequestHeaders(url)).entries());
      },
    })
  );
}

function start() {
  const { diag, DiagConsoleLogger, DiagLogLevel } = require("@opentelemetry/api");
  const { NodeTracerProvider } = require("@opentelemetry/sdk-trace-node");
  const { SimpleSpanProcessor, ParentBasedSampler, TraceIdRatioBasedSampler } = require("@opentelemetry/sdk-trace-base");
  const { resourceFromAttributes } = require("@opentelemetry/resources");
  const { registerInstrumentations } = require("@opentelemetry/instrumentation");
  const { HttpInstrumentation } = require("@opentelemetry/instrumentation-http");
  const { GrpcInstrumentation } = require("@opentelemetry/instrumentation-grpc");
  const { OTLPTraceExporter } = require("@opentelemetry/exporter-trace-otlp-grpc");

  diag.setLogger(new DiagConsoleLogger(), DiagLogLevel.ERROR);

  const exporter = new OTLPTraceExporter({
    url:
      process.env.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT ||
      process.env.OTEL_EXPORTER_OTLP_ENDPOINT ||
      DEFAULT_OTLP_ENDPOINT,
    credentials: channelCredentials(),
  });

  const provider = new NodeTracerProvider({
    resource: resourceFromAttributes({
      "service.name": process.env.K_SERVICE,
      "gcp.project_id": projectId(),
    }),
    sampler: new ParentBasedSampler({ root: new TraceIdRatioBasedSampler(sampleRatio()) }),
    spanProcessors: [new SimpleSpanProcessor(exporter)],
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
    shutdown().catch((error) => {
      failure = error instanceof Error ? error.message : String(error);
      console.error("telemetry shutdown failed:", error);
    });
  });
}

if (shouldStart) {
  try {
    start();
  } catch (error) {
    failure = error instanceof Error ? error.message : String(error);
    console.error("telemetry disabled:", error);
  }
}

module.exports = {
  enabled,
  get error() {
    return failure;
  },
  shutdown,
};
