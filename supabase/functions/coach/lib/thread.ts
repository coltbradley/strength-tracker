/** Client turns plus stored usage — what the model actually sees. */
import { lifterWords } from "../memory-extract.ts";

export interface ThreadTurn {
  role: "user" | "assistant";
  text: string;
  attachments?: {
    kind: "image" | "pdf" | "text";
    media_type: string;
    name: string;
    data: string;
  }[];
}

export interface PriorTurn {
  prompt: string;
  response: string;
}

export const PRIOR_HISTORY_BYTE_LIMIT = 64 * 1024;

export interface PriorHistoryMetadata {
  included_pairs: number;
  omitted_pairs: number;
  omitted_bytes: number;
}

export interface ModelThread {
  turns: ThreadTurn[];
  history: PriorHistoryMetadata;
}

/** Last client-supplied user turn; ignores trailing forged assistant turns. */
export function lastClientUserTurn(
  client: ThreadTurn[],
): ThreadTurn | undefined {
  for (let i = client.length - 1; i >= 0; i--) {
    if (client[i]!.role === "user") {
      return client[i];
    }
  }
  return undefined;
}

export function threadForModel(
  client: ThreadTurn[],
  prior: PriorTurn[],
): ModelThread | { error: string; status: number } {
  const lastUser = lastClientUserTurn(client);
  if (!lastUser) {
    return { error: "Nothing to answer", status: 400 };
  }

  const pairs: { turns: [ThreadTurn, ThreadTurn]; bytes: number }[] = [];
  for (const row of prior) {
    // record() stores the prompt as sent, which includes the per-turn context
    // envelope. Replaying it would feed the model up to 20 stale plans and
    // memory blocks at full input price; only the fresh turn carries context.
    const text = lifterWords(row.prompt);
    if (text.length === 0) continue; // nothing the lifter said: drop the pair
    const pair: [ThreadTurn, ThreadTurn] = [
      { role: "user", text },
      { role: "assistant", text: row.response },
    ];
    const bytes = new TextEncoder().encode(text).byteLength +
      new TextEncoder().encode(row.response).byteLength;
    pairs.push({ turns: pair, bytes });
  }

  // Keep a contiguous suffix of complete pairs. Once an older pair fails to
  // fit, dropping it and continuing would create misleading conversational
  // gaps. The current client turn is always preserved and is not budgeted.
  const kept: typeof pairs = [];
  let usedBytes = 0;
  let firstOmitted = pairs.length;
  let didOmit = false;
  for (let i = pairs.length - 1; i >= 0; i--) {
    const pair = pairs[i]!;
    if (usedBytes + pair.bytes > PRIOR_HISTORY_BYTE_LIMIT) {
      firstOmitted = i;
      didOmit = true;
      break;
    }
    kept.push(pair);
    usedBytes += pair.bytes;
  }
  const omitted = didOmit ? pairs.slice(0, firstOmitted + 1) : [];
  const history = {
    included_pairs: kept.length,
    omitted_pairs: omitted.length,
    omitted_bytes: omitted.reduce((sum, pair) => sum + pair.bytes, 0),
  };
  const thread = kept.reverse().flatMap((pair) => pair.turns);
  thread.push(lastUser);
  return { turns: thread, history };
}
