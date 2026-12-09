-- A cap on OPEN coach proposals per athlete (ST-183, audit D-10). Branch:
-- fix/aud-low-functions.
--
-- propose_season, propose_injury_episode and record_disruption deduplicate
-- only an EXACT repeat, so a coach steered by injected text (a screenshot, a
-- pasted file) could write proposals without end: every one is a card the
-- athlete must dismiss by hand, and nothing about them is ever deleted. The
-- service role bypasses RLS, so the bound is a trigger, binding every writer
-- rather than one tool.
--
-- What counts: a row still waiting for the athlete (confirmed_at and
-- dismissed_at both null). Only a coach row can be in that state; what the
-- athlete writes is confirmed by writing it, so the app's own inserts never
-- reach the count and are never refused. A season draft counts only while it
-- can still be confirmed, i.e. while it was drafted against the live plan: a
-- draft made stale by a plan change can only be dismissed, and must not block
-- the next one forever.
--
-- The caps, per athlete:
--   season_proposals   5   Drafts are immutable, so each revision asked for
--                          in one conversation is a new draft. Five covers a
--                          draft, an alternative and a few revisions; more is
--                          a backlog of whole-season cards nobody compares.
--   symptom_episodes  10   One telling of an injury history can name several
--                          episodes at once (ST-108 began with three in one
--                          message); ten covers a full history, still one
--                          screen of cards.
--   disruptions       10   Backdated illness, travel and gaps told together:
--                          the same reasoning and bound.
-- At the cap the insert is refused with SQLSTATE 54000 (program_limit_exceeded)
-- and a message and hint written for the model, which the tools return as is.
-- Confirming or dismissing any waiting row makes room again.
--
-- Concurrent proposals for one athlete serialize on a transaction advisory
-- lock per table and athlete, so two racing inserts cannot both pass at
-- cap - 1.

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
  'BEFORE INSERT on season_proposals, symptom_episodes and disruptions: refuses a new '
  'PENDING row (54000) once the athlete has 5 season drafts against the live plan, or 10 '
  'injury or disruption proposals, waiting. Confirmed rows are never counted or refused. ST-183.';

create trigger season_proposals_open_cap
  before insert on season_proposals
  for each row execute function public.cap_open_proposals();

create trigger symptom_episodes_open_cap
  before insert on symptom_episodes
  for each row execute function public.cap_open_proposals();

create trigger disruptions_open_cap
  before insert on disruptions
  for each row execute function public.cap_open_proposals();
