// The synced-table manifest: one place both candidates are checked against.
// (B) registers exactly these in sql/20_changelog.sql; (A) names exactly these
// in powersync/sync-config.yaml. test/manifest.test.mjs keeps all three equal.
export const SYNCED = {
  sessions: { stream: "my_training", pk: ["id"] },
  sets: { stream: "my_training", pk: ["id"] },
  set_voids: { stream: "my_training", pk: ["set_id"] },
  set_notes: { stream: "my_training", pk: ["set_id"] },
  session_skips: { stream: "my_training", pk: ["id"] },
  training_plans: { stream: "my_plan", pk: ["id"] },
  plan_phases: { stream: "my_plan", pk: ["id"] },
  programs: { stream: "my_plan", pk: ["id"] },
  planned_workouts: { stream: "my_plan", pk: ["id"] },
  prescriptions: { stream: "my_plan", pk: ["id"] },
  training_maxes: { stream: "my_plan", pk: ["id"] },
  goals: { stream: "my_plan", pk: ["id"] },
  bodyweight_log: { stream: "my_body", pk: ["id"] },
  checkins: { stream: "my_body", pk: ["id"] },
  symptom_episodes: { stream: "my_body", pk: ["id"] },
  symptom_reports: { stream: "my_body", pk: ["id"] },
  pain_checks: { stream: "my_body", pk: ["id"] },
  red_flags: { stream: "my_body", pk: ["id"] },
  cycle_context: { stream: "my_body", pk: ["user_id"] },
  cycle_events: { stream: "my_body", pk: ["id"] },
  activities: { stream: "my_endurance", pk: ["id"], filter: "discarded_at is null and duplicate_of is null" },
  exercise_prefs: { stream: "my_prefs", pk: ["user_id", "exercise_id"] },
  exercise_notes: { stream: "my_prefs", pk: ["user_id", "exercise_id"] },
  coach_memory: { stream: "my_prefs", pk: ["id"] },
  coach_observations: { stream: "my_prefs", pk: ["id"], exclude: ["evidence"] },
  user_config: { stream: "my_config", pk: ["user_id"] },
  app_config: { stream: "my_config", pk: ["key"] },
  client_mutations: { stream: "my_mutations", pk: ["user_id", "mutation_id"] },
  exercises: { stream: "library", pk: ["id"] },
};
export const pkExpr = (t, alias = "t") =>
  SYNCED[t].pk.map((c) => `${alias}.${c}::text`).join(` || '|' || `);
