import type { SupabaseClient } from "@supabase/supabase-js";

type Db = SupabaseClient;
type DbError = { code?: string; message?: string };
type RevocationJob = {
  id: string;
  subscription_id: string;
  user_id: string;
  provider_status: 404 | 410;
};

export interface RevocationLog {
  (event: string, fields: Record<string, unknown>): void;
}

/** Persist the provider's expired-endpoint answer without storing its URL. */
export async function queueExpiredSubscriptionRevocation(
  db: Db,
  job: { subscriptionId: string; userId: string; status: 404 | 410 },
): Promise<string> {
  const { data, error } = await db.rpc("queue_push_subscription_revocation", {
    p_subscription_id: job.subscriptionId,
    p_user_id: job.userId,
    p_provider_status: job.status,
  });
  if (error) {
    throw new Error(
      `revocation queue failed (${(error as DbError).code ?? "unknown"})`,
    );
  }
  if (typeof data !== "string") {
    throw new Error("revocation queue returned no job id");
  }
  return data;
}

/** Retry a bounded number of durable revocation jobs, before selecting endpoints. */
export async function retryPendingSubscriptionRevocations(
  db: Db,
  log: RevocationLog,
  userId?: string,
): Promise<{ resolved: number; pending: number }> {
  let query = db.from("push_subscription_revocations")
    .select("id,subscription_id,user_id,provider_status");
  if (userId) query = query.eq("user_id", userId);
  const { data, error } = await query.order("created_at", { ascending: true })
    .limit(100);
  if (error) {
    throw new Error(
      `revocation queue read failed (${(error as DbError).code ?? "unknown"})`,
    );
  }

  let resolved = 0;
  let pending = 0;
  for (const job of (data ?? []) as RevocationJob[]) {
    const { data: result, error: retryError } = await db.rpc(
      "retry_push_subscription_revocation",
      { p_job_id: job.id },
    );
    if (retryError) {
      pending++;
      log("push_revoke_retry_failed", {
        user_id: job.user_id,
        subscription_id: job.subscription_id,
        provider_status: job.provider_status,
        code: (retryError as DbError).code ?? "unknown",
      });
    } else if (result === "resolved" || result === "missing") {
      resolved++;
    } else {
      pending++;
      log("push_revoke_retry_pending", {
        user_id: job.user_id,
        subscription_id: job.subscription_id,
        provider_status: job.provider_status,
      });
    }
  }
  return { resolved, pending };
}

/** The unresolved IDs must never be sent to again while revocation retries. */
export async function pendingRevocationSubscriptionIds(
  db: Db,
  userId: string,
): Promise<Set<string>> {
  const { data, error } = await db.from("push_subscription_revocations")
    .select("subscription_id")
    .eq("user_id", userId);
  if (error) {
    throw new Error(
      `revocation exclusion read failed (${
        (error as DbError).code ?? "unknown"
      })`,
    );
  }
  return new Set(
    ((data ?? []) as { subscription_id: string }[]).map((row) =>
      row.subscription_id
    ),
  );
}
