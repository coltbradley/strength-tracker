-- BE-043 (ST-38): a retried submit_feedback must not file the report twice.
--
-- submit_feedback inserted a server-generated row on every call. A client that
-- retried after an ambiguous failure (a timeout, or a connection dropped after
-- the commit) filed the same report twice. The tool now takes an optional
-- operation_id, the same retry key upsert_program and repeat_planned_workout
-- take. A replay with the same key returns the first row's id, and a key reused
-- for a different report is refused, so separate reports are never merged.
-- Spec: docs/superpowers/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md.
--
-- Unique per OWNER, not globally: two people who send the same UUID file two
-- rows, and neither learns the other's key exists. This is a full constraint,
-- not a partial index, so PostgREST conflicts can name it. Postgres treats
-- NULLs as distinct by default, so the keyless rows (the PWA's bug reports, and
-- every MCP report filed without a key) never collide.
--
-- Nullable with no default: PostgREST's NULL-fill of a missing key equals the
-- default, so the PWA outbox row is unchanged. The MCP row builder still emits
-- the column on every row (AGENTS.md, bulk inserts).
--
-- Sync: feedback is in sync.never_sync ("bug reports read by the maintainer,
-- not the app", 20261208010000_sync_changelog.sql). No stream returns it, so
-- this column changes no stream's shape and there is no sync.stream_changed.
-- RLS: unchanged. The owner-only select, insert and update policies cover the
-- new column, and there is still no delete policy.
alter table public.feedback
  add column operation_id uuid;

alter table public.feedback
  add constraint feedback_operation_unique unique (user_id, operation_id);

comment on column public.feedback.operation_id is
  'Client retry key from submit_feedback (BE-043). Unique per user_id; NULL for reports filed without one.';
