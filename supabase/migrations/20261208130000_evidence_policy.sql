-- The evidence policy, wired (ST-132, TP-13). Branch: feat/tp13-evidence-policy.
-- Spec: docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md
-- section 7 (evidence policy), 5.2 (`evidence`: {id, tag, source, population,
-- risk}) and 8 (`guardrail_overrides.basis`). Decision: docs/decisions.md
-- 2026-12-08 "Evidence policy wiring".
--
-- Section 7: "Every rule in tool output and in `evidence` carries {tag,
-- source, population, risk}." The catalogue (guardrail_catalogue(),
-- 20261207060000) already carries a tag and a source per rule. This adds the
-- other two and puts all four on every verdict and every rule the engine
-- returns.
--
--   population  who the source studied, or "Not studied; ..." for a
--               practice-only rule. Step 3 of the conflict order ("population
--               match beats one tag level") needs it said.
--   risk        what following the rule wrongly, or ignoring it, can cost at
--               worst. Closed: fitness (low and reversible: a few weeks of
--               fitness), tissue (an injury), health (illness, REDs, overall
--               health), race (a goal event). These are the words of the
--               CONVENTION admission test 2 ("costs fitness at worst, never
--               tissue, health or a race").
--
-- WHY A SEPARATE FUNCTION. guardrail_catalogue() is replaced whole by any
-- migration that adds or changes a rule (TP-1, PR #92, is doing that in
-- parallel). Putting population and risk in its rows would make two
-- concurrent changes replace the same 41-row function body. The evidence
-- overlay below is keyed by the same rule keys and changes only with this
-- policy; guardrail_evidence() joins the two. validate-db and
-- scripts/guardrail-vectors.test.mjs fail when a catalogue rule has no
-- overlay entry, so a new rule cannot ship unlabelled.
--
-- The overlay already holds the twelve rows TP-1 adds (load.*, progression.*,
-- fuel.*, zones.change_threshold, zones.aet_bands). Until those rows land they
-- are inert: guardrail_evidence() reads only keys the catalogue has. The
-- vectors test lists them as awaiting the catalogue and fails once they
-- arrive, so whichever of the two changes merges second deletes that list.
--
-- Every value here is the repository's own reading of its research docs
-- (docs/endurance-research.md, docs/research/2026-12-07-*), not new research.
-- Changing one is a migration and a decision entry, like the catalogue.
--
-- Nothing here gates anything. The tag still decides what may gate (spec
-- section 7); population and risk are what the coach is told.

-- 1. THE EVIDENCE OVERLAY ---------------------------------------------------

create or replace function public.guardrail_catalogue_evidence()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select $json${
    "red_flag.bone_stress": {"population": "Runners; clinical consensus on bone stress injury (the referral is consensus, the flag list is practice)", "risk": "tissue"},
    "pain.tendon": {"population": "Adults with Achilles tendinopathy (one RCT), applied to other tendon episodes", "risk": "tissue"},
    "pain.other": {"population": "Not studied as a threshold; general return-to-run practice", "risk": "tissue"},
    "pain.lifting": {"population": "Adults with tendinopathy or chronic musculoskeletal pain, applied to lifting", "risk": "tissue"},
    "illness.fever": {"population": "Athletes; a consensus statement on thin evidence", "risk": "health"},
    "illness.resting_hr": {"population": "Athletes; a consensus statement on thin evidence", "risk": "health"},
    "reds.screen": {"population": "Female and male athletes; a consensus statement (diagnosis is physician-led)", "risk": "health"},
    "spike_cap": {"population": "Recreational runners; one explorative observational cohort, by distance", "risk": "tissue"},
    "spike_cap.duration": {"population": "Not studied by duration; extrapolated from runners' distance data to trail and ultra", "risk": "tissue"},
    "spike_cap.floor": {"population": "Not studied; beginners and athletes returning after a gap", "risk": "tissue"},
    "spike_cap.exclude_events": {"population": "Not studied; runners with a race in the 30-day window", "risk": "tissue"},
    "ramp_feasibility": {"population": "Recreational runners; the spike cap's cohort, applied week by week", "risk": "tissue"},
    "ramp_feasibility.recovery_cadence": {"population": "Not studied; common periodisation practice", "risk": "fitness"},
    "novice_ramp": {"population": "Novice runners; one prospective cohort", "risk": "tissue"},
    "novice_ramp.definition": {"population": "Not studied; defines who counts as a novice runner", "risk": "tissue"},
    "quality_cap": {"population": "Recreational runners; the cap itself is coaching practice", "risk": "fitness"},
    "taper": {"population": "Trained endurance athletes, 5k to marathon; meta-analyses", "risk": "race"},
    "taper.beyond_marathon": {"population": "Not studied beyond the marathon", "risk": "race"},
    "ultra.descent": {"population": "Trail and ultra runners; repeated-bout studies, extrapolated to race preparation", "risk": "race"},
    "ultra.fuelling": {"population": "Endurance athletes in events of 2-3 h or more; gut-training studies", "risk": "race"},
    "concurrent.separation": {"population": "Adults combining strength and endurance training; meta-analysis", "risk": "fitness"},
    "concurrent.separation_preferred": {"population": "Adults combining strength and endurance training; the 6 h preference and the order are practice", "risk": "fitness"},
    "concurrent.interference": {"population": "Not studied as a 24 h rule; concurrent-training practice", "risk": "fitness"},
    "concurrent.race_week": {"population": "Not studied; maintenance practice before an A race", "risk": "race"},
    "detraining": {"population": "Trained athletes after a training stop; reviews, with the table itself as practice", "risk": "tissue"},
    "phase_gates": {"population": "Not studied; this app's periodisation rule", "risk": "fitness"},
    "zones.critical_speed": {"population": "Runners; critical speed from two time trials", "risk": "fitness"},
    "zones.lthr": {"population": "Not studied as a protocol; endurance coaching practice", "risk": "fitness"},
    "zones.power": {"population": "Not studied; running power differs between devices", "risk": "fitness"},
    "load.coverage": {"population": "Not studied; a display rule over this athlete's own log", "risk": "fitness"},
    "load.estimate": {"population": "Not studied; this athlete's own median RPE", "risk": "fitness"},
    "load.usual": {"population": "Not studied; this athlete's own recent weeks", "risk": "fitness"},
    "progression.add": {"population": "Not studied as a step size; lifters progressing by reps and RPE", "risk": "fitness"},
    "progression.double": {"population": "Not studied as a rule; double progression is common lifting practice", "risk": "fitness"},
    "progression.hold": {"population": "Not studied as a rule; common lifting practice", "risk": "fitness"},
    "progression.unrated": {"population": "Not studied as a rule; an unrated set is never read as easy", "risk": "fitness"},
    "progression.back_off": {"population": "Not studied as a step size; common lifting practice", "risk": "fitness"},
    "fuel.gut_training": {"population": "Endurance athletes before long events; gut training is studied, the steps are not", "risk": "race"},
    "fuel.under_fuelling": {"population": "Not studied as a threshold; runners on runs of 2 h or more", "risk": "health"},
    "zones.change_threshold": {"population": "Not studied; method-noise placeholders for this athlete's anchors", "risk": "fitness"},
    "zones.aet_bands": {"population": "Not studied; Uphill Athlete lineage", "risk": "fitness"}
  }$json$::jsonb
$$;

comment on function public.guardrail_catalogue_evidence() is
  'Evidence policy (training-picture spec section 7): guardrail rule key -> population '
  '(who the source studied, or "Not studied; ...") and risk (fitness | tissue | health | '
  'race: the worst a wrong application costs). Read through guardrail_evidence(), which '
  'joins it to guardrail_catalogue()''s tag and source.';

-- One rule's evidence, {tag, source, population, risk}; NULL for an unknown
-- rule. A rule with no overlay entry says "unknown" rather than leaving a
-- blank that reads as nothing to say (the tests keep that from shipping).
create or replace function public.guardrail_evidence(p_rule text)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when c.rule is null then null else jsonb_build_object(
    'tag', c.rule ->> 'tag',
    'source', c.rule ->> 'source',
    'population', coalesce(e.rule ->> 'population', 'unknown'),
    'risk', coalesce(e.rule ->> 'risk', 'unknown')) end
  from (select public.guardrail_catalogue() -> p_rule as rule) c,
       (select public.guardrail_catalogue_evidence() -> p_rule as rule) e
$$;

-- Several rules at once, for the MCP server: [{rule, tag, source, population,
-- risk}] in the order asked, each rule once, unknown keys left out (the
-- caller compares to say which were unknown).
create or replace function public.guardrail_rules_evidence(p_rules text[])
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(jsonb_agg(jsonb_build_object('rule', r.k) || public.guardrail_evidence(r.k) order by r.first),
                  '[]'::jsonb)
    from (select k, min(n) as first
            from unnest(coalesce(p_rules, '{}'::text[])) with ordinality as u(k, n)
           where public.guardrail_catalogue() ? k
           group by k) r
$$;

-- 2. EVERY VERDICT CARRIES ITS EVIDENCE ---------------------------------------
--
-- From pg_get_functiondef of the replayed chain (20261207060100's body, not
-- replaced since). The one change: `evidence` is appended LAST, after the rule
-- function's extra keys, so no rule function can relabel its own evidence, as
-- it already cannot relabel its tag (scripts/guardrail-vectors.test.mjs).
create or replace function public.gr_verdict(p_rule text, p_outcome text, p_reason text, p_extra jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_rule jsonb := public.guardrail_catalogue() -> p_rule;
begin
  if v_rule is null then
    raise exception 'unknown guardrail %', p_rule using errcode = '22023';
  end if;
  if p_outcome not in ('ok', 'warn', 'block', 'refer') then
    raise exception 'unknown outcome %', p_outcome using errcode = '22023';
  end if;
  return (jsonb_build_object(
    'rule', p_rule,
    'tag', v_rule ->> 'tag',
    'precedence', (v_rule ->> 'precedence')::int,
    'outcome', p_outcome,
    'reason', p_reason) || coalesce(p_extra, '{}'::jsonb))
    || jsonb_build_object('evidence', public.guardrail_evidence(p_rule));
end
$$;

-- 3. THE OVERRIDE'S BASIS -------------------------------------------------------
--
-- Section 7: PERSONAL is the athlete's own logged response over at least 3
-- comparable exposures. It is a basis for an override, never a catalogue tag.
-- 'athlete_choice' is every override so far and the default: the athlete
-- moved a CONVENTION default because they chose to. 'personal_evidence' says
-- their own data moved it. Either way the override is still only a CONVENTION
-- parameter inside its bounds (check_guardrail_override_rule, unchanged), so
-- PERSONAL never overrides STRONG, MODERATE or NEGATIVE.
--
-- NOT NULL with a constant default: existing rows read 'athlete_choice', which
-- is what they were. The policies are unchanged (owner select and insert, no
-- update or delete; the guard refuses every update). Nothing writes this
-- table in bulk today (the athlete's own single-row insert under RLS), so no
-- row builder needs the column; one that is added must emit it on every row.
alter table public.guardrail_overrides
  add column basis text not null default 'athlete_choice'
    constraint guardrail_overrides_basis check (basis in ('athlete_choice', 'personal_evidence'));

comment on column public.guardrail_overrides.basis is
  'Why the athlete moved this CONVENTION default: athlete_choice (default) or '
  'personal_evidence (their own response over >= 3 comparable exposures, held as a '
  'coach_observations evidence snapshot). Training-picture spec section 7.';

-- From pg_get_viewdef of the replayed chain; basis appended last.
create or replace view public.v_active_guardrail_overrides with (security_invoker = true) as
select o.id as override_id, o.user_id, o.rule_key, o.phase_id, o.value, o.reason, o.created_at,
       o.basis
  from guardrail_overrides o
 where o.revokes_id is null
   and not exists (select 1 from guardrail_overrides r
                    where r.revokes_id = o.id and r.user_id = o.user_id);

-- 4. THE EFFECTIVE RULES SAY ALL FOUR, AND WHY A VALUE MOVED ----------------------
--
-- From pg_get_functiondef of the replayed chain (20261207060000's body). Each
-- rule already said its tag and source; it now says population and risk
-- beside them (flat, not a nested evidence object, so the 41-rule answer of
-- get_guardrails does not repeat tag and source). Each parameter an override
-- set says that override's basis; NULL when nothing overrode it. The lookup
-- is guardrail_param's own: no phase, latest first.
create or replace function public.guardrail_effective(p_user uuid)
returns jsonb
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_out jsonb := '{}'::jsonb;
  v_rule record;
  v_param record;
  v_params jsonb;
  v_eff numeric;
  v_overridden boolean;
  v_basis text;
  v_evidence jsonb;
begin
  perform public.guardrail_assert_caller(p_user);
  for v_rule in select key, value from jsonb_each(public.guardrail_catalogue()) loop
    v_params := '{}'::jsonb;
    for v_param in select key, value from jsonb_each(v_rule.value -> 'params') loop
      v_eff := public.guardrail_param(p_user, v_rule.key, v_param.key);
      v_overridden := v_eff is distinct from (v_param.value ->> 'default')::numeric;
      v_basis := null;
      if v_overridden then
        select o.basis into v_basis
          from v_active_guardrail_overrides o
         where o.user_id = p_user
           and o.rule_key = v_rule.key
           and o.value ? v_param.key
           and o.phase_id is null
         order by o.created_at desc, o.override_id desc
         limit 1;
      end if;
      v_params := v_params || jsonb_build_object(v_param.key, jsonb_build_object(
        'default', (v_param.value ->> 'default')::numeric,
        'effective', v_eff,
        'overridden', v_overridden,
        'basis', v_basis));
    end loop;
    v_evidence := public.guardrail_evidence(v_rule.key);
    v_out := v_out || jsonb_build_object(v_rule.key, jsonb_build_object(
      'tag', v_rule.value ->> 'tag',
      'precedence', (v_rule.value ->> 'precedence')::int,
      'domain', v_rule.value ->> 'domain',
      'summary', v_rule.value ->> 'summary',
      'source', v_rule.value ->> 'source',
      'population', v_evidence ->> 'population',
      'risk', v_evidence ->> 'risk',
      'overridable', v_rule.value ->> 'tag' = 'CONVENTION' and v_rule.value -> 'params' <> '{}'::jsonb,
      'params', v_params));
  end loop;
  return v_out;
end
$$;
