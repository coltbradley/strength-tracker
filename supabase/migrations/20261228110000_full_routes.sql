-- A route keeps every point that carries shape, and has a light line beside it.
--
--   1. The bounds of a stored route: 50,000 points and 300 kB, for damaged files only.
--   2. activity_routes.light_segments: the same line with at most 500 points.
--
-- The derivation is endurance-sync's (route.ts): it leaves out only what is
-- finer than GPS noise (a metre), after the same privacy trim. Seven hours of running are
-- 3,000 to 6,000 points and 8 to 15 kB. Every row held is derived again by the next
-- route backfill, whose two versions went up with it.
--
-- No RLS, grant or privacy change: both lines are of points that survived the
-- trim, in the same owner-only row. Never synced (sync.never_sync), so no
-- stream changes. Decided in docs/decisions.md, 2026-12-28 "A route keeps its
-- whole shape".

-- 1. THE BOUNDS ----------------------------------------------------------------------
--
-- A 30-hour run at a point a second keeps under 20,000 points. A point costs at
-- most six characters until two of them are 18 km apart.
alter table public.activity_routes drop constraint activity_routes_point_count;
alter table public.activity_routes add constraint activity_routes_point_count
  check (point_count between 2 and 50000);

alter table public.activity_routes drop constraint activity_routes_segments;
alter table public.activity_routes add constraint activity_routes_segments check (
  cardinality(segments) between 1 and 50
  and array_position(segments, null) is null
  and '' <> all (segments)
  and octet_length(array_to_string(segments, '')) <= 300000
  and array_to_string(segments, '') ~ '^[?-~]+$');

-- 2. THE LIGHT LINE --------------------------------------------------------------------
--
-- What the map of every activity reads, so that a thousand of them cost what
-- they did. Null: derived before there was one, and too large to stand for it.
alter table public.activity_routes
  add column light_segments text[]
    constraint activity_routes_light_segments check (
      cardinality(light_segments) between 1 and 50
      and array_position(light_segments, null) is null
      and '' <> all (light_segments)
      and octet_length(array_to_string(light_segments, '')) <= 20000
      and array_to_string(light_segments, '') ~ '^[?-~]+$');

comment on column public.activity_routes.light_segments is
  'segments again with at most 500 points, for maps and lists of many activities. Its points are '
  'points of segments, so it is trimmed alike. Null on a row derived before 20261228110000 that had more.';

update public.activity_routes set light_segments = segments where point_count <= 500;
