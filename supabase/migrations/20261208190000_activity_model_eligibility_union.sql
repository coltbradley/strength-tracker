-- ST-139 (audit C-3): v_activity_model_eligibility without the OR join.
--
-- The view paired each counted activity with its copies through
--   join activities m on m.user_id = c.user_id and (m.id = c.id or m.duplicate_of = c.id)
-- An OR of two equalities cannot be hashed or merged, so the only plan is a
-- nested loop. With table statistics the planner keeps that loop small; without
-- them (a freshly bulk-loaded table, as after the first Garmin backfill and
-- before autoanalyze runs) it scanned every activity once per activity: on 700
-- activities v_endurance_session_load, v_training_gaps and
-- v_weekly_session_load, which all read this view, took about 3.2 s instead of
-- 18 ms (docs/audits/2026-12-08-full-audit/C-database.md, C-3).
--
-- The two halves of the OR are disjoint (activities_check: duplicate_of <> id),
-- so they are written as a UNION ALL: the activity's own row, then every row
-- that names it as duplicate_of. The second half is an equality probe of
-- activities_duplicate_of_user_id_fk_idx, cheap with or without statistics.
-- Same rows as before: every copy counts, discarded copies included (the
-- 20261207020100 rule: "they are still copies of the same run"; whether they
-- should is ST-185, not this change). scripts/view-perf.test.mjs compares this
-- definition with the old one on the perf dataset, which has duplicates,
-- discarded duplicates and mixed origins.
--
-- Started from pg_get_viewdef of the replayed chain. Same columns, names and
-- types, so dependent views (v_endurance_session_load and the listening views)
-- are untouched; security_invoker as before, and the view's comment is kept.
create or replace view v_activity_model_eligibility with (security_invoker = true) as
select
  c.id      as activity_id,
  c.user_id,
  bool_and(origin_model_eligible(c.user_id, m.origin)) as model_eligible,
  array_agg(distinct m.origin order by m.origin)      as origins,
  string_agg(distinct p.attribution, ', '::text order by p.attribution) as attribution
from v_live_activities c
cross join lateral (
  select c.origin
  union all
  select d.origin
    from activities d
   where d.duplicate_of = c.id and d.user_id = c.user_id
) m
left join data_origin_policy p on p.origin = m.origin
group by c.id, c.user_id;
