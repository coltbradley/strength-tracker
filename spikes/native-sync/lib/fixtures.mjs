// Shared fixtures for the parity tests: users A and B with a row in every
// synced table (including discarded and hard-deletable rows), user C with a
// custom exercise, and rows in the never-sync tables. Written as the service
// role would (superuser, no auth.uid()), so ownership rows are explicit.

export const A = "aaaaaaaa-0000-4000-8000-000000000001";
export const B = "bbbbbbbb-0000-4000-8000-000000000002";
export const C = "cccccccc-0000-4000-8000-000000000003";
export const USERS = { A, B, C };

// Deterministic ids: <prefix>-<user letter>
const id = (n, u) => `${n.padStart(8, "0")}-0000-4000-8000-${u === A ? "0000000000a1" : u === B ? "0000000000b2" : "0000000000c3"}`;
export const ids = (u) => ({
  session: id("10", u), session2: id("11", u), sessionDiscarded: id("12", u),
  set1: id("20", u), set2: id("21", u), set3: id("22", u),
  program: id("30", u), programDiscarded: id("31", u),
  day: id("40", u), template: id("41", u), dayDiscarded: id("42", u),
  rx: id("50", u), rxFree: id("51", u), rxTemplate: id("52", u),
  tm: id("60", u), goal: id("61", u), plan: id("62", u), phase: id("63", u),
  bw: id("70", u), bw2: id("71", u), checkin: id("72", u), episode: id("73", u),
  report: id("74", u), pain: id("75", u), flag: id("76", u), cyc: id("77", u),
  act: id("80", u), actDiscarded: id("81", u), memory: id("90", u), obs: id("91", u),
  skip: id("92", u),
});

export const customOf = (u) => (u === A ? "Custom_A_Press" : u === B ? "Custom_B_Row" : "Custom_C_Secret");

export function fixtureSql() {
  const out = [];
  out.push(`insert into auth.users (id, email) values ('${A}','a@example.test'),('${B}','b@example.test'),('${C}','c@example.test');`);
  for (const u of [A, B, C]) {
    const x = ids(u);
    const cx = customOf(u);
    out.push(`
      insert into exercises (id, name, source, equipment) values ('${cx}', '${cx}', 'custom', 'barbell');
      insert into exercise_owners (exercise_id, user_id) values ('${cx}', '${u}') on conflict do nothing;
      insert into user_config (user_id, tz) values ('${u}', 'America/Denver');
      insert into training_plans (id, user_id, objective, starts_on, ends_on) values ('${x.plan}','${u}','Get strong', current_date - 30, current_date + 60);
      insert into plan_phases (id, user_id, plan_id, position, name, starts_on, ends_on) values ('${x.phase}','${u}','${x.plan}',0,'Base', current_date - 30, current_date + 60);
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
      insert into symptom_episodes (id, user_id, body_region, opened_on, confirmed_at) values ('${x.episode}','${u}','achilles', current_date - 10, now());
      insert into symptom_reports (id, user_id, episode_id, instrument, recall_end, q1, q2, q3, q4) values ('${x.report}','${u}','${x.episode}','ostrc_o2', current_date, 1,1,1,1);
      insert into pain_checks (id, user_id, episode_id, phase, nrs_0_10) values ('${x.pain}','${u}','${x.episode}','post',3);
      insert into red_flags (id, user_id, episode_id, night_or_rest_pain) values ('${x.flag}','${u}','${x.episode}', true);
      insert into cycle_context (user_id, status) values ('${u}','natural');
      insert into cycle_events (id, user_id, kind, local_date) values ('${x.cyc}','${u}','period_start', current_date - 3);
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s) values
        ('${x.act}','${u}','manual','m-${u}','run', now() - interval '2 days', 3600),
        ('${x.actDiscarded}','${u}','manual','m2-${u}','run', now() - interval '4 days', 1800);
      update activities set discarded_at = now() where id = '${x.actDiscarded}';
      insert into checkins (id, user_id, kind, energy, note) values ('${x.checkin}','${u}','spontaneous',4,'ok');
      insert into exercise_prefs (user_id, exercise_id, bar_kg, updated_at) values ('${u}','Barbell_Squat',20, now());
      insert into exercise_notes (user_id, exercise_id, note) values ('${u}','Barbell_Squat','brace');
      insert into coach_memory (id, user_id, kind, fact) values ('${x.memory}','${u}','injury','left achilles');
      insert into coach_observations (id, user_id, topic, observation, evidence) values ('${x.obs}','${u}','lift','squat stalling', '{"e1rm": [140, 141]}');
      -- never-sync rows
      insert into coach_usage (user_id, model, prompt, response) values ('${u}','m','secret prompt ${u}','secret answer');
      insert into mcp_tokens (token_sha256, user_id, label) values (encode(sha256(convert_to('${u}','utf8')),'hex'),'${u}','x');
      insert into rest_alerts (user_id, fire_at, label) values ('${u}', now() + interval '1 hour', 'rest');
      insert into feedback (user_id, kind, title) values ('${u}', 'bug', 'x');
    `);
  }
  out.push(`insert into app_config (key, value) values ('spike_flag', 'on') on conflict (key) do update set value = excluded.value;`);
  return out.join("\n");
}

/** Every public table must be classified, so a new table forces a decision. */
export const NEVER_SYNC = [
  "coach_usage", "mcp_tokens", "integration_credentials", "push_config", "rest_alerts",
  "rest_alert_deliveries", "push_subscriptions", "push_subscription_revocations",
  "coach_access", "feedback", "plan_creation_receipts", "exercise_owners",
  "valid_time_zones", "report_prompts",
];

/** The per-table reference: what RLS lets `uid` SELECT, narrowed by the stream's
 *  documented predicate, columns minus the excluded ones. */
export const STREAM_FILTERS = {
  activities: "discarded_at is null and duplicate_of is null",
};
export const EXCLUDED_COLUMNS = { coach_observations: ["evidence"] };

/** A second wave of writes in separate transactions: hard deletes, discards,
 *  ownership changes, global library edits, new rows. Each statement group is
 *  its own transaction, as separate requests would be. */
export function mutationWaves() {
  const a = ids(A), b = ids(B);
  return [
    `delete from bodyweight_log where id = '${a.bw2}'`,                              // hard delete
    `delete from planned_workouts where id = '${a.template}'`,                       // template + cascaded prescription
    `update activities set discarded_at = now() where id = '${a.act}'`,              // leaves the stream
    `update sessions set notes = 'heavy day' where id = '${a.session}'`,
    `delete from coach_memory where id = '${a.memory}'`,
    `insert into exercises (id, name, source) values ('Custom_B_Temp', 'Temp', 'custom');
     insert into exercise_owners (exercise_id, user_id) values ('Custom_B_Temp', '${B}')`,
    `delete from exercise_owners where exercise_id = 'Custom_B_Temp'; delete from exercises where id = 'Custom_B_Temp'`,
    // one owner per custom exercise: moving ownership must move the row
    `update exercise_owners set user_id = '${A}' where exercise_id = '${customOf(C)}'`,
    `update exercises set name = 'Barbell Back Squat', source = 'edited' where id = 'Barbell_Squat'`,
    `update app_config set value = 'off' where key = 'spike_flag'`,
    `insert into sessions (id, user_id, started_at) values ('00000099-0000-4000-8000-0000000000a1', '${A}', now())`,
    `update coach_observations set status = 'resolved', evidence = '{"e1rm":[150]}' where id = '${b.obs}'`,
    `update user_config set tz = 'Europe/Oslo' where user_id = '${B}'`,
  ];
}
