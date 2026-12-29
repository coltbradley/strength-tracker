// Native sync (ST-136): the parity harness shared by scripts/sync-pull.test.mjs
// and validate-db. Ported from the spike (tag archive/spike/native-sync-server,
// spikes/native-sync/lib/) and extended to every table sync.tables registers.
//
// SYNCED is an independent statement of what each stream must deliver. The
// test checks the database's registry equals it, so a filter or exclusion
// changed in SQL alone fails, and the RLS reference below is computed from
// THIS, not from the registry it is checking.

export const SYNCED = {
  user_config: { stream: "my_config", pk: ["user_id"] },
  app_config: { stream: "my_config", pk: ["key"], global: true },
  mutation_versions: { stream: "my_config", pk: ["name"], global: true },
  data_origin_policy: { stream: "my_config", pk: ["origin"], global: true },
  data_origin_overrides: { stream: "my_config", pk: ["user_id", "origin"] },
  integration_status: { stream: "my_config", pk: ["user_id", "provider"] },
  // TP-6: one config row per athlete (power source, screening opt-ins).
  athlete_training_prefs: { stream: "my_config", pk: ["user_id"] },

  training_plans: { stream: "my_plan", pk: ["id"] },
  plan_phases: { stream: "my_plan", pk: ["id"] },
  phase_transitions: { stream: "my_plan", pk: ["id"] },
  season_proposals: { stream: "my_plan", pk: ["id"] },
  // ST-52: the frozen reviews, evidence included: the app shows them offline.
  block_reviews: { stream: "my_plan", pk: ["id"] },
  adaptation_proposals: { stream: "my_plan", pk: ["id"] },
  // TP-9: the frozen outcome of a confirmed adaptation, with its proposal.
  adaptation_outcomes: { stream: "my_plan", pk: ["id"] },
  guardrail_overrides: { stream: "my_plan", pk: ["id"] },
  weekly_minimums: { stream: "my_plan", pk: ["id"] },
  events: { stream: "my_plan", pk: ["id"] },
  athlete_constraints: { stream: "my_plan", pk: ["id"] },
  disruptions: { stream: "my_plan", pk: ["id"] },
  programs: { stream: "my_plan", pk: ["id"] },
  planned_workouts: { stream: "my_plan", pk: ["id"] },
  prescriptions: { stream: "my_plan", pk: ["id"] },
  training_maxes: { stream: "my_plan", pk: ["id"] },
  goals: { stream: "my_plan", pk: ["id"] },

  sessions: { stream: "my_training", pk: ["id"] },
  sets: { stream: "my_training", pk: ["id"] },
  set_voids: { stream: "my_training", pk: ["set_id"] },
  set_notes: { stream: "my_training", pk: ["set_id"] },
  session_skips: { stream: "my_training", pk: ["id"] },

  bodyweight_log: { stream: "my_body", pk: ["id"] },
  checkins: { stream: "my_body", pk: ["id"] },
  symptom_episodes: { stream: "my_body", pk: ["id"] },
  symptom_reports: { stream: "my_body", pk: ["id"] },
  pain_checks: { stream: "my_body", pk: ["id"] },
  red_flags: { stream: "my_body", pk: ["id"] },
  report_prompts: { stream: "my_body", pk: ["id"] },
  cycle_context: { stream: "my_body", pk: ["user_id"] },
  cycle_events: { stream: "my_body", pk: ["id"] },
  wellness_daily: { stream: "my_body", pk: ["user_id", "day", "source"] },
  // TP-12: the athlete's REDs screening answers; a withdrawn set is a tombstone.
  screening_answers: { stream: "my_body", pk: ["id"], filter: "withdrawn_at is null" },

  exercise_prefs: { stream: "my_prefs", pk: ["user_id", "exercise_id"] },
  exercise_notes: { stream: "my_prefs", pk: ["user_id", "exercise_id"] },
  coach_memory: { stream: "my_prefs", pk: ["id"] },
  // ST-52: what an exercise costs the athlete, in words.
  exercise_cost_labels: { stream: "my_prefs", pk: ["id"] },
  coach_observations: { stream: "my_prefs", pk: ["id"], exclude: ["evidence"] },

  client_mutations: { stream: "my_mutations", pk: ["user_id", "mutation_id"] },

  // ST-167: a hidden duplicate ships, so a note or a race on it can be followed.
  activities: { stream: "my_endurance", pk: ["id"], filter: "discarded_at is null or duplicate_of is not null" },
  activity_laps: { stream: "my_endurance", pk: ["activity_id", "lap_index"] },
  activity_annotations: { stream: "my_endurance", pk: ["id"] },
  gear: { stream: "my_endurance", pk: ["id"] },
  race_plans: { stream: "my_endurance", pk: ["id"] },
  race_debriefs: { stream: "my_endurance", pk: ["id"] },
  // TP-6: running anchors and their proposals (the app shows and confirms them).
  zone_sets: { stream: "my_endurance", pk: ["id"] },
  // ST-53: a running coach's plan, every revision, and its sessions.
  external_plans: { stream: "my_endurance", pk: ["id"] },
  planned_efforts: { stream: "my_endurance", pk: ["id"] },
  effort_matches: { stream: "my_endurance", pk: ["id"] },
  // TP-10: the athlete's fuel presets, retired ones included (the app hides them).
  fuel_presets: { stream: "my_endurance", pk: ["id"] },

  exercises: { stream: "library", pk: ["id"] },
};

/** The pull's key encoding (sync.key_expr), restated independently. */
export const keyExpr = (t, alias = "t") => {
  const cols = SYNCED[t].pk;
  // As sync.key_expr: to_jsonb, so a date key is ISO whatever the session's DateStyle.
  const part = (c) => `(to_jsonb(${alias}.${c}) #>> '{}')`;
  if (cols.length === 1) return part(cols[0]);
  return `jsonb_build_array(${cols.map(part).join(", ")})::text`;
};

export const NEVER_SYNC = [
  "coach_usage", "mcp_tokens", "integration_credentials", "integration_tokens", "ingest_devices",
  "push_config", "push_subscriptions", "push_subscription_revocations", "rest_alerts", "rest_alert_deliveries",
  "coach_access", "feedback", "plan_creation_receipts", "exercise_owners",
  "valid_time_zones", "activity_streams", "endurance_sync_usage", "activity_routes", "activity_ski_legs",
  "coach_consent", "activity_weather", "area_forecast", "weather_fetches", "weather_sources",
];

/** Adapters so one harness drives PGlite and node-postgres alike. */
export function pgliteAdapter(db) {
  return {
    query: async (sql, params = []) => (await db.query(sql, params)).rows,
    exec: (sql) => db.exec(sql),
    withUser: (uid, fn) =>
      db.transaction(async (tx) => {
        await tx.exec(`set local role authenticated`);
        await tx.query(`select set_config('app.user_id', $1, true)`, [uid]);
        return fn(async (sql, params = []) => (await tx.query(sql, params)).rows);
      }),
  };
}
export function pgAdapter(client) {
  return {
    query: async (sql, params = []) => (await client.query(sql, params)).rows,
    exec: (sql) => client.query(sql),
    withUser: async (uid, fn) => {
      await client.query("begin");
      try {
        await client.query(`set local role authenticated`);
        await client.query(`select set_config('app.user_id', $1, true)`, [uid]);
        const out = await fn(async (sql, params = []) => (await client.query(sql, params)).rows);
        await client.query("commit");
        return out;
      } catch (e) {
        await client.query("rollback");
        throw e;
      }
    },
  };
}

const key = (t, k) => `${t}\u0000${k}`;
const sortDeep = (v) =>
  Array.isArray(v) ? v.map(sortDeep)
  : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortDeep(v[k])]))
  : v;
const canon = (v) => JSON.stringify(sortDeep(v));

/** Reference: the rows RLS lets uid SELECT, narrowed by each stream's documented predicate. */
export async function rlsReference(a, uid) {
  return a.withUser(uid, async (q) => {
    const state = new Map();
    for (const [t, m] of Object.entries(SYNCED)) {
      const excl = `array[${(m.exclude ?? []).map((c) => `'${c}'`).join(",")}]::text[]`;
      const rows = await q(`select ${keyExpr(t)} as k, to_jsonb(t) - ${excl} as r from public.${t} t where ${m.filter ?? "true"}`);
      for (const r of rows) state.set(key(t, r.k), r.r);
    }
    return state;
  });
}

/** Pull rounds until done, applying each page to a local map as the device would. */
/** On reset it clears `state` (the streams it pulls) and starts again from {}, as the contract says. */
export async function pullAll(a, uid, { state = new Map(), cursor = {}, pageSize = 1000, onPage, streams = null } = {}) {
  let pages = 0, rows = 0, bytes = 0, resets = 0;
  const resetReasons = [];
  for (;;) {
    const res = await a.withUser(uid, async (q) =>
      (await q(`select public.sync_pull($1::jsonb, $2, $3::text[]) as p`, [JSON.stringify(cursor), pageSize, streams]))[0].p);
    pages++;
    if (res.reset) {
      resets++;
      resetReasons.push(res.reset_reason);
      if (resets > 1) throw new Error(`reset twice in one pull (${resetReasons.join(", ")})`);
      state.clear();
      cursor = {};
      continue;
    }
    rows += res.changes.length;
    bytes += JSON.stringify(res).length;
    for (const c of res.changes) {
      if (c.r === null || c.r === undefined) state.delete(key(c.t, c.k));
      else state.set(key(c.t, c.k), c.r);
    }
    cursor = res.cursor;
    if (onPage) await onPage(res);
    if (res.done) return { state, cursor, pages, rows, bytes, resets, resetReasons };
  }
}

/** Two states compared; [] means parity. */
export function diff(expected, actual, limit = 20) {
  const out = [];
  for (const [k, v] of expected) {
    if (!actual.has(k)) out.push(`missing ${k.replace("\u0000", ":")}`);
    else if (canon(v) !== canon(actual.get(k))) out.push(`differs ${k.replace("\u0000", ":")}`);
    if (out.length >= limit) return out;
  }
  for (const k of actual.keys()) {
    if (!expected.has(k)) out.push(`extra ${k.replace("\u0000", ":")}`);
    if (out.length >= limit) return out;
  }
  return out;
}

export const has = (state, t, k) => state.has(key(t, k));
export const get = (state, t, k) => state.get(key(t, k));

// --- fixtures ----------------------------------------------------------------
// Users A and B with a row in every owner-scoped synced table (including
// discarded and hard-deletable rows), user C with a custom exercise, and rows
// in the never-sync tables. Written as the migration role (no RLS), so
// ownership rows are explicit.

export const A = "aaaaaaaa-0000-4000-8000-000000000001";
export const B = "bbbbbbbb-0000-4000-8000-000000000002";
export const C = "cccccccc-0000-4000-8000-000000000003";

const suffix = (u) => (u === A ? "0000000000a1" : u === B ? "0000000000b2" : "0000000000c3");
const id = (n, u) => `${n.padStart(8, "0")}-0000-4000-8000-${suffix(u)}`;
export const ids = (u) => ({
  session: id("10", u), session2: id("11", u), sessionDiscarded: id("12", u),
  set1: id("20", u), set2: id("21", u), set3: id("22", u),
  program: id("30", u), programDiscarded: id("31", u),
  day: id("40", u), template: id("41", u), dayDiscarded: id("42", u),
  rx: id("50", u), rxFree: id("51", u), rxTemplate: id("52", u),
  tm: id("60", u), goal: id("61", u), plan: id("62", u), phase: id("63", u), phase2: id("64", u),
  transition: id("65", u), review: id("6a0", u), costLabel: id("6a1", u), externalPlan: id("6a2", u), plannedEffort: id("6a3", u), effortMatch: id("6a4", u), season: id("66", u), adaptation: id("67", u), override: id("68", u), minimums: id("69", u),
  bw: id("70", u), bw2: id("71", u), checkin: id("72", u), episode: id("73", u),
  report: id("74", u), pain: id("75", u), flag: id("76", u), cyc: id("77", u),
  act: id("80", u), actDiscarded: id("81", u), annotation: id("82", u), gear: id("83", u),
  event: id("84", u), racePlan: id("85", u), debrief: id("86", u), constraint: id("87", u), disruption: id("88", u),
  memory: id("90", u), obs: id("91", u), skip: id("92", u), mutation: id("93", u),
  zoneSet: id("94", u), zoneSetProposal: id("95", u),
  screening: id("96", u), screeningSensitive: id("97", u),
  outcome: id("98", u),
  fuelPreset: id("9b", u), fuelPreset2: id("9c", u), fuelPreset3: id("9d", u),
});

export const customOf = (u) => (u === A ? "Custom_A_Press" : u === B ? "Custom_B_Row" : "Custom_C_Secret");

export function fixtureSql() {
  const out = [];
  out.push(`insert into auth.users (id, email) values ('${A}','a@example.test'),('${B}','b@example.test'),('${C}','c@example.test');`);
  for (const u of [A, B, C]) {
    const x = ids(u);
    const cx = customOf(u);
    const phases = JSON.stringify([{ name: "Accumulation", kind: "accumulation", modality: "strength", starts_on: "2026-01-01", ends_on: "2026-03-01" }]);
    const evidence = JSON.stringify({ as_of: "2026-01-01", items: [{ source: "v_training_gaps", side: "strength", days_since: 3 }] });
    out.push(`
      -- as the athlete where a guard asks who confirms (auth.uid()), still without RLS
      select set_config('app.user_id', '${u}', false);
      insert into exercises (id, name, source, equipment) values ('${cx}', '${cx}', 'custom', 'barbell');
      insert into exercise_owners (exercise_id, user_id) values ('${cx}', '${u}') on conflict do nothing;
      insert into user_config (user_id, tz) values ('${u}', 'America/Denver');
      insert into data_origin_overrides (user_id, origin, model_eligible, reason) values ('${u}', 'garmin_api', true, 'my own watch');
      insert into integration_status (user_id, provider, last_success_at) values ('${u}', 'garmin', now());
      insert into training_plans (id, user_id, objective, starts_on, ends_on) values ('${x.plan}','${u}','Get strong', current_date - 30, current_date + 60);
      insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on) values
        ('${x.phase}','${u}','${x.plan}',0,'Base', current_date - 30, current_date + 10),
        ('${x.phase2}','${u}','${x.plan}',1,'Build', current_date + 11, current_date + 60);
      insert into phase_transitions (id, user_id, plan_id, from_phase_id, to_phase_id, kind, effective_on, reason, snapshot, proposed_by, confirmed_at)
        values ('${x.transition}','${u}','${x.plan}','${x.phase}','${x.phase2}','advance', current_date, 'ready', '{"source":"coach_proposal"}', 'coach', null);
      insert into block_reviews (id, user_id, window_from, window_to, evidence, missing, explanation, cited_evidence_ids)
        values ('${x.review}','${u}', '2026-01-01', '2026-01-28', '{"evidence_version": 1, "window": {"from": "2026-01-01", "to": "2026-01-28"}, "plan": {}, "missing": []}', '[]', 'Trained every week.', '{plan}');
      insert into exercise_cost_labels (id, user_id, exercise_id, local_cost, proposed_by) values ('${x.costLabel}','${u}','Barbell_Squat','high','coach');
      insert into season_proposals (id, user_id, objective, starts_on, ends_on, phases, live_plan_id) values ('${x.season}','${u}','Next season','2026-01-01','2026-03-01','${phases}','${x.plan}');
      insert into adaptation_proposals (id, user_id, kind, modality, starts_on, ends_on, change, explanation, evidence, proposed_by, guardrail, confirmed_at)
        values ('${x.adaptation}','${u}','deload','strength', current_date, current_date + 6, '{"volume_pct": -40, "intensity": "held"}', 'Squat e1RM down twice.', '${evidence}', 'coach', '{"status":"not_evaluated"}', null);
      -- the check-back job's row (TP-9), written as the scheduler would
      insert into adaptation_outcomes (id, user_id, proposal_id, evaluated_on, outcome)
        values ('${x.outcome}','${u}','${x.adaptation}', current_date, '{"version": 1, "kind": "deload", "windows": {}, "measures": {"lifting_sessions": {"before": 2, "during": 1, "after": 2}}, "not_evaluable": []}');
      insert into guardrail_overrides (id, user_id, rule_key, value, reason) values ('${x.override}','${u}','quality_cap','{"per_week": 3}','race week, I know');
      insert into weekly_minimums (id, user_id, effective_from, min_lifts) values ('${x.minimums}','${u}', current_date - 7, 2);
      insert into events (id, user_id, kind, name, event_on, priority, distance_km) values ('${x.event}','${u}','race','Spring 10k', current_date - 3, 'B', 10);
      insert into athlete_constraints (id, user_id, kind, days) values ('${x.constraint}','${u}','available_days','{1,3,5}');
      insert into disruptions (id, user_id, kind, starts_on, proposed_by, confirmed_at) values ('${x.disruption}','${u}','travel', current_date - 20, 'athlete', now());
      insert into programs (id, user_id, name, confirmed_at) values ('${x.program}','${u}','Block 1', now());
      insert into programs (id, user_id, name, discarded_at) values ('${x.programDiscarded}','${u}','Old block', now());
      insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date) values ('${x.day}','${u}','${x.program}',0,'Day A', current_date);
      insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date, discarded_at) values ('${x.dayDiscarded}','${u}','${x.program}',1,'Day B', current_date + 1, now());
      insert into planned_workouts (id, user_id, program_id, day_index, label, is_template) values ('${x.template}','${u}','${x.program}',2,'Tpl', true);
      insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg) values
        ('${x.rx}','${u}','${x.day}','Barbell_Squat',0,3,5,5,100),
        ('${x.rxFree}','${u}','${x.day}','${cx}',1,3,8,8,40),
        ('${x.rxTemplate}','${u}','${x.template}','Barbell_Squat',0,3,5,5,90);
      insert into training_maxes (id, user_id, exercise_id, value_kg, effective_date) values ('${x.tm}','${u}','Barbell_Squat',150,current_date - 5);
      insert into goals (id, user_id, exercise_id, target_e1rm_kg) values ('${x.goal}','${u}','Barbell_Squat',180);
      insert into sessions (id, user_id, planned_workout_id, started_at) values ('${x.session}','${u}','${x.day}', now() - interval '1 hour');
      insert into sessions (id, user_id, started_at, ended_at) values ('${x.session2}','${u}', now() - interval '3 days', now() - interval '3 days' + interval '1 hour');
      insert into sessions (id, user_id, started_at) values ('${x.sessionDiscarded}','${u}', now() - interval '5 days');
      update sessions set discarded_at = now() where id = '${x.sessionDiscarded}';
      insert into sets (id, user_id, session_id, exercise_id, prescription_id, set_index, load_kg, reps, performed_at) values
        ('${x.set1}','${u}','${x.session}','Barbell_Squat','${x.rx}',0,100,5, now() - interval '50 minutes'),
        ('${x.set2}','${u}','${x.session}','Barbell_Squat','${x.rx}',1,100,5, now() - interval '45 minutes'),
        ('${x.set3}','${u}','${x.session2}','${cx}',null,0,40,8, now() - interval '3 days');
      insert into set_voids (set_id, user_id) values ('${x.set2}','${u}');
      insert into set_notes (set_id, user_id, note) values ('${x.set1}','${u}','felt fast');
      insert into session_skips (id, user_id, session_id, exercise_id, scope) values ('${x.skip}','${u}','${x.session}','${cx}','exercise');
      insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${x.bw}','${u}', now() - interval '2 days', 80), ('${x.bw2}','${u}', now() - interval '1 day', 80.4);
      insert into symptom_episodes (id, user_id, body_region, opened_on, proposed_by, confirmed_at) values ('${x.episode}','${u}','achilles', current_date - 10, 'athlete', now());
      insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1, q2, q3, q4) values ('${x.report}','${u}','${x.episode}','ostrc_o2', current_date, 1,1,1,1);
      insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10) values ('${x.pain}','${u}','${x.episode}','post',3);
      insert into red_flags (id, user_id, episode_id, night_or_rest_pain) values ('${x.flag}','${u}','${x.episode}', true);
      insert into report_prompts (id, user_id, kind, scheduled_for, channel, skipped, local_date, expires_at, created_by, pain_check_id)
        values (event_prompt_id('${u}','next_morning_pain','${x.pain}'), '${u}','next_morning_pain', now(), 'in_app', true, current_date, now() + interval '1 hour', 'app', '${x.pain}');
      insert into cycle_context (user_id, status) values ('${u}','natural');
      insert into cycle_events (id, user_id, kind, local_date) values ('${x.cyc}','${u}','period_start', current_date - 3);
      insert into wellness_daily (user_id, day, source, origin, resting_hr) values ('${u}', current_date - 1, 'garmin', 'garmin_api', 48), ('${u}', current_date - 2, 'garmin', 'garmin_api', 50);
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s) values
        ('${x.act}','${u}','manual','m-${u}','run', now() - interval '2 days', 3600),
        ('${x.actDiscarded}','${u}','manual','m2-${u}','run', now() - interval '4 days', 1800);
      update activities set discarded_at = now() where id = '${x.actDiscarded}';
      insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, distance_m) values
        ('${x.act}','${u}',0, now() - interval '2 days', 1800, 5000), ('${x.act}','${u}',1, now() - interval '2 days' + interval '30 minutes', 1800, 5000);
      insert into gear (id, user_id, kind, name) values ('${x.gear}','${u}','shoe','Trail shoe');
      insert into activity_annotations (id, user_id, activity_id, carbs_g, gi_symptoms, proposed_by, confirmed_at) values ('${x.annotation}','${u}','${x.act}', 40, 1, 'athlete', now());
      insert into fuel_presets (id, user_id, label, carbs_g) values ('${x.fuelPreset}','${u}','Gel', 25), ('${x.fuelPreset2}','${u}','Drink mix', 40);
      insert into race_plans (id, user_id, event_id, pacing) values ('${x.racePlan}','${u}','${x.event}','[]');
      insert into race_debriefs (id, user_id, event_id, finish_s, proposed_by, confirmed_at) values ('${x.debrief}','${u}','${x.event}', 2700, 'athlete', now());
      insert into athlete_training_prefs (user_id, power_source, screening_opt_in, screening_sensitive_opt_in)
        values ('${u}', 'native', true, true);
      insert into screening_answers (id, user_id, item_group, unintended_weight_loss, recurrent_illness) values
        ('${x.screening}','${u}','general', false, true);
      insert into screening_answers (id, user_id, item_group, menstrual_change) values
        ('${x.screeningSensitive}','${u}','sensitive', false);
      insert into external_plans (id, user_id, source_kind, source_label, covers_from, covers_to, proposed_by)
        values ('${x.externalPlan}','${u}','coach_text','Coach', current_date, current_date + 6, 'coach');
      insert into planned_efforts (id, user_id, external_plan_id, planned_on, position, title) values ('${x.plannedEffort}','${u}','${x.externalPlan}', current_date + 1, 0, 'Easy');
      insert into effort_matches (id, user_id, planned_effort_id, activity_id, decided_at) values ('${x.effortMatch}','${u}','${x.plannedEffort}', null, now());
      insert into zone_sets (id, user_id, anchor, method, value, measured_on, inputs) values
        ('${x.zoneSet}','${u}','lthr','tt_30min', 171, current_date - 10, '{"tt_minutes": 30, "avg_hr_last_20": 171}');
      insert into zone_sets (id, user_id, anchor, method, value, measured_on, inputs, proposed_by, confirmed_at) values
        ('${x.zoneSetProposal}','${u}','lthr','race_effort', 175, current_date - 3, '{"races": [{"minutes": 41, "avg_hr": 175}]}', 'coach', null);
      insert into checkins (id, user_id, kind, energy, note) values ('${x.checkin}','${u}','spontaneous',4,'ok');
      insert into exercise_prefs (user_id, exercise_id, bar_kg, updated_at) values ('${u}','Barbell_Squat',20, now());
      insert into exercise_notes (user_id, exercise_id, note) values ('${u}','Barbell_Squat','brace');
      insert into coach_memory (id, user_id, kind, fact) values ('${x.memory}','${u}','injury','left achilles');
      insert into coach_observations (id, user_id, topic, observation, evidence) values ('${x.obs}','${u}','lift','squat stalling', '{"e1rm": [140, 141]}');
      insert into client_mutations (user_id, mutation_id, name, version, status, issued_at) values ('${u}','${x.mutation}','log_set',1,'accepted', now());
      -- never-sync rows
      insert into coach_usage (user_id, model, prompt, response) values ('${u}','m','secret prompt ${u}','secret answer');
      insert into mcp_tokens (token_sha256, user_id, label) values (encode(sha256(convert_to('${u}','utf8')),'hex'),'${u}','x');
      insert into rest_alerts (user_id, fire_at, label) values ('${u}', now() + interval '1 hour', 'rest');
      insert into feedback (user_id, kind, title) values ('${u}', 'bug', 'x');
      select set_config('app.user_id', '', false);
    `);
  }
  out.push(`insert into app_config (key, value) values ('sync_test_flag', 'on') on conflict (key) do update set value = excluded.value;`);
  return out.join("\n");
}

/** A second wave of writes, each its own transaction as separate requests
 *  would be: hard deletes, discards, ownership moves, global edits, new rows. */
export function mutationWaves() {
  const a = ids(A), b = ids(B);
  return [
    `delete from bodyweight_log where id = '${a.bw2}'`, // hard delete
    `delete from planned_workouts where id = '${a.template}'`, // template + cascaded prescription
    `update activities set discarded_at = now() where id = '${a.act}'`, // leaves the stream
    `update sessions set notes = 'heavy day' where id = '${a.session}'`,
    `delete from coach_memory where id = '${a.memory}'`,
    `delete from wellness_daily where user_id = '${A}' and day = current_date - 2`, // composite-key hard delete
    `insert into exercises (id, name, source) values ('Custom_B_Temp', 'Temp', 'custom');
     insert into exercise_owners (exercise_id, user_id) values ('Custom_B_Temp', '${B}')`,
    `delete from exercise_owners where exercise_id = 'Custom_B_Temp'; delete from exercises where id = 'Custom_B_Temp'`,
    // one owner per custom exercise: moving ownership moves the row
    `update exercise_owners set user_id = '${A}' where exercise_id = '${customOf(C)}'`,
    `update exercises set name = 'Barbell Back Squat', source = 'edited' where id = 'Barbell_Squat'`,
    `update app_config set value = 'off' where key = 'sync_test_flag'`,
    `insert into sessions (id, user_id, started_at) values ('00000099-0000-4000-8000-0000000000a1', '${A}', now())`,
    `update coach_observations set status = 'resolved', evidence = '{"e1rm":[150]}' where id = '${b.obs}'`,
    `update user_config set tz = 'Europe/Oslo' where user_id = '${B}'`,
    // TP-6: the athlete confirms a coach's anchor proposal, which supersedes
    // the live one in the same statement (two rows change, both reach the log)
    `select set_config('app.user_id', '${A}', true);
     update zone_sets set confirmed_at = now() where id = '${a.zoneSetProposal}'`,
    // the athlete dismisses a coach proposal (the guard asks auth.uid())
    `select set_config('app.user_id', '${A}', true);
     update phase_transitions set dismissed_at = now() where id = '${a.transition}'`,
    // TP-12: the athlete acknowledges a referral, then opts out of the
    // sensitive items, which withdraws that set: a tombstone on the device
    `select set_config('app.user_id', '${A}', true);
     update screening_answers set acknowledged_at = now() where id = '${a.screening}'`,
    `select set_config('app.user_id', '${A}', true);
     update athlete_training_prefs set screening_sensitive_opt_in = false where user_id = '${A}'`,
    // Decision 7 (2026-12-09): the athlete then deletes that withdrawn set, as
    // themselves (the owner delete policy admits withdrawn sets only); the
    // hard delete is one more change for the same key, still a tombstone
    `select set_config('app.user_id', '${A}', true);
     set local role authenticated;
     delete from screening_answers where id = '${a.screeningSensitive}'`,
    // TP-10: the athlete retires a preset (the guard stamps it) and adds another
    `select set_config('app.user_id', '${A}', true);
     update fuel_presets set retired_at = now() where id = '${a.fuelPreset2}';
     insert into fuel_presets (id, user_id, label, carbs_g) values ('${a.fuelPreset3}', '${A}', 'Chews', 30)`,
  ];
}

/** Test-only stand-in for Supabase Realtime's database broadcast API (same
 *  signature as realtime.send). Never applied to a real Supabase project. */
export const REALTIME_SHIM = `
  create schema if not exists realtime;
  create table if not exists realtime.messages (
    id bigint generated always as identity primary key,
    topic text not null, event text not null, payload jsonb not null,
    private boolean not null, inserted_at timestamptz not null default now());
  create or replace function realtime.send(payload jsonb, event text, topic text, private boolean default true)
  returns void language sql as $$
    insert into realtime.messages (topic, event, payload, private) values (topic, event, payload, private);
  $$;`;
