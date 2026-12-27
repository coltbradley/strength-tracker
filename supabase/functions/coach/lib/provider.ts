// The one place the coach builds its Anthropic client, and what an error from
// that client may say to Sentry.
import Anthropic from "@anthropic-ai/sdk";

/**
 * `openTelemetry: false` on purpose. The SDK (0.134 and later) writes spans to
 * whatever global OpenTelemetry tracer it finds and adds trace headers to its
 * requests, and `Sentry.init()` in ../sentry.ts registers exactly such a tracer.
 * Those spans go nowhere only while Sentry has no trace sample rate. Nothing
 * about a turn may hang on that setting, so the SDK's tracing is off.
 */
export function anthropicClient(apiKey: string): Anthropic {
  return new Anthropic({ apiKey, openTelemetry: false });
}

const ERROR_TYPE = /^[a-z][a-z_]{0,63}$/;

/**
 * An error to hand to `captureError`. Errors from the SDK keep their class
 * name, HTTP status, API error type and stack, and lose their text: the API
 * wrote it, it can quote the request, and SDK 1.x puts it in the message
 * without the quotes that sentry.ts's scrub looks for. The coach's own log line
 * keeps the full message. Any other error passes through unchanged.
 */
export function reportableError(err: unknown): unknown {
  if (!(err instanceof Anthropic.AnthropicError)) return err;
  const parts: string[] = [];
  if (err instanceof Anthropic.APIError) {
    if (typeof err.status === "number") parts.push(String(err.status));
    if (typeof err.type === "string" && ERROR_TYPE.test(err.type)) parts.push(err.type);
  }
  const out = new Error(`Anthropic SDK: ${parts.join(" ") || "no status"}`);
  out.name = err.constructor.name;
  out.stack = err.stack;
  return out;
}
