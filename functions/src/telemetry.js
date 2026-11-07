"use strict";

const DEFAULT_SAMPLE_RATIO = 1;
const SHUTDOWN_TIMEOUT_MS = 2000;
const DEFAULT_OTLP_ENDPOINT = "https://telemetry.googleapis.com/v1/traces";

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

function authHeaders() {
  const { GoogleAuth } = require("google-auth-library");
  const auth = new GoogleAuth({ scopes: "https://www.googleapis.com/auth/cloud-platform" });
  return async () => {
    const client = await auth.getClient();
    const { token } = await client.getAccessToken();
    if (!token) {
      throw new Error("google-auth-library returned no access token");
    }
    return { Authorization: `Bearer ${token}` };
  };
}

function traceCorrelationFields(id, spanContext) {
  return {
    "logging.googleapis.com/trace": `projects/${id}/traces/${spanContext.traceId}`,
    "logging.googleapis.com/spanId": spanContext.spanId,
    "logging.googleapis.com/trace_sampled": (spanContext.traceFlags & 1) === 1,
  };
}

function activeSpanContext() {
  const { trace, context } = require("@opentelemetry/api");
  const span = trace.getSpan(context.active());
  return span && span.spanContext();
}

// Cloud Functions' own logger writes JSON straight to stdout and never goes through console, so the
// callable verification lines carried no trace id while our console lines did. Decorate stdout too.
function installStdoutCorrelation(id) {
  const original = process.stdout.write.bind(process.stdout);
  process.stdout.write = function (chunk, ...rest) {
    const spanContext = activeSpanContext();
    if (!spanContext || !spanContext.traceId || typeof chunk !== "string"
      || !chunk.trimStart().startsWith("{")) {
      return original(chunk, ...rest);
    }
    try {
      const parsed = JSON.parse(chunk);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)
        || "logging.googleapis.com/trace" in parsed) {
        return original(chunk, ...rest);
      }
      const suffix = chunk.endsWith("\n") ? "\n" : "";
      return original(
        JSON.stringify({ ...parsed, ...traceCorrelationFields(id, spanContext) }) + suffix,
        ...rest,
      );
    } catch (error) {
      return original(chunk, ...rest);
    }
  };
}

function installLogCorrelation(id) {
  const { trace, context } = require("@opentelemetry/api");
  for (const level of ["log", "info", "warn", "error", "debug"]) {
    const original = console[level];
    console[level] = function (...args) {
      const span = trace.getSpan(context.active());
      const spanContext = span && span.spanContext();
      if (!spanContext || !spanContext.traceId) {
        return original.apply(console, args);
      }
      const fields = {
        "logging.googleapis.com/trace": `projects/${id}/traces/${spanContext.traceId}`,
        "logging.googleapis.com/spanId": spanContext.spanId,
        "logging.googleapis.com/trace_sampled": (spanContext.traceFlags & 1) === 1,
      };
      const [first, ...rest] = args;
      if (typeof first === "string" && first.trimStart().startsWith("{")) {
        try {
          const parsed = JSON.parse(first);
          if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
            return original.call(console, JSON.stringify({ ...parsed, ...fields }), ...rest);
          }
        } catch (error) {
          return original.apply(console, args);
        }
      }
      return original.apply(console, args);
    };
  }
}

function start() {
  const { diag, DiagConsoleLogger, DiagLogLevel } = require("@opentelemetry/api");
  const { NodeTracerProvider } = require("@opentelemetry/sdk-trace-node");
  const { SimpleSpanProcessor, ParentBasedSampler, TraceIdRatioBasedSampler } = require("@opentelemetry/sdk-trace-base");
  const { resourceFromAttributes } = require("@opentelemetry/resources");
  const { registerInstrumentations } = require("@opentelemetry/instrumentation");
  const { HttpInstrumentation } = require("@opentelemetry/instrumentation-http");
  const { GrpcInstrumentation } = require("@opentelemetry/instrumentation-grpc");
  const { OTLPTraceExporter } = require("@opentelemetry/exporter-trace-otlp-proto");

  diag.setLogger(new DiagConsoleLogger(), DiagLogLevel.ERROR);

  // gRPC reaches telemetry.googleapis.com, but its first export on a cold instance
  // misses the export deadline; HTTP opens a fresh connection per export and landed
  // the first cold-start span.
  const exporter = new OTLPTraceExporter({
    url:
      process.env.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT ||
      process.env.OTEL_EXPORTER_OTLP_ENDPOINT ||
      DEFAULT_OTLP_ENDPOINT,
    headers: authHeaders(),
  });

  const id = projectId();
  const provider = new NodeTracerProvider({
    resource: resourceFromAttributes({
      "service.name": process.env.K_SERVICE,
      "gcp.project_id": id,
    }),
    sampler: new ParentBasedSampler({ root: new TraceIdRatioBasedSampler(sampleRatio()) }),
    spanProcessors: [new SimpleSpanProcessor(exporter)],
  });

  provider.register();
  registerInstrumentations({
    instrumentations: [new HttpInstrumentation(), new GrpcInstrumentation()],
  });
  installLogCorrelation(id);
  installStdoutCorrelation(id);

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
