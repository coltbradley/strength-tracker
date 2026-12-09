-- coach_enabled(uuid) is no longer executable by anon (ST-55, register
-- BE-100, audit A-48). Branch: fix/coach-allowlist-anon-grant. Spec:
-- docs/superpowers/plans/2026-12-09-coach-allowlist-and-grant.md, part 2.
--
-- 20260907020000 meant to keep anon out with `revoke execute ... from anon`.
-- That removes only the explicit grant Supabase's default privileges add.
-- Postgres also grants EXECUTE on every new function to PUBLIC, every role
-- inherits PUBLIC, and so anon could still call it: on the replayed chain the
-- ACL was {=X/postgres,postgres=X/postgres,authenticated=X/postgres} and
-- has_function_privilege('anon', ...) was true. Same trap and same fix as
-- purge_expired_mcp_tokens (20260905030000).
--
-- Low consequence, which is why it waited: the function is SECURITY INVOKER
-- and reads coach_access through RLS, whose only policy is `to authenticated`,
-- so an anonymous caller learned the default `true` for any id and nothing
-- real. It was still an endpoint with no legitimate anonymous caller.
--
-- Who keeps it. Nothing in the PWA, the native apps or an Edge Function calls
-- coach_enabled today: the PWA and the coach function read coach_access
-- directly. It exists so psql and any signed-in reader spell "no row means on"
-- the same way, and scripts/view-perf.mjs times it as authenticated. So
-- authenticated and service_role keep EXECUTE, granted explicitly: with PUBLIC
-- gone, a role that only had it through PUBLIC would otherwise lose it.
--
-- Production was not checked from this branch (no production credentials).
-- The plan above carries the read-only query to run before and after.

revoke execute on function public.coach_enabled(uuid) from public, anon;
grant execute on function public.coach_enabled(uuid) to authenticated, service_role;
