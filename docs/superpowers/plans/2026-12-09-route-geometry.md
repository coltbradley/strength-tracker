---
status: active
---

# Route geometry: one simplified, privacy-trimmed route per activity (ST-178)

- **Branch:** `feat/route-geometry`, from `origin/main` at `4d3110a1`.
- **Decision built:** `docs/decisions.md`, "2026-12-09: Owner decisions, taken
  as recommended", GPS routes (ST-177): one simplified route per activity,
  owner-only by RLS, start and end trimmed for privacy, never sent to the coach
  or any model. Decision 10 of the native frames ("Map before ST-177") let
  ST-179 ship without a map; this gives it one to draw.
- **Inventory (2026-12-09):** `work-inventory --topic "route geometry gps
  polyline" --paths supabase/functions/endurance-sync` found no duplicate
  work. `docs/phase5-product-specs`'s provider-lifecycle spec lists route
  geometry as out of its scope.
- **Migration:** `20261209270000_activity_routes.sql`.

## What is stored

`activity_routes`, one row per canonical activity whose raw file has a GPS
track that survives the privacy trim.

| Column | What |
| --- | --- |
| `activity_id` | primary key; `(activity_id, user_id)` references `activities (id, user_id)`, on delete cascade |
| `user_id` | the owner; references `auth.users`, on delete cascade |
| `segments` | encoded polylines (Google's algorithm, precision 5), one per stretch of track outside the hidden circles |
| `point_count` | points across all segments, 2 to 500 |
| `min_lat`, `max_lat`, `min_lon`, `max_lon` | the bounding box of the stored points |
| `km_markers` | `[[km, lat, lon], ...]`: where each whole kilometre from the true start falls, only where that spot is outside the hidden circles |
| `source_points` | positioned points read from the file |
| `trim_radius_m` | the privacy radius this row was trimmed with (100 to 2,000 m) |
| `source_sha256` | the raw file it came from (`activities.raw_sha256`) |
| `derivation_version` | the algorithm's version; a better one re-derives |
| `derived_at` | when |

No row means: not derived yet, the file has no GPS (a treadmill, a strength
session), or every point is inside the hidden circles. An empty route is never
stored: a row always has something to draw.

**Privacy radius.** `user_config.route_privacy_radius_m`, default 200 m,
100 to 2,000 m, owner-editable through the existing owner update policy. No
`user_config` row reads as the default. The floor is what makes "never store
the untrimmed track" a database constraint: `trim_radius_m >= 100`.

**The trim hides circles, not just ends.** Every point within the radius of
the track's first point or of its last point is dropped, wherever in the
activity it falls, and the line is broken there (a new segment) rather than
drawn across the circle. A loop that passes the front door mid-run hides that
pass too. Fragments shorter than 50 m between hidden stretches are dropped:
they are GPS jitter at the circle's edge and would only trace the circle.
Simplification runs after the trim, on the kept points only, so no stored
point is inside a circle (a simplified chord may cross one).

## Derivation (endurance-sync)

- `route.ts`, pure: `trackFromFile` reads positions from FIT (Garmin's SDK,
  record messages), GPX (`trkpt`, with or without `<time>`, in file order) and
  TCX (`Trackpoint/Position`); `deriveRoute` trims, simplifies (Douglas-Peucker
  ranks, then the 500 most significant points at or above 2 m), encodes, and
  computes the box and markers. Deno tests cover each case the task names.
- `ingest.ts`: after a canonical row's laps and streams land (inserted,
  repaired, upgraded), the route is derived from the SAME file and upserted. A
  failure is caught, reported (`capture`, stage `route`) and returned on the
  result as `route: "failed"`; the import itself never fails for it.
- **Backfill:** `backfillRoutes` pages a user's canonical activities with a raw
  file by id, skipping rows whose route is current (same file, version and
  radius) without a download. Driven by a `/mac` op `routes` and
  `scripts/garmin-mac/run.sh routes [--after <id>]`, which loops until done.
  Idempotent (upsert by activity, a now-empty result deletes the stale row)
  and resumable (the cursor is logged per page; a re-run skips current rows).
  No migration reads files and no service-role key leaves Supabase.

## Never exposed

- No view, and no SQL function but `export_catalogue()`, reads the table
  (validate-db).
- No Edge Function but endurance-sync names it (`check-invariants` check 7),
  so neither an MCP tool nor the coach's context block can read it.
- `sync.never_sync`: fetched on demand by the owner's activity detail under
  RLS, like `activity_streams`; not copied onto devices by default.
- In the personal export (row 53): it is the athlete's own data.

## Verification

validate-db (owner reads, another user and anon read nothing, a client cannot
insert, update or delete, no view or function exposes it, the radius bounds),
check-selects, check-invariants, write-inventory `--check`, ci.yml's node list,
sync-pull alone, export and backup tests, endurance-sync and garmin-mac Deno.
