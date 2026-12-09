-- TP-9 (ST-128): proposal provenance and the outcome check-back.
-- Branch: feat/tp9-provenance.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- sections 5.1 (outcome evaluation is code), 5.4 (provenance and check-back)
-- and 8 (the data model). Decision: docs/decisions.md 2026-12-09, "Proposal
-- provenance and outcome check-back (TP-9, ST-128)".
--
-- Every number here is a SNAPSHOT, never a current metric: the provenance on
-- a proposal says how it was made, and an outcome says what the log showed on
-- the check-back date. Both are frozen like coach_observations.evidence. No
-- view, chart or tool may read them as today's numbers.
--
-- 1. adaptation_proposals gains its provenance, written by the server at
--    insert (the MCP proposal tools), never by the model:
--      state_doc_sha256, state_version  SHA-256 of the canonical JSON of
--                                       coach_state(user) at insert, and its
--                                       state_version
--      prompt_version, model_id         the in-app coach's PROMPT_VERSION and
--                                       model, carried by the turn's token;
--                                       NULL when the caller is not the
--                                       in-app coach (Claude Desktop, OAuth):
--                                       never guessed
--      allowed_actions, chosen_action_id  the engine's allowed actions for
--                                       the sides the proposal changes, as
--                                       checked, and the one it matched
--      cited_evidence_ids               the ids the proposal cites; each must
--                                       be an item id or a rule in its frozen
--                                       evidence (checked here)
--      check_back_on                    when its outcome is measured: ends_on
--                                       + 7 unless the writer says otherwise
--    Nullable with no defaults: NULL means written before TP-9 (or, for the
--    first four, not known). An athlete's own adaptation carries none of the
--    provenance (the guard refuses it), and the guard keeps every one of them
--    fixed once written, like the rest of the row.
-- 2. guard_adaptation_proposal() rebuilt from pg_get_functiondef of the
--    replayed chain (20261207080200, not replaced since) with three changes:
--    the insert sets check_back_on, refuses provenance on an athlete row, and
--    the update pins the new columns. cap_open_proposals() is not touched.
-- 3. mcp_tokens and coach_usage carry the coach's prompt version and model.
-- 4. adaptation_outcomes: the frozen outcome of a confirmed adaptation, one
--    per proposal, append-only. Owner select; the check-back job is the one
--    writer (it runs as the scheduler; the service role may run it too).
-- 5. evaluate_adaptation_outcomes(): the daily check-back job, and
--    adaptation_outcome_measures(): the fixed measurement set per kind.
--    Measurements only: counts, means with their n, positions against a band.
--    No ratio, no score, no verdict word.
-- 6. export_catalogue() gains adaptation_outcomes; sync registers it.

-- 1. PROVENANCE COLUMNS ---------------------------------------------------------

-- The ids an evidence snapshot lets a proposal cite: every item's `id` and
-- every rule in its `rule_evidence`. Immutable: it reads only its arguments.
create or replace function public.adaptation_evidence_cites(p_evidence jsonb, p_cited text[])
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(
    p_cited is null
    or (cardinality(p_cited) between 1 and 10
        and not exists (
          select 1 from unnest(p_cited) c
           where c is null
              or char_length(c) not between 1 and 120
              or not (jsonb_path_exists(p_evidence, '$.items[*] ? (@.id == $id)', jsonb_build_object('id', c))
                      or jsonb_path_exists(p_evidence, '$.rule_evidence[*] ? (@.rule == $id)',
                                           jsonb_build_object('id', c))))),
    false)
$$;

comment on function public.adaptation_evidence_cites(jsonb, text[]) is
  'TP-9: true when every cited id (1 to 10 of them) is an item id or a rule key in the frozen evidence. '
  'A CHECK on adaptation_proposals; NULL cites nothing (written before TP-9).';

-- Whether an action id is one of the snapshot's actions, on any side.
create or replace function public.adaptation_action_listed(p_allowed jsonb, p_action text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(
    p_action is null
    or (p_allowed is not null
        and jsonb_path_exists(p_allowed, '$.sides.*.actions[*] ? (@.id == $id)', jsonb_build_object('id', p_action))),
    false)
$$;

comment on function public.adaptation_action_listed(jsonb, text) is
  'TP-9: true when the chosen action id is one of the allowed actions the proposal was checked against.';

alter table adaptation_proposals
  add column state_doc_sha256   text,
  add column state_version      int,
  add column prompt_version     text,
  add column model_id           text,
  add column allowed_actions    jsonb,
  add column chosen_action_id   text,
  add column cited_evidence_ids text[],
  add column check_back_on      date;

alter table adaptation_proposals
  add constraint adaptation_proposals_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  add constraint adaptation_proposals_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  add constraint adaptation_proposals_model_id check (
    model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$'),
  add constraint adaptation_proposals_allowed_actions check (
    allowed_actions is null
    or coalesce(jsonb_typeof(allowed_actions) = 'object'
                and jsonb_typeof(allowed_actions -> 'sides') = 'object'
                and pg_column_size(allowed_actions) <= 16384, false)),
  add constraint adaptation_proposals_chosen_action check (
    chosen_action_id is null
    or (char_length(chosen_action_id) between 1 and 200
        and public.adaptation_action_listed(allowed_actions, chosen_action_id))),
  add constraint adaptation_proposals_cites check (public.adaptation_evidence_cites(evidence, cited_evidence_ids)),
  -- The outcome is measured over complete days after the window: at least one.
  add constraint adaptation_proposals_check_back check (
    check_back_on is null or check_back_on between ends_on + 2 and ends_on + 56);

comment on column adaptation_proposals.state_doc_sha256 is
  'TP-9: SHA-256 (hex) of the canonical JSON (sorted keys) of coach_state(user_id) when the server wrote the '
  'proposal. With state_version. A fingerprint of what the engine said, never a metric.';
comment on column adaptation_proposals.prompt_version is
  'TP-9: the in-app coach''s PROMPT_VERSION, from the turn''s token. NULL when the caller is not the in-app coach.';
comment on column adaptation_proposals.model_id is
  'TP-9: the model the in-app coach called for the turn, from the turn''s token. NULL when the caller is not the '
  'in-app coach (a long-lived token or an OAuth client): the server does not know which model it is, so it '
  'stores nothing rather than a guess.';
comment on column adaptation_proposals.allowed_actions is
  'TP-9: guardrail_allowed_actions for each side the proposal changes, as the server checked it ({on, sides: '
  '{strength|running: {scope, actions, held, not_evaluable}}}). A frozen snapshot, never today''s list.';
comment on column adaptation_proposals.chosen_action_id is
  'TP-9: the allowed action the change fell inside (a one-lift load change), else NULL.';
comment on column adaptation_proposals.cited_evidence_ids is
  'TP-9: the evidence ids the proposal cites, each an item id or a rule in its frozen evidence (CHECK).';
comment on column adaptation_proposals.check_back_on is
  'TP-9: the date its outcome is measured (adaptation_outcomes), over the complete days before it. Default '
  'ends_on + 7, set at insert. NULL: written before TP-9, never evaluated.';

-- 2. THE GUARD ------------------------------------------------------------------
-- pg_get_functiondef of the replayed chain (20261207080200), with the TP-9
-- additions marked. Everything else is as it was.
create or replace function public.guard_adaptation_proposal()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_today date;
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms an adaptation, in the app.';
    end if;
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed adaptation'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'', confirmed_at null) instead.';
      end if;
      -- The same rule as confirming later: a window already over cannot be
      -- confirmed into force, whether by UPDATE or by a confirmed INSERT.
      v_today := (now() at time zone app_tz(new.user_id))::date;
      if new.ends_on < v_today then
        raise exception 'this adaptation''s window ended on %; it cannot be confirmed', new.ends_on
          using errcode = '23514';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    -- The scope belongs to the same athlete. phase_id is pinned by its
    -- composite key; a disruption is checked here (its table has no
    -- (id, user_id) key to point at).
    if new.disruption_id is not null and not exists (
         select 1 from disruptions d where d.id = new.disruption_id and d.user_id = new.user_id) then
      raise exception 'disruption % is not this athlete''s', new.disruption_id using errcode = '23514';
    end if;
    -- TP-9: provenance is the server's record of how a COACH proposal was
    -- made. An athlete's own adaptation has none to claim.
    if new.proposed_by = 'athlete'
       and num_nonnulls(new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id,
                        new.allowed_actions, new.chosen_action_id, new.cited_evidence_ids) > 0 then
      raise exception 'provenance is the server''s record of a coach proposal; an athlete''s own adaptation carries none'
        using errcode = '23514';
    end if;
    -- TP-9: the outcome is measured a week after the window, unless the
    -- writer says otherwise (the CHECK bounds it).
    new.check_back_on := coalesce(new.check_back_on, new.ends_on + 7);
    return new;
  end if;

  -- TP-9: the provenance columns are part of the row as written.
  if (new.id, new.user_id, new.kind, new.modality, new.exercise_id, new.phase_id, new.disruption_id,
      new.starts_on, new.ends_on, new.change, new.explanation, new.evidence, new.guardrail,
      new.proposed_by, new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id, new.allowed_actions,
      new.chosen_action_id, new.cited_evidence_ids, new.check_back_on)
     is distinct from
     (old.id, old.user_id, old.kind, old.modality, old.exercise_id, old.phase_id, old.disruption_id,
      old.starts_on, old.ends_on, old.change, old.explanation, old.evidence, old.guardrail,
      old.proposed_by, old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id, old.allowed_actions,
      old.chosen_action_id, old.cited_evidence_ids, old.check_back_on) then
    raise exception 'an adaptation proposal is decided as written; propose a new one'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed adaptation stays confirmed' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses an adaptation'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
      -- A proposal whose window has passed describes a week that is over.
      v_today := (now() at time zone app_tz(old.user_id))::date;
      if old.ends_on < v_today then
        raise exception 'this proposal''s window ended on %; it can only be dismissed', old.ends_on
          using errcode = '23514', hint = 'Ask the coach for a fresh proposal from today''s data.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    else
      new.dismissed_at := now();
      new.confirmed_by := null;
    end if;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke all on function public.guard_adaptation_proposal() from public, anon, authenticated;

-- 3. THE TURN'S TOKEN AND USAGE ROW CARRY THE PROMPT AND MODEL -------------------
--
-- The MCP server knows its caller only by the token. The in-app coach mints a
-- short-lived token per turn (expires_at set) and now writes on it the prompt
-- version and the model it is about to call, so a proposal made during the
-- turn can say both. A long-lived token (a person's Claude Desktop) never
-- claims either: the server cannot know which model is behind it.
alter table mcp_tokens
  add column prompt_version text,
  add column model_id       text;
alter table mcp_tokens
  add constraint mcp_tokens_provenance_short_lived check (
    (prompt_version is null and model_id is null) or expires_at is not null),
  add constraint mcp_tokens_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  add constraint mcp_tokens_model_id check (
    model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$');

comment on column mcp_tokens.prompt_version is
  'TP-9: the in-app coach''s PROMPT_VERSION for the turn this short-lived token serves. NULL on every '
  'long-lived token.';
comment on column mcp_tokens.model_id is
  'TP-9: the model the in-app coach called for the turn this short-lived token serves. NULL on every '
  'long-lived token.';

-- The turn's own record (TP-8 put it in the structured log until this column).
alter table coach_usage add column prompt_version text;
alter table coach_usage
  add constraint coach_usage_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');
comment on column coach_usage.prompt_version is
  'TP-9: the system prompt''s PROMPT_VERSION that answered the turn. NULL for rows before TP-9 and for '
  'extraction rows.';

-- 4. ADAPTATION OUTCOMES ----------------------------------------------------------

create or replace function public.adaptation_outcome_valid(p jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(
       p is not null
       and jsonb_typeof(p) = 'object'
       and jsonb_typeof(p -> 'version') = 'number'
       and jsonb_typeof(p -> 'kind') = 'string'
       and jsonb_typeof(p -> 'windows') = 'object'
       and jsonb_typeof(p -> 'measures') = 'object'
       and jsonb_typeof(p -> 'not_evaluable') = 'array'
       and pg_column_size(p) <= 16384,
       false)
$$;

create table adaptation_outcomes (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  proposal_id  uuid not null,
  -- The athlete's local date the job measured it on (on or after
  -- check_back_on; the measured windows are in the outcome).
  evaluated_on date not null,
  outcome      jsonb not null
    constraint adaptation_outcomes_outcome_shape check (public.adaptation_outcome_valid(outcome)),
  created_at   timestamptz not null default now(),
  constraint adaptation_outcomes_proposal_fkey
    foreign key (proposal_id, user_id) references adaptation_proposals (id, user_id),
  -- One outcome per proposal. A proposal id belongs to one athlete (the
  -- foreign key), so this is one per proposal; its index covers the key.
  constraint adaptation_outcomes_one_per_proposal unique (proposal_id, user_id)
);

create index idx_adaptation_outcomes_user on adaptation_outcomes (user_id, evaluated_on desc);

comment on table adaptation_outcomes is
  'TP-9: the frozen outcome of a confirmed adaptation, measured on its check_back_on by '
  'evaluate_adaptation_outcomes(): counts, means with their n and positions against a band, per the '
  'proposal''s kind. Never a verdict, a ratio or a score, and never read as a current metric (the '
  'coach_observations.evidence rule). Append-only: the job is the one writer, nothing updates or deletes '
  'a row (an account deletion cascades). Owner select.';
comment on column adaptation_outcomes.outcome is
  'The measurements as the log stood on evaluated_on, over fixed windows around the proposal. A memory of a '
  'metric, never a live one.';

alter table adaptation_outcomes enable row level security;
create policy adaptation_outcomes_select on adaptation_outcomes
  for select to authenticated using (user_id = (select auth.uid()));

-- The writers, decided: the check-back job, run by pg_cron as the scheduler
-- (the table's owner) or by an operator as the service role. A client reads;
-- nobody updates or deletes.
revoke all on adaptation_outcomes from public, anon, authenticated, service_role;
grant select on adaptation_outcomes to authenticated;
grant select, insert on adaptation_outcomes to service_role;

-- Append-only beyond the grants: an UPDATE is refused, and so is a DELETE
-- unless it cascades from the athlete's account (an RI action runs it from
-- inside a trigger, at depth 2).
create or replace function public.refuse_outcome_rewrite()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'DELETE' and pg_trigger_depth() > 1 then
    return old;
  end if;
  raise exception 'an adaptation outcome is a frozen measurement; it is never rewritten or deleted'
    using errcode = '23514';
end;
$$;

revoke all on function public.refuse_outcome_rewrite() from public, anon, authenticated;

create trigger adaptation_outcomes_append_only
  before update or delete on adaptation_outcomes
  for each row execute function public.refuse_outcome_rewrite();

-- 5. THE MEASUREMENTS AND THE CHECK-BACK JOB ----------------------------------------
--
-- Windows, in the athlete's local dates (app_tz):
--   before  the 28 days before starts_on
--   during  starts_on .. ends_on (the adaptation)
--   after   ends_on + 1 .. check_back_on - 1 (complete days only)
-- What each kind measures (spec 5.4, the outcome sets):
--   every kind    sessions done per window: finished lifts on a lifting side;
--                 runs on a running side, with the runs the athlete's
--                 data-origin policy keeps from the model counted apart
--   deload        e1RM: the best in `before` and in `after` per affected lift,
--                 and where `after` sits against +-5% of `before` (TP-3's
--                 band); RPE at a fixed load; energy means with n; pain trend
--   load_adjustment  the rep floor: working sets at a reps prescription that
--                 reached reps_min, beside all of them (two counts); RPE at a
--                 fixed load
--   volume_adjustment  working sets per window (lifting); run minutes per
--                 window (running); energy means with n
--   detraining_replan  the long run: the longest run since starts_on beside
--                 the longest in the 56 days before, and whether it reached
--                 it (yes/no); pain trend
--   illness_swap, stress_swap  energy means with n
-- Affected lifts: the proposal's lift, else the four lifts with the most e1RM
-- sets in `before`, visible to the athlete. RPE at a fixed load: per lift, the
-- heaviest load with a rated working set both before and since starts_on; the
-- hardest and latest rating there and how many sets were rated. An RPE is
-- never averaged, and an unrated set is never read as easy. A run the model
-- may not read is counted, never measured.
create or replace function public.adaptation_outcome_measures(p_proposal uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  p          adaptation_proposals%rowtype;
  v_tz       text;
  b_from     date;
  b_to       date;
  d_from     date;
  d_to       date;
  a_from     date;
  a_to       date;
  v_strength boolean;
  v_running  boolean;
  v_lifts    text[];
  v_m        jsonb := '{}'::jsonb;
  v_not      jsonb := '[]'::jsonb;
  v_x        jsonb;
begin
  select * into p from adaptation_proposals where id = p_proposal;
  if not found or p.check_back_on is null then
    return null;
  end if;
  v_tz := app_tz(p.user_id);
  b_from := p.starts_on - 28;
  b_to := p.starts_on - 1;
  d_from := p.starts_on;
  d_to := p.ends_on;
  a_from := p.ends_on + 1;
  a_to := p.check_back_on - 1;
  v_strength := p.modality in ('strength', 'both');
  v_running := p.modality in ('running', 'both');

  -- Sessions done, every kind.
  if v_strength then
    select jsonb_build_object(
             'before', count(*) filter (where x.d between b_from and b_to),
             'during', count(*) filter (where x.d between d_from and d_to),
             'after',  count(*) filter (where x.d between a_from and a_to))
      into v_x
      from (select (s.started_at at time zone v_tz)::date as d
              from sessions s
             where s.user_id = p.user_id and s.discarded_at is null and s.ended_at is not null
               and (s.started_at at time zone v_tz)::date between b_from and a_to
               and exists (select 1 from v_live_sets ls where ls.session_id = s.id and ls.user_id = p.user_id)) x;
    v_m := v_m || jsonb_build_object('lifting_sessions', v_x);
  end if;
  if v_running then
    select jsonb_build_object(
             'before', jsonb_build_object('runs', count(*) filter (where r.d between b_from and b_to and r.ok),
                                          'withheld_runs', count(*) filter (where r.d between b_from and b_to and not r.ok)),
             'during', jsonb_build_object('runs', count(*) filter (where r.d between d_from and d_to and r.ok),
                                          'withheld_runs', count(*) filter (where r.d between d_from and d_to and not r.ok)),
             'after',  jsonb_build_object('runs', count(*) filter (where r.d between a_from and a_to and r.ok),
                                          'withheld_runs', count(*) filter (where r.d between a_from and a_to and not r.ok)))
      into v_x
      from (select (a.started_at at time zone v_tz)::date as d, coalesce(el.model_eligible, false) as ok
              from v_live_activities a
              left join lateral (select me.model_eligible from v_activity_model_eligibility me
                                  where me.activity_id = a.id and me.user_id = a.user_id offset 0) el on true
             where a.user_id = p.user_id and is_running_sport(a.sport)
               and (a.started_at at time zone v_tz)::date between b_from and a_to) r;
    v_m := v_m || jsonb_build_object('runs', v_x);
  end if;

  -- The affected lifts (deload and load_adjustment on a lifting side).
  if v_strength and p.kind in ('deload', 'load_adjustment') then
    if p.exercise_id is not null then
      v_lifts := array[p.exercise_id];
    else
      select array_agg(t.exercise_id order by t.n desc, t.exercise_id)
        into v_lifts
        from (select e.exercise_id, count(*) as n
                from v_e1rm e
                join exercises x on x.id = e.exercise_id
                                and (x.source <> 'custom'
                                     or exists (select 1 from exercise_owners o
                                                 where o.exercise_id = x.id and o.user_id = p.user_id))
               where e.user_id = p.user_id
                 and (e.performed_at at time zone v_tz)::date between b_from and b_to
               group by e.exercise_id
               order by count(*) desc, e.exercise_id
               limit 4) t;
    end if;
    v_lifts := coalesce(v_lifts, '{}');
    if cardinality(v_lifts) = 0 then
      v_not := v_not || to_jsonb('lifts: no lift with an e1RM set in the 28 days before the adaptation'::text);
    end if;
  end if;

  -- e1RM against the band (deload).
  if v_strength and p.kind = 'deload' and cardinality(v_lifts) > 0 then
    select coalesce(jsonb_agg(jsonb_build_object(
             'exercise_id', l.exercise_id,
             'before_best_kg', l.b, 'before_sessions', l.bn,
             'after_best_kg', l.a, 'after_sessions', l.an,
             'band_kg', case when l.b is null then null
                             else jsonb_build_array(round(l.b * 0.95, 1), round(l.b * 1.05, 1)) end,
             'vs_band', case when l.b is null or l.a is null then 'not_evaluable'
                             when l.a < round(l.b * 0.95, 1) then 'below'
                             when l.a > round(l.b * 1.05, 1) then 'above'
                             else 'inside' end)
             order by array_position(v_lifts, l.exercise_id)), '[]'::jsonb)
      into v_x
      from (select u.exercise_id,
                   round(max(e.e1rm_kg) filter (where e.d between b_from and b_to), 1) as b,
                   count(distinct e.session_id) filter (where e.d between b_from and b_to) as bn,
                   round(max(e.e1rm_kg) filter (where e.d between a_from and a_to), 1) as a,
                   count(distinct e.session_id) filter (where e.d between a_from and a_to) as an
              from unnest(v_lifts) u(exercise_id)
              left join (select e.exercise_id, e.e1rm_kg, e.session_id,
                                (e.performed_at at time zone v_tz)::date as d
                           from v_e1rm e
                          where e.user_id = p.user_id and e.exercise_id = any(v_lifts)
                            and (e.performed_at at time zone v_tz)::date between b_from and a_to) e
                on e.exercise_id = u.exercise_id
             group by u.exercise_id) l;
    v_m := v_m || jsonb_build_object('e1rm', v_x);
  end if;

  -- RPE at a fixed load (deload, load_adjustment).
  if v_strength and p.kind in ('deload', 'load_adjustment') and cardinality(v_lifts) > 0 then
    with s as (
      select ls.exercise_id, ls.load_kg, ls.rpe, ls.performed_at,
             (ls.performed_at at time zone v_tz)::date as d
        from v_live_sets ls
       where ls.user_id = p.user_id and ls.exercise_id = any(v_lifts)
         and ls.set_type = 'working' and ls.load_kg is not null and ls.rpe is not null
         and (ls.performed_at at time zone v_tz)::date between b_from and a_to
    ), common as (
      select b.exercise_id, max(b.load_kg) as load_kg
        from (select distinct exercise_id, load_kg from s where d <= b_to) b
        join (select distinct exercise_id, load_kg from s where d >= d_from) a
          on a.exercise_id = b.exercise_id and a.load_kg = b.load_kg
       group by b.exercise_id
    )
    select coalesce(jsonb_agg(
             case when c.load_kg is null then
               jsonb_build_object('exercise_id', u.exercise_id,
                                  'not_evaluable', 'no load with a rated working set both before and since the adaptation')
             else
               jsonb_build_object(
                 'exercise_id', u.exercise_id, 'load_kg', c.load_kg,
                 'before', (select jsonb_build_object('rated_sets', count(*), 'rpe_hardest', max(s.rpe),
                                                      'rpe_latest', (array_agg(s.rpe order by s.performed_at desc))[1])
                              from s where s.exercise_id = u.exercise_id and s.load_kg = c.load_kg and s.d <= b_to),
                 'since', (select jsonb_build_object('rated_sets', count(*), 'rpe_hardest', max(s.rpe),
                                                     'rpe_latest', (array_agg(s.rpe order by s.performed_at desc))[1])
                             from s where s.exercise_id = u.exercise_id and s.load_kg = c.load_kg and s.d >= d_from))
             end
             order by array_position(v_lifts, u.exercise_id)), '[]'::jsonb)
      into v_x
      from unnest(v_lifts) u(exercise_id)
      left join common c on c.exercise_id = u.exercise_id;
    v_m := v_m || jsonb_build_object('rpe_at_load', v_x);
  end if;

  -- The rep floor (load_adjustment).
  if v_strength and p.kind = 'load_adjustment' then
    select jsonb_build_object(
             'during', jsonb_build_object('reached', count(*) filter (where q.d between d_from and d_to and q.hit),
                                          'sets', count(*) filter (where q.d between d_from and d_to)),
             'after',  jsonb_build_object('reached', count(*) filter (where q.d between a_from and a_to and q.hit),
                                          'sets', count(*) filter (where q.d between a_from and a_to)))
      into v_x
      from (select (ls.performed_at at time zone v_tz)::date as d, ls.reps >= rx.reps_min as hit
              from v_live_sets ls
              join prescriptions rx on rx.id = ls.prescription_id and rx.user_id = ls.user_id
             where ls.user_id = p.user_id and ls.set_type = 'working' and ls.reps is not null
               and rx.tracking = 'reps' and rx.reps_min is not null
               and (p.exercise_id is null or ls.exercise_id = p.exercise_id)
               and (ls.performed_at at time zone v_tz)::date between d_from and a_to) q;
    v_m := v_m || jsonb_build_object('rep_floor', v_x);
  end if;
  if p.kind = 'load_adjustment' and not v_strength then
    v_not := v_not || to_jsonb('rep floor and RPE at a fixed load measure lifting; this adjustment is running only'::text);
  end if;

  -- Working sets per window (volume_adjustment, lifting).
  if v_strength and p.kind = 'volume_adjustment' then
    select jsonb_build_object(
             'before', count(*) filter (where q.d between b_from and b_to),
             'during', count(*) filter (where q.d between d_from and d_to),
             'after',  count(*) filter (where q.d between a_from and a_to))
      into v_x
      from (select (ls.performed_at at time zone v_tz)::date as d
              from v_live_sets ls
             where ls.user_id = p.user_id and ls.set_type = 'working'
               and (p.exercise_id is null or ls.exercise_id = p.exercise_id)
               and (ls.performed_at at time zone v_tz)::date between b_from and a_to) q;
    v_m := v_m || jsonb_build_object('working_sets', v_x);
  end if;

  -- Run minutes per window (volume_adjustment, running): readable runs only.
  if v_running and p.kind = 'volume_adjustment' then
    select jsonb_build_object(
             'before', coalesce(round(sum(r.min) filter (where r.d between b_from and b_to and r.ok), 1), 0),
             'during', coalesce(round(sum(r.min) filter (where r.d between d_from and d_to and r.ok), 1), 0),
             'after',  coalesce(round(sum(r.min) filter (where r.d between a_from and a_to and r.ok), 1), 0))
      into v_x
      from (select (a.started_at at time zone v_tz)::date as d,
                   coalesce(a.moving_s, a.elapsed_s)::numeric / 60.0 as min,
                   coalesce(el.model_eligible, false) as ok
              from v_live_activities a
              left join lateral (select me.model_eligible from v_activity_model_eligibility me
                                  where me.activity_id = a.id and me.user_id = a.user_id offset 0) el on true
             where a.user_id = p.user_id and is_running_sport(a.sport)
               and (a.started_at at time zone v_tz)::date between b_from and a_to) r;
    v_m := v_m || jsonb_build_object('run_minutes', v_x);
  end if;

  -- The long run (detraining_replan, running).
  if v_running and p.kind = 'detraining_replan' then
    select jsonb_build_object(
             'reference_days', 56,
             'reference_longest_min', round(max(r.min) filter (where r.d < d_from and r.ok), 1),
             'since_longest_min', round(max(r.min) filter (where r.d >= d_from and r.ok), 1),
             'since_runs', count(*) filter (where r.d >= d_from and r.ok),
             'since_withheld_runs', count(*) filter (where r.d >= d_from and not r.ok),
             'completed',
               case
                 when max(r.min) filter (where r.d < d_from and r.ok) is null then null
                 when coalesce(max(r.min) filter (where r.d >= d_from and r.ok), 0)
                      >= max(r.min) filter (where r.d < d_from and r.ok) then true
                 when count(*) filter (where r.d >= d_from and not r.ok) > 0 then null
                 else false
               end)
      into v_x
      from (select (a.started_at at time zone v_tz)::date as d,
                   coalesce(a.moving_s, a.elapsed_s)::numeric / 60.0 as min,
                   coalesce(el.model_eligible, false) as ok
              from v_live_activities a
              left join lateral (select me.model_eligible from v_activity_model_eligibility me
                                  where me.activity_id = a.id and me.user_id = a.user_id offset 0) el on true
             where a.user_id = p.user_id and is_running_sport(a.sport)
               and (a.started_at at time zone v_tz)::date between p.starts_on - 56 and a_to) r;
    v_m := v_m || jsonb_build_object('long_run', v_x);
    if v_x -> 'completed' = 'null'::jsonb then
      v_not := v_not || to_jsonb(case when v_x -> 'reference_longest_min' = 'null'::jsonb
        then 'long run: no readable run in the 56 days before the replan to compare with'
        else 'long run: a run since the replan comes from a source the model may not read; it may be the long run'
      end);
    end if;
  end if;

  -- Energy means with n, per time-of-day bucket (deload, volume_adjustment,
  -- the swaps).
  if p.kind in ('deload', 'volume_adjustment', 'illness_swap', 'stress_swap') then
    select coalesce(jsonb_object_agg('energy_' || g.bucket, g.windows order by g.bucket), '{}'::jsonb)
      into v_x
      from (select q.bucket, jsonb_build_object(
                     'before', jsonb_build_object('mean', round(avg(q.energy) filter (where q.d between b_from and b_to), 2),
                                                  'n', count(*) filter (where q.d between b_from and b_to)),
                     'during', jsonb_build_object('mean', round(avg(q.energy) filter (where q.d between d_from and d_to), 2),
                                                  'n', count(*) filter (where q.d between d_from and d_to)),
                     'after',  jsonb_build_object('mean', round(avg(q.energy) filter (where q.d between a_from and a_to), 2),
                                                  'n', count(*) filter (where q.d between a_from and a_to))) as windows
              from (select l.bucket, l.energy::numeric as energy, l.local_date as d
                      from v_checkins_local l
                     where l.user_id = p.user_id and l.energy is not null
                       and l.local_date between b_from and a_to) q
             group by q.bucket) g;
    v_m := v_m || jsonb_build_object('feel', v_x);
    if v_x = '{}'::jsonb then
      v_not := v_not || to_jsonb('feel: no check-in energy in these windows; nothing reported is not fine'::text);
    end if;
  end if;

  -- Pain trend (deload, detraining_replan): confirmed episodes with a pain
  -- check in the windows, the last one before and the first and last since.
  if p.kind in ('deload', 'detraining_replan') then
    with pc as (
      select c.episode_id, c.nrs_0_10 as nrs, c.captured_at, (c.captured_at at time zone v_tz)::date as d
        from pain_checks c
        join symptom_episodes ep on ep.id = c.episode_id and ep.user_id = p.user_id
       where c.user_id = p.user_id and ep.confirmed_at is not null and ep.dismissed_at is null
         and (c.captured_at at time zone v_tz)::date between b_from and a_to
    ), per as (
      select pc.episode_id,
             (array_agg(jsonb_build_object('on', pc.d, 'nrs', pc.nrs) order by pc.captured_at desc)
                filter (where pc.d <= b_to))[1] as before_last,
             (array_agg(jsonb_build_object('on', pc.d, 'nrs', pc.nrs) order by pc.captured_at asc)
                filter (where pc.d >= d_from))[1] as since_first,
             (array_agg(jsonb_build_object('on', pc.d, 'nrs', pc.nrs) order by pc.captured_at desc)
                filter (where pc.d >= d_from))[1] as since_last,
             count(*) filter (where pc.d >= d_from) as since_checks
        from pc
       group by pc.episode_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'episode_id', ep.id, 'body_region', ep.body_region, 'side', ep.side,
             'before_last', per.before_last, 'since_first', per.since_first, 'since_last', per.since_last,
             'since_checks', per.since_checks)
             order by ep.opened_on, ep.id), '[]'::jsonb)
      into v_x
      from (select * from per order by per.episode_id limit 4) per
      join symptom_episodes ep on ep.id = per.episode_id;
    v_m := v_m || jsonb_build_object('pain', v_x);
  end if;

  return jsonb_build_object(
    'version', 1,
    'proposal_id', p.id,
    'kind', p.kind,
    'modality', p.modality,
    'exercise_id', p.exercise_id,
    'windows', jsonb_build_object(
      'before', jsonb_build_object('from', b_from, 'to', b_to, 'days', b_to - b_from + 1),
      'during', jsonb_build_object('from', d_from, 'to', d_to, 'days', d_to - d_from + 1),
      'after',  jsonb_build_object('from', a_from, 'to', a_to, 'days', a_to - a_from + 1)),
    'measures', v_m,
    'not_evaluable', v_not);
end;
$$;

comment on function public.adaptation_outcome_measures(uuid) is
  'TP-9: the fixed measurement set for one proposal''s kind (spec 5.4), over the windows before, during and '
  'after it, from the views that derive each number. Measurements only. Called by '
  'evaluate_adaptation_outcomes(), which freezes the answer; never read as a current metric.';

revoke all on function public.adaptation_outcome_measures(uuid) from public, anon, authenticated;
grant execute on function public.adaptation_outcome_measures(uuid) to service_role;

-- The daily job: every CONFIRMED adaptation whose check_back_on has come (in
-- the athlete's own date) and has no outcome gets one, frozen. A pending or
-- dismissed proposal was never in effect, so it has nothing to measure. A row
-- written before TP-9 has no check_back_on and is never evaluated. The proposal
-- row is never touched. Runs as the scheduler (pg_cron's owner, no auth.uid(),
-- RLS not in its way) and refuses a signed-in session.
create or replace function public.evaluate_adaptation_outcomes()
returns int
language plpgsql
set search_path = public, pg_temp
as $$
declare
  c record;
  v_outcome jsonb;
  v_rows int;
  n int := 0;
begin
  if auth.uid() is not null then
    raise exception 'the outcome check-back runs as the scheduler, not as an athlete'
      using errcode = '42501';
  end if;
  for c in
    select a.id, a.user_id
      from adaptation_proposals a
     where a.confirmed_at is not null
       and a.check_back_on is not null
       and a.check_back_on <= (now() at time zone app_tz(a.user_id))::date
       and not exists (select 1 from adaptation_outcomes o where o.proposal_id = a.id and o.user_id = a.user_id)
     order by a.check_back_on, a.id
     limit 500
  loop
    v_outcome := adaptation_outcome_measures(c.id);
    continue when v_outcome is null;
    insert into adaptation_outcomes (user_id, proposal_id, evaluated_on, outcome)
    values (c.user_id, c.id, (now() at time zone app_tz(c.user_id))::date, v_outcome)
    on conflict (proposal_id, user_id) do nothing;
    get diagnostics v_rows = row_count;
    n := n + v_rows;
  end loop;
  return n;
end;
$$;

comment on function public.evaluate_adaptation_outcomes() is
  'TP-9 daily job: every confirmed adaptation_proposals row whose check_back_on has come and has no outcome '
  'gets one adaptation_outcomes row, frozen. Returns the number written (at most 500 a run; the rest the '
  'next day). Scheduled by pg_cron as "adaptation-outcomes"; refused from a signed-in session.';

revoke all on function public.evaluate_adaptation_outcomes() from public, anon, authenticated;
grant execute on function public.evaluate_adaptation_outcomes() to service_role;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('adaptation-outcomes')
      where exists (select 1 from cron.job where jobname = 'adaptation-outcomes');
    -- 10:41 UTC: after the zone-set proposals (09:23) and the hourly endurance
    -- sweep (:17), early in the morning across the Americas.
    perform cron.schedule('adaptation-outcomes', '41 10 * * *', 'select public.evaluate_adaptation_outcomes()');
  end if;
end
$$;

-- 6. THE EXPORT AND SYNC -------------------------------------------------------------

-- export_catalogue() from its live definition (20261209010000, not replaced
-- since), with adaptation_outcomes appended so every existing ordinal stays put.
create or replace function public.export_catalogue()
returns table (
  ordinal      int,      -- a stable reading order: the training record first
  table_name   text,     -- a table in public, readable through PostgREST
  key_columns  text[],   -- its primary key, the order to page it in
  rest_filter  text,     -- a PostgREST filter to apply, or null for none
  row_count    bigint    -- rows of it this caller can read, under RLS
)
language plpgsql
stable
security invoker
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'export_catalogue: a personal export needs a signed-in lifter'
      using errcode = '42501',
            hint = 'Call it with the lifter''s own access token, never the service role.';
  end if;

  return query
  select v.ordinal, v.table_name, v.key_columns, v.rest_filter, v.row_count
  from (values
    -- the training record
    ( 1, 'sessions',             array['id'],                      null::text,         (select count(*) from sessions)),
    ( 2, 'sets',                 array['id'],                      null,               (select count(*) from sets)),
    ( 3, 'set_voids',            array['set_id'],                  null,               (select count(*) from set_voids)),
    ( 4, 'set_notes',            array['set_id'],                  null,               (select count(*) from set_notes)),
    ( 5, 'session_skips',        array['id'],                      null,               (select count(*) from session_skips)),
    -- plans, programs and goals
    ( 6, 'training_plans',       array['id'],                      null,               (select count(*) from training_plans)),
    ( 7, 'plan_phases',          array['id'],                      null,               (select count(*) from plan_phases)),
    ( 8, 'phase_transitions',    array['id'],                      null,               (select count(*) from phase_transitions)),
    ( 9, 'programs',             array['id'],                      null,               (select count(*) from programs)),
    (10, 'planned_workouts',     array['id'],                      null,               (select count(*) from planned_workouts)),
    (11, 'prescriptions',        array['id'],                      null,               (select count(*) from prescriptions)),
    (12, 'training_maxes',       array['id'],                      null,               (select count(*) from training_maxes)),
    (13, 'goals',                array['id'],                      null,               (select count(*) from goals)),
    (14, 'weekly_minimums',      array['id'],                      null,               (select count(*) from weekly_minimums)),
    (15, 'guardrail_overrides',  array['id'],                      null,               (select count(*) from guardrail_overrides)),
    (16, 'season_proposals',     array['id'],                      null,               (select count(*) from season_proposals)),
    (17, 'adaptation_proposals', array['id'],                      null,               (select count(*) from adaptation_proposals)),
    (18, 'athlete_constraints',  array['id'],                      null,               (select count(*) from athlete_constraints)),
    (19, 'disruptions',          array['id'],                      null,               (select count(*) from disruptions)),
    (20, 'events',               array['id'],                      null,               (select count(*) from events)),
    (21, 'race_plans',           array['id'],                      null,               (select count(*) from race_plans)),
    (22, 'race_debriefs',        array['id'],                      null,               (select count(*) from race_debriefs)),
    -- exercises: the lifter's own custom ones, their notes and preferences
    (23, 'exercises',            array['id'],                      'source=eq.custom', (select count(*) from exercises where source = 'custom')),
    (24, 'exercise_owners',      array['exercise_id'],             null,               (select count(*) from exercise_owners)),
    (25, 'exercise_notes',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_notes)),
    (26, 'exercise_prefs',       array['user_id', 'exercise_id'],  null,               (select count(*) from exercise_prefs)),
    -- body, check-ins and wellbeing
    (27, 'bodyweight_log',       array['id'],                      null,               (select count(*) from bodyweight_log)),
    (28, 'checkins',             array['id'],                      null,               (select count(*) from checkins)),
    (29, 'wellness_daily',       array['user_id', 'day', 'source'], null,              (select count(*) from wellness_daily)),
    (30, 'symptom_episodes',     array['id'],                      null,               (select count(*) from symptom_episodes)),
    (31, 'symptom_reports',      array['id'],                      null,               (select count(*) from symptom_reports)),
    (32, 'pain_checks',          array['id'],                      null,               (select count(*) from pain_checks)),
    (33, 'red_flags',            array['id'],                      null,               (select count(*) from red_flags)),
    (34, 'report_prompts',       array['id'],                      null,               (select count(*) from report_prompts)),
    (35, 'cycle_context',        array['user_id'],                 null,               (select count(*) from cycle_context)),
    (36, 'cycle_events',         array['id'],                      null,               (select count(*) from cycle_events)),
    -- endurance
    (37, 'activities',           array['id'],                      null,               (select count(*) from activities)),
    (38, 'activity_laps',        array['activity_id', 'lap_index'], null,              (select count(*) from activity_laps)),
    (39, 'activity_streams',     array['activity_id', 'channel'],  null,               (select count(*) from activity_streams)),
    (40, 'activity_annotations', array['id'],                      null,               (select count(*) from activity_annotations)),
    (41, 'gear',                 array['id'],                      null,               (select count(*) from gear)),
    (42, 'data_origin_overrides', array['user_id', 'origin'],      null,               (select count(*) from data_origin_overrides)),
    -- the coach and settings
    (43, 'coach_memory',         array['id'],                      null,               (select count(*) from coach_memory)),
    (44, 'coach_observations',   array['id'],                      null,               (select count(*) from coach_observations)),
    (45, 'coach_usage',          array['id'],                      null,               (select count(*) from coach_usage)),
    (46, 'feedback',             array['id'],                      null,               (select count(*) from feedback)),
    (47, 'user_config',          array['user_id'],                 null,               (select count(*) from user_config)),
    -- TP-6: running anchors and the athlete's training prefs
    (48, 'zone_sets',            array['id'],                      null,               (select count(*) from zone_sets)),
    (49, 'athlete_training_prefs', array['user_id'],               null,               (select count(*) from athlete_training_prefs)),
    -- TP-12: REDs screening answers, withdrawn sets included
    (50, 'screening_answers',    array['id'],                      null,               (select count(*) from screening_answers)),
    -- TP-9: the frozen outcomes of the athlete's adaptations
    (51, 'adaptation_outcomes',  array['id'],                      null,               (select count(*) from adaptation_outcomes))
  ) as v(ordinal, table_name, key_columns, rest_filter, row_count)
  order by v.ordinal;
end
$$;

-- An outcome is the athlete's own record, shown in their proposal history on
-- the device: it syncs with the proposals it belongs to. New table, backfilled
-- by sync.register. adaptation_proposals' new columns are nullable with no
-- default, so existing rows read them as absent: no re-pull.
select sync.register('adaptation_outcomes', 'my_plan', 'owner', '{id}');
select sync.stream_changed('my_plan', false,
  'TP-9: adaptation_outcomes registered (new table, backfilled); adaptation_proposals gains nullable '
  'provenance columns and check_back_on with no default');
