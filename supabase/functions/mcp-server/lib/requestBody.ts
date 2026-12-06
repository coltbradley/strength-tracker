/** MCP JSON-RPC request ceiling. Other callers may pass their own budget. */
export const MCP_MAX_REQUEST_BODY_BYTES = 24 * 1024 * 1024;

export class RequestBodyError extends Error {
  constructor(readonly status: 400 | 413, message: string) {
    super(message);
    this.name = "RequestBodyError";
  }
}

/** Read JSON while enforcing the limit against bytes actually received. */
export async function readBoundedJson(
  request: Request,
  maxBytes: number,
): Promise<unknown> {
  if (!Number.isSafeInteger(maxBytes) || maxBytes < 0) {
    throw new RangeError("maxBytes must be a non-negative safe integer");
  }

  if (!request.body) throw new RequestBodyError(400, "Invalid JSON body");
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      // Cancellation is best-effort. A stream source may reject cancel(), but
      // that must not replace the size error the caller needs to report.
      try {
        await reader.cancel();
      } catch {
        // The stream is already over budget; preserve the 413 result.
      }
      throw new RequestBodyError(413, "Request body is too large");
    }
    chunks.push(value);
  }

  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  } catch {
    throw new RequestBodyError(400, "Invalid JSON body");
  }
}
