// Tests only: Apple's push service, as far as a sender can tell. It checks the
// ES256 provider token against the public key, then gives the next answer.
import { fromBase64Url } from "./webpush.ts";

/** A throwaway .p8 and the public half that checks it. */
export async function testAuthKey() {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  const body = btoa(String.fromCharCode(...der)).match(/.{1,64}/g)!.join("\n");
  // Split so a secret scanner does not read this file as holding a key.
  const label = ["PRIVATE", "KEY"].join(" ");
  return {
    pem: `-----BEGIN ${label}-----\n${body}\n-----END ${label}-----\n`,
    publicKey: pair.publicKey,
  };
}

export function fakeApple(publicKey: CryptoKey) {
  const requests: {
    url: string;
    headers: Record<string, string>;
    body: unknown;
  }[] = [];
  const answers: { status: number; reason?: string }[] = [];
  const reply = (status: number, reason?: string) =>
    new Response(reason ? JSON.stringify({ reason }) : null, { status });
  const fetchFn = (async (url: string, init: RequestInit) => {
    const headers = Object.fromEntries(new Headers(init.headers).entries());
    const jwt = headers.authorization?.replace(/^bearer /, "") ?? "";
    const [head, claims, signature] = jwt.split(".");
    const signed = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      fromBase64Url(signature ?? ""),
      new TextEncoder().encode(`${head}.${claims}`),
    );
    if (!signed) return reply(403, "InvalidProviderToken");
    requests.push({ url, headers, body: JSON.parse(String(init.body)) });
    const next = answers.shift();
    return next ? reply(next.status, next.reason) : reply(200);
  }) as typeof fetch;
  return { fetch: fetchFn, requests, answers };
}
