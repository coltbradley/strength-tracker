-- v_checkin_buckets read each bucket's tags with a correlated subquery over
-- v_checkins_local, so every bucket re-read ALL of the owner's check-ins and
-- recomputed app_tz() and the local date and bucket for each one: quadratic
-- in the number of check-ins. On the performance budget's dataset (1,644
-- check-ins, about three years at one and a half a day) one user's read took
-- 74 s in PGlite. MCP get_checkin_buckets and the PWA's check-in history read
-- this view.
--
-- Same columns, same types, same rows: the counts and energy stats are one
-- grouped pass, the tags another grouped pass over the unnested tags, joined
-- on the group key. A bucket with no tags gets '{}' exactly as the coalesce
-- gave it before. Both passes read v_checkins_local directly (no CTE), so a
-- user_id filter, or RLS, is pushed into each. scripts/view-perf.test.mjs
-- checks this definition against the old one row for row.
create or replace view public.v_checkin_buckets with (security_invoker = true) as
select g.user_id,
       g.local_date,
       g.bucket,
       g.checkins,
       g.energy_n,
       g.energy_mean,
       g.energy_min,
       g.energy_max,
       coalesce(tg.tags, '{}'::text[]) as tags
from (
  select l.user_id,
         l.local_date,
         l.bucket,
         count(*)::integer as checkins,
         count(l.energy)::integer as energy_n,
         round(avg(l.energy), 2) as energy_mean,
         min(l.energy)::integer as energy_min,
         max(l.energy)::integer as energy_max
  from public.v_checkins_local l
  group by l.user_id, l.local_date, l.bucket
) g
left join (
  select l.user_id,
         l.local_date,
         l.bucket,
         array_agg(distinct t.t order by t.t) as tags
  from public.v_checkins_local l
  cross join lateral unnest(l.tags) t(t)
  group by l.user_id, l.local_date, l.bucket
) tg on tg.user_id = g.user_id and tg.local_date = g.local_date and tg.bucket = g.bucket;
