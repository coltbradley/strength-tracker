-- Fuel entered on a run's page in the app. Branch: feat/run-fuel.
-- Decision: docs/decisions.md 2026-12-28 "Fuel is entered on the run's page".
--
-- Two gaps in TP-10's tables (20261209100000) kept the app from writing what the
-- athlete taps:
--
--   fuel_presets        gains fluid_ml and sodium_mg, both nullable: a bottle is
--                       fluid as well as carbohydrate. carbs_g may now be 0, for
--                       water, but a preset still holds something. Fixed once
--                       written, as before.
--   log_run_fuel()      one call that revises a run's annotation. It takes only
--                       what the athlete said about fuel, and keeps the rest of
--                       the live row (gear, HR source, note, and any fuel field
--                       not named), read under the athlete's lock when it runs. A
--                       phone that was offline therefore cannot write back an old
--                       copy of a field somebody changed elsewhere.
--
-- Why not a plain insert with "on conflict do nothing", as other queued rows use:
-- guard_activity_annotation retires the live annotation BEFORE the conflict is
-- seen. A replay of a row that had landed retires that row and inserts nothing,
-- and the run is left with no fuel at all (validate-db proves both).
--
-- SECURITY INVOKER: RLS and the guard decide, as for a direct write. No table,
-- view or policy is added, and no rate is stored.

-- 1. PRESETS HOLD FLUID AND SODIUM --------------------------------------------------
alter table fuel_presets
  add column fluid_ml int constraint fuel_presets_fluid check (fluid_ml between 1 and 5000),
  add column sodium_mg int constraint fuel_presets_sodium check (sodium_mg between 1 and 10000);

alter table fuel_presets drop constraint fuel_presets_carbs;
alter table fuel_presets add constraint fuel_presets_carbs check (carbs_g between 0 and 200);
alter table fuel_presets add constraint fuel_presets_holds_something check (
  carbs_g > 0 or fluid_ml is not null or sodium_mg is not null);

comment on table fuel_presets is
  'The athlete''s fuel presets (TP-10): a label (<= 40 chars, one line) and what one holds: '
  'carbohydrate in g (0-200), fluid in ml and sodium in mg (NULL: not given), tapped to build '
  'a run''s totals. Owner-written from the athlete''s own session; fixed once written (an edit '
  'is retire + new); retired, never deleted. Synced (my_endurance): the second exception to '
  'device-local settings.';

-- guard_fuel_preset() as 20261209100000 left it. One change: the two new columns
-- join what is fixed once written.
create or replace function guard_fuel_preset()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or auth.uid() <> new.user_id then
    raise exception 'only the athlete writes their own fuel presets'
      using errcode = '42501', hint = 'Presets are made in the app; no service caller writes them.';
  end if;

  if tg_op = 'INSERT' then
    if new.retired_at is not null then
      raise exception 'a preset is written live; retire it afterwards' using errcode = '23514';
    end if;
    new.created_at := now();
    return new;
  end if;

  -- UPDATE. What a preset says is fixed: an annotation stores the total that
  -- was built from it, never a reference, so editing one would change nothing
  -- already logged, and a device holding the old row would show it wrongly.
  if (new.id, new.user_id, new.label, new.carbs_g, new.fluid_ml, new.sodium_mg) is distinct from
     (old.id, old.user_id, old.label, old.carbs_g, old.fluid_ml, old.sodium_mg) then
    raise exception 'a fuel preset is fixed once written; retire it and add a new one'
      using errcode = '23514';
  end if;
  new.created_at := old.created_at;
  -- Retired stays retired, at the first instant: a stale copy replayed from
  -- another device (retired_at null) or a second retire is a no-op, never an
  -- error a queue would hold forever.
  if old.retired_at is not null then
    new.retired_at := old.retired_at;
  elsif new.retired_at is not null then
    new.retired_at := now();
  end if;
  return new;
end;
$$;

revoke all on function guard_fuel_preset() from public, anon, authenticated;

-- 2. ONE CALL TO SAY WHAT WAS TAKEN ---------------------------------------------------
--
-- p_id    the new annotation's id, made on the device: a replay finds it and stops.
-- p_said  only the fields the athlete set: carbs_g, fluid_ml, sodium_mg and
--         gi_symptoms, each a whole number, or null to take back what was said. A
--         field that is not named keeps its value.
-- Nothing left to say at all withdraws the live annotation.
create function log_run_fuel(p_id uuid, p_activity_id uuid, p_said jsonb)
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  live activity_annotations%rowtype;
begin
  if v_uid is null then
    raise exception 'only the athlete says what they took' using errcode = '42501';
  end if;
  if p_id is null or p_activity_id is null or p_said is null or jsonb_typeof(p_said) <> 'object' or p_said = '{}'::jsonb
     or exists (select 1 from jsonb_each(p_said) e
                 where e.key not in ('carbs_g', 'fluid_ml', 'sodium_mg', 'gi_symptoms')
                    or jsonb_typeof(e.value) not in ('number', 'null')) then
    raise exception 'say at least one of carbs_g, fluid_ml, sodium_mg and gi_symptoms, as numbers'
      using errcode = '22023';
  end if;

  -- The lock every write to an athlete's annotations takes (20261207100100), so
  -- what is read here is still so when the new row is written.
  perform pg_advisory_xact_lock(hashtextextended('activity_annotations:' || v_uid::text, 0));
  if exists (select 1 from activity_annotations n where n.id = p_id and n.user_id = v_uid) then
    return;
  end if;

  -- The one v_activity_annotations shows: the latest confirmed on any copy.
  select n.* into live
    from activity_annotations n
   where n.user_id = v_uid
     and n.activity_id in (select activity_copies(v_uid, p_activity_id))
     and n.confirmed_at is not null and n.superseded_at is null
   order by n.confirmed_at desc
   limit 1;

  if p_said ? 'carbs_g' then live.carbs_g := (p_said ->> 'carbs_g')::int; end if;
  if p_said ? 'fluid_ml' then live.fluid_ml := (p_said ->> 'fluid_ml')::int; end if;
  if p_said ? 'sodium_mg' then live.sodium_mg := (p_said ->> 'sodium_mg')::int; end if;
  if p_said ? 'gi_symptoms' then live.gi_symptoms := (p_said ->> 'gi_symptoms')::smallint; end if;

  if num_nonnulls(live.carbs_g, live.fluid_ml, live.sodium_mg, live.gi_symptoms,
                  live.gear_id, live.hr_source, live.note) = 0 then
    update activity_annotations n set superseded_at = now()
     where n.user_id = v_uid
       and n.activity_id in (select activity_copies(v_uid, p_activity_id))
       and n.confirmed_at is not null and n.superseded_at is null;
    return;
  end if;

  insert into activity_annotations
    (id, user_id, activity_id, carbs_g, fluid_ml, sodium_mg, gi_symptoms, gear_id, hr_source, note)
  values
    (p_id, v_uid, p_activity_id, live.carbs_g, live.fluid_ml, live.sodium_mg, live.gi_symptoms,
     live.gear_id, live.hr_source, live.note);
end;
$$;

comment on function log_run_fuel(uuid, uuid, jsonb) is
  'The athlete''s word on what they took during a run: revises the run''s annotation, changing '
  'only the fuel fields named in p_said. Replay safe on p_id. Security invoker.';

revoke all on function log_run_fuel(uuid, uuid, jsonb) from public, anon, service_role;
grant execute on function log_run_fuel(uuid, uuid, jsonb) to authenticated;

-- 3. SYNC ---------------------------------------------------------------------------
-- No re-pull: both columns are null on every existing row, which is what a device
-- without them already reads.
select sync.stream_changed('my_endurance', false,
  'fuel_presets gains fluid_ml and sodium_mg, null on every existing row');
