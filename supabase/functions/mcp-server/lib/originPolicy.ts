// Which data origins may reach the model, for THIS caller (20261207020000).
//
// The rule lives in SQL, `origin_model_eligible(user, origin)`: the athlete's
// override, else the deployment policy, else false. This asks it rather than
// restating it, once per distinct origin a read actually returned (there are
// five), so a policy change in the database is the only change needed.
//
// The service role bypasses RLS and has no auth.uid(), so the user is always
// db.ownerId, never inferred. Anything uncertain (an error, a null) is NOT
// eligible: withholding a number is recoverable, leaking one is not.
import type { Db } from "./db.ts";

export interface OriginVerdict {
  eligible: boolean;
  attribution: string;
}

export async function originVerdicts(
  db: Db,
  origins: Iterable<string>,
): Promise<Map<string, OriginVerdict>> {
  const distinct = [...new Set([...origins].filter((o) => typeof o === "string" && o.length > 0))];
  const out = new Map<string, OriginVerdict>();
  if (distinct.length === 0) return out;
  const { data: policy } = await db.client
    .from("data_origin_policy")
    .select("origin, attribution")
    .in("origin", distinct);
  const attribution = new Map<string, string>();
  for (const p of (policy ?? []) as { origin: string; attribution: string }[]) {
    attribution.set(p.origin, p.attribution);
  }
  await Promise.all(distinct.map(async (origin) => {
    const { data, error } = await db.client.rpc("origin_model_eligible", {
      p_user: db.ownerId,
      p_origin: origin,
    });
    out.set(origin, {
      eligible: !error && data === true,
      attribution: attribution.get(origin) ?? origin,
    });
  }));
  return out;
}

/** The sentence a client shows when rows were held back. */
export function withheldNote(n: number): string | undefined {
  if (n === 0) return undefined;
  return `${n} record${n === 1 ? " was" : "s were"} withheld: their data source is not ` +
    "cleared to reach the model (data_origin_policy). They still count in the app.";
}
