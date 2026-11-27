// A node:test reporter for the red-fixture proof (scripts/verify/lib/red-proof.js): one JSON line per test that
// passed or failed, with its skip and todo marks, so the proof reads a result and never a line of TAP text.
export default async function* testEvents(source) {
  for await (const event of source) {
    if (event.type !== "test:pass" && event.type !== "test:fail") continue;
    const { name, nesting, skip, todo, details } = event.data;
    const error = details && details.error ? String(details.error.cause || details.error.message || details.error).split("\n")[0] : undefined;
    yield JSON.stringify({ type: event.type, name, nesting, skip, todo, error }) + "\n";
  }
}
