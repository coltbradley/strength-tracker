-- ST-56 (BE-107): attaching a file to a held summary is matched like an insert.
--
-- Two INSERTS of one effort have been serialized since 20261207020100: the
-- before-insert trigger takes a per-athlete advisory lock, then matches. The
-- other way a row gets its identity had no matching at all. When Garmin's
-- summary was held first and its FIT arrives later, endurance-sync updated
-- the row in place: new start, duration, FIT file id and fidelity. Nothing
-- compared those with the rows already held, and an upload inserted while
-- that update was uncommitted matched against the old values. Either way one
-- run stayed live twice.
--
-- attach_activity_file is that update as one transaction: the same lock as an
-- insert, taken BEFORE the row is locked (a trigger on the update could only
-- take it after, and would deadlock with an insert that holds the lock and
-- wants the row), then the measurements, then the match.
--
-- Service role only, invoker's rights. endurance-sync's attachFile calls it.

-- The canonical-copy rule of promote_higher_fidelity_activity, for a row that
-- is already held and may head a group of its own. The caller holds the
-- athlete's activities_dedup lock.
create or replace function public.regroup_activity(p_user_id uuid, p_activity_id uuid)
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  a activities;       -- the row whose measurements changed
  o activities;       -- the canonical row it is compared with
  v_winner uuid;
  v_loser uuid;
begin
  loop
    select * into a from activities
     where id = p_activity_id and user_id = p_user_id for update;
    if not found or a.discarded_at is not null then
      return;
    end if;

    if a.duplicate_of is not null then
      -- Hidden already (another copy landed first): it stays, unless its new
      -- fidelity outranks the row that hides it.
      select * into o from activities
       where id = a.duplicate_of and user_id = p_user_id for update;
      if not found or o.discarded_at is not null or a.fidelity <= o.fidelity then
        return;
      end if;
    else
      select * into o from activities
       where id = find_activity_match(a) and user_id = p_user_id for update;
      if not found or o.discarded_at is not null then
        return;
      end if;
      -- Two groups may each hold a copy from one source. Unless a shared FIT
      -- file id says it is one recording, that is a split (Part 1 / Part 2),
      -- which the matcher never pairs through a third copy.
      if not exists (
           select 1 from activities y
            where y.user_id = p_user_id and y.discarded_at is null
              and coalesce(y.duplicate_of, y.id) = o.id
              and y.fit_file_id = a.fit_file_id)
         and exists (
           select 1 from activities x
             join activities y on y.user_id = x.user_id and y.source = x.source
            where x.user_id = p_user_id and x.discarded_at is null and y.discarded_at is null
              and coalesce(x.duplicate_of, x.id) = a.id
              and coalesce(y.duplicate_of, y.id) = o.id) then
        return;
      end if;
    end if;

    -- Equal fidelity keeps the other row, as an insert would.
    if a.fidelity > o.fidelity then
      v_winner := a.id; v_loser := o.id;
    else
      v_winner := o.id; v_loser := a.id;
    end if;

    -- The owner's annotations belong to the effort: the winner keeps its own
    -- and takes the other's only where it has none.
    update activities w
       set duplicate_of       = null,
           perceived_rpe      = coalesce(w.perceived_rpe, l.perceived_rpe),
           rpe_recorded_at    = case when w.perceived_rpe is not null then w.rpe_recorded_at else l.rpe_recorded_at end,
           planned_workout_id = coalesce(w.planned_workout_id, l.planned_workout_id),
           name               = coalesce(w.name, l.name),
           sport              = case when w.sport is not distinct from canonical_sport(w.sport_raw)
                                      and l.sport is distinct from canonical_sport(l.sport_raw)
                                     then l.sport else w.sport end
      from activities l
     where w.id = v_winner and l.id = v_loser and w.user_id = p_user_id and l.user_id = p_user_id;
    update activities
       set duplicate_of = v_winner
     where user_id = p_user_id
       and (id = v_loser or duplicate_of = v_loser)
       and id <> v_winner;

    if v_winner <> p_activity_id then
      return;
    end if;
    -- It won, and may match a further row: each pass hides one canonical
    -- row, so this ends.
  end loop;
end
$$;

comment on function public.regroup_activity(uuid, uuid) is
  'Re-applies the duplicate rule to a held activity whose measurements changed (ST-56). Call it '
  'holding the athlete''s activities_dedup advisory lock; attach_activity_file does.';

create or replace function public.attach_activity_file(p_user_id uuid, p_activity_id uuid, p_row jsonb)
returns boolean
language plpgsql
set search_path = public, pg_temp
as $$
begin
  -- mark_duplicate_activity's key: one import at a time per athlete.
  perform pg_advisory_xact_lock(hashtextextended('activities_dedup:' || p_user_id::text, 0));
  -- Measurements only: never the name or another annotation of the owner's.
  -- Guarded on "still no file", so two imports racing cannot both rewrite it.
  update activities a
     set sport_raw = r.sport_raw, started_at = r.started_at, elapsed_s = r.elapsed_s,
         moving_s = r.moving_s, distance_m = r.distance_m, ascent_m = r.ascent_m,
         descent_m = r.descent_m, avg_hr = r.avg_hr, max_hr = r.max_hr,
         avg_power_w = r.avg_power_w, avg_cadence = r.avg_cadence, origin = r.origin,
         fidelity = r.fidelity, source_device = r.source_device, power_source = r.power_source,
         fit_file_id = r.fit_file_id, raw_sha256 = r.raw_sha256, raw_file_path = r.raw_file_path
    from jsonb_populate_record(null::activities, p_row) r
   where a.id = p_activity_id and a.user_id = p_user_id and a.raw_file_path is null;
  if not found then
    return false;
  end if;
  perform regroup_activity(p_user_id, p_activity_id);
  return true;
end
$$;

comment on function public.attach_activity_file(uuid, uuid, jsonb) is
  'endurance-sync: a held summary takes its file''s measurements and is matched again, under the '
  'lock an insert takes (ST-56). False when the row already has a file or is not this athlete''s.';

revoke all on function public.regroup_activity(uuid, uuid) from public, anon, authenticated;
revoke all on function public.attach_activity_file(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.regroup_activity(uuid, uuid) to service_role;
grant execute on function public.attach_activity_file(uuid, uuid, jsonb) to service_role;

-- Pairs an earlier attach left live are counted, not merged: hiding a real
-- training day by a rule applied unseen is worse than a visible double count.
-- Counts only (public deploy logs).
do $$
declare
  n int;
begin
  select count(*) into n
    from (select 1 from activities
           where fit_file_id is not null and discarded_at is null and duplicate_of is null
           group by user_id, fit_file_id having count(*) > 1) d;
  if n > 0 then
    raise warning 'ST-56: % recordings (one FIT file id) are held live more than once', n;
  end if;
end
$$;
