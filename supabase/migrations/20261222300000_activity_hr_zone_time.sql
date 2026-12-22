-- Time in heart-rate zone for one activity (ST-101, frames G2c and G3b).
-- Branch: feat/time-in-zone. Decision: docs/decisions.md 2026-12-22 "Time in
-- heart-rate zone for one activity".
--
-- DERIVED at read time, nothing stored. One row for a counted activity the
-- caller can see, none otherwise (RLS on every table under it is the
-- boundary). The zones are zone_set_zones', from the athlete's confirmed
-- anchors IN FORCE NOW, not the ones of the day.
--
-- How a second is placed:
--   * A sample's heart rate holds until the next sample; the last one's until
--     the activity's end (elapsed_s).
--   * Only over an interval no longer than the recording stride (stride_s).
--     A longer one is a pause or a dropout: the whole of it is uncovered,
--     never time in the previous zone. A stream with no recorded stride is
--     judged by its median spacing.
--   * A heart rate is 30-250 bpm, as in v_run_domain_time. NULL, and the 0 a
--     strap writes when it loses contact, are uncovered.
--   * A zone includes its lower bound and not its upper.
-- So the zones' seconds and uncovered_s add up to total_s.
--
-- outcome: ok | no_heart_rate | no_anchor | blocked (zones.aet_bands refuses
-- the pair of anchors; blocked_reason says why). zones is empty unless ok: a
-- zone nobody could evaluate has no seconds, not zero of them.
--
-- A function, not a view: it reads one activity's arrays, and a list of these
-- would unnest years of samples. Executable by the signed-in athlete only;
-- the service role (the MCP server, the coach) has no grant on purpose.
create or replace function public.activity_hr_zone_time(p_activity uuid)
returns table (
  activity_id        uuid,
  outcome            text,
  total_s            int,
  uncovered_s        int,
  zones              jsonb,    -- [{zone, low, high, seconds}], high NULL: no upper bound
  boundary_estimated boolean,  -- the Z2/Z3 boundary is 0.90 x LTHR, not an AeT
  aet_bpm            int,
  aet_method         text,
  aet_measured_on    date,
  lthr_bpm           int,
  lthr_method        text,
  lthr_measured_on   date,
  blocked_reason     text
)
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
  with act as materialized (
    select a.id, a.user_id, a.elapsed_s
      from v_live_activities a
     where a.id = p_activity
  ), anchors as materialized (
    select public.zone_set_zones(act.user_id) as j from act
  ), stream as materialized (
    select st.samples as t, st.samples[2:] || act.elapsed_s::float8 as t_next, sh.samples as h,
           coalesce(st.stride_s, (
             select percentile_disc(0.5) within group (order by round((g.b - g.a)::numeric, 2))
               from unnest(st.samples, st.samples[2:]) as g(a, b)
              where g.b > g.a)) as stride
      from act
      join activity_streams st
        on st.activity_id = act.id and st.user_id = act.user_id and st.channel = 'time'
      left join activity_streams sh
        on sh.activity_id = act.id and sh.user_id = act.user_id and sh.channel = 'heart_rate'
  ), covered as materialized (
    -- Rounded as stride_s is, so a 0.1 s spacing is not a hair over itself.
    select x.h, round((x.t_next - x.t)::numeric, 2) as dt
      from stream s
     cross join lateral unnest(s.t, s.t_next, s.h) as x(t, t_next, h)
     where x.t_next > x.t
       and round((x.t_next - x.t)::numeric, 2) <= s.stride
       and x.h between 30 and 250
  ), totals as (
    select greatest(act.elapsed_s, (select max(v) from stream s, unnest(s.t) as v)) as total,
           coalesce((select sum(c.dt) from covered c), 0) as covered
      from act
  ), placed as (
    select b.zone, b.low, b.high, coalesce(round(sum(c.dt)), 0)::int as seconds
      from anchors an
     cross join lateral jsonb_to_recordset(an.j -> 'hr' -> 'zones') as b(zone int, low numeric, high numeric)
      left join covered c on c.h >= b.low and (b.high is null or c.h < b.high)
     group by b.zone, b.low, b.high
  ), read as (
    select case when t.covered = 0 then 'no_heart_rate'
                when an.j -> 'hr' ->> 'outcome' is null then 'no_anchor'
                when an.j -> 'hr' ->> 'outcome' <> 'ok' then 'blocked'
                else 'ok' end as outcome,
           t.total, t.covered, an.j
      from totals t cross join anchors an
  )
  select act.id,
         r.outcome,
         round(r.total)::int,
         greatest(round(r.total::numeric - r.covered), 0)::int,
         case when r.outcome = 'ok'
              then (select jsonb_agg(jsonb_build_object('zone', p.zone, 'low', p.low, 'high', p.high, 'seconds', p.seconds)
                                     order by p.zone) from placed p)
              else '[]'::jsonb end,
         case when r.outcome = 'ok' then (r.j -> 'hr' ->> 'estimated')::boolean end,
         round(aet.value)::int, aet.method, aet.measured_on,
         round(lthr.value)::int, lthr.method, lthr.measured_on,
         case when r.outcome = 'blocked' then r.j -> 'hr' ->> 'reason' end
    from act
   cross join read r
    left join lateral jsonb_to_recordset(r.j -> 'anchors') as aet(anchor text, value numeric, method text, measured_on date)
      on aet.anchor = 'aet_hr'
    left join lateral jsonb_to_recordset(r.j -> 'anchors') as lthr(anchor text, value numeric, method text, measured_on date)
      on lthr.anchor = 'lthr';
$$;

comment on function public.activity_hr_zone_time(uuid) is
  'Seconds per HR zone for one counted activity, from zone_set_zones (the anchors in force now), '
  'with the zone bounds, the AeT and LTHR they rest on, and uncovered_s: no usable heart rate, or '
  'a gap longer than the recording stride. outcome ok | no_heart_rate | no_anchor | blocked; zones '
  'is empty unless ok. SECURITY INVOKER; the signed-in athlete only (no service-role grant).';

revoke all on function public.activity_hr_zone_time(uuid) from public, anon, authenticated, service_role;
grant execute on function public.activity_hr_zone_time(uuid) to authenticated;
