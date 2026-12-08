-- ST-139: v_activity_descent's windows partition by the athlete as well.
--
-- Found by the December data now in scripts/view-perf.mjs: read for one
-- athlete by the service role (user_id = ..., no activity_id), the view
-- smoothed EVERY athlete's altitude samples and filtered afterwards, three
-- times the cost of the same read through RLS (GitHub's runner, PGlite: 2.0 s
-- against 0.7 s). A filter can move below a window function only on a column
-- every window partitions by, and these partitioned by activity_id alone.
--
-- Adding user_id to both partitions changes no row: an activity has exactly
-- one owner (activity_streams' foreign key is (activity_id, user_id)), so the
-- partitions are the same sets of samples. The MCP endurance tool, which reads
-- one activity (activity_id and user_id), was already fast and is unchanged.
-- scripts/view-perf.test.mjs compares this definition with the old one.
--
-- Started from pg_get_viewdef of the replayed chain (the view is from
-- 20261207020200). Same columns, names and types; security_invoker as before.
create or replace view v_activity_descent with (security_invoker = true) as
with alt as (
  select s.activity_id, s.user_id, u.v, u.i
    from activity_streams s
   cross join lateral unnest(s.samples) with ordinality u(v, i)
   where s.channel = 'altitude' and u.v is not null
), smooth as (
  select alt.activity_id, alt.user_id, alt.i,
         avg(alt.v) over (partition by alt.activity_id, alt.user_id order by alt.i
                          rows between 2 preceding and 2 following) as v
    from alt
), steps as (
  select smooth.activity_id, smooth.user_id,
         smooth.v - lag(smooth.v) over (partition by smooth.activity_id, smooth.user_id order by smooth.i) as d
    from smooth
), agg as (
  select steps.activity_id, steps.user_id,
         sum(case when steps.d < 0::double precision then - steps.d else 0::double precision end) as fall,
         sum(case when steps.d > 0::double precision then steps.d else 0::double precision end) as rise,
         count(*) as n
    from steps
   group by steps.activity_id, steps.user_id
)
select a.id as activity_id,
       a.user_id,
       a.descent_m as source_descent_m,
       a.ascent_m as source_ascent_m,
       a.source,
       a.source_device,
       round(g.fall::numeric, 1) as computed_descent_m,
       round(g.rise::numeric, 1) as computed_ascent_m,
       g.n::integer as altitude_samples,
       'altitude_ma5_v1'::text as method
  from v_live_activities a
  join agg g on g.activity_id = a.id and g.user_id = a.user_id;
