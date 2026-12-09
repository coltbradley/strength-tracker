-- Provenance on season, phase-change and zone-set proposals (#189, the TP-9
-- follow-up). Branch: feat/provenance-other-proposals.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- 5.4 ("the same shape on season_proposals, phase-change proposals and
-- zone_sets proposals"). Decisions: docs/decisions.md 2026-12-09, "Proposal
-- provenance and outcome check-back (TP-9, ST-128)", which set the shape, and
-- "Provenance on season, phase-change and zone-set proposals (#189)".
--
-- Every value here is a SNAPSHOT of how a proposal was made, never a metric,
-- like adaptation_proposals' (20261209080000) and coach_observations.evidence.
--
-- 1. canonical_json(), canonical_json_number() and state_doc_sha256(): the
--    training state's fingerprint in SQL, for the one writer that is SQL (the
--    nightly zone-set job). It is TP-9's fingerprint, not a second one: the
--    same canonical JSON lib/trainingState.ts canonicalJson writes (keys
--    sorted, no whitespace, every number as JavaScript writes the double
--    JSON.parse reads), hashed the same way. validate-db hashes real
--    coach_state documents and a document of awkward numbers and strings both
--    ways and requires byte-identical answers (the setLoad precedent: two
--    copies, one rule, a test that fails when they part).
-- 2. Columns, nullable with no defaults (spec 8; the bulk-insert rule): NULL
--    means written before this change.
--      season_proposals   state_doc_sha256, state_version, prompt_version, model_id
--      phase_transitions  the same four, and cited_evidence_ids
--      zone_sets          the same four
--    The CHECKs are TP-9's, word for word. allowed_actions and
--    chosen_action_id are not added: guardrail_allowed_actions lists actions
--    for the strength and running sides only, and none of these proposals is
--    chosen from that list (a season is a draft of the athlete's priorities,
--    a phase move is judged by its exit gates, frozen in the snapshot, and an
--    anchor is computed from a test). A column nothing can fill would read as
--    "not recorded" forever.
--    A phase change cites ids from what it freezes (spec 5.4 evidence ids):
--    a gate in its gate evaluation's gate_evidence (#109), a warned rule in
--    its guardrail_evidence (TP-13), or a rule its citation froze into
--    rule_evidence (a rule the training state lists, TP-9's way). CHECK
--    phase_change_evidence_cites. A season draft and an anchor freeze no
--    evidence, so they cite nothing.
-- 3. The guards, each rebuilt from pg_get_functiondef of the replayed chain:
--      guard_season_proposal   20261209130000 (#199)
--      guard_phase_transition  20261207030100 (never replaced)
--      guard_zone_set          20261208161000 (TP-6, never replaced)
--    Each pins its new columns once written. An athlete's own phase change or
--    zone set carries none of them (refused at insert); a season draft has no
--    athlete row (no insert policy: only the server drafts). An engine row
--    carries no prompt or model: the engine is not a model.
--    cap_open_proposals() is not touched (#116).
-- 4. propose_zone_set_candidates() rebuilt from pg_get_functiondef of the
--    replayed chain (20261208162000, never replaced): every row it writes
--    carries the state fingerprint, and prompt_version and model_id NULL.
-- 5. sync: the three tables are synced (my_plan, my_endurance). The columns
--    are nullable with no default, so existing rows read them as absent: no
--    re-pull.
-- Nothing is SECURITY DEFINER.

-- 1. THE FINGERPRINT IN SQL ---------------------------------------------------------
--
-- A JSON number as lib/trainingState.ts writes it: the coach_state document
-- reaches the MCP server through PostgREST and JSON.parse, so a number is the
-- nearest double, and canonicalJson writes it with JSON.stringify
-- (Number::toString: the shortest digits that read back as that double,
-- fixed for 1e-7 < |x| < 1e21, else d.ddde+-n). float8out with
-- extra_float_digits = 1 gives the same shortest digits (Ryu); only the
-- layout is redone here. -0 is "0". Past a double's range JSON.parse reads
-- +-Infinity, which JSON.stringify writes as null, and below it 0.
create or replace function public.canonical_json_number(p numeric)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
set extra_float_digits = 1
as $$
declare
  v_f      float8;
  v_t      text;
  v_neg    boolean;
  v_digits text;
  v_n      int;   -- the value is 0.<digits> x 10^n (ECMA-262's n)
  v_k      int;
  v_int    text;
  v_frac   text;
begin
  if p is null then
    return null;
  end if;
  begin
    v_f := p::float8;
  exception when numeric_value_out_of_range then
    return case when abs(p) < 1 then '0' else 'null' end;
  end;
  if v_f = 0 then
    return '0';
  end if;
  v_t := v_f::text;
  v_neg := left(v_t, 1) = '-';
  if v_neg then
    v_t := substr(v_t, 2);
  end if;
  if position('e' in v_t) > 0 then
    v_digits := replace(split_part(v_t, 'e', 1), '.', '');
    v_n := split_part(v_t, 'e', 2)::int + 1;
  else
    v_int := split_part(v_t, '.', 1);
    v_frac := split_part(v_t, '.', 2);
    if v_int <> '0' then
      v_digits := v_int || v_frac;
      v_n := length(v_int);
    else
      v_digits := ltrim(v_frac, '0');
      v_n := length(v_digits) - length(v_frac);
    end if;
  end if;
  v_digits := rtrim(v_digits, '0');
  v_k := length(v_digits);
  if v_k <= v_n and v_n <= 21 then
    v_t := v_digits || repeat('0', v_n - v_k);
  elsif v_n > 0 and v_n <= 21 then
    v_t := left(v_digits, v_n) || '.' || substr(v_digits, v_n + 1);
  elsif v_n > -6 and v_n <= 0 then
    v_t := '0.' || repeat('0', -v_n) || v_digits;
  else
    v_t := left(v_digits, 1) || case when v_k > 1 then '.' || substr(v_digits, 2) else '' end
           || 'e' || case when v_n - 1 < 0 then '-' else '+' end || abs(v_n - 1)::text;
  end if;
  return case when v_neg then '-' || v_t else v_t end;
end
$$;

comment on function public.canonical_json_number(numeric) is
  '#189: a JSON number as JavaScript writes the double JSON.parse reads from it (shortest round-trip '
  'digits, Number::toString layout). Part of canonical_json(); validate-db holds it to JSON.stringify.';

-- lib/trainingState.ts canonicalJson: object keys sorted, no whitespace,
-- strings and literals as JSON.stringify writes them. jsonb's own text form
-- escapes a string exactly as JSON.stringify does (\" \\ \b \f \n \r \t, other
-- control characters as \u00xx in lower case, everything else as itself).
-- Keys are sorted by code point; JavaScript sorts by UTF-16 code unit, which
-- is the same order for every key without a character above U+FFFF
-- (coach_state's keys are ASCII).
create or replace function public.canonical_json(p jsonb)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
as $$
begin
  return case jsonb_typeof(p)
    when 'object' then
      '{' || coalesce((select string_agg(to_jsonb(e.key)::text || ':' || public.canonical_json(e.value), ','
                                         order by e.key collate "C")
                         from jsonb_each(p) e), '') || '}'
    when 'array' then
      '[' || coalesce((select string_agg(public.canonical_json(a.value), ',' order by a.n)
                         from jsonb_array_elements(p) with ordinality a(value, n)), '') || ']'
    when 'number' then public.canonical_json_number((p #>> '{}')::numeric)
    else p::text
  end;
end
$$;

comment on function public.canonical_json(jsonb) is
  '#189: lib/trainingState.ts canonicalJson in SQL (keys sorted, no whitespace, numbers as JavaScript writes '
  'them), for the one fingerprint writer that is SQL. validate-db requires byte-identical answers.';

create or replace function public.state_doc_sha256(p_doc jsonb)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select encode(sha256(convert_to(public.canonical_json(p_doc), 'UTF8')), 'hex')
$$;

comment on function public.state_doc_sha256(jsonb) is
  '#189: SHA-256 (hex) of canonical_json(doc), the value lib/trainingState.ts stateDocSha256 computes for the '
  'same coach_state document. The nightly zone-set job stores it; a fingerprint, never a metric.';

-- Pure, but no client needs them: the job runs as the scheduler.
revoke all on function public.canonical_json_number(numeric) from public, anon, authenticated;
revoke all on function public.canonical_json(jsonb) from public, anon, authenticated;
revoke all on function public.state_doc_sha256(jsonb) from public, anon, authenticated;
grant execute on function public.canonical_json_number(numeric) to service_role;
grant execute on function public.canonical_json(jsonb) to service_role;
grant execute on function public.state_doc_sha256(jsonb) to service_role;

-- 2. THE COLUMNS -----------------------------------------------------------------------

-- What a phase change may cite: a gate in its frozen gate evaluation's
-- gate_evidence (#109), a warned rule in its guardrail_evidence (TP-13), or a
-- rule in its rule_evidence (frozen with the citation). 1 to 10 ids, or NULL
-- (written before #189, or an athlete's own row). Immutable: it reads only
-- its arguments.
create or replace function public.phase_change_evidence_cites(p_snapshot jsonb, p_cited text[])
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
              or not (coalesce(jsonb_typeof(p_snapshot #> '{gates,gate_evidence}') = 'object'
                               and (p_snapshot #> '{gates,gate_evidence}') ? c, false)
                      or coalesce(jsonb_typeof(p_snapshot -> 'guardrail_evidence') = 'object'
                                  and (p_snapshot -> 'guardrail_evidence') ? c, false)
                      or jsonb_path_exists(p_snapshot, '$.rule_evidence[*] ? (@.rule == $id)',
                                           jsonb_build_object('id', c))))),
    false)
$$;

comment on function public.phase_change_evidence_cites(jsonb, text[]) is
  '#189: true when every cited id (1 to 10 of them) is a gate in the snapshot''s gates.gate_evidence, a rule in '
  'its guardrail_evidence or a rule in its rule_evidence. A CHECK on phase_transitions; NULL cites nothing.';

alter table season_proposals
  add column state_doc_sha256 text,
  add column state_version    int,
  add column prompt_version   text,
  add column model_id         text;

alter table season_proposals
  add constraint season_proposals_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  add constraint season_proposals_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  add constraint season_proposals_model_id check (
    model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$');

alter table phase_transitions
  add column state_doc_sha256   text,
  add column state_version      int,
  add column prompt_version     text,
  add column model_id           text,
  add column cited_evidence_ids text[];

alter table phase_transitions
  add constraint phase_transitions_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  add constraint phase_transitions_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  add constraint phase_transitions_model_id check (
    model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$'),
  add constraint phase_transitions_cites check (public.phase_change_evidence_cites(snapshot, cited_evidence_ids));

alter table zone_sets
  add column state_doc_sha256 text,
  add column state_version    int,
  add column prompt_version   text,
  add column model_id         text;

alter table zone_sets
  add constraint zone_sets_state_hash check (
    (state_doc_sha256 is null) = (state_version is null)
    and (state_doc_sha256 is null or state_doc_sha256 ~ '^[0-9a-f]{64}$')
    and (state_version is null or state_version between 1 and 1000)),
  add constraint zone_sets_prompt_version check (
    prompt_version is null or prompt_version ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'),
  add constraint zone_sets_model_id check (
    model_id is null or model_id ~ '^[a-z0-9][a-z0-9._:@-]{0,99}$');

comment on column season_proposals.state_doc_sha256 is
  '#189: SHA-256 (hex) of the canonical JSON of coach_state(user_id) when the server wrote the draft, with '
  'state_version. A fingerprint of what the engine said, never a metric. NULL: written before #189.';
comment on column season_proposals.prompt_version is
  '#189: the in-app coach''s PROMPT_VERSION, from the turn''s token. NULL when the caller is not the in-app coach.';
comment on column season_proposals.model_id is
  '#189: the model the in-app coach called for the turn, from the turn''s token. NULL when the caller is not '
  'the in-app coach: the server does not know which model it is, so it stores nothing rather than a guess.';
comment on column phase_transitions.state_doc_sha256 is
  '#189: SHA-256 (hex) of the canonical JSON of coach_state(user_id) when the server wrote the proposal, with '
  'state_version. NULL on an athlete''s own transition and on rows written before #189.';
comment on column phase_transitions.prompt_version is
  '#189: the in-app coach''s PROMPT_VERSION, from the turn''s token. NULL when the caller is not the in-app coach.';
comment on column phase_transitions.model_id is
  '#189: the model the in-app coach called for the turn, from the turn''s token. NULL when the caller is not '
  'the in-app coach.';
comment on column phase_transitions.cited_evidence_ids is
  '#189: the ids the proposal cites, each a gate in its snapshot''s gates.gate_evidence, a rule in its '
  'guardrail_evidence or a rule in its rule_evidence (CHECK phase_transitions_cites).';
comment on column zone_sets.state_doc_sha256 is
  '#189: SHA-256 (hex) of the canonical JSON of coach_state(user_id) when the coach or the nightly engine '
  'proposed it, with state_version. NULL on an athlete''s own anchor and on rows written before #189.';
comment on column zone_sets.prompt_version is
  '#189: the in-app coach''s PROMPT_VERSION, from the turn''s token. NULL for any other caller and for the '
  'engine (propose_zone_set_candidates), which is not a model.';
comment on column zone_sets.model_id is
  '#189: the model the in-app coach called for the turn, from the turn''s token. NULL for any other caller and '
  'for the engine.';

-- 3. THE GUARDS -------------------------------------------------------------------------
--
-- Each from pg_get_functiondef of the replayed chain, with the #189 additions
-- marked. Everything else is as it was. CREATE OR REPLACE keeps the owner and
-- the triggers; the revokes are restated.

-- guard_season_proposal: 20261209130000 (#199). The update pins the new
-- columns. No athlete check: season_proposals has no insert policy, so every
-- row is a server draft.
create or replace function public.guard_season_proposal()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_live uuid;
  v_conflict text;
begin
  if tg_op = 'INSERT' then
    if new.confirmed_at is not null or new.confirmed_plan_id is not null or new.dismissed_at is not null then
      raise exception 'a season proposal lands unconfirmed'
        using errcode = '23514', hint = 'Only the athlete confirms a season, in the app.';
    end if;
    -- The diff base is the real live plan, whatever the writer claimed.
    select id into v_live from training_plans
     where user_id = new.user_id and superseded_at is null;
    if new.live_plan_id is distinct from v_live then
      raise exception 'live_plan_id must name the current live plan (%)', coalesce(v_live::text, 'none')
        using errcode = '23514';
    end if;
    -- One lead per block (#199). On INSERT only: a stored draft is dismissed
    -- as written, and confirm_season_proposal refuses to confirm it.
    v_conflict := public.block_lead_conflict(new.phases);
    if v_conflict is not null then
      raise exception using
        errcode = 'exclusion_violation',
        message = v_conflict,
        hint = 'Give the phases that share days the same block_lead (strength, endurance '
               'or balanced), or leave block_lead unset on both to use the season''s lead.';
    end if;
    return new;
  end if;

  -- #189: the provenance columns are part of the draft as written.
  if (new.id, new.user_id, new.objective, new.starts_on, new.ends_on, new.lead, new.goals,
      new.phases, new.events, new.rationale, new.source_note, new.live_plan_id, new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id)
     is distinct from
     (old.id, old.user_id, old.objective, old.starts_on, old.ends_on, old.lead, old.goals,
      old.phases, old.events, old.rationale, old.source_note, old.live_plan_id, old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id) then
    raise exception 'a season proposal is confirmed or dismissed as written'
      using errcode = '23514', hint = 'Draft a new proposal to change it.';
  end if;
  if old.confirmed_at is not null or old.dismissed_at is not null then
    raise exception 'a decided season proposal is not edited' using errcode = '23514';
  end if;
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a season'
        using errcode = '42501';
    end if;
  end if;
  if new.confirmed_at is not null then
    -- Confirmed means a plan exists that came from THIS proposal, which only
    -- confirm_season_proposal writes.
    if new.confirmed_plan_id is null or not exists (
         select 1 from training_plans t
          where t.id = new.confirmed_plan_id and t.user_id = old.user_id
            and t.proposal_id = old.id) then
      raise exception 'confirm a season with confirm_season_proposal()'
        using errcode = '23514';
    end if;
    new.confirmed_at := now();
  elsif new.confirmed_plan_id is not null then
    raise exception 'confirmed_plan_id is set by confirming' using errcode = '23514';
  end if;
  if new.dismissed_at is not null then
    new.dismissed_at := now();
  end if;
  return new;
end;
$function$;

revoke all on function public.guard_season_proposal() from public, anon, authenticated;

-- guard_phase_transition: 20261207030100, never replaced. The insert refuses
-- provenance on an athlete's own transition; the update pins the new columns.
create or replace function public.guard_phase_transition()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_superseded timestamptz;
begin
  if tg_op = 'INSERT' then
    if new.proposed_by = 'coach' and (new.confirmed_at is not null or new.dismissed_at is not null) then
      raise exception 'a coach proposal lands unconfirmed'
        using errcode = '23514',
              hint = 'Only the athlete confirms a phase change, in the app.';
    end if;
    -- #189: provenance is the server's record of how a COACH proposal was
    -- made. An athlete's own transition has none to claim.
    if new.proposed_by = 'athlete'
       and num_nonnulls(new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id,
                        new.cited_evidence_ids) > 0 then
      raise exception 'provenance is the server''s record of a coach proposal; an athlete''s own transition carries none'
        using errcode = '23514';
    end if;
    -- A confirmed row is phase STATE. Only the owner's own session writes
    -- state; the service role (no auth.uid()) cannot, whatever proposed_by says.
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed phase transition'
          using errcode = '42501',
                hint = 'Propose it (proposed_by = ''coach'', confirmed_at null) instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    -- Both phases belong to the plan the row names, and that plan is live:
    -- a transition into a superseded season changes nothing and would only
    -- confuse the history.
    if not exists (select 1 from plan_phases p
                    where p.id = new.to_phase_id and p.plan_id = new.plan_id) then
      raise exception 'to_phase_id is not a phase of plan %', new.plan_id using errcode = '23514';
    end if;
    if new.from_phase_id is not null and not exists (
         select 1 from plan_phases p where p.id = new.from_phase_id and p.plan_id = new.plan_id) then
      raise exception 'from_phase_id is not a phase of plan %', new.plan_id using errcode = '23514';
    end if;
    select superseded_at into v_superseded from training_plans where id = new.plan_id;
    if v_superseded is not null then
      raise exception 'plan % was superseded; a transition belongs to the live season', new.plan_id
        using errcode = '23514';
    end if;
    if new.confirmed_at is not null then
      perform assert_transition_current(new.user_id, new.plan_id, new.id, new.kind,
        new.from_phase_id, new.to_phase_id, new.effective_on);
    end if;
    return new;
  end if;

  -- UPDATE: everything but the decision is fixed at insert. #189: the
  -- provenance columns too.
  if (new.id, new.user_id, new.plan_id, new.from_phase_id, new.to_phase_id, new.kind,
      new.effective_on, new.revised_ends_on, new.reason, new.snapshot, new.proposed_by,
      new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id, new.cited_evidence_ids)
     is distinct from
     (old.id, old.user_id, old.plan_id, old.from_phase_id, old.to_phase_id, old.kind,
      old.effective_on, old.revised_ends_on, old.reason, old.snapshot, old.proposed_by,
      old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id, old.cited_evidence_ids) then
    raise exception 'a phase transition is append-only; record a new one'
      using errcode = '23514',
            hint = 'A wrong transition is answered by another (drop_back, restart).';
  end if;
  if old.dismissed_at is not null then
    raise exception 'a dismissed proposal is not edited' using errcode = '23514';
  end if;
  if old.confirmed_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed transition stays confirmed' using errcode = '23514';
    end if;
    return new;
  end if;

  -- Pending: confirming or dismissing is the owner's act alone, stamped with
  -- the server's clock and the owner's id rather than whatever was sent.
  if new.confirmed_at is not null or new.dismissed_at is not null then
    if auth.uid() is null or auth.uid() <> old.user_id then
      raise exception 'only the athlete confirms or dismisses a phase change'
        using errcode = '42501';
    end if;
    if new.confirmed_at is not null then
      select superseded_at into v_superseded from training_plans where id = old.plan_id;
      if v_superseded is not null then
        raise exception 'plan % was superseded; this proposal can only be dismissed', old.plan_id
          using errcode = '23514';
      end if;
      perform assert_transition_current(old.user_id, old.plan_id, old.id, old.kind,
        old.from_phase_id, old.to_phase_id, old.effective_on);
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

revoke all on function public.guard_phase_transition() from public, anon, authenticated;

-- guard_zone_set: 20261208161000 (TP-6), never replaced. The insert refuses
-- provenance on an athlete's own anchor and a prompt or model on an engine
-- row; the update pins the new columns.
create or replace function public.guard_zone_set()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if tg_op = 'INSERT' then
    if new.proposed_by <> 'athlete' and (new.confirmed_at is not null or new.dismissed_at is not null
                                         or new.superseded_at is not null) then
      raise exception 'a % proposal lands unconfirmed', new.proposed_by
        using errcode = '23514', hint = 'Only the athlete confirms a zone set, in the app.';
    end if;
    if new.superseded_at is not null or new.dismissed_at is not null then
      raise exception 'a zone set is written live or pending; supersede or dismiss it afterwards'
        using errcode = '23514';
    end if;
    -- #189: provenance is the server's record of how a coach or engine
    -- proposal was made. An athlete's own anchor has none to claim, and the
    -- engine is not a model: it has no prompt and no model id.
    if new.proposed_by = 'athlete'
       and num_nonnulls(new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id) > 0 then
      raise exception 'provenance is the server''s record of a coach or engine proposal; an athlete''s own anchor carries none'
        using errcode = '23514';
    end if;
    if new.proposed_by = 'engine' and num_nonnulls(new.prompt_version, new.model_id) > 0 then
      raise exception 'an engine proposal has no prompt and no model; it is not a model''s'
        using errcode = '23514';
    end if;
    if new.measured_on > (now() at time zone public.app_tz(new.user_id))::date then
      raise exception 'a zone set cannot be measured in the future (%)', new.measured_on
        using errcode = '23514';
    end if;
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    if new.confirmed_at is not null then
      if auth.uid() is null or auth.uid() <> new.user_id then
        raise exception 'only the athlete records a confirmed zone set'
          using errcode = '42501', hint = 'Propose it (proposed_by = ''coach'') instead.';
      end if;
      new.confirmed_at := now();
      new.confirmed_by := auth.uid();
      -- The new anchor replaces the live one of its kind (and power source).
      -- One confirmation at a time per athlete: held to commit, and the
      -- update takes its snapshot after the lock, so it sees the first.
      perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
      update zone_sets o
         set superseded_at = now()
       where o.user_id = new.user_id and o.anchor = new.anchor
         and o.power_source is not distinct from new.power_source
         and o.confirmed_at is not null and o.superseded_at is null;
    elsif new.confirmed_by is not null then
      raise exception 'confirmed_by is set by confirming' using errcode = '23514';
    end if;
    return new;
  end if;

  -- UPDATE. What was proposed or recorded is fixed: a revision is a new row.
  -- #189: the provenance columns too.
  if (new.id, new.user_id, new.anchor, new.method, new.value, new.d_prime_m, new.w_prime_j,
      new.power_source, new.measured_on, new.inputs, new.note, new.proposed_by, new.created_at,
      new.state_doc_sha256, new.state_version, new.prompt_version, new.model_id)
     is distinct from
     (old.id, old.user_id, old.anchor, old.method, old.value, old.d_prime_m, old.w_prime_j,
      old.power_source, old.measured_on, old.inputs, old.note, old.proposed_by, old.created_at,
      old.state_doc_sha256, old.state_version, old.prompt_version, old.model_id) then
    raise exception 'a zone set is fixed once written; write a new one to revise it'
      using errcode = '23514';
  end if;
  if old.dismissed_at is not null or old.superseded_at is not null then
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at, new.superseded_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at, old.superseded_at) then
      raise exception 'a dismissed or superseded zone set is history' using errcode = '23514';
    end if;
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> old.user_id then
    raise exception 'only the athlete confirms, dismisses or withdraws a zone set'
      using errcode = '42501';
  end if;

  if old.confirmed_at is not null then
    -- Live: the only move is to withdraw it (superseded with no successor) or
    -- to be superseded by the athlete's next confirmation.
    if (new.confirmed_at, new.confirmed_by, new.dismissed_at)
       is distinct from (old.confirmed_at, old.confirmed_by, old.dismissed_at) then
      raise exception 'a confirmed zone set stays confirmed' using errcode = '23514';
    end if;
    if new.superseded_at is not null then
      new.superseded_at := now();
    end if;
    return new;
  end if;

  -- Pending proposal: confirmed or dismissed as written.
  if new.superseded_at is not null then
    raise exception 'a pending proposal is confirmed or dismissed, not superseded' using errcode = '23514';
  end if;
  if new.confirmed_at is not null then
    perform zone_set_refuse_maf_after_lthr(new.user_id, new.method);
    new.confirmed_at := now();
    new.confirmed_by := auth.uid();
    new.dismissed_at := null;
    perform pg_advisory_xact_lock(hashtextextended('zone_sets:' || new.user_id::text, 0));
    update zone_sets o
       set superseded_at = now()
     where o.user_id = new.user_id and o.anchor = new.anchor
       and o.power_source is not distinct from new.power_source
       and o.id <> new.id
       and o.confirmed_at is not null and o.superseded_at is null;
  elsif new.dismissed_at is not null then
    new.dismissed_at := now();
    new.confirmed_by := null;
  elsif new.confirmed_by is not null then
    raise exception 'confirmed_by is set by confirming' using errcode = '23514';
  end if;
  return new;
end;
$function$;

revoke all on function public.guard_zone_set() from public, anon, authenticated;

-- 4. THE NIGHTLY ZONE-SET PROPOSALS CARRY THE STATE FINGERPRINT -------------------------
--
-- pg_get_functiondef of the replayed chain (20261208162000, never replaced),
-- with the #189 additions marked. The state is read once per athlete per run,
-- before their first row: the proposals written here do not change it
-- (coach_state reads confirmed anchors only, v_zone_sets). A state that cannot
-- be read fails the run, visibly, like any other error here: a row is never
-- written without its fingerprint (NULL means written before #189). The
-- engine is not a model, so prompt_version and model_id are NULL.
create or replace function public.propose_zone_set_candidates()
 returns integer
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  c record;
  n int := 0;
  -- #189: the athlete whose state was last read, and its fingerprint.
  v_user uuid;
  v_state jsonb;
  v_sha text;
  v_version int;
begin
  if auth.uid() is not null then
    raise exception 'the nightly zone set proposals run as the scheduler, not as an athlete'
      using errcode = '42501';
  end if;
  for c in
    select * from v_anchor_candidates a
     where a.proposable and a.pending_zone_set_id is null
     order by a.user_id, a.anchor, a.power_source
  loop
    if exists (
         select 1 from zone_sets d
          where d.user_id = c.user_id and d.anchor = c.anchor
            and d.power_source is not distinct from c.power_source
            and d.dismissed_at is not null and d.dismissed_at > now() - interval '56 days'
            and abs(d.value - c.value) <= c.noise_band) then
      continue;
    end if;
    -- #189: the training state's fingerprint, as the MCP proposal tools store it.
    if v_user is distinct from c.user_id then
      v_state := public.coach_state(c.user_id);
      v_sha := public.state_doc_sha256(v_state);
      v_version := (v_state ->> 'state_version')::int;
      if v_sha is null or v_version is null then
        raise exception 'coach_state(%) gave no document to fingerprint', c.user_id using errcode = '22004';
      end if;
      v_user := c.user_id;
    end if;
    begin
      insert into zone_sets (user_id, anchor, method, value, d_prime_m, w_prime_j, power_source,
                             measured_on, inputs, note, proposed_by, confirmed_at,
                             state_doc_sha256, state_version, prompt_version, model_id)
      values (c.user_id, c.anchor, c.method, c.value, c.d_prime_m, c.w_prime_j, c.power_source,
              c.measured_on,
              c.inputs || jsonb_build_object('supporting_runs', c.supporting_runs,
                                             'current_zone_set_id', c.current_zone_set_id,
                                             'current_value', c.current_value,
                                             'noise_band', c.noise_band),
              null, 'engine', null,
              v_sha, v_version, null, null);
      n := n + 1;
    exception when sqlstate '54000' then
      null; -- the athlete has 8 proposals waiting: nothing written, tried again tomorrow
    end;
  end loop;
  return n;
end;
$function$;

comment on function public.propose_zone_set_candidates() is
  'TP-6 nightly job: every proposable v_anchor_candidates row with nothing waiting for its anchor, '
  'and not within the noise of a value dismissed in the last 56 days, becomes an unconfirmed '
  'zone_sets row (proposed_by engine), with the training state''s fingerprint (#189) and no prompt or '
  'model. Returns the number written. Scheduled by pg_cron as "zone-set-proposals"; refused from a '
  'signed-in session.';

revoke all on function public.propose_zone_set_candidates() from public, anon, authenticated;
grant execute on function public.propose_zone_set_candidates() to service_role;

-- 5. SYNC --------------------------------------------------------------------------------
--
-- season_proposals and phase_transitions are in my_plan, zone_sets in
-- my_endurance. The new columns are nullable with no default, so existing rows
-- read them as absent: no re-pull.
select sync.stream_changed('my_plan', false,
  '#189: season_proposals and phase_transitions gain nullable provenance columns with no default');
select sync.stream_changed('my_endurance', false,
  '#189: zone_sets gains nullable provenance columns with no default');
