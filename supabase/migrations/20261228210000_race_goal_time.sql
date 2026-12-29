-- A race can be told in one sentence (feat/run-status, part A).
-- Decision: docs/decisions.md 2026-12-28 "What a run says, and where the
-- person stands for the race".
--
--   events.goal_time_s   the athlete's own goal time, seconds. Nullable, no
--                        default: null is "not said", never "none". Never a
--                        prediction. The one home of a goal time: the app used
--                        to write it as the first line of `notes`, and those are
--                        moved here. "Goal: just finish" stays such a line.
--   record_race(...)     records a race or changes one, for the service role
--                        (MCP set_race). Atomic under a per-athlete lock, so
--                        telling the same race twice at once is one race.
--
-- `events` is a plain fact table, as `goals` is: no confirmed_at, the owner
-- writes it directly, and season drafts write it at their confirmation. RLS,
-- its policies and the absent delete policy are untouched.

alter table public.events add column goal_time_s integer;
alter table public.events
  add constraint events_goal_time check (goal_time_s is null or (kind = 'race' and goal_time_s between 60 and 1000000));
comment on column public.events.goal_time_s is
  'The athlete''s own goal time for a race, in seconds, and its one home. Null: not said, or notes begin with "Goal: just finish". Never a prediction.';

update public.events e
   set goal_time_s = g.s, notes = nullif(substr(e.notes, length(g.line) + 2), '')
  from (select x.id, x.line, split_part(x.line, ':', 2)::int * 3600 + split_part(x.line, ':', 3)::int * 60 + split_part(x.line, ':', 4)::int as s
          from (select id, split_part(notes, E'\n', 1) as line from public.events
                 where kind = 'race' and notes ~ '^Goal: [0-9]{1,3}:[0-5][0-9]:[0-5][0-9](\n|$)') x) g
 where e.id = g.id and g.s between 60 and 1000000;

-- The race the caller means, then: nothing new (unchanged), blanks filled in
-- (updated), a said value replaced (only with p_confirm; without it the answer
-- is needs_confirm and nothing is written), or a new row (created).
--
-- Which race is meant: p_event when given; else the live race on that day;
-- else one upcoming race of the same name within 180 days either side (it
-- moved). A past race of the same name is last year's and is never moved.
create function public.record_race(
  p_user uuid, p_name text, p_on date,
  p_distance_km numeric default null, p_ascent_m int default null, p_descent_m int default null,
  p_terrain text default null, p_priority text default null, p_goal_time_s int default null,
  p_activity uuid default null, p_event uuid default null, p_confirm boolean default false,
  p_just_finish boolean default false
) returns jsonb
language plpgsql
set search_path = public, pg_temp
as $$
declare
  c_finish constant text := 'Goal: just finish';  -- the app's own line (RaceGoal)
  v_today date;
  v_finishes boolean;
  v_was jsonb;
  v_now jsonb;
  v_ids uuid[];
  v_old events%rowtype;
  v_new events%rowtype;
  v_other events%rowtype;
  v_run_id uuid;
  v_run_on date;
  v_run_km numeric;
  v_replaced jsonb;
  v_priority_why text;
begin
  perform public.guardrail_assert_caller(p_user);
  perform pg_advisory_xact_lock(hashtextextended('record_race:' || p_user::text, 0));
  v_today := public.guardrail_today(p_user);

  -- A past run that was the race: theirs, live, a run. It says the day.
  if p_activity is not null then
    select a.id, (a.started_at at time zone app_tz(p_user))::date, round(a.distance_m / 1000.0, 1) into v_run_id, v_run_on, v_run_km
      from activities o
      join v_live_activities a on a.id = coalesce(o.duplicate_of, o.id) and a.user_id = o.user_id
     where o.id = p_activity and o.user_id = p_user and public.is_run_sport(a.sport);
    if v_run_id is null then
      return jsonb_build_object('outcome', 'refused', 'reason', 'no_such_run');
    end if;
    if p_on is not null and p_on <> v_run_on then
      return jsonb_build_object('outcome', 'refused', 'reason', 'run_on_another_day', 'run_on', v_run_on);
    end if;
    p_on := v_run_on;
  end if;

  if p_event is not null then
    select array_agg(e.id) into v_ids from events e
     where e.id = p_event and e.user_id = p_user and e.kind = 'race' and e.discarded_at is null;
    if v_ids is null then return jsonb_build_object('outcome', 'refused', 'reason', 'no_such_race'); end if;
  else
    if p_on is null then return jsonb_build_object('outcome', 'refused', 'reason', 'no_date'); end if;
    select array_agg(e.id order by e.id) into v_ids from events e
     where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.event_on = p_on
       and (p_activity is null or e.activity_id is null or e.activity_id = v_run_id);
    -- Two on one day: the one of that name.
    if cardinality(v_ids) > 1 and p_name is not null then
      select coalesce(array_agg(e.id), v_ids) into v_ids from events e
       where e.id = any (v_ids) and lower(btrim(e.name)) = lower(btrim(p_name));
    end if;
    if v_ids is null and p_name is not null and p_on >= v_today then
      select array_agg(e.id order by e.event_on) into v_ids from events e
       where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.event_on >= v_today
         and abs(e.event_on - p_on) <= 180 and lower(btrim(e.name)) = lower(btrim(p_name));
    end if;
  end if;
  if cardinality(v_ids) > 1 then
    return jsonb_build_object('outcome', 'refused', 'reason', 'several_races', 'races', (
      select jsonb_agg(jsonb_build_object('event_id', e.id, 'name', e.name, 'on', e.event_on) order by e.event_on)
        from events e where e.id = any (v_ids)));
  end if;

  if v_ids is null then
    -- One main race at a time unless they say otherwise: it chooses the lens.
    if p_priority is null then
      select e.* into v_other from events e
       where e.user_id = p_user and e.kind = 'race' and e.discarded_at is null and e.priority = 'A' and e.event_on >= v_today
       order by e.event_on limit 1;
      p_priority := case when v_other.id is null and p_on >= v_today then 'A' else 'B' end;
      v_priority_why := case when v_other.id is not null then 'another A race is ahead'
                             when p_on < v_today then 'it is past' else 'the only main race ahead' end;
    end if;
    insert into events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m, terrain, goal_time_s, notes, activity_id)
    values (p_user, 'race', coalesce(btrim(p_name), 'Race'), p_on, p_priority,
            coalesce(p_distance_km, v_run_km), p_ascent_m, p_descent_m, p_terrain,
            case when not p_just_finish then p_goal_time_s end, case when p_just_finish then c_finish end, v_run_id)
    returning * into v_new;
    return jsonb_strip_nulls(jsonb_build_object('outcome', 'created', 'event_id', v_new.id, 'priority_why', v_priority_why,
      'distance_from_run', case when p_distance_km is null and v_new.distance_km is not null then true end));
  end if;

  select * into v_old from events e where e.id = v_ids[1] and e.user_id = p_user for update;
  v_new := v_old;
  -- The same name in other letters is the same name.
  v_new.name := case when p_name is null or lower(btrim(p_name)) = lower(btrim(v_old.name)) then v_old.name else btrim(p_name) end;
  v_new.event_on := coalesce(p_on, v_old.event_on);
  v_new.distance_km := coalesce(p_distance_km, v_old.distance_km, v_run_km);
  v_new.ascent_m := coalesce(p_ascent_m, v_old.ascent_m);
  v_new.descent_m := coalesce(p_descent_m, v_old.descent_m);
  v_new.terrain := coalesce(p_terrain, v_old.terrain);
  v_new.priority := coalesce(p_priority, v_old.priority);
  -- One goal at a time: a time in its column, or the line that says there is none.
  v_finishes := split_part(coalesce(v_old.notes, ''), E'\n', 1) = c_finish;
  if p_just_finish then
    v_new.goal_time_s := null;
    if not v_finishes then v_new.notes := concat_ws(E'\n', c_finish, v_old.notes); end if;
    if char_length(v_new.notes) > 500 then
      return jsonb_build_object('outcome', 'refused', 'reason', 'notes_full', 'event_id', v_old.id);
    end if;
  elsif p_goal_time_s is not null then
    v_new.goal_time_s := p_goal_time_s;
    if v_finishes then v_new.notes := nullif(substr(v_old.notes, length(c_finish) + 2), ''); end if;
  end if;
  v_new.activity_id := coalesce(v_run_id, v_old.activity_id);
  -- A race that was run stays on the day of its run.
  if v_old.activity_id is not null and v_run_id is null and v_new.event_on <> v_old.event_on then
    return jsonb_build_object('outcome', 'refused', 'reason', 'already_run', 'event_id', v_old.id, 'on', v_old.event_on);
  end if;
  if v_new is not distinct from v_old then
    return jsonb_build_object('outcome', 'unchanged', 'event_id', v_old.id);
  end if;
  -- What they said before and is different now; a blank filled in is not one.
  select jsonb_object_agg(o.key, jsonb_build_object('was', o.value, 'now', to_jsonb(v_new) -> o.key)) into v_replaced
    from jsonb_each(to_jsonb(v_old)) o
   where o.value <> 'null'::jsonb and to_jsonb(v_new) -> o.key is distinct from o.value and o.key not in ('goal_time_s', 'notes');
  v_was := coalesce(to_jsonb(v_old.goal_time_s), case when v_finishes then '"just finish"'::jsonb end);
  v_now := coalesce(to_jsonb(v_new.goal_time_s), case when split_part(v_new.notes, E'\n', 1) = c_finish then '"just finish"'::jsonb end);
  if v_was <> v_now then
    v_replaced := coalesce(v_replaced, '{}'::jsonb) || jsonb_build_object('goal_time_s', jsonb_build_object('was', v_was, 'now', v_now));
  end if;
  if v_replaced is not null and not coalesce(p_confirm, false) then
    return jsonb_build_object('outcome', 'needs_confirm', 'event_id', v_old.id, 'changes', v_replaced);
  end if;
  update events e
     set name = v_new.name, event_on = v_new.event_on, distance_km = v_new.distance_km, ascent_m = v_new.ascent_m,
         descent_m = v_new.descent_m, terrain = v_new.terrain, priority = v_new.priority,
         goal_time_s = v_new.goal_time_s, notes = v_new.notes, activity_id = v_new.activity_id
   where e.id = v_old.id and e.user_id = p_user;
  return jsonb_strip_nulls(jsonb_build_object('outcome', 'updated', 'event_id', v_old.id, 'changes', v_replaced));
end
$$;
comment on function public.record_race(uuid, text, date, numeric, int, int, text, text, int, uuid, uuid, boolean, boolean) is
  'Records a race the athlete told, or changes one; the same race twice is one race. A value they said before is replaced only with p_confirm. Service role only (MCP set_race).';
revoke all on function public.record_race(uuid, text, date, numeric, int, int, text, text, int, uuid, uuid, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.record_race(uuid, text, date, numeric, int, int, text, text, int, uuid, uuid, boolean, boolean)
  to service_role;

select sync.stream_changed('my_plan', false, 'events gains goal_time_s; a goal time in a note moved there is a change of its row');
