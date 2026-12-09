-- The open-proposal cap (ST-183) on four more coach-proposal tables (#116).
-- Branch: fix/proposal-caps-more-tables.
--
-- cap_open_proposals() (20261208080000) bounds waiting season drafts, injury
-- proposals and disruption proposals. adaptation_proposals,
-- phase_transitions, activity_annotations and race_debriefs have the same
-- shape and the same hole: a coach row lands with confirmed_at and
-- dismissed_at null, their tools dedupe an exact repeat at most, and text
-- injected into the coach (a screenshot, a pasted file) could still write
-- cards without end. Same trigger, same refusal (54000, a message and hint for
-- the model), four more branches. The body is the live definition
-- (20261208161000, TP-6, which added zone_sets to 20261208080000's three;
-- pg_get_functiondef on the replayed chain) with those branches added; nothing
-- in the first four changes.
--
-- What counts is what the athlete sees waiting: the rows of each table's
-- proposals view. The athlete's own write is confirmed by writing it (the
-- column default, and each table's athlete_confirmed CHECK), so it returns
-- before the count and is never refused.
--   adaptation_proposals  every pending row, stale ones included
--                         (v_adaptation_proposals lists them, stale = true,
--                         for the athlete to clear). Time, not the athlete,
--                         makes one stale, so leaving them out would turn the
--                         cap into a daily rate.
--   phase_transitions     pending rows of the LIVE plan
--                         (v_phase_transition_proposals): one against a
--                         superseded plan can only be dismissed and is no
--                         longer shown, the season-draft reasoning. The guard
--                         refuses a new row against a superseded plan, so a
--                         writer cannot step around the count that way.
--   activity_annotations  every pending row (v_activity_annotation_proposals).
--   race_debriefs         pending rows on an event not discarded
--                         (v_race_debrief_proposals hides the rest, so they
--                         could never be cleared). The guard refuses a new row
--                         on a discarded event.
--
-- The caps, per athlete:
--   adaptation_proposals  8   One scope (kind, side, lift, dates) is one card
--                             by uq_adaptation_proposals_pending; a deload, a
--                             load change for each main lift and a running
--                             change is about eight.
--   phase_transitions     6   The tool dates a change up to 90 days ahead: two
--                             or three planned moves on each side (strength,
--                             running) of one season.
--   activity_annotations 10   A week of activities, doubles included, told in
--                             one message after a trip; the injury and
--                             disruption bound, still one screen of cards.
--   race_debriefs         5   One per race: a few races told at once, or one
--                             race revised twice before it was confirmed.
--
-- An exact repeat of a waiting adaptation's scope is not a new card: the
-- pending index refuses it with 23505, which propose_deload and
-- propose_adjustment answer with the stored row. It goes on to that index
-- uncounted, so a retry reads the same at the cap as below it. (The other
-- tools find their exact repeat before inserting.)
--
-- Locking is unchanged: one transaction advisory lock per table and athlete,
-- taken only for a pending insert, after the table's guard has run (triggers
-- fire in name order: *_guard before *_open_cap). A pending row is only ever
-- the service role's (the athlete's RLS insists on proposed_by = 'athlete',
-- whose CHECK insists on a confirmation), and the service role takes none of
-- the per-athlete locks the annotation, debrief (20261208220000) and phase
-- guards hold for the athlete's own confirmations, so the two never wait on
-- each other in opposite orders.
--
-- No column changes, so no synced stream's shape changes (sync contract
-- section 9): no sync.stream_changed.

create or replace function public.cap_open_proposals()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_cap  int;
  v_open int;
  v_live uuid;
  v_what text;
begin
  if new.confirmed_at is not null or new.dismissed_at is not null then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    hashtextextended('open_proposals:' || tg_table_name || ':' || new.user_id::text, 0));

  if tg_table_name = 'season_proposals' then
    v_cap := 5;
    v_what := 'season drafts';
    select id into v_live from training_plans
     where user_id = new.user_id and superseded_at is null;
    select count(*) into v_open from season_proposals
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null
       and live_plan_id is not distinct from v_live;
  elsif tg_table_name = 'symptom_episodes' then
    v_cap := 10;
    v_what := 'injury proposals';
    select count(*) into v_open from symptom_episodes
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'disruptions' then
    v_cap := 10;
    v_what := 'disruption proposals';
    select count(*) into v_open from disruptions
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'zone_sets' then
    v_cap := 8;
    v_what := 'zone set proposals';
    select count(*) into v_open from zone_sets
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'adaptation_proposals' then
    if exists (
         select 1 from adaptation_proposals a
          where a.user_id = new.user_id and a.kind = new.kind and a.modality = new.modality
            and coalesce(a.exercise_id, '') = coalesce(new.exercise_id, '')
            and a.starts_on = new.starts_on and a.ends_on = new.ends_on
            and a.confirmed_at is null and a.dismissed_at is null) then
      return new; -- uq_adaptation_proposals_pending refuses it (23505)
    end if;
    v_cap := 8;
    v_what := 'adaptation proposals';
    select count(*) into v_open from adaptation_proposals
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'phase_transitions' then
    v_cap := 6;
    v_what := 'phase change proposals';
    select count(*) into v_open
      from phase_transitions pt
      join training_plans tp on tp.id = pt.plan_id and tp.user_id = pt.user_id
     where pt.user_id = new.user_id and pt.confirmed_at is null and pt.dismissed_at is null
       and tp.superseded_at is null;
  elsif tg_table_name = 'activity_annotations' then
    v_cap := 10;
    v_what := 'annotation proposals';
    select count(*) into v_open from activity_annotations
     where user_id = new.user_id and confirmed_at is null and dismissed_at is null;
  elsif tg_table_name = 'race_debriefs' then
    v_cap := 5;
    v_what := 'race debrief proposals';
    select count(*) into v_open
      from race_debriefs d
      join events e on e.id = d.event_id and e.user_id = d.user_id
     where d.user_id = new.user_id and d.confirmed_at is null and d.dismissed_at is null
       and e.discarded_at is null;
  else
    raise exception 'cap_open_proposals() is not defined for %', tg_table_name
      using errcode = '0A000';
  end if;

  if v_open >= v_cap then
    raise exception 'the athlete already has % % waiting, the most allowed at once', v_open, v_what
      using errcode = '54000',
            hint = 'Nothing was written. Ask them to confirm or dismiss the waiting ones in the app, then propose again.';
  end if;
  return new;
end;
$$;

revoke all on function public.cap_open_proposals() from public, anon, authenticated;

comment on function public.cap_open_proposals() is
  'BEFORE INSERT on the coach-proposal tables: refuses a new PENDING row (54000) once the '
  'athlete has this many waiting: 5 season drafts against the live plan, 10 injury, 10 '
  'disruption, 8 zone set, 8 adaptation, 6 phase change (live plan), 10 annotation, 5 race '
  'debrief (event not discarded) proposals. Confirmed rows are never counted or refused. '
  'ST-183; zone_sets TP-6; the last four #116.';

create trigger adaptation_proposals_open_cap
  before insert on adaptation_proposals
  for each row execute function public.cap_open_proposals();

create trigger phase_transitions_open_cap
  before insert on phase_transitions
  for each row execute function public.cap_open_proposals();

create trigger activity_annotations_open_cap
  before insert on activity_annotations
  for each row execute function public.cap_open_proposals();

create trigger race_debriefs_open_cap
  before insert on race_debriefs
  for each row execute function public.cap_open_proposals();
