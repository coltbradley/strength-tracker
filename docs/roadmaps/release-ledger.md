# Release ledger

Current implementation reconciliation, 2026-10-03: use the
[issue register](issue-register.md) and
[remediation plan](../superpowers/plans/2026-10-03-feedback-remediation.md)
before treating a dated open/fixed label below as current. Every row here maps
to canonical consequences in the source index. A-74, A-98 and A-120 have
source-present fixes; delivery/phone acceptance is still separate. Partial
findings remain split so one fixed boundary cannot close an unfixed one.

Historical stop-release and Phase 0 receipts are retained here. The canonical
register owns current implementation reconciliation; required release acceptance
must still be recorded with its dated proof here. Do not scatter current status
in `docs/plan.md` or old implementation plans.

Version D implementation evidence (merged to `main`) is in the [2026-10-01 local verification report](../superpowers/archive/plans/2026-10-01-version-d-local-verification.md). It is not a deployment receipt or a closure of the production-proof rows below. Recovery of the old failed phone records is waived, while new-data phone and exact UUID acceptance remain unperformed.

Phase 0 engineering merged 2026-09-21 (PR #8). Phase 1 Slices 1 and 2
merged 2026-09-21 (PR #10) and 2026-09-24 (PR #12), along with early Phase 2
plan-write and session-integrity work.

Reconciled 2026-09-24 against `main` at `4da2c7d` and the live project.
A-92 and A-107 closed with tests. A-02 closed the same day once its
production proof existed. A-137 and A-138 were checked in production and
their proof is still missing. Later the same day A-135 (served-SHA
readback), A-91 (zero-row close) and A-84 (atomic plan replacement) were fixed
with tests; see `docs/superpowers/archive/plans/2026-09-24-a135-a91-a84-release-and-record.md`. A-90 and A-148 followed with tests (with A-06 and A-204, which
are not ledger rows); see `docs/superpowers/archive/plans/2026-09-24-phase-2-record-safety.md`. A-143 followed the same day,
with A-203, A-04, A-05 and A-13 (not ledger rows). A-137 and A-138 are deferred to Phase 5 and
no longer block Phase 1's gate. 2026-10-01: the gateway fault behind A-137
and A-138 (INFRA-1, EDGE-1: push-alerts deployed with JWT verification on, so
the cron sweep was rejected) is fixed in code and in the deploy workflow. Live
proof is still pending and neither row is closed: it needs `SWEEP_SECRET`, the
Vault rows and a read of `net._http_response`.

States: `open` · `fixed with test` · `needs live proof` · `not reproducible`.
A finding is not closed because the audit is old. Close only with a regression
test and the evidence layer the roadmap names.

| ID    | Boundary                        | Owner       | State            | Regression test                                                                           | Production proof                                  | Rollback                                 |
| ----- | ------------------------------- | ----------- | ---------------- | ----------------------------------------------------------------------------------------- | ------------------------------------------------- | ---------------------------------------- |
| A-01  | MCP tunnel readiness            | Engineering | fixed with test  | scripts/strength-mcp-relay.test.mjs                                                       | —                                                 | —                                        |
| A-02  | Coach allowlist | Colt | fixed with test | supabase/functions/coach/lib/allowlist.test.ts | COACH_ALLOWED_USERS set to Valentine only and coach redeployed as v23 (2026-09-24); a real admitted turn not yet observed | Unset the secret and redeploy coach (coach returns 503) |
| A-03  | Cross-user parent refs          | Engineering | fixed with test  | scripts/validate-db.mjs parent FK check                                                   | —                                                 | —                                        |
| A-07  | Coach quota reservation         | Engineering | fixed with test  | scripts/validate-db.mjs reserve checks                                                    | —                                                 | —                                        |
| A-24  | PWA env validation              | Engineering | fixed with test  | scripts/check-pwa-env.test.mjs · pwa/src/lib/supabaseEnv.test.ts                          | —                                                 | Revert the checker step and assertProductionSupabaseEnv |
| A-25  | Backend deploy skipped          | Engineering | fixed with test  | scripts/check-deploy-contract.test.mjs                                                    | —                                                 | Restore skip-success gate (do not)       |
| A-26  | CI coach tests                  | Engineering | fixed with test  | .github/workflows/ci.yml `deno test` in supabase/functions/coach                          | —                                                 | Revert the CI step                       |
| A-49  | NaN rejection                   | Engineering | fixed with test  | NaN check                                                                                 | —                                                 | —                                        |
| A-69  | Push SSRF                       | Engineering | fixed with test  | endpoint.test.ts                                                                          | —                                                 | —                                        |
| A-74  | Endurance checkpoint history    | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-75  | Endurance pagination            | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-76  | Invalid provider payload        | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-84  | Training-plan replacement | Engineering | fixed with test | scripts/validate-db.mjs replace_training_plan checks (atomic replace, whole rollback on a bad phase, confirm_change gate, service role only) | Migration 20260924190000 applied by run 36046324530; production grants: service_role only (2026-09-24) | Forward-only migration; revert training_plan.ts to the multi-request write |
| A-90  | Prefetch auth attribution | Engineering | fixed with test | pwa/src/lib/outbox.test.ts "holds a write queued while NO identity was known, even after one arrives (A-90)" and "stamps the device's persisted owner when live identity is not known yet (A-90)" | — | Revert outbox.ts stamping; legacy items were never affected |
| A-91  | Session close zero-row | Engineering | fixed with test | pwa/src/lib/outbox.test.ts "keeps a session close that matched no row visible and retryable (A-91)" | — | Revert the .select("id").single() in sync.ts |
| A-92  | Prescription edit adherence | Engineering | fixed with test | scripts/validate-db.mjs "logged prescriptions cannot be rewritten or removed after a session ends" | Migrations through 20260924052445 applied (2026-09-24) | Forward-only migration |
| A-94  | Health prompt responded_at      | Engineering | open             | —                                                                                         | —                                                 | Phase 1+ ; do not stamp from this plan   |
| A-98  | Export completeness             | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-99  | Readiness second device         | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-107 | Log before outbox commit | Engineering | fixed with test | pwa/src/screens/Session.focus.test.tsx "keeps an ordinary set editable when its local queue write fails" | — | Revert Session.tsx LOG ordering |
| A-134 | Deploy after failed CI | Engineering | open | scripts/check-deploy-contract.test.mjs "ST-66: the supabase job runs every backend check before link, db push and any function deploy" and the ST-66 fail-closed tests | — (deploy.yml gates its own pushes since ST-66; the Supabase GitHub integration still applies migrations and config.toml functions ungated, owner decision in docs/deploy.md) | Remove the backend check steps from deploy.yml |
| A-135 | Production verify/rollback | Engineering | fixed with test | scripts/check-deploy-contract.test.mjs served-SHA assertions; docs/deploy.md Rollback | Run 36046324530 receipt: served_sha=bc203a0… equals sha (2026-09-24) | Remove the build.json poll from the smoke step |
| A-136 | MCP health probe | Engineering | fixed with test | supabase/functions/mcp-server/lib/health.test.ts | /health returned ok 2026-09-24 18:36Z; body carries no version | Revert health.ts |
| A-137 | Alert-sweep scheduler | Engineering | needs live proof | docs/deploy.md "Is the sweep alive?" | No SWEEP_SECRET in `supabase secrets list` on 2026-09-24; cron.job / cron.job_run_details not yet read | — |
| A-138 | Alert-sweep operator alert | Engineering | needs live proof | docs/deploy.md "Is the sweep alive?" | No SWEEP_SECRET in `supabase secrets list` on 2026-09-24; cron.job / cron.job_run_details not yet read | — |
| A-139 | PWA endurance-sync URL          | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-140 | Endurance sync scheduler        | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-141 | Endurance connect/revoke        | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-143 | Online outbox retry | Engineering | fixed with test | pwa/src/lib/outbox.test.ts "retries a transient failure on its own while the app stays open and online (A-143)"; outbox.visibility.test.ts | — | Remove the retry timer in outbox.ts |
| A-148 | Held outbox disclosure | Engineering | fixed with test | pwa/src/components/OutboxSheet.test.tsx "counts another account's held writes without showing what they are (A-148)"; pwa/src/lib/export.queue.test.ts | — | Restore the held QueueList and export rows |
| A-149 | Legacy MCP_SECRET               | Engineering | fixed with test  | protocol.test.ts (legacy 401)                                                             | —                                                 | —                                        |
| A-150 | Fabricated assistant history    | Engineering | fixed with test  | thread.test.ts                                                                            | —                                                 | —                                        |
| A-151 | Caller-controlled confirm flags | Engineering | fixed with test  | ephemeral.test.ts                                                                         | —                                                 | —                                        |
| A-152 | Unescaped user text into coach  | Engineering | fixed with test  | thread.test.ts / coach.ts wrap test                                                       | —                                                 | —                                        |
| A-156 | Push subscription fanout        | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-157 | Endurance backfill window       | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-158 | Persisted-session project mix   | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-159 | Endurance credentials cleartext | Engineering | fixed with test  | validate-db encrypt check                                                                 | —                                                 | —                                        |
| A-95  | Prompt engine unwired           | Engineering | open             | —                                                                                         | —                                                 | —                                        |
| A-96  | Check-in redesign               | Engineering | fixed with test  | pwa/src/components/CheckInSheet.render.test.tsx                                           | —                                                 | Revert CheckInSheet redesign             |
| A-97  | Check-in history                | Engineering | fixed with test  | pwa/src/lib/checkinWeek.test.ts · pwa/src/screens/History.tsx (`CheckinWeek`)             | —                                                 | Remove CheckinWeek from History          |
| A-105 | Session skips record            | Engineering | fixed with test  | pwa/src/lib/skips.test.ts · pwa/src/screens/End.test.tsx                                  | —                                                 | Soft-delete unused; rows are append-only |
| A-119 | Coach-observation loop          | Engineering | fixed with test  | supabase/functions/mcp-server/tools/coach_observations.test.ts · pwa/src/lib/data.test.ts | —                                                 | Owner DELETE on coach_observations       |
| A-120 | Notes into memory extract       | Engineering | open             | —                                                                                         | —                                                 | —                                        |
