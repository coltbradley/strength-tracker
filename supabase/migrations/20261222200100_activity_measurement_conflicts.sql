-- ST-57 (BE-113): measurements of one activity that contradict each other.
--
-- Each column has had its own bounds since 20260907030000, but nothing
-- compared them: moving 4000 s of an elapsed 3600 s, or an average heart rate
-- above the maximum, was stored and read as fact.
--
-- Not a CHECK, because a bad optional field must never cost the whole import.
-- A BEFORE trigger withholds the value (NULL, which every reader already
-- treats as unknown) and keeps what the source reported in
-- measurement_conflicts, so nothing is lost and nothing is guessed. In SQL
-- rather than in endurance-sync so every writer (a file, a Garmin summary, an
-- athlete's typed row) meets one rule.
--
-- Only what is impossible, never what is merely unlikely:
--   moving_s > elapsed_s + 1    moving_s withheld (1 s is rounding). When
--                               elapsed_s is 0, moving_s is the only duration
--                               there is: both stay, and elapsed_s is named.
--   moving_s = 0, distance > 0  moving_s withheld: 0 stood for "not said".
--   avg_hr > max_hr             both withheld: nothing says which is wrong.
-- Speed limits and distance with no time at all are not judged: "other" holds
-- any sport, and a typed row may give a distance only.

create or replace function public.activity_measurement_conflicts(
  p_elapsed_s int, p_moving_s int, p_distance_m numeric, p_avg_hr int, p_max_hr int)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select nullif(
    case when p_elapsed_s = 0 and p_moving_s > 1 then jsonb_build_object('elapsed_s', p_elapsed_s)
         when p_moving_s > p_elapsed_s::bigint + 1
           or (p_moving_s = 0 and p_distance_m > 0) then jsonb_build_object('moving_s', p_moving_s)
         else '{}'::jsonb end
    || case when p_avg_hr > p_max_hr then jsonb_build_object('avg_hr', p_avg_hr, 'max_hr', p_max_hr)
            else '{}'::jsonb end,
    '{}'::jsonb)
$$;

comment on function public.activity_measurement_conflicts(int, int, numeric, int, int) is
  'The measurements of one activity that contradict another, as {column: reported value}, or '
  'NULL when none do (ST-57). Impossible combinations only, never implausible ones.';

revoke all on function public.activity_measurement_conflicts(int, int, numeric, int, int) from public, anon;
-- The trigger runs as the writer, and an athlete types manual rows.
grant execute on function public.activity_measurement_conflicts(int, int, numeric, int, int)
  to authenticated, service_role;

alter table activities add column measurement_conflicts jsonb
  constraint activities_measurement_conflicts_shape
  check (measurement_conflicts is null or jsonb_typeof(measurement_conflicts) = 'object');

comment on column activities.measurement_conflicts is
  'What the source reported and this row withholds because it contradicts another measurement: '
  '{column: reported value}, NULL when nothing did. Evidence, never a metric: no view or tool '
  'may read a value out of it. elapsed_s cannot be NULL, so when it is named here the column '
  'still holds the doubtful value.';

-- Rows already held, by the same rule, before the trigger exists. Lossless:
-- the reported values move into measurement_conflicts. Counts only in the
-- log (this repository's deploy logs are public).
-- measurement-backfill:begin (validate-db ST-57 runs this block against seeded rows)
do $$
declare
  n int;
begin
  update activities a
     set measurement_conflicts = c.found,
         moving_s = case when c.found ? 'moving_s' then null else a.moving_s end,
         avg_hr   = case when c.found ? 'avg_hr' then null else a.avg_hr end,
         max_hr   = case when c.found ? 'max_hr' then null else a.max_hr end
    from (select id, activity_measurement_conflicts(elapsed_s, moving_s, distance_m, avg_hr, max_hr) as found
            from activities) c
   where c.id = a.id
     and c.found is not null;
  get diagnostics n = row_count;
  raise notice 'ST-57: % held activities had contradictory measurements', n;
end
$$;
-- measurement-backfill:end

-- Named to fire after activities_a_fill_ingest and before activities_dedup:
-- the matcher compares coalesce(moving_s, elapsed_s), so it must see the
-- withheld value.
create or replace function public.withhold_conflicting_measurements()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'UPDATE'
     and (new.elapsed_s, new.moving_s, new.distance_m, new.avg_hr, new.max_hr)
         is not distinct from (old.elapsed_s, old.moving_s, old.distance_m, old.avg_hr, old.max_hr) then
    return new;
  end if;
  -- Computed, never taken from the writer. New measurements (a file attached
  -- to a held summary) replace the old ones, so what is recorded does too.
  new.measurement_conflicts := activity_measurement_conflicts(
    new.elapsed_s, new.moving_s, new.distance_m, new.avg_hr, new.max_hr);
  if new.measurement_conflicts ? 'moving_s' then
    new.moving_s := null;
  end if;
  if new.measurement_conflicts ? 'avg_hr' then
    new.avg_hr := null;
    new.max_hr := null;
  end if;
  return new;
end
$$;

revoke all on function public.withhold_conflicting_measurements() from public, anon, authenticated;

create trigger activities_b_withhold_conflicts
  before insert or update of elapsed_s, moving_s, distance_m, avg_hr, max_hr on activities
  for each row execute function public.withhold_conflicting_measurements();

-- The measurement guard (20261207020100, never replaced since), plus the new
-- column: what the source said is not the owner's to edit.
create or replace function refuse_activity_measurement_edits() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if auth.uid() is null then
      return new;
    end if;
    if new.source           is distinct from old.source
    or new.external_id      is distinct from old.external_id
    or new.started_at       is distinct from old.started_at
    or new.elapsed_s        is distinct from old.elapsed_s
    or new.moving_s         is distinct from old.moving_s
    or new.distance_m       is distinct from old.distance_m
    or new.ascent_m         is distinct from old.ascent_m
    or new.descent_m        is distinct from old.descent_m
    or new.avg_hr           is distinct from old.avg_hr
    or new.max_hr           is distinct from old.max_hr
    or new.avg_power_w      is distinct from old.avg_power_w
    or new.avg_cadence      is distinct from old.avg_cadence
    or new.duplicate_of     is distinct from old.duplicate_of
    or new.sport_raw        is distinct from old.sport_raw
    or new.origin           is distinct from old.origin
    or new.source_device    is distinct from old.source_device
    or new.power_source     is distinct from old.power_source
    or new.fit_file_id      is distinct from old.fit_file_id
    or new.fidelity         is distinct from old.fidelity
    or new.raw_file_path    is distinct from old.raw_file_path
    or new.raw_sha256       is distinct from old.raw_sha256
    or new.details_written_at is distinct from old.details_written_at
    or new.measurement_conflicts is distinct from old.measurement_conflicts
    then
      raise exception using
        errcode = 'insufficient_privilege',
        message = 'measurements come from the sync and are not editable',
        hint = 'A user may set sport, perceived_rpe, rpe_recorded_at, name, '
               'planned_workout_id and discarded_at. To correct a measurement, '
               'fix it upstream and re-sync.';
    end if;
    return new;
  end
  $$;

-- `select a.*` was expanded when the view was created. Same filter; the new
-- column is appended.
create or replace view v_live_activities with (security_invoker = true) as
select a.*
from activities a
where a.discarded_at is null
  and a.duplicate_of is null;

-- Nullable with no default, and the backfill is an UPDATE, which writes change
-- entries: no re-pull.
select sync.stream_changed('my_endurance', false,
  'ST-57: activities gains nullable measurement_conflicts with no default; held rows changed by UPDATE');
