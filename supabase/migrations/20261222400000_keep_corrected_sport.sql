-- BE-107 follow-up: a sport the athlete corrected survives a new source label.
--
-- activities.sport is mapped from sport_raw; the owner may correct it. A
-- correction has one definition everywhere, and no column of its own:
--
--     sport is distinct from canonical_sport(sport_raw)
--
-- Promotion and regrouping used it. The trigger that re-maps sport when
-- sport_raw changes did not, so any new label overwrote the correction. That
-- was every attached file: Garmin's summary says "running" where its own FIT
-- says "running:generic".
--
-- What the definition cannot see: an athlete who chose the sport the source
-- already said, or whose correction a later label agreed with, looks
-- uncorrected, and the next label is followed. Corrections already overwritten
-- left no trace either, so nothing held is changed here.

create or replace function activities_fill_ingest_fields() returns trigger
  language plpgsql
  set search_path = public, pg_temp
  as $$
  begin
    if tg_op = 'INSERT' then
      if new.sport_raw is null then
        new.sport_raw := new.sport;
      end if;
      new.sport := canonical_sport(new.sport_raw);
      -- A signed-in client writes only manual and fit_upload rows (RLS). It
      -- does not get to pick a fidelity that would make its row canonical over
      -- a synced one, nor an origin.
      if auth.uid() is not null then
        new.origin := case new.source when 'manual' then 'manual' else 'athlete_file' end;
        new.fidelity := 0;
      elsif new.origin is null then
        new.origin := case new.source
          when 'garmin'        then 'garmin_api'
          when 'intervals_icu' then 'intervals_icu'
          when 'strava'        then 'strava'
          when 'manual'        then 'manual'
          else 'athlete_file' end;
      end if;
    elsif new.sport_raw is distinct from old.sport_raw then
      -- A new label from the source (only the sync can write one): an attached
      -- file, or a type renamed upstream and re-synced. The owner's correction
      -- outlives it, whatever sport the statement carries.
      new.sport := case when old.sport is distinct from canonical_sport(old.sport_raw)
                        then old.sport else canonical_sport(new.sport_raw) end;
    end if;
    return new;
  end
  $$;

-- regroup_activity as in 20261222200200, with three changes that keeping the
-- correction needs: the match falls back to the source's own sport; the later
-- annotations win when a hidden copy takes over (before, its stale correction
-- was erased by accident); and sport follows the same precedence.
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
  v_match uuid;
  v_first uuid;       -- whose annotations win; the other's fill the gaps
  v_hidden boolean;
begin
  loop
    select * into a from activities
     where id = p_activity_id and user_id = p_user_id for update;
    if not found or a.discarded_at is not null then
      return;
    end if;

    v_hidden := a.duplicate_of is not null;
    if v_hidden then
      -- Hidden already (another copy landed first): it stays, unless its new
      -- fidelity outranks the row that hides it.
      select * into o from activities
       where id = a.duplicate_of and user_id = p_user_id for update;
      if not found or o.discarded_at is not null or a.fidelity <= o.fidelity then
        return;
      end if;
    else
      v_match := find_activity_match(a);
      if v_match is null then
        -- The matcher compares sports. The athlete's correction is not what
        -- the other copy was labelled with, so ask again with the source's own.
        a.sport := canonical_sport(a.sport_raw);
        v_match := find_activity_match(a);
      end if;
      select * into o from activities
       where id = v_match and user_id = p_user_id for update;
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

    -- The owner's annotations belong to the effort. Of two live copies the
    -- winner keeps its own and the other's fill the gaps. A copy that was
    -- hidden holds what was said before it was: the live row's are the later.
    v_first := case when v_hidden then o.id else v_winner end;
    update activities w
       set duplicate_of       = null,
           perceived_rpe      = coalesce(f.perceived_rpe, s.perceived_rpe),
           rpe_recorded_at    = case when f.perceived_rpe is not null then f.rpe_recorded_at else s.rpe_recorded_at end,
           planned_workout_id = coalesce(f.planned_workout_id, s.planned_workout_id),
           name               = coalesce(f.name, s.name),
           -- A correction, else the winner's own source. A hidden copy's is
           -- not used: the live row had it, so its absence there is later.
           sport              = case when f.sport is distinct from canonical_sport(f.sport_raw) then f.sport
                                     when not v_hidden
                                      and s.sport is distinct from canonical_sport(s.sport_raw) then s.sport
                                     else canonical_sport(w.sport_raw) end
      from activities f, activities s
     where w.id = v_winner and f.id = v_first
       and s.id = case when v_first = v_winner then v_loser else v_winner end
       and w.user_id = p_user_id and f.user_id = p_user_id and s.user_id = p_user_id;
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
