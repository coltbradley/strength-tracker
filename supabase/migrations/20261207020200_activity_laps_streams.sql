-- E-B (ST-96, ST-109): laps and per-channel streams, parsed from the raw FIT.
--
-- MEASUREMENTS, not derived values: each row is what the file said, decoded.
-- The raw file in storage stays the source of truth; a better parser re-reads
-- it and replaces these rows. Written by the sync (service role) only; the
-- owner reads them. Every derived number (running-dynamics summary, descent
-- from altitude) is a VIEW over them, computed at read time.
--
-- Laps and streams attach to the row their own file produced. When a higher
-- fidelity copy becomes canonical, readers follow v_live_activities to the
-- canonical row and read ITS laps; nothing is moved.

create table activity_laps (
  activity_id   uuid not null,
  user_id       uuid not null references auth.users (id) on delete cascade,
  lap_index     int  not null check (lap_index between 0 and 9999),
  started_at    timestamptz not null,
  elapsed_s     numeric(9,2) check (elapsed_s >= 0),
  moving_s      numeric(9,2) check (moving_s >= 0),
  distance_m    numeric(10,1) check (distance_m >= 0),
  ascent_m      numeric(8,1) check (ascent_m >= 0),
  descent_m     numeric(8,1) check (descent_m >= 0),
  avg_hr        smallint check (avg_hr between 20 and 250),
  max_hr        smallint check (max_hr between 20 and 250),
  avg_speed_mps numeric(6,3) check (avg_speed_mps >= 0),
  avg_power_w   numeric(6,1) check (avg_power_w >= 0),
  -- Steps per minute (both feet), already doubled from FIT's strides.
  avg_cadence_spm numeric(5,1) check (avg_cadence_spm >= 0),
  -- Running dynamics (ST-109): ground-contact time and its left share, the
  -- injury-watch pair, plus vertical oscillation, vertical ratio, step length.
  avg_gct_ms              numeric(6,1) check (avg_gct_ms > 0),
  avg_gct_balance_left_pct numeric(5,2) check (avg_gct_balance_left_pct between 0 and 100),
  avg_vertical_oscillation_mm numeric(6,1) check (avg_vertical_oscillation_mm > 0),
  avg_vertical_ratio_pct  numeric(5,2) check (avg_vertical_ratio_pct > 0),
  avg_step_length_mm      numeric(7,1) check (avg_step_length_mm > 0),
  avg_temperature_c       numeric(4,1) check (avg_temperature_c between -60 and 70),
  -- FIT's own words: active / rest / warmup / cooldown / recovery / interval.
  intensity     text check (intensity is null or length(intensity) <= 20),
  lap_trigger   text check (lap_trigger is null or length(lap_trigger) <= 30),
  primary key (activity_id, lap_index),
  foreign key (activity_id, user_id) references activities (id, user_id) on delete cascade
);

comment on table activity_laps is
  'Laps decoded from the activity''s raw FIT (measurements). Written by the '
  'sync only. Read the canonical activity''s laps via v_live_activities.';

create index idx_activity_laps_user on activity_laps (user_id);

alter table activity_laps enable row level security;
create policy activity_laps_select on activity_laps
  for select to authenticated using (user_id = auth.uid());

-- One row per activity per CHANNEL, samples aligned by array index with the
-- 'time' channel (seconds since the activity's start). A missing sample is a
-- NULL element, never zero. Downsampled to at most 20,000 points, with the
-- stride recorded, so a 30-hour 100-miler is ~5 s resolution and a 10 km run
-- keeps every second.
create table activity_streams (
  activity_id  uuid not null,
  user_id      uuid not null references auth.users (id) on delete cascade,
  channel      text not null check (channel in (
                 'time','distance','heart_rate','speed','power','cadence',
                 'altitude','gct','gct_balance','vertical_oscillation',
                 'vertical_ratio','step_length','temperature')),
  -- s, m, bpm, m/s, W, spm, m, ms, % left, mm, %, mm, C
  unit         text not null check (length(unit) between 1 and 10),
  samples      double precision[] not null,
  sample_count int  not null check (sample_count between 0 and 20000),
  stride_s     numeric(6,2) check (stride_s > 0),
  -- For the power channel: whose algorithm. Never two sources in one series.
  power_source text check (power_source in ('native','developer')),
  primary key (activity_id, channel),
  foreign key (activity_id, user_id) references activities (id, user_id) on delete cascade,
  check (cardinality(samples) = sample_count),
  check ((channel = 'power') = (power_source is not null))
);

comment on table activity_streams is
  'Per-channel sample arrays decoded from the raw FIT, index-aligned with the '
  '''time'' channel. Measurements; derived summaries are views.';

create index idx_activity_streams_user on activity_streams (user_id);

alter table activity_streams enable row level security;
create policy activity_streams_select on activity_streams
  for select to authenticated using (user_id = auth.uid());

-- No insert/update/delete policies on either table: the sync (service role)
-- writes them, from the file. A client has no measurement to add.

-- Running dynamics per counted activity (ST-109). Zero and negative samples
-- are excluded for the four dynamics channels because the watch writes 0 for
-- "not running" (a stop at a light), and a 0 ms ground contact is not a
-- physical measurement; balance is kept between its bounds. NULL means the
-- channel was not recorded (no HRM-Pro, no Stryd, a treadmill without pod).
create or replace view v_activity_running_dynamics with (security_invoker = true) as
select
  a.id as activity_id,
  a.user_id,
  a.started_at,
  a.sport,
  max(case when s.channel = 'gct' then x.v_avg end)                  as avg_gct_ms,
  max(case when s.channel = 'gct' then x.n end)::int                 as gct_samples,
  max(case when s.channel = 'gct_balance' then x.v_avg end)          as avg_gct_balance_left_pct,
  max(case when s.channel = 'gct_balance' then x.n end)::int         as gct_balance_samples,
  max(case when s.channel = 'vertical_oscillation' then x.v_avg end) as avg_vertical_oscillation_mm,
  max(case when s.channel = 'vertical_ratio' then x.v_avg end)       as avg_vertical_ratio_pct,
  max(case when s.channel = 'step_length' then x.v_avg end)          as avg_step_length_mm,
  -- Only a cadence stream recorded in steps per minute is a running cadence
  -- (a ride's rpm stream is not).
  max(case when s.channel = 'cadence' and s.unit = 'spm' then x.v_avg end) as avg_cadence_spm
from v_live_activities a
join activity_streams s
  on s.activity_id = a.id
 and s.user_id = a.user_id
 and s.channel in ('gct','gct_balance','vertical_oscillation','vertical_ratio','step_length','cadence')
cross join lateral (
  select round(avg(v)::numeric, 2) as v_avg, count(v) as n
    from unnest(s.samples) as u(v)
   where v is not null
     and case when s.channel = 'gct_balance' then v > 0 and v < 100 else v > 0 end
) x
group by a.id, a.user_id, a.started_at, a.sport;

comment on view v_activity_running_dynamics is
  'Per counted activity: mean ground-contact time and its left balance, '
  'vertical oscillation and ratio, step length, cadence, each from the stream '
  'with its sample count. Channels not recorded are absent (NULL), not zero.';

-- Descent from altitude (spec 12). `activities.descent_m` is the SOURCE's
-- measurement and is never overwritten; this is a second opinion with its
-- provenance, so a source that left descent NULL (a GPX, a Strava export)
-- still yields one, labelled as computed. Method: a centred 5-sample moving
-- average over the altitude stream, then the sum of falls (and rises). It is
-- smoothing, not barometric truth, which is why the method is named.
create or replace view v_activity_descent with (security_invoker = true) as
with alt as (
  select s.activity_id, s.user_id, u.v, u.i
    from activity_streams s
   cross join lateral unnest(s.samples) with ordinality as u(v, i)
   where s.channel = 'altitude' and u.v is not null
),
smooth as (
  select activity_id, user_id, i,
         avg(v) over (partition by activity_id order by i
                      rows between 2 preceding and 2 following) as v
    from alt
),
steps as (
  select activity_id, user_id,
         v - lag(v) over (partition by activity_id order by i) as d
    from smooth
),
agg as (
  select activity_id, user_id,
         sum(case when d < 0 then -d else 0 end) as fall,
         sum(case when d > 0 then d else 0 end)  as rise,
         count(*) as n
    from steps
   group by activity_id, user_id
)
select
  a.id               as activity_id,
  a.user_id,
  a.descent_m        as source_descent_m,
  a.ascent_m         as source_ascent_m,
  a.source,
  a.source_device,
  round(g.fall::numeric, 1) as computed_descent_m,
  round(g.rise::numeric, 1) as computed_ascent_m,
  g.n::int           as altitude_samples,
  'altitude_ma5_v1'::text as method
from v_live_activities a
join agg g on g.activity_id = a.id and g.user_id = a.user_id;

comment on view v_activity_descent is
  'Source descent beside a descent computed from the altitude stream (method '
  'named). Never written back to activities.descent_m.';
