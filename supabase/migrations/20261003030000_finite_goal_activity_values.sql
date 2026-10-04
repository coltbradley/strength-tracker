-- BE-007: PostgreSQL numeric accepts NaN, and the existing positive/nonnegative
-- checks alone therefore admit it. Explicit numeric comparisons reject NaN and
-- both infinities without relying on NaN = NaN semantics. NULL remains valid
-- for every nullable activity measurement.

alter table goals
  add constraint goals_target_e1rm_finite check (
    target_e1rm_kg <> 'NaN'::numeric
    and target_e1rm_kg <> 'Infinity'::numeric
    and target_e1rm_kg <> '-Infinity'::numeric
  );

alter table activities
  add constraint activities_distance_finite check (
    distance_m is null or (distance_m <> 'NaN'::numeric and distance_m <> 'Infinity'::numeric and distance_m <> '-Infinity'::numeric)
  ),
  add constraint activities_ascent_finite check (
    ascent_m is null or (ascent_m <> 'NaN'::numeric and ascent_m <> 'Infinity'::numeric and ascent_m <> '-Infinity'::numeric)
  ),
  add constraint activities_descent_finite check (
    descent_m is null or (descent_m <> 'NaN'::numeric and descent_m <> 'Infinity'::numeric and descent_m <> '-Infinity'::numeric)
  ),
  add constraint activities_avg_power_finite check (
    avg_power_w is null or (avg_power_w <> 'NaN'::numeric and avg_power_w <> 'Infinity'::numeric and avg_power_w <> '-Infinity'::numeric)
  ),
  add constraint activities_avg_cadence_finite check (
    avg_cadence is null or (avg_cadence <> 'NaN'::numeric and avg_cadence <> 'Infinity'::numeric and avg_cadence <> '-Infinity'::numeric)
  );
