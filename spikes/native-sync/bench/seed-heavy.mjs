// Production-shaped heavy user: ~30,000 sets over 1,500 sessions (20 sets each,
// 4 exercises, a void and a note now and then), one transaction per session as
// the phone would write them, plus plan days, bodyweight and check-ins.
import { randomUUID } from "node:crypto";

export const HEAVY = "dddddddd-0000-4000-8000-000000000004";

export const HEAVY_PROGRAM = "dddddddd-0000-4000-8000-0000000000f0";

export function* heavyBatches({ sessions = 1500, setsPerSession = 20, from = 0, header = true } = {}) {
  if (header) {
  yield `insert into auth.users (id, email) values ('${HEAVY}', 'heavy@example.test') on conflict do nothing;
         insert into user_config (user_id, tz) values ('${HEAVY}', 'America/Denver') on conflict do nothing;`;
  yield `insert into programs (id, user_id, name, confirmed_at) values ('${HEAVY_PROGRAM}', '${HEAVY}', 'Long block', now());`;
  }
  const program = HEAVY_PROGRAM;
  const ex = ["Barbell_Squat", "Barbell_Deadlift", "Pullups", "Barbell_Bench_Press_-_Medium_Grip"];
  const start = Date.now() - sessions * 2 * 86400e3;
  for (let s = from; s < from + sessions; s++) {
    const sid = randomUUID(), day = randomUUID();
    const t0 = new Date(start + s * 2 * 86400e3);
    const rows = [], voids = [], notes = [];
    for (let i = 0; i < setsPerSession; i++) {
      const id = randomUUID();
      const at = new Date(t0.getTime() + i * 180e3).toISOString();
      rows.push(`('${id}','${HEAVY}','${sid}','${ex[i % 4]}',${i},${60 + (s % 50)},${3 + (i % 6)},'${at}')`);
      if (i === 7 && s % 10 === 0) voids.push(`('${id}','${HEAVY}')`);
      if (i === 3 && s % 4 === 0) notes.push(`('${id}','${HEAVY}','solid bar speed')`);
    }
    yield `begin;
      insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
        values ('${day}','${HEAVY}','${program}',${s},'Day ${s}','${t0.toISOString().slice(0, 10)}');
      insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, load_kg)
        select gen_random_uuid(), '${HEAVY}', '${day}', e, o::int - 1, 5, 3, 8, 100 from unnest(array['${ex.join("','")}']) with ordinality u(e, o);
      insert into sessions (id, user_id, planned_workout_id, started_at, ended_at)
        values ('${sid}','${HEAVY}','${day}','${t0.toISOString()}','${new Date(t0.getTime() + 3600e3).toISOString()}');
      insert into sets (id, user_id, session_id, exercise_id, set_index, load_kg, reps, performed_at) values ${rows.join(",")};
      ${voids.length ? `insert into set_voids (set_id, user_id) values ${voids.join(",")};` : ""}
      ${notes.length ? `insert into set_notes (set_id, user_id, note) values ${notes.join(",")};` : ""}
      insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${randomUUID()}','${HEAVY}','${t0.toISOString()}', ${80 + (s % 7) / 10});
      insert into checkins (id, user_id, kind, energy, note, recorded_at) values ('${randomUUID()}','${HEAVY}','spontaneous',3,'fine','${t0.toISOString()}');
    commit;`;
  }
}
