// Accept-and-ignore for the context envelope older PWAs still send.
//
// Until ST-88 step 9 the PWA built the coach's context block and prepended it
// to the latest user turn as a JSON line with `source: "app_current_context"`
// (older still: a <current_context> element). The server builds that block
// itself now (context.ts), so a client copy is dropped on arrival: it would be
// stale, it is whatever the client chose to send, and record() would store it
// as words the lifter typed. Delete this once no client sends the envelope.

import { lifterWords } from "../memory-extract.ts";

/** The turn without a leading client context envelope; untouched otherwise. */
export function stripLegacyContext(text: string): string {
  const words = lifterWords(text);
  return words === text.trim() ? text : words;
}
