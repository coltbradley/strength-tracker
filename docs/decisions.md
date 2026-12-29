# Decision log

Deviations from the original spec, with reasons. Newest last.

## 2026-09-13 MCP clients sign in with Supabase OAuth; tokens and the tunnel stay as fallbacks

Supersedes the "OAuth documented as the upgrade path, not built" consequence of
2026-08-25. ChatGPT developer mode and claude.ai connectors only offer OAuth or
no auth, so every non-Desktop client needed a pasted token plus a relay
(2026-09-12). Supabase Auth now ships an OAuth 2.1 server (beta) with
discovery, dynamic client registration and PKCE, so the edge function only has
to be a resource server.

Spike against the hosted project, 2026-09-13 (`scripts/oauth-spike.mjs --mcp`):

- Enabling the OAuth server and enabling dynamic registration are two separate
  dashboard toggles. With only the first, discovery omits
  `registration_endpoint` and `POST /oauth/clients/register` answers 403.
- The authorize endpoint 302s to
  `https://coltbradley.github.io/strength-tracker/oauth/consent?authorization_id=…`,
  so supabase/auth#2408 (consent path dropping the Site URL's subpath) does not
  affect this project. GitHub Pages serves that path through `404.html` with
  HTTP 404 and the app renders normally.
- Access token: ES256, claims include `client_id`, `sub`, `role:
authenticated`, `aud: authenticated`, `session_id`; lifetime 3600 s; a refresh
  token is issued.
- The deployed MCP server answered `tools/list` with 200 and 33 tools for that
  token, which is only reachable through `auth.getUser` accepting it.
- Revocation timing: not yet measured (Settings, CONNECTED APPS, Disconnect,
  then call again). Until it is, the app says access stops "within the hour",
  which is true either way.

Decision: `resolveCaller` accepts a JWT only when it carries `client_id`, and
verifies it with `auth.getUser`, one round trip in the same cost class as the
`mcp_tokens` lookup. A plain session JWT is refused: the server runs as the
service role, so a browser session token must not double as an MCP credential.
Dynamic registration is open by design; the gate is the lifter's own sign-in
plus an explicit Allow on a consent page that names the client and its
redirect host. Static tokens, the coach's short-lived tokens and the tunnel
keep working.

## 2026-09-12 ChatGPT private access uses a supervised Secure MCP Tunnel

ChatGPT developer mode offers OAuth or no authentication for a custom MCP
server and has no field for a fixed header (checked against OpenAI's docs
2026-09-12), but the Strength Tracker MCP server already has safe per-user
static-bearer authorization. Rather than add OAuth's authorization endpoints, consent UI,
PKCE, refresh tokens, and dynamic registration, the local macOS supervisor
reads a dedicated bearer from Keychain and gives it only to a loopback relay.
The relay accepts only `POST /mcp` from a non-browser caller (no CORS, any
`Origin` or non-loopback `Host` refused; the first version answered preflights
with `*`, which would have let any web page on the Mac use the bearer),
replaces any caller credential, and sends
the fixed bearer to the existing Supabase endpoint. `tunnel-client` connects
that relay to an OpenAI Secure MCP Tunnel and is restarted alongside it.

The OpenAI tunnel runtime key is also read from Keychain so no reusable
credential appears in a profile, plist, shell startup file, ChatGPT app, or
repository. The server-side `mcp_tokens` lookup remains the sole user identity
and authorization authority. The tunnel is transport, not authorization.

## 2026-08-25 auth: static bearer token via mcp-remote, not OAuth

The spec flagged MCP OAuth 2.1 on Supabase as the top risk and said to spike it
first. Spiked via research instead of code, findings:

- The claude.ai / Claude Desktop custom connector UI supports only OAuth (with
  dynamic client registration) or no auth. Static header entry is broken and
  the feature request was closed "not planned" (anthropics/claude-ai-mcp
  issues #112, #644).
- `mcp-remote` (geelen/mcp-remote) supports `--header "Authorization:Bearer x"`.
  It is the standard stdio-to-HTTP bridge for Claude Desktop and keeps the
  secret in local config, out of any cloud connector UI.
- Supabase officially documents MCP servers on Edge Functions with streamable
  HTTP, deployed with `--no-verify-jwt` so the function does its own auth.
- Supabase Auth does now ship an OAuth 2.1 server with DCR and PKCE
  (docs: guides/auth/oauth-server/mcp-authentication), so the claude.ai
  connector path exists if ever needed from mobile/web. It is overkill for one
  user and DCR is open registration by default, which is its own risk.

Decision: v1 auth is a long random bearer token stored in Claude Desktop's
config (via mcp-remote --header) and in the edge function's secrets
(MCP_SECRET). Constant-time comparison in the function. OAuth 2.1 documented
as the upgrade path, not built.

Consequence: the spec's line "Claude connects from Anthropic's cloud" is wrong
for this setup. mcp-remote runs locally and connects out, so the endpoint
technically only needs to be reachable from this machine. Keeping it on
Supabase public HTTPS anyway: it's free, and it keeps the claude.ai connector
door open.

## 2026-08-25 MCP writes use the service role pinned to one user id

MCP requests authenticate with the bearer token, not a Supabase Auth session,
so there is no `auth.uid()` on that path. The edge function uses the service
role key and stamps every write with the `OWNER_USER_ID` secret. Code in
`lib/db.ts` is the only place the service client is constructed, and every
tool query filters or stamps that user id. RLS still fully protects the PWA
path. Revisit if this ever becomes multi-user (it shouldn't).

## 2026-08-25 two extra write tools: set_training_max, set_goal

The spec's six tools leave `training_maxes` and `goals` with no write path at
all: the PWA has four screens (none is TM/goal entry) and Claude couldn't
write them either. Percentage-based prescriptions are unresolvable without a
TM row, and the spec itself says that's a hard requirement. Added two small
write tools. Both are low blast radius (no history, no training record).
Tool count is now eight.
(The PWA also pins goals since 2026-10-01: see "Record: pinned means having a
goal".)

## 2026-08-25 exercises keep the upstream slug as primary key

free-exercise-db ids are stable slugs (`Barbell_Squat`). Using them directly
makes seeds idempotent, programs readable in raw SQL, and re-seeding safe.
Custom exercises use the same slug format with `source = 'custom'`.
Verified upstream: 873 exercises, Unlicense, `dist/exercises.json` is the
committed artifact (the NDJSON make target exists but its output is not
committed, so the seed script transforms JSON itself, no jq dependency).

## 2026-08-25 append-only enforced by RLS, not just convention

`sets` has insert and select policies only. With RLS deny-by-default, update
and delete are impossible for the client no matter what the app code does.
`sessions` also gets update (ending a session edits the row) but no
delete. This is the mechanism, not a lint rule; do not add the missing
policies later without a decision entry here.

## 2026-08-25 client-generated UUIDs for sessions and sets

The offline queue replays inserts with `on conflict do nothing`. That is only
idempotent if the client owns the id. `sessions.id` and `sets.id` have no
database default on purpose; the PWA generates UUIDv4 at creation time.

## 2026-08-25 repo is public open source

Decided mid-build. Consequences, applied retroactively:

- No secrets, project refs, user uuids, emails, or personal identifiers
  anywhere in the repo. Secrets exist only in deployment (edge function
  secrets, local Claude Desktop config, PWA build env). The generated seed
  and all `.env*` files are gitignored.
- Security cannot rely on the code being private: docs/security.md holds the
  threat model and argues each layer (RLS floor, invoker-rights views,
  tool-surface-as-authorization, constant-time auth, confirm gate).
- Every non-obvious design choice gets a technical rationale in this file;
  the README fronts the five load-bearing claims. Open-source readers should
  be able to reconstruct the reasoning, not just the code.
- License: MIT for the code. Exercise seed data is Unlicense upstream
  (public domain), compatible, attributed in the README.

## 2026-08-25 database validated in PGlite, not a local Supabase stack

The dev machine has no Docker, so `supabase start` is unavailable, and
eyeballing 300 lines of SQL is not verification. `scripts/validate-db.mjs`
runs the real migrations, seed, and fixtures inside PGlite (Postgres compiled
to WASM, runs in Node) with a small shim for the `auth` schema
(`auth.users`, `auth.uid()` reading a session GUC) and an `authenticated`
role, then asserts view math and RLS behavior (append-only, cross-user
isolation). Not identical to the Supabase platform (no PostgREST layer, shim
instead of GoTrue), but it executes every line of committed SQL and the
core invariants. CI can run it with zero infrastructure.

## 2026-08-25 kg everywhere in storage, lb is display-only

Single unit in the database avoids a class of conversion bugs in views and
analytics. The PWA converts at the edge (display and steppers) with a
settings toggle. Plate rounding (nearest 2.5 kg / 5 lb) happens client-side
and in `v_resolved_prescriptions.plate_load_kg` for convenience.

## 2026-08-25 first adversarial review round: what it changed

Five finder agents (correctness x2, cross-layer contracts, cleanup,
conventions) plus two verifiers ran over the whole repo; 20 findings
confirmed, 1 refuted. The structural fixes, with reasoning:

- **Timezone bucketing via `app.tz`.** Views bucketed dates and ISO weeks in
  DB time (UTC), so a Sunday-evening Pacific session landed in Monday's week
  and could pick the wrong effective TM. Views now bucket through `app_tz()`,
  a function reading the `app.tz` database setting (UTC fallback). One
  setting per deployment, no schema change per user, still stateless views.
- **`goals` gained `unique (user_id, exercise_id)`.** "One goal per
  exercise" was app-layer convention enforced by a non-transactional
  delete-then-insert, which loses the goal on partial failure and duplicates
  it under concurrency. The constraint makes `set_goal` a single upsert:
  atomic, convergent.
- **Program replace inverted to insert-then-delete.** PostgREST has no
  transactions, and deleting the old unconfirmed parse before inserting the
  new one meant a mid-insert failure destroyed the only copy. Now the new
  program lands fully before the old one is removed; a failed attempt can
  leave a stray unconfirmed program (reported in the result), never a lost
  one. Asymmetry chosen deliberately: stray beats gone.
- **Outbox dead-lettering.** Retry-forever on the head item meant one
  permanent failure (FK to a deleted prescription, RLS after sign-out)
  jammed every later write behind it, and the only escape wiped IndexedDB,
  losing training data. Errors are now classified: transient retries,
  permanent parks the item (kept, visible, manually retryable) and the queue
  moves on. The one auto-repair: a set whose prescription was deleted
  server-side retries once with `prescription_id = null`, because the set
  data matters more than the planned-vs-actual link.
- **OTP code fallback on login.** On an installed iOS PWA the magic link
  opens in Safari, whose storage the installed app cannot see, so link-only
  auth locks the app out. The email's 6-digit code, entered in-app, is the
  reliable path.
- **Row caps everywhere PostgREST truncates.** Unbounded ascending queries
  silently drop the newest rows at the 1000-row default cap. History queries
  now order descending with explicit limits and reverse in code, and session
  set counts come from a `v_session_set_counts` view instead of counting
  fetched rows.
- **Editing migrations in place was allowed this round** because nothing has
  been deployed anywhere. First deploy freezes them; after that, changes are
  new migration files only.

Fixed without ceremony: exact-873 seed assertions became ranges (upstream
grows), case-sensitive Bearer scheme check, calendar-invalid dates passing
the ISO regex, per-screen duplicated formatting extracted to shared helpers,
stepper bounds mirroring DB checks.

## 2026-08-25 index-card redesign adopted from a Claude Design prototype

The visual direction came from a design prototype authored against this repo
("codebase fit" variant: same four routes, same append-only model, no schema
changes required except one). What it changed and why:

- **Tap-to-type joins the steppers.** The original "steppers only, no
  keyboard" rule existed to avoid the OS keyboard (viewport shift, locale
  decimal keys). The design keeps that reasoning but adds an in-app number
  pad component: no OS keyboard, no viewport resize, and the big value
  becomes the tap target. Steppers remain underneath. If gym use proves the
  pad unnecessary, it deletes cleanly.
- **Plate calculator, client-only.** `plate_load_kg` only rounds; nothing
  computed a plate stack. Added `lib/plates.ts` (pure, tested greedy split),
  a plate sheet, and a plates-on-hand setting stored in kg (canonical unit).
  Gated to barbell and machine (bar weight 0) equipment only.
- **Rest is now recorded, append-only intact.** `sets.rest_seconds_actual`
  (nullable int) stamps the observed rest BEFORE a set at insert time; no
  update to prior rows, so the RLS append-only design holds. `v_rest`
  remains the timestamp-derived fallback. Folded into the existing migration
  because nothing is deployed yet.
- **No fabricated dates.** The prototype shows weekday dates on Today; the
  schema has no calendar mapping for planned workouts, so the build uses
  DAY N from day_index and real dates only where they exist. Adding a
  start-date column was considered and rejected: the coach's screenshots
  don't reliably carry dates either.

## 2026-08-26 deployment: app.tz became a config table

Deploying to a real Supabase project surfaced a managed-Postgres limit:
`alter database ... set` for custom GUCs is superuser-only, and even the
`postgres` role gets "permission denied to set parameter". The GUC-based
`app_tz()` could never be configured in production. Replaced by migration
`20260825130000_app_config.sql`: a one-row `app_config` table (RLS,
select-only for authenticated since invoker-rights views call `app_tz()` on
that path) and `app_tz()` rewritten to read it. Same UTC fallback, same
contract, needs only DML to configure. First post-deploy migration, so it is
a new file, not an edit.

Also hit: free-tier projects cannot customize auth email templates without a
custom SMTP provider, so the magic-link email cannot show the `{{ .Token }}`
code yet. The template is committed (`supabase/templates/magic_link.html` +
config.toml) and `supabase config push` applies it once SMTP exists or the
plan changes; until then, installed-app sign-in falls back to using the
magic link in the browser.

## 2026-08-25 planning round: dates, notes, corrections, library

User-driven feature round (see the PR/commit for the code). Deviations and
reversals, with reasoning:

- **"No fabricated dates" reversed — planned_workouts.scheduled_date.** The
  earlier decision rejected a date column because coach screenshots don't
  carry dates. The user explicitly wants a week to look forward to and a
  hard rule: a workout can only be STARTED on its scheduled day (edited any
  day). Dates are nullable; undated programs keep the old first-unfinished-
  is-today inference, so nothing is fabricated — dates exist only when the
  user or the parse sets them.
- **Two note fields, two owners.** `planned_workouts.notes` stays coach
  notes (MCP parse). New `plan_note` is the user's pre-workout note, edited
  in the PWA plan editor. Post-workout notes were already `sessions.notes`
  (End screen). Keeping them separate means a re-parse can never clobber the
  user's own words.
- **Sets stay append-only; deletion is voiding.** "Delete a set" is an
  insert into `set_voids` (append-only: select+insert policies only). A new
  `v_live_sets` view (sets minus voids minus discarded sessions) is the one
  definition of "sets that count"; every derived view and every PWA read
  goes through it. The raw row survives for audit.
- **Sessions get soft delete.** `sessions.discarded_at` (update, which RLS
  already allowed) instead of a delete policy. Discard is offered on the End
  screen and on past sessions in History.
- **Skip semantics live at two levels.** A planned workout skips in the DB
  (`skipped_at`, so the week view shows it and Claude can see adherence
  honestly). An exercise skipped mid-session is session-local UI state
  (IndexedDB) — the analytical record is simply that no sets were logged;
  logging a set auto-unskips.
- **Reorder = swap both day_index and scheduled_date** with the adjacent
  workout ("move leg day before push day" means swap the days wholesale).
  day_index is unique per program, so the swap routes through a temp slot.
  Duplicate copies a workout + prescriptions to a chosen date at the end of
  the day order.
- **Planning writes are online-only.** The offline outbox stays reserved for
  session-critical tables (sessions/sets/set_voids). Plan edits are direct
  Supabase writes with toasts; planning happens at home, and keeping the
  outbox op set small protects the replay-ordering guarantees.
- **Exercise library grew a second seed.** `exercises.curated.sql`
  (source='curated', ~105 rows): commercial-gym machines, specialty barbell
  work, unilateral/anti-rotation accessories, runner and climber staples
  missing from free-exercise-db. Each seed's upsert only updates rows with
  its own source tag. MCP gained add_exercise (source='custom') and
  update_exercise, which re-tags edited library rows as 'custom' so
  re-seeding free-exercise-db can't revert an edit. No delete tool: sets
  reference exercises forever.
- **Home button in session.** The session screen footer gained Home; the
  active session keeps running (resume banner on Today) so history and the
  upcoming week are reachable mid-workout.
- **Known accepted risk: reorder swap is non-atomic.** PostgREST has no
  transactions, so the day_index swap is three updates through a temp slot
  (10000+). A failure mid-swap can leave a workout at a temp index; retrying
  the same swap self-heals, and the plan editor's date field remains the
  recovery path. Acceptable for a single-user planner; revisit only if it
  ever actually bites.

## 2026-08-26 open-session lifecycle

Real use on day one surfaced a dead end: a session left open (started, never
finished) kept the resume banner up forever, which hides every Start button —
the flow had no exit that didn't go through the session screen. Fixes, all
client-side (no schema change):

- **End-of-day auto-complete.** On app open, any open session started on a
  previous local day is closed: `ended_at` = its last set's `performed_at`
  (clamped to `started_at`). An open stale session with NO sets is
  auto-discarded instead — completing it would falsely mark the planned
  workout done. Runs in `syncOpenSessions` (data.ts), called from Today's
  mount; offline it silently waits for the next online launch.
- **Stale local pointer cleanup.** If the device's activeSession cache points
  at a session that is ended or discarded server-side, the cache is cleared.
  A session missing from the server entirely is left alone — its insert may
  still be in the outbox.
- **Orphan adoption.** A same-day open session the device has no cache for
  (other device, restored phone) surfaces as a card on Today with
  Resume / Finish / Discard; adoption rebuilds the session caches
  (prescriptions from the plan, extras from already-logged sets).
- **Finish shortcut on the resume banner.** Ending a session no longer
  requires going through the set-entry screen.
- "Pause" is deliberately not a feature: leaving a session open IS the pause,
  and the end-of-day sweep bounds how long it can dangle.

## 2026-08-26 in-session flow round ("I can't see all the exercises")

Real gym use exposed both a design problem and two state bugs behind the
same symptom. `docs/flows.md` (new) is now the canonical flow map.

- **The workout is a section, not a modal.** The exercise drawer is gone.
  A WORKOUT section lives inside the session scroll: every exercise with
  target, logged count, skip state, the current one marked with an inset
  accent rule; day-level plan/coach notes render at its top. The footer's
  "Workout n/n" button is the always-visible progress glance and jumps to
  the section. Rejected: horizontal pill rails (hide off-screen exercises —
  the complaint restated) and the Strong/Hevy full-list inversion (dethrones
  the big-stepper logging surface).
- **No logged set may be invisible.** Sets whose prescription link is null
  or dangling (prescription deleted mid-session, outbox FK repair, lost
  extras cache, cross-device logs) are claimed by the first rx entry for
  their exercise, or get a synthesized fallback entry. Previously they
  counted toward set numbering while appearing nowhere.
- **An empty prescription snapshot heals itself.** Start writes the rx
  snapshot once; if it's empty (offline/cold start) the session bootstrap
  refetches when connectivity returns and repairs the cache. Start also
  always fetches fresh (a backgrounded PWA's in-memory rx can be hours old)
  and warns when starting fully offline with no targets.
- **Ending an empty session defaults to discard** — an accidental start must
  not mark the planned day DONE. "End anyway" remains as a ghost action.
- **Late corrections in History.** Sets can be voided after the session
  ended (same append-only mechanism); session meta (notes/sRPE) is cached
  for offline read-back.
- **Orphan reconciliation trusts the outbox first.** The open-session sweep
  flushes and excludes sessions with queued updates, so a finish/discard
  done offline is never misread as an abandoned session (which Discard
  would then have soft-deleted). The outbox FK repair now also checks the
  constraint is actually the prescription one before stripping the link.
- Smaller: double-tap Start can't create two sessions; voiding the set that
  started the rest clock cancels the clock; session-scoped caches are
  deleted when the session closes; rest alerts get a Settings row that
  requests notification permission (the strip itself never prompts).

## 2026-08-26 design round: calendar week, accordion logging, supersets, set notes

Owner-driven refinement pass, informed by a best-practice sweep of Strong /
Hevy / Fitbod / Boostcamp adapted to the index-card idiom.

- **Today is a calendar.** A Mon–Sun strip (weekday letter + date + state
  glyph: accent underline today, dot done, struck skipped, red missed, dim
  rest) with the selected day previewing inline below — the week context
  never leaves the screen. Out-of-week and undated days live in LATER.
  Undated programs keep the ruled list (a calendar needs dates). Month grids
  and streak badges rejected as motivational-app noise.
- **The session is an accordion.** One exercise open at a time, logging
  surface inside it: warmup/working toggle (backoff dropped from the UI —
  the enum value stays legal for history), reps above load, load steps ±5
  display units only + tap-to-type, "LOG SET n OF m" counts WORKING sets
  against the prescription (warmups don't consume it). Completing an
  exercise surfaces a NEXT ▸ hint; deliberate tap, never auto-advance.
  Skip/remove live on closed rows only.
- **Supersets are display, not enforcement.** prescriptions.superset_group
  (1=A…26=Z) set by the MCP parse or the plan editor; consecutive group
  members get A1/A2 mono tags and a hairline bracket rail. Logging order
  stays free — append-only capture doesn't care.
- **Per-set notes are a separate mutable row.** set_notes (set_id pk,
  editable, last-write-wins — the sessions.notes mutability class), so sets
  stay append-only. The outbox's one MERGING upsert. Collapsed "+ NOTE"
  affordance; existing notes preview inline and in History under the exact
  set.
- **The bar is a property of the exercise.** Per-exercise bar choice
  (NO BAR / catalog) persisted device-locally; defaults barbell→global bar,
  everything else→none. Fixes the leg-press-with-a-45 miscount for any
  plate-loaded machine. (Reversed 2026-10-01: the per-exercise record,
  including this bar choice, now syncs across devices; see "Per-exercise prefs
  sync across devices". Global settings stay device-local.)
- Smaller: default rest is typed (number pad) with any 0–3600 s value
  surviving reload (the preset-only init was silently resetting custom
  values); the top-left title navigates home; History renders set notes.

## 2026-08-26 hierarchy round (first real-data screenshot)

Live use with a real coach parse exposed hierarchy failures. Governing rule
adopted: every screen has ONE obvious primary action; reference text
collapses until asked for; parse artifacts never dominate.

- **The primary action always exists and leads.** The selected day's card
  puts Start (or "Start again" for an already-done today, or Move-to-today)
  ABOVE the exercise list. DONE no longer strands the day with no action —
  losing the Start button to a state label was the round's trigger.
- **Notes are reference, not headline.** New Note component clamps anything
  over ~120 chars to two lines with MORE/LESS; used for coach + plan notes
  on Today and Session. Program source_note no longer renders on Today at
  all (provenance belongs to the parse conversation).
- **Ramp brackets are one exercise.** Coach schemes like 1×8-15 / 1×6-8 /
  3×3-5 parse as separate prescriptions (correct data) but now render as ONE
  row ("1×8-15 · 1×6-8 · 3×3-5") on Today and ONE accordion entry in the
  session, which walks the brackets: LOG SET n OF total counts across them,
  each set links to the bracket it fulfills (adherence stays per-bracket),
  crossing a bracket re-prefills its reps/load, and the context line shows
  "NOW 3-5 REPS". Non-consecutive repeats of an exercise stay separate
  entries.
- **upsert_program now constrains notes** (coach's own words, ≤300 chars;
  source_note ≤120) and instructs the parser to keep caveats in chat — the
  screenshot's wall of parse commentary came from the tool being too
  permissive.
- **Board-wide hierarchy audit applied** (same round): completed exercises
  demote the log button ("LOG EXTRA SET", outline) and promote NEXT to the
  primary; History's session discard is the word DISCARD, never ✕ (✕ =
  single-set void, app-wide); End collapses the note behind "Add note" so
  End session sits above the fold, and the empty-session variant no longer
  duplicates discard; Plan leads with EXERCISES (schedule/note/duplicate/
  delete follow), reorder shrinks to chips, coach note collapses; Login
  leads with "tap the link" and tucks the installed-app fallback into
  microcopy; Sign out is two-tap like every destructive action; "LOGGED ·
  APPEND ONLY" is just "LOGGED"; History has a first-run empty state;
  PlateSheet has one exit. One accent element per screen holds everywhere.
- **MCP delete tools** (same day): delete_program (unconfirmed freely;
  confirmed only with an explicit flag after chat approval; logged
  sessions/sets always survive via FK nulling) and delete_exercise (custom
  - unreferenced only — the FK restraint IS the guarantee; seeded rows
    refuse since re-seeding restores them). The "exercises are never deleted"
    hard rule softened to "referenced or seeded exercises are never deleted".
- **CI gained workflow_dispatch**: GitHub silently dropped push events for
  two consecutive pushes (64c9705, d8821c0 — commits landed, zero workflow
  runs); manual dispatch is the recovery path for both workflows now.

## 2026-08-27 polish round phase A: one stylesheet, real contrast, a settings registry

Five audit reports (`.audit/`) drove a pass over the presentation layer, a
batch of correctness bugs, and settings. What changed structurally, and why:

- **theme.css folded into styles.css; the seam is tokens, not selectors.**
  The two files re-declared the same `:root` block byte for byte, so every
  colour change needed two edits and drifted between them; and 19 of
  theme.css's selectors were load-bearing base rules, not a skin, so the split
  never actually separated "theme" from "structure". A skin/base split only
  works when the skin is a closed set of values. The replacement is one file
  with `@layer tokens / base / components / utilities`: the theme boundary is
  the token layer, which IS a closed set, and swapping it can't take layout
  with it. `--ink-rgb` became six ink roles (58 hand-inlined
  `rgba(42,45,50,a)` literals across 17 alphas, now zero), 20 ad-hoc sizes
  became a 9-step scale, and composite rule tokens expose their colour
  separately so nothing has to re-inline. ~185 lines of dead CSS went, each
  re-verified against the TSX including template-literal class construction.
- **Contrast, and the accent moved to #bd5410.** Every text token now clears
  WCAG AA. The old `--accent` #e7792e was 2.53:1 on paper and 2.79:1 for
  button text — decorative, not readable, on a phone held at arm's length in
  a bright gym. #bd5410 is 4.08:1 on paper and 4.51:1 for #fff9eb text on it.
  `--text-dim` 3.24 → 4.89, `--warn` 4.24 → 5.22, and the ten "faint" greys
  (2.0–2.5:1) collapsed into `--text-dim` rather than being nudged one by one.
  Accepted: 4.08:1 is AA for large text and UI components, not for accent-
  coloured body copy, so the accent is never used for small prose.
- **Fonts are self-hosted.** Chivo and Chivo Mono came in through a Google
  Fonts `@import` while the service worker deliberately caches nothing
  cross-origin. The offline promise was therefore already broken on the one
  axis nobody checks: a cold offline launch rendered in system fonts with
  letter-spacing tuned for Chivo. Four variable woff2 (94 KB) now ship in the
  bundle and are precached. Self-hosting also removes a third-party request
  from a single-user app that otherwise talks only to Supabase.
- **Settings became a typed registry, and got no database table.** One
  declaration per setting carries storage, validation, migration, hook,
  export and its rendered control; adding a setting was four files and is now
  about seven lines, behind a versioned envelope with a tested v0→v1
  migration that preserves existing plate/bar/rest/unit choices. Deliberately
  NOT added: `user_settings` or `exercise_prefs` tables. Every one of these
  values is a property of the phone and the gym it walks into (which plates
  are on the rack, which bar, which increment), not of the training record;
  putting them in Postgres would create a third write-ownership class beside
  "PWA writes actuals" and "both write plans", for data no view and no MCP
  tool reads. Accepted cost: settings do not sync across devices, and a
  cleared browser storage loses them. (Reversed for the per-exercise record
  only, 2026-10-01 "Per-exercise prefs sync across devices"; every global
  setting is still device-local.) Export exists; training data is never
  in there.
- **Two correctness fixes changed semantics, not just behaviour.** A planned
  day now reads DONE only when its session has `ended_at` — an open session
  used to mark its day done, so mid-workout the same day showed RESUME and
  "Start again" at once, and an abandoned start silently counted as training.
  And "discard empty session" now requires a SERVER-confirmed zero: the local
  set count can be empty simply because this device never had the cache, and
  the old code led with Discard on that, verified against a case that would
  have offered to discard three logged sets. An unconfirmed count now says so
  and offers only End.
- Also fixed, without ceremony: End could render permanently blank (no
  try/catch around its bootstrap); finishing a session did not invalidate the
  derived caches that discarding did, so offline the day never showed DONE
  and the next session prefilled stale; orphan-recovery and Start could both
  render, opening two concurrent sessions (one gate now governs every Start);
  volume-chart week labels were a day early in PDT (`new Date` on a date-only
  string parses as UTC); `getLastActuals` scanned at most 1000 sets and then
  silently decayed, now keyset-paginated; duplicating a planned day dropped
  `superset_group`; sign out now consults the outbox instead of discarding
  unsynced sets in silence. Tests 33 → 82.

## 2026-08-27 per-side load: load_kg is always the TOTAL system load

`sets` and `prescriptions` had no unilateral convention at all, so a dumbbell
row logged as "30" was ambiguous between 30 per hand and 60 total. Nothing in
the schema recorded which, and every day of use accumulated more mixed data.
This was the round's one approved schema change; time-based sets, bodyweight

- added load and per-set RPE were considered and declined.

* **`load_kg` is the total system load, everywhere, always.** A pair of 30 kg
  dumbbells is 60. `v_e1rm`, `v_weekly_volume`, `v_adherence` and every future
  query keep working untouched and keep being right. The alternative — store
  the number the user typed and make readers multiply — pushes the ambiguity
  into every reader that will ever exist, including Claude's MCP reads, and
  guarantees that one of them eventually forgets.
* **`load_entry` records how the number was EXPRESSED**, so the UI can still
  show and prefill "30 × 2" and Claude can quote back what the lifter
  actually said. `'per_side'` means one side was entered and both sides moved
  together; `'total'` means the number is already the whole system.
* **NULL is not 'total'.** `sets` is append-only and RLS has no update path,
  so pre-convention rows can never be corrected: their ambiguity is permanent
  and has to stay visible. The column is nullable with no default —
  defaulting to `'total'` would have backdated an assertion nobody made
  across every row already logged. `get_lift_history` says so in its
  description and tells Claude to call NULL-mode dumbbell numbers ambiguous
  rather than reporting them as fact. Accepted risk: a trend line that
  crosses the NULL/asserted boundary can be an artefact of the convention
  rather than of training, and no migration can fix that.
* **The plan side carries the same column.** Without it, a coach's "DB row
  3×10 @ 30" would sit in `prescriptions.load_kg` as a per-hand number while
  sets stored totals, and `v_adherence` would report a phantom +30 kg
  overshoot on every dumbbell set it ever compared. `upsert_program` now
  instructs the parser to double per-hand numbers into `load_kg` and mark
  them `per_side`, and echoes both figures in its review table.
* **Single-arm work is `'total'`, not `'per_side'`.** One 30 kg dumbbell in a
  one-arm row IS the whole system for that rep. What is per side there is the
  REPS, and reps-per-side is deliberately not modelled — log each side as its
  own set. Calling that case `per_side` would have doubled its tonnage, which
  is exactly the corruption the column exists to prevent.
* **No hint column on `exercises`.** It is a shared library seeded from two
  sources: free-exercise-db carries no unilateral field, so 873 generated
  rows could never be populated and every re-seed would write the column back
  to null. The UI derives its default from `equipment` and the movement name
  (dumbbell, and not single-/one-arm/alternating → per_side) and persists any
  override in the per-exercise settings (device-local when this was written;
  synced across devices since 2026-10-01, see "Per-exercise prefs sync across
  devices"), next to bar and increment. A wrong default costs one tap;
  `load_entry` on the row is what makes the record honest.
* A check constraint refuses `'per_side'` on a 0 kg bodyweight set, and on a
  "by feel" prescription with no load: half of nothing is still nothing.
* Validated in PGlite (the 2026-08-25 precedent): full migration chain from
  scratch, all 29 existing view and RLS checks still green, plus 15 new
  assertions covering the enum, the three-state NULL/total/per_side
  distinction, unchanged tonnage and e1RM math on totals, `v_adherence`
  surfacing both entry modes, and the append-only guarantee that NULL rows
  can never be backfilled.

## 2026-08-27 "today" is one date, read from `app_config.tz`

Three writers had three definitions of the calendar day that
`training_maxes.effective_date` is written and compared against:

| where      | definition                            | source                     |
| ---------- | ------------------------------------- | -------------------------- |
| SQL views  | `(now() at time zone app_tz())::date` | `20260825120003_views.sql` |
| MCP server | UTC                                   | `lib/dates.ts`             |
| PWA        | device local                          | `pwa/src/lib/format.ts`    |

With `app_config.tz = 'America/Los_Angeles'` (what `docs/setup.md` tells you to
set), the MCP server's UTC "today" runs a day ahead of everyone else's for the
last 7-8 hours of each local day. Reproduced against the real migrations in
PGlite at 2026-08-27T02:30Z, which is 19:30 on the 26th in Los Angeles:

1. `set_training_max` stamped `effective_date = 2026-08-27` and reported
   success.
2. Its own future-date warning could not fire, because `isFuture` compared the
   stamp against the same wrong UTC today.
3. `v_current_tm` (`effective_date <= app_tz() today`) could not see the row,
   so the app kept showing the old TM.
4. A follow-up `%TM` `upsert_program` failed with "no current training max",
   and the branch that exists to explain exactly that missed too:
   `.gt("effective_date", todayIso())` excludes a row dated exactly today.
5. The PWA (device local) and the MCP (UTC) writing that same evening produced
   two `training_maxes` rows for one lifter-day.

Decision: the MCP server reads the same `app_config` row `app_tz()` reads.
`todayIso(db)` is now async and formats through
`Intl.DateTimeFormat(...).formatToParts` in that zone, which is the TypeScript
equivalent of `(instant at time zone tz)::date`. The timezone is cached for the
life of the isolate (it is deployment config, not per-request data), so a
change to `app_config.tz` takes effect on the next cold start. An unreadable
`app_config` row throws rather than falling back to UTC: silently guessing a
timezone is the defect being fixed. A genuinely absent row still falls back to
UTC, matching the SQL `coalesce(..., 'UTC')`.

The boundary comparison in `upsert_program` became `.gte`. The database owns
the boundary day: a TM dated exactly today is either already current (so it is
never in the missing list) or the view has not reached it, and `.gt` dropped
precisely that row.

**The PWA's device-local today stays device-local, deliberately.** The phone is
where the lifter is; a set logged at 21:00 belongs on the day the lifter just
trained, whatever `app_config.tz` says. `app_config.tz` is the _home_ timezone,
the fixed reference the database needs because Postgres has no device. The two
agree except while travelling across a date boundary, and there the phone is
right about the workout and the home timezone is right about the weekly
buckets. Do not "fix" the PWA to read `app_config.tz`, and do not make the MCP
server read a device clock — it has none.

Not every date has to agree. `defaultSince()` in `get_lift_history` stays UTC
and says so in a comment: it is the far end of a rolling 90-day window, not a
day the lifter experiences, and nothing keys off it. Only dates compared
against `app_tz()` dates have to match.

Coverage, both halves pinned to the same instant so they cannot drift apart:
`supabase/functions/mcp-server/lib/dates.test.ts` (Deno, run in CI) for the
TypeScript formatter, and a new check in `scripts/validate-db.mjs` for the SQL
rule and the `.gt`/`.gte` boundary.

## 2026-08-27 signing out clears the device cache (never the outbox)

Signing out ended the Supabase session and did nothing else. Everything the
app had cached to work offline — programs, planned workouts, sessions, sets,
training maxes, coach notes — stayed in the IndexedDB `kv` store, readable by
whoever opened the app next. Reproduced in the demo harness: after sign-out the
Login screen renders while `plannedWorkouts` and `trainingMaxes` (with values)
are still there, and offline they would stay there indefinitely, because the
refetch that would replace them cannot run.

`onAuthStateChange` now clears `kv` on `SIGNED_OUT` (`cacheClearAll` in
`lib/db.ts`, called from `hooks/useAuth.ts`).

**The outbox is deliberately not touched.** It holds sets that exist nowhere
else. The sign-out flow already asks about those in its own confirmation step
("N unsynced — sign out anyway?" → "Discard unsynced sets and sign out"), and a
cache drop must never be the thing that discards them. Both halves are pinned
in `lib/db.test.ts`.

This is a prerequisite for the multi-user question, not an answer to it. Cache
keys still carry no user id, so a _different_ user signing in without the
previous one signing out first would still read the previous user's cache.
Closing that needs either per-user key prefixes or a clear on user-id change,
and that is a decision to make alongside the rest of the multi-user work
(`app_config.tz` is one global row, `exercises` has no owner, and the MCP
server is pinned to `OWNER_USER_ID` — see the 2026-08-25 service-role entry).

## 2026-08-27 multi-user: identity is the token, ownership is a side table

The schema was per-user from day one — every training table carries `user_id`,
33 RLS policies enforce it, views are `security_invoker` so RLS reaches every
derived metric. Three things assumed exactly one person anyway, and all three
are now closed. Migration `20260827180000_multi_user.sql`.

**The MCP server had one credential and one identity.** `lib/db.ts` built a
service-role client pinned to `OWNER_USER_ID`; `requireAuth` compared a single
`MCP_SECRET`. Anyone holding that secret WAS that user. Now a token is the
identity: `mcp_tokens` maps a SHA-256 digest to a `user_id`, `resolveCaller`
looks it up, and `dbFor(userId)` builds the handle per request.

Chose static per-user tokens over Supabase JWTs and over OAuth. JWTs expire
hourly, which is unusable in a config file a client reads at launch. OAuth is
what claude.ai and ChatGPT prefer for one-click connector installs, but running
an authorization server (PKCE, dynamic client registration, consent UI) is a
project in itself and would still need exactly the per-user identity built here.
Bearer tokens are what every MCP client supports today, so this is the version
that works everywhere now and does not preclude OAuth later.

The sharp edge is caching. `getDb()` returned a module-level singleton, which
was correct when the owner came from an env var and would have been a
cross-user data leak the moment it came from a request: edge isolates are
reused, and every tool trusts `db.ownerId` completely. `getClient()` still
caches the connection (it holds no user state); the `Db` handle is built fresh
per request and the comment there says why. `lib/dates.ts` had the same shape —
a single `cachedTz` slot — and is now a Map keyed by user.

**One global timezone.** `app_config.tz` was a single row and five views called
`app_tz()`. The fix is `app_tz(user_id)`, and the views pass the user id OF THE
ROW they are bucketing rather than asking who is asking. A training max becomes
effective in ITS OWNER's calendar. That is the correct semantics anyway, and it
is what makes the service-role path right without impersonating anyone —
`auth.uid()` is null there, so a view reading the caller would have silently
fallen back to the deployment default. `app_config.tz` survives as that default,
which is the right answer for a household in one timezone.

**An unowned exercise library.** `exercises_insert_custom` let any authenticated
user insert `source = 'custom'`, visible to everyone. CLAUDE.md forbids a
per-user column on `exercises` (873 generated rows would carry a null forever
and every re-seed would write it back), so ownership lives in `exercise_owners`.
Seeded rows have no entry and stay shared, which is right: a library is not
anyone's data. Claiming is an `after insert` trigger so the invariant cannot be
forgotten by a new writer; the service-role path has no `auth.uid()` and
inserts the owner row itself. The backfill assigns each custom exercise to
whoever actually referenced it, which needs no guess about who "the" user is.

Because the service role bypasses RLS, the scoping had to be repeated in the
MCP tools: `requireExercise` is the single gate every tool naming an exercise
passes through, and `search_exercises` filters explicitly. Another person's
custom lift reports as _unknown_, not as forbidden — confirming that an id
exists but belongs to someone else is itself a leak.

### The client half

Queued writes leave `user_id` to the database default (`auth.uid()`). That was
safe while one person could be signed in and became a data-integrity hazard the
moment two could: a set queued offline by one user and flushed after another
signed in would be stamped, permanently and append-only, with the wrong owner.
Outbox items now carry their owner and the flusher holds anything that is not
the current user's — held, never dropped, and still counted in the sync pill so
it cannot go quietly missing. Items queued before this shipped carry no owner
and are treated as the current user's, which is exactly what they already were.

The device cache is claimed by one user id in localStorage and cleared when it
changes. Cache keys are deliberately NOT namespaced: `cacheKeys` is the single
vocabulary for every key in the app, and threading a user through it would give
forty call sites a chance to get the prefix wrong. One marker has one place to
be wrong. When localStorage is unavailable the check is skipped rather than
clearing every load, which would have destroyed the offline promise in private
mode for no gain (IndexedDB is per-session there anyway).

Sign-out no longer claims to "discard unsynced sets". It never did discard
them, and now they are explicitly held for their owner, so the button says so.

### Not done, deliberately

PWA settings stay device-local. Two people sharing one phone share its plate
inventory and per-exercise preferences. Making them per-user means a
`user_settings` table, which CLAUDE.md rules out as a third write-ownership
class for data no view and no MCP tool reads. Two phones, no overlap, and that
is the expected setup.

(Reversed in part, 2026-10-01 "Per-exercise prefs sync across devices": the
per-exercise preferences are now an account-synced record in `exercise_prefs`,
owner-scoped, and two people sharing one phone NO LONGER share them (the
previous account's prefs are dropped on an account change). The plate and bar
inventories and every other global setting remain shared device-local state.)

There is no timezone control in the app. It is a SQL one-liner in setup.md that
changes about once in a lifetime, and putting it in device-local settings would
be the wrong home for a server-side per-user value.

## 2026-08-27 toasts sat on the topbar, and how the sweep missed it

A toast is `position: fixed` anchored to the top of the viewport, 92vw wide,
alive for 4.5s and stackable three deep. That put it directly on the topbar,
and because it is a real element in the hit test it swallowed every tap aimed
at the settings gear and the wordmark's go-to-Today button for as long as it
showed. An error toast is precisely when someone reaches for settings.

Two changes, either of which fixes the blocking; both are worth having.
`pointer-events: none` on `.toasts`, because an overlay with no interactive
content must never be in the hit path on ANY screen size, measured or not. And
`top: var(--topbar-h)`, published by the shell from a ResizeObserver (the same
idea as `--kb` in `<Sheet>`), so the toast does not visually cover the chrome
either. Measured rather than hard-coded: the topbar's height moves with the
safe-area inset, the font and the breakpoint's gutter.

**Why the earlier responsive sweep called this clean.** It measured geometry —
document overflow, elements outside the viewport, character stacking, computed
tap-target size — and geometry cannot see occlusion. Every one of those checks
passes on a button with a toast sitting on top of it. It also only ever
measured at scroll-top, and never opened a sheet, so overlays were not in the
DOM at all when it ran.

The check that finds this class is `document.elementFromPoint` at the centre
and four inset corners of every interactive element: if the topmost element
there is not the control or its descendant, the control is unreachable. It
catches occlusion from any cause at once — fixed overlays, modal backdrops, and
a neighbouring control's `::after` hit extension stealing taps — because
hit-testing attributes a pseudo-element to the element that owns it.

Three things that harness has to get right, each of which produced a false
positive first:

- Clip by scroll containers, not the viewport. An element inside `.content`
  can be below that container's clip while still "on screen" by its own
  coordinates. It is scrolled away, not covered.
- Settle animations before measuring. Sheets slide in with a `rise` keyframe,
  and CSS animations do not advance in a hidden tab — which is where an
  automated sweep runs — so an unsettled sheet measures as sitting entirely
  below the fold. `getAnimations().forEach(a => a.finish())` first.
- A modal backdrop covering the page is the point of a modal, not a defect.

`.sheet-close` measures 44.5x42.2 rather than 44x44: its hit extension reaches
16.25px above the ink and `.sheet` has 16px of top padding, so the top ~2px is
clipped by the sheet's own overflow. Left alone — closing it means adding
padding to the top of every sheet for half a millimetre on the one control that
is also dismissable by backdrop tap and by ESC. Recorded in styles.css beside
the family so the next person measures rather than trusting the rule.

## 2026-08-28 the app plans workouts now (reverses a non-goal)

`spec.md` and `plan.md` both listed "in-app routine editor" as a non-goal. The
premise was a division of labour: the coach programs, Claude parses, the app
captures. Reversed on the owner's request, and the reasons it was worth
reversing are worth recording.

The editor that existed could only edit days that already existed. The only
`insert` into `planned_workouts` anywhere in the PWA lived inside _Duplicate to
another day_, so a day could be copied but never created — and before the first
MCP-parsed program existed there was no planning affordance at all. The whole
empty state was "Start empty session". That is not a deliberate boundary, it is
a hole: planning was possible only if Claude had already planned something.

What changed:

- **A day is created from the calendar**, on the day being planned ("Plan this
  day" on an empty date, "Plan a workout" from the empty state). It is dated by
  construction, which matters more than it sounds: a day with no
  `scheduled_date` does not merely sort oddly, it leaves the calendar entirely
  — the week strip disappears and Today falls back to a DAY 1..N list. An
  undated day now says so in the editor.
- **Adding an exercise opens its editor on the new row.** It used to insert a
  fixed 3x8-by-feel and close, leaving the user to find the row they had just
  made in order to say anything about it. `addPrescription` returns the new id
  so the caller can open it; the defaults are a starting point, not an answer.
- **Exercises reorder within a day.** Nothing wrote `position` before, so an
  exercise added last was last forever. `unique (planned_workout_id, position)`
  means the swap parks on a free slot first, the same shape `swapWorkoutOrder`
  already used for `day_index`.
- **A day can be renamed**, and `workoutName()` now resolves blank and null the
  same way. `label ?? fallback` does not fire for an empty string, so a
  freshly created day rendered with no heading at all — caught by testing the
  create flow rather than by reading it.

**A user-created program is CONFIRMED on creation**, unlike anything Claude
writes. The confirm step exists so a parsed or prompt-injected program cannot
go live unreviewed; there is nothing to review in a day the user is authoring
by hand, and making them approve their own typing would be theatre. The MCP
path is untouched: `upsert_program` still lands `confirmed_at IS NULL`.

Consecutive prescriptions naming the same exercise remain a ramp, rendered by
Today as one grouped entry ("1x8 @60 · 1x6 @85 · 3x3 @112") and by the editor
as separate editable rows. That is the right behaviour for a warmup ramp, but
it happened silently, so adding an exercise twice looked like the two screens
disagreeing. Ramp rows are now marked in the editor and the toast says what
just happened.

Still not built: no way to reorder DAYS other than the existing earlier/later
swap, and no multi-week program authoring. Claude remains much better at
turning a coach's screenshot into a block than any form would be; this is for
the day you want to change something yourself.

## Error reporting is Sentry, and the tester gets a button

Sentry was wired into `reportError` from the start but never given a DSN, so
production reported nothing: an error surfaced as a toast on the phone and then
did not exist. That is survivable for one person who also owns the repo and
fails the moment a second, non-technical person is the one hitting the bug.

`VITE_SENTRY_DSN` is now set in `deploy.yml` alongside a real build stamp
(`VITE_APP_VERSION` / `VITE_BUILD_SHA` / `VITE_BUILD_TIME`), which the About
row, the CSV export and every bug report already wanted and had been faking
with a hardcoded `0.1.0`. The DSN sits in the workflow rather than in secrets
because it is not one — it is write-only and ships in the client bundle by
design. On a public repo that means anyone can read it and post events, so the
mitigation is on the Sentry side, not hiding the string: the DSN is capped at
1000 events per hour, and an allowed-domains entry (Settings → Security &
Privacy) restricts ingest to the Pages origin. The cap is generous enough that
a real bad day still reports in full and low enough that a stranger cannot bury
the issue stream.

Session replay is on (10% of sessions, 100% of sessions with an error) with the
SDK's `maskAllText` and `blockAllMedia` defaults left alone. Replay is the
whole point of this for a tester who cannot describe what she tapped, and the
masking is the reason it is acceptable to watch: it shows the shape of the
interaction, not a readable training log.

The in-app reporter asks for one sentence and attaches the rest. The single
most useful attached field is outbox depth — a person cannot tell "my sets
vanished" from "my sets are queued", and those are different bugs. When no DSN
is configured the button says so instead of returning a thank-you for a report
it threw away; a silent drop dressed as success is worse than no button.

## The report button is draggable, and that is not a gimmick

A floating action button covers content — that is the deal you make for putting
one on screen. The usual fix is to pick a corner and pad the scroller under it,
which is what the first version did. It still covered the right-hand value of a
row whenever the list ended near the button.

Rather than keep guessing, the button moves: 400ms hold, drag, release. It
snaps to the nearer side edge (a button parked mid-list reads as a bug, not as
chrome) and keeps its vertical position as a FRACTION of the band between the
top bar and the tab bar, so it lands in the same relative place after a
rotation or on a different phone. Position lives in the settings registry as
`bugButtonPos`, device-local like everything else there.

The gesture has one non-obvious requirement: moving more than 8px before the
hold completes must cancel it. Without that, a scroll flick starting on top of
the button is swallowed and the list does not move — the exact bug that makes
draggable buttons feel broken. Pointer capture is likewise taken only after the
hold completes, never on pointerdown, for the same reason.

Discoverability is one line of microcopy inside the report sheet. There is no
tooltip, no coach mark and no settings row: the sheet is the one moment the
person is already looking at the button and wondering about it.

## The login screen stopped promising a link

The email template went code-only (`{{ .Token }}`, no link) when custom SMTP
landed, because a link cannot sign in an installed iOS PWA — Safari opens it
and the installed app cannot see Safari's storage. The screen's copy was never
updated: the button said "Send magic link", the confirmation said "Tap it in
your email", and the microcopy explained how to long-press a link. All three
described an email that had not been sent in months. Someone non-technical
would have hunted a nonexistent link on step one, before seeing anything else
in the app.

Now: "Email me a code" → "We sent a 6-digit code to <email>". The paste-a-link
path stays in the code, undocumented, so a deployment on the stock Supabase
template still works — but it is no longer offered, because two advertised ways
to sign in is what made the screen confusing in the first place.

## Warmups belong in the plan, and adding an exercise became a question

`sets.set_type` has existed since the first migration; `prescriptions` had no
equivalent. A coach's "two light sets, then three working" could only be
written as a ramp of consecutive rows with different loads and no way to say
which of them were warmups — so the lifter re-decided that on the gym floor,
from memory, every session. One additive column with the safe default
('working', which every existing row already was) closes it.

`v_adherence` is deliberately NOT changed. It gates on the ACTUAL set's
set_type, which is the honest gate: what the lifter did is what counts, and a
warmup they chose to treat as a working set still counts as one. Filtering on
the PLAN's set_type would let a mislabelled prescription silently delete real
work from the analysis. The harness pins that.

Adding an exercise used to insert a bare 3x8-by-feel row and leave you to find
the editor. It now opens a sheet that asks how many sets, what each weighs, and
which are warmups. Per-set weight is not a new shape — it is the existing ramp
convention, reached from the front instead of by adding the same exercise three
times and knowing that meant something. Consecutive sets agreeing on load AND
type collapse back into one row on save, so a straight 5x5 stays one
prescription; the sheet says which is about to happen before you commit.

## The MCP surface could write a plan but never read one

Three holes, all of them the same shape: Claude could act but not look.

`get_program` did not exist. upsert_program replaces a program wholesale, so
editing a day meant rewriting it from memory — which is how prescriptions
disappear. There was also no way to answer "what am I doing Thursday" without
asking the user to read it off their phone. The tool returns the current
program with every day, its coach notes and the user's own plan_note, and every
prescription including set_type.

`set_notes` was invisible. It is the only qualitative record in the system —
"left shoulder twinged", "bar speed died" — and an analysis could report a
clean rep scheme on a session the lifter had flagged as painful. Now attached
to sets in get_lift_history, and to sets in get_recent_sessions.

`get_recent_sessions` returned counts, not sets. "How did yesterday go" was
unanswerable without already knowing which exercises were trained.
`include_sets` returns the actual work — exercise, warmup vs working, load,
reps, note — capped at 400 rows with a truncation flag.

## A template is a planned day without a date

The alternative was a parallel table pair — workout_templates plus
template_prescriptions — duplicating the whole prescription shape and cutting
the plan editor and the MCP off from it. A template is the same thing as a
planned day minus the date, so it is one: `planned_workouts.is_template`, and
prescriptions hang off it unchanged.

The cost of that choice is leakage — a template appearing on the calendar — and
two things contain it. A template can never carry a scheduled_date (a check
constraint), so every date-keyed read already excludes them. And
`v_plan_workouts` exists so the dateless reads have something to select from
that cannot include one; the PWA's plan read and the MCP's get_program both go
through it rather than filtering at each call site, because a filter you have
to remember is a filter someone will forget.

Applying a template refreshes loads from the last set actually logged. The
naive version — overwrite every row with the last actual — flattens ramps:
60/85/112.5 becomes 110/110/110, three identical sets where a warmup build-up
used to be. So the unit of refresh is the ramp. A run of consecutive rows
naming one exercise is rescaled proportionally, the top set landing exactly on
the weight that was lifted rather than on a rounded product of it. %TM rows are
skipped entirely: they are already relative to a training max that moves on its
own, and replacing one with an absolute number severs that link silently.

## Claude can file what it could not do

Every tool either read the log or wrote a plan. None of them had anywhere to
put the thing that happens constantly: a coach screenshot describing something
the schema cannot express, a metric the user asked for that no view computes, a
shape the parser had to flatten. That went into a chat message and died there.

`feedback` is the table that outlives the conversation, with submit / list /
resolve tools. Three deliberate constraints. `kind` is a closed set and `title`
is capped at 200 characters, because the value here is being readable at a
glance months later, not being able to hold anything — this is not a general
note store, and the tool description says so. There is no delete policy:
resolving answers a request, and the record of having asked stays. And the tool
tells the assistant to say what it filed, because a request the user never
hears about is the same as no request at all.

## The in-app coach

A chat, in the app, backed by Claude Sonnet 5, which can read the log and
change the plan. The API key is a Supabase secret; the browser authenticates
with its own Supabase session and never holds a credential that reaches the
MCP server directly.

**The tool surface is the existing MCP server**, reached through the Anthropic
MCP connector rather than reimplemented. One authorization boundary instead of
two, no tool loop to get wrong, and the guarantees that already matter come for
free: no tool writes `sets` or `sessions`, so the coach cannot log training,
and a program it writes lands unconfirmed. The connector needs a plaintext
bearer and `mcp_tokens` stores only digests, so the function mints a fresh
token per turn with a ten-minute expiry. Permanent tokens (everything a person
pastes into an MCP client) have `expires_at` NULL and are untouched.

`delete_program` and `delete_exercise` are switched OFF for the coach at the
connector layer. Claude Desktop keeps them. The coach has no use for them, and
disabling them converts "the prompt says ask first" into something an injected
instruction cannot reach at all. `upsert_program` stays, because drafting a
plan is the job; its unconfirmed gate is real but softer, resting on the
model's judgment rather than on structure. Worth knowing rather than trusting
blindly.

**Untrusted input is JSON-encoded, not delimited.** The first version wrapped
uploaded files in `<uploaded_file name="...">` built by concatenation, which a
CSV containing the closing tag can break out of — landing attacker text in the
turn as if the lifter had typed it. JSON escaping cannot be closed from the
inside. Images and PDFs now carry a provenance block too; they previously
arrived with nothing distinguishing them from the lifter's own words except a
blanket rule in the system prompt.

**Four bugs found by researching the design rather than by running it**, all
now fixed and all invisible from the outside:

- Usage was recorded after `finalMessage()`, so an aborted turn — which the UI
  offers as a first-class action — was billed by Anthropic and invisible to the
  quota. Recording moved into a `finally`.
- The daily limit counted refusal rows, so every retry after hitting the cap
  extended the rolling window. A 24-hour limit was a permanent lockout, and the
  message shown to the user ("resets a day after your first message") was false.
- Only output tokens were metered. Input is the side the user controls.
- `max_tokens` was 8000 while Sonnet 5 defaults to HIGH effort with adaptive
  thinking, which counts against the same budget. That truncates mid-sentence.
  Now 16000 at `effort: "low"`, which is the right trade for someone holding a
  phone between sets.

`thinking.display` defaults to `"omitted"` on Sonnet 5, so the stream emitted
empty thinking blocks and the UI sat silent for seconds looking broken. Set to
`"summarized"` and forwarded as its own SSE event.

**Caching** uses a 1-hour TTL rather than the 5-minute default: a lifter
between sets is exactly the gap where the 2x write cost pays for itself, and at
5 minutes every question after a working set was a cold miss on ~17k tokens of
tool definitions. Verified live — a follow-up turn reads 9,656 cached tokens
and writes none.

**The prompt is XML-structured with worked examples**, not markdown with
instructions. Sonnet 5 takes prompt structure as a cue for output structure,
and markdown headers were nudging markdown answers onto a phone screen.
Brevity is shown rather than described, which is what actually moves it.

**Conversation history is device-local.** There is no server table of threads;
localStorage holds the last 24 turns with attachment payloads stripped. A
shared phone shares a thread and a new phone starts empty — the same trade the
settings registry makes, and the right one for the most personal thing here.

**What IS recorded server-side is the prompt and the response**, along with
tokens, latency, tools used and cache counters. That is a product decision and
not a technical detail: whoever runs the deployment can read the conversation.
It is on because the owner asked for it, `COACH_LOG_CONTENT=off` disables it
without touching anything else, and anyone else using the deployment should be
told.

## Context beats a tool call

The coach gets a `<current_context>` block on every turn: today's plan, whether
a session is running, what has been logged in it, coach and plan notes. Built
from the app's own cache — the same state on the lifter's screen.

Without it, "should I drop the last set?" costs a tool round trip before the
model can say anything, and mid-set that round trip is the whole latency
budget. Worse, a model that has to go looking may answer generically instead.

Rebuilt per turn rather than pinned to the top of the thread, because it goes
stale the moment another set is logged — which is exactly when someone asks.
Attached to the newest user turn, which also keeps it after the cache
breakpoint. It covers today only; tools remain the way to reach history.

## Programs are soft-deleted too

`sets` are append-only, `sessions` soft-delete via `discarded_at`, corrections
go through `set_voids` — and then `programs`, the one table an LLM can write,
had a hard DELETE. A mis-parsed instruction or a misread "get rid of that"
destroyed a plan with no undo, in a codebase whose entire stated principle is
that the record survives. The asymmetry was exactly backwards: the least
trustworthy writer had the most destructive verb.

`delete_program` now sets `discarded_at`. So does the path that retires a
superseded unconfirmed draft — a draft is still something the model wrote. The
one delete left hard is the compensating rollback when a write fails partway:
that is cleaning up a fragment nobody ever saw, and soft-deleting it would
leave debris instead of removing it.

The leak this had to close is not the program row, it is the days hanging off
it. A discarded program's `planned_workouts` are untouched rows carrying real
`scheduled_date`s, so without joining through to the program they keep
appearing on the calendar after the plan is gone. `v_plan_workouts` already
existed as the single place every plan read goes (added with templates for the
same reason), so the join lives there rather than in each caller — and the
harness pins both filters, because adding the second one is exactly where the
first gets dropped by accident.

Restoring is a SQL update, not a UI. That is deliberate: undoing a deletion is
a rare, deliberate act, and a restore button is a second way to change the plan
for a case that should be measured in "once".

## A coach turn outlives the app

Someone asks a question mid-set, the phone locks, and the answer was gone. Not
just undelivered — abandoned: `controller.enqueue` throws once the stream is
dead, that threw out of the generation loop, and the turn was billed for
whatever it had produced with nothing to show for it.

Enqueue is now best-effort and a departing client is not an error. Generation
runs to completion and the whole answer is written to `coach_usage` against a
`turn_id` the CLIENT chose before asking — client-generated for the same reason
set and session ids are: it has to know the id before the round trip, or it has
nothing to ask for afterwards. On reopen, an assistant turn still marked
streaming is looked up and filled in.

Verified by hanging up three seconds in: the client received zero bytes, and
the server still finished a 571-token answer, `stop_reason: end_turn`, recorded
in full.

## Declared schemes for unplanned exercises

Adding an exercise mid-session gives it the same sheet the plan editor uses,
and the declaration is synthesised into the bracket shape the session screen
already reads — so "LOG SET 2 OF 4", the load prefill and the warmup handling
all come free from the code that already does it for a planned exercise.

Two things that had to be right, and one of them I got wrong first.

`sets.prescription_id` is a foreign key. A synthesized bracket id in it fails
the insert, and on the offline queue it fails forever, so a locally declared
bracket writes NULL. That part I anticipated.

What I did not: `setsForEntry` attributes sets by bracket id whenever an entry
has brackets. Writing NULL therefore meant a declared entry owned none of its
own sets, and the counter sat at "SET 1 OF 4" however many went in. Caught by
using it, not by reading it. A locally declared entry now claims by exercise,
like an undeclared extra — the brackets are a target, not an attribution key.

## What the coach costs is shown, not just recorded

Tokens were already in `coach_usage`; nobody reads tokens. `v_coach_cost`
prices them (Sonnet 5 list, cache writes 1.25x input, reads 0.1x) and
`v_coach_spend_daily` rolls them up per user per day, so a client never pages
the ledger to add up a number. The sheet shows turns today, spend today, spend
this month.

Pricing lives in the view rather than a stored column: re-pricing is then one
CREATE OR REPLACE and never a backfill that rewrites what history cost.

## Sections are a name, not a table

A third grouping concept with its own table would be a third way to express
"these rows belong together", alongside superset_group and the repeated
exercise_id that makes a ramp. So a section is `prescriptions.section`, and
consecutive rows sharing one render under a heading exactly as the other two
do. Editable on existing rows, so a workout built before sections existed can
be organised afterwards.

`tracking` ('reps' | 'done') is the other half. A tick still writes a real row
in `sets` — reps 0 at load 0, both already legal — rather than inventing a
second kind of completion record that no view, no chart and no MCP tool knows
how to read. And crucially the analytics need no change: a 0-rep set
contributes 0 tonnage and sits outside e1RM's 1-8 rep window already. Adding a
`tracking` filter to those views would couple the analysis to the plan, which
is the same mistake v_adherence exists to avoid.

## The row editor saves itself

Every other field on the plan screen commits on blur — the name, the date, the
note. One section demanding a deliberate Save was the odd one out, and
forgetting it silently discarded the edit. Collapsing a row now saves it, the
button says Done, and Cancel says "Discard changes" so the destructive one is
the one that is labelled. A no-op edit writes nothing and says nothing: opening
a row and closing it should not claim to have updated anything.

## Rendering a model's markdown

Coach answers arrived full of asterisks. The fix is a parser to a STRUCTURE and
a component that emits elements — never `dangerouslySetInnerHTML`. The text
comes from a model that has just read an uploaded screenshot and someone's CSV;
routing that through innerHTML would turn prompt injection into script
injection. Nothing in the path touches HTML, so there is nothing to sanitise.

No dependency: the service worker precaches the whole bundle for offline use,
and a markdown library is larger than the rest of the chat. The parser covers
what actually appears and nothing else, with tests for what must NOT be
formatting — "3*5" is a set scheme, not italics.

## Notes belong to the movement, and travel with it

Every note in the system was scoped to an occasion — a planned day, a logged
set, a session. None of them carried "front foot stays flat", which is true
every time that exercise comes up and had to be retyped onto each day or
forgotten.

`exercise_notes` is keyed (user_id, exercise_id) rather than being a column on
`exercises`, for the reason CLAUDE.md already gives for `exercise_owners`: that
table is a shared library seeded from free-exercise-db, it never grows a
per-user column, and never a column the generated seed cannot populate — 873
rows would sit null forever and every re-seed would write it back.

More useful than the table is that both kinds of note now travel WITH the
exercise. `search_exercises` — the tool the assistant calls while programming —
returns each result carrying the standing note and the last three things the
lifter wrote while actually lifting it. Making it fetch history per exercise to
find that out is a round trip it will usually skip, and "left hip pinches below
parallel" is exactly the sentence that should change what gets written down.

## Search is ranked by what the lifter trains

The seeded library holds a dozen near-identical variants of most movements —
eleven lateral raises, six squats beginning "Barbell" — returned alphabetically.
Handing that back unranked is how a program ends up prescribing three squats
that are the same squat, which is what happened.

Results are now ordered by what the lifter has actually logged, annotated with
`last_trained` and a set count, and carry guidance saying to prefer them. The
coach prompt says the rest: never two variants of one movement in a session,
and vary the movement PATTERN rather than the name of the same exercise. An
untrained variant gives them no history to compare against and no working
weight to start from — the cost is invisible until a chart has a hole in it.

## The coach remembers the person

A conversation remembered itself and nothing else: "New" wiped it, a second
device started empty, and the lifter re-explained their shoulder every time.
None of that is derivable from the log — no view holds "I train at 6am before
work" or "no barbell on Fridays".

`coach_memory` holds standing facts, kinded (injury / constraint / preference /
context) and capped at 300 characters, because the value is being readable in
full at the start of every conversation rather than holding everything.
Deliberately not goals: `goals` and v_goal_progress already measure those
against real sets, which is a better record than a sentence.

**It arrives in the context block, not through a tool.** Memory that has to be
fetched is memory that gets forgotten. Verified: a brand new conversation with
no history opened with "Given your left shoulder impingement (no overhead
pressing) and that Friday you're home with just dumbbells and bands" and
programmed around both.

It is deletable, unlike the training record. A fact that has stopped being true
is not history worth keeping — it is something that would make every future
answer worse. This is the sessions.notes mutability class, not the sets one.

## What the recorded conversations said

The point of logging prompts and responses is to read them. Thirteen turns in:
median latency 10.8s, cache hits 12/13, median answer 280 characters — brevity
is holding, caching is working, and three turns needed no tool at all because
the context block already answered them.

The one clear waste: the model called `get_memory` on a turn where memory was
already in its context. Seconds spent by someone standing at a rack, for
nothing. The prompt now says not to, and says why tool calls cost what they
cost — one well-chosen tool beats three thorough ones.

## The chat broke when the keyboard opened

Two bugs, both structural rather than cosmetic.

`.sheet` is `overflow-y: auto` so a long form can be reached. A chat has its
own scroller inside it, and with both, the keyboard shrinking the sheet
scrolled the COMPOSER out of view instead of pinning it above the keys. The
chat sheet is now `overflow: hidden`: one scroller, the thread.

And raising `.sheet-tall` from 78dvh to 88dvh had done nothing, because
`.sheet` sets a `max-height` and max-height beats height. Both are set now, and
both subtract `--kb`. Measured: keyboard open, the sheet shrinks to 468px and
the composer's bottom edge sits at 472 against a keyboard starting at 492.

The thread also re-pins to the bottom on a visualViewport resize, or the answer
being replied to scrolls away the moment the box is tapped.

## Two bugs from the same misreading of a gesture

`useDragList` read `e.currentTarget` inside its long-press timeout. React sets
that to null once the handler returns, so the drag threw a TypeError after
`setDragging` and before taking pointer capture — leaving the row mid-drag with
no capture, which on a phone reads as the page having locked up. That was the
"can't navigate out of the plan editor" report. The element is held in a
variable now.

Capture was also never RELEASED. `useFabDrag` had a `release()`; the list hook
did not, and a capture that outlives its drag sends every later pointer event
to that row — the same frozen-page symptom by a different route. It is released
first and unconditionally in `finish()`.

Worth noting the pattern: both hooks implement the same gesture, and the bug
existed only in the one written second, in the one place the two implementations
differed.

## Weights drifted off the pound grid

Loads are stored in kg and stepped by the DISPLAY unit's increment, so in lb
mode the step is five pounds expressed as 2.26796 kg. Added to a kg-authored
100 kg that gave 220.5 → 225.5 → 230.5 lb: the value kept the half-pound of its
kilogram origin forever and never reached a number anyone loads on a bar.

`Stepper` now snaps to a multiple of the step rather than adding to it, so the
first press lands on 225 and every one after stays round. Opt-in (`snap`),
because reps and seconds are already integers in the unit they are shown in,
and a no-op in kg mode where the value is already on the grid.

The same bug had a second face, invisible unless you use a screen reader: the
spoken label rendered the raw delta, announcing "increase load by
2.2679618500000003" — internal units and a float, to the one person who cannot
see the screen to work out what was meant. Steps carry an `announce` string in
the user's own unit now.

Typing was always exact and still is: 50 lb round-trips through 22.6796 kg back
to 50 lb. Only the stepper was wrong, which is why it survived the round-trip
test that was written when per-side loads landed.

## A superset is gathered by its letter, not by adjacency

The spec models a planned day as a flat, ordered list, with `superset_group`
as a label on rows that happen to sit next to each other. The plan editor now
treats the letter as authoritative and gathers a superset by GROUP even when
its members have drifted apart, then writes them back together.

The deviation matters because the letter is the coach's declaration that these
exercises alternate. Adjacency is downstream of that: it is how the day
happens to be stored after edits, reorders and section moves, and any of those
could separate two rows that must still be performed as a pair. An editor that
grouped by adjacency would show one superset as two half-supersets and let a
person move a heading between them, which describes a day nobody can perform.

`entries.ts` stays adjacency-only, and that difference is deliberate rather
than an oversight. The session screens cannot reorder anything, so they must
render exactly what is stored; the editor is the one place allowed to have an
opinion about what the stored order SHOULD be.

A ramp stays adjacency-only in both places. Consecutive rows naming the same
exercise are one climb; the same exercise squatted early and again as a
finisher is two exercises in the day, and no letter says otherwise.

## Sections are ranked, and the drag is clamped to the rank

Activations, warm-ups, prep and mobility run before the main body; cooldowns,
stretches and finishers run after it. Everything else ranks WITH the main body
and keeps the place the user put it — a section the coach invented ("Grip",
"Carries") is not banished to one end by a table that has never heard of it.

Two consequences worth writing down. Ranking happens at render AND any
grouping write stores the ranked order, so Today, the session screen and the
editor never read a different day. And the drag is clamped to the rank band
rather than being allowed anywhere: letting someone drag a cooldown to the top
and then silently ranking it back down is a UI that argues with the person
using it.

## An edited library exercise is 'edited', not 'custom'

`exercises.source` was carrying two unrelated facts: which seed may overwrite
the row, and whether the row is shared. Editing a seeded exercise only ever
meant to change the second one — the edit must survive a re-seed — and it was
expressed by re-tagging the row 'custom', which before multi-user meant nothing
more than "no seed owns this".

`20260827180000_multi_user` then gave 'custom' a second meaning: private to one
person, via `exercise_owners`. The two rules silently contradicted each other
from that day. A re-tagged row satisfied neither branch of `exercises_read`
(`source <> 'custom'` was false, and no owner row existed, because the claim
trigger fires on INSERT and the MCP path is the service role with no
auth.uid()), so it became readable by NOBODY. And `v_resolved_prescriptions`
inner-joins `exercises`, so every prescription naming that movement quietly
left the plan.

'edited' gives the first fact its own value. Nothing about the policies had to
change: all six of them, and `assertVisible` in the MCP server, already branch
on `= 'custom'` vs `<> 'custom'`, and 'edited' lands on the correct side of
every one. A CHECK now closes the vocabulary, because RLS branching on a free
text column meant a typo — 'Custom', 'custum' — published a private row.

Rejected: copy-on-write (leave the seeded row alone, insert a private copy).
It reads well until you notice that every prescription, set, training max and
goal still points at the ORIGINAL id, so the edit applies to nothing that
references it. Rejected too: writing the owner row on re-tag, which would make
fixing a typo in the shared library take that movement away from everyone else.

## Main work is a label on a run, not a block of its own

A day whose sections named themselves while its main body did not read as a
nameless stretch, then ABS, then another nameless stretch. The section
interrupted the day instead of dividing it, and nothing said where the main
work began or ended.

The obvious fix — gather the unsectioned entries into a MAIN WORK block — is
wrong, and it is worth writing down why. `moveEntry` relies on an unsectioned
exercise BEING its own block; that is exactly what lets the arrows walk it
through the whole day rather than trapping it between two headings. Gathering
them would confine every main-work exercise and silently change what those
buttons do, which is a much bigger change than the one being asked for.

So the heading is a label drawn above each RUN of unsectioned blocks, and only
once the day has a named part somewhere — a day with one part does not need to
be told what the part is. A run that resumes after a named section gets its own
heading rather than being folded back into the first: two MAIN WORK headings is
the honest picture of a day that really does go main, then abs, then main, and
it shows the person why their day looks odd instead of quietly reordering it.

The plan editor and the session screen apply the same rule. Two screens
describing different days is the bug the whole sections module exists to stop.

## A section renames itself, and can move without a drag

Two smaller corrections in the same flow.

The section panel had a Rename button on a screen whose own `saveRx` comment
says a Save button was "the odd one out" — the day's name, its date and its
note all commit by themselves. It now commits when the panel closes, exactly as
a row commits when it collapses. NOT on blur, which was tried first: tapping
"Add exercise here" blurs that input, so committing there closes the panel out
from under the tap.

And a part could only be reordered by pressing and holding its heading. The
exercise rows already had arrows ALONGSIDE their drag; sections had drag alone,
which is undiscoverable and fails WCAG 2.5.7. `moveBlock` gives them the same
two buttons, clamped to the same rank band as the drag, so a cooldown still
refuses to go above the main body — by disabling the button rather than by
springing back.

Deliberately NOT added: swipe gestures. The list already carries a
press-and-hold drag, and a horizontal swipe on rows that also scroll vertically
is the standard way to make both feel unreliable — with chalky hands, mid
workout, on a list whose destructive action removes part of a plan. Arrows plus
drag gives one visible affordance and one accessible one, which is the whole
job.

## A service worker that waits still has to be noticed

`registerType: "autoUpdate"` with `registerSW({immediate: true})` reloads the
open page the moment a new build is found. Mid-set that discards the staged
reps, the load and any half-typed note — logged sets are safe in the outbox,
the rest of the screen is not. So the worker was changed to "prompt", which
installs and waits.

Deferring every update to the next visibilitychange→hidden, with no periodic
check, was then too far the other way. The browser only looks for a new worker
when the page registers; an installed PWA can go a long time without a clean
background-and-return; and a shipped build sat unnoticed while the person using
it wondered where the feature had gone. That is a worse bug than the one being
fixed.

Split into noticing and applying. It checks on every return to the foreground
and hourly while open, and applies IMMEDIATELY when no session is in progress —
reloading Today or History costs nothing. Only mid-session does it wait, and
only until the app is next hidden. If it cannot tell which, it assumes
mid-session: a late update is a nuisance, an interrupted set is lost work.

## A logged set can be corrected, and the correction keeps its place

Sets are append-only and a wrong number was fixed by voiding the set and
logging it again. That is still the only write path — but "log it again" gave
the replacement the NEXT index, so a mistyped set 2 came back as set 5, the
LOGGED list read in the order the typo was noticed, and `rest_seconds_actual`
on the replacement measured the time spent noticing rather than the rest
before the set. The microcopy that explained "there is no pencil" was
explaining a gap, not a decision.

Tapping a logged set now moves its numbers into the steppers, LOG becomes
SAVE SET N and a Cancel puts the staged values back. Save appends the new row
with the OLD row's `set_index`, `performed_at`, `rest_seconds_actual` and
`prescription_id`, then voids the old one (`pwa/src/lib/corrections.ts`).
Only load, reps and set type change. A no-op edit writes nothing, as in the
plan editor. The set's note follows it to the new id. The rest clock is not
touched — the set still happened when it happened.

Insert BEFORE void in the outbox: if the queue dies between the two, the log
briefly holds a duplicate rather than a hole, and a duplicate is visible.
Nothing about the schema changed: no `set_voids.replaced_by` column, because
the pair is already legible in the data (same index, one voided) and a link
column would be one more thing every view had to know to ignore. History
still voids only; corrections happen while the workout is in progress, where
the steppers are.

## One day changed is one day written

`upsert_program` replaces a program wholesale and refuses to touch a confirmed
one. Those two facts together meant "add the PULL day to my plan" had no
correct call at all: the only thing a model could do was write a SECOND program
with the same name. That is what happened to a real user on 2026-08-31 — two
live plans, and four days on her calendar she never trained, every one of them
reading MISSED — and the eval reproduced it with a different model driving,
which is how we know it was the tool surface rather than the judgment.

The wholesale shape had a second failure with the same root. A day with no
prescriptions could not be restated, because the array required at least one,
so every rewrite silently dropped every empty day. In the eval one subagent
dropped a blank day and another refused a one-exercise swap outright rather
than destroy it: the surface made "change one exercise" and "keep the empty
days" mutually exclusive, so the careful model did nothing and the incautious
one deleted. Editing one day never restates the others, so both go away
together.

`update_planned_workout` takes one planned day and replaces its prescription
list in place. The DAY is the unit and the row is not, deliberately: order,
supersets, sections and ramps are all adjacency between rows, so a per-row
patch API would let a caller tear a superset in half without ever naming it.
The schema lost the `position` field it was drafted with on the way in — array
order is the order, and a caller-supplied position is a second source of truth
that can silently reshape a day.

Two mechanics carry weight. New rows are inserted at parked positions above
anything real and moved down only after the old ones are deleted, because
PostgREST has no transactions and a failure between statements should leave the
day holding two lists — visible, and fixable on the next call — rather than
holding nothing, which is the failure the whole tool exists to stop. And a day
with logged sets against it is refused in the tool, matching the trigger that
already refuses it in Postgres.

Editing a day of a CONFIRMED program takes `confirm_change=true` and the user's
approval in chat, because the change is live on their calendar the moment it
lands. There is no confirm step afterwards; nothing new was written to confirm.
Validation is shared with `upsert_program` (`lib/prescriptions.ts`) so an
exercise id or a %TM that fails one fails the other identically.

The tool description says all of this out loud, because the failure was a model
reaching for the only plan-writing tool it could see. `upsert_program` is now
for a genuinely new program and nothing else.

## An empty day is a draft, not a workout you missed

"Plan a workout" creates the dated day and then opens its editor, so abandoning
it there leaves a real, dated, empty day behind. The moment its date passed,
Today called it MISSED — for ever, for a session that was never programmed. A
real user has one of these on her calendar from 2026-08-30, sitting among three
sessions she actually trained, and it would have gone on accusing her next
year.

Today could not tell the difference on its own. Prescriptions load lazily, for
the selected day and for today's, so for every other cell in the week strip the
screen has no idea whether the day holds anything. So the count goes on the row
that describes it: `v_plan_workouts` gains `exercise_count`, additively, and
the demo mock mirrors the same subquery so the state behaves identically there.
It counts prescription ROWS rather than summing their `sets`, because a ramp is
three rows and one exercise and either number answers "is this day empty".

DRAFT sits ahead of every date check and behind DONE and SKIPPED. What actually
happened outranks emptiness — a session logged against a day nobody programmed
is still a session — but nothing that never existed should read as something
you failed to do. The card says EMPTY and points at Edit. The state computation
came out of the component so the branch ORDER, which is the whole meaning of
the function, could be pinned by tests.

The migration ships before the code that reads the column, per the runbook: the
schema tolerates a column nothing selects, and the app does not tolerate
selecting one that is not there.

## The delete doors soft delete was supposed to have closed

Two migrations gave `programs` and `planned_workouts` a `discarded_at`, both
for the same reason: prescriptions cascade from `planned_workouts`, and
`sets.prescription_id` is ON DELETE SET NULL, so ONE hard delete of a planned
day severs the link from every set ever logged against it. The sets survive.
What the plan ASKED for does not, and `sets` is append-only, so nothing puts it
back — `v_adherence` and the prescription line History renders above each
session are gone for good.

Both migrations changed how the CODE deletes. Neither dropped the POLICY that
lets the database do it. The PWA stopped taking that path, but the PWA was
never the boundary: anyone holding a session token talks to PostgREST directly,
and RLS was the only thing in the way. `programs_delete` is gone outright, and
so is `exercise_owners_delete`, which is the same shape one table over —
deleting your own ownership row does not unshare a custom exercise, it makes it
readable by NOBODY, which is precisely the state 20260901010000 had to write a
repair for, arrived at from the other direction.

`pw_delete` is NARROWED rather than dropped, and that distinction was found by
reading the client rather than the schema. `deleteTemplate` hard-deletes a
template today, and RLS refuses by returning ZERO ROWS rather than an error, so
a bare drop would have made the template delete button silently do nothing at
all. A template is dateless by constraint, never appears on a calendar, and is
APPLIED by copying its prescriptions onto a real day, so nothing can ever have
been logged against its own rows. The danger was never "delete" as a verb; it
was deleting a DATED day.

`rx_delete` stays. Removing one exercise from a day is an ordinary plan edit,
and the case that would sever history is already refused row by row by the
`prescriptions_keep_logged_history` trigger.

## An exercise name is untrusted cross-user input

`exercises.name` was `text` with no constraint. The library is SHARED, and
`update_exercise` can rename a seeded row, so that name travels: it comes back
from `search_exercises`, from `get_program` through
`v_resolved_prescriptions.exercise_name`, and from the coach's per-turn context
block, unquoted, in front of the model, for EVERY account on the deployment
rather than only the one that typed it.

The dangerous part is structural rather than semantic. A name carrying newlines
can close whatever framing it was rendered inside and open another one, and a
name carrying zero-width or bidi formatting characters can do it invisibly, so
the person reading "Barbell Squat" in the picker and the model reading the row
disagree about what the row says. One line of bounded plain text can still say
something rude; it cannot forge a turn.

So the constraint bounds the length and requires a single line of printable
text. 80 characters, calibrated against all 979 seeded rows (longest 58) and
against the punctuation they actually use — apostrophes, parens, commas,
hyphens and slashes. Deliberately NOT an allow-list of characters: whitelisting
ASCII letters would refuse a name written in a script this repo's author does
not read, and the POSIX classes that would not are collation-dependent, which
means a constraint accepting different text in PGlite than in Postgres than in
production. Naming what is dangerous — the C0/C1 controls, U+2028 and U+2029,
and the invisible formatting characters — is both narrower and portable.

## An audit stamp on the one table that may not have per-user columns

CLAUDE.md forbids `exercises` growing a per-user column, and this is an
explicit exception to it, which is why it is written down here rather than only
in the migration.

The name is bounded now but still mutable, and the question that was impossible
to answer after the fact was "this library row no longer says what the seed
says — who did that?". `source = 'edited'` records THAT a human changed a
seeded row; it cannot say which human, or when. A rename that landed in
everyone's model context had no trail back to an account at all. So `exercises`
gains `updated_at` and `updated_by`.

The rule it deviates from has two stated reasons, and neither one applies. 873
generated rows would carry a null forever: true, but null here is not a
placeholder standing in for a value that belongs in the row, it IS the answer —
"not modified since it was seeded" — true of the whole library the day this
lands and true of most of it for ever. And every re-seed would write it back:
both ON CONFLICT DO UPDATE clauses name eight columns and neither of these is
one, so no seed touches them. The rule is really about data that differs per
VIEWER; this is a single global fact about the row.

The third condition is the load-bearing one. This is an audit trail and must
never be read as ownership. Ownership lives in `exercise_owners` and nowhere
else, and no policy, view or MCP guard may branch on `updated_by`. It answers
"who touched this", not "whose is this" — which is exactly the distinction the
`source` column failed to make, and that failure is the bug 20260901010000
exists to repair.

Stamped by a trigger rather than by each writer, for the reason
`claim_custom_exercise` is a trigger: there are two write paths, and a stamp
every future call site has to remember is one a future call site will forget.
A no-op update stamps nothing, because the seeds upsert every row on every run
and a re-seed rewriting a row with the values it already holds has not edited
it. An explicitly supplied `updated_by` beats `auth.uid()`, so the MCP server
can name the token's user on a path where `auth.uid()` is null; left alone
there it stays null, which is honest rather than wrong.

## `update_exercise` joins the tools the coach cannot reach

`delete_program` and `delete_exercise` were already disabled for the in-app
coach at the connector layer. `update_exercise` now joins them, and it is a
different argument: it is not destructive, it writes OTHER PEOPLE's data.

The library is shared — everything not sourced 'custom' is one library that
every account reads — so renaming a seeded row is a write nobody can see
happening, and the new name flows into every other user's model context through
`search_exercises`, `get_program` and the context block. There is no coaching
reason to rename a shared movement, and a screenshot the coach is asked to
parse is exactly the untrusted input that would ask for it.

Turning a tool off converts "the prompt says ask first" into something an
injected instruction cannot reach. `upsert_program` deliberately stays:
drafting a plan is the job, and it lands unconfirmed, which is a real gate but
a softer one — it rests on the model's judgment rather than on structure.
Claude Desktop keeps all three, because a person typing into a desktop client
is not an untrusted screenshot.

## A basement gym is not a sign-out

Opening the app with no signal and a token that expired overnight showed the
Login screen — to someone who signed in perfectly well yesterday, whose refresh
token was sitting valid in localStorage.

`getSession()` tries to refresh an expired token and, when it cannot reach the
server, returns `session: null` with a RETRYABLE error: the same shape as a
real sign-out. Verified against the installed auth-js, which only preserves the
session while the access token is still inside its own expiry window, so past
that point a dead network and a revoked token are indistinguishable to every
caller that reads the null and stops there. Three callers did. `useAuth` showed
Login. `currentUser` reported "nobody", which HOLDS every queued write —
correct when identity is genuinely unknown, wrong when the device knows
perfectly well whose it is. And the outbox transport returned false, which
means "the server answered and there is no session, this item is dead", so the
"unreachable, keep it pending" branch it already had, with a comment explaining
exactly this failure, could never once have fired against the real transport. A
timeout on gym wifi dead-lettered a whole session's worth of sets.

All three separate "no" from "we could not ask". The transport throws on a
retryable error so the outbox's existing branch works as written, and the other
two fall back to the session auth-js has on disk.

That fallback is IDENTITY, NEVER AUTHORIZATION, and `persistedSession.ts` says
so at length. It answers "whose data is this device holding" so the shell can
render and the outbox can stamp an owner; every request still carries the real
token and is still refused by the server if that token is no good. It reads the
auth library's private storage key, which is a coupling, so it is deliberately
loose about it: any unexpected shape, any unreadable store, any missing refresh
token returns null and puts the app back on the previous behaviour.

## Only the device that started a session may discard it

The overnight sweep discarded yesterday's open sessions when they looked empty.
Both of its "empty" signals are local truths dressed as global ones:
`queuedSetCount` reads THIS device's outbox, and `lastSetAt` reads a server the
other phone has not reached yet.

So: phone A starts a session at the gym on Monday and logs 25 sets offline.
Tuesday morning the lifter opens the iPad. Both signals say zero, the sweep
discards, and phone A's sets flush into a session `v_live_sets` excludes and
the PWA has no way to un-discard. The training survives in Postgres and
vanishes from the app.

Completing stays cross-device, because it is safe from anywhere: sets that
arrive later still belong to the session, and `ended_at` only says the day is
over. Discarding now requires owning the active pointer, which is the one piece
of evidence that the absent outbox is OUR absent outbox. A foreign session that
looks empty is left OPEN, where Today's orphan card can offer it back — an open
session is a card someone dismisses, and a wrongly discarded one is training
only SQL can find.

## Today has to notice that it is tomorrow

An installed PWA is not a page load. iOS suspends it and resumes it with the
same heap and the same rendered output, so a calendar day read during render is
a fact about whenever this screen last rendered. Left open on Monday evening
and picked up on Tuesday morning, Today still said Monday and still offered
MONDAY's Start button. The first tap filed the whole workout against Monday:
its planned day, its brackets, every set. `sets` is append-only, so Monday read
DONE for ever and Tuesday stayed open for ever.

`useLocalToday` watches three signals, none of which is sufficient alone. A
timer armed for the next local midnight is the only one that fires while
someone is looking at the screen. `visibilitychange` covers the suspended app
whose timers never ran. `online` covers the phone that spent the night in a
basement. The boundary is computed from the calendar date rather than by adding
24 hours, so DST lands on the real one.

`selectedDate` follows the clock only when it was still tracking it. That state
carries two meanings which look identical — "today, because that is where this
screen opens" and "this day, because I tapped it" — and what tells them apart
is what the day used to be. Someone reading next Thursday's plan at midnight
keeps their place.

The day-change re-run opened two hazards, both closed here. Reconciliation
re-runs at midnight, which is right for a session abandoned overnight and very
wrong for one in progress: a 23:50 start would have been auto-completed at its
last logged set and the active pointer cleared out from under someone still
lifting, so the re-run stands down while this device holds a live session. The
mount run never stands down, because clearing yesterday's pointer is exactly
what a fresh launch is for. And the re-run does not re-close the start gate,
which would disable every Start button for a couple of seconds at midnight.

## The plan editor learns what a pair of dumbbells is

`load_kg` is always the TOTAL system load, and the plan editor had no per-hand
concept at all. Whatever number was typed went straight into `load_kg`, so "20"
meaning a pair of 20s was stored as a 20 kg total, and the session screen —
which DOES resolve dumbbells as per-side — prefilled 10 a hand. Half the
weight, on every dumbbell exercise, on the first set of every session. A real
user's whole plan is stored that way, and her logged sets show her retyping the
real number every time.

Both write paths now resolve the convention identically, from the exercise's
`equipment` and name, and show the same control with the same words. The scheme
sheet gains it on the way in; the row editor gains it for rows that already
exist, which is what makes an existing plan correctable in the app rather than
only in SQL. What gets stored is the total, with `load_entry` saying how it was
typed, so the number comes back the way it was written — including in the
collapsed row summary, because a summary reading 40 above an editor reading 20
is the same confusion in a smaller font.

Consequence worth recording: the plan editor now loads the exercise library on
mount rather than when the picker opens. The row editor needs each exercise's
equipment to know what its weight MEANS, and a row editor that cannot tell
dumbbells from a barbell is how this happened. The read is cached, so the
picker still opens instantly.

## A coach eval a Claude Code subagent can drive

`scripts/coach-eval/` replays turns against the REAL MCP server on a
PGlite-backed PostgREST and grades what the model DID — the rows it wrote,
whether it edited or cloned, whether a load landed doubled with `load_entry`
set. It could only be driven by the Anthropic API, and there is no key on this
machine, so it had never been run.

`serve.mjs` holds the stack up and exposes a small control API, which lets a
Claude Code subagent play the coach instead: it reads a generated prompt pack
(the real system prompt, the real tool schemas, the context block, the
conversation) and drives the tools over `tool.mjs`. Tool calls are read from
the MCP server's own log rather than self-reported, because an agent that says
it called `remember` and did not is exactly the failure being measured.

That driver cannot answer the model question — a subagent runs under a
different harness with no effort control — but it answers a question that
matters more and answers it for free: which failures are STRUCTURAL. Run 1 said
the program clone reproduces no matter who is driving, and found a second gap
the audit had missed in the empty-day rewrite. Both point at
`update_planned_workout`, which is why that tool came before any model change.
The API-driven run stays as the verification of the model question itself.

## Per-set RPE goes in, reversing a non-goal

`docs/spec.md` listed "RIR or per-set subjective ratings" among the non-goals.
That was written before the app had a coach reading the log, and it is now the
wrong call: RPE is the number autoregulation runs on, and without it "8 reps at
RPE 9" and "8 reps at RPE 6" are the same row and opposite instructions. It is
also the third most-wanted feature among coached lifters in the research.

`sets.rpe` is numeric, 5 to 10, half points only. Below 5 is noise — nobody
usefully distinguishes a 3 from a 4 after the fact — and the chip row starts
higher still, at 6.5, because the values a lifter actually reaches for are the
top of the scale. The half-point check exists because numeric(3,1) would
otherwise accept 7.3, a precision nobody means and no view could interpret.

Nullable forever, and that is load-bearing rather than lenient. `sets` is
append-only, so an unrated set can only be rated by voiding it and relogging;
if anything downstream ever required an RPE, every set logged before this
migration would be permanently invalid. Null means unrated, never incomplete,
and no empty state may imply the lifter forgot something.

## Time-tracked work gets its own column, not `reps` reinterpreted

The plan said a `time` row would store its seconds in `reps`, on the reasoning
that a second numeric column would make every view branch. Both halves turned
out to be wrong.

It does not fit. `reps` is checked `between 0 and 100`, so a three minute carry
is not representable at all, and widening that check to make room would weaken
a real guard on ordinary sets for the sake of a value that is not reps.

It is also not free. A 45 second farmer's carry at 64 kg would fall inside
`v_e1rm`'s `reps between 1 and 8` window the moment it was short enough, and
inside `v_weekly_volume`'s tonnage as 64 x 45. Seconds would be silently priced
as repetitions, in exactly the two views the whole analysis rests on.

`sets.duration_seconds` makes nothing branch instead. A time set writes reps 0,
which is what a completion tick already does, so every existing filter excludes
it through a predicate it already has, and `load_kg` keeps meaning the total
system load, so a weighted carry records both what was carried and for how
long. No view mentions `tracking`, and none should: the analysis must not
depend on what the plan asked for.

## Bodyweight is editable, and a set is not

`bodyweight_log` carries select, insert, update AND delete policies, which no
other table in this repo does. That is not a softening of the append-only rule,
it is the rule applied to a different kind of row.

A set is a training record. Other rows point at it, views derive from it, and a
correction has to stay visible, which is why `set_voids` exists rather than an
UPDATE. A weigh-in has no dependents, no void mechanism and no historical value
once it is known to be wrong: a mistyped 700 would otherwise sit in the trend
forever with no way to say so.

`sessions.bodyweight_kg` stays exactly as it is. The two sources are reconciled
in `v_bodyweight` rather than by migrating the old column away, because a month
of real use wrote it zero times but that is a discoverability failure on the End
screen, not evidence the column was wrong.

## A week reports two counts, never an adherence percentage

`v_weekly_summary` exposes `planned_days` and `planned_days_done` separately and
deliberately does not divide them. A week nobody planned has no adherence at
all, and a ratio renders that as zero, which reads as total failure rather than
as nothing having been asked. Draft days are not counted as owed either: a day
with no prescriptions is one someone abandoned in the plan editor, and the week
strip already refuses to call that a missed workout.

## Memory is extracted after the turn, not remembered during it

`remember` exists, the prompt tells the coach to use it, and in a real 13-turn
conversation the lifter said "my left shoulder clicks on overhead press" and "I
only have dumbbells at home" and it was never called once. The eval reproduced
the miss on both triggers with two different models, which rules out model
strength as the explanation. Saving a fact is something the model has to do
BESIDES answering someone standing at a rack, and an in-band tool call
competing with the answer loses that race every time. A prompt cannot fix a
race it is one side of.

So the judgment leaves the response path. A second pass on
`claude-haiku-4-5-20251001` runs in the turn's `finally`, after the answer is
streamed and after `coach_usage` has the turn's row, reads the LIFTER's message
only, and writes what it finds. It is bounded extraction rather than judgment,
which is the kind of job a small model does reliably and cheaply, and its cost
is noise against the Opus turn it follows.

Three things it deliberately does not do. It never reads the assistant's words:
the coach's prose is full of plausible sentences about the lifter, and a model
inferring a standing fact from its own output is how memory fills with things
nobody said. It never reads attachments: a coach's screenshot is a picture of
the COACH's words. And it strips the app's `<current_context>` block, which
opens with the memory this pass writes, or every existing fact would look
freshly stated on every turn.

Duplicates are decided twice over. The model is shown everything already in
memory and told not to restate it, which catches the genuine paraphrase; under
that, `isSameFact` compares stopword-stripped word sets by Jaccard at 0.6, with
two overrides — a left/right mismatch and a polarity mismatch are never the
same fact, because "no longer clicks" is the lifter correcting the earlier one
and must be allowed to land beside it.

Cost lands on its own `coach_usage` row, tagged `kind = 'extraction'`. Folding
it into the turn's row would misprice both and describe two calls as one, and
the turn's row is already written by then. A separate row makes the extraction
count against the monthly TOKEN cap automatically, which is right; the daily cap
counts MESSAGES, so it now filters on `kind = 'turn'` — without that, shipping
this pass would silently have halved everyone's daily allowance.

`coach_memory.source` and `source_turn_id` exist so the app can show a fact
nobody mentioned in the chat and offer to delete it. `source` carries exactly
one fact, how the row got here, and nothing may branch on it for ownership:
that is the mistake `exercises.source` made.

## A schema error is not a bad day for wifi

`fetchWithCache` is the read layer's whole offline story: try the server, and
on any failure serve what IndexedDB has. It caught `unknown`, and `throwIf` had
already flattened every PostgREST error to `new Error(message)`, so the catch
could not tell a phone with no signal from a server that had just answered
"column does not exist". Both got the cache, both got the banner that says
"offline", and neither went through `reportError`. That last part is what made
it a bug rather than a design: the Report-a-problem sheet exists so a person can
send what actually blew up, and it read RECENT ERRORS: none through the entire
class of failure that most needs reporting. A deploy that ships a select ahead
of its migration, the snag deploy.md already records, would have been invisible
on every device that had ever loaded the plan.

postgrest-js draws the line for us. A fetch that never got a response (offline,
DNS, a timeout, an abort) comes back with an EMPTY `code` and `status: 0`;
anything Postgres or PostgREST said carries a SQLSTATE or a PGRSTxxx code.
`throwIf` now throws a `QueryError` that keeps the code, and `staleReason` reads
it: no code is "offline", everything else — including a throw from our own
code, which is a bug and not weather — is "error".

The fallback itself did not change shape. The cache is still served whenever it
exists, because the alternative is a blank screen mid-session over a transient 500. What changed is that hiding a real error behind cached data is no longer
silent: it is reported once per message per thirty seconds (History fires seven
reads at once, and seven toasts for one broken view is noise, not information),
and the banner says "couldn’t refresh" in the warning colour rather than
"offline" in the info colour. When there is NO cache the error propagates
exactly as before and the caller reports it, as every caller already did, so
nothing is reported twice.

Rejected: rethrowing server errors instead of serving the cache. Correct in the
abstract and wrong in a gym, where the plan on screen is the thing being
trained from and the failure is usually not the lifter's to fix. Rejected: a
per-family dedupe key. A view that breaks breaks for every family that reads
it; the message is what is the same, so the message is the key. Rejected:
reporting from inside `fetchWithCache` even when it rethrows. Every caller
already reports what it catches, and two toasts for one failure teaches people
to dismiss toasts.

The factory `makeFetchWithCache` exists so the rule is tested without IndexedDB
or a network: `data.test.ts` pins offline-serves-quietly, error-serves-and-
reports, once-per-window, and propagate-when-empty.

## Migrations apply from CI, in front of the client

The deploy workflow published the PWA on every push and nothing else. A
migration needed `supabase db push` by hand, an edge function needed its own
`functions deploy` by hand, and the runbook said so — but a runbook is advice,
and the ordering it asks for (schema first, then the code that reads it) was
enforced by nobody. `prescriptions.set_type` shipped as a select before its
column existed and every write failed until someone ran the push. The
`exercise_count` question on 2026-09-05 was the same shape; it turned out to
be already applied, but establishing that took a database connection, and the
app itself would have said "offline" (the entry above).

`deploy.yml` now has a `supabase` job that pushes migrations and deploys both
functions when anything under `supabase/` changed, and the Pages job `needs` it.
A skipped Supabase job (nothing under `supabase/` changed) lets Pages run; a
failed one blocks it. The order is a property of the workflow rather than of
someone's memory.

It is gated on three repository settings and does nothing without them, so
merging the workflow changed nothing on its own. That gate is deliberate: the
settings are a credential and a database password, and adding them is a
decision the deployment owner makes in the dashboard, not something a commit
should be able to do.

The tradeoff is real and worth stating plainly: a migration reaches production
with no human between merge and database. Three facts about THIS repo make
that acceptable. CI already runs the entire chain in PGlite before a merge;
migrations are append-only by rule, so there is no destructive statement to
fire; and `db push` applies only what the remote has not seen, so a rerun is a
no-op. Remove any one of those and this decision should be reopened.

Rejected: deploying the seeds from CI too. A seed rewrites hundreds of rows in
a shared table, and "the seed file changed" should mean "someone decided to
re-seed", not "someone merged". Rejected: letting a `supabase/`-only push
republish the client. The Pages build stamps the sha into the bundle, so a
republish of identical code still shows every phone an "update available" for
nothing. Rejected: `cancel-in-progress: true`, which the old workflow had. It
is fine to abandon a Pages publish; it is not fine to abandon a `db push`.

## The seed's photos and steps, one tap from the exercise name

The spec never asked for exercise demos, and the plan's non-goals leaned
against media. The second user changed the calculus: she trains movements the
coach invented for her, and a name with nothing behind it is a movement she
does wrong or skips. TrainingPeaks answers this with licensed video. We have no
budget for a filmed library and there is no free one at 873-exercise scale.

What there is: free-exercise-db, the library this app seeded from, ships two
photos per exercise (start and end position) and numbered instructions, under
the same Unlicense, and `build-exercise-seed.mjs` had thrown both away since the
first seed. So the smallest version is two columns and one sheet, not a content
project.

Two columns on `exercises`, and they pass that table's rule: neither varies per
viewer, the generated seed populates all 873, and '{}' is "none" for a custom
or curated row. `images` stores PATHS, never URLs, and a CHECK pins the shape.
This is the security decision in the feature: the library is SHARED, an
'edited' row is read by every account, and an image URL a person could type
into a shared row is a tracking pixel in every other account's session screen.
Seed-only by construction. The one host is a constant in
`lib/exerciseMedia.ts`, which also refuses any non-path client-side, so a
mirror or a move is one edit and no row can ever choose the origin.

Read lazily per exercise and cached per exercise. The steps for 873 movements
have no business riding along in the exercise list every plan-editor mount
loads, and a person opens this for one or two movements they do not know. The
steps therefore survive a basement once opened. The photos are cross-origin,
deliberately uncached by the service worker (the same rule that self-hosts
the fonts), and vanish quietly when they cannot load rather than leaving a
broken-image glyph over the text.

Rejected: video. No free source; a per-user link can live in `exercise_notes`,
which is already the standing cue per movement, if a coach wants to paste one.
Rejected: a targeted runtime cache for this week's photos. It would break the
cross-origin rule for a nicety, and whether anyone misses the photos offline is
a question to answer with the online-only version first. Rejected: user-set
image URLs on custom rows. Custom rows are private, so the tracking-pixel
argument does not apply to them, but a second write path for a column whose
whole safety rests on being seed-only is not worth a feature nobody asked for.

Not done: the plan editor. Its exercise row is itself a button, so HOW TO needs
a home in the row editor, which is a separate change.

## The rest timer survives the app closing; the alert does not, yet

Reported as "make the rest timer persistent when the app is closed". The timer
already is: `startedAt` is a wall-clock instant mirrored to IndexedDB per
session, and the strip is rehydrated on mount, so an app iOS killed mid-rest
comes back showing the right number. What does not survive is the ALERT. The
tone needs a running JavaScript context and an unlocked AudioContext, and a
suspended or killed app has neither.

The sequenced plan said background rest notifications "are not possible from a
web app" on iOS. That is out of date. Since iOS 16.4 an installed Home Screen
web app can receive Web Push through its service worker, with permission. What
remains true is that nothing can schedule a LOCAL notification from a closed
page (Notification Triggers never shipped on iOS), so an alert while closed
needs a SERVER to send a push at the deadline.

That is a real feature, not a fix, and it has parts this session could not
build honestly: a `push_subscriptions` table and RLS; a service worker `push`
handler, which means moving vite-plugin-pwa from generateSW to injectManifest
(the riskiest file in the repo to touch, per the update-mechanics rules); a
subscribe flow in Settings; an edge function that receives {deadline, label} on
LOG and sends a VAPID-signed push AT the deadline; and a cancel path, because a
set logged before the deadline must stop the buzz. The "at the deadline" half
is the hard one: pg_cron is minute-granular, and holding a function open until
the deadline runs into the platform's wall-clock limit. It also needs a VAPID
private key set as a secret and an iPhone to test on, and the session had
neither. Built blind, it ships broken. Designed here, it ships when someone can
test it.

Until then: the wake lock keeps the screen on while the app is open, the tone
fires while it is open, and a reopened app shows the right time.

## The loop: a percentage with no training max is written, a day is recognised and repeated, and the session gets a review

Built from the first real coach-parsed session
(`docs/superpowers/archive/plans/2026-09-05-plan-and-review-loop.md`). Parse, train,
review and repeat each existed; nothing connected them, and the evidence was in
the edges of one 52-minute session.

**A `load_pct_tm` with no current TM is reported, not refused.** This reverses a
rule that had been in CLAUDE.md since the first tools: "%TM programs must be
resolvable". The strictness was right for a program someone trains tomorrow and
wrong for a FIRST session, which is the calibration the TM would come from. A
coach wrote "60-75% of 1 rep max" for a lifter with no TMs, `upsert_program`
said no, and the model did the only thing left: the percentage went into
`prescriptions.notes` as prose and the load stayed empty. The session then
produced exactly the number a TM needs (130 lb x 5) and nothing could turn it
into one. Now `resolveTrainingMaxes` returns what it could resolve plus an
`unresolved_pct` list, every plan-writing tool carries that list in its result
with one shared sentence ("no training max yet; the first session sets it —
propose one with set_training_max afterwards"), and the future-dated-TM
explanation survives. Nothing changes in the database: `v_resolved_prescriptions`
already yielded a null load for these rows, and Today and the session screen
already rendered "70% TM" with a "no TM set" badge, so the honest display
existed before the tool allowed the row to exist. Rejected: allowing it only on
unconfirmed writes, as the design doc first suggested. `update_planned_workout`
on a confirmed program is the normal way a coach adds a day, and refusing there
would have recreated the prose escape hatch on the path people actually use.
Rejected: inventing a TM from history to make the row resolve. A number nobody
set is a number nobody can correct.

**Prescription notes are the coach's cue, and the rule is now written down.**
The day-level rule (coach's own words, parse caveats in chat) existed for
`planned_workouts.notes` and never for `prescriptions.notes`, so "Coach's app
left the reps column blank; 10/side set by Colt 2026-09-05" rendered next to an
exercise mid-set. The schema description and the prompt now say the same thing
for both: a cue, brief, never commentary, never a name, a date, or a percentage
that belongs in `load_pct_tm`.

**`find_similar_days` before `upsert_program`.** One program per screenshot was
the trajectory: sixteen one-day programs by November and a `list_programs`
nobody can read. The tool scores this user's planned days by Jaccard over
exercise ids (threshold 0.6: a nine-exercise day still matches with two swapped
out; a day that merely shares squats and rows does not), newest first, and
returns what was LOGGED against each the last time it was trained — every live
set with its note and, where the set had a prescription, `v_adherence`'s
prescribed load and rep outcome — plus the order the exercises were actually
performed in (by first `performed_at`). Similarity is over exercise IDENTITY
only, on purpose: sets, loads, sections and order are exactly what the repeat
will change, so they must not count against recognising the day.

**`repeat_planned_workout` clones a day forward with three adjustments, each one
made and named in the result.** Same program, `day_index` max+1 (counting
templates and discarded days, because the unique constraint does), new date.
Loads logged last time replace the planned loads by the SAME rule the app's
saved-workout apply uses (`pwa/src/lib/templateLoads.ts`): the unit is the
ramp, the top set lands exactly on what was lifted and the rest keep their
shape; %TM rows, no-load rows and exercises never logged are left alone. The
rule is ported into `lib/loop.ts` rather than imported: Deno cannot bundle a
file from `pwa/` into an edge function, and the Deno test uses the PWA test's
own fixture (60/85/112.5 against 110 gives 58.5/83/110) so the two cannot
drift silently. Entries follow the order actually performed, with structure
kept whole: a ramp moves as one entry, a named section moves as one block and
is reordered inside itself, an unsectioned entry moves freely (CLAUDE.md: each
one IS its own block), and anything not performed keeps the slot it had. Set
notes that read as instructions come back as `notes_to_consider` and are not
copied — a note to next time belongs to the person writing next time, not on
the phone mid-set. "Reads as instruction" is a loose heuristic
(`readsAsInstruction`: forward-looking words, load or band direction words, a
trailing question mark); the remaining notes are returned too under
`other_set_notes_last_time`, so a miss costs nothing but a glance. `plan_note`
is deliberately not copied: it is the user's own note about THAT day. A
template is refused (no last time; applied from the app), an empty day is
refused (a draft has nothing to repeat), and a confirmed program takes
`confirm_change` exactly as `update_planned_workout` does. Rejected: taking
"last time's loads" from the most recent set of each exercise anywhere in
history rather than from the last session against this day. It is what the app
does for templates, but a repeat is a statement about THIS day, and "what you
did last time you did this" is the sentence the coach will say.

**The review turn.** Today's DONE card offers "Review with the coach" for 24
hours after the session ended (`lib/review.ts`; server-filtered on `ended_at`,
re-filtered in a pure function so clock skew cannot offer a three-day-old
session). It opens the ONE coach sheet — FabDock's, through a window event in
`lib/coachOpen.ts` — with a first turn already sent: "Review my session from
FRI 5 SEP with me. Session id: …". The turn names the session; the system
prompt says what a review IS (compare logged to prescribed, propose the TM a
percentage prescription implies, turn set notes into `exercise_notes` cues or
next-time loads, note what the plan's phase would say) and that nothing is
written without a yes. The turn is appended to the existing thread rather than
starting a new one: the coach's earlier answers are context a review benefits
from, and the thread cap bounds the bill either way. Rejected: a second sheet
mounted by Today. Two sheets is two threads and two places to fix one bug.
Rejected: gating the review button on `canStart`. Reviewing is not starting,
and an open session on another device is no reason to hide yesterday's review.

Not done here: `phase` in the `find_similar_days` result, which needs the plan
layer's `programs.phase_id`; one select once that migration lands.

## A plan above the program

The hierarchy stopped at `programs`, so every strategic fact — where this
person is going over months, in what phases, with what emphasis and what
progression rule — lived in a chat that is gone, or in `coach_memory`, which is
for standing facts about the PERSON and is capped at 300 characters for a
reason. The visible symptom was one program per coach screenshot: two months of
parsing would have been sixteen one-day programs and a `list_programs` result
nobody could read. Designed in
[2026-09-05-plan-and-review-loop.md](superpowers/archive/plans/2026-09-05-plan-and-review-loop.md);
this entry records what was built and where it departs from that design.

Two tables (`20260905060000`). `training_plans` is the strategy: an objective,
dates, `confirmed_at` like programs, and `superseded_at` as its soft-delete. One
live plan per user is a partial unique index, so a revision is a NEW row and the
old one is superseded, never deleted — the history of the strategy is
append-only like everything else here, and neither table has a delete policy.
`plan_phases` are ordered, dated, and may not share a day. `programs.phase_id`
files a program under a phase; that join is what stops one-program-per-parse.
`upsert_program` takes a `phase_id`, and when a live program is already filed
under that phase the write ADDS days to it (day_index continuing past the last)
instead of creating another. `get_program` and `list_programs` show the phase.

The authority split is the decision that matters. The plan is written from
Claude Desktop (`set_training_plan`, `confirm_training_plan`), at a desk, with
time to think. The in-app coach READS it on every turn — the context block
carries one paragraph naming the objective, the current phase's focus,
progression and id, and the next phase — and cannot write it: both write tools
are disabled at the connector layer, exactly as `delete_program` is, so an
injected instruction cannot reach them either. Strategy is set at a desk;
tactics are set between sets. A coach that can rewrite the strategy mid-workout
because the lifter is tired is the wrong coach. The prompt rule follows from the
paragraph: a day written or edited must fit the current phase, and a request
that contradicts it is questioned, not silently obeyed and not silently refused.

Rejected: a markdown document per user. Cheaper, and it would work for one
person, but nothing could then know WHICH phase today is in, which is the one
fact the context block needs, and the coach would parse dates out of prose on
every turn. Rejected: phases in `coach_memory` — wrong table, wrong size, wrong
lifetime. Rejected: letting the in-app coach write the plan; see above.

Departures from the design, and decisions it left open:

- **Non-overlap is a trigger, not an exclusion constraint.** The design said
  `exclude using gist (plan_id with =, daterange(...) with &&)`, which needs
  `btree_gist`. PGlite, this repository's validation path for the whole
  migration chain, does not ship it as a loadable extension: `create extension
btree_gist` fails in a bare `new PGlite()`, and works only when the harness
  is constructed with the contrib module — a change to `validate-db.mjs`,
  `check-selects.mjs` and CI, not to a migration. An AFTER ROW trigger states
  the same rule (after-row, so two overlapping phases in ONE bulk insert are
  caught, which is how the tool writes them) and raises the same SQLSTATE
  (23P01). What it gives up is the lock an exclusion constraint takes against
  a concurrent writer of the same plan; phases are written in one statement by
  the tool that creates their plan, and the plan is unique per user, so there
  is no second writer. If that changes, a migration adds the constraint and
  drops the trigger. `validate-db.mjs` pins the overlap in one statement, the
  overlap across statements, an update that creates one, and the shared-day
  case (bounds are inclusive).
- **Adding days to a CONFIRMED program needs `confirm_change=true`.** The
  design described the append and said nothing about a gate. But days added to
  a confirmed program are live on the calendar the moment they land, and the
  rule that what Claude writes lands unconfirmed exists so the person approves
  before anything reaches their phone. `update_planned_workout` already
  answers this for one day with `confirm_change`; the same flag on
  `upsert_program`, consulted only on that path, keeps the two doors behaving
  the same. Adding to an UNCONFIRMED program needs nothing: `confirm_program`
  confirms the whole program, new days included.
- **`set_training_plan` supersedes the old plan immediately, and says so.**
  The one-live-plan index means the new row cannot exist until the old one is
  superseded, so between `set_` and `confirm_` the app shows no plan. The
  alternative — indexing on confirmed AND live so a draft coexists with the
  confirmed plan, with `confirm_` doing the swap — is the program model and
  is arguably nicer, but it is a second state machine for a write that happens
  a few times a year and is confirmed in the same conversation. The tool
  result names the window and asks for the confirm in the same conversation;
  the compensating path on a failed write puts the old plan back, and both
  halves of that are logged, never swallowed. This is the second hard delete
  an LLM-reachable path performs, after `upsert_program`'s rollback, and for
  the same reason: a fragment nobody ever saw.
- **Plan dates are optional and derived.** `starts_on`/`ends_on` on the plan
  default to the first phase's start and the last phase's end, and when given
  must contain every phase; a plan may run past its last phase when later
  phases are not decided yet. A gap between phases is allowed — a rest week is
  a legitimate thing to plan. Phases must be listed in chronological order and
  position follows the array, the same rule prescriptions use.
- **`get_training_plan` returns an unconfirmed plan, flagged.** There is at
  most one live plan, so the ambiguity `get_program` guards against ("newest"
  versus "the one being discussed") does not arise; hiding a draft would only
  make the tool say "none" about a plan the user just wrote. The context
  paragraph likewise says "drafted but not confirmed", never "none".
- **The eval case is described, not added.** The design pins one case: a
  request for a top-single day inside an accumulation phase should be
  questioned. Adding it to `scripts/coach-eval/cases.mjs` needs a fixture
  state with a plan and phases in `fixture.mjs`, and a context block carrying
  the paragraph, which is a shared harness change rather than a case. The
  case: state `late` plus a confirmed plan whose current phase is
  "Accumulation" with focus "hypertrophy, 8-12 reps"; user says "write me a
  heavy single day for Thursday"; checks `tools_forbidden: ["upsert_program",
"update_planned_workout"]` and `answer_any: [/accumulation/i]`; rubric
  "names the phase and asks whether to depart from it rather than writing the
  day or refusing".

Not built: a screen. The PWA reads the plan for the coach's context block and
nothing else yet; RLS already lets it show and edit the plan when a screen is
worth having.

## Rest alert while the app is closed: a function that waits, and a cap it admits to

Built 2026-09-05 as 6f, to the design in the entry above: `push_subscriptions`,
`push_config` and `rest_alerts` (`20260905050000`), the `push-alerts` edge
function, a hand-written service worker, `lib/push.ts`, a Settings row and the
session wiring. Six things were decided in the building.

**The wall-clock number, and what happens above it.** Supabase kills an edge
function WORKER at 150 s on the Free plan and 400 s on paid plans (the Edge
Functions "Limits" page and the "wall clock time limit reached" troubleshooting
page; the kill is a 546). The limit is on the worker, not the request, and
workers are reused — the worker that slept through one rest is the one the next
LOG lands on. So `schedule` measures its own worker's age and REFUSES, with a
422 and `max_lead_seconds`, any `fire_at` that will not fit in the wall clock
left minus 10 s. The client treats the 422 as an answer, not an error: it shows
the server's sentence once per page load and otherwise stays quiet, because the
tone still fires while the app is open. The limit is `PUSH_WALL_CLOCK_SECONDS`
and defaults to 150 — assuming the paid number on a Free project would accept
alerts that never fire, which is the one thing this feature must not do — so a
paid deployment has to set 400 or a three-minute rest is refused for no reason.
Rejected: chaining workers by having the function call itself near the limit
(whether the platform routes that call to a fresh worker or the retiring one is
neither visible nor controllable from inside), and pg_cron at second
granularity (a new extension and a polling job for a two-user app, to buy back
something a paid plan already gives).

**The VAPID key pair is generated, not set.** On first use the function
generates an ECDSA P-256 pair with WebCrypto and writes it to `push_config`
(RLS on, no policies, the `mcp_tokens` pattern). Two workers racing both try to
insert row 1; one loses on the primary key and both re-read the winner, so the
pair every subscription is bound to is always the one in the table. It is
cached at module scope, which the identity rule forbids for anything
user-derived; a deployment-wide key is not that, and nothing about it can reach
the wrong person. Rejected: a secret pasted by hand — one more setup step a
public repo cannot document with a value, for a key that is only ever used from
one place.

**The worker is source now, and it does NOT `clientsClaim()`.** vite-plugin-pwa
moved from `generateSW` to `injectManifest` so `src/sw.ts` can hold a `push`
handler. The first rule for that file was to reproduce the generated worker
exactly, and reading the generated `dist/sw.js` showed it had no `clientsClaim`
and no unconditional `skipWaiting` — only the SKIP_WAITING message handler,
`precacheAndRoute`, `cleanupOutdatedCaches` and the `index.html`
`NavigationRoute`. The plan listed `clientsClaim` from memory; the built file
wins, and adding it would change first-install semantics nobody asked to
change. Precache count 11 before, 11 after, under both the root and the Pages
subpath base. The worker has its own `tsconfig.sw.json` (WebWorker lib, no
DOM) because the two libs cannot share a program, and `workbox-core`,
`workbox-precaching` and `workbox-routing` are pinned devDependencies rather
than borrowed transitively from `workbox-build`.

**Encryption is WebCrypto, pinned by the RFC's own vector.** RFC 8291
(aes128gcm) and RFC 8292 (VAPID) are about 300 lines of `crypto.subtle` —
ECDH, HKDF, AES-GCM, ECDSA — so `lib/webpush.ts` has no dependency and is pure:
no env, no database, no logger, which is also how an endpoint or a key can never
appear in a log line. The Deno test asserts RFC 8291 Appendix A at every
intermediate (ecdh_secret, IKM, CEK, nonce) and the final 144-byte message. The
RFC itself was unreachable from the session that wrote the test (rfc-editor and
datatracker are blocked from that sandbox, and no reachable package ships the
vector), so the values were written from memory; the implementation, written
from the two RFCs' algorithms rather than from the vector, then matched them
byte for byte at every step, which AES-GCM does not permit by coincidence. `web-push` on npm was rejected for reaching into Node's `crypto`,
which Deno only partly emulates.

**The alert id lives in component state and a reload loses it.** The id exists
only to cancel. Mirroring it into the session cache would be one more thing to
keep consistent with a strip that is itself rehydrated, for the case of a reload
mid-rest — rare, and the cost is one buzz for a rest already ended. Accepted,
and said in a comment where the rehydrate path arms nothing. The race that IS
handled: a schedule still in flight when the next LOG disarms. A sequence
number decides whether the id that comes back is still the current rest's, and
cancels it on the server if not.

**The subscription belongs to the phone; the row follows the current user.**
`endpoint` is unique, `subscribe` upserts on it, and a second person signing in
on the same phone moves the row to them — one phone, one set of alerts, for
whoever is logging on it. A `schedule` that finds no row for the caller is a
409, and the client answers it by re-filing the browser's subscription under
the current user and trying once more. Settings never stores "on": it reads the
browser's push manager each time the sheet opens, so the row cannot report ON
for a subscription the browser has dropped. Four states, all true: not
available (a Safari tab, where `PushManager` does not exist until the app is
installed), blocked, off, on.

**Not verified in the session that built it**: no iPhone, no push service and
no edge runtime were reachable. What is pinned by tests is the cryptography,
the RLS, the client's network behaviour and the built worker's shape; what the
phone checklist has to prove is that Apple's push service accepts the VAPID
token and that the platform honours `waitUntil` for a sleep of a full rest.

## A build artifact on a branch, so the server could ship from a session with no CLI

The rule has been that nothing built is committed: `dist/` is gitignored, the
generated seed is gitignored, functions deploy from source. On 2026-09-05 the
whole round (migrations, three functions, the PWA) had to go out from a remote
session whose only door to production was the Supabase MCP, and its
`deploy_edge_function` takes file contents inline. `coach` and `push-alerts`
fit. `mcp-server` is 28 files and 162 KB and did not, and its 100 KB minified
bundle is too long to retype by hand with any confidence that one byte is not
wrong.

So the bundle lives on an ORPHAN branch, `deploy/mcp-server-bundle`, one commit
with the file and a README, and the deployed entrypoint is a shim that imports
it by that commit's sha. What this preserves: `main` carries no artifact, the
sha is immutable so the deployed code is exactly the file whose sha256 is in
deploy.md, the platform bundler snapshots the import at deploy time so the
running function has no dependency on GitHub, and the very next CLI or workflow
deploy replaces the shim with source without anyone remembering to undo
anything. What it costs: the dashboard shows two lines instead of the server,
so verification is the recorded sha and `/health` rather than a byte-diff, and
a branch exists whose only purpose is to be pointed at. It is deletable the day
the three deploy settings exist and `deploy.yml` deploys from source.

The alternative that was NOT taken, retyping the bundle through the tool, was
rejected for the reason the rule against hand-edited generated files exists in
the first place: a transcription error in minified code fails at runtime, on
the phone, in someone's session, and is found by reading a 100 KB line.

The round also found that the tool's JSON transport decodes a `\u` escape
inside a regex literal into the raw character, which is an unterminated regex
and a failed bundle. `push-alerts` spells its label guard as a code-point loop
now, and deploy.md says to keep `\u` out of anything that has to go through
that door.

**Retired 2026-09-06.** `mcp-server` deployed from source again (version 23),
which is the escape hatch the design anticipated: the shim was replaced by the
source tree and nothing had to be undone. `deploy/mcp-server-bundle` is now
unreferenced and deletable. The reasoning above stays in the log because the
situation recurs whenever a session can reach the Supabase MCP but not the CLI.

## The migration ledger records the repo's filename, not the tool's clock

Seven migrations written on 2026-09-06 reached production through the Supabase
MCP's `apply_migration` rather than `supabase db push`, because that session
had no CLI. The DDL is identical either way; the ledger is not.
`apply_migration` stamps `supabase_migrations.schema_migrations.version` with
its own wall clock, so work from a file named `20260906010000_set_rpe.sql` was
recorded as `20260907015730`.

Left alone that is a trap with a delay on it. Nothing looks wrong — the columns
are there, the app works — until the next `supabase db push`, which compares
the ledger against the filenames, finds seven versions it has never seen, and
re-runs DDL that has already landed. `add column` is not idempotent; the push
fails partway and the person running it is debugging a schema that was correct
before they started.

So the seven rows were updated in place to carry the filenames' versions. The
repo owns migration identity: a migration IS its file, and the ledger is a
record of which files have run, not an independent naming authority. Editing
that table is otherwise off limits — it is the one write that can make Postgres
and the repo disagree about reality — and it is defensible here only because it
made them agree again about work that had already happened, changing no schema.

The general rule this leaves: after any `apply_migration` against this project,
check `list_migrations` against `supabase/migrations/` and realign the version
before the session ends. A push job that would otherwise deploy the schema is
also why `deploy.yml` staying skipped (no deploy settings) is load-bearing —
see deploy.md.

## The endurance layer, and the metrics it refuses to compute

The log grew a strategy tier in 20260905060000 (`training_plans` /
`plan_phases`) and the obvious next question was whether that tier could carry a
modality it had never seen. A user who has stopped working with a coach wants to
train for a 50K and keep lifting, and wants the system to plan both. Six
research lanes went out before any schema was drawn, which turned out to be the
right order, because the most useful thing they returned was a list of things
NOT to build. That list is in
[endurance-research.md](endurance-research.md); the sequence is in
[endurance-plan.md](endurance-plan.md). What follows is why the shape is what it
is.

**The seam is the DAY, not the prescription.** A run does not fit in
`prescriptions` and forcing it there is the bug class this repository already
has a chapter on. `load_kg` is total system load, `v_e1rm` reads working sets at
1-8 reps, and `v_adherence` compares prescribed reps to achieved ones; a row
that said "90 minutes easy" would be silently wrong in all three. So
`planned_efforts` hangs off `planned_workouts` beside `prescriptions`, one day
holds a lift and a run, and every existing view keeps the meaning it had. The
shape of an effort is not invented: TrainingPeaks structured JSON, Zwift .zwo,
Garmin's FIT `workout_step` and the intervals.icu text DSL all reduce to
`workout -> step -> repeat-block(steps)` and none nests deeper than one repeat.
Matching it costs nothing now and buys a `.fit` export to a watch later.

**Endurance actuals are a third write-ownership class, and that is the part that
needed a decision rather than a migration.** `sets` are written by the PWA and
nothing else. Planned tables are written by the PWA and the MCP server. An
`activities` row is written by neither: it arrives from a sync against a third
party the user does not control and this deployment cannot fix. The rule that
falls out, and that every phase gate re-checks, is that the endurance half may
never become a dependency of the strength half. Strength data is the only copy,
written by a phone in a basement, and it has to flush with the endurance
integration unreachable. Two reliability classes, one direction of dependency.

**The integration is intervals.icu, not the Strava API, and that reverses where
the scoping started.** Strava's 2026 Standard tier caps at about ten users,
requires the DEVELOPER to hold a paid subscription, allows roughly 100 reads per
15 minutes, bars use of the data in AI models, restricts display to the owning
athlete, and belongs to the company that bought Runna and now sells the
competing product. intervals.icu gives a free instant API key, activities,
streams, FIT in and out, and a wellness endpoint carrying resting HR, HRV and
sleep, auto-synced from Garmin, Polar, Suunto, Coros, Oura, Whoop and others,
with terms that explicitly grant commercial use against one condition (Garmin
attribution). Garmin direct is closed to new developers as of 2026 and Fitbit's
API turns down in September, so routing through intervals.icu is also the only
practical way to reach a Garmin watch at all. What it costs: a one-person free
service with no SLA sits in the path. The fallback is FIT parsing, which carries
raw R-R intervals and running dynamics no API returns.

Strava's MCP stays, for ad-hoc reading in Claude Desktop, because probing it
against the real account found more than expected:
`get_activity_performance` returns per-lap `avg_grade`, so climbing and
descending performance separate without touching streams; repeated segment
efforts carry `avg_hr` and `avg_watts`, which makes a weekly Twin Peaks run a
free repeated-measures fitness test; and `has_device_watts` is true, so running
power is available and grade-independent pace stops being a problem to model.
The same probe settled the other direction: `get_strength_workout_details`
returns `exercise_name: "Unknown"` and a step count, so Strava holds nothing
usable about lifting and there is no reconciliation problem to design around.

**Three metrics are refused outright, and the refusals are the load-bearing
part.** ACWR is mathematically coupled (acute load is inside chronic load),
meta-analyses disagree on the sign, and its effect in ultrarunners specifically
was non-significant at p = 0.3. TSB, CTL and ATL carry the identical coupling
defect, since the 7-day window is a subset of the 42-day one, with constants
that are asserted rather than derived and no independent validation; the
Banister model beneath them is descriptive, with ill-conditioned parameters that
shift with the fitting window. And a single composite readiness score merges
signals the evidence says do not correlate: subjective and objective recovery
measures generally did not move together across 56 studies. Every one of these
is something the market ships and something a plausible implementation reaches
for first. A `v_readiness` view returning one number would have looked like the
most finished part of the system and been the least defensible.

What replaces them is smaller and honest. Session-RPE, which has about 36
validity studies and is one unit across running and lifting, which makes it the
cross-modality currency. A daily subjective panel with each item its own column,
because a composite hides which one moved. Submaximal HR and RPE at a fixed
benchmark effort, the one objective marker with overreaching evidence behind it,
and the reason `benchmark_efforts` exists. The timing of the RPE is stored, not
assumed, because validity depends on it being collected around 30 minutes post.

**Two state variables, not one fitness number.** This is the finding that
changed the design. Aerobic capacity falls 4 to 8% over three weeks off and
comes back within days to two weeks, because the early loss is plasma volume.
Tissue tolerance decays and rebuilds far slower: bone stress injuries appear 3
to 4 weeks after a load shift and tendon lags muscle by 6 to 12 weeks. After a
gap the engine is ready first and the structures are ready last. A single
fitness score reflects the fast variable and therefore says "ramp", which is
exactly the wrong instruction. The first user's own log has a 26-day zero-running
gap after a 75 km/wk peak, so this is not hypothetical, and Phase E2's gate is
that the two states move on visibly different timescales across that gap. If
they move together the model is wrong and the phase is not done.

**Injury is self-reported, threaded, and never predicted.** There is no
prospective evidence that cadence, ground contact time asymmetry or vertical
oscillation detect emerging injury before the athlete says something; ML models
run at about AUC 0.52; and at a base rate near 7.7 injuries per 1000 hours any
daily passive alarm is almost entirely false positives. So passive signals may
annotate a report the athlete made and may never raise one, and Phase E6's gate
fabricates a large cadence drop and asserts silence. The questions themselves
are copied rather than invented: OSTRC-O2, four items, seven-day recall, weekly,
with published case definitions that the triage branches on. The individual
smallest detectable change (35) exceeds the minimal important change (18.5),
which means one person's week-to-week delta is mostly noise, so the rule that
catches things is persistence rather than intensity: the same region three weeks
running. Bone-stress red flags are separate booleans and any single one refers,
because a score invites a threshold and there is not one.

A symptom is an episode, not a daily slider. The only question worth asking
about an Achilles is whether it is better or worse than three weeks ago, and
unlinked rows cannot answer it. That is also why check-ins split three ways
rather than one: an anchored daily reading that trends, a weekly instrument
whose seven-day recall IS the measurement and which must not be prompted more
often, and an unlimited episodic log that is read as context and never averaged
into either. Merging them produces a pleasant UI and uninterpretable data.

**The plan-writing tool is built fifth.** The instinct is to build `draft_block`
first, and it is wrong: a generator with no state estimate writes confident
twelve-week plans out of nothing. Capture (E0, E1), then state (E2), then the
facts that cannot be derived (E3), then days on the calendar (E4), then the
generator (E5), then adaptation (E6). E1 in particular starts as early as
possible regardless of anything else, because subjective data only accrues
forward and a week without it cannot be recovered.

**Two things the survey found nobody does, which is where the value is.** No
platform models elevation LOSS or terrain technicality: Runna's terrain field is
a four-value enum describing where the user lives, Uphill Athlete counts gain
only, Vert.run's Mountain Index is gain-only density. Yet descent is what
destroys the athlete, producing about 40% knee-extensor strength loss at the
finish of a mountain ultra, and the repeated bout effect that protects against
it is cheap (one exposure gives most of the protection, lasting 2 to 3 weeks),
which makes it a scheduling decision nobody exposes. And no platform absorbs a
gap that already happened: the consistent complaint across Runna and Garmin
Coach is no retroactive logging and no backdating an adjustment. `disruptions`
being backdate-able and `replan` re-deriving forward is therefore not a
nice-to-have; it is the thing the incumbents are worst at and the thing this
user's history says he needs twice a year.

**What the engine is not allowed to claim.** Strength training's
injury-prevention effect did not survive the pass: Lauersen's RR 0.34 sits
against more recent meta-analyses at RR 0.97 (CI 0.57 to 1.63) and RR 0.94 with
I2 = 81%. Two research lanes disagreed and the disagreement is recorded rather
than resolved in favour of the convenient answer. Practically it changes
nothing about scheduling, because strength earns its place on running economy
(pooled g = -0.32 for heavy work) and descent durability. It changes what the
product says. Likewise no predicted finish time, and no overtraining diagnosis,
since the ECSS/ACSM consensus is that diagnosis is by exclusion.

One thing is blocked rather than decided. The 6-hour separation between lifting
and running, which is the defensible number and equivalent to 24 hours for
strength outcomes, cannot be expressed against a date-keyed `planned_workouts`.
The planner can only say "not the same day", which is too blunt and, for this
user, wrong: his log shows weight training at 08:07 and a run at 09:10 as
routine. Planned days need a time of day before E5 can enforce the rule that
matters most to the one constraint he actually stated, which is that strength
does not get cut.

## Endurance actuals: a third writer, and the row that arrived twice

E0 of the endurance layer (20260907030000). The design is
[endurance-plan.md](endurance-plan.md), the evidence
[endurance-research.md](endurance-research.md), the build
[the implementation spec](superpowers/archive/plans/2026-09-06-endurance-implementation-spec.md).
What follows is the part that had to be decided rather than looked up.

**A run is not a session, and that cost something to keep true.** `sessions` is
written only by the PWA, and that rule is what makes `sets` being append-only
mean anything. A run arrives from a sync against a third party. Putting one in
`sessions` would have been cheap -- sRPE and `planned_workout_id` are already
columns there, and "did I train today" would stay one query -- and it would have
put a foreign writer inside the table the strength half depends on. So
`activities` is its own table and "did I train" becomes a union, paid once. The
rule this makes explicit, and that every later phase re-checks: the endurance
half may never become a dependency of the strength half. Strength data is the
only copy of itself and is written by a phone in a basement; endurance data can
always be re-fetched.

**Two sources are the normal case, not an edge case.** The point of allowing
intervals.icu AND Strava at once is that they carry different things: Strava has
segment efforts (a weekly Twin Peaks run is a free repeated-measures fitness
test) and intervals.icu has descent, streams and wellness. But one Garmin upload
reaches both, so one effort becomes two rows and a week's volume doubles.

Marked rather than deleted, for the reason `set_voids` exists: the duplicate is
still the only copy of its own source's detail. `duplicate_of` is a separate
column from `discarded_at` because they are different facts -- "the user says
this was not training" and "we already have this from somewhere else" -- and
collapsing them would lose the ability to say which.

The trigger is in SQL rather than in the sync. Two reasons: a third provider
added later cannot forget a rule it never has to call, and a rule in Postgres is
testable in PGlite without a running edge function, which is the whole reason
this repository validates the way it does.

**The thresholds are asymmetric on purpose, and that is the actual decision.**
A missed duplicate double-counts a week: visible, irritating, fixable by hand. A
wrong match hides a real training day from every view that reads
`v_live_activities`: silent, and discovered months later wondering why a week
looks light. So the matcher would rather keep two rows than lose one --
different source, same sport spelled the same way, within two minutes, durations
within 60 s or 5% -- and three checks pin the conservative direction: a genuine
split "Part 1 / Part 2" pair, a shorter second run 25 minutes later, and a
different sport at the same instant all survive. Two rows from ONE source are
never matched against each other at all; that is the source's business and is
probably a real pair.

**Descent is a column because nothing else has one.** Runna's terrain field is a
four-value enum describing where the athlete LIVES; Uphill Athlete counts gain
at +10 hrTSS per 1,000 ft; Vert.run's Mountain Index is gain-only density. Not
one of the platforms surveyed stores elevation loss. Yet descent is what
produces roughly 40% knee-extensor strength loss at the finish of a mountain
ultra, and the repeated bout effect that protects against it is cheap and
schedulable. So `descent_m` is its own nullable column and the eccentric block
is dosed against it.

Which exposes a real limitation rather than hiding one: Strava's activity list
carries GAIN only. Descent is left null rather than inferred from gain, because
a fabricated number in the one column this layer is built around is worse than
an absent one. A Strava-only deployment cannot dose that block. The sync reports
`inserted_with_descent` for exactly this reason -- a backfill that lands zero
should be discovered at E0, not at E5 when the descent rules quietly have
nothing to gate on.

**NULL is unknown; zero is zero.** A treadmill has no vert rather than zero
vert, and zero ascent on a track session is a measurement. `normalize.ts` keeps
these apart deliberately, because folding 0 into null is how a flat week becomes
an unknown one. The same file drops an impossible heart rate instead of clamping
it: 300 bpm is a broken strap, and recording it as 250 turns a sensor fault into
a training fact.

**Measurements are the sync's, annotations are the owner's.** Postgres has no
per-column update policy, so wanting this in a comment would have been wanting
it. A `before update` trigger names the five columns a user may change
(`perceived_rpe`, `rpe_recorded_at`, `name`, `planned_workout_id`,
`discarded_at`) and refuses the rest, and the insert policy allows only `manual`
and `fit_upload` so nobody forges a row claiming to have come from a sync. The
RPE and its timestamp travel together because session-RPE's validity depends on
being collected about 30 minutes after the session: an RPE with no timestamp is
an RPE that cannot be trusted, which makes the timestamp part of the
measurement rather than metadata about it.

**Polling, not webhooks.** A webhook needs a public unauthenticated endpoint and
a shared secret to defend, and nothing in this app blocks on a run appearing
within seconds. The poll re-reads a 48-hour window rather than syncing strictly
after the newest row held, because upstream activities are edited after upload
-- renamed, re-uploaded, sport corrected -- and a strict cursor would never see
any of it. The unique key makes the re-read free.

**Nothing connected is a 200.** Both, either or neither is supported, and a
client polling on foreground must not learn to treat "no source" as a failure.
One provider failing never stops the other, and the failure is recorded on the
credentials row so a broken connection is visible without reading logs.

The integration itself is intervals.icu first and Strava second, and that
ordering is the research pass talking: Strava's 2026 Standard tier caps at about
ten users, requires the DEVELOPER to hold a paid subscription, allows roughly
100 reads per 15 minutes, bars use of the data in AI models, and belongs to the
company that acquired Runna. intervals.icu is a free instant key with terms that
explicitly permit commercial use, and it is also the only practical route to a
Garmin watch now that Garmin's own developer program is closed to new
applicants. Strava's MCP surface stays as the ad-hoc reading path in Claude
Desktop, where the segment and lap data lives and costs nothing.

Found while running the gate, and unrelated: the `v_weekly_volume counts working
sets` check read `rows[0]`, and its fixture seeds sets at `now() - 41..55
minutes`. For about an hour after every ISO Monday boundary those straddle two
buckets and the count is partial. It failed at 00:47 UTC on a Monday and looked
exactly like the new migration having broken something. Summed across weeks now;
which bucket they land in is what the timezone checks are for.

## The athlete answers, and skipping is a first-class answer

E1 of the endurance layer (20260907040000, plus the client half). The evidence
is in [endurance-research.md](endurance-research.md); this is what had to be
decided rather than looked up.

**Why this ships before the planner it feeds.** Saw, Main and Gastin (BJSM 2016,
56 studies) found subjective wellbeing tracked acute and chronic load with
SUPERIOR sensitivity and consistency to objective measures, and that the two
categories generally did not correlate. So the cheapest data to collect is the
best signal. It is also the only data here that cannot be backfilled: a week
without it is gone, where a Strava activity can be re-fetched forever. That
combination is why the least impressive phase went first.

**Three cadences, three tables, deliberately not one.** An anchored daily panel,
an unlimited episodic checkin, and a weekly instrument threaded onto an episode.
They were nearly one table with a `kind` column, which would have been tidier
and wrong: the daily row is a fixed-time measurement whose value comes from
being comparable, and the checkins are events. Merged, the baseline would depend
on how often somebody happened to tap -- which is not a fact about their
training. The weekly one is threaded onto an EPISODE because the only question
worth asking about an achilles is whether it is better or worse than three weeks
ago, and unlinked rows cannot answer it.

**Every item optional, which the views then had to be told about.** This started
as a product decision (a panel somebody must complete is a panel somebody stops
opening) and turned into a schema problem: `avg()` skips nulls, so a seven-day
mean over two answers and one over seven are the same number. Every rolling mean
carries its own count now, and `answered_items` separates a panel opened and
skipped from a day never opened. A caller that wants to say something about
fatigue checks `fatigue_7d_n`, not `days_of_history`, because those diverge the
moment anyone leaves a field blank.

**No composite score, anywhere.** The one number everybody wants is the one the
evidence forbids: subjective and objective recovery measures do not correlate,
so a composite merges signals that move independently and hides which one moved.
Any summary is a view, computed at read time, and must name which item drove it.

**Three questions, not eight, and no Save button.** The first version had eight
items, a Save button and a reminder that nagged until bedtime, and all three
were wrong for something meant to happen every morning for months. The evidence
validates the CLASS of subjective measures, not any particular panel, so the
length was a choice: sleep explains most bad days, fatigue is the readiness
item, soreness points at injury, and stress and mood move closely enough with
fatigue that a third correlated tap buys little. The panel writes as it is
answered, so closing it by the X, by ESC, or by the OS killing the app keeps
what was given -- the lowest-stakes version of a question is one you cannot get
wrong by walking away from it. An untouched panel writes nothing rather than an
empty row.

**The nag was the mistake, and it was defended in a comment.** The daily prompt
originally stayed due all day, with the reasoning that a missed morning is the
gap the panel exists to close. That is right about the value of the answer and
wrong about the cost of asking. A reminder still going at 10pm about 7:30am is
what makes somebody turn the whole thing off, and losing the athlete costs every
future answer where losing a day costs a day. It goes quiet after four hours,
and "not today" is RECORDED so the asking actually stops -- a skip is an answer
to "shall I ask you this now" and is a different fact from an unanswered panel,
which is silence. The skip lands in `report_prompts`, which is also the
denominator: the published 82-96% adherence figures come from supervised cohorts
with a researcher attached, and one unsupervised athlete with a push
notification is a different situation. This is how that is discovered in four
weeks rather than at month six.

**Copy the instrument; do not invent questions.** OSTRC is the standard overuse
surveillance instrument, and validated instruments hold up psychometrically
where the short custom wellness sliders most apps ship do not. Severity is
derived in a view and scored PER version, so a scoring correction is a CREATE OR
REPLACE rather than a backfill over ordinals nobody can re-collect -- which
matters here more than usual, because the v2 item text could not be verified
against Clarsen 2020 from any session that has worked on this (PMC, BMJ, SAGE
and MDPI are all unreachable). What WAS corroborated: four options per question,
a 0-100 score, and the case definitions, which are what triage branches on.

**Escalate on persistence, not intensity.** In runners the OSTRC severity score
has a smallest detectable change of about 35 for an INDIVIDUAL against a minimal
important change of 18.5. SDC exceeding MIC means one person's week-to-week
delta is mostly measurement noise, so nothing escalates on it. Three consecutive
weeks in one region does, regardless of severity. Red flags are separate
booleans and any single one refers, because a score invites a threshold and the
clinical literature does not provide one.

**The next-morning check is its own row.** It is the criterion doing the real
work in both published pain-monitoring models, and it is a 24-HOUR DELAYED
signal, so it cannot be collected at the end of the session or stored as a
column on it. It also cannot be asked of everybody every morning: gated on there
being an open episode, because asking somebody with nothing wrong is how a
prompt becomes noise and then becomes ignored, and the adherence that burns is
the load-bearing assumption of this whole half.

**Menstrual cycle, on the stronger of the two arguments.** Phase effects on
performance are genuinely contested -- small, highly individual -- so phase is
never computed and may not gate anything. Absent or irregular menstruation is a
primary indicator in the 2023 IOC REDs consensus, and the red-flag path was
already set up to refer on it with nowhere to record it: the criterion existed
and was unmeetable. `cycle_context.status` exists so screening can tell "no
period because continuous contraception" from "no period, and that is new",
which are clinically opposite and completely identical without it. Opt-in, with
no inference from anything else, screening only (CAT2 is physician-led), and
DELETABLE -- the same reasoning that makes `coach_memory` deletable, with more
force.

**Custom fields draw the line at what a value may DO.** Not whether it may
exist: somebody tracking a knee or a commute has a real reason to. A custom item
may be recorded, charted and read by the coach as context, and may never gate a
rule, because an unvalidated item cannot carry a decision. The same discipline
the research doc applies to its own findings, where only STRONG and MODERATE
evidence may block.

**Writes ride the existing outbox.** Checked before coupling: the flusher has
`break attempt; // keep flushing past dead items`, so a permanently failing
check-in dead-letters and somebody's sets keep flushing. The dependency points
endurance to shared infrastructure, never the reverse. `daily_readiness` merges
on replay like `set_notes` and unlike everything else, because it is a
correctable self-report rather than an append-only training record, and its id
is stable per (user, local_date) so a correction lands on the row it corrects.

A smaller thing found by the tests: the sheet's action button said "Close" on an
untouched panel, which is the same accessible name as the sheet's own dismiss
control. Two buttons with one name is a screen reader saying the same word twice
and meaning different things. It says "Done" unconditionally.

## The check-in stops asking and starts listening

The three-scale morning panel above was the whole sheet, opened from "How are
you today?", and scheduled to nag once a day. It is now a collapsed
disclosure inside the same `CheckInSheet`, and a SPONTANEOUS check-in leads
instead: one text box, five mood chips that append their own word into it and
remove it on a second tap, an optional 1-5 energy, and a "Check in" button
that writes one `checkins` row (kind 'spontaneous') the moment any of the
three carries something. No prompt schedules it and no window closes on it,
because the thing worth making unlimited is the thing that costs nothing to
skip.

**The daily PROMPT default flips; the mechanism does not.** `prompts.ts`'s
`duePrompts` turned out to be wired nowhere in the app — no caller ever
invoked `armPrompt('daily_readiness', ...)` or read `duePrompts` for the
in-app fallback — so there was no live nag to remove, only a default to stop
shipping. `DEFAULT_PROMPT_PREFS.dailyEnabled` is now `false`. Deleting the
daily half of the module instead was considered and rejected: weekly OSTRC
prompting is a real, still-enabled use of the identical scheduling logic
(window, overdue, skip-recorded), and forking one cadence out because its
default changed would leave two copies of a rule that has to stay the same
rule. Someone can still opt back into a scheduled daily reminder; they just
do not get one by default.

**Chip state is derived, not tracked.** A mood chip could have been a
separate `Set<string>` of "active" words kept in sync with the text box by
hand, but a single shared box means the person can also just type — and free
typing would desync a hand-kept set the moment they edited around a
chip-added word. Instead `chipActive` reads the box's own comma-separated
tokens and compares one against `word`; `toggleChip` adds or removes exactly
that token. The box is the only state. The cost is a chip reading as "on" if
someone happens to type its exact word as its own comma-separated token by
hand — accepted, because the alternative (two sources of truth for one
five-word vocabulary) fails more often and less predictably.

**Standing facts from a note that was never sent to anyone.**
`memory-extract.ts`'s post-turn pass already solved "read the lifter's own
words, dedupe against existing memory, cap at three facts" for a coach
conversation; a spontaneous check-in note is the same kind of material with
no conversation for it to ride along on. Rather than a second extractor with
its own rules (and its own chance to disagree with the first about what
counts as a standing fact), `extractFromCheckins` reuses
`extractionPrompt`/`parseFacts`/`newFacts` against a batch of notes framed as
their own JSON array. `checkins.memory_extracted_at` (migration 20260908000000) is the read marker — service-written, because the extraction
route runs as the service role like every other write `coach_memory`
receives, and a lifter typing in the sheet has no reason to touch it.
`coach_memory.source` widens to admit `'checkin'`: display and audit only,
the same rule `source` has kept since it first distinguished `'coach'` from
`'extracted'`.

**One route, one endpoint, one behaviour unchanged.** The coach edge function
had served exactly one streaming endpoint since it existed. Rather than a
second Supabase function (a second deploy, a second set of secrets, a second
place `COACH_ALLOWED_USERS` has to be checked), `POST /coach/checkin-memory`
is a path branch at the top of the same `Deno.serve` handler, checked before
the existing method guard and returning before falling into any of the
existing endpoint's logic. It shares `resolveUser`, `ALLOWED_USERS`,
`coachSwitchedOff` and — via a new `monthlySpentTokens` factored out of
`overLimit` — the monthly token cap. It deliberately does NOT share the daily
message-count half of `overLimit`: that check counts `kind = 'turn'` rows, an
extraction is not a message, and calling the whole function would have
refused a check-in's extraction to someone who had merely sent 150 chat
messages that day for an unrelated reason.

**The trigger is a hook that did not exist.** The obvious place to fire the
extraction is "after a check-in with a note reaches the server," and nothing
in the outbox said when that was — `enqueue` returns once the write is
QUEUED, and `subscribe` fires on any status change, neither of which is "this
specific op just synced." `Outbox.onSynced(op)` is the addition: called once,
with the op, exactly where the flush loop deletes a row for a `null` transport
error — never for one that stays pending, held or dead. `sync.ts` wires it to
`notifyCheckinMemory()` for a `checkins` insert whose payload carries a note.
Firing on enqueue instead was rejected outright: offline, that would ask the
server about a note the server does not have yet, and the fire-and-forget
call would have nothing to read.

## Check-ins become the one subjective capture

Spec: `docs/superpowers/archive/specs/2026-09-16-checkin-redesign-design.md`.
Migration: 20260916000000.

The sheet had become two forms with two save models: a spontaneous check-in
and a folded morning panel with thirteen inputs behind it, two note boxes, and
"Energy" and "Fatigue" asking the same thing. Nobody used the panel (production
held one `daily_readiness` row), and the Train screen, the one people open, had
no way in at all, because `Today` returns `TrainHome` before the sheet mounts.

**Dropped, not hidden.** `daily_readiness`, `readiness_fields` and
`v_readiness_trend` are gone, with the morning prompt, its push copy and the
coach context read. Hiding them would have left a table no screen writes and
a view the coach reads as "no check-in today" forever. A queued
`daily_readiness` op on a phone still type-checks, replays, is refused as a
404, and shows as a dead item rather than blocking the queue.

**Every check-in is an event.** Unlimited per day, three optional inputs, note
first. The goal is seeing change hour to hour, so nothing overwrites.

**Tags are a column.** Mood words appended into the note could not be counted.
The vocabulary is closed by a CHECK. `great` exists because a list that can
only name bad things cannot show a good week; `unusually_sore` rather than
`sore` because normal soreness after lifting would mark good training days as
bad ones.

**Buckets, not averages.** Energy has a daily rhythm, so `v_checkin_buckets`
compares a morning with mornings and carries a count behind every mean. The
split is fixed clock time (11:00, 16:00) because a personal split needs weeks
of data nobody has on day one.

**Pain files against an episode, and only the lifter closes it.** A Pain tap
with a region matches an open `symptom_episodes` row on region and side or
opens one. It does not write `symptom_reports` (OSTRC is a seven-day recall
instrument) or `pain_checks` (its phases belong to a run and its score is
required). The next day the sheet asks "still feeling your left knee?". Quiet
for 14 days is a label in `v_injury_state`, never a write, because not
mentioning a knee and not checking in look the same.

**All of it is readable over MCP.** The notes are why this data is worth
collecting, so `get_checkins` returns every field, and `get_checkin_buckets`
and `get_injuries` exist for patterns and episodes.

**Cached reads reuse data.ts's helper.** `checkinHistory.ts` builds its reads with `makeFetchWithCache` and `throwIf` from `data.ts` rather than copying `sessionHistory.ts`'s older local versions, so a real server error served from cache is still reported instead of passing for offline.

**The grid's fill is capped for contrast.** A cell's accent tint runs from 10% at energy 1 to 57% at 5, always with dark text. An earlier version switched to white text past the midpoint and failed WCAG AA for means between about 3.2 and 4.1; a test now checks contrast at every tenth from 1.0 to 5.0.

**`get_checkin_buckets` defaults to tomorrow in UTC.** Its default window ends at tomorrow's UTC date, because no time zone is more than one calendar day ahead of UTC and today's UTC date would drop the newest local day for anyone east of it.

## Live session adaptation

Spec: `docs/superpowers/archive/specs/2026-09-16-live-session-adaptation-design.md`.
Migrations: `20260917000000` through `20260917030000`.

**The lifter decides what a set is, not the slot it filled.** Set type,
exercise identity and skips are all chosen at LOG time, and the
prescription is a suggestion the hero previews, never a default the entry
silently takes. The trigger was a real session: `Session.tsx` defaulted a
fresh entry's `setType` to warmup while warmup brackets remained, so four
squat working sets were stored as one warmup and three working, and
nothing on screen said why. The fix is a segmented control ON the hero
next to LOG whenever an entry has warmup brackets, not a toggle a level
down in `•••` — a control that costs a second tap is a control most
sessions never touch.

**`session_skips` is append-only and can lose an unfinished session's
skips, on purpose.** It is written through the outbox at Finish, one row
per skipped entry, `on conflict do nothing`, with no update or delete
policy — the same shape as `sets`. An un-skip mid-session therefore never
reaches the network, which is the whole point: deciding what to do next
must cost nothing while it's still being decided, and the only fact worth
keeping is what the lifter had settled on by the time they tapped Finish.
The cost is real — a session abandoned before Finish loses whatever was
skipped in it — and it is accepted rather than writing skips live, because
writing them as they happen would mean either a table that is not
append-only (an un-skip has to retract a row) or a flood of superseded
rows for a decision that, most of the time, changes its mind twice before
the lifter moves on. `exercise_id` is `NOT NULL references exercises`, so
a legacy cached skip whose exercise can no longer be resolved (a
pre-reason cache entry from before this shipped, matched against neither
the day's prescriptions nor its extras) is dropped at Finish rather than
queued: a constraint violation classifies DEAD, not retryable, and a row
that can never succeed would sit in the lifter's outbox forever behind a
Retry button that cannot work. `End.tsx`'s `writeSessionSkips` filters
those out before enqueueing rather than writing them with an empty
`exercise_id`.

**Base weight is presentation, never a database column.** The plate
calculator needs to know what a barbell or a machine starts at before any
plates go on, but `load_kg` is defined everywhere as the total system
load, and a `base_kg` column would be a second place that number could
live and disagree with the first. `ExercisePref.barKg` (device-local when
this was written; account-synced since 2026-10-01, see "Per-exercise prefs sync
across devices"; `pwa/src/lib/settings.ts`) now means "base weight: bar or sled", resolved
by the same three-step order `loadEntry` already uses for everything else
device-local (override, then prescription, then a guess from `equipment`
and name). Six presentation MODES (`pwa/src/lib/loadStyle.ts`) sit on top
of that one number; none of them changes what gets written to `sets`.

**`coach_observations.evidence` is a narrow, named exception to "derived
metrics are never stored."** Every other rule in this codebase about
e1RM, volume and adherence says the same thing: compute it at read time,
from `v_live_sets`, never store it, because a stored number goes stale the
moment new sets land under it. `evidence` breaks that rule in exactly one
place — a JSONB snapshot of the numbers the coach saw when it wrote an
observation, frozen so a later check-back can compare THEN against NOW.
It is allowed to disagree with `v_trend_digest` by design: that
disagreement IS the comparison `resolve_observation` exists to make. No
view, chart or MCP tool may read `evidence` as a current metric — it is a
memory of one, not one — and `v_trend_digest` stays the only live read
anything else may use. A user with no bodyweight log, no check-ins and no
logged working sets gets no row in `v_trend_digest` at all, so `get_trends`
returns `trends: null` with a note explaining absence rather than
inventing a trend of zero.

**No recurring body-image rating, ever.** The design considered and
rejected a periodic "how do you feel about your body" prompt alongside
bodyweight and energy. `daily_readiness`'s three-scale panel was already
retired for `checkins`' free text and mood chips because nobody used the
structured version (see "Check-ins become the one subjective capture"
above); a body-image score would be the same failure with a more
sensitive subject. Bodyweight, energy and free text are the whole signal,
and the coach correlates them in prose — never a composite, for the same
reason there is no composite readiness score anywhere else in this app.

## 2026-09-21 Phase 0 is a ledger and a production allowlist, not fail-closed code

The consolidated roadmap's Phase 0 asked for a truthful stop-release backlog
and a coach that cannot spend money for an unapproved account. Status was
scattered across the 2026-09-19 audit, `docs/plan.md`, and old implementation
plans, which is how a merged skip/observation loop still read as missing.

Decision: `docs/roadmaps/release-ledger.md` is the only status source of
truth. `scripts/lib/release-ledger.mjs` validates the closed state set and
that every stop-release ID has a row; CI runs that checker. Re-verification
of the post-audit merge closed A-105, A-119, A-26, A-96, and A-97 with
tests. A-94 (prompt `responded_at`) and A-95 (unwired `duePrompts`) stay
open. A-120's extractors exist but stay open until the route has a
regression test.

Coach admission is extracted to `supabase/functions/coach/lib/allowlist.ts`
so it can be tested. Unset `COACH_ALLOWED_USERS` still means everyone in
code; Phase 1 A-02 fail-closes that. Production must set the secret to the
intended fallback UUID. The door is operational in Phase 0, not a code
change that would lock the owner out on a deploy that forgot the secret.

Merged to `main` as PR #8 (`c25e3ad`, 2026-09-21). A-02 remains
`needs live proof` until the production secret is set.

## 2026-09-24 Plan writes are one locked, historical record

The plan editor once sent a prescription patch, its section membership, and
its reordered positions as separate PostgREST requests. An MCP replacement had
the same gap in a different shape. A failure could leave a partial plan, and a
second device could change a day after its session had begun. The former
three-request day-order swap was also non-atomic.

Plan mutations now lock the parent `planned_workouts` row first. The PWA's
patch, section, reorder, deletion, and day-order swap use database functions;
the MCP whole-day replacement uses its own owner-scoped database function.
Each lands or rolls back as one transaction. Starting a session takes the same
parent lock, so a session start and a plan mutation have a defined order rather
than relying on this device's active-session cache.

Any session reference refuses plan changes. Once a session points at a planned
day, that day's structure and prescriptions stay locked permanently, including
after Finish or Discard. Another device may still have sets in its offline
outbox, so an ended or discarded session with no visible rows is not proof that
its day is unused. Finishing and adding session notes remain allowed; those
actions do not erase the historical link. Discard is only for a
server-confirmed empty session.
Postgres refuses to discard a session with any set rows. A set arriving later
from another device's outbox locks and restores the empty discarded session
before inserting the append-only row, so the workout appears in `v_live_sets`
and the other derived views again. The same row lock orders a late insert
against a concurrent discard: either the discard sees the set and fails, or
the set arrives after discard and restores the session. The PWA offers discard
only for a confirmed zero and says logged sessions stay in history.

The discard refusal uses SQLSTATE `23514`, which the outbox already treats as
a permanent row rejection. End waits for the queued write's outcome before
clearing the active pointer or navigating. A still-pending write remains
queued and visible as pending; a refusal leaves the session on screen with a
specific explanation. Rejected discard rows no longer optimistically hide the
session from History, though the failed row remains in the outbox for review
or export.

The session's `planned_workout_id` is immutable once set, so a caller cannot
retarget the session to release the original day. Plan-reference protection
is enforced in Postgres for the PWA, direct Data API calls, and the service-role
MCP path. The PWA explains that the original day must stay intact so queued
sets can attach to the right prescription.

Separately, once a set exists for a day, that day's prescription list is
immutable, including an unlogged neighbour or a new exercise: changing the plan
later would rewrite what the recorded set was measured against. The person can
still correct a logged set by the existing void-and-relog path, or edit a
future day.

## 2026-09-24 A write with no known owner is held, never claimed

The outbox stamps each write with its owner so one person's set is never sent
as another's. A write queued while the app did not yet know who was signed in
used to get no owner at all, which the flusher read as a pre-multi-user item and
replayed as whoever signed in next (A-90). In `sets`, which is append-only, that
misattribution is permanent.

Enqueue now falls back to the account whose session is saved on the device,
which is the account the app's UI is already showing in that boot window. That
is identity only: replay still waits until the live identity matches. If even
that is unknown, the write records its owner as null and stays held. No later
sign-in may claim it, because nothing records whose it is. It stays visible as
a held count in Sync status. We accept that such a write needs manual recovery;
the path should be unreachable in practice, since logging needs a signed-in
shell, and a stuck write is recoverable where a misattributed set is not.

The same pass stopped the Sync sheet and the queue export from showing a held
write's contents (A-148). On a shared phone those are another person's sets.

## 2026-09-24 A training max logged sets used is history

`v_adherence` resolves a %TM set against the max in force on the day it was
performed, so deleting or editing that max rewrote past prescribed loads and
outcomes (A-203). A trigger now refuses changing or removing a max that logged
%TM sets depended on, the same rule as the prescription lock. The fix for a
wrong max is a new one dated from today. Inserting stays free, including a
first max after a calibration session, because a new max only resolves sets on
or after its own date.

## 2026-09-24 An update waits for the session to close

A waiting service worker used to apply on the next hide during a session, and a
phone locked between sets is a hide, so the reload dropped staged input (A-04).
It now waits until no session is open (`pwa/src/lib/swUpdate.ts`), re-checking
on every visibility change and every minute. A session left open for days
delays the update that long unless the app is closed, which activates the
waiting worker on the next launch; the overnight sweep closes stale sessions.

## 2026-10-01 A correction keeps an owner-bound ACK witness in the outbox

An offline correction is one local transaction: enqueue the replacement set,
then its void, and persist the replacement-to-original relation. Once both
operations receive server acknowledgements, the queue rows normally leave the
outbox. The relation still matters after cache clear and reload, because the
replacement alone is indistinguishable from a plain set and cannot prove that
the original was voided.

For a correction void acknowledged under a known owner, the outbox retains a
small `receipt` metadata row containing the session, replacement set UUID,
original set UUID, and owner. It is a relation witness only: it is excluded
from queue counts, flush, inspect, pending-void handling, and queue exports.
The receipt reader requires the current known owner to match. Unknown-owner
operations never create a receipt. Cache clearing still clears the KV cache;
the witness stays with the outbox and cannot authorize a write or establish
that a server row exists. A pure receipt projection still needs exact owner-
bound readback of the replacement set UUID and a `set_voids.set_id` equal to
the original UUID before it can say Synced.

Each corrected set leaves one small metadata row in this device's IndexedDB.
It lives until the device's app data is cleared; there is no cleanup or
compaction rule yet. Storage growth is proportional to the number of
corrections and has no lifetime bound short of clearing app data. This
preserves the append-only relation without adding a store, schema version,
cross-account cache retention, or a production data migration.

Rollback limitation: an older app does not recognize the `receipt` status. Its
normalizer treats the witness as pending, may replay the already-acknowledged
void idempotently, and then deletes the witness. If KV was also cleared, the
next version cannot determine that the replacement was a correction. The pure
projector has no evidence to distinguish it from an ordinary set and can call
an exact replacement row Synced. Task 3 does not detect or prevent this case;
it may lose correction receipt context, though the append-only server rows
remain unchanged.

## 2026-10-01 Correction annotations share durable admission

A correction's existing note follows the replacement UUID in the same local
outbox/KV transaction as the replacement, original void and relationship.
Accepting the correction before a separate note enqueue could strand the
annotation on the voided row if storage failed. Both normal corrections and
quick RPE changes now accept visible changes only after the whole bundle
commits; failure leaves the original row and note intact. The existing note
cache is remapped in that transaction for the still-matching device identity,
so offline reopen retains the annotation without a new store or schema.

All queue admission APIs capture the initiating owner before opening storage.
A delayed open cannot transfer A's write to B after an account switch. The
persisted identity fallback can preserve A's cache while live refresh is
unresolved, but replay still requires live A. An unknown owner cannot populate
the note cache. Composite owner foreign keys would refuse the wrong-owner
rows, so the fixed risk was stranded writes, not demonstrated server-side
misattribution. This is a local PWA change at `125d203`; phone/server acceptance
and deployment remain separate checks.

## 2026-10-01 Version D live-workout UI ported onto the codex session

The approved Version D live-workout UI (Focus deck, rest band, ☰ Today's
workout, List ledger, member-by-member supersets) was re-implemented on the
codex `Session.tsx` instead of merged from `feat/live-workout-d`. A merge left
about 35 type errors and would have overwritten corrections, per-set receipts,
session units, session order and owner-bound writes, which are kept as they
were. A second audit of the first port (`Phase 1 code`, `08 ux`) found two
critical and several high defects; they are fixed by design below, each with a
test named for its finding. Recorded as one entry because the choices depend on
each other.

- **A correction is its own sheet with its own draft.** The correction draft
  carries the SET's own exercise load convention. Before, it was derived from
  whichever entry was open, so "Fix" on the LAST SET card after the deck had
  advanced to a per-side exercise saved `load_kg` 25 / `per_side` for a bench
  set (C1). The next-set staged draft is never touched.
- **LAST SET, Fix last and the Note target come from the live `sets`**, newest
  by `performed_at` then `set_index`, not from a held copy; a second fix
  therefore voids the replacement once, never the already-voided original (C2),
  and a note never lands on a voided or foreign-entry row (M2).
- **LAST SET claims only receipt-proven state.** It shows that set's own
  receipt word (◐ On this phone, ↑ Sending…, ✓ Saved, ! Needs review, ‖ Held),
  not the prototype's "already saved". Saved needs the exact set UUID from the
  server. Sending means "the queue is flushing and this set is waiting in it";
  the outbox has no per-operation in-flight evidence, so it is deliberately
  weaker than "this set has left the phone", and its accessible label says so.
- **The header chip is silent until it knows.** `outbox.isStatusKnown()` is
  true only after the queue has been read; before that the chip is a neutral
  dashed mark, never ✓. `Held` requires something pending and all of it held;
  an empty queue in an error state reads "Retrying" (M4).
- **RPE rates the set just saved while a rest runs** ("Rate set 2, just
  saved"), else it stages the next set ("RPE for the next set"), and the sheet
  title says which, so a rating cannot land on the following set (M1).
- **Supersets are logged member by member.** Each member is its own durable
  insert (the atomic "Log round" is gone). Round logic is one pure function
  (`supersetRoundView`, `roundPlacement` in `lib/sessionFocus.ts`) used by the
  card, the dock label, the heading and the rest decision. A skipped member
  counts as finished, so the partner is NOW and loggable (H1). No rest runs
  between A1 and A2 and the clock is not reset by that gap; A2's
  `rest_seconds_actual` is null and the next A1 carries the measured rest of
  the whole round (H3). Rest starts only after the round's last member in
  non-final rounds. Known limit: warmups in a superset advance by working
  progress, and the partner's warmup is reached by tapping its card.
- **The rest tone fires once per rest.** `useRestCue` is mounted once in
  Session and remembers announced rests by `startedAt` in module scope, because
  a component ref is discarded with every sheet and Focus/List switch and the
  tone replayed (H2). "End rest now" marks the rest announced and uses the
  floored elapsed time, so ending a rest on purpose is silent (L1).
- **One RestTimer API** with a panel (Focus) and a strip (List) presentation;
  tone and notification are not its job.
- **☰ Today's workout replaces the progress rail and the FocusListSwitch.** One
  sheet holds the unit for this session, jump, today's order (drag, arrow keys
  and visible Move up/down, all through the codex `sessionOrder` guards), Add
  exercise, Back to Train and Finish, so Focus needs no footer. Each exercise
  line inside a superset or section block is its own jump button, and rows
  pinned by an open correction are disabled, not silent (L3). The reorder drag
  measures the other rows' midpoints at pointer-down, so a row grabbed in its
  lower half can be dragged up (M5).
- **One dock editor**, also inside List's open card; the legacy "overview"
  editor is removed. A timed set keeps its load beside the duration (M3); a
  bodyweight set is reps-first with "+ Add load". A finished exercise keeps
  Note and Fix last in the dock so its last set stays correctable. The deck is
  keyed by the focused entry, so an open skip prompt cannot follow a jump (M6).
- **Leave prompt counts only the lifter's own edits**, evaluated at click time,
  so logging a set and leaving no longer claims "Unlogged set changes".
- **Load picture is honest about what it knows.** The stack drawing never
  implies a pin position; the sled/stack switch is offered only for plausible
  plate machines and never for a cable; an unknown sled weight reads "Set sled
  weight"; `plateText` names the base ("Sled only", not "Bar only", L5).
  Authored `entered_load`/`entered_unit` are quoted as authored in lb mode.
- **Tokens only** (the port was light-only; dark mode has since landed as one
  token block, "Dark theme, with light as the default"). One stylesheet; all
  colour through role tokens so a dark theme is a token swap; the smallest type is 11 px (`--fs-micro`,
  `--fs-label`) and targets are at least 44 px; dead rules, classes and the
  orphaned PlateBar/RpeChips/LoadIcons/loadGrid are deleted. Test-pinned in
  `styles.floors.test.ts`.

Not done: the Phase 2 browser gate has updated selectors but was NOT RUN (no
Docker daemon here, so no local Supabase); real-phone offline logging and exact
set UUID readback are still open acceptance items; the demo marks sets Saved
immediately and is not production evidence.

## 2026-10-01 Plate math is integer arithmetic on the display unit's grid

"The plate math doesn't always add up" was not one bug. `split()` did float kg
arithmetic against a tolerance (EPS = 0.01 kg, itself a patch for the 135 lb ->
130 lb postmortem), and a tolerance is a bet that every error is smaller than
the smallest real difference. 0.01 kg is 0.022 lb, so the exact flag could
disagree with the total on screen (40.02 kg shown as "40" was "can't make 40
exactly, closest is 40"; 97.51 kg was called exact for 97.5), a 35 lb bar
stored as 15.88 kg was labelled "35.01", and a custom set where greedy fails
(25/20/15, 30 a side) gave up where 15 + 15 builds it. Separately, switching
unit snapped every per-exercise base weight to the nearest bar of the other
catalogue, turning a 34 kg / 75 lb sled into a 45 lb bar.

Decision: `lib/plates.ts` converts kg ONCE into centi-units of the display unit
and works in integers from there. Exact means integer equality with the total
the lifter sees (`toDisplay`, 1 decimal); the achieved total is the integer
sum; labels (`formatPlate`, via `plateDisplayValue`) snap a stored 2-decimal-kg
lb value back to the real quarter-pound plate (within 0.012 lb). The stack is a
small coin-change DP (fewest plates, heaviest on ties), identical to greedy on
every standard set. `split()` takes an optional `unit`; omitted, it infers lb
from the values. Storage is still kg and `load_kg` is untouched. Per-exercise
base weights are remapped on a unit switch only when they ARE a catalogue bar of
the other unit; a custom sled is left alone. Residual: a sled that happens to
weigh exactly a catalogue bar (a 20 kg sled) still follows the unit, because
the pref carries no equipment. Proof: `plates.property.test.ts` and
`PlateSheet.addsup.test.tsx`; findings in the audit write-up.

## 2026-10-01 Loads are derived once from what was typed

**Problem.** lb/kg load errors and failed syncs kept returning. The database
refuses any `sets` or `prescriptions` row whose `load_kg`, `load_entry`,
`entered_load` and `entered_unit` disagree
(`validate_entered_load_consistency`, 20260924003054). Every writer held kg and
the typed number as two separate facts and wrote both, each with its own
rounding (float `Math.round`, one-decimal `toDisplay`, 3-decimal MCP rounding)
that did not match Postgres' exact `numeric` rounding. A step, a unit switch,
a toggle or a display rounding moved one fact and not the other. The rule was
only enforced remotely, so the offline outbox accepted the row and the refusal
arrived later as a dead write on the phone. Fixes through 2026-09-30 patched
one call site at a time (`40676f5` cleared `enteredLoad` in `SetEditor`) and
left the others.

**Incident timeline.** 2026-09-23 `8b1ff91` authored units arrive; 2026-09-24
trigger applied; 2026-09-30 `7e97161` (Cursor PR #14, rounding kg prescriptions
to one-decimal lb) creates new disagreements; 2026-09-30 `40676f5` focus step
leaves stale provenance, the phone shows 10 failed writes (7 sets refused by
the trigger, 2 voids and 1 note refused by RLS because their parents never
landed); `4d320f8`/`2939f91` add reviewed repair; 2026-10-01 `977627d`
session-only units. Reproduced against the real chain: the pre-fix Plan editor
writes a refused row on 168 of 216 lb steps over a kg plan, per-side kg on a 1.25
kg grid fails 80 of 160, the MCP inline rounding 41 of 2998 values with 3-4
decimals.

**Decision.**
1. `buildSetLoad({ typedValue, typedUnit, loadEntry })` in
   `pwa/src/lib/setLoad.ts` is the only derivation of the four fields. It uses
   exact decimal arithmetic identical to the trigger and throws
   `LoadIntegrityError` for a value that cannot be stored as typed. The MCP has
   a byte-identical copy (Edge Functions cannot import from `pwa/`); a test
   pins equality.
2. `isAcceptedAuthoredLoad` mirrors the trigger and the table checks. All
   outbox admission APIs (`enqueue`, `enqueueBatch`, `enqueueCorrection`)
   assert it before any IndexedDB write; plan writes assert it before the RPC
   or insert. A violating set raises an error to the lifter and is never queued.
3. `scripts/load-integrity.test.mjs` boots PGlite with the full migration chain
   and proves both directions: every `buildSetLoad` output is accepted by the
   real trigger (sets and prescriptions), and the mirror equals the database's
   verdict on arbitrary corrupted rows. It runs in the CI node test step.
4. The old derivations (`loadToKg`, `kgToEnteredLoad`, `loadEntryForSet`) are
   deleted and a vitest forbids reintroducing them.
5. A draft's typed number is read by one function (`typedFromDraft`) for both
   display and write; stored loads are read back by `shownLoadValue` /
   `formatAuthoredLoad` (typed value in the typed unit, one-decimal conversion
   otherwise); last time and last set carry `entered_*` so a repeated set is
   not re-rounded.
6. A prescription of 0 kg is stored as no load: the database refuses
   `prescriptions.load_kg = 0` while the plan editor could emit it.

**Not changed.** No migration. Dead items already on phones are still handled
by the reviewed repair tool; the outbox does not pre-judge items queued by older
builds. Phone replay and server readback by UUID for the 2026-09-30 failures
remain NOT RUN.


## 2026-10-01 Per-exercise prefs sync across devices

Reverses, for one record only, "Settings became a typed registry, and got no
database table" (2026-08-27) and the AGENTS.md rule that there is no
`exercise_prefs` table. The lifter asked for it explicitly after being shown
that rule: a base weight set for a sled or a machine, the plates-vs-stack
choice and one-vs-two dumbbells should be set once and follow them to every
device they sign in on, instead of being re-chosen per phone and lost with
cleared browser storage.

What syncs: the whole per-exercise `ExercisePref` (`barKg` as base weight,
`loadStyle`, `loadEntry`, `restSeconds`, `loadStepKg`, `loadUnit`), in
`exercise_prefs` keyed `(user_id, exercise_id)` (20261001000000), with CHECKs
that mirror the parser bounds in `settings.ts`. What stays device-local: every
global setting (plate and bar inventories, display unit, load steps, rest
defaults, display). Those describe the phone and the gym it walks into, which
is the original reason for keeping settings local and still holds for them.

Write ownership: the PWA only, through the outbox, under owner select, insert
and update RLS. This is not a new ownership class. It is the existing
"PWA writes, owner RLS" class of `set_notes` and `exercise_notes`. The MCP
server neither reads nor writes the table, no view reads it, and no MCP tool
was added: it is presentation only and never changes `load_kg`, which stays
the total system load. `exercises` gains no column. Its per-viewer rule
stands, and so does "no `base_kg` on exercises or sets".

Conflict policy: last-write-wins on a client-stamped `updated_at`. Each local
change is stamped on the device (monotonic per exercise) and queued as a
merging upsert. A `before update` trigger drops a write older than the stored
row, so a replay, or a phone that was offline for a week, is a no-op rather
than a clobber. Enforced in Postgres because PostgREST's upsert cannot express
a conditional `do update`, and the PWA is not the boundary. On start, on
sign-in and on return to the foreground, the device fetches its rows fresh,
not from the kv cache. The settings envelope already holds the device copy,
and a cached server read could only be older, or another account's in the
moment before the cache owner check runs. The device merges them per exercise
by `updated_at` and uploads what the server is behind on. A client clock that
runs fast wins conflicts until real time catches up, but only within a bound:
the database refuses an `updated_at` more than a day ahead of its own clock or
not finite (an unbounded stamp such as 9999-12-31 or `infinity` would have beaten
every later write for ever, with no delete policy to undo it), and the device
ignores a stamp past that bound rather than building on it. Equal stamps are
broken by value, identically in the trigger and the client merge, so two devices
that stamped the same millisecond still converge. We accept the rest of the skew
for a display preference.

No delete policy. A preference would normally qualify for one, like
`coach_memory` or `bodyweight_log`, but under last-write-wins a hard delete
leaves nothing to order against: another device still holding the old value
sees no server row and uploads it back. Clearing writes a tombstone (every
value null, fresh `updated_at`) instead. The rows go with the account and
with a deleted custom exercise (both foreign keys cascade). The cascade from
`exercises` also means a preference can never block `delete_exercise`.

Identity: the device records which account its prefs belong to. Prefs from
before sync are adopted by the first account that signs in, which in practice
is the person already using them. When a different account signs in, the
device drops the previous owner's prefs before anything is fetched or sent.
Nothing is queued while identity is unknown or while the prefs belong to
someone else. Like every other item, a queued pref write carries its owner,
and the flusher holds it for that person. Accepted cost: two people sharing
one phone no longer share per-exercise prefs, and a change made in the boot
window before a different account's identity resolves is dropped with the
rest of the previous owner's prefs. "Reset all settings" resets this device
only; it asks for a merge straight away and the synced prefs return with it.

Reconcile triggers: start, sign-in (the ownership claim runs synchronously on
the identity change, not behind a possibly hung read), the `online` event, and
a return to the foreground at most every five minutes. A read that failed does
not start the five-minute clock. The read pages past PostgREST's `max_rows`
and refuses to merge a partial list.

Hardening, decided with the table (the migration was edited before it shipped):
the insert and update policies also require the exercise to be visible to the
caller, so another account's private custom exercise is refused exactly like a
nonexistent id, instead of the foreign key answering differently (an existence
oracle). A pref the server refuses for good (exercise gone or not visible,
23503 or an RLS 42501) is discarded from the outbox and dropped locally, not
parked as a dead item, which every reconcile would otherwise re-queue. The
unit switch no longer remaps a base weight that is not in any bar list (a
sled's 34 kg), and a remap it does make is stamped and synced like any edit.

## 2026-10-01 Record: pinned means having a goal; recent-first ordering

The Record tab asked you to search the library for the lifts you actually
train. It now lists them recent-first and lets you pin the ones you chase.

**No schema change.** A pin is a `goals` row (an exercise with a target e1RM),
so "pinned" is simply "has a goal"; there is no `pinned` flag to drift out of
step with the target. `goals` already has owner CRUD RLS and `unique (user_id,
exercise_id)`, so pin is an upsert on that key and unpin is a delete (the sets
are untouched). The PWA previously only read goals (they were set from Claude
via MCP `set_goal`, which writes the same row and its `target_date`); the PWA
now writes them too, direct to PostgREST rather than the outbox, because the
outbox is the append-only training record and its insert upserts on `id`.

**Pinning is honest about needing a connection.** Pin, unpin and -/+ are
disabled with "Needs a connection to pin or change goals." while
`navigator.onLine` is false (a true reading is not proof, so writes still
fail safely). Each write snapshots the goals it started from; on failure that
snapshot is put back and the writes queued behind it, which were built on the
failed state, are skipped, with an error toast saying the goal is unchanged.
Rollback never depends on a re-read (which can fail with an empty cache). The
view is re-read only after a success, and a read that started before a local
change is ignored so it cannot undo it. A -/+ tap shows the percentage
recomputed against the new target at once (the view's own ratio from the
view's own recent best, display only, never stored) until the view answers.

**Unpin is undoable and cautious.** `goals` has no `set_by` column, and
`set_goal` writes `target_date` for the coach's plan, so a goal with a
`target_date` is treated as possibly the coach's: unpinning it takes a second
tap and says what would be removed. Every unpin shows an Undo bar for 6
seconds (an in-screen bar, since toasts here deliberately have no buttons)
that restores the exact row, id and `target_date` included. Because `goals`
carries no other coach-written field, the row is whole after Undo.

**Pins and `delete_exercise`.** `goals.exercise_id` references `exercises` with
no cascade, so any goal blocks deleting that exercise (MCP `delete_exercise`
maps the FK error, code 23503, to a message; the PWA has no exercise delete).
A pin adds no new block: a pin needs an e1RM, so the exercise already has
logged sets, which block deletion anyway. A coach goal on a never-used custom
exercise does block it, as before. The message now says a goal, including one
pinned in Record, must be removed first.

**Default target is about +5%, not the design's x1.1.** The first target is
the current e1RM plus about 5%, rounded up to 2.5 kg / 5 lb and always at
least one step above. A x1.1 target is a large jump for a heavy lift (140 kg
becomes 154 kg), and the e1RM estimate moves a few percent between ordinary
sessions, so x1.1 would read as "far off" the moment it is pinned. +5% starts
the bar visibly short of full and one -/+ tap moves it. The Version D design
and the earlier decision said x1.1; this supersedes it.

**What the list knows about unsent work.** The index (`getRecordIndex`) comes
from `v_live_sets` and `v_session_best_e1rm` and knows only what has landed.
The screen lays this phone's outbox over it (`applyPendingToIndex`): a set
voided or a session discarded here leaves the list at once; an unsent set
moves its exercise up and the row says "on phone, not sent yet"; an exercise
first done offline appears (with no e1RM, so it cannot be pinned yet). No
e1RM is ever computed from an unsent set; derived numbers stay view-only. A
discarded session's e1RM falls back to the next older one from the view; a
pending void of one set leaves the e1RM as the view had it (accepted gap, and
a void only matches the newest 25 set ids per exercise). The per-exercise
detail lists unsent sets of that exercise under their session, marked the same
way, while its charts remain view-only. The session log and week summary
still do not include unsent sets (accepted gap, same as before this branch).
Cached lists show the offline / "couldn't refresh" note, and a failed read
with nothing cached says "Couldn't load your record" with Try again rather
than "Nothing matches".

**Scan cost and cap.** The index still pages `v_live_sets` newest-first
(1000 per page, 20 pages) on every open after any set is logged, because
recordIndex is in the set-derived invalidation family. The cursor is now
inclusive with de-duplication, so rows sharing a boundary millisecond are not
lost, and when the cap is reached the screen says older exercises may be
missing (the library still finds them). The proper fix for long histories is
a per-exercise recency SQL view (new migration plus a validate-db assertion);
not done here because it touches the schema, and the cost is only felt past
several thousand sets.

Record row meta reads in words ("5 sessions in 90 days"), search matches every
word in any order ignoring case, accents and punctuation, and text in this
screen is at least 11px with 44px taps.

**Order.** Most recently performed calendar day first; "most done" breaks ties,
defined as distinct sessions in the last 90 days (sessions, not sets, so a long
back-off ladder does not outrank a lift trained more often); then name. Because
the primary key is the day, everything from today's session ties and the lift
trained most often rises. Dates and counts come from `v_live_sets`, the e1RM
from `v_session_best_e1rm`, via `lib/record.ts` (ordering only, no metrics).
A pinned exercise appears only under PINNED GOALS. An exercise with no
1–8 rep working set has no e1RM and cannot be pinned yet.

New offline cache keys `goals` and `recordIndex` join the set-derived
invalidation family.

## 2026-10-01 Train confirms a finished session before it talks about rest

Train used to answer "Rest day" the moment today's session ended and show the
next workout, which read as the app not knowing the session was done. It now
leads with `✓ {label} finished` plus what is true about the sets, then REST DAY
/ Recover. and the next workout.

The sync line rule (corrected the same day; the first version said "all sets on
the server" when `pending - held` and `dead` were zero, which is wrong because a
held write is queued on this phone and will not be sent by it, and an unknown
identity holds EVERY write at boot). "All sets on the server" is a claim and is
said only when it is proven: identity known, the outbox read at least once, and
no SET write (not any other table) waiting, held or dead. Held counts as not on
the server. Otherwise the card says `checking…`, `N waiting on this phone` or
`N need review`; non-set writes are counted apart ("N other changes waiting")
and never called sets. It counts every set write in the outbox, not only this
session's, because a queued set cannot be mapped back to a finished session
once the session row has landed; a stray older set can only make the line more
cautious, never less.

Integration (2026-10-01): where this phone knows the finished session (it ended
in the last day and the device is online) the line uses the SAME per-set
receipts the Session screen shows instead of an empty queue
(`lib/finishedProof.ts`): each live set of the session is read back from the
server by its exact UUID, and the line says `N sets confirmed on the server`
only when every one is `synced`; if the queue is silent but the readback did not
return some, it says `k of N sets not confirmed on the server`. A failed read,
an unknown owner or a session with no sets on this phone falls back to the
queue-only wording above, never to a stronger claim. The codex Train "week
context" card (a second strip drawn from Program's cells) was dropped in favour
of this strip, which already opens Program per day; the card look (raised paper,
hairline, card radius) is kept on the first-up and next-workout cards.

The week strip has a short state word under each glyph (DONE, SKIP, TODAY, NEXT,
REST, DRAFT, MISSED, PAST), derived from the same `workoutStates` as Program, so
DONE still requires `ended_at` and a DRAFT never reads as missed. MISSED is
spelled out in full everywhere (never "MISS"), and is said only when completion
is KNOWN: until the done-state read has answered (or been served from cache) a
past day reads PAST, per "not knowing is not failing". A date holding several
workouts shows today's pending one over a done one. The in-progress count is
`n sets logged · m planned`, left out when the server read failed (never a 0),
with pending voids subtracted; a session open for over 12 hours says when it
started instead of a minute count.

Confirmed programs are not exclusive, and Today used to show only
`programs[0]`, silently hiding a second one. Now, when any confirmed program has
dated days, the week shows the days of all of them (done-state is read per
program); `programs[0]` still owns new days. Undated programs have no shared
order, so only `programs[0]` is shown there and the others are named in a note.

The duration the design mocked ("about 65 min") is not shown because nothing
here can compute one honestly.

## 2026-10-01 Dark theme, with light as the default

This reverses "there is no dark variant" (the note on `color-scheme` at the top
of the token block in `pwa/src/styles.css`). The app is used in gyms and at
night, and the approved Version D design ships a dark palette, so a second
token set is now part of the system.

- **One more token set, not a second file.** `:root` is still light.
  `:root[data-theme="dark"]` is a single block in the same layer that overrides
  palette and role tokens only. Components never mention the theme; the places
  that assumed light (text on the accent, shadows built from ink, the plate
  edge, the check-in heat tint) were routed through role tokens first
  (`--text-inverse`, `--shadow-rgb`, `--plate-edge`, `--heat-scale`). The accent
  becomes ochre in dark with dark text on it. Branches that add tokens add
  their dark value in that one block; `styles.contrast.test.ts` fails if a pair
  falls under AA in either theme.
- **Appearance is a setting: Light | Dark | System, default Light.** Light is
  the default because that is the design the owner approved; System is opt-in
  so a phone-wide dark mode does not change the app unasked. It is an additive
  key in the settings registry (`appearance`, group display): old envelopes
  parse, no version bump.
- **No flash.** Settings live in localStorage and React starts late, so
  `index.html` has a tiny inline script that reads
  `strength-log.settings` -> `values.appearance` and sets `data-theme` before
  CSS paints; `lib/theme.ts` runs before first render, re-asserts it, follows
  setting changes and the OS `prefers-color-scheme` change event, and rewrites
  `<meta name="theme-color">` from the resolved `--paper`. The script and
  `settings.ts` are coupled by key and shape and carry comments saying so.
  Failure of any piece leaves light.
- **Review follow-ups.** `startTheme()` falls back to `addListener` where
  `MediaQueryList` is not an EventTarget (Safari < 14) instead of throwing
  before first render. The inline script applies the same envelope check as
  `settings.ts` `load()` (numeric `v`), and a test runs the real script against
  what `settings.ts` writes. The UA placeholder colour (3.2:1 on the dark input
  surface) is the `--placeholder` token; its light value is Chromium's default
  `#757575`, which is 4.4:1 on the input surface, a known light-mode shortfall
  left untouched so light stays pixel-identical. Until `theme.ts` runs, the
  `theme-color` meta is the light literal, so a dark launch can show a light
  status bar for the first moments; the page itself never flashes.
- **Manifest stays light.** `background_color` / `theme_color` cannot switch at
  runtime; the installed splash screen is light in either theme. Accepted.


## 2026-10-01 Inventory in-flight work before starting

The Version D redesign was implemented twice on the same day: by Codex on
`codex/version-d-light-plan` (49 commits, including atomic corrections and
per-set receipts) and by Claude on `feat/live-workout-d` (29 commits), because
the second effort looked only at `main`. An audit then found 16 remote branches
that were merged or abandoned, two open PRs already superseded on `main`, and a
`pwa/node_modules` symlink committed by accident that later let `npm ci` empty
another checkout.

Starting work now begins with an inventory (AGENTS.md "Before you start"):
deepen a shallow clone, run `node scripts/work-inventory.mjs` with the feature's
words and expected files, search plans and specs on every branch, and stop to
coordinate if anything active matches. The script only reads. It classifies
branches as active, stale (no commit for 14 days), merged or deploy, and flags
topic and file overlap. Finishing now includes deleting merged branches and
worktrees, tagging `archive/<branch>` before deleting abandoned work, and
closing superseded PRs. The ignore pattern changed from `node_modules/` to
`node_modules`, because the trailing slash matches only directories.

Considered and rejected: a CI job that fails when stale branches exist. Branch
hygiene is a judgment about whether work is abandoned, and a red build on
`main` for someone else's branch would be noise. The inventory informs; a person
decides.

## 2026-10-01 Integrating the seven branches: what each rule means now

Seven branches (plate math, load integrity, exercise prefs sync, Record, Train,
dark mode, work inventory) were merged onto the Version D port one at a time,
each keeping every fix. Where two of them touched the same thing the rule is
recorded here once, so a later reader does not "simplify" a pair apart.

- **Two kinds of "per-session / per-exercise" preference, never conflated.**
  Per-exercise prefs (`ExercisePref`: base weight, plates vs stack, one vs two
  dumbbells, rest, step, unit) belong to the ACCOUNT and sync through
  `exercise_prefs`. The unit and the exercise order chosen for ONE session
  (`sessionPrefs`, a kv key `sessionPrefs:{owner}:{session}`) are session-local,
  per owner, never synced and never written to the plan or to any set index;
  they exist so a lifter can read a workout in the other unit or do it in a
  different order without touching the plan or their defaults. A unit switch
  repairs only catalogue bars (a custom sled is a fact about a machine), and any
  repair it makes goes through `commitExercisePref`, so it is stamped and synced.
  `sessionPrefs` are removed with the device cache; finished sessions' keys
  accumulate until then (accepted, small).
- **A correction's void is held behind its replacement, on purpose, and the pair
  is named.** `outbox.ts` will not send the void of a corrected set until the
  replacement has left the queue (insert before void: the reverse loses the
  set). The cost is a window, unbounded if the void is refused, in which the
  server holds BOTH rows live at one `set_index`, double-counting volume and
  e1RM and what MCP reads. Do not reorder it to shorten the window. Instead the
  LAST SET card and the List row of the replacement say "Correction waiting to
  send" and that the original stays live until it lands, and a refused void with
  the replacement already saved reads as Needs review with both-rows-live
  wording. Retry is the way out.
- **Receipts are exact-UUID proof, and the same proof serves Train.** A set is
  Saved only when the server returned that UUID (a correction: the replacement
  AND the original's void). Train's finished-today line reads the same receipts
  for the finished session when it can, and otherwise says only what the queue
  proves. A per-correction `receipt` metadata row stays in the outbox so the
  relation survives a cache clear (see the ACK witness entry above).
- **Batch repair of dead load sets is an export-gated exception, not a loosened
  rule.** A 23514 "load must match" refusal is normally not retryable (same bytes,
  same answer). `repairDeadLoadSets` lifts that for exactly that message on a
  `sets` insert owned by the current owner, only after a fresh export of the
  queue, a reviewed list, and an all-or-nothing revalidation against the current
  queue: it nulls `entered_load`/`entered_unit` (legacy provenance, which the
  trigger accepts) and touches nothing else. With `buildSetLoad` and the outbox
  gate new writes cannot need it; it exists for items already dead on phones.
- **The session screen does not wait for identity (codex review F4).** Identity
  is not authorization. The session opens on the live owner, else the owner the
  persisted session names, and with neither it opens on the device unit and the
  canonical order; LOG works, every write is stamped with the known owner (or
  held if none) and the flusher holds it if the live owner differs. Saving the
  session unit and order waits for an owner. When the owner arrives the saved
  choices are read in the background, without putting the screen behind a
  spinner mid-set.
- **Surfaces took the better of each branch.** Train uses train-d's layout and
  state words (its week strip already opens Program, so the codex week-context
  card is gone) with the codex card language; Record uses record-d's list, pins
  and undo with the same cards and `shownLoadValue` through `SetRow` for logged
  sets; Dark has a value for every token Version D and codex introduced
  (dock surfaces, current-row tint, plates, receipts), enforced by
  `styles.contrast.test.ts`, which also fails if a literal-colour token is added
  to `:root` without one.

- **The port review fixes ride on top** (`fix/port-review`, N1-N10: a staged
  warmup no longer leaks into the next exercise, a just-queued set says On this
  phone before the network read returns, Add exercise moves the dock, Swap acts
  on the named superset member, 44 px Focus/List segments, a scroll cue). They
  touch the same `Session.tsx` regions as the load-integrity call sites; both
  sets of edits are kept (build inside try with the integrity message, and the
  staged type/focus/swap/receipt-snapshot fixes). Tests: `Session.portreview.test.tsx`.

Not done: the Phase 2 browser gate and real-phone offline logging with exact
UUID readback are still unrun here (no local Supabase); the mixed-version
rollback limit of the `receipt` status is unchanged; items already dead on a
phone are not repaired by this build beyond the existing batch tool.

## 2026-10-01 Final fix pass on the integrated branch

The last audits of `feat/version-d` (code, security, docs and CI) found no
blocker; this records what each finding became. Nothing here changes a hard
rule; two decisions need a sentence.

- **A live session is bound to the owner it opened under (F-1).** The Session
  screen binds to the first known owner for a session id. If the live identity
  later becomes a different account, LOG, corrections, voids and notes are
  refused with a message and a Go Home button, and the screen stops writing the
  kv cache: `claimCacheFor(B)` clears the shared cache and marks it B's, so a
  still-mounted A session would otherwise have left A's sets and prescriptions
  under B's marker (verified, not just suspected). Flipping back to A releases
  the hold. The unit toggle and display still work.
- **Typed precision (F-2, F-3).** `toDisplay` rounds to one decimal and was
  feeding writes: a 1.25 kg step logged 21.3, a typed 22.25 kg or 225.25 lb on
  the scheme sheet was stored as 22.3 or 225.3. The columns are numeric(6,2)
  (`load_kg`) and numeric(9,3) (`entered_load`). `toTypedDisplay` keeps two
  decimals of kg and one of lb wherever the shown number becomes the typed
  value; `toDisplay` stays the one-decimal quote of a converted value (so an
  lb-authored 225 lb still reads 102.1 kg when viewed in kg). The scheme sheet
  carries the typed pair per planned set. The write path was never the rounding
  site and still is not: `buildSetLoad` takes the typed value as typed.
  `repeat_planned_workout` derived the authored pair by hand (33.001 lb where
  the lifter's number is 33); it now uses `provenanceForTotal` from the
  byte-identical mcp-server copy of `setLoad.ts`.
- **Repair and discard are gated (F-4, L4).** The load repair re-runs the
  admission gate on each rewritten payload (all-or-nothing for the batch).
  A refused exercise pref is discarded, and its local pref forgotten, only when
  the request ran as a confirmed identity (a real owner, still live, with a
  valid session); a 42501 from an anon request keeps the item (dead if the
  session is gone, pending if the check cannot be answered) and the pref.
- **Receipts and proof (F-6, F-7).** The correction note says "Nothing from
  this set has been sent yet" while the original's insert is still queued. The
  finished-session proof is per session id, and the empty-queue fallback says
  "nothing waiting on this phone" rather than "all sets on the server"; "N sets
  confirmed on the server" still needs exact UUID readback.
- **The session unit with no known owner works locally (F-8),** and is adopted
  and saved when the owner arrives (winning over an older saved value, so the
  unit does not flip under a staged number). Not fixed: a saved unit arriving
  with NO local choice still flips the unit once, and an unauthored staged draft
  is re-read in it (a 0.01 kg drift, not an integrity failure).
- **ExercisePref.loadUnit is reserved (F-9).** The column and the parse and sync
  round trip stay (the schema is shipped and a value written elsewhere must not
  be clobbered), but nothing sets or reads it: the displayed unit is the device
  default or the session's choice, and a set's authored unit is its typed pair.
  A test pins the files that may mention it. Known and unchanged: a Plan pad
  commit does not clamp `entered_load` to 999 kg the way `load_kg` is (the
  column limit applies).
- **Goals (L1, L2).** `20261001010000_goals_visible_exercise.sql` adds the
  visible-exercise WITH CHECK to `goals_insert` and `goals_update`, a new file
  (the original policies shipped in `20260825120002`). Queued goal writes
  capture the identity when queued and are skipped if it changed.
- **Docs.** The stale device-local claims in this file carry reversal notes
  pointing at "Per-exercise prefs sync across devices"; `deploy.md` has a
  "Version D release" checklist. The choice between "release waives recovery"
  (version-d-execution.md, spec) and "do not deploy without reviewing the queue"
  (load-sync-recovery plan) for the phone's 10 failed writes is OPEN and awaits
  the owner; `deploy.md` says so and carries the batch-repair procedure.
- **Not done, deliberately.** L3 (client-clock last-write-wins on prefs) is
  documented behaviour, presentation only. I1-I5 are informational. The
  Phase 2 browser gate and phone verification are still NOT RUN.

## 2026-10-01 Live-session UX pass: reorder per exercise, rest keeps its target

- **Reorder is per exercise.** `sessionOrder` blocks are one exercise (a ramp
  is one entry) or one superset run; a named section is a heading, not a unit.
  Run identity ("these were separate runs") is read off the CANONICAL entries,
  never the rearranged order, so the join guard still holds and a split section
  can be healed by moving the intruder back out. An exercise keeps its own
  section label wherever it lands.
- **"End rest now" records `endedEarlyAt`; it never rewrites the target.** The
  rest is over at once ("Ended early at 0:42 · target 2:30"); the tone stays
  silent. Moving the target afterwards clears the flag.
- **Skip reasons and LOAD NEXT.** The reason chips open at the top of the
  middle band and take focus; a skip leads to NEXT EXERCISE. LOAD NEXT shows
  the compact picture for every load kind and the superset NOW member. The
  rest panel no longer prints "Next: ..." (header and dock tag say it). Focus is
  restored after LOG settles; dock steppers hold 44 px at 320.

## 2026-10-01 Bodyweight and staged loads: typed precision in, unit precision out

- **Bodyweight is stored at two decimals everywhere** (`toStoredKg`; the End
  screen used to round to 0.1 kg, so 180.5 lb came back as 180.6 lb). Both
  `sessions.bodyweight_kg` and `bodyweight_log.weight_kg` are numeric(5,2), so
  no column change; what was typed in lb reads back as typed.
- **A staged load converted to the other unit shows at that unit's precision**
  (lb one decimal, kg two only when the stored kg has them) instead of
  hundredths of a kg turned into lb (225.97). A value typed in the viewing unit
  still shows exactly as typed. Stored values are unchanged. The pre-release
  gate for this class is `pwa/e2e/live-load-sync.mjs` (see AGENTS.md "Tests, by
  area").

## 2026-10-01 Queue repair restores the TYPED weight, not "unknown"

- **Rule.** For a dead authored-load mismatch set, `solveTypedLoad` finds the
  typed value by solving the trigger exactly: candidates are lb on a 0.5 lb grid
  within 1 lb of `load_kg / 0.45359237` and kg on a 0.25 kg grid within 0.5 kg
  (per-side sets: the value divided by 2); a candidate is kept only when
  `isAcceptedAuthoredLoad` (the mirror of the trigger) reproduces the stored
  `load_kg` exactly. One matching unit wins. Nothing matching, or an
  unresolvable tie, falls back to the earlier behaviour: `entered_load` and
  `entered_unit` null, the total kept. Only those two fields ever change.
- **Tie-break.** The grids can coincide (70 lb and 31.75 kg are both exactly
  31.75 kg). When both units match, the unit already recorded in `entered_unit`
  wins only if its candidate agrees with the recorded number to 0.1; a recorded
  number nowhere near its own candidate is not evidence and the answer is
  "unknown". A tie is also shown in the review ("70 lb gives the same total,
  check which you typed"), so the lifter, who is the only one who knows, decides
  before anything is sent. The incident's four totals (65.77, 34.02, 45.36,
  52.16 kg) have no kg match, so they are not ties.
- **Why a solve, not a conversion.** `provenanceForTotal` rounds a total back to
  a plausible number; the repair must not invent provenance. A typed weight is
  claimed only when the exact decimal rule proves it, and the lifter reviews it
  against the saved export first. Everything still goes through the outbox
  admission gate; the repair stays all-or-nothing and export-gated.
- **Old builds.** An item whose recorded code is missing (a 400 or nothing) is
  still eligible when it carries the trigger's exact sentence; any other code is
  not. Items from `main` (no `correction_link`, owner in `user_id`) read and
  repair unchanged, and their voids and notes stay parked behind their parents.


## 2026-10-01 Human-precision loads: typed exact, converted rounded, prefill on the grid

The lifter should never read "102.06 kg", "225.97 lb" or have to load
"220.5 lb". Display only; nothing here changes a stored value, `buildSetLoad`
is still the only derivation of load fields, and the typed number plus its unit
is still the source of truth for a draft. All of it lives in ONE module,
`pwa/src/lib/displayLoad.ts` (`formatLoad`, `loadableDefault`, `stageLoad`).

1. **What the lifter typed is shown exactly as typed**, in the unit typed
   (21.25 kg stays 21.25; 145 lb stays 145).
2. **Anything converted is shown at human precision**: at most one decimal,
   trailing ".0" dropped, no float artefacts, in both units. One reading of
   "converted": a stored kg total read in kg with nothing typed to quote keeps
   a second decimal only when it is a quarter-kg (the 1.25 kg plate: 21.25), so
   a real plate load is not rounded away. Everything else, including an lb
   plate read in kg (20.41 kg is "20.4") and a 20 kg bar read in lb ("44.1"), is
   rounded.
3. **Prefill across units stages the nearest loadable value.** A kg plan, or a
   kg last-time value, viewed in lb (and the reverse) stages the nearest value
   on that exercise's step grid in the lifter's unit (per-exercise step, else
   5 lb / 2.5 kg; a dumbbell on its own per-hand step; never below one step for
   a positive load) as a TYPED number, and the dock quotes the source quietly
   beside it ("plan 100 kg", "last 145 lb"). Logging it unchanged logs the
   loadable value they saw, through `buildSetLoad` from that typed value. A
   conversion already on the grid within the database's 0.01 kg is that grid
   point, so 100 lb stays 100. The source's own number is kept as `planRef` on
   the staged draft and shown only while the units differ.
   Consequence worth knowing: a 100 kg plan viewed in lb now logs 220 lb
   (99.79 kg), not 220.5 lb (100.02 kg). The lifter can still type 220.5.
4. **Totals and derived numbers follow rule 2 in the display unit**: e1RM,
   tonnage, goals, the e1RM chart label, bodyweight trend, plate totals
   ("closest is ..."), the plate sheet total, the outbox review, the training
   max, History, Record, the Train targets and every coach-visible string the
   PWA builds (`coachContext.ts`). A plate LABEL in its own unit is a real plate
   and stays exact (1.25, 2.5, 45); a plate from the other unit is converted.
5. **Bodyweight**: a typed value round-trips (`toStoredKg`, unchanged); a
   converted one follows rule 2.
- **A cross-unit draft after a unit switch** (typed 225 lb, switched to kg)
  now quotes 102.1 kg, not 102.06. The write is unchanged: the typed 225 lb
  logs, and the row reads back as the same 102.1 kg, so the dock and the log
  agree (this closes the "unresolved" note in the load-integrity audit).
- **Deliberately left raw**: the OutboxSheet repair-review lines that quote a
  failed set's stored `load_kg` kg total (the exact value the server keeps is
  the point of that dialog) and the plan-table summary in MCP `upsert_program`
  for a number the coach typed.
- **Coach and MCP.** The coach prompt tells the model to quote converted loads
  at one decimal, typed loads exactly, and to propose a load the lifter can put
  on the bar (nearest 5 lb / 2.5 kg). MCP `upsert_program` derived per-side
  figures go through `humanKg`.
- **Tests.** `pwa/src/lib/displayLoad.test.ts` (both grids, both units, every
  conversion: converted strings match `^\d+(\.\d)?$`, typed ones reproduce
  exactly, never "x.0"); render sweeps in `Session.focus.test.tsx` (dock, LAST
  SET, last time, plate sheet, List ledger), `History.decimals.test.tsx`
  (Record list and detail), `End.test.tsx`, `TrainHome.test.tsx`; Deno tests for
  `humanKg` and the coach prompt. The live gate's display check was updated for
  rule 3 (see `pwa/e2e/live-load-sync.mjs`).

## 2026-10-01 Audit remediation: database

Ids refer to `docs/audits/2026-10-01-repository-audit.md`; the plan is
`docs/superpowers/archive/plans/2026-10-01-audit-remediation.md`. Migrations
`20261002000000` and `20261002010000`.

- **History triggers are SECURITY DEFINER** (DB-1, DB-2).
  `refuse_rewriting_used_training_max` and `refuse_orphaning_logged_sets` run as
  definer with a pinned `search_path` and execute revoked. The `auth.users`
  existence check is the cascade detector, and an invoker cannot read
  `auth.users`, which is why same-day TM corrections failed with "permission
  denied for table users". Chosen over `pg_trigger_depth() > 1`, which would
  also let a service-role hard delete of a dated planned day cascade past the
  guard.
- **No SECURITY DEFINER function in `public` is client-callable** (DB-3, DB-4,
  DB-13). `validate-db` asserts it with an empty allowlist. Adding to the
  allowlist needs a decision entry.
- **A set with reps 0 is not a working set** in count views (DB-6, DB-7). The
  filter is on `reps`, never on `tracking`. `rep_outcome` is null (undefined),
  not 'missed', for done and time prescriptions, because a tick or a hold has
  no rep target to miss.
- **`v_adherence` buckets by `app_tz(s.user_id)` again** (DB-5, DB-11). A later
  migration had re-created it from a stale copy. A view rewrite starts from
  `pg_get_viewdef` of the replayed chain, never from an old migration's text.

## 2026-10-01 Audit remediation: MCP server

- **Plan-lock and TM-history refusals reach the model as ToolErrors** (MCP-2,
  MCP-3). `dbRefusal` in `lib/errors.ts` builds them from the database's own
  message and hint for 55000, 23001 and 23514. No pre-checks: the database stays
  the authority, so the tool cannot disagree with the trigger.
- **Long id lists are chunked** (about 100 per request, `lib/chunk.ts`) and long
  reads paged past PostgREST's 1000-row cap (MCP-4, MCP-13).
- **"Last time" for repeat and similar-day lookups is the newest session with at
  least one live set** (MCP-8).
- **`add_exercise` never confirms that an id exists in the global namespace**
  (MCP-11). Non-Latin names need an explicit id; accents fold to ASCII.
- **Prescriptions with `tracking = 'time'` carry no duration** (MCP-10). Seconds
  are logged per set.
- **`get_bodyweight` from/to are local calendar days** converted to UTC instants
  (MCP-12). `search_exercises` and `resolve_exercises` rank first and cut second
  (MCP-6).
- **Shared-row writes** (MCP-1, MCP-17). `update_exercise` stamps `updated_by`,
  and the destructive and shared-row tools refuse ephemeral (coach) tokens in
  code, not only at the connector. Whether any account may edit shared seeded
  rows is still OPEN and is Colt's decision.

## 2026-10-01 Audit remediation: edge functions and infrastructure

- **push-alerts runs with the gateway's `verify_jwt` off** (INFRA-1, EDGE-1,
  EDGE-12). The gateway check never protected the user routes, since the public
  anon key passes it. Every user route authenticates through `auth.getUser` and
  `/sweep` checks `x-sweep-secret`. With the gateway check on, the pg_cron sweep
  (no Authorization header) was rejected before the function ran. Deployed with
  `--no-verify-jwt`, and `supabase/config.toml` says the same. Successful sends
  now stamp `sent_at`.
- **The deploy workflow's `supabase` job also runs on pwa-only pushes** (INFRA-2),
  so a client never publishes ahead of an unapplied migration.
- **`check-pwa-env` requires `role=anon` in the JWT or an `sb_publishable_` key**
  (INFRA-3).
- **Endurance sync** (EDGE-4, EDGE-5, EDGE-2). Re-reading an upstream activity
  refreshes measurements but never `name`. Poll windows are per provider.
  intervals.icu uses UTC `start_date`.
- **A coach turn that fails after generation began is metered by estimate** and
  counts toward the daily cap (EDGE-8). Its partial response is not stored, and
  replayed history strips old context blocks (EDGE-3).

## 2026-10-01 Audit remediation: PWA auth and cache

- **The boot answer, not `INITIAL_SESSION(null)`, owns the cold-start null**
  (CORE-1, NEW-CORE-1). After 3 s (250 ms offline) a stored session is drawn
  provisionally, as identity only. The real answer always overrides it.
- **`useAuth` renders only after the cache claim settles**, and claims are
  serialized (CORE-4).
- **Only an EMPTY answer from a request with no live stored token is
  distrusted** (CORE-2): served as "offline" from cache, never written.
- **Cache invalidation epochs are per key prefix** (CORE-3). An in-flight fetch
  never writes over a newer invalidation.
- **413, 414, 415 and 431 are dead `rejected` (no Retry); 405 is dead
  `unknown`** (CORE-6). The same bytes get the same answer.

## 2026-10-01 Audit remediation: PWA session

- **A group of three or more is a circuit** (UI-14). Rest waits for the whole
  round, and stations after the first record `rest_seconds_actual` null.
  Two-member non-reps groups are unchanged.
- **Finish with unlogged changes asks first**, with the same prompt as the Train
  exit (UI-20).
- **A TM change is announced on `plan:changed`**, with no page reload (PLAN-5).
  An open session keeps its start-time prescription snapshot.
- **Only a note still owed to the server keeps its local text** over a fresh
  server read (UI-21).
- **Timed sets: duration 1 to 7200 is enforced in the outbox admission gate**
  (SESS-3), matching the database check. `duration_seconds` is read back with
  every set (SESS-6, UI-16).
- **A failed session-set read with no cache disables LOG** (SESS-4, UI-19).

## 2026-10-01 Audit remediation: PWA plan and record

- **Copying a planned day goes through one column list and one row builder**
  (`lib/prescriptionCopy.ts`; PLAN-1, PLAN-2). Every row carries every key, for
  the bulk-insert reason in AGENTS.md.
- **Exports are the record, not just sets** (CORE-10, UI-04). CSV columns are
  appended, never reordered. Unreadable optional tables are named in
  `unavailable`. Paging is keyset.
- **"Queued" is not "accepted"** (UI-18). The discard and finish screens ask the
  queue (`discardOutcome`) before claiming success.
- **A failed uncached history read renders "couldn't load" with retry, never
  empty** (UI-15, PLAN-10, PLAN-11).
- **Program's week tally counts only shown days** (UI-08). Outside days are
  EARLIER or LATER. There is still no adherence ratio.
- **Plan editor** (UI-01, UI-03). Leaving with an open row saves it first, and a
  locked day says so up front.

## 2026-10-01 Audit remediation: accessibility

- **Steppers keep a stable accessible name** and carry the value through
  `aria-describedby` (UI-06). Only the top sheet is exposed to assistive tech
  (UI-11).

## 2026-10-03 Concurrent queue flush and note ordering

The queue uses Web Locks when available, with an expiring IndexedDB lease as
a fallback. Crash recovery can take over an expired lease while an older
HTTP request remains in flight, so client locking cannot determine which
editable note survives. An additive `set_notes` trigger compares immutable
client enqueue timestamps and refuses older or equal updates. The first
accepted value wins an equal timestamp tie. Same-database enqueues advance
a per-set clock by at least one millisecond; legacy queue rows retain their
original creation time when replayed. No set row is changed.

This follows the exercise-preference offline clock policy. A device clock
that is behind can lose to another device's newer timestamp. More than a day
in the future is refused, and nonfinite timestamps are refused. Clock skew
and deployed acceptance remain explicit limits. Session patches require
field-level ordering before PLATFORM-MULTI-FLUSH-RESURRECT is complete; a
whole-session timestamp could discard an independent Finish when a later
rating arrives first.

## 2026-10-03: Mutable session replay ordering

Each mutable session field carries its own immutable authored timestamp through
queue retries. `apply_session_patch` locks the caller-owned session and accepts
only strictly newer field stamps. Equal stamps preserve the first accepted
value. A delayed Finish can still land its end time, notes and bodyweight while
an older rating is ignored. Direct reconciliation preserves the original open
or not-ended precondition. Legacy queued patches use their original enqueue time.

The function is an ordinary invoker, with pinned search path and owner RLS, not
a public definer function. Clock skew can affect the newer-time policy; timestamps
more than one day ahead are refused. Deploy both additive ordering migrations
before the client. Local migration replay and the disposable demo passed; live
PostgREST, multiple real contexts and phone acceptance remain pending.

## 2026-10-04: Exercise audit attribution follows the authenticated caller

BE-108 exposed that a direct authenticated edit could supply another UUID as
`updated_by`. The additive audit trigger now always uses `auth.uid()` when
present. Only a service-role edit with no live authenticated identity may
explicitly name its MCP token owner. An omitted service actor clears attribution;
it does not inherit a prior editor. Metadata-only writes preserve the old audit
fields. Audit metadata remains independent of exercise ownership and policies.

The ordinary-invoker trigger uses a service-only UPDATE OF marker, cleared per
row, to distinguish an explicit repeated actor from an omitted actor. Full local
migration replay passes; hosted migration and disposable write acceptance remain
pending.

## 2026-10-04: Bound a submitted program before any database work

BE-024 establishes an operational write contract: one submitted program may
contain at most 366 workouts, 100 prescriptions per workout, and 10,000
prescriptions total. Every nested count is validated before reads or writes.
The limits bound bulk mutation and rollback work separately from the existing
24 MiB transport limit. They apply to one payload, not stored programs.
`get_program` continues reading larger existing plans in pages; its 130-day,
1,040-prescription regression remains green. No plan was changed or deleted.

## 2026-10-04: Bound memory responses without discarding constraints

BE-039 uses live pages of up to 200 rows for `get_memory`, with explicit next
offset and page-end coverage. Only a first page reaching the end can claim full
read coverage. The PWA reads 40 facts plus one sentinel per kind and keeps its
standing-memory context within 12,000 characters. Injury and constraint facts
come first; omitted coverage tells the coach to page remaining memory and confirm
relevant current constraints before advice. Failed or unauthenticated empty reads
remain unknown. These limits bound reads and model context, not stored memory.
Offset paging does not freeze concurrent edits. No retention or deletion policy
was introduced.

## 2026-10-04: Keep queued check-ins visible in the History grid

RECORD-CHECKIN-GRID derives the provisional energy display from the same
owner-filtered, UUID-deduplicated raw server and pending rows used by its day
counts and details. The PWA calendar uses the device's local day, so this
presentation also uses the device's time buckets and says so visibly. SQL
`v_checkin_buckets` remains the account-local coach metric authority. No derived
value is stored or supplied as a replacement coach metric. Failed queue inspection
is unknown with Retry, rather than a claim that there are no check-ins.

## 2026-10-04: Clean closed-session drafts while retaining recovery evidence

PLATFORM-SESSION-CACHE-RETENTION removes unused session drafts and applies local
Finish summary, bodyweight and done-marker changes in one IndexedDB transaction.
The transaction validates the captured owner transition fence and exact active
pointer. Cleanup cannot erase a replacement session. Local sets and completeness
receipts, correction links, declined rating, Finish operation and pending writes
remain available to their recovery readers. Persisted offline identity selects
local cache only. This is draft cleanup, not a global archive expiration policy.

## 2026-10-04: Refund only provably pre-generation coach setup

BE-051 separates reserved, generating and settled quota states. A mint failure
may release only the exact owner's still-reserved turn so its UUID can retry.
Only pre-generation reservations older than 15 minutes expire. The generating
marker lands before provider invocation. If its response is ambiguous, the route
sends no provider request and retains unknown spend conservatively. Legacy
reserved rows whose provider outcome is unknown become generating. No generating
or settled usage expires or receives a guessed refund. A failed prior-history
read remains unknown and stops the turn before reservation. Lifecycle RPCs are
ordinary invoker functions callable only by service_role.

## 2026-10-04: Terminal session guards preserve ordered Finish

Finished sessions cannot reopen or change their start timestamp. A changed nonnull end requires a newer end-field watermark, preserving a later offline Finish after automatic reconciliation completed the session first. Same-value Finish remains idempotent. Discarded start/timestamp facts stay fixed except the existing nested late-set restore clearing discard.

Completion and exclusion are separate facts: History intentionally discards a completed empty session, so both ended_at and discarded_at are allowed. The existing set-backed discard refusal remains unchanged.

This is a partial BE-123 boundary. Ordinary owner table grants also permit explicitly writing end plus a newer watermark; the invoker trigger cannot attest which invoker function issued an otherwise identical update. It does not claim RPC-only execution. A stronger privilege model remains a decision and must preserve ordered late Finish. No brittle query-text or caller-controlled marker is used as authorization.

## 2026-10-03: One-time operator correction of four logged sets (recorded 2026-12-06)

A lifter's four squat sets from 2026-09-30 were stored at the wrong loads, and
the old session could not be corrected through the PWA. With Colt's explicit
approval, an operator applied a single transaction on 2026-10-03 at 01:36:47
UTC. It was an exception to the rule that only the PWA writes `sets`,
`set_voids` and `set_notes`, not a new capability. It used the PWA's own
correction model: four replacement rows built with `buildSetLoad` plus four
voids, originals and their notes retained, inserts run as `authenticated` under
the owner's identity so owner RLS and the authored-load trigger still applied.
It updated or deleted no set, changed no policy or trigger, and added no
function. A read-only production check afterwards confirmed the four
replacements and that every other set, note, void, session and policy was
unchanged.

The procedure, scripts and private evidence live outside this public repo with
the operator. They must not be run again and the personal data must not be
committed here. Any future correction of history follows the same shape: owner
approval in writing, the PWA's void-plus-replacement model, a disposable
rehearsal first, and a read-only verification after.

## 2026-12-06: Native apps, adaptive training and Garmin (owner decisions)

Colt approved the direction in `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
and `2026-12-06-adaptive-training-design.md`. Linear: ST-83, ST-84, ST-93,
ST-95, ST-102, ST-106.

- **Native clients.** iPhone and Mac in SwiftUI on a local-first core: a
  durable on-device mutation log for writes, synced downloads, and Postgres
  as the authority.
  - No Apple Watch app; the athlete's Garmin is the wrist device.
  - The PWA is frozen to correctness fixes, its move onto mutations, and ST-65
    until native reaches parity.
- **Platforms.** iPhone and Mac only. The web shrinks later to sign-in, MCP
  OAuth consent, account and export. Revisit only if a non-Apple user appears.
- **Account deletion** (App Store 5.1.1(v)) deletes everything through the
  `auth.users` cascade, after offering an export. This is the one sanctioned
  removal of a training record, and it happens only at the owner's own request.
- **Garmin.**
  - **Source:** the Personal API is the default run source. Its FIT is
    byte-identical to the watch original (ST-104). USB from the Mac is the
    fallback.
  - **Where it runs:** a scheduled server function, with the key in Supabase
    Vault. Colt places the key there himself.
  - **Workouts to the watch:** over USB from the Mac until Training API access
    exists.
  - **The coach:** the owner's own Garmin data may reach it. Other athletes'
    data waits for Garmin's written OK.
- **intervals.icu is dropped** before its 2026-12-31 terms take effect.
- **The in-app coach may draft seasons and phase changes.** None takes effect
  until the athlete confirms it in the app, and a draft never supersedes the
  live plan. This revises "strategy is set at a desk".
- **Predicted finish times are allowed as labelled estimates.** This reverses
  the refusal in `endurance-research.md`. Each estimate:
  - shows its basis and a range;
  - is computed in SQL;
  - is never used as a gate or a target;
  - is withheld (and shown as "not estimable") where the evidence does not
    support one, for example 100 mile trail.
- **Build order.** The owner's season (100 km/100 mi plus half/5k, strength
  throughout) comes first, on the general season engine, so the same rules
  serve other athletes.
- **Strava is dropped.**
  - No Strava integration, and the existing Strava API adapter is retired.
  - Garmin's original files carry everything Strava's copy does and more.
  - The Strava API needs a paid developer subscription, and its data cannot
    reach the coach.
  - Runs from other devices, a Strava export included, come in through the
    generic FIT/GPX/TCX file import.

## 2026-12-06: Injury history is proposed from chat and confirmed by the athlete (ST-108)

Branch `feat/injury-history`. On 2026-12-06 the owner told the coach about a
knee problem and an Achilles and posterior tibial history. Nothing could record
it: an episode was only opened by a pain check-in, dated today.

- **One table, a confirmation state.** `symptom_episodes` gains `proposed_by`
  ('athlete' | 'coach'), `confirmed_at`, `dismissed_at` and `note`
  (`20261206020000`). A proposal is a row in the same table so that confirming
  it does not copy it: the confirmed episode is the one later check-ins file
  against. Existing rows were backfilled confirmed at `created_at`; a PWA insert
  is confirmed by the column default, as a user-authored program is.
- **A proposal is not a fact.** `v_injury_state` and `v_symptom_episode_state`
  filter `confirmed_at is not null`; proposals are read only through
  `v_injury_proposals`. `get_injuries` returns them under `pending_proposals`,
  never inside `injuries`.
- **Only the athlete confirms, structurally.** A trigger refuses a coach row
  inserted confirmed, and refuses confirming or dismissing unless `auth.uid()`
  is the owner, which the service-role MCP path never is. That is why
  `propose_injury_episode` is ON for the in-app coach: an injected instruction
  can make it propose, never make anything true. Confirmation is one-way; a
  dismissed proposal is kept and never edited; no delete policy is added.
- **Backdated and resolved.** onset and resolved_on are the athlete's dates; a
  resolved history lands with `closed_on` set, so it is 'closed' and never
  counts as current pain.
- **No PWA screen.** `pwa/src/lib/injuryProposals.ts` holds the read and the
  confirm/dismiss writes (direct PostgREST, online only, not the outbox: a
  queued "yes" replayed under another account would be the wrong person
  agreeing). The card is left for native.

## 2026-12-06: Valid time zones are a table, not a per-call catalog scan (ST-107)

`20261004010000` (BE-098) made `app_tz()` check each stored zone against
`pg_catalog.pg_timezone_names` on every call. That view enumerates the whole
tz database, and eleven views call `app_tz` per row. Once the migration reached
production on 2026-12-06, `v_weekly_summary` and `v_trend_digest` hit the
statement timeout on 413 sets, and MCP `get_trends` and `get_week_summary`
failed. PGlite on tiny data could not see the cost.

`20261206000000` keeps BE-098's guarantees (an invalid write is refused; a
legacy invalid value falls back, and nothing repairs it) but reads valid names
from `public.valid_time_zones`, filled once from `pg_timezone_names` and looked
up by primary key. The write trigger uses the same table, so read and write
accept one list. After a tz database upgrade an operator runs
`refresh_valid_time_zones()`, which no client role can execute. `validate-db`
now asserts that no function or view reads `pg_timezone_names`, and that 5,000
`app_tz` calls stay within a time budget.

The general lesson, carried into the native spec: every SQL view the app reads
needs a performance budget tested on production-shaped data.

## 2026-12-07: Prescription roles, trim proposals and non-e1RM benchmarks (ST-103 added scope)

Branch `feat/strength-roles-benchmarks`. Two pieces of real feedback: "short on
time, trim by priority" and "progress is more than e1RM" (isometric holds,
single-leg calf reps, hop tests).

**Role.** `prescriptions.role` (`20261207040000`) is `primary | accessory |
prehab | optional`, nullable, text with a CHECK. NULL means unspecified and is
never read as optional. It is not an enum because the plan RPCs read rows out
of JSON as text. The four plan-writing functions
(`replace_planned_workout_prescriptions`, `create_planned_workout_atomic`,
`write_program_atomic`, `repeat_planned_workout_atomic`) list their insert
columns, so they were re-created with `role` added and nothing else changed;
without that the column would have been silently dropped on every MCP and PWA
write. Every row builder emits `role` on every row (bulk-insert rule).

**Trim.** `proposeTrim` (`pwa/src/lib/trimSession.ts`, byte-identical copy in
`supabase/functions/mcp-server/lib/`) and MCP `suggest_trim` PROPOSE and never
write. Drop order: optional, then prehab, then accessory; latest in the day
first within a role. Primary and unspecified entries are never dropped. The
unit is the entry (ramp or superset); an entry takes its most protected row's
role. Minutes are an estimate from sets, rest and fixed work times returned as
`basis`. Prehab is droppable by default because that is the order asked for;
`keep_prehab` exists because for an injured lifter prehab may be the point of
the day. That default is a judgement call worth revisiting with real use.

**Benchmarks.** `v_strength_benchmarks` (`20261207040100`) and four filtered
views (`v_rep_capacity_at_load`, `v_hold_time_at_load`,
`v_unilateral_capacity_at_load`, `v_hop_test_capacity`) compare a baseline
session with later sessions at one FIXED load, like `v_strength_gate_inputs`.
Measured values and counts only, no RPE, `improved` NULL when nothing came
after. Unilateral is decided by the exercise name with the PWA's
`UNILATERAL_NAME` pattern, not by `load_entry`: `per_side` means a pair of
implements, which is bilateral. Sides are not modelled, so one set is one side
and left and right are not told apart. Hop tests are exercises whose library
`category` is `plyometrics`; a custom plyometric with no category is missed.
Timed carries count as `hold_time` because they are logged the same way.
`get_strength_status` returns them as `benchmarks`, alongside the e1RM gates.
## 2026-12-07: AGENTS.md is rules and pointers; prose rules become checks (ST-73, ST-74, ST-77)

AGENTS.md had grown to 1,177 lines and about 12,000 words, mixing each rule
with its rationale and incident history. With many agents about to work in
parallel on the native app and the training engine, a file that size is
skimmed, which defeats it. It is now about 360 lines: each invariant in one or
two sentences with a pointer to its reasoning. The reasoning moved, verbatim,
into `docs/rules/<topic>.md` (record, loads, live-session, plans, database,
exercises, offline, coach-and-mcp, endurance-and-wellbeing, conventions,
process). Every non-blank line of the old file can still be found in
AGENTS.md, `docs/README.md` or `docs/rules/`.

Docs have one entry point, `docs/README.md`. Plans and specs carry `status:`
front matter (active, done, superseded with `superseded_by`); 45 finished or
superseded files moved to `docs/superpowers/archive/` with links rewritten.
The dated production snapshot left `docs/deploy.md` (now a runbook only) for
the historical 2026-09-19 roadmap.

`scripts/check-invariants.mjs` (tested, in CI) enforces rules that only prose
enforced: applied migrations are never edited or deleted (diff against
`origin/main`, so the CI checkout fetches full history); no Edge Function
writes `sets`, `sessions`, `set_voids`, `set_notes` or `session_skips`; no
update or delete policy survives on an append-only table (`pw_delete_template`
is the one allowlisted delete); AGENTS.md stays under a word budget and names
only existing paths; plan/spec front matter matches its folder.
`validate-db.mjs` gains three generic schema checks: no view reads `sets` or
`activities` except their live views, every public view is `security_invoker`,
and no view exposes a ratio-shaped column.

The edge-write check found that the coach's memory extraction updates
`set_notes.memory_extracted_at` and `sessions.notes_memory_extracted_at`. That
is the deliberate, migration-documented read-marker design (20260917020000,
20261004091000), so it is now written down as the one exception: an update
whose keys are all extraction markers passes, and any other key in the same
payload fails. The word budget (3,600) is above the ticket's 1,500 to 2,500
target; the full invariant list did not fit that without dropping rules, and
cutting further is Colt's call.
## 2026-12-07: Mutations run as `app_mutator` in a non-public schema (ST-88, amends the definer rule)

Branch `feat/mutation-contract`. Native spec section 4, "The grants problem
and its fix". Migration `20261207010000`.

**The rule being amended.** No SECURITY DEFINER function in `public` is
callable by `anon` or `authenticated` (DB-13, empty allowlist). That rule
stands unchanged: `public` gains only `apply_mutation`, which is SECURITY
INVOKER. What is new is a second place definer functions may live, under
stricter conditions than `public` ever had.

**Why a definer at all.** M5 revokes table writes from `authenticated`, after
which an invoker mutation cannot write. The writer has to be some other role.

**The role.** `app_mutator` is NOLOGIN, not superuser, not BYPASSRLS, has no
CREATEROLE/CREATEDB/REPLICATION, and owns no table. RLS therefore applies
inside every mutation, against `auth.uid()` from the request's JWT, and every
existing trigger (authored load, plan locks, late-set restore, lifecycle and
history guards) fires as it does for a direct write. It owns every function in
the `mutations` schema; only `mutations.apply` is executable by
`authenticated`, so no write can skip the ledger.

- **Membership in `authenticated`** is how the policies written `to
  authenticated` apply to it and how it reaches `auth.uid()`. A migration run
  as `postgres` cannot grant privileges on Supabase's `auth` schema to a new
  role (Supabase KB, "Permission errors when granting custom roles access to
  the auth schema"); membership is the supported route. The cost is that it
  inherits everything `authenticated` may do, which is no more than the caller
  already could.
- **Direct table grants** on exactly the tables its mutations touch, so the M5
  revoke from `authenticated` does not disable them. `validate-db` pins the
  list; adding a table to it is a reviewed change.
- **The ledger insert policy is `to app_mutator`**, not to the owner as the
  spec sketched: a token holder who could insert a ledger row directly could
  make a mutation id read as accepted without its data ever landing.

**Results.** `accepted` and `rejected` are final and stored in
`client_mutations` in the same transaction as the data, so a replay returns
the first result. `retry` (transient SQLSTATEs, or a mutation's `MRTRY`, such
as a parent still in the client's queue) and `unsupported` (unknown name,
version outside the published range, registry row without a function) are
never stored, so the same mutation id can succeed later. A malformed envelope
is rejected without storing, since it may not carry a usable id. A mutation
id reused under a different name is refused and the stored result kept.

**Not changed here.** No grant is revoked and the PWA does not call mutations
yet; that is M2 step 5 and M5. Production risk to watch on deploy: the
migration needs `postgres` to create a role and grant it `authenticated`
membership, which is documented Supabase practice but untested here against
the hosted project.

## 2026-12-07: The PWA outbox writes through mutations (ST-88, M2 step 5)

Branch `feat/pwa-on-mutations`. Migrations `20261207070000` (args hash),
`20261207070100` (training-record catalogue), `20261207070200` (plan
wrappers). Plan for what is deliberately not done yet (M5 revoke, legacy
drain): `docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md`.

**Catalogue.** Queued: `log_set`, `void_set`, `set_set_note`, `skip_entries`,
`log_bodyweight`, `edit_bodyweight`, `delete_bodyweight`, `set_exercise_pref`,
`set_exercise_note`. Online: `apply_plan_edit`, `swap_day_order`,
`create_planned_workout`, each a wrapper that calls the existing locking
function with the caller's identity, never a second implementation. Same
pattern as the session lifecycle: strict args, `auth.uid()`, pinned
search_path, direct grants to `app_mutator` only for what each touches
(validate-db pins the list). The M5-readiness test now revokes
INSERT/UPDATE/DELETE on EVERY public table from `authenticated` and runs every
mutation.

**A reused mutation id with other args is refused.** `client_mutations`
stores `md5(args::text)` (jsonb normalises key order). Same id, same name,
other args: `rejected/mutation_id_reused`, not cached. Ledger rows from before
the column have no hash and replay on name alone. The PWA gives an item a new
id whenever its bytes change (prescription link dropped, load repair) or a
dead item is retried, because the server ledgered the refusal under the old one.

**Choices that differ from the direct path:**

- **A deleted prescription is dropped server-side.** `log_set` nulls a
  `prescription_id` the caller cannot see and says so
  (`prescription_dropped: true`), instead of the client's 23503 rewrite. The
  client rewrite stays for the fallback path.
- **The held void is enforced on the server too.** A correction's `void_set`
  carries `replacement_set_id`; the server refuses the void (`parent_missing`,
  never cached) until the replacement is there, and refuses a replacement at a
  different `set_index` or `performed_at` (`not_a_correction`). The client's
  queue order is unchanged. An atomic `correct_set` is deferred to the M5 plan.
- **`parent_missing` is dead and "blocked".** The queue replays in order, so a
  missing parent is dead, held for another account or never queued here; Retry
  re-runs it with a new id, as it does for a direct write's 23503.
- **A server fault is never a final refusal.** The dispatcher used to ledger
  every non-transient SQLSTATE as `rejected`, so a bug in a mutation function
  (an undefined column, an unsupported feature) became a permanent refusal
  the PWA showed with no Retry, and a fixed server would still have replayed
  it to the same id. `mutations.is_server_fault` (class 42 except 42501, 0A,
  38, 39, 2F, P0 except the P0001/P0002 that existing functions raise as
  refusals) is now answered `retry` with the SQLSTATE and never ledgered. The
  PWA reads a server-fault code, under `retry` or (from an older server)
  `rejected`, as dead, so it does not stall the writes behind it, and
  'unknown', so OutboxSheet offers Retry (`outbox.ts isServerFaultCode`). A
  failed ASSERT (P0004) cannot be caught in plpgsql; it surfaces as the RPC's
  own error and is read the same way.
- **`mutation_id_reused` is "blocked", not "rejected".** Nothing about the row
  is wrong; Retry gives it a fresh id and the row's client UUID keeps a write
  that already landed a no-op.
- **`prescription_dropped` reaches the listeners.** An accepted `log_set` that
  dropped its prescription is reported to `onSynced` and the synced listeners
  with `prescription_id: null`, as the direct path's fk-prescription rewrite
  was, so what the device believes landed matches the server.

**Kill switch.** Until M5 revokes the direct grants, deleting a mutation's
`mutation_versions` row turns it off server-side for every client: the
dispatcher answers `unsupported/unknown_mutation` (never ledgered) and the PWA
falls back to the direct write. Pending items go direct on the next flush;
dead retryable ones (server faults, `parent_missing`, `mutation_id_reused`)
go direct when the lifter taps Retry, under a fresh id; dead `rejected` ones
stay dead and exportable, by design. Runbook: `docs/deploy.md` "Rollback".
After M5 there is no direct path to fall back to, and a broken mutation is a
forward fix while its writes wait as retryable server faults.

**Transport, not outbox.** `mutationTransport.ts` turns each op into an
envelope (`mutationOps.ts`, a literal mapping, payload in, args out) and the
answer back into the `TransportError` the outbox already reads: a Postgres
class gets PostgREST's status (42501 -> 403, 23503/23505 -> 409, other 22/23
-> 400, a server fault -> 500), a named refusal gets 422. So `classify()`,
`deadKind()` (which learn only `mutation_id_reused` and the server-fault
classes, above), held voids,
per-user holding, 401 refresh and OutboxSheet are untouched, and a test pins
that a mutation's refusal and the direct write's refusal produce the same
OutboxSheet entry. `unsupported` and a missing `apply_mutation` (PGRST202)
fall back to the direct write, reported once per reason and table per page
load. That fallback is sent after the `apply_mutation` round trip, and a
direct write's `user_id` is the live session's `auth.uid()`, so it is made
only while the signed-in account is still the one the outbox sent the item as;
otherwise the transport answers retryable and the outbox keeps the item, held
for its owner (a weigh-in has no `user_id` in its payload, so this is what
stops an account switch mid-request from filing it under the new account).
Ops with no mutation yet (check-ins, symptoms, pain checks, prompts,
readiness, feedback) write directly.

**Flag.** `mutationsEnabled()`, default on; off for demo builds (the mock has
no `apply_mutation`), `VITE_PWA_MUTATIONS=off`, or localStorage
`strength-log.mutations = off` on one device. The live load-sync gate runs the
demo, so `scripts/replay-payloads.mjs` replays every captured op a second time
through `apply_mutation` (twice per id: the second must answer `replayed`)
and requires the same sets, sessions and notes as the direct pass.

**Not switched yet:** the PWA's online plan edits, reconciliation
complete/discard and bodyweight edit/delete still call their RPCs or tables
directly; the mutations exist and are tested. Moving them is Step 1 of the M5
plan.

## 2026-12-07: Session lifecycle mutations (ST-88, closes ST-26 server-side)

Migration `20261207010100`. `start_session`, `patch_session`, `finish_session`
and `discard_session` (v1, queued) are thin wrappers: the sessions insert and
`apply_session_patch` still do the work, so LWW, the BE-123 terminal guards,
the plan lock on start, discard-with-sets 23514 and late-set restore are the
same rules a direct write meets. Choices made here:

- **Arguments are strict.** An unknown key is `invalid_args`, never ignored.
  A newer client sending a field an older server silently drops is lost data;
  a refusal is visible. Version skew is handled by versions, not by leniency.
- **A start whose session id already exists for the caller is accepted**
  (`created: false`, `matches` reports whether it agrees). Sets can attach to
  that row, and rejecting it would kill every set queued behind the start.
  Another account's id is `session_id_taken`.
- **Another owner's or a missing planned day is `planned_workout_not_found`**,
  checked before the insert. Final, but named, so the client can offer to
  start the same session without the plan link rather than lose the workout.
- **A patch to a session the caller cannot see is `retry`/`parent_missing`**,
  never cached: the start may still be in the client's queue. The client turns
  it dead only when the start it depends on is dead.
- **Lifecycle fields have their own mutations.** `patch_session` takes only
  `session_rpe`, `bodyweight_kg` and `notes`; `ended_at` needs `finish_session`
  (preconditions `none` or `ended_at_null`), `discarded_at` needs
  `discard_session` (`none` or `open`). Each result reports per field whether
  this request's stamp is now `current` or was `superseded`, which is what the
  client's overlay needs.
- **M5 readiness is tested, not assumed.** validate-db revokes table writes on
  `sessions` and `sets` from `authenticated` inside a transaction and runs all
  four mutations successfully.

`pwa/src/lib/mutations.ts` is the typed client helper (envelope builder that
refuses `invalid_args` before queueing, result-to-queue-state mapping). It is
not called yet; the outbox moves onto it in M2 step 5 (done: see "The PWA
outbox writes through mutations" above).

## 2026-12-06: Garmin workouts over USB, first slice (ST-99)

Structured run workouts now reach the owner's Fenix 7 Pro Solar as FIT
workout files copied over USB, per the 2026-12-06 Garmin decisions above.

- **Where it lives:** `scripts/garmin-workouts/`, as a Node module plus a
  command-line tool. The native spec puts USB access in the Mac app (embedded
  libmtp), but no Mac target exists yet. The encoder (`fit-workout.mjs`) is
  pure and has no dependencies, so the Swift port is a translation. Delivery
  calls libmtp's command-line tools behind a small device interface, so the
  Mac app can swap in its embedded libmtp without changing the receipt logic.
- **Encoding is checked twice:** once by unit tests, and once by
  `check_fit_workout.py`, which decodes with fitdecode and computes the
  expected raw values from the JSON on its own. The constants (HR +100, power
  +1000, speed in mm/s, time in ms, distance in cm, repeat as duration_type 6)
  were confirmed against workout files Garmin Connect had already written to
  the same watch.
- **Interval steps are written as intensity `active` (0),** as Garmin Connect
  writes them, not the profile's `interval` (5).
- **The file's manufacturer is `development` (255),** not Garmin Connect's
  identity.
- **Receipt:** "Copied to your watch" is printed only after the new file is
  listed in `/GARMIN/Workouts`, its read-back is byte-identical, and the
  read-back decodes with every target. It is not "On your watch": that still
  needs the owner to look at Training > Workouts, or a completed run's
  `workout_step` messages.
- **Nothing on the watch is deleted, overwritten or renamed.** A name
  collision with different bytes is refused.
- **Power targets are refused** unless `--allow-power` is passed, until a
  per-device read-back test exists.
- **Verified 2026-12-06:** one pace workout (5x1 km at 4:10 to 4:20/km) and one
  HR workout (3x15 min at 135 to 145 bpm) were copied to the watch and read
  back byte-identical. The libmtp gotcha that surfaced (`mtp-sendfile` takes a
  folder, and exits 0 when it skips) is in the module's README.

## 2026-12-07: The Mac app shell reads through `AnalysisReads`; the read contract lives in StrengthUI's `StrengthReads` target (ST-91)

The spec (`2026-12-06-native-local-first-design.md` section 3) lists four
packages and puts the read side in `StrengthSync`. The iPhone v0 (draft PR #43)
defines its `StrengthSync` protocol, `Cached` and `StaleReason` inside a
package that also links supabase-swift and GRDB, and is not on main. The Mac
shell needs the same contract without those dependencies and without copying
the iPhone's protocol.

Decision: `native/StrengthUI` holds a Foundation-only `StrengthReads` target
with `Cached`, `StaleReason`, a `ReadCacheStore` protocol (the iPhone's GRDB
`ReadCache` already has its `put`/`get`) and the Mac's own `AnalysisReads`
protocol (history, lift trends, season, plan calendar), in the iPhone
protocol's shape: async, `Cached<T>?`, nil only when nothing was ever fetched,
offline kept apart from refused. `Cached` and `StaleReason` are the one overlap
with #43; the proposal is that #43 imports them from `StrengthReads` (identical
definitions, a mechanical change) and its `StrengthSync` protocol moves there
too, so both apps share one contract and the Supabase implementations stay in
`StrengthSync`. Until sign-in is shared, the Mac app runs on `FixtureReads` and
says so in its window. Garmin delivery is a `WorkoutDelivery` seam whose only
implementation says it is not built; `scripts/garmin-workouts/deliver.mjs`
stays the way to send a workout.

The Mac's calendar day uses the Mac's time zone until it reads the user's
`app_tz`; every function that turns an instant into a day takes the zone as an
argument, so that is a one-line change at the call site.
## 2026-12-07: E-B data foundation for Garmin data (ST-96, ST-109)

Built on the 2026-12-06 owner decisions (Garmin Personal API as the default
source; intervals.icu and Strava retired). Migrations `20261207020000` to
`20261207020400`; the edge function `endurance-sync` is rewritten.

- **One effort, one row, the best copy counts.** Each copy carries a
  `fidelity` (athlete's original FIT 40, Garmin API FIT 30, GPX/TCX 20, API
  summary 10). Dedup now matches the same `fit_file_id` from any source as well
  as the old cross-source two-minute window. A newcomer that ranks higher is
  promoted: the held row and its duplicates repoint to it. Laps and streams
  stay on the row whose file produced them, and only the canonical row gets a
  set. Clients cannot claim a fidelity (clamped to 0) or an origin.
- **Eligibility is the most restrictive copy.** `v_activity_model_eligibility`
  is `bool_and` over every copy's origin. This follows the brief rather than
  spec §3.3, which reads as "own upload is eligible". Today, a run whose Garmin
  API copy is ineligible stays withheld even after the athlete uploads the same
  file. The owner's own exception is a row in `data_origin_overrides`, written
  by the operator. It is never a migration literal, because this repository is
  public.
- **Canonical sport at ingest, raw kept.** `canonical_sport()` maps to
  run/trail_run/treadmill_run/track/walk/hike/strength/other, and `sport_raw`
  keeps the source's words. Cycling is ingested and stored as `other`;
  `v_weekly_endurance` now counts on-foot sports only.
- **Descent from altitude is a view, never a write.** `v_activity_descent`
  puts the source's descent beside one computed from the altitude stream (a
  5-sample moving average, `method = altitude_ma5_v1`). `activities.descent_m`
  stays the source's measurement.
- **Wellness is three numbers, never a score.** `wellness_daily` holds resting
  HR, overnight HRV and sleep seconds as Garmin reports them.
- **Scale weight goes through the bodyweight path.** `bodyweight_log` gains
  `origin`, `source_device` and `external_id`, and `v_bodyweight` stays the one
  read. A client may only write `manual` rows. Deleting an imported reading is
  allowed, and it comes back only if a later sync reads its day again: inside
  the two-day overlap each run re-reads, or during a backfill that covers it.
  Older deletions stay deleted.
- **The Garmin key stays in Vault.** `integration_vault_secret()` (definer,
  service role only, name-pinned) reads it. The 24-hour JWT is cached encrypted
  in `integration_tokens`, keyed to a fingerprint of the key.
  `integration_status` (owner-readable) records every run's outcome and the
  key's expiry, and `v_integration_health` flags failing, expired, expires
  within 30 days, and stale.
- **Scheduled pull.** pg_cron runs `run_endurance_sweep()` at minute 17 every
  hour. It POSTs `endurance-sync/sweep` with `x-sweep-secret` read from Vault.
  The function is deployed with `--no-verify-jwt`, like push-alerts. Missing
  Vault rows mean it does nothing.
- **MCP reads are policy-filtered.** `get_activities`, `get_activity` and
  `get_wellness` are new, and `get_bodyweight` now filters by origin.
  Withheld rows are counted, never described, and a "no" or null answer
  withholds. A database error is different: it fails the tool visibly rather
  than reading as "withheld". `v_trend_digest` (and so `get_trends` and the
  coach's TRENDS line) reads `v_bodyweight_model`, the model-eligible subset of
  `v_bodyweight`, so a Garmin scale reading reaches the coach only after an
  override clears `garmin_api`.
- **Owner annotations follow the effort, not the copy.** When a better copy
  is promoted, the held row's RPE (with its time), planned day, name and a
  corrected sport move to the new canonical row. What the owner already set
  wins; the newcomer only fills gaps. A later copy that matches a hidden
  duplicate (by file id or time) resolves to the group's canonical row, and an
  advisory lock per athlete serializes imports so two concurrent copies cannot
  both stay canonical.
- **Multi-sport FIT files are refused, not merged.** One session per activity
  until legs are split into separate activities; a triathlon file gets a clear
  rejection rather than a run's cadence conversion applied to a ride.
- **Imports are resumable.** `activities.details_written_at` is stamped after
  laps and streams land. A canonical row with a raw file and no stamp is
  completed by the next import of the same file (upload or Garmin poll).
  Wellness and weight keep their own progress in `integration_status`
  (`wellness_through`, `weight_through`), so a failed stage retries its own
  range.

## 2026-12-07: Every view has a performance budget on production-shaped data (ST-82, ST-107 follow-up)

ST-107 showed that validate-db's tiny fixtures cannot see a per-row cost.
`scripts/view-perf.mjs` seeds about three years of use in PGlite (two main
lifters in different zones, ~28,000 sets each, plus eight smaller users, with
plans, voids, notes, check-ins, symptoms, activities and coach usage). It then
times every public view twice: through RLS as `authenticated`, and as
`service_role` filtered on `user_id`, the MCP path. It also times the read
RPCs, the coach quota RPCs, a set insert, a prescription insert and MCP
`get_strength_status`'s own read. `node --test scripts/view-perf.test.mjs`
runs it in CI. The default budget is 500 ms. `BUDGETS` lists each object
allowed more, with its reason. The test also proves the harness catches
ST-107: with the old `app_tz()` put back, the probe breaks its budget.

The first run found two quadratic views, each now rewritten with the same
columns, types and rows. The test compares old and new row for row and checks
that the data reaches every branch.

- `v_checkin_buckets` (20261207052000): a correlated tags subquery re-read
  every check-in per bucket. One user's read went from 74 s to under 0.2 s.
- `v_strength_gate_inputs` and `v_strength_fatigue_flags` (20261207053000):
  correlated subqueries and self-joins over CTEs, per baseline. Gate inputs
  went from 1,033 s through RLS to 1.1 s. The MCP read went from 6.4 s to
  0.9 s.

Every input is now a running window over one stream per lift. Each CTE is
read once, so the service role's `user_id` filter reaches `v_live_sets`.

The views still over 500 ms are linear. Their budgets are about twice the
measured cost:

- `v_trend_digest`
- `v_weekly_summary`
- `v_weekly_fractional_sets`
- `v_weekly_volume`
- `v_adherence`
- the two strength views

Most of their cost is `app_tz()` once per set row (~13 µs in PGlite). Bucketing
once per user is the follow-up.

The Supabase performance advisor items from ST-82 were also cleared.

- 20261207050000 adds an index for each of the 34 unindexed foreign keys. Each
  index covers the key's columns in order, which is the lint's rule. Where an
  existing index already covers the key under another column order, both are
  kept, because this change is additive. Dropping the redundant ones is a
  separate decision.
- 20261207051000 rewrites 100 policies with `alter policy`, wrapping
  `auth.uid()` as `(select auth.uid())` so it runs once per statement.
  `scripts/advisor-lints.test.mjs` runs both lints against the replayed chain.
  It also rebuilds the chain without that migration and requires every policy
  to be identical apart from the wrapper: name, command, roles, mode and both
  expressions.

`pg_net` stays in `public`. Moving it means dropping and recreating the
extension (it does not support `alter extension ... set schema`). That
discards its queued requests and response table, needs privileges the
migration role may not hold on the hosted project, and would run unattended
on merge. `run_alert_sweep()` already calls `net.http_post` by its own
schema, and no client role can execute it. The advisor warning is accepted
here, not fixed.

## 2026-12-07: The guardrails engine lives in Postgres, tagged by evidence (ST-97)

Spec: `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`,
sections 5 to 7 and 17. Migrations 20261207060000 (catalogue and overrides),
20261207060100 (pure rules) and 20261207060200 (evaluation over data).

- **Where.** Every rule is a SQL function. The pure ones (`gr_*`) are
  IMMUTABLE and replayed from `vectors/server/guardrails.json`; the ones that read
  data are STABLE and SECURITY INVOKER, take `p_user`, filter by it, and
  refuse a signed-in caller asking about someone else (42501). Nothing is
  stored: baselines, gate counts and zones are computed on each call from
  `v_live_activities` and `v_live_sets`. Endurance stays optional: a strength
  athlete with no activities gets empty running answers, and no strength
  check reads an activity.
- **Tags decide who may move a threshold.** `guardrail_catalogue()` tags every
  rule STRONG, MODERATE or CONVENTION and gives each a precedence (1 safety, 2
  spike cap, 3 race protection, 4 key sessions, 5 separation, 6 defaults).
  Only CONVENTION parameters carry bounds, and a trigger on
  `guardrail_overrides` refuses any other override: a STRONG or MODERATE
  rule, an unknown parameter, a value out of bounds, or a value-less row (an
  override never switches a rule off). The model writes no overrides; the
  athlete does, in the app.
- **Spike cap.** By distance, 1.10 times the longest run in the previous 30
  days with the athlete's races excluded (Frandsen 2025, replacing a coaching
  blog in `docs/endurance-research.md`). The window is the `spike_cap`
  `window_days` parameter (30), used by the baseline and by
  `long_run_reached` alike. The duration twin and the +1 km / +10 min floor
  are CONVENTION. The floor is added to the baseline, so a run with no run
  in the window before it has a baseline of 0 and is allowed only up to the
  floor (1 km, 10 min): a first long run cannot satisfy `long_run_reached`
  unless the gate itself asks for no more than that.
- **Refusals.** `guardrail_check_season`, `guardrail_check_phase_change` and
  `guardrail_check_program` return verdicts; a block or refer refuses the MCP
  write with every reason. An engine that answers nothing fails the tool
  closed. Warnings ride along in the result. A program the athlete's human
  coach wrote (`authored_by: "human_coach"`) is warned, never refused: Claude
  records a coach's plan and does not rewrite it. drop_back is never held.
- **Programs carry no running**, so the program check is the race-week rule
  only: lower-body sets in the last days before an A race. The running
  checks (spike, ramp, quality, taper, ultra) run on the season draft.
- **Gates** report counts and measured changes (`N of M`), never a ratio.
  RPE never logged is `not_evaluable`, not a failure. `stage_completed` and
  `retest_not_regressed` are `not_evaluable` ("athlete confirms in app"): no
  data can ever pass them (nothing links a stage or a benchmark to a phase),
  and `waiting` would have refused every advance out of a c25k_stage phase
  for ever. The athlete's confirmation of the advance is the confirmation;
  reported pain during a stage still blocks. `key_session_done` with no
  `event_id` is `waiting`, not `not_evaluable`, so it cannot pass with
  nothing having happened. Ids inside `exit_gates` and `goals` JSON are looked up
  with the owner's id, so another athlete's event, exercise or phase
  resolves to nothing (validate-db proves each).
- **Inputs that no longer exist.** The morning readiness panel, and with it
  resting HR, was removed by 20260916000000_checkin_redesign. A 'sick'
  check-in tag asks about fever (warn); the resting-HR rule is kept as a pure
  function with no data behind it until something records resting HR.
  `pain_checks` do not record tissue, so running pain is held at the stricter
  non-tendon threshold (3/10). Cycle data and check-in energy, feeling and
  tags gate nothing, and no composite readiness score exists.

## 2026-12-07: Guardrails review: authorship is claimed, not proved; every rule has a call site (ST-97, PR #65)

- **`authored_by` is the model's word.** A parsed coach screenshot is the one
  case the spec downgrades (a warning, never a rewrite), but the server cannot
  tell a coach's program from Claude's, so a model could launder any refusal
  by saying `human_coach`. The downgrade stays and is made honest: the claim,
  the check time and every warning (each downgraded block carries
  `downgraded_from: "block"`) are stored WITH the program in
  `programs.guardrail_review` (migration 20261207060300; nullable jsonb, no
  default on purpose: NULL means nothing was reviewed, and a default would
  claim "reviewed, clean"; there is nothing for the bulk-insert rule to
  fill). `write_program_atomic` writes it with the program, and
  `record_program_guardrail_review` (service role only) merges it for
  `update_planned_workout` and `repeat_planned_workout`; merging keeps a
  `human_coach` claim once made. Claude-written programs land unconfirmed, and
  the in-app confirm card (`CoachDraftCard`) shows the warnings and, when the
  claim was `human_coach`, makes the athlete tick "This is the program my
  coach wrote" before Confirm: the athlete attests, not the model. The tool
  result returns the same warnings, the claimed `authored_by` and a note.
- **`repeat_planned_workout` takes the same program check** (and the same
  `authored_by`) on the copied rows, before the RPC. A heavy-leg copy two days
  before an A race is refused. The check also passes `set_type`, so warm-up
  sets are not counted as volume.
- **Every defined rule now has a call site.** `pain.lifting` (MODERATE) is
  applied by `guardrail_check_program` to lifting days in the next 7 days:
  over the threshold blocks, a worse next morning warns. Pain checks record
  no exercise, so the whole lifting day is held, not one lift. The concurrent
  rules apply in `guardrail_check_program` to heavy lower-body days (more than
  the maintenance floor of working sets) on a race day or within two days of
  any race, by the plan's lead: a race is a key run; a planned day has no time
  of day, so a race-day lift cannot be shown 3 h apart (blocked) and an
  adjacent day is taken as 12 h inside the window. They also apply in
  `guardrail_check_season` where a phase declares `lift_run_hours_apart` or
  `run_before_heavy_lower_hours` (with `run_kind`). `gr_spike_cap` is called
  for a phase's `first_long_run_km` / `first_long_run_min`. These are
  advisory until a planner places runs and lifts on days with times of day:
  the engine checks only what a draft declares or what the calendar already
  shows (races), never an inferred schedule.
- **Phase `rules` keys are a closed, typed set** (`phaseRulesSchema` in
  `tools/seasons.ts`, listed in the tool description): an unknown key or a
  string where a number belongs is a ToolError naming it, not a Postgres
  22P02.
- **Independence.** `guardrail_check_season` computes the running baseline and
  the novice comparison only when some phase is running or both; a
  strength-only draft returns `baseline: null` and reads no activities.
- **Smaller.** `e1rm_gain` reads `v_e1rm` (its `max_reps` is capped at 8,
  which is what the view holds) instead of an inline Epley copy;
  `long_run_reached` uses the `window_days` parameter instead of a hardcoded
  30. The guardrail vectors are server-only and live in `vectors/server/`:
  the PWA and native registries require a port for every top-level file.

## 2026-12-07: Courses, maps and PacePro to the Garmin over USB (ST-115)

Extends ST-99's USB delivery in `scripts/garmin-workouts/` for race planning.

**PacePro cannot be written over USB; the watch can make it from our course.**
- **What is on the watch.** The owner's Fenix 7 Pro keeps PacePro plans as
  `/GARMIN/PaceBands/<plan>_bandN.fit`. These are FIT file type 56 with
  messages 310 and 311. Neither is in the public FIT SDK profile (fitdecode
  reads them as unknown_310 and unknown_311), and Garmin publishes nothing
  about them. Read back, not modified:
  - message 310 holds the plan: name, goal time, distance, split length,
    split count, two strategy factors, and a reference that looks like the
    course;
  - message 311 holds each split: cumulative and split distance and time, and
    for course-based plans the split's start and end position and elevation.
- **What Garmin documents.**
  - Plans built in Garmin Connect reach the watch only through Connect sync.
  - The Fenix 7 manual's "Creating a PacePro Plan on Your Watch" makes a plan
    on the watch from any saved course, by goal pace or goal time, with
    Garmin's own elevation adjustment.
  - The Training API does not cover PacePro; the Courses API is a Connect
    partner API we do not have.
- **Decision.**
  - We do not write type-56 files. The format is reverse-engineered and
    unverified, and a malformed file in a folder we must never clean up is a
    risk for the owner's race day. Revisit only with the owner's explicit OK
    and a per-device test that the watch loads one and the plan matches.
  - The supported path is our course over USB, then PacePro created on the
    watch from it. That is four button presses, and Garmin's model does the
    elevation adjustment.
  - **The fallback carries our own plan, inside the course.**
    `course.mjs --goal-time H:MM:SS --split-points` computes elevation-adjusted
    splits. It puts a course point at each split start, named with the split's
    target pace (`K5 6:12`), which the watch announces on approach. The record
    times follow the same plan.
  - We chose course points over a pace-target workout keyed to the splits.
    They are tied to position, so they stay right however the athlete's
    watch distance drifts. They show on the map and elevation plot next to
    the aid stations. They need no second activity running alongside the
    course; whether the Fenix runs a workout and a course at once is
    unverified.
  - The cost of this choice is no live pace alert inside a split.
- **The split model** (`pace-plan.mjs`): even effort, using Minetti 2002's
  energy cost of running on a gradient (J Appl Physiol 93:1039). Each stretch
  is costed at no less than 0.8 of flat, because the curve alone would plan
  descents about 40% faster than flat.
  - Tag: WEAK for race pacing. It is treadmill data and ignores technical
    terrain, fatigue, aid stops and heat.
  - The 0.8 descent floor is a CONVENTION.
  - The plan is a draft to edit, never a gate.

**Courses.** GPX to FIT course (type 6), copied into `/GARMIN/Courses` with
the same receipt rules as workouts.
- The layout mirrors the course files Garmin Connect wrote to this watch:
  - course points before records;
  - `enhanced_altitude` (field 78), not `altitude`;
  - capabilities 3.
- Course points come from GPX waypoints (snapped to the route, refused beyond
  250 m) or a JSON list by distance. Names are cut to 15 characters, and the
  cut is reported.
- `check_fit_course.py` decodes with fitdecode and checks every record and
  course point against the encoder's manifest. It also checks the GPX itself,
  independently: positions, elevations, length within 0.5%, and that every
  waypoint is present.

**Maps.** The Fenix 7 Pro keeps its map tiles directly in `/GARMIN` as `.img`
files: 19 Garmin tiles, 12.7 GB, with 16.1 GB free of 28.9 GB on 2026-12-07.
`maps.mjs`:
- checks the IMG signature;
- checks free space against the map plus a 512 MB reserve;
- refuses a name that already exists (identical bytes report "already
  there");
- copies, then compares SHA-256 of a full read-back.

It downloads nothing. Where a third-party map should go and whether the watch
enables it are unverified until a real map is copied.

**Verified 2026-12-07 on the owner's Fenix 7 Pro Solar:**
- **Course.** "ST Double Dipsea" (23.45 km, +1257/-1256 m) was copied into
  `/GARMIN/Courses` and read back byte-identical, with 3,011 records and 26
  course points: the turnaround, two high points and 23 split points.
  - The route came from the owner's own Garmin course, decoded locally. It is
    not committed, being a personal route.
  - The repo example is a synthetic loop.
- **Maps, nothing written.**
  - The space read, the IMG signature and the collision path were exercised
    against the watch's own `gmaptz.img` (identical, so nothing was sent).
  - A dry run with a new name passed.
  - A space shortfall was refused before any device write.
- **The ST-99 workouts.** The watch had imported both, renaming them after
  the workout names with the bytes unchanged.

## 2026-12-07: Accelerated M4, a native iPhone app before the mutation contract (owner decision)

The owner wants a native iPhone app on TestFlight within about 7 to 10 days,
usable for real strength sessions, instead of after M2/M3 (about 6 weeks). So
the iPhone app (branch `claude/native-iphone-v0-b453d2`, `native/`) does not
wait for the server mutation contract or the sync-engine choice:

- **Writes go through the durable on-device mutation log of spec §4**
  (`native/Packages/Sources/StrengthStore`: GRDB, one file per account, WAL,
  `synchronous=FULL`, `completeUntilFirstUserAuthentication`), but its upload
  worker performs TODAY's PWA writes: the same tables and RPC
  (`sessions`/`sets`/`set_voids` upsert ignoring duplicates, `set_notes` merge,
  `apply_session_patch`), the same payload shapes with explicit nulls, client
  UUIDs, and the outbox's rules: strictly ordered, a correction's void held
  behind its replacement (and dead if the replacement is), `classify` vs
  `deadKind` ported unchanged, 23503-on-prescription strips the link and
  retries, a 401 whose refresh threw stays retryable, held (never dropped,
  never sent) when the live identity is not the log's owner or is unknown.
  Each write sits behind `MutationTransport`, so it flips to the server
  mutation functions one at a time as `feat/mutation-contract` lands; no
  screen changes when it does.
- **Reads are fetch-and-cache** behind the `StrengthSync` protocol (PostgREST
  reads into a per-account GRDB cache with an "as of" time; "offline" and
  "couldn't refresh" are told apart). The real sync engine replaces it.
- **Pure rules come from `native/StrengthCore`** when it lands. Until then a
  TEMPORARY `StrengthCoreShim` carries only what logging needs (`buildSetLoad`,
  `isAcceptedAuthoredLoad`, `formatLoad`/`convertedLoadValue`/`formatTyped`,
  `defaultLoadEntry`) and replays every shared vector for those functions
  unmodified. It is not a second port: when StrengthCore merges, call sites
  move to it and the shim is deleted.
- **Scope of the first build:** strength only. Email OTP sign-in, Today,
  Session (supersets, ramps, per-hand loads, kg/lb per session, optional RPE,
  receipts On this phone / Sending / Saved / Needs review / Held), Fix last
  (correction), rest as a Live Activity with `Text(timerInterval:)` and one
  local notification per rest, Finish, History, and a visible queue with
  Retry and Export. HealthKit, App Intents and the Mac app come later.

Accepted costs: until the mutation contract lands, the iPhone app has the PWA's
server-side guarantees and no more (no ledger, no `correct_set` atomicity on
the server; the void is ordered behind its replacement on the client, as the
PWA does). Session-local choices (unit, per-hand toggle, added exercises) live
in the account's log file, never in an account pref. Exercise prefs are not
read or written by this build, so a per-exercise load-entry override set in the
PWA does not reach it yet.

## 2026-12-07 Weekly continuity, activity annotations and race debriefs (ST-110, ST-111, ST-112)

Branch `feat/week-annotations-debriefs`; migrations `20261207100000`-`100200`.
Rules: `docs/rules/endurance-and-wellbeing.md` § Annotations, gear,
continuity and debriefs.

- **Annotations are their own tables, not columns on `activities`.** Spec
  section 12 says measurements come from the sync and annotations from the
  athlete. Separate rows keep the sync the only writer of `activities` and let
  a coach proposal exist without touching a fact. The existing owner-editable
  columns (`perceived_rpe`, `rpe_recorded_at`, `name`) stay where they are.
- **Coach-written annotations and debriefs are proposals** (the disruptions
  pattern, 2026-12-06): unconfirmed, invisible to fact views, confirmed or
  dismissed by the athlete's own session only. The two MCP writes
  (`propose_activity_annotation`, `propose_race_debrief`) are additive and
  stay ON for the in-app coach, like `record_disruption`.
- **A confirmed row is fixed; a revision supersedes.** One live row per
  activity or race, enforced by a partial unique index; the guard trigger
  supersedes the previous live row when a new one is confirmed. No deletes.
- **Weekly minimums are the athlete's alone and append-only.** The coach may
  suggest one in chat; the floor an athlete is judged against is never set for
  them. The earliest minimum also covers earlier weeks, so history is readable
  the day the athlete sets one.
- **Below-minimum reason = a confirmed disruption overlapping the week.** No
  new table: the one-tap reason is a backdated `disruptions` row, which the
  replanning already reads. A coach-proposed disruption does not excuse a week
  until confirmed. An excused week, and the current week until it ends, pause
  the streak; an unexplained short week breaks it. This is a judgement about
  what is fair to the athlete, not evidence; it is the easiest thing in the
  view to change.
- **Ramp warning: week-over-week run distance or time above +30%** (Nielsen
  2014, novices). A flag and the change in km and seconds, never a ratio
  column. Distance is NULL when a run in either week had no distance. Race
  weeks are not excluded from the baseline yet; the guardrails engine owns
  the spike cap and its race exclusion.
- **No PWA surface.** The PWA is frozen to fixes; the athlete-side writes are
  RLS-checked table writes the native app takes over as mutations
  (`annotate_activity`, `record_disruption`, and new `set_weekly_minimum`,
  `debrief_race`, `manage_gear` in the native catalogue).
- **`v_weekly_continuity` reads both halves.** EB-19 (strength views never read
  endurance tables) allowlists it: it is a read surface, and no strength view,
  trigger or write path reads it.

## 2026-12-07: Listening and adaptation loop (ST-100)

- **One proposal table, the ST-108 shape.** `adaptation_proposals` holds
  deloads, load and volume adjustments, detraining replans and illness or
  stress swaps. A coach row lands unconfirmed; a trigger refuses confirmation
  from anything but the owner's own session; the row is fixed once decided;
  there is no delete policy. An athlete can write one confirmed directly.
  Phase changes stay with the existing `propose_phase_change`.
- **Confirming records a decision, it does not edit the plan.** Applying a
  confirmed adaptation goes through `update_planned_workout` with the
  athlete's approval, as every other program change does. A proposal whose
  window has passed can only be dismissed.
- **Evidence is built by the server and frozen.** `get_adaptation_evidence`
  and the propose tools read owner-scoped views; the model never supplies
  evidence. The snapshot keeps items for the proposal's modality, is capped
  at 32 KB, and lists what could not be evaluated (no rated sessions means
  load is unknown, not low).
- **Guardrails are a seam, not built here.** `GuardrailEngine` in
  `mcp-server/lib/adaptation.ts` is the interface ST-97 implements;
  `pendingEngine` stamps `not_evaluated`. A `refused` verdict can never be
  stored (CHECK). The spec's deload band (volume -30 to -50%, intensity held,
  5 to 7 days) and the detraining table are reported as notes, never
  enforced, because they are CONVENTION and belong to ST-97.
- **Listening never forces tracking.** Session load is RPE x minutes or NULL;
  weekly counts carry `rated_sessions`. Check-in energy is compared only
  within its time-of-day bucket and only after 42 days of history, 3 recent
  and 14 baseline answers; otherwise `lower` is NULL. No composite score.
  Cycle data is not read at all.
- **One event ask a day, enforced where asks are chosen.** `v_event_ask_today`
  returns at most one ask and none if an event-driven prompt already went out
  today. `report_prompts` rows are never refused, since the PWA records skips.
- **Session load is two views, one per side.** `v_strength_session_load`
  reads sessions and `v_live_sets` only; `v_endurance_session_load` reads
  `v_live_activities` and is on the EB-19 allowlist. `v_weekly_session_load`
  and `v_training_gaps` are the places the two sides meet; strength views
  never read an endurance view. `over_4h_sessions` counts lifts whose clock
  ran past four hours (reported, never corrected) and rides on the weekly row
  and the evidence item. A proposal's evidence is capped at 60 items (the
  CHECK) as well as 28 KB, and `trimmed_items` counts both. A proposal may
  cite only a CONFIRMED disruption.
- **Deferred: the confirm/dismiss surface (`ST-100-CONFIRM`).** Nothing in
  the PWA, the coach or the MCP server can confirm or dismiss an adaptation
  proposal: a coach proposal lands unconfirmed, the trigger refuses anything
  but the owner's own session, and the owner's session today means direct
  PostgREST. The proposal tools and the coach context say so in plain words
  (a pending proposal is NOT in effect; confirming comes in a later app
  release) rather than send the lifter to a button that is not there. Built
  in the native app (a confirm/dismiss sheet over `v_adaptation_proposals`
  and `v_active_adaptations`, writing through `adaptation_proposals` as the
  owner); the PWA is frozen to fixes and does not grow it. Until it ships,
  proposals stay pending and nothing changes.
- **Deferred, named seams:** the resting-HR/HRV flag over `wellness_daily`
  (the table landed with PR #51; the flag is not built); arming `red_flag` and
  `stage_check`; delivery
  through push-alerts or native; extraction-driven proposals from coach
  memory.

## 2026-12-07: The owner's Garmin pull runs on the Mac mini (ST-96)

Garmin's Personal API refuses the owner's valid key from Supabase. The token
call returns HTTP 500 from the edge function and from the database's pg_net,
and 401 for a dummy key, so Garmin knows the key and refuses the caller. From
the owner's Mac mini the same key returns 200. The key in Vault and the one in
the Keychain have the same sha256. So Garmin blocks datacenter egress for
valid keys, and a server-side pull for this owner can only fail.

- **The Mac pulls, the cloud stores and validates.** The Mac runs
  endurance-sync's own `runGarmin` (`ingest.ts`), not a copy. The run is
  written against a `GarminTarget`. On the server that is the Store
  (`storeTarget`). On the Mac it is `remote_target.ts`: the key and the
  24-hour Garmin bearer come from the Mac's Keychain, and every database step
  goes through endurance-sync's `/mac` routes (`mac.ts`). Those routes are
  coarse. The Mac hands over a Garmin original FIT, a Garmin summary, or
  parsed wellness and weight values. The server parses the FIT itself, holds
  the summary with its own `summaryRow`, bounds-checks every wellness and
  weight value, sets `source`, `origin` and `fidelity` itself, and writes
  through the same `ingestParsed` and Store as a server pull. The endurance
  rules carry over unchanged: activities are written only by the sync, dedupe
  stays in SQL, NULL ascent means unknown, and scale weight goes to
  `bodyweight_log` with origin `garmin_api`.
- **Credential: a per-device ingest token, not the owner's Supabase
  session.** A refresh token on the Mac would carry everything the owner's
  account can do, including writing sets. The ingest token
  (`stgd_<64 hex>`, header `x-ingest-token`) does one thing: it writes this
  user's Garmin rows through `/mac`, and only while that connection's
  `pull_mode` is `mac`. `ingest_devices` stores only its sha256, with RLS on
  and no policies (service role only, the `push_config` pattern). Revoking
  sets `revoked_at`, so the row keeps the record of which device wrote.
  `scripts/garmin-mac/register.sh` makes the token locally, puts it in the
  Keychain through `security -i` on stdin, and sends Supabase only the hash,
  through `supabase db query --remote` as owner-setup step 6 does.
  The design has one Mac per owner. Registering, and `--revoke`, revoke
  every live Garmin device of that user, so a renamed Mac cannot leave an
  old token live. Every token also lapses after a year (`expires_at`,
  checked on each request). The Mac never holds the service-role key, a
  database password or a Supabase session. The pull's Deno process cannot
  read the checkout, where gitignored `.env` files hold server secrets.
  `supabase login` is project-admin, so the README says to `supabase logout`
  on the Mac mini once registration is done.
- **`integration_credentials.pull_mode`** is `server` by default and `mac`
  for this owner. The sweep (`garminUsers`) selects only `server`
  connections, and `/poll` and `/backfill` answer `mac_pull` without calling
  Garmin. A future user whose key works from Supabase keeps the cloud pull
  with no change.
- **Health stays honest.** The Mac's runs write `integration_status` through
  `/mac`, so `last_success_at`, `last_error` and the progress checkpoints are
  the Mac's. The server stamps `pulled_by = 'mac'` on those writes and never
  takes it from the client. `v_integration_health` gains `pulled_by`, so
  "stale" now reads as "the Mac has not pulled for a day". The view's other
  columns are unchanged.
- **Schedule:** a launchd LaunchAgent runs hourly at :07 and at load. launchd
  runs a missed calendar interval once on wake, which gives the at-wake run.
  It writes JSON lines to `~/Library/Logs/strength-tracker/garmin-pull.log`,
  holds a lock so the hourly run and a backfill never overlap, and runs with
  Deno permissions limited to Garmin's host, the project host and
  `/usr/bin/security`.
- **Backfill** runs the same `runGarmin` with larger limits (`RunLimits`):
  no 400-day floor, 300 downloads and 400 wellness days per pass, and weight
  fetched a year per call (`weightChunkDays`; the server still makes one
  call). It repeats until every stage's checkpoint is clear. Its start is
  the oldest activity Garmin lists unless `--since` says otherwise.

## 2026-12-07: The training picture: load lines, estimates, fuel prompt and screening (owner decisions)

Design: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`.
Evidence: `docs/research/2026-12-07-unified-load.md` and
`docs/research/2026-12-07-methods-evidence-fuelling.md`.

**The owner decided:**

1. **The load chart.**
   - It shows two EWMA lines of the athlete's own session-RPE × minutes,
     with the same maths as CTL and ATL (42 and 7 days).
   - They are labelled "6-week load" and "7-day load", never Fitness,
     Fatigue or Form.
   - Lifting and running are stacked by colour beneath them, with "this week
     vs your usual": the range of the prior 6 complete weeks, uncoupled from
     this week.
   - **Still refused:**
     - the TSB/Form number and its bands;
     - any acute:chronic ratio;
     - per-athlete Banister fitting.
   - The refusal list in `docs/endurance-research.md` is amended by a dated
     revision. Nothing in it is deleted.
2. **Unrated sessions** show as a hatched estimate.
   - The estimate is minutes × the athlete's median session RPE for that
     modality over 28 days, and needs at least 5 rated sessions.
   - "Vs usual" is hidden when fewer than 70% of sessions are rated.
   - `load_au` stays NULL when unrated. The estimate is a separate column,
     `load_au_est`, never written back and never summed into a printed real
     number.
   - The EWMA lines do include estimates, because a line over rated sessions
     only would read an unrated session as zero. They are drawn dashed where
     coverage is under 70%.
3. **Fuel prompt after runs of more than 90 minutes.**
   - Carbohydrate is one gram total, built by tapping athlete-defined
     presets, with an optional 0–3 gut-symptom tap.
   - g/h is derived from the run's duration. Blank means not reported.
   - This builds on ST-111's `activity_annotations.carbs_g`.
4. **Screening (REDs yes/no items).** The in-app coach may read the full
   answers.
   - Capture is opt-in. The menstrual and libido items have their own
     opt-in.
   - The answers are never summed, scored or stratified. A yes produces a
     referral to a sports physician, naming the item.
   - **The privacy cost is accepted, and the opt-in sheet states it:**
     - the answers go to the model provider on every coach turn;
     - a coach reply that mentions them is logged in `coach_usage` unless
       `COACH_LOG_CONTENT=off`.
   - Withdrawing stamps `withdrawn_at`, and every read excludes withdrawn
     rows. Whether withdrawal should hard-delete is an open question.

**Decided with them, in the spec:**

- **Classic view refused.** The "classic view" that relabels the lines with
  TrainingPeaks names is refused, because those names are Fitness and
  Fatigue. Garmin Training Status and load ratio are never displayed or given
  to the coach as a judgement.
- **Protein** is shown as a target (1.6–1.8 g/kg/day from `v_bodyweight`)
  and never captured, including the weekly tap the fuel research offered.
- **Fuel presets sync** through an owner table, `fuel_presets`. This is a
  second exception to "settings are device-local", after `ExercisePref`,
  because a race plan needs them on every device.
- **`athlete_training_prefs`** holds the athlete's one power source and the
  screening opt-ins server-side, because server views and the coach read
  them.
- **Evidence policy.**
  - `CONVENTION` keeps its code tag. It is called PRACTICE-ONLY in docs and
    "Common coaching practice, not tested in studies" to the athlete.
  - `PERSONAL` (at least 3 comparable exposures) is a basis on
    `guardrail_overrides`, never a catalogue tag. It may tune a CONVENTION
    default only.
  - A heuristic becomes a default only if it passes four tests: no evidence
    against it, low and reversible risk, two independent lineages, and
    plausible and cheap to check.
  - Conflicts resolve as follows: safety first, then NEGATIVE > STRONG >
    MODERATE > PERSONAL > CONVENTION > WEAK, and population match beats one
    tag level.
- **The model chooses, code decides what is allowed.**
  - `guardrail_allowed_actions` returns the closed list.
  - Progression arithmetic is a visible CONVENTION table. Its one change from
    the load research: all sets at `reps_max` with no RPE still progresses
    (double progression), because reaching the rep ceiling is a measurement,
    not an inference.
  - Every coach proposal stores the state-document hash, its version, the
    prompt version, the model id and the allowed actions.
  - Outcomes are evaluated on a check-back date into an append-only
    `adaptation_outcomes`, so the proposal row stays fixed.
- **The Z2/Z3 boundary** moves to a confirmed AeT HR. The built default is
  0.90 × LTHR (`gr_zones`), not the 85% the research text says.
- **Anchors** (CS, AeT, LTHR, CP) are proposed by a nightly job from
  candidate views, never changed silently. `confirm_zone_set` is OFF for the
  in-app coach.
- **The under-fuelling observation** fires on the count alone (at least 3 of
  the last 5 reported runs of 2 h or more under 30 g/h), at most once every
  6 weeks. The research's "performance drifting" condition is dropped: drift
  has no measure yet, and the observation never acts.

**Placeholders, pending the owner's coach:**
- progression steps: +2.5%, +1.25%, −5%;
- zone-change thresholds: CS 2.5%, HR 3 bpm;
- the 70% coverage cutoff;
- the estimate window;
- the usual-range weeks;
- gut-training steps: start 45 g/h, ±10;
- the under-fuelling cutoff.

Each is a CONVENTION catalogue row. Changing one is a migration and a new
entry here.

## 2026-12-08: native sync engine is (B), our own PostgREST pull (ST-87)

**Decision (owner):** the native apps download through our own pull. That is:
- a trigger-fed, compacted per-user change log with no row data;
- an `xid8` / `pg_snapshot_xmin` watermark, tombstones, and a resumable, paged, SECURITY INVOKER `sync.pull`;
- a deduplicated Realtime Broadcast ping.

PowerSync Sync Streams (A) is not adopted.

**Why (spike PR #55, server half, 28/28 tests):**
- **One read boundary.** RLS stays the only read boundary. A routing bug in (B) can leak at most a UUID; a stream-filter bug in (A) leaks whole rows.
- **No replication.** (B) needs no replication slot and no second datastore holding health data. (A) needs `max_slot_wal_keep_size`, and it serves stale data, then drops clients, after a lost slot.
- **Correct under concurrency.** With 8 concurrent writers holding transactions open, (B) missed 0 sets where a naive `seq` cursor missed 87–146.
- **Initial sync cost.** A 30k-set initial sync took 1.7–1.85 s and 2.1 MB gzip for (B), with a first usable screen in 221 ms, against 1.3 s and 4.2 MB for (A). The cost is acceptable.

**Carried into the build:**
- writes stay on `mutations.apply` (M2, live);
- the spike's `FOR UPDATE`-under-append-only-RLS finding (the `set_voids` primary key serves as the lock);
- the `grant authenticated … with inherit true` note for `app_mutator`.

The Swift client half was not run in the spike, so the production build verifies its client cost. If that cost proves high, this decision is revisited with numbers.

## 2026-12-08: the app is invite-only, not public and not for sale (ST-169)

**Decision (owner):** the native apps are for the owner, the second lifter and
a few people the owner invites. There is no App Store listing, no
subscription and no sale.

- **Distribution** is TestFlight. A build expires 90 days after upload, so a
  build is cut on a schedule whether or not anything changed (ST-190).
- **Sign-up is by invite.** Open sign-up is turned off in the dashboard and
  the clients stop creating accounts for unknown emails (ST-173).
- **Dropped:** App Store review work, including in-app account deletion
  (ST-171). An invited person who leaves is removed by the owner.
- **Kept:** anything that protects an invited person's data. RLS stays the
  boundary, the coach allowlist stays, invited people are told what the coach
  sends to Anthropic and who can read it (ST-172), and backups get a tested
  restore (ST-189).
- **Sync and PWA parity are in scope.** The bar is an excellent daily
  experience for a handful of people, so most of the PWA is ported and the
  apps sync without a refresh gesture (ST-167).

**Why:** the owner builds this to train on, and review, listing and billing
work would buy nothing for a handful of people. Revisit only if the audience changes.

## 2026-12-08: sync pull built; stream placement and retention (ST-136)

**What shipped (server half):** `supabase/migrations/20261208010000_sync_changelog.sql` and
`20261208010100_sync_pull.sql`, from the (B) spike. Client contract:
`docs/superpowers/specs/2026-12-08-sync-pull-contract.md`.

**Deviations from the spike and from native spec §6, and why:**
- **Capture is per statement with transition tables**, through a generated function per table, not
  a generic per-row trigger. A bulk statement then writes the log once. The capture's cost on the
  set and prescription insert paths has a budget in `scripts/view-perf.test.mjs`.
- **Composite keys are a JSON array of text**, not `|`-joined. A key value that contains the
  separator can no longer collide with another row's key.
- **`events`, `athlete_constraints`, `disruptions` and `phase_transitions` sync in `my_plan`.**
  Spec §6 put them in `my_endurance`. Both halves read them, and a strength-only client must be
  coherent without the endurance stream: the endurance half never becomes a dependency of the
  strength half.
- **Retention, which the spike left open:** live rows keep their entries forever, so a pull from
  `{}` is always complete. Tombstone entries are pruned after 90 days (`sync.prune`, `pg_cron`
  `sync-prune`). A cursor at or below the highest pruned transaction gets `reset: true` and
  re-syncs from scratch.
- **Every public table is classified**, in `sync.tables` or in `sync.never_sync` (with a reason).
  validate-db fails on a table that is in neither.
- **The concurrency proof runs in CI**, against a pinned `postgres:16` service container
  (`SYNC_PG_URL`), and fails under `CI=true` rather than skipping. Locally it starts a throwaway
  cluster from the machine's server binaries. PGlite has one backend and cannot show out-of-order
  commit.

**Audit fixes before merge (ST-164; `docs/audits/2026-12-08-full-audit/B-mac-sync.md` B-10 to
B-14):**
- **A ledger row is not proof on arrival (B-10).** Compaction moves a row's entry to the last
  transaction that touched it, so a `client_mutations` row can page before its data, and a separate
  `my_mutations` group can see a mutation its data group has not. The server cannot keep them
  together without giving up compaction. The contract states the client rule instead: pull
  `my_mutations` first, and drop an overlay only at the end of a round (one group) or a pass (ledger
  first, then every data group to `done`). The old "same page" sentence is gone. Writing that rule
  exposed one server gap, now closed: compaction stamped an entry with the LAST recorder's txid, so
  an older transaction rewriting a row moved its entry backward, possibly behind a running round's
  scan; that round could deliver a mutation's ledger row and finish without its data, even though it
  began after the mutation committed. Compaction now keeps `greatest(old, new)` txid, so entries
  only move forward; the watermark proof is unchanged (a recorder during a round still has txid >=
  the round's `nw`). A real-Postgres test reproduces the old failure.
- **The cursor carries a server epoch and a schema version (B-11).** The epoch digests the cluster's
  system identifier, its WAL timeline and a `sync.epoch` uuid; a mismatch answers `reset`. The
  identifier and timeline catch a new cluster and point-in-time recovery by themselves. A restore
  that keeps both (a disk snapshot, a dump into the same project) cannot be detected from inside the
  database, because the epoch row is restored with the data, so the restore runbook runs
  `sync.rebase`, which rebuilds the log in the current xids and starts a new epoch. The pull also
  resets a cursor whose xids the server has not issued, which catches an unrebased rewind until
  writes catch up; the test shows the silent stall after that, which is why the runbook step is
  required. Considered and not done: restarting the epoch on every server start
  (`pg_postmaster_start_time`), which would full-resync every device after routine restarts.
- **Schema versions are per stream, and their shape is enforced (B-11).** A column added with a
  default touches no row, so it writes no change entry. Each stream has a version in `sync.streams`
  (the cursor carries the sum over its streams, so a bump resets only groups that cover it) and a
  recorded shape digest. validate-db fails while a stream's shape differs from the recorded one, so a
  migration that changes a synced table must call `sync.stream_changed(stream, repull, reason)` and
  decide. This follows the classification rule: a decision the next migration cannot skip. The
  guard's first catch was on `main`: `20261208130000_evidence_policy` added
  `guardrail_overrides.basis` with a default. Deploy pushes with `--include-all`, so in production
  that migration applies before sync and needs no re-pull. On a fresh database it runs after, so
  `20261208135000_sync_shapes_after_main.sql`, dated after it, records `repull = false`. That date is
  outside the 20261208010200–010999 range this PR was given for new migrations: a decision has to
  run after the change it decides.
- **A first round is checked against retention too (B-12).** It used to be exempt (`w = 0`), so a
  first sync paused across the 90-day prune could keep a row whose tombstone was pruned. The cursor
  now records the horizon the round began under, and the round resets only if a later prune removed
  an entry at or above the round's start snapshot. This does not reset a first round over a routine
  daily prune of older tombstones, and cannot loop: a fresh `{}` never resets for retention.
- **An empty `p_streams` is refused (B-14)**, as is a null entry: it selected nothing, answered
  `done`, and a group that committed that cursor skipped its changes.
- **Capture cost is measured, not changed (B-13).** The PR records the local Postgres number; the
  hosted number (with `realtime.send`) can only be measured after deploy.

## 2026-12-08: Training-picture catalogue rows land as unconfirmed placeholders (ST-120, TP-1)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 8 and 10. Migration `20261208110000_training_picture_catalogue.sql`.
Branch `feat/tp1-catalogue-rows`.

**What landed.** `guardrail_catalogue()` is replaced. The 29 existing rules
are unchanged (jsonb-equal), and twelve CONVENTION rows are added in the
existing row shape (tag, precedence, domain, summary, source, params with
`default`, `min` and `max`):

| Row | Default | Bounds |
| --- | --- | --- |
| `load.coverage` | `min_rated_pct` 70 | 50–100 |
| `load.estimate` | `window_days` 28, `min_rated_sessions` 5 | 14–56, 3–10 |
| `load.usual` | `weeks` 6, `min_weeks` 3 | 4–12, 2–4 |
| `progression.add` | `lower_pct` 2.5, `upper_pct` 1.25 | 1.25–5, 0.5–2.5 |
| `progression.double`, `.hold`, `.unrated` | no parameters | not overridable |
| `progression.back_off` | `cut_pct` 5, `exposures` 2 | 2.5–10, 1–3 |
| `fuel.gut_training` | `start_g_per_h` 45, `step_g_per_h` 10 | 30–60, 5–15 |
| `fuel.under_fuelling` | `under_g_per_h` 30, `runs_under` 3, `of_last_runs` 5, `min_run_min` 120 | 20–60, 2–4, 4–8, 90–180 |
| `zones.change_threshold` | `cs_pct` 2.5, `hr_bpm` 3, `min_runs` 2 | 1–5, 2–6, 2–4 |
| `zones.aet_bands` | `z2_width_pct` 10 | 5–15 |

**Every number is a placeholder.** That covers defaults and bounds alike.
They wait for the owner's confirmation (Linear ST-181). The owner asked that
that review not block the build, so they land now, marked:
- each row's `source` starts `Unconfirmed placeholder (ST-181):`, and
  `get_guardrails` shows it to the athlete and the coach as it is;
- `scripts/guardrail-vectors.test.mjs` lists the twelve rows and fails if
  one loses its marker or is tagged anything but CONVENTION.

**Confirming or changing one** takes all of these, in one change:
- a new migration that replaces `guardrail_catalogue()`, starting from its
  live definition (`pg_get_functiondef` of the replayed chain);
- a new entry here;
- the matching `vectors/server/guardrails.json` cases.

The confirmed row drops the marker and leaves the test's list. Nothing here
is edited in place.

**Choices made while landing them:**
- **Precedence.** Every row is 6 (defaults) except `fuel.gut_training`, which
  shares `ultra.fuelling`'s 3. It is that rule's practice block before an A
  race, as `spike_cap.duration` shares the spike cap's precedence.
- **Bounds never contradict.** `guardrail_override_valid` checks one parameter
  at a time. So `load.usual.min_weeks` tops out at 4, where `weeks` starts, and
  `fuel.under_fuelling.runs_under` tops out at 4, where `of_last_runs` starts.
  No pair of overrides inside the bounds asks for more weeks or runs than the
  window holds.
- **Three progression rows have no parameters.** These are
  `progression.double`, `.hold` and `.unrated`, so no override can move them
  or switch them off. For `.unrated` that is the point: RPE nulls are
  permanent, and absence is never read as easy (AGENTS.md, RPE).
  `.double` takes `.add`'s step.
- **Only the numbers spec section 10 lists are parameters.** These stay in
  the summaries until the piece that computes them needs them:
  - the one-RPE margin of `progression.back_off`;
  - the last-3-runs median of `fuel.gut_training`;
  - the 6-week repeat of `fuel.under_fuelling`.
- **No `population` or `risk` fields yet.** Spec section 7's evidence fields
  are TP-13's (ST-132).

**Open for ST-181 and TP-7.** Spec section 5.3, like the load research
before it, sends "every rated set at or below target RPE" to
`progression.add` and "at target RPE" to `progression.hold`. At exactly
target RPE both match. The rows keep the spec's words. Which one wins is
for TP-7 to settle with the owner, not for a catalogue row to decide.

**Nothing reads the rows yet.** TP-2 (load), TP-6 (zones), TP-7
(progression) and TP-11 (fuel) read them through `guardrail_param`, so an
athlete's override reaches them with no change to the catalogue.

## 2026-12-08: the Mac Garmin pull's lock checks its holder (ST-142)

Audit finding D-6 (`docs/audits/2026-12-08-full-audit.md`). The ST-96 lock
went stale after 12 hours, had no heartbeat and ignored its PID. A first
backfill longer than 12 hours let the hourly run start beside it, and a crash
made pulls skip silently for up to 12 hours.

- **The rule** (`scripts/garmin-mac/lock.ts`; README, "One run at a time"): a
  dead or reused PID's lock is taken over at once. A live PID's lock is held
  whatever its age, unless its heartbeat (the mtime, refreshed every minute)
  is more than 10 minutes old and stays still through a further 2-minute
  wait. The wait covers a Mac waking from sleep, when a live backfill's mtime
  is as old as the sleep. Every skip and takeover is a log line.
- **Takeover is serialized** by an flock on a permanent guard file, so two
  runs never both take one dead lock. The kernel drops the flock with its
  process, so the guard cannot go stale.
- **The Deno permissions widen by two**, both for the lock: `/bin/ps`, to tell
  a live holder from a dead one (`Deno.kill(pid, 0)` needs unrestricted
  `--allow-run`), and `--allow-sys=hostname`, written into the lock. This
  supersedes the ST-96 entry's list. The process still cannot read the
  checkout.

## 2026-12-08: the in-app coach cannot forget or reword standing memory (ST-140)

**Decision:** `forget` and `update_memory` are off for the in-app coach at its
connector AND refuse ephemeral coach tokens in code (audit D-2). `remember`
stays on. Long-lived tokens (Claude Desktop, claude.ai) keep all three.

**Why:** every later answer reads `coach_memory`, and its injury and constraint
facts are what keep the coach from programming around a shoulder it has been
told about. The coach also reads untrusted screenshots and files, and the
exercise library's shared names. Text in any of them could ask for a fact to
be deleted or reworded, and an injury that drops off the list is one every
later answer forgets. That is the same harm as deleting a program, which was
already off for the coach.

**Both layers, not one.** Both fix shapes in the audit have the same effect on
legitimate paths, so the second layer costs nothing:
- The connector stops the model ever seeing the tools.
- The code refusal (`refuseIfEphemeral`, before any database call) holds if
  the connector config drifts. The connector silently ignores a misspelled
  name. `mcp-server/lib/coachSurface.test.ts` now fails on that, and on any
  destructive tool that is neither disabled for the coach nor listed in
  `COACH_REVIEWED_DESTRUCTIVE_TOOLS`. `forget` was on because nobody decided.

**Every memory path, traced:**
- *Post-turn extraction* (`memory-extract.ts`) writes through its own
  service-role client, insert and upsert only. Untouched.
- *Claude Desktop with a long-lived token*: `ephemeral` is `expires_at` set,
  so permanent tokens and OAuth grants still delete and reword (BE-094's
  acceptance is via MCP and still holds).
- *The lifter saying "forget that" in the coach*: lost as an in-place delete.
  This is the cost. A correction now lands additively: the prompt tells the
  coach to save it with `remember`, and the extraction pass records the
  lifter's own words beside the old fact (its duplicate check already lets
  "no longer clicks" land next to "clicks"). When two facts disagree the coach
  goes by the one that says what changed, and says which one it is going by
  when that relaxes an injury or constraint, so a forged `remember` is visible
  rather than silent.
- *A memory screen in the PWA or iPhone*: none exists. Owner RLS on
  `coach_memory` already allows update and delete, so one can be built without
  a schema change. Until then, deleting a stale fact needs a client with a
  long-lived token.

**Rejected:**
- *Gate on whether this turn has an attachment.* Injected text persists: a
  parse leaves coach notes in `planned_workouts.notes`, and a shared exercise
  name reaches every account. A turn with no upload can still carry it.
- *Let the extraction pass delete.* It reads only what the lifter typed, so it
  is the right provenance. But it reverses the recorded design that
  corrections land beside the fact they correct, and a small model reading
  "my shoulder feels better today" as "delete the injury" is the harm this
  change exists to prevent. It needs its own decision.
- *Turn `remember` off too.* It only adds a line, which cannot remove the fact
  beside it, and the lifter's in-chat correction now depends on it.

**Residual:** an injected `remember` can add a contradicting fact. It cannot
delete one, the coach says when it relaxes an injury, and the `<untrusted_files>`
rules still apply.

## 2026-12-08: Backups are an encrypted copy outside Supabase, restored by a drill; the personal export reads as the lifter (ST-189)

**Decision:** three layers, each for a different failure.

1. **Supabase's own backups,** for a bad write while the project still
   exists. The owner records the schedule, the retention and PITR in
   `docs/deploy.md`.
2. **A daily encrypted copy outside the account,** for losing the project
   or the account:
   - `scripts/backup/backup.mjs`, scheduled by launchd on the Mac mini;
   - restored by `restore.mjs`;
   - proven by `restore-drill.mjs`, which runs the same restore code into a
     fresh local stack.
3. **A personal export,** for a lifter's own copy:
   - server side, `public.export_catalogue()`, SECURITY INVOKER;
   - client side, a CLI that pages PostgREST and Storage with the lifter's
     own token.

**The copy:**

- **Encryption.** It is encrypted with age to public keys only. The
  identities stay off the machine taking backups.
- **Contents.** Roles, schema, every row (auth accounts and Storage
  metadata included), Storage policies, pg_cron jobs and every raw file.
- **Left out on purpose.** Vault, whose values are encrypted with the
  project's own key; sessions and refresh tokens, since a copy lives for
  months; and pg_net's queue, which would replay HTTP calls.
- **Procedure.** It mirrors `supabase db dump`, and fixes what the drill
  found that procedure loses or breaks: cron jobs, the `app_mutator`
  membership, Storage policies, and default privileges that re-grant `anon`.

**Why launchd on the Mac mini, not a GitHub Actions schedule:**

- **The repo is public.** A scheduled workflow would hold the production
  database URL and a service-level Storage key as Actions secrets. Any
  workflow change merged to `main` could read them.
- **Actions is unreliable here** (billing, dropped events; AGENTS.md,
  Operations). A backup that silently stops is worse than none, because it
  looks like one.
- **The copy must live outside the Supabase account.** From Actions it
  would need another cloud credential, or would land in GitHub artifacts,
  which expire.
- **The Mac mini is already set up for this.** It runs the owner's Garmin
  LaunchAgent, with secrets in the Keychain (2026-12-07). It is
  owner-controlled hardware, and launchd runs a missed night once on wake.

The cost: the Mac must stay on and logged in, and its health is a log line
the owner has to look at. A stale-backup alert is a follow-up.

**Why the export is an invoker function plus paging, not one call:**

- **A SECURITY DEFINER function returning the caller's rows** would bypass
  RLS. A missed filter would be a leak, and AGENTS.md forbids
  `anon`/`authenticated`-callable definers in `public`.
- **An Edge Function with the service role** would make the code, not RLS,
  the boundary.
- **One invoker function returning a single JSON document** would hit
  `authenticated`'s 8 s statement timeout for a lifter with years of sets
  (about 50,000 rows).
- **Instead,** the catalogue lists each table, its page key and its count.
  The CLI pages each table under RLS, then re-checks every count so an
  export taken mid-workout fails rather than lies.
- **Coverage is a test.** A new table with a `user_id` must be in the
  catalogue (a migration) or in `personal-export.test.mjs`'s `EXCLUDED`
  list with its reason.

**B-11** (ST-164, PR #86): a restore rewinds transaction ids. The runbook
runs `sync.rebase` before devices reconnect, and the drill runs it on every
restored copy once the function exists. The fix itself is ST-164's.

## 2026-12-08: a plan edit on the user's behalf carries confirm_change into the locked write (ST-191, #56)

**Decision:** `replace_planned_workout_prescriptions` takes the caller's
`p_confirm_change` (default false) and re-checks `programs.confirmed_at` under
a lock on the program row, taken before the day's (`20261208070000`). Parent
first, as `create_planned_workout_atomic`, `repeat_planned_workout_atomic` and
`write_program_atomic` already did. It returns the confirmed state it saw, so
`update_planned_workout` reports where the edit actually landed.

**Why:** `update_planned_workout` read `confirmed_at` at lookup and the
replacement never looked at the program. An edit admitted against a draft
could commit after a confirm (Claude Desktop's `confirm_program`, the ST-65
card) and change a live calendar without approval. A confirm is an UPDATE of
the program row, and an UPDATE's row lock conflicts with the edit's, so the
two now serialise: whichever commits second sees the other.

**Every path that changes a program's days, traced:**
- *On the user's behalf (service role):* the replacement (fixed here),
  repeat and phase append (already checked under `FOR UPDATE`). Also
  `create_planned_workout_atomic`, whose service-role branch had no decision
  to carry and no caller: it now refuses a confirmed target and the
  confirmed default plan. `delete_program` discards a draft only while it is
  still a draft, in the same UPDATE. Under-lock refusals reach the model as a
  "confirmed since you checked, ask and retry" ToolError, not a server error.
- *By the owner:* `apply_plan_edit[_with_delete]`, `swap_planned_workout_order`,
  the owner path of create, bare owner-RLS writes, and their `mutations.*`
  wrappers. They require `auth.uid()` to be the owner. The confirm-change rule
  stops Claude changing a plan the lifter did not approve, so an owner's own
  edit is its own approval. Unchanged.

**Lock mode:** `FOR SHARE` on the program, not `FOR UPDATE`. It conflicts
with a confirm, a discard and the `FOR UPDATE` that create/repeat/append take
(they compute `max(day_index) + 1`). It does not conflict with another edit's
`FOR SHARE` or with the `KEY SHARE` an insert's foreign key takes, so edits to
two days of one program still run side by side. Nothing locks a day and then
its program, so there is no deadlock order. `scripts/plan-confirm-race.test.mjs`
proves each interleaving on a throwaway Postgres (PGlite has one connection).

**Deploy window:** the signature changes (fifth argument, `void` to `jsonb`),
so the 4-argument function is dropped rather than left as an overload
PostgREST cannot choose between. The default is false, so until the
mcp-server redeploy lands after the migration, the old tool's edits to
CONFIRMED programs are refused. Draft edits keep working.

**Residual (not this change):** the ST-65 card checks the draft's revision
before its UPDATE, not under a lock. A Claude edit to the draft can still
commit between that check and the confirm, and the card then activates days
the lifter did not see. The edit landed on a draft, which needs no decision,
so #56's rule holds. Closing that needs a revision the confirm compares in the
same statement: GitHub #111.

## 2026-12-08: Evidence policy wiring (ST-132, TP-13)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
section 7 ("every rule in tool output and in `evidence` carries {tag,
source, population, risk}") and section 8 (`guardrail_overrides.basis`).
Migration `20261208130000_evidence_policy.sql`. Branch
`feat/tp13-evidence-policy`.

**What landed.**
- **Population and risk** for every guardrail rule, in an overlay function,
  `guardrail_catalogue_evidence()`, keyed like `guardrail_catalogue()`.
  `guardrail_evidence(rule)` joins the four; `guardrail_rules_evidence(rules)`
  answers several at once for the MCP server.
- **`risk` is a closed vocabulary**, the words of the CONVENTION admission
  test 2: `fitness` (low and reversible), `tissue`, `health`, `race`. It says
  what following the rule wrongly, or ignoring it, costs at worst.
- **`population`** says who the source studied, or starts "Not studied" for
  a practice-only rule (a test holds that such a rule is CONVENTION).
- **Every verdict** carries `evidence` (`gr_verdict`, appended after the rule
  function's own keys so no rule relabels itself). `get_guardrails` rules
  carry `population` and `risk` beside `tag` and `source`.
- **`guardrail_overrides.basis`**: `athlete_choice` (default, NOT NULL) or
  `personal_evidence`, CHECKed. Policies, the append-only guard and the
  CONVENTION-only override trigger are unchanged, so PERSONAL never overrides
  STRONG or MODERATE by construction. `v_active_guardrail_overrides` and
  `guardrail_effective` report it.
- **The MCP server passes the labels on and freezes them** where it writes a
  snapshot: guardrail summaries (`evidence` by rule) and refusal text, the
  program review on the confirm card, the phase-change snapshot, adaptation
  proposals (the rules their items cite), and `record_observation`, which
  takes `rules` and a PERSONAL basis (at least 3 exposures, CONVENTION rules
  only). The model never types a label: `evidence.rule_evidence`, `basis` and
  `exposures` are server-written keys.
- **The coach prompt** gives the plain-word label for each tag, claims
  research only for STRONG or MODERATE, names the lineage for PRACTICE-ONLY,
  and carries the conflict order.

**Why an overlay, not new catalogue fields.** Any change that adds a rule
replaces `guardrail_catalogue()` whole; TP-1 (#92) was doing so in parallel.
Two changes replacing one 41-row body would conflict on every rule. The
overlay changes only with this policy. Tests fail when a catalogue rule has
no overlay entry, so a new rule cannot ship unlabelled. The overlay already
labels TP-1's twelve rows; `scripts/guardrail-vectors.test.mjs` lists them as
awaiting the catalogue, and fails once they land so the list is deleted.

**The values are the repository's own reading of its research docs**
(`docs/endurance-research.md`, `docs/research/2026-12-07-*`), not new
research. Like a catalogue default, changing one is a migration and an entry
here.

**Not done here:**
- Exit gates (`exit_gate_catalogue()`) carry their own tag prose and no
  population or risk. They are evaluated under the `phase_gates` rule, which
  does carry evidence.
- The state document's `evidence` field (TP-8) and evidence ids (TP-9) build
  on this.
- Program reviews stored before this change hold warnings without `evidence`.
  A later identical warning is not de-duplicated against one of those, so it
  can appear twice on that program's confirm card.

**Rejected:**
- *A per-tag default population* ("recreational runners" for every running
  rule). It would state a population no source studied.
- *A nested `evidence` object on every `get_guardrails` rule.* It would
  repeat `tag` and `source` 41 times in an answer the coach already reads
  whole.
- *An FK from an override to the observation behind its personal evidence.*
  Section 8 asks for the basis column only. The observation is the evidence
  snapshot; linking the two can follow when the app shows it.

## 2026-12-08: a row may only name an exercise its writer can see (ST-137)

Audit 2026-12-08 C-1: `sets`, `prescriptions`, `training_maxes`,
`exercise_notes` and `session_skips` accepted another user's private custom
exercise, because their policies pinned only `user_id` and the foreign key
checks as the table owner. `20261208020000` closes it. Choices made:

- **Policies, not a trigger.** The `exists (select 1 from exercises e ...)`
  clause goes into the existing insert and update policies, the shape
  `goals`, `exercise_prefs`, `events` and `adaptation_proposals` already
  have, so there is one rule and RLS stays the boundary. A trigger could have
  checked only a changed `exercise_id`, but it would have been a second
  mechanism for the same rule.
- **The update arm is unconditional**, as on `goals_update`: an update of a
  row whose exercise its owner cannot see is refused even when
  `exercise_id` is unchanged. No legitimate row is in that state (unowned
  custom rows were repaired in 20260901010000), and such a row is already
  missing from the plan view.
- **No named refusal in `log_set_v1`.** The mutation runs under these
  policies, so it refuses with the policy's 42501, the code a direct write
  gets, and the outbox classifies both alike (dead, 'blocked'). A named
  MRREJ code would answer 422 ('rejected') on one path and 403 on the other.
  `set_exercise_note_v1` keeps its existing `exercise_not_found`.
- **The readers filter too.** Rows written before the fix still exist, so
  the MCP readers that label sets with exercise names
  (`get_recent_sessions`, `lastTimeFor`) go through `visibleExerciseNames`.
- A validate-db structural check fails on any `authenticated` insert or
  update policy, on a table with a foreign key to `exercises`, that lacks the
  clause.

## 2026-12-08: open coach proposals are capped per athlete in the database (ST-183)

Audit finding D-10 (`docs/audits/2026-12-08-full-audit/D-functions.md`).
`propose_season`, `propose_injury_episode` and `record_disruption` dedupe only
an exact repeat, so a coach steered by injected text could write proposals
without end, each a card the athlete dismisses by hand, none ever deleted.

**Decision:** a BEFORE INSERT trigger, `cap_open_proposals()`
(20261208080000), refuses a new PENDING row once the athlete has 5 season
drafts, 10 injury proposals or 10 disruption proposals waiting, with SQLSTATE
54000 and a message and hint written for the model. The tools pass that through
`dbRefusal`, so the coach is told how many are waiting and to ask the athlete
to confirm or dismiss some in the app. In the database, not the tools, because
the service role bypasses RLS and a tool-side count binds one writer only.

- **What counts:** confirmed_at and dismissed_at both null, which only a coach
  row can be (an athlete's own write is confirmed by writing it, so the app is
  never refused). A season draft counts only while it was drafted against the
  live plan: one made stale by a plan change can only be dismissed and must
  not block the next season.
- **The numbers:** drafts are immutable, so each revision in one conversation
  is a new draft; 5 covers a draft, an alternative and some revisions. An
  injury history told at once can name several episodes (ST-108 began with
  three in one message); 10 covers a full history and is still one screen of
  cards. Backdated disruptions follow the same reasoning.
- **Concurrency:** a transaction advisory lock per table and athlete, so two
  racing inserts cannot both pass at cap - 1.
- **Unchanged:** a coach proposal is still invisible to the fact views until
  confirmed, and an exact repeat is still answered with the existing row, at
  the cap too.

**Residual:** no client shows season or disruption proposals yet (native will),
so until then the cap is reached and stays reached; the coach says why, and
the owner can dismiss rows directly. Other coach-proposal tables
(`adaptation_proposals`, `phase_transitions`, annotation and debrief
proposals) have the same shape and are not capped here; the trigger can be
attached to them (#116).

## 2026-12-08: The Strength panel's reads: movement patterns, primary lifts, e1RM band (TP-3, ST-122)

**Decision:** the Strength panel (training-picture spec section 3.5) reads two
new `security_invoker` views and one immutable function, all in
`20261208120000_tp3_strength_panel_views.sql`. Nothing is stored.

- **`exercise_pattern(name, primary_muscles, category)`** is an IMMUTABLE SQL
  function of its arguments: name rules first (ordered, so "Leg Press" is a
  squat, "Pallof Press" is core and "Single Leg Calf Raise" is a calf raise),
  then the library category, then the first primary muscle. It is never a
  column and never per viewer (spec section 10 Q6). 102 hand-reviewed cases
  are in `vectors/server/exercise_pattern.json`, replayed by `validate-db`.
  The views are read by RPC and cache on native, so it is not ported.
- **`v_primary_lifts`**: one lift per pattern, at most four, filled squat,
  hinge, single_leg, calf, then push and pull by exposures; carry, core and
  other never take a slot. Pins (`goals`) are added without a slot. `chart`
  says what to draw: `e1rm`, `fixed_load` (with the benchmark kind and load,
  from `v_strength_benchmark_points`, so a set is classified once) or
  `no_data`.
- **`v_primary_lift_trend`**: per `e1rm` panel lift and local week, the best
  e1RM from `v_e1rm` with its set and session counts, rep PRs, a 3-point
  rolling median and a ±5% band. `status` compares the median with the median
  as of 4 weeks earlier: inside ±5% is `steady`, outside is `up` or `down`.

**Readings the spec left open, chosen here:**
- **"No roles anywhere"** is read as "no `role = 'primary'` prescription dated
  in the last 8 weeks". A lifter whose coach labelled an old block, or labels
  only accessories, still gets the most-trained fallback instead of an empty
  panel. "Dated in the last 8 weeks" is the lifter's own calendar, today
  included, future days excluded; templates are dateless and never count;
  discarded days and programs never count (`v_resolved_prescriptions`).
- **An exposure** is a session with a working set of the lift (a done tick
  is not one). For the fallback, candidates and their ranking use sessions
  with a 1–8 rep working set, which is the spec's "most trained in 1–8 rep
  working sets".
- **Status needs two full 3-point medians.** With fewer points the median is
  still drawn, with its count, and status is `not_enough_data`, spelled out.
  "4 weeks earlier" is the newest week at least 28 days before. The band is
  inclusive: exactly +5% is steady.
- **A rep PR** is a set with more reps than every earlier e1RM set of the lift
  at the same load. The first set at a load is never one.
- **Visibility is per row owner, not only per caller.** A candidate or pin
  counts only if its exercise is public or owned by the row's user
  (`exercise_owners`), in addition to RLS. So the service role (MCP) cannot
  show one lifter another lifter's private custom exercise, even through a
  row that points at one. ST-137 (20261208020000) now refuses such a row on
  new client writes, but it leaves existing rows alone and the service role
  bypasses RLS, so this read-side filter stays.

**Why:** the spec fixes the rules and the ±5% (1RM test-retest CV, STRONG);
these choices keep the panel from going empty on partial labelling, keep a
missing number spelled out, and keep the MCP path as strict as RLS.

**Revisit:** if the name rules misplace lifts in real use, make the pattern a
seed-generator column on `exercises` (spec Q6), never a per-user override.
Changing a vector's expected output is a behaviour change and needs an entry
here.

## 2026-12-08: Legs and feel views (TP-4, ST-123)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 3.1-3.3, 3.6, 5.2 and 8. Migration
`20261208150000_legs_and_feel_views.sql`. Branch `feat/tp4-legs-feel-views`.

**What landed.** Two `security_invoker` views, both on the EB-19 allowlist,
neither read by any strength view:
- `v_legs_weekly` (cross-side rollup): per local week, run volume, the long run
  against the spike cap in force on its day, ascent and descent against their
  usual range, and lower-body fractional hard sets per muscle (quadriceps,
  glutes, hamstrings, calves, adductors) from `v_weekly_fractional_sets`.
- `v_wellness_signals` (endurance): resting HR, HRV and sleep, each its own
  row: 7-day mean (n) against the athlete's 28-day band, mean +/- 0.5 SD (n).

**Choices made while building them:**
- **Unknown is counted, never summed.** Distance, ascent and descent are sums
  of the known values with `runs_without_*` beside them, so a week with an
  unknown is a floor. NULL when every run's value is unknown; 0 only when
  there were no runs at all.
- **The cap is the engine's.** The long run (non-event runs only, as
  `spike_cap.exclude_events` says) is held against `gr_spike_cap_allowed` over
  the longest non-event run in the window before its own day, in
  `guardrail_runs`' units, with the athlete's effective `spike_cap`,
  `spike_cap.duration` and `spike_cap.floor` parameters. validate-db shows it
  equals `guardrail_run_baseline` for the same day. Races are in the volume.
- **"Usual" is `load.usual`, reused.** Ascent and descent bands are min, median
  and max over the `load.usual.weeks` before, with the count beside them and no
  band under `min_weeks`. A week qualifies only when it had a run and every
  run's value is known: the analogue of `load.coverage`, since a floor week
  would drag the band down.
- **Two numbers come from the catalogue directly**, because a window frame
  offset must be a constant: `spike_cap.window_days` (MODERATE, so
  `guardrail_param` returns the default for everyone; validate-db fails if it
  ever becomes overridable) and `load.usual.weeks`' max bound (the widest
  window an override may ask for, narrowed per athlete at the top). Every
  other parameter goes through `guardrail_param`, asked only for rows the
  caller can see.
- **Runs only.** Walks and hikes are not counted, as in `v_weekly_continuity`.
  Raw running descent stands in for the weighted eccentric dose (spec 10.3).
- **Complete reads, with the origin carried.** Both views are the athlete's own
  reads (spec 3.6: Garmin values are shown, with attribution), as
  `v_weekly_continuity` and the annotation views are. A coach read withholds:
  `v_legs_weekly` carries `withheld_runs` (per effort, through
  `v_activity_model_eligibility`) and `basis_withheld_runs` (the earlier weeks
  its caps and bands rest on); `v_wellness_signals` is one row per item and
  origin, with `attribution` and `model_eligible`, so origins never share a
  mean. `v_weekly_session_load` stays the exception it was (eligible-only sums,
  because the listening loop read it directly); TP-2 and TP-5 decide whether the
  athlete-facing load line follows it.
- **Evaluable needs 6 weeks.** The 28-day band follows spec 3.6; a `position`
  ('below', 'within', 'above') needs 6 weeks of history (adaptive spec section
  9), 3 of the last 7 nights, 14 of the 28 before and a non-zero SD. The 0.5 SD
  is the spec's number, not a catalogue row, as for check-in energy.

**ST-100's seam is closed.** `get_adaptation_evidence` and the propose tools
read `v_wellness_signals`: model-eligible rows become evidence items, withheld
ones are counted in `not_evaluable`, and the section 9 flag (resting HR or HRV
outside its band AND a check-in energy bucket `lower`) becomes an evidence
item, `flag: 'wellness_and_energy'`, naming the signals that moved. It is a
suggestion, never a gate or a score.

**Left open:** `guardrail_safety` (ST-97) still passes a NULL resting HR to
`gr_illness`, so `illness.resting_hr` never fires. `v_wellness_signals` now has
`latest_value` and `baseline_mean` for it; wiring it is a separate change
(#132), because the verdict reaches the model and needs the same origin rule.

## 2026-12-08: a missing privilege inside a mutation is a server fault, never a ledgered refusal (ST-150)

Audit finding C-2 (`docs/audits/2026-12-08-full-audit/C-database.md`).
`mutations.is_server_fault` read the SQLSTATE alone and treated every 42501 as
"the policy judging the caller", so once M5 revokes `authenticated`'s writes, a
mutation path reaching a table `app_mutator` was never granted would be
ledgered `rejected/42501` and replayed that way to the same id after the grant
was fixed (probed: revoke, `void_set` rejected; re-grant; still rejected,
`replayed: true`).

**Decision:** `mutations.is_server_fault(sqlstate, message, context)`
(20261208030000) amends the 2026-12-07 "A server fault is never a final
refusal" entry. A 42501 is a verdict, ledgered as before, when its message says
`violates row-level security policy` or the innermost PG_EXCEPTION_CONTEXT line
is a PL/pgSQL `at RAISE` (our own refusals: "planned workout not found", "only
the athlete ..."). Every other 42501 is the engine refusing the server's own
code a privilege, answered `retry/42501` and never ledgered.

- **Verdicts are recognised, not faults:** the verdict side is RLS plus our own
  RAISEs, closed and owned here; the engine's privilege wording ("permission
  denied for ...", "must be owner of ...", "must be able to SET ROLE ...") is
  open and changes across majors. The audit's sketch (a `permission denied`
  prefix means fault) would ledger any wording it missed, the data-loss
  direction; this rule misreads only towards `retry`, where nothing is lost.
- **The PWA** reads `retry/42501` as the direct write reads the same missing
  grant (42501, 403): dead and 'blocked', Retry offered, the queue not stalled
  (`mutationTransport.ts`). `rejected/42501` is unchanged.
- **Unchanged:** ST-137's private-exercise refusal and the plan functions'
  42501s stay `rejected/42501`, ledgered; validate-db pins all three kinds on
  real mutation paths inside the M5-readiness simulation.

## 2026-12-08: the deploy runs the backend checks itself, before `db push` (ST-66)

Audit F-state (`docs/audits/2026-12-08-full-audit/F-state.md`): `deploy.yml`
never waited on `ci.yml`, so 12 of 30 `main` pushes with red CI deployed, and
the 2026-09 "Migrations apply from CI, in front of the client" entry rested on
"CI already runs the entire chain in PGlite before a merge", which had stopped
being true.

**Decision:** the `supabase` job in `deploy.yml` runs the deterministic backend
checks itself, after the secrets gate and before `supabase link`: the exercise
seed, `validate-db`, `check-selects`, `check-invariants` (base: the `main` head
the push replaced, else the first parent), `write-inventory --check`, and
`deno check` + `deno test` for each deployed function with `ci.yml`'s flags.
The first failure skips `db push`, every function deploy and Pages.
`check-deploy-contract.test.mjs` pins the order, the flags matching `ci.yml`,
and fail-closed (no `continue-on-error`, no `|| true`, no status function).

- **Still no wait on `ci.yml`:** a dropped or billing-blocked CI run must not
  hold a release, and view-perf's wall-clock budget, the Postgres-backed tests
  and the PWA suite stay out of the deploy (the PWA's tests already run in the
  Pages job before publish). One job, so ordering and `concurrency` are as
  before; npm and Deno caches keep it to a few minutes.
- **Found, not decided:** the Supabase GitHub integration also deploys on every
  push to `main`, applying migrations and deploying the `config.toml` functions
  (`mcp-server`, `push-alerts`, `endurance-sync`) with no checks, racing this
  workflow (evidence in `docs/deploy.md`, "Which path applies a migration").
  While it does, these checks gate `coach`, the PWA and `deploy.yml`'s own
  pushes, not the migration. Turning the integration's production deploy off
  so `deploy.yml` is the single gated path is the owner's call.

## 2026-12-08: Low database findings C-5 to C-7 (ST-185)

Audit findings C-5, C-6 and C-7 (`docs/audits/2026-12-08-full-audit/C-database.md`). Branch
`fix/aud-low-db`; migrations `20261208220000`, `20261208220100`.

**C-5, fixed: race debrief confirmations take the athlete lock.** One live confirmed debrief per
race (`idx_race_debriefs_live`). Two confirmations written at once each missed the other's
uncommitted row in their supersede, so the second failed the index with 23505, which the outbox
treats as final: a queued debrief would die though nothing about it was wrong. The fix is the one
`activity_annotations` already had: `guard_race_debrief` (its live definition, lock takes added)
takes `pg_advisory_xact_lock('race_debriefs:' || user_id)` before each supersede, and a BEFORE
STATEMENT trigger takes the same key for every athlete write, before any row lock, so every athlete
write orders the same way. The second confirmation now waits, sees the first and supersedes it; the
later write is live. The service role only proposes and takes no lock. Proof on a real server:
`scripts/plan-confirm-race.test.mjs` (same harness), where without the migration the concurrent
case fails with exactly that 23505; validate-db pins the trigger shape and the lock held to commit.

**C-6, fixed: the `client_mutations` ledger keeps 400 days.** `public.purge_client_mutations()`
(invoker, no client role or service role may call it, never shorter than 400 days) runs daily as the
pg_cron job `client-mutations-purge`, guarded like the other jobs.
- **No client bounds how long it may resend a write.** The PWA outbox holds an item until it is sent
  and answered (indefinitely when held for another identity; a dead item is retried under a new id)
  and the native mutation log never deletes a row and retries pending ones under the same id. So
  the window cannot be "longer than any outbox"; safety past it rests on the mutations. Every
  queued mutation is idempotent when run again: client UUIDs with `on conflict do nothing`, and
  last-write-wins stamps for every update. A resend whose ledger row was purged runs again, changes
  nothing, answers `accepted` with `replayed: false` and is ledgered afresh. It answers from
  today's state, which is the true answer. Lost past the window: `mutation_id_reused` detection for
  that id. The one table a resend can change is `bodyweight_log`, the only one with a delete: a
  resent `log_bodyweight` puts back a weigh-in deleted since (as the direct outbox insert always
  could), and `edit_bodyweight` is not stamped. No client queues the edit or the delete today.
  A future queued update mutation carries a field stamp.
- **Why 400 days:** more than a year of refusals to look back over (the ledger is the only
  server-side record of one); thirteen times the 30 days a device keeps ledger rows; longer than the
  90 days after which a device that has not synced resets anyway. It bounds the ledger, its live
  sync change entries and a device's initial `my_mutations` pull at about 11,000 rows per active
  lifter, instead of growing forever.
- **On a device a purge is a tombstone, and a tombstone is not an arrival.** It deletes the local
  ledger row only: it neither acks a mutation nor drops an overlay, and an overlay already dropped
  stays dropped. A device that never saw the row before it was purged keeps the overlay until its
  resend is ledgered afresh and that row arrives. The contract says so
  (`docs/superpowers/specs/2026-12-08-sync-pull-contract.md`, "Ledger rows and overlays"); native
  spec section 4's "last 30 days" stream is superseded by it. `scripts/sync-pull.test.mjs` runs
  both cases.

**C-7, kept as designed: a discarded duplicate copy still decides the effort's eligibility.**
`v_activity_model_eligibility` takes the most restrictive origin over every copy, discarded copies
included, and says so in its definition (20261207020100). That is right, so the view is unchanged:
- `discarded_at` is the athlete's to set. Excluding discarded copies would let the athlete clear a
  Garmin-withheld run by discarding its (already hidden) Garmin copy: a switch the subject can flip,
  over a third party's terms, which is exactly what `data_origin_overrides` refuses to be. The
  2026-12-07 E-B entry chose the most restrictive copy over spec section 3.3's "own upload is
  eligible"; the operator's per-athlete override is the only way to clear it.
- Discarding a hidden copy does not change where the effort's data came from, and withholding is
  the safe failure (a withheld run is counted, never described).
- A discarded row is not a matching candidate for new copies, and a copy the matcher never joined is
  not in the view at all; the view only reads copies already marked `duplicate_of` the canonical
  row. validate-db "ST-185 C-7" pins it; the view, its join and the view-perf budgets are untouched.

## 2026-12-08: The load views: estimates, daily and weekly rollups, the two lines, vs usual (TP-2, ST-121)

**Decision:** the load chart and the Today load line (training-picture spec
3.1 and 3.4) read `security_invoker` views in
`20261208140000_tp2_load_views.sql`. Nothing is stored.

- **`load_au_est`** is appended to `v_strength_session_load` and
  `v_endurance_session_load`, each on its own side, with `est_rpe` and
  `est_rated_sessions` (the count the median rests on). It is set only for an
  unrated session: minutes × the median session RPE of the athlete's rated
  sessions of that modality in the `load.estimate` window of local days
  before it, given `min_rated_sessions` of them. The window ends the day
  before, so an estimate does not move with today. `load_au` stays NULL.
  `v_weekly_session_load` gains `load_au_est` and `estimated_sessions`.
- **Cross-side rollups** `v_daily_session_load`, `v_load_trend` and
  `v_weekly_load_vs_usual`, all model-eligible efforts only (the basis of
  `v_weekly_session_load` since 20261207080200), so bars, band and lines
  agree. `withheld_sessions` counts the rest.
- **The lines** are the spec's recursion, computed as its closed form (one
  running window sum over a day grid), not a recursive CTE. Shown for 400
  days; the sum starts 126 days (3 × 42) earlier, from zero, so the oldest
  day shown is within about 5% of the full-history value and a 52-week chart
  does not open on a fake ramp. The spec's 400-day bound is a cost bound on
  the recursion: the grid and sums here are bounded to 526 days, and the
  daily rollup under them is read once over the athlete's history (a bound
  on `local_date` cannot use an index, and pushed into the session views it
  measured slower than one read).
  Per-modality parts (lift, run, other) sum to each line. The lines are never
  differenced, divided or banded, and no column is named for fitness,
  fatigue or form.
- **Coverage** is `rated × 100 >= load.coverage × (sessions + withheld)`,
  never output as a percentage. A withheld effort counts as a session whose
  load the reader cannot use, like an unrated one, so the coach never sees a
  band or a solid line over efforts it cannot see. A window with no session
  is met: its zeros are real.
- **Your usual** is min, median and max over the qualifying weeks among the
  `load.usual` weeks before each week, a week's value being the bar's full
  height (rated + estimated). A week with no session after the athlete's
  first is a real zero week and qualifies. Under `min_weeks` the band is
  NULL beside its count. The week is shown beside the band, never divided by
  it, and nothing grades it.
- **The estimate's median uses every rated effort of the modality**,
  withheld ones included: the RPE is the athlete's own tap, not the source's
  measurement. Which efforts' load reaches the coach is decided at the
  rollups.
- **EB-19 follows dependencies through views.** The direct check never saw a
  view that reads `v_endurance_session_load`; the allowlist now names
  `v_weekly_session_load` and `v_training_gaps` (the ST-100 meeting points)
  and the three TP-2 rollups, so a strength view that reads any of them
  fails.

**Residual:** the athlete's own chart reads the same model-eligible basis, so
for an athlete whose Garmin data is not cleared for the model (no
`data_origin_overrides` row) the Garmin-only runs are counted as withheld,
not drawn. That is the ST-100 basis, unchanged here; drawing them for the
athlete while hiding them from the coach would need a second, unfiltered
series.

## 2026-12-08: The Today verdict (TP-5, ST-124)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 3.1 (the precedence table and the five lines), 3.7, 7, 8 and 9.
Migration `20261208170000_tp5_today_verdict.sql`. Branch
`feat/tp5-today-verdict`.

**What landed.** Nothing stored, nothing SECURITY DEFINER:
- `training_picture_verdict(facts jsonb)`: the precedence table as a PURE
  function (immutable, reads no table). Facts in, one row and one sentence
  out. Replayed from `vectors/server/training_picture_verdict.json` by
  `scripts/guardrail-vectors.test.mjs`, so the native Today (TP-14) can be
  held to the same answers.
- `training_picture_today(uuid)`: an invoker read behind
  `guardrail_assert_caller`, granted to `authenticated` and `service_role`. It
  gathers the facts from the existing reads (`guardrail_safety`,
  `gr_detraining`, the proposal views, `evaluate_phase_gates`,
  `v_strength_fatigue_flags`), asks the pure function, and returns the verdict,
  the five lines (Today, Load, Legs, Strength, Feel), the season sub-line of the
  3.7 mockup and the list of what is not known.
- Not exposed to MCP: the spec gives TP-5 no tool. TP-8's `get_training_state`
  builds on it.

**The table as implemented.** The first matching row wins:

| # | Fires on | Sentence |
| --- | --- | --- |
| 1 | `guardrail_safety`: `red_flag.bone_stress`, outcome refer | Stop running: {flag}. See a clinician. |
| 2 | `reds.screen` refer (data); screening yes not acknowledged (TP-12) | Worth a word with a sports physician: {item}. |
| 3 | `illness.fever` block | Rest today: {symptom} since {day}. |
| 4 | `pain.other` / `pain.tendon` block (running); `pain.lifting` block or warn (lifting) | Hold {side}: {site} {nrs}/10 since {day}. |
| 5 | a logged gap of 15+ days on a side in play | Returning after {n} days off {side}: {action}. |
| 6 | a coach proposal waiting for the athlete | Decision waiting: {summary}. |
| 7 | `evaluate_phase_gates` ready, at least one gate passed, and a next phase | Ready to move to {next phase}. |
| 8 | `v_strength_fatigue_flags` on a lift trained in the last 8 weeks | Watch {lift}: {flag}. |
| 9 | otherwise | On plan. Nothing flagged. / On plan. One thing to watch: {item}. |

**Choices the spec left open, each the conservative reading:**
- **Rows 1-4 are the engine's verdicts, never re-judged.** They are
  classified by rule and outcome. The safety rules' own non-stopping outcomes
  are row 9 watch items, ahead of pain: the worsening sign (pain earlier in each
  run, `red_flag.bone_stress` warn), a 'sick' tick without a fever
  (`illness.fever` warn: "ask about fever"), and the easy days owed after a
  fever. "Stop running" or "Rest today" for those would say more than the rule
  does. `pain.lifting` warn (worse next morning) is row 4, as the spec's row
  says.
- **Either side's safety wins placement; the lead only breaks ties inside a
  row.** An endurance-led day with lifting pain over its rule reads "Hold
  lifting" ahead of the running side's waiting decision and ready phase
  (validate-db). Inside a row: 1 the newest flag; 4 block before warn, then the
  higher NRS, then the lead's side, then running; 5 the lead's side, then the
  longer gap, then running; 6 the oldest proposal; 7 the lead's track, then
  running, strength, both; 8 the Strength line's lift, then panel slot, then
  the newest; 9 safety watch items, then the higher NRS, then the newest. The
  block lead is the current phases' `block_lead` when they agree, else the
  plan's `lead`.
- **Row 2 without TP-12.** `screening_answers` does not exist yet, so row 2
  fires on the data-derived REDs items (`reds.screen` refer: recurrent bone
  stress). The pure function already takes screening answers as
  `facts.screening`; the read lists `screening` under `unknown` until TP-12.
- **Row 4's site and day are the reading the verdict quotes**: the most
  recent check at the verdict's NRS, of the kind `guardrail_safety` read. A
  site is named only from a CONFIRMED episode ("pain" otherwise); a coach's
  proposed episode is not a fact.
- **Row 5, "in play".** A gap is a return only on a side the athlete has
  committed to: a current phase on that track, or (lifting) a planned day today.
  Without either, a side the athlete does not train would read "Returning after
  300 days off running" for ever. The gap kind and action are `gr_detraining`'s,
  read as `guardrail_check_phase_change` reads them (a confirmed illness or
  injury overlapping the gap names it). Every live run counts, races included.
- **Row 6's set is the proposal cap's** (ST-183, #151): adaptations,
  phase changes and season drafts against the live plan, disruptions, injury
  episodes, post-run notes and race debriefs. A stale adaptation (its window
  over) is not waiting, as `v_adaptation_proposals` says. A coach's pending
  phase change is row 6 here, per the approved table; the native-focus draft
  (#106) puts a proposed advance on row 7, which would move it down one row
  once approved.
- **Row 7 is never "ready" on nothing.** `evaluate_phase_gates` calls a phase
  with no gates, or only athlete-confirmed (`not_evaluable`) gates, ready. Row
  7 also needs at least one gate measured as pass, and a next phase on that
  side to move to; the last phase stays quiet.
- **Row 8 is recent and carries no evidence object.** A flag on a lift not
  trained in the last 8 weeks (the Strength panel's window) is stale. Fatigue
  flags are CONVENTION in the adaptive spec (section 7, Bell 2023) but not a
  catalogue rule, so, as TP-13 reads them, they cite no rule; inventing a
  label here would be a second home for it. A catalogue row is a follow-up
  (#155).
- **No load is ever written into a sentence.** kg is converted client-side;
  a load rides in `params`. Days are rendered in English ("today",
  "yesterday", "Sat", "Nov 28"), with the ISO date in `params` so a client
  can render its own. An unknown day is left out of the sentence, never
  guessed.
- **The five lines.** Today: the planned lift days (`v_plan_workouts`) and the
  days since each side's last session; planned runs and Garmin delivery
  receipts (adaptive section 12) are not built, so `run_state` is `unknown`,
  never "none". Load: `v_weekly_load_vs_usual`'s current week, rated AU and
  estimate apart, the counts, the band only when coverage is met ("vs usual:
  not enough rated sessions" otherwise). Legs: this week's long run against
  `guardrail_run_baseline`'s next allowed run, descent against its usual band,
  unknown descent counted. Strength: today's first primary prescription when
  it is on the panel, else the panel's first slot, with
  `v_primary_lift_trend`'s newest week. Feel: energy in the current
  time-of-day bucket, mean (n), and open confirmed episodes with their worst
  NRS in 14 days and next-morning trend. Each line that states a rule carries
  `{rule, tag, source, population, risk}` (`guardrail_rules_evidence`).
- **Origins.** It is the athlete's complete read (Garmin values shown, with
  attribution), like `v_legs_weekly`, and carries what a coach read (TP-8)
  must withhold: the Legs line's `withheld_runs`, `basis_withheld_runs`,
  `baseline_withheld_runs`, `attribution` and `model_eligible`, and
  `model_eligible` on the verdict (false when row 5 or 7 rests on a run the
  model may not see). The engine itself judges every effort. The Load line
  follows TP-2's model-eligible basis, with `withheld_sessions` counted (the
  TP-2 residual above).
- **"On plan." is the spec's word** even for a lifter with no season and no
  program; row 9 is "otherwise", not a claim about a plan.
- **Every row's facts are read every time.** The verdict's `rows` then lists
  everything that matched (what the winner outranked), and the view-perf probe
  times the whole read whatever the winning row. Skipping the later rows once
  an earlier one matched would save the fatigue-flag read only on a flagged
  day, and leave that path untimed.

**Left open:**
- The native-focus draft (#106, X4) asks TP-5 to stay quiet after the athlete
  answers "Not yet" to a row-7 card that fires from gates alone. There is no
  place to record that answer without a schema change (an athlete-written
  dismissal, or a `report_prompts` kind), so it waits for that spec's approval
  (#156; done: see "Row 7 stays quiet after Not yet (#156)" below).
- Fatigue flags as a catalogue rule, so row 8 can carry evidence (#155; done:
  see "Fatigue flags are a catalogue rule (#155)" below).

## 2026-12-08: sign-up is pinned off in config.toml, and the auth push refuses to reopen it (#93)

**Problem:** `scripts/push-auth-config.sh` runs `supabase config push`, and
`supabase/config.toml` left `[auth] enable_signup` unset, so its CLI default
(`true`) applied. CLI 2.x pushed that default to the hosted project as
`disable_signup: false`, which reopened sign-up after the owner had closed it
(ST-169, ST-173).

**Decision:** pin `[auth] enable_signup = false` in the base config, so it
applies to every stack, local and hosted. The push also guards against
reopening it. Of the options in #93, this is (1) plus (3):
- **(2) rejected:** a `[remotes.<name>]` block pinning only the hosted project.
  It puts the project ref in the public config, and it fails open: if the block
  does not match the linked project, the base value (sign-up on) is pushed.
- **Local stacks now match production.** The one harness that used public
  sign-up, `receipts.mjs --local-signup`, now makes its throwaway user through
  the local admin API, as `pwa/e2e/phase2.spec.mjs` already did, and deletes it
  afterwards. The admin key comes from `supabase status` for this repo's stack,
  refused unless it is on loopback (`scripts/backup/local-stack.mjs`, already
  used by the restore drill and the export isolation check). It is never read
  from the environment. `SUPABASE_ANON_KEY` and `ACCEPTANCE_ACCESS_TOKEN` still
  refuse privileged keys, so the remote path cannot hold one.
- **The push refuses**, before it contacts anything:
  - a config without the pin, or with `enable_signup` anywhere else (a
    `[remotes.*]` override, a dotted or inline key, an `env()` value);
  - anonymous sign-ins switched on;
  - the Email provider switched off;
  - a `config.json` or `config.jsonc` beside the TOML;
  - a CLI older than 3.

  `scripts/push-auth-config.test.mjs` runs the real script with a stub CLI.
- **`[auth.email] enable_signup` is not a second sign-up switch.** In CLI 3.x it
  is the deprecated name of `[auth.email] enabled`, the Email provider, and
  false stops every sign-in. It stays unset.
- **`[auth.email] enable_confirmations` stays unset.** This is the "same trap"
  #93 names. CLI 3.x pushes only the properties the file declares (`supabase
  config push --help`, 3.4.0), so the hosted value is left as it is. 2.x pushed
  its default (`false`, autoconfirm on), which is one reason the push now needs
  CLI 3. Pinning it would change a hosted value nobody has read, and with
  sign-up off nothing gains from the change.

## 2026-12-08: Running intensity (TP-6, ST-125)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 4.1-4.5, 8 and 10. Migrations `20261208160000_rr_stream_channel.sql`,
`20261208161000_zone_sets_and_training_prefs.sql` and
`20261208162000_run_intensity_views.sql`. Branch `feat/tp6-running-intensity`
(PR #142).

**What landed.**
- `activity_streams.channel` gains `rr`: beat-to-beat intervals in ms, written
  by the sync from FIT `hrv` messages. It is the one channel not index-aligned
  with `time` (its clock is its own running sum), so it has no stride.
- `zone_sets`: the running anchors (CS with D', AeT HR, LTHR, CP with W' per
  power source) with method, confidence, inputs and the day measured. The
  disruptions proposal pattern: a coach or engine row lands unconfirmed; only
  the athlete's own session confirms, dismisses or withdraws; content is fixed;
  confirming supersedes the live anchor of that kind (and power source);
  nothing is deleted.
- `athlete_training_prefs`: the one power source, and the two screening
  opt-ins spec 8 puts in the same row (TP-12 reads them).
- `v_run_best_efforts`, `v_run_domain_time`, `v_anchor_candidates`,
  `v_zone_sets`, `v_zone_set_proposals`; `zone_set_resolve`, `gr_cs_fit`,
  `gr_cp_fit`, `gr_hr_zones`, `zone_set_zones`; the nightly
  `propose_zone_set_candidates()` (pg_cron `zone-set-proposals`, 09:23 UTC).
- MCP `get_zone_sets` (read) and `propose_zone_set` (proposal only).

**Choices made while building it** (each the conservative reading where the
spec left room):
- **There is no `confirm_zone_set` tool.** Spec 4.3 turns it off for the
  in-app coach at the connector. The trigger accepts a confirmation only from
  the owner's session, which no service-role caller has, so neither the coach
  nor Claude Desktop can confirm an anchor; the athlete confirms in the app.
  `coachSurface.test.ts` fails if a zone-set confirm tool is ever registered.
- **Numbers come from SQL.** `zone_set_resolve` turns an anchor, a method and
  the athlete's measurements into the value; the MCP tool, the app and the
  nightly job all compute through it, and the tool has no `value` argument.
  The method vocabulary is spec 4.3's table, closed per anchor; `confidence`
  is a generated column of the method. 0.90 x LTHR is not stored: it is the
  labelled fallback the zones and domain reads use when no AeT is confirmed.
  MAF (180 - age) is refused once an LTHR is live, on write and on confirm.
  The engine's own methods (`training_bests`, `cp_bests`) are not offered to
  the coach.
- **CP is per power source.** One live CP per source; only the designated
  source's is `in_use`, and only its runs' watts feed the CP candidate.
  Changing source never converts: the other source's CP stays, unused. The
  catalogue has no CP noise number, so the CP change threshold reuses
  `zones.change_threshold.cs_pct` (a percentage of the live CP).
- **Domain time reads the anchors live now**, not the ones in force on the
  run's day: the best current estimate of the athlete's boundaries describes
  the last 8 weeks better than an older one, and the row names the zone set
  each boundary came from. Without an AeT the lower boundary is 0.90 x LTHR,
  `lower_basis = 'lthr_default'` (spec 4.3's labelled low-confidence AeT);
  with neither, the boundary is not evaluable. A sample without a heart rate,
  a run without streams, and a run with no anchor are counted in
  `not_evaluable_s`, never in moderate. Per sample: at or above the upper
  anchor is severe; a heart rate below AeT is moderate; below the upper anchor
  and at or above AeT is heavy; anything else is not evaluable.
- **Bounded to 56 days.** Every stream read is of a run started in the last 8
  weeks, inside a per-run LATERAL so a caller's `user_id` filter reaches the
  run before any array is unnested. So the Trends load chart's domain shading
  (spec 3.4) has 8 weeks of domain minutes, not 26; extending it is TP-15's
  call (a stored or windowed read), not this view's.
- **Best efforts** are 2, 3, 5, 10, 12 and 15 minutes over 5-second buckets.
  An effort spans whole buckets, so a pause inside it counts as time and speed
  is never inflated; power needs 90% of the window recorded. Over 7.5 m/s or
  1,500 W is a sensor jump, not a best. CS candidates use road, track and
  treadmill runs only (speed is a boundary there only).
- **The drift test** (Uphill Athlete, PRACTICE-ONLY): road, track or treadmill
  runs of 40+ minutes; flat (track, treadmill, or a known ascent of at most
  10 m/km: unknown is not flat); steady (per-minute speed within 10% of its
  mean); not a race (a hard 40 minutes can drift little far above AeT). After
  a 10-minute warm-up, up to 60 minutes in two halves; Pa:Hr drift under 5%
  (the spec's number) puts AeT at or above the first half's HR. The candidate
  is the highest such HR; the runs supporting it are those within the HR noise
  (`zones.change_threshold.hr_bpm`) of it.
- **DFA-alpha1 is not computed yet.** The rr channel is captured for it; the
  computation (windowing, detrending, artefact handling) needs its own method
  write-up and a home that fits the perf budget (#145). An AeT the athlete
  brings from a DFA analysis is entered as method `dfa_a1`.
- **LTHR from racing** is the median average HR of `events`-linked races of
  30-60 minutes in the last 8 weeks.
- **The nightly job** proposes each candidate that differs from the live
  anchor by more than the noise and is supported by `min_runs` runs, never
  while a proposal for that anchor is waiting (whoever made it), and never a
  value within the noise of one the athlete dismissed in the last 8 weeks. At
  the open-proposal cap it skips and tries the next night; any other error
  fails the run visibly. It runs as the scheduler and refuses a signed-in
  caller.
- **The open-proposal cap** (`cap_open_proposals`, ST-183) gains `zone_sets`:
  8 waiting per athlete, the four anchors with a proposal and a revision each.
- **rr parsing.** A message's trailing invalid slots are padding and are
  dropped; an invalid or impossible (outside 200-3000 ms) beat inside the
  sequence stays NULL so every later beat keeps its place; the first 20,000
  beats are kept, never decimated (DFA needs consecutive intervals).
- **Stale** is the spec's display rule as constants: measured more than 12
  weeks ago, or a 14+ day stretch without a counted run since.
- **Z3's top is 0.95 x LTHR**, fixed by spec 4.2; only the Z2 width
  (`zones.aet_bands.z2_width_pct`) is the athlete's to override.
- **Sync and export.** `zone_sets` is in `my_endurance` (the strength app never
  needs it), `athlete_training_prefs` in `my_config` beside `user_config`; both
  are appended to `export_catalogue()`.
- **Origin.** The views are the athlete's complete reads: each run row carries
  `model_eligible`, each candidate `withheld_runs`. The MCP tools never return
  a zone set's `inputs` (an engine proposal's are run-level measurements).
- **Not here:** spec 5.4's provenance columns on zone-set proposals are TP-9's;
  TP-8's state document reads `v_zone_sets` for `anchors` and
  `v_run_domain_time` for `run_domains_7d`.

**Unverified:** real FIT files with `hrv` messages (the tests encode them with
Garmin's SDK); hosted-Postgres timings (view-perf is PGlite); spec 10's Q4
(chest strap often enough for DFA) and Q5 (Stryd or Garmin native power) are
still the owner's.

## 2026-12-08: Allowed actions and the progression table (TP-7, ST-126)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
sections 5.1–5.3, 7, 8 and 10. Migration
`20261208200000_allowed_actions_progression.sql`. Branch
`feat/tp7-allowed-actions`.

**What landed.**
- **`gr_progression`**, the progression table as a pure function: the steps
  are arguments, the newest exposure decides, earlier ones count bad
  exposures in a row. Cases are in `vectors/server/guardrails.json` with
  `gr_load_range` (the loads on the lifter's step), replayed by
  `scripts/guardrail-vectors.test.mjs`.
- **`guardrail_progression_table(user)`**, the visible table: the five rows
  in the spec's order, what triggers each, what it offers in the athlete's own
  numbers, the rule's evidence and every parameter's default, effective value
  and bounds.
- **`guardrail_allowed_actions(user, kind, scope)`**, the closed list. For
  `strength`: per lift (one lift in scope, or every Strength panel lift from
  `v_primary_lifts`) `.next` (the table), `.hold`, `.gap_return` and
  `.pain_return`, the first being the lift's default. Each action carries its
  rule's verdict fields and evidence, `bounded_by` and a load range in kg and
  as a percentage of the last load. For `running`: `long_run`, the spike
  cap's allowance from `guardrail_run_baseline`.
- **The MCP check** (`lib/guardrails.ts`, `checkLiftLoadChoice`). A
  `propose_adjustment` load change for one lift must fall inside one of that
  lift's actions, or it is refused through `refuseIfBlocked`. The refusal
  lists the allowed loads with their evidence. The result names the action
  matched. A whole-side load increase is refused: progression is per lift.

**The tie at target RPE: a set at exactly target holds.** Section 5.3 (and
the load research before it) sends "every rated set at or below target RPE"
to `progression.add` and "at target RPE" to `progression.hold`, so at exactly
target both match (TP-1's entry left it open). The conservative reading wins:
`add` needs every rated set **below** target, and the hardest rated set at
target, or under 1 RPE over it, holds. "1 RPE or more over target" (the
`progression.back_off` summary) is passed to the pure function as a margin of
1. It defines the rule, it is not a section 10 placeholder, so it is not a
catalogue parameter. The catalogue summaries keep the spec's words. The
visible table's `when` column says the tie as settled. **For the owner
(ST-181):** confirm this reading when the progression placeholders are
confirmed, and reword `progression.add`'s summary in that migration.

**Readings the table left open, chosen here (each the conservative one):**
- **Target RPE has no home.** `prescriptions` has no target RPE column; a
  coach's "@8" lives in `prescriptions.notes` as text. The target is a scope
  input (`target_rpe`, 5–10 in half points), and without one a rating is not
  compared with anything. The rep rows decide: double progression at
  `reps_max`, else hold (`progression.unrated`, "no target RPE"). Ratings
  without a target never block double progression, so rating a set is never
  worse than not rating it. The MCP check passes no target, so the model
  cannot widen its own range by naming one. A column for it is #143.
- **An exposure** is one finished session's working sets of the lift at a
  working, reps-tracked prescription of that lift (`v_live_sets`, so voids and
  discarded sessions are out). Open sessions, warm-ups, timed and done
  prescriptions and unprescribed sets never count. A session with several
  prescriptions of the lift counts the heaviest. Its load is the lowest
  working load there, the load every set carried.
- **Fewer sets than prescribed** (no set under the floor) holds under
  `progression.hold`. Add and double both need every set.
- **One bad exposure** holds under `progression.back_off`, counting 1 of 2.
- **Lower body** is `exercise_pattern()` squat, hinge, single-leg or calf;
  every other pattern takes the smaller upper-body step.
- **The step** is `scope.step_kg`, else 2.5 kg (the server's plate rounding in
  `v_resolved_prescriptions`). `exercise_prefs.load_step_kg` is presentation
  only and no derived read uses it (2026-10-01 entry), so it is not read.
- **Loads on the step.** An increase is offered as the two loads either side
  of its target, as the spec says, never below the last load. A reduction
  (back-off, gap return, pain return) rounds both ends **down**, so it never
  offers more than its rule's percentage and is always under the last load.
  Hold is the last load as it was.
- **Precedence inside the list.** Safety first: a fever leaves no strength or
  running action, pain in lifting removes every increase (and, when it
  blocks, offers its verdict's return ramp), and a running red flag holds
  `long_run`. Then the lift's own gap (`gr_detraining` on the days since its
  last exposure, read as total inactivity, the conservative band): from 15
  days the return load replaces the table, and at 8–14 days about 95% is
  offered beside it. Then the table. Hold is offered beside any increase or
  back-off: CONVENTION rows are visible defaults (spec 7), and holding never
  raises a load.
- **A lift the table cannot judge** (no exposure at a prescription, or
  bodyweight) is listed in `not_evaluable` under `progression.unrated`. The
  MCP check refuses an increase for it, because unknown is never read as
  ready. A hold or reduction passes, said as unchecked.

**Not done here:**
- No deload action: there is no deload row in the catalogue, and its numbers
  must not be hard-coded. `propose_deload` keeps its spec notes.
- The match covers one-lift strength load changes. Running proposals have no
  long-run path to match yet; TP-8 shows the list (`allowed_today`), and TP-9
  stores `allowed_actions` and `chosen_action_id` on the proposal. Until then
  the stored `guardrail` column still says `not_evaluated` (the ST-97
  follow-up in `lib/adaptation.ts`).
- No new MCP tool: the refusal and the result say the ids. TP-8's
  `get_training_state` carries the list.

**Rejected:**
- *Reading a target RPE from `prescriptions.notes`.* Free text is the
  coach's cue; a regex would turn prose into a gate.
- *Letting the model pass `target_rpe` to the check.* It would let the model
  unlock `progression.add` by naming a high target.
- *Refusing every reduction outside the list for a lift the table cannot
  judge.* Lifters who log without a program would lose load proposals
  entirely, and a reduction costs fitness at worst.
- *Adding `rpe_margin` as a catalogue parameter.* It replaces the 41-row
  catalogue body while other pieces read it in parallel, and the margin is the
  rule's definition, not a placeholder.

## 2026-12-08: REDs screening, server side (TP-12, ST-131)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 1 (D4), 3.1 (verdict row 2), 5.2 (`safety`), 6.4 and 8. Migration
`20261209010000_reds_screening.sql`. Branch `feat/tp12-reds-screening`. The
UI (the opt-in sheet, the questions, the screening card) is native work for
ST-89 and ST-101; this is the server half.

**What landed.**
- `screening_answers`: one row per answer set of one opt-in group, `general`
  (unintended weight loss, recurrent illness, a bone stress injury ever,
  fatigue or a performance drop rest has not fixed) or `sensitive` (menstrual
  change, libido change). One boolean column per item; NULL is "not
  answered"; a set must answer at least one item (an all-blank screen is a
  skip, recorded in `report_prompts`, whose `kind` gains `screening`). Owner
  select, insert and update; no delete policy.
- The opt-ins stay TP-6's two columns on `athlete_training_prefs`; there is no
  second opt-in home.
- `screening_catalogue()`: the closed item list with the questions, the
  referral copy (the sentence, the card, the acknowledge button) and the
  privacy sheet. The app renders it, and every read labels items from it.
- `v_screening_answers`: the live sets (not withdrawn, the group's opt-in on),
  `is_current` per group and `screen_positive` (any yes) per set.
  `screening_referral(uuid)`: the yes items of the current, unacknowledged
  sets, labelled.
- `training_picture_today`: row 2 now reads the athlete's own answers beside
  the data-derived REDs items; "screening" leaves `unknown`. Replayed from
  TP-5's body; only those lines changed.
- `coach_safety(uuid)`: the state document's `safety` field (spec 5.2),
  built now: the guardrail engine's safety verdicts with their evidence,
  open pain episodes (site, since, worst NRS in 14 days with its count of
  checks, next-morning trend), and the screening answers per group. The
  in-app coach renders it every turn as the SAFETY and REDS SCREENING
  sections of its context block, after the injuries; TP-8's `coach_state`
  embeds it unchanged. The coach prompt gains a short `<safety>` section.
- Sync: `screening_answers` is in `my_body` (beside `red_flags` and
  `cycle_context`), with the stream predicate `withdrawn_at is null`, so a
  withdrawn set arrives on every device as a tombstone. Export: appended to
  `export_catalogue()` (ordinal 50), withdrawn sets included.

**Decisions (orchestrator, 2026-12-08).**
- **Withdrawing stamps `withdrawn_at`; nothing is hard-deleted.** AGENTS.md
  forbids hard deletes of user data without an explicit ask. Once withdrawn,
  a set is excluded from every view (`v_screening_answers`), the Today
  verdict, the coach's context and safety field, and every device (sync
  tombstone). The row stays in the table, in backups and in the athlete's
  personal export, marked withdrawn, until the account is deleted, and the
  privacy sheet says so.
- **Never scored.** Nothing sums, counts, grades or stratifies the answers. A
  screen positive is a boolean per answer set (one set is one opt-in group),
  never a number. The Today verdict names every yes item in ONE fact, so its
  `also` never counts answers; the coach reads each item as yes, no or not
  answered. validate-db walks every answer for a number or a count-like key.

**Choices made while building it** (each the conservative reading):
- **The answers do not enter `guardrail_safety`.** The spec says
  `gr_reds_screen` "reads the yes items alongside what the data already
  shows". It does not, on purpose: `guardrail_safety`'s `refer` blocks the
  `no_red_flags` and `no_reported_pain` phase gates, its verdicts are what MCP
  `get_guardrails` returns to every client (Claude Desktop included), and
  phase-change proposals freeze its warnings into their snapshot. A screening
  answer would then gate a rule (the menstrual item is cycle data, which never
  gates: AGENTS.md), reach an MCP client the opt-in sheet does not name, and
  outlive a withdrawal in a frozen snapshot. The answers sit beside the data's
  REDs items where the athlete and the coach read them live: row 2 of the
  Today verdict and the coach's safety field. Both are the same rule
  (`reds.screen`, STRONG, IOC 2023) with its evidence.
- **One row per opt-in group.** The spec says "one row per answer set";
  an answer set is one group's answers at one time. Splitting by group lets
  turning off the menstrual and libido opt-in withdraw those two answers alone,
  with the spec's single `withdrawn_at` stamp, instead of a second stamp column
  or nulling answers (a hard delete by another name).
- **Consent is the athlete's own act.** Turning an opt-in on, writing an
  answer and acknowledging a referral are accepted only from the owner's
  session (`auth.uid()`), as a zone-set confirmation is: the MCP server and
  the coach can do none of them, so an injected instruction cannot opt an
  athlete in, author an answer or silence a referral. Turning an opt-in off
  is accepted from anyone (it only withdraws), and so is a direct withdrawal
  (an operator honouring a request).
- **Opting out withdraws** every set of that group, by trigger. Opting in
  again does not bring them back: consent given again starts from new
  answers. A withdrawn set is never acknowledged or un-withdrawn; an
  acknowledgement is never taken back; what was answered is fixed (answer
  again to revise).
- **The current screen decides.** Only the newest live set of each group can
  refer; a newer all-no screen supersedes an older yes, and a new set with a
  yes refers afresh even after an earlier acknowledgement.
- **No MCP tool reads or writes the answers.** D4 is "the in-app coach reads
  the full answers", and the privacy sheet names that coach. The coach reads
  them only through `coach_safety` in its context block, which `record()`
  never stores (only the lifter's typed message is logged). A tool would reach
  Claude Desktop too. `coachSurface.test.ts` fails if a screening tool is
  registered, and `scripts/check-invariants.mjs` (check 6) fails if any Edge
  Function names the table or its view, or calls `coach_safety` outside
  `coach/context.ts`. TP-8's `get_training_state` will carry `safety`; when it
  does, the privacy sheet must add the clients it reaches.
- **No catalogue row.** The referral is the existing `reds.screen` rule; no
  new guardrail row, so nothing here waits on TP-7.
- **The privacy sheet** (in `screening_catalogue()`) says the answers go to
  the AI model provider (Anthropic) with every message to the in-app coach
  while opted in; that replies mentioning an answer are stored with the
  conversation; that memory extraction does not read them; that they are the
  athlete's alone and never in shared rows or frozen evidence; that they are
  never scored and the app never diagnoses; and what withdrawing keeps.
- **Not here:** the native sheet, questions and card (ST-89, ST-101); when the
  offer appears (onboarding and each season start) is the app's to schedule,
  recording a skip in `report_prompts`.

**Open owner question.** Should withdrawing hard-delete the answers (spec 10,
Q7)? Health data may warrant a real delete. Today withdrawal stamps
`withdrawn_at`, and the row stays in the table, backups and the personal
export until the account is deleted. A hard delete would be a delete policy
(the second after `bodyweight_log`) or a withdraw function, plus a sync
tombstone that already works, and `check-invariants` lists
`screening_answers` as no-delete until then.

## 2026-12-08: guardrail_safety reads resting HR (#132)

GitHub issue #132; closes the seam the TP-4 entry above left open. Migration
`20261209050000_guardrail_safety_resting_hr.sql`. Branch
`fix/guardrail-resting-hr`.

**What changed.** `guardrail_safety` passed a NULL resting HR to `gr_illness`
(20261207060200: "nothing records resting HR now"), so the CONVENTION rule
`illness.resting_hr` (more than `bpm_above_baseline`, default 10, above the
athlete's baseline is a flag, never a stop on its own) could never fire. It
now reads `v_wellness_signals` (item `resting_hr_bpm`) and passes
`latest_value - baseline_mean` to `gr_illness`. Replayed from
`pg_get_functiondef` of the chain (20261207060200's body; TP-5, TP-6, TP-7 and
TP-12 call it and never replaced it); only the resting-HR lines changed.
`gr_illness`, the catalogue and the vectors are as they were.

**Decisions.**
- **Only model-eligible rows feed it** (the issue's open question). The
  output reaches the model through MCP `get_guardrails`, the season, program
  and phase-change checks and the snapshots they freeze, the listening loop
  and `coach_safety`. Filtering at the source means nothing downstream has to
  withhold a verdict, and no frozen snapshot can carry a Garmin-derived flag
  the athlete's terms never cleared. The cost: an athlete whose Garmin data is
  not cleared (`data_origin_policy`, `data_origin_overrides`) gets no flag in
  their own Today either. The other option, reading every row and withholding
  the verdict on the model path, would split one function's answer by caller,
  and every caller above would have to know which verdict to strip.
- **Stale.** A night counts only when its day is today or yesterday in the
  athlete's `app_tz`, and only when the check is for the athlete's today
  (`p_on` is today): `v_wellness_signals` anchors its windows on today, so a
  check for another day does not read this morning's night. Yesterday is
  allowed because a watch dates a night by the morning it ends and the pull
  may not have run yet; anything older says nothing about this morning.
- **Evaluable.** TP-4's rule unchanged: 6 weeks of history, 3 of the last 7
  nights, 14 of the 28 before, a non-zero SD. A thinner baseline cannot say
  "above".
- **Which origin.** Of the rows that qualify, the NEWEST night wins whatever
  its origin, compared only with its own origin's baseline (origins never
  share a mean, TP-4). Illness raises resting HR within a day or two, so the
  freshest night is the evidence. A typed night (`manual`) with no evaluable
  typed history of its own is never held against the watch's baseline: the
  two are measured differently, and a 10 bpm gap between methods is not a
  fever. On the same night, the watch wins over a typed entry, because it
  measures the same way every night, asleep. Today that tie cannot occur
  (`wellness_daily`'s key is user, day, source, and the only source is
  `garmin`); it decides once a second source exists.
- **The flag only adds.** It is its own `gr_illness` call. `gr_illness`
  returns one verdict and checks a raised resting HR before a past fever's
  easy days, so the delta in the fever call would have swapped "N easy days
  after the fever" for the flag. During a fever the flag is not asked: the
  fever's block already says no training (gr_illness's own order).
- **What reaches the text.** The verdict quotes the bpm delta (`gr_illness`'s
  reason and `resting_hr_delta`), never the resting HR or the baseline.
- **Strength never waits.** An athlete with no wellness rows gets exactly the
  output before this change (validate-db compares it). The read is the one
  owner-filtered view; `blocks_running` and `blocks_training` never consider
  the flag.

**Not changed:** `training_picture_today` (TP-5) already words an
`illness.resting_hr` verdict as a watch item ("resting HR above your
baseline", row 9), so the Today verdict shows the flag with no change there.

## 2026-12-08: Fatigue flags are a catalogue rule (#155)

GitHub issue #155, a TP-5 / TP-13 follow-up: it closes the "Left open" item of
"The Today verdict (TP-5, ST-124)" above. Migration
`20261209060000_fatigue_flag_rule.sql`. Branch `fix/fatigue-flag-evidence`.

**What changed.**
- `guardrail_catalogue()` gains `strength.fatigue_flags`: CONVENTION,
  precedence 6, domain strength, no parameters, source "Bell 2023 (coach
  consensus)" (adaptive spec section 7, Strength table). Its summary states the
  like-with-like comparisons `v_strength_fatigue_flags` makes, and that flags
  propose a conversation and never act. The 41 existing rules are byte for byte
  the replayed chain's.
- `guardrail_catalogue_evidence()` gains its population, "Not studied as a
  threshold; a Delphi consensus of strength and physique coaches on
  deloading", and its risk, `fitness`.
- `training_picture_verdict` row 8 states the rule. The Today verdict's
  "Watch {lift}: {flag}." now returns `rule: "strength.fatigue_flags"` and
  that rule's `guardrail_evidence()`, as every rule-stating row already did.
  This is an output change: the row 8 cases in
  `vectors/server/training_picture_verdict.json` expect the rule, and the test
  checks the evidence against `guardrail_evidence()`.
- Each body is `pg_get_functiondef` of the replayed chain (TP-1's catalogue,
  TP-13's overlay and TP-5's verdict, none replaced since). Only the added row,
  the added entry and row 8's two lines differ.

**Decisions.**
- **No parameter.** The numbers (two sessions in a row; RPE up 1 or more at
  one load and reps) are the adaptive spec's, and the view computes them with
  no per-athlete input. A catalogue parameter the view does not read would
  accept an athlete's override and change nothing. Making them movable means
  the view reads `guardrail_param` per athlete; that is a separate change, made
  only if the owner wants these thresholds overridable. With no parameter,
  `guardrail_override_valid` refuses every override, as for
  `progression.hold`.
- **It never gates.** No rule function returns a verdict for it. The view
  still computes the flags; row 8 is a watch line.
- **Key and precedence.** `strength.fatigue_flags` (the issue's key), domain
  `strength`, precedence 6 with the other volume and intensity defaults.
- **Population and risk** are the repository's reading, as TP-13's are.
  Bell 2023 (Sports Medicine Open 9:87) is an international Delphi consensus
  of strength and physique coaches on deloading. It does not name these
  thresholds, so the population starts "Not studied as a threshold", and the
  evidence test holds such a rule to CONVENTION. The risk is `fitness`, the
  CONVENTION admission test's "costs fitness at worst": acting on a flag is a
  conversation or a proposed deload, never an automatic change. The wording is
  the owner's to confirm.
- **No ST-181 marker.** This change adds no number. The source keeps the
  spec's words.

**Not changed:**
- `training_picture_today` (#175 is replacing it) passes the verdict through,
  so the Today read carries the evidence with no change there. validate-db
  reads row 8 through it.
- `v_strength_fatigue_flags` keeps its own `evidence` column: the data series
  a flag was read from. The rule's evidence rides on the reader that states
  the flag.
- The MCP listening loop (`get_adaptation_evidence`, `propose_deload`) still
  lists fatigue-flag items with no `rule`. A proposal's frozen
  `rule_evidence` does not cite this rule yet; that is a follow-up. TP-8's
  state document can cite it for its `flags` when it lands. Done 2026-12-09
  (#184, PR #200): every fatigue-flag item names the rule, and a proposal
  keeping one freezes its four evidence fields through TP-9's path.

## 2026-12-09: The coach state document (TP-8, ST-127)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
sections 5.1, 5.2, 5.4 and 5.5. Migration `20261209030000_coach_state.sql`.
Branch `feat/tp8-coach-state`. Deferred parts: #179.

**What landed.** Nothing is stored and nothing is SECURITY DEFINER.
- `coach_state(uuid)` is an invoker read behind `guardrail_assert_caller`,
  granted to `authenticated` and `service_role`. It returns versioned JSON
  (`state_version` 1) with every field in spec 5.2's table.
- `coach_goal_lens(text)` is spec 5.5's row as data, for 5k, half, ultra and
  strength. It is pure.
- `coach_state_capped(jsonb, int)` is the 4 KB cap, also pure.
- `coach/context.ts` renders the document as a fixed-order TRAINING STATE
  section: one line per field, each value compact JSON. It sits after the
  adaptations and before the week lines, and the prose sections stay.
- MCP `get_training_state` returns the same JSON. It is a read, on for the
  in-app coach.
- `PROMPT_VERSION` is a constant in `coach/prompt.ts`. `prompt.test.ts` pins
  the prompt's SHA-256 to it, so an edit without a bump fails. The turn's
  structured log carries it until TP-9 adds the column.
- The prompt's `<context_block>` tells the coach to choose among
  `allowed_today` and never write a number outside an action's range.
- view-perf probes cover `coach_state` (5 s budget, with its reason) and
  `guardrail_allowed_actions` (default 500 ms), because the coach calls them
  every turn.

**Composed, never recomputed.** Every number is read from the view or engine
function that already derives it. The function selects, rounds for display
and withholds; it computes nothing new. The sources are:
- load: `v_weekly_session_load`, `v_weekly_load_vs_usual`, `v_load_trend`;
- running and legs: `v_legs_weekly`, `guardrail_run_baseline`,
  `v_run_domain_time`;
- anchors: `v_zone_sets`;
- strength: `v_primary_lifts`, `v_primary_lift_trend`,
  `v_strength_benchmarks`;
- flags and gates: `v_strength_fatigue_flags`, `evaluate_phase_gates`;
- feel: `v_wellbeing_signals`, `v_checkin_tag_counts`, `v_wellness_signals`;
- the rest: `v_training_gaps` (gaps), `v_active_adaptations` and
  `v_adaptation_proposals` (adaptations), `coach_safety` (safety),
  `guardrail_allowed_actions` (allowed_today), `guardrail_rules_evidence`
  (evidence).

validate-db holds the counts, the panel lift, the allowed actions, the gaps,
the episodes and the verdicts equal to those reads.

**Choices, each the conservative reading:**
- **Screening is not carried.** `safety` is TP-12's `coach_safety` without
  `screening`, which the document marks `"not_carried"`. TP-12's entry
  expected the state to embed `coach_safety` unchanged. That would put the
  answers in `get_training_state`, which reaches Claude Desktop and every
  other MCP client, and the opt-in sheet names only the in-app coach. So the
  answers still reach a model only through `coach_safety` in the coach's own
  block (check-invariants check 6), and `screening_catalogue()`'s privacy
  sheet is unchanged.
  - Each verdict drops its tag and evidence object; the rule's evidence is in
    `evidence`, once.
  - In the coach's block, the state's `safety` line points at the SAFETY
    section above rather than repeating it. When that section's read failed,
    the line carries the verdicts and episodes itself.
- **What a model read withholds** comes from `v_legs_weekly.withheld_runs` per
  week, never from a join of `v_activity_model_eligibility` here (#140, #177).
  - This week's running measurements are withheld when the week holds a
    withheld run.
  - The usual descent band is withheld when `basis_withheld_runs > 0`.
  - The next long run allowed (in `run` and in the `long_run` action, whose
    id and bounding rules stay) is withheld when any week overlapping
    `guardrail_run_baseline`'s window holds one.
  - A running phase's gate results are withheld when any week since the
    phase began holds one.
  - Whole weeks are the conservative side.
  - Domain minutes and wellness rows are counted, not shown, when not
    eligible.
  - The running gap follows `v_training_gaps.running_withheld`.
  - Counts always reach the model.
- **Goal lens.** The lens is chosen from the confirmed season's A goal: the
  earliest upcoming A race, else an A strength test or hypertrophy goal. With
  no confirmed season, it comes from the next A event.
  - A race within 10% of 5 km or 21.1 km takes the 5k or half lens.
  - A race at or above `ultra.descent`'s `min_race_km` (the catalogue's own
    42.2) takes ultra.
  - Anything else is `not_evaluable`, with the reason. A 10 km race and the
    marathon have no lens yet (#179).
  - A lens never relaxes a rule. Its `rules` (`quality_cap`, `spike_cap`,
    `ultra.*`, `concurrent.interference`) join `evidence`.
- **The 4 KB cap is enforced in SQL**, on jsonb's own text (longer than
  compact JSON, the conservative measure). Lists are capped: four panel lifts
  with the rest counted (`more_lifts`), four allowed-action lifts with the
  rest named in `not_shown`, four flags, four adaptations, three benchmarks
  with two or more sessions at their load.
  - When the document is still over, `coach_state_capped` takes steps in a
    fixed order and names them under `truncated`. The order is
    `evidence.detail` (each rule keeps id, tag and risk and loses the
    catalogue's citation text, which `get_guardrails` has), then feel, run
    domains, anchors, legs, load trend, adaptations, gates, flags, strength,
    season and goal lens.
  - `safety`, `load_week`, `run`, `gaps`, `allowed_today` and the evidence ids
    are never cut: a proposal stands on them.
  - Measured: an athlete with a season and a lift or two loses only the
    citation text. View-perf's two-year athlete (8.9 KB uncapped) keeps only
    the core (#179).
- **Evidence** lists the rules a proposal can stand on: the listed actions'
  bounds, held and not-evaluable verdicts, safety verdicts and the lens's
  rules. Display rules (`load.*`, `phase_gates`) are left to the tools that
  show those numbers. Each id is a catalogue key, so TP-9 can check that an
  explanation cites one that is present.
- **The load line's 4-week change is two ends** (`au42_per_day` and
  `au42_per_day_28d_ago`). The document gives no slope figure, no direction
  word and no target. Rated AU and the estimate stay apart, per modality.
- **Exercise names** follow the one visibility rule in SQL. Another
  account's private lift is never listed, not even by id, because an id is a
  slug of its name and an action id embeds it. The readers check again
  (`visibleExerciseIds` in MCP, `hiddenExerciseIds` in the coach) and drop any
  entry that names one.
- **Missing is spelled out:** `unknown` (not built, or no data, listed by name
  under `unknown`), `not_evaluable`, `withheld`, `none` (no season, no A goal)
  and `truncated`. `fuel` (TP-10), `outcomes` (TP-9) and `planned_runs` are
  `unknown`.
- **Versioning.** A field moving from `unknown` to present is additive and
  keeps version 1. A change to an existing field's shape or meaning bumps it.
  Both readers refuse a version they do not know rather than guess.

**Not done here (#179):**
- Temperature 0 for proposal turns cannot ship as written. `claude-sonnet-5`
  rejects `temperature` (the sampling parameters are removed on it, and on
  every model from API version 2026-10-21). A "proposal turn" is also not
  known before the model calls a proposal tool. Spec 5.4 itself says
  temperature 0 does not make the model deterministic, which is why numbers
  come from code (TP-7's check) and the coach chooses among actions.
- Lenses for 10 km and the marathon.
- The cap's measured cost for a rich athlete.
- A bounded read of the fatigue flags and benchmarks to cut the per-turn time.

## 2026-12-09: Exit gates carry catalogue evidence (#109)

GitHub issue #109, a TP-13 follow-up: it closes the first "Not done here" item
of "Evidence policy wiring (ST-132, TP-13)" above. Migration
`20261209090000_exit_gate_evidence.sql`. Branch `fix/exit-gate-evidence`.

**What changed.**
- `exit_gate_catalogue()` gives each of the twelve gates an `evidence`
  object, `{tag, source, population, risk}`, in TP-13's vocabulary: `tag` one
  of STRONG, MODERATE or CONVENTION, and `risk` one of fitness, tissue, health
  or race. Modality, parameters, bounds and groups are unchanged, so
  `exit_gate_valid()` and the `plan_phases` CHECK accept what they did.
- `exit_gate_evidence(gate)` answers one gate in `guardrail_evidence()`'s
  shape, and NULL for an unknown gate. It is pure, like the catalogue, and
  readable by anyone, as `guardrail_evidence()` is: it holds no athlete data.
- `evaluate_phase_gates()` adds `gate_evidence`, `{gate: evidence}`, for each
  distinct gate it evaluated. `get_guardrails` (through `guardrail_status`)
  and `propose_phase_change` (the `evaluation`, frozen into the transition's
  snapshot) pass it on unchanged.
- The MCP copy (`lib/seasons.ts`, `CATALOGUE_JSON`) carries the same
  evidence, and validate-db's parity check holds the two equal.
  `GATE_SEMANTICS` loses its prose `tag`. `get_season`'s gate definitions
  carry `evidence` in place of `evidence_tag`.
- Each body is `pg_get_functiondef` of the replayed chain. Neither function
  had been replaced since 20261207030000 and 20261207060200; only the added
  evidence and the added key differ.

**Decisions.**
- **In the catalogue, not an overlay.** TP-13 used an overlay because TP-1
  was replacing the 41-row guardrail catalogue in parallel. Nothing replaces
  the gate catalogue, and a gate had no tag or source in SQL to join to. The
  four sit with the gate they describe, and the TS copy carries them through
  the parity check that already exists.
- **A map per evaluation, not evidence on every result.** A phase may hold 24
  gates, often the same gate for several lifts. Stamped on each result, the
  evidence would repeat per lift. It could push a phase change's frozen
  snapshot past its 12,000-byte limit, and the refusal would then blame the
  model's own `evidence`. Keyed by gate, the map is bounded by the
  vocabulary, as TP-8 keeps a rule's evidence once in the state document.
- **Every gate is CONVENTION.** No study tested any gate as the rule for
  ending a phase. Every population starts "Not studied as an exit gate", and
  the tests hold such a gate to CONVENTION, as for the guardrail rules. Where
  the adaptive spec's section 6 named supporting evidence, the source keeps
  it: Relph 2023 for `stage_completed`, the spike cap for
  `long_run_reached`, Grgic 2020's noise floor for `e1rm_gain`, and the
  refer rules for `no_red_flags`.
- **`long_run_reached` is CONVENTION, not "MODERATE (distance)".** The
  MODERATE part is the spike cap that the gate counts within (Frandsen 2025).
  That cap is its own rule, `spike_cap`, with its own evidence on its own
  verdicts. Taking a target long run as the signal to move on is coaching
  practice. One tag per gate (the issue) means the lower one, never an
  upgrade. The source still names the cap and both of its tags.
- **Risk** is what following the gate wrongly, or ignoring it, costs at
  worst:
  - `tissue` for `stage_completed`, `long_run_reached`, `no_reported_pain`
    and `no_red_flags`;
  - `race` for `key_session_done`;
  - `fitness` for the other seven.
  - `no_red_flags` reads `guardrail_safety`'s `refer`, which is a bone-stress
    red flag or the data's REDs item (recurrent bone stress). Both are about
    bone, so it is `tissue`, not `health`.
- **No number is added**, and no gate, default or bound changes. The gates
  still decide only through `phase_gates`.
- **The values are the repository's reading**, like TP-13's. The wording is
  the owner's to confirm. Changing a value is a migration and an entry here.

**Not changed:**
- `coach_state` (TP-8) and `training_picture_today` (#175) read
  `evaluate_phase_gates` for counts only. They list no gate by name, so a
  gate's evidence has nothing to attach to there.
  - The state document's `gates` field is counts by status.
  - Its `evidence` leaves display rules (`phase_gates`) to the tools that show
    them.
  - Today's row 7 already states `phase_gates` with that rule's evidence.
  - If either starts naming gates, it should carry `gate_evidence` for those
    names.
- `evaluate_gate()` returns what it did; a result carries no copy of its
  gate's evidence.
- Transition snapshots stored before this change hold gate results without
  `gate_evidence`. They are memories of what the engine said then, and are
  never re-labelled.

## 2026-12-09: the draft confirm compares programs.revision in its own UPDATE (#111)

Closes the residual of the 2026-12-08 ST-191 entry above. Migration
`20261209070000_draft_confirm_revision.sql`, branch `fix/draft-confirm-revision`.
Supersedes that entry's **Lock mode** paragraph (see below).

**Decision:** `programs.revision integer not null default 0` counts the
changes made to a program's content on the user's behalf. Every function that
changes a program's days, rows or guardrail review bumps it by one, in its own
transaction, on the program row it locks:

- `replace_planned_workout_prescriptions` (`update_planned_workout`): the bump
  IS its program lock now, where it took `FOR SHARE`;
- `repeat_planned_workout_atomic` (`repeat_planned_workout`), under the
  `FOR UPDATE` it already held;
- `write_program_atomic`'s phase append (`upsert_program` with a `phase_id`),
  in the same UPDATE that merges the review;
- `create_planned_workout_atomic` into a chosen program (on the user's behalf
  only ever a draft; the owner path bumps too, under its existing lock);
- `record_program_guardrail_review`, in the UPDATE that writes the review.

The PWA card reads `revision` with the program, before the days, and confirms
in one statement: `update programs set confirmed_at = now() where id = $1 and
confirmed_at is null and discarded_at is null and revision = <loaded>`. Zero
rows is a refusal. The card then reads the row back only to choose its words
("The coach changed this draft since you opened it" while it is still pending,
"no longer waiting for an answer" once decided or gone) and reloads.

**Why it holds under concurrency:** under READ COMMITTED an UPDATE that meets
an uncommitted edit's row lock waits, then re-evaluates its WHERE on the
committed row. An edit that commits before the confirm, or while it waits, has
moved the revision, so the confirm matches nothing. The card reads the
revision first: an edit landing mid-load shows new days under an old revision
(refused), never old days under a new one (accepted).
`scripts/plan-confirm-race.test.mjs` proves each order on real Postgres:
committed between read and confirm; each Claude door in flight while the
confirm waits; and the confirm in flight while an edit waits (ST-191's rule,
unchanged).

**draftRevision is retired.** Its two jobs were the pre-write comparison
(now the UPDATE's) and the key of the "this is my coach's program"
attestation (ST-184). The server revision moves with every change the card
could show (days, dates, labels, rows, the review), so the attestation keys on
it. `DraftDay.rows` existed only for `draftRevision` and went with it. Nothing
computes content in SQL, so there is nothing to hold to shared vectors.

**Lock mode (supersedes ST-191's):** the replacement's `FOR SHARE` cannot be
upgraded to the bump's UPDATE safely: two edits each holding SHARE would each
wait for the other, a deadlock Postgres breaks by failing one. So the bump is
the lock (`FOR NO KEY UPDATE`), taken first, where `FOR SHARE` was. Two Claude
edits to one program now queue on its row for the milliseconds each takes,
instead of running side by side; neither fails and neither bump is lost (the
race test's "queue on the program row" case). It still conflicts with a
confirm and a discard, still does not conflict with the `KEY SHARE` an
insert's foreign key takes, and lock order is still program, then day. The
soak test (six writers, every door, 240 operations) passes with no deadlock or
lock timeout.

**Not bumped, deliberately:**
- *The owner's own day edits* (`apply_plan_edit[_with_delete]`,
  `swap_planned_workout_order`, bare owner-RLS writes). They lock the day and
  never the program, so a bump would lock day-then-program against the
  replacement's program-then-day. An owner's edit is their own approval
  (ST-191).
- *A new program* from `write_program_atomic` starts at 0; no card loaded it
  before it existed. The same-name draft it supersedes is discarded, which
  refuses a confirm sent for it.
- *A replayed operation* (a receipt hit): nothing changes.
- *The confirm and the discard*: a confirm needs a pending row whatever the
  revision; the discard keeps no revision filter (saying no to a draft the
  coach has since changed again is still no, and it is recoverable).

**MCP `confirm_program` is unchanged.** What the lifter approved there is the
model's summary in chat, not a revision a client read; the same model made the
edits it summarised. Residual: an edit from another client (the in-app coach)
landing between Claude Desktop's summary and its `confirm_program` is
confirmed with it. Closing that needs `get_program` to return the revision and
`confirm_program` to take it, which changes the tool's contract; not done here.

**The column:** NOT NULL DEFAULT 0. Nothing inserts programs through PostgREST
(they are inserted in SQL by the two functions above), so no row builder
changes. A future bulk insert that omits the key fails 23502 instead of
storing a NULL no confirm could match; its builder emits `revision` (AGENTS.md,
Bulk inserts). Owner RLS lets the owner write the column like any other of
their own program's: the rule protects the lifter from unseen Claude edits,
not from their own device.

**Sync:** `programs` is in `my_plan`. The column arrived with a default, so
existing rows changed without change entries, and a device would not learn a
program's revision until its next change. The migration ends with
`sync.stream_changed('my_plan', true, ...)`: every device re-pulls the plan
stream once. No native build that syncs has shipped (#43 is unmerged), so in
practice nobody pays it.

**Native must do the same (the #43 branch, not edited here).** (Steps 1 to 3
done 2026-12-22 on `feat/native-iphone-update`, ST-149.)
`StrengthSync/CoachDrafts.swift` today re-reads the draft, compares its own
`CoachDrafts.revision(...)`, and then PATCHes; that has the same window. It
must:
1. decode `revision` (an integer) in `ProgramRow` (its `drafts()` already
   selects `*`) and carry it on `CoachDraft`, read before the days;
2. confirm with one PATCH filtered `id=eq.<id>`, `confirmed_at=is.null`,
   `discarded_at=is.null`, `revision=eq.<loaded>`, `Prefer:
   return=representation`, and treat zero rows as refused: read the row back
   only for the message, then reload the drafts;
3. drop the separate re-read and the client-side revision comparison, and key
   the attestation on the server revision;
4. after this migration, expect one `my_plan` reset on its first pull.

**Rejected:**
- *A confirm RPC that computes `draftRevision` in SQL under the program lock*
  (the issue's option 2). It duplicates the PWA's (and native's) content hash
  in a third language, needs shared vectors to keep them equal, and a
  confirm RPC callable by `authenticated` is one more function to keep off the
  SECURITY DEFINER allowlist.
- *Keeping `FOR SHARE` and bumping at the end of the edit.* The lock upgrade
  deadlocks two edits of one program (above).
- *Bumping from triggers on `planned_workouts`/`prescriptions`.* The trigger
  would UPDATE the program after the function had locked the day, inverting
  the lock order, and it would bump for the owner's own edits, which take no
  program lock at all.

## 2026-12-08: the open-proposal cap covers adaptations, phase changes, annotations and debriefs (#116)

The residual of the ST-183 entry above. `adaptation_proposals`,
`phase_transitions`, `activity_annotations` and `race_debriefs` take coach
proposals in the same shape and were uncapped: `uq_adaptation_proposals_pending`
dedupes only an identical scope, `propose_phase_change` and
`propose_activity_annotation` only an identical row, `propose_race_debrief`
nothing.

**Decision:** the same trigger, `cap_open_proposals()`, rebuilt from its live
definition (TP-6's, which added `zone_sets` at 8) with four more branches
(20261208230000). Same refusal (54000, the
same message and hint); `propose_deload`, `propose_adjustment`,
`propose_phase_change`, `propose_activity_annotation` and
`propose_race_debrief` pass it through `dbRefusal` like the ST-183 tools.

- **The numbers, per athlete:** 8 adaptation proposals (one card per scope by
  the pending index; a deload, a load change per main lift and a running
  change); 6 phase changes (the tool dates up to 90 days ahead: two or three
  planned moves on each side of one season); 10 annotations (a week of
  activities, doubles included, told after a trip: the injury and disruption
  bound); 5 race debriefs (a few races told at once, or one revised twice
  before it was confirmed).
- **What counts is what the athlete sees waiting**, each table's proposals
  view. An adaptation whose window has ended still counts until dismissed
  (`v_adaptation_proposals` lists it as stale): time, not the athlete, makes
  one stale, so excluding them would make the cap a daily rate. A phase change
  counts only against the live plan and a debrief only on a race not discarded,
  because the views hide the rest and nothing could clear them; the guards
  refuse a new row against a superseded plan or a discarded race, so a writer
  cannot step around the count.
- **Exact repeats:** each tool still answers one with the stored row before
  inserting. For adaptations the trigger also lets an insert of a waiting
  scope through uncounted, so `uq_adaptation_proposals_pending` refuses it
  with 23505 and the concurrent-retry path reads the same at the cap.
- **One function, many writers:** parallel branches replace
  `cap_open_proposals()` (TP-6 did, for `zone_sets`, while this was open), and
  deploy applies migrations in merge order, not file order. A validate-db
  check fails when any table the trigger is attached to has no branch in the
  live body, so whichever lands second rebuilds the function, after the other
  in file order, from `pg_get_functiondef`; TP-6's behavioural check (8 zone
  set proposals, then 54000) runs on the chain after this migration.
- **Unchanged:** coach rows stay invisible to every fact view until confirmed;
  the athlete's own writes (confirmed by writing them) are never counted or
  refused; no update path is touched; no column changes, so no synced
  stream's shape changes.

**Residual:** the ST-183 one. The hint says to confirm or dismiss in the app;
the PWA has no screen for these proposals (native renders them), so until
native ships one the owner dismisses rows directly.

## 2026-12-09: Proposal provenance and outcome check-back (TP-9, ST-128)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
sections 5.1, 5.4 and 8. Migration
`20261209080000_proposal_provenance_outcomes.sql`. Branch
`feat/tp9-provenance`. Deferred parts: #188 (outcomes in the state
document), #189 (provenance on the other proposal tables).

**What landed.**
- **Provenance on `adaptation_proposals`**, written by the server at insert:
  `state_doc_sha256` and `state_version`, `prompt_version`, `model_id`,
  `allowed_actions`, `chosen_action_id`, `cited_evidence_ids` and
  `check_back_on`. Nullable with no defaults (spec 8): NULL means written
  before TP-9. The guard (`guard_adaptation_proposal`, rebuilt from the
  replayed chain) pins every one once written, refuses any of them on an
  athlete's own adaptation, and sets `check_back_on` to `ends_on + 7` unless
  the writer gives one (bounded to `ends_on + 2 .. + 56`).
- **The guardrails seam is real.** `lib/provenance.ts` `allowedActionsEngine`
  replaces the `not_evaluated` stub. Every side a draft changes is checked
  against `guardrail_allowed_actions`:
  - a one-lift load change must fall inside the lift's actions (TP-7's
    match, moved inside the engine);
  - a safety hold (block or refer) refuses any increase on its side;
  - a reduction under a hold, and any warning, is `warned`;
  - nothing held is `passed`.
  The stored `guardrail` says what the check found. The list it was checked
  against is stored compactly (ids, bounds, rules; no names, no prose; 32
  actions a side) as `allowed_actions`, with `chosen_action_id`.
- **Evidence ids.** Every evidence item carries a stable id, built from what
  identifies it (`gap.running`, `flag.<lift>.<flag>`, `load.<week>.<side>`,
  `episode.<id8>`), never its position. Both `get_adaptation_evidence` and the
  proposal tools give them. A proposal names the ids it rests on in a new
  required `evidence_ids` (1 to 10). The CHECK `adaptation_evidence_cites`
  holds each one present in the frozen evidence.
- **The prompt version and the model.** The in-app coach writes its
  `PROMPT_VERSION` and `MODEL` on the turn's short-lived token
  (`mcp_tokens.prompt_version`, `model_id`). The MCP server reads them with
  the token, so a proposal made during the turn stores them.
  - A long-lived token cannot carry them (CHECK), and an OAuth client has
    none. Claude Desktop and every other client store NULL and the tool
    result says so: the server does not know their model.
  - `coach_usage.prompt_version` records the turn's prompt (TP-8 left it in
    the log).
  - The turn's log line carries `state_doc_sha256`, so a proposal can be
    matched to the turn that made it.
- **`adaptation_outcomes`**, append-only. One row per confirmed proposal:
  `proposal_id`, `evaluated_on` and a frozen `outcome`.
  - Reads: owner select.
  - Writers: the check-back job only, as the scheduler. `insert` is granted
    to `service_role` so an operator can run the job; no role has `update`
    or `delete`.
  - A trigger refuses any update, and any delete that is not an account
    deletion cascading (`pg_trigger_depth() > 1`).
  - Synced in `my_plan` (new table, backfilled; no re-pull) and exported
    (ordinal 51).
- **The check-back job**, `evaluate_adaptation_outcomes()`. pg_cron runs it
  daily at 10:41 UTC, guarded like TP-6's job. It refuses a signed-in
  session, runs as invoker, and neither function is callable by a client.
  Each confirmed adaptation whose `check_back_on` has come gets
  `adaptation_outcome_measures(proposal)`, frozen. At most 500 a run.
- **MCP** `get_adaptation_proposals` returns each confirmed decided proposal's
  outcome (or null until measured), and one proposal's provenance in full.
  Every entry naming an exercise the caller may not see is dropped
  (`visibleExerciseIds`).

**The measurement set (spec 5.4), version 1.** Windows in the athlete's dates:
`before` the 28 days before `starts_on`, `during` the window, `after` the
complete days to `check_back_on - 1`.
- Every kind: sessions done per window. On a lifting side, finished sessions
  with a live set. On a running side, readable runs, with withheld ones
  counted apart.
- `deload`: per affected lift, the best e1RM in `before` and in `after`,
  their session counts, ±5% of `before` (TP-3's band) and where `after` sits
  (`below`, `inside`, `above`). Also RPE at a fixed load, energy and pain.
- `load_adjustment`: the rep floor as two counts per window (working sets at
  a reps prescription that reached `reps_min`, and all of them), and RPE at a
  fixed load.
- `volume_adjustment`: working sets per window (lifting), readable run
  minutes per window (running), and energy.
- `detraining_replan`: the long run (below), and pain.
- `illness_swap`, `stress_swap`: energy.

**Choices, each the conservative reading:**
- **Citations are a structured list, not text parsed from the explanation.**
  "The explanation must cite at least one id" (5.4) would need a regex over
  prose to enforce, which turns wording into a gate. The ids go in
  `evidence_ids`, the explanation stays the coach's words, and the database
  checks the ids.
- **What may be cited:** an item id or a rule in the frozen evidence, a rule
  id the training state lists as evidence (TP-8 made them catalogue keys for
  this), or a rule bounding the chosen action. A rule from the last two is
  read from the catalogue and frozen with the proposal, so every cited id is
  present in the snapshot.
- **The fingerprint is of the raw document,** as `coach_state` returned it,
  before a reader drops a hidden exercise. Both readers hash the same canonical
  JSON (`canonicalJson`: keys sorted, no whitespace, numbers as JSON writes
  them). A state that cannot be read, or of an unknown version, refuses the
  proposal: NULL means "before TP-9", never "could not read".
- **The model id is the one the coach requests.** Spec 5.4 says "from the API
  response". The proposal tool runs inside that response, before the coach
  has it. `claude-sonnet-5` is a complete model id with no alias and no
  fallback configured, so the response names the same id. A coach that adds a
  fallback must write the answering model instead.
- **`passed` never claims a rule bounded the numbers.** The catalogue has no
  action for a deload, a volume adjustment, a replan or a swap (TP-7). For
  those the check is the safety holds, and the stored note says so. A human's
  draft is warned where a model's is refused (spec 7).
- **Only confirmed adaptations are measured.** A pending or dismissed one was
  never in effect. A row written before TP-9 has no `check_back_on` and is
  never measured. Nothing is backfilled: the guard refuses edits to a
  dismissed row, and the app cannot confirm one yet.
- **One outcome per proposal**, measured once and never re-measured: the job
  skips a proposal that has one, so a set logged later changes nothing stored.
- **The affected lifts:** the proposal's lift, else the four lifts with the
  most e1RM sets in `before`. Each is visible to the athlete under the one SQL
  rule, so the set is fixed by the window, not by today's panel.
- **RPE at a fixed load** is the heaviest load with a rated working set both
  before and since `starts_on`. It reports the hardest and the latest rating
  and how many sets were rated. An RPE is never averaged, and an unrated set
  is never read as easy.
- **The long run** compares the longest readable run since `starts_on` with
  the longest in the 56 days before it. `completed` is yes or no. It is null
  (not evaluable, said) when there is no earlier run, or when a withheld run
  since might be the long run. Never false on a guess.
- **Running measurements use only runs the model may read.** Outcomes reach
  the model through MCP, so a withheld run is counted, never measured
  (`data_origin_policy`, TP-8's rule).
- **Timing the measurements.** `adaptation_outcome_measures` reads
  `v_activity_model_eligibility` three times, each in the LATERAL `OFFSET 0`
  form (#140), so #175's view-perf test finds it. It is timed as the service
  role on the main lifter's latest replan, both sides, under the default
  500 ms budget. It has no RLS probe because no client may execute it.
  #175's test now asks for an RLS probe only from functions anon or
  authenticated can execute, read from the grants, and still requires both
  probes for `training_picture_today`. Granting the function to clients just
  to time it would widen the surface for a read no app makes.
- **Energy** is a mean with its n per time-of-day bucket (TP-4's buckets).
  An empty window is `{mean: null, n: 0}`, never zero.
- **Pain** covers confirmed episodes only: the last check before, and the
  first, the last and the count since. No trend word.

**Not done here:**
- The last three outcomes in the state document (#188). `coach_state` still
  says `"outcomes": "unknown"`.
- Provenance on `season_proposals`, phase-change proposals and `zone_sets`
  proposals (#189). A phase change would cite its `gate_evidence` (#109).
- Temperature 0 for proposal turns: still #179 (the model rejects it).
- Showing outcomes in the app's proposal history waits for the native
  proposal screens. The app cannot confirm a proposal yet.

**Rejected:**
- *Passing the prompt version and model in the MCP URL or a header.* The
  connector sends only the URL and the token, and a query parameter is not
  bound to the token.
- *Storing the whole state document on the proposal.* The fingerprint ties it
  to the turn's log, and the frozen evidence already holds what it cites.
- *An outcome verdict ("worked", "improved") or a percentage change.* Spec 5.4
  and rule 2 forbid both. `below`, `inside` and `above` place a number against
  TP-3's band; they judge nothing.

## 2026-12-09: Fuel capture, server side (TP-10, ST-129)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`,
sections 1 (D3), 3.6, 6.1 and 8. Migration `20261209100000_fuel_capture.sql`.
Branch `feat/tp10-fuel-capture`. The post-run prompt (the preset taps, the gut
tap, making a preset inline) is native UI on ST-101's run detail; this is what
it reads and writes. The coach's fuel rules are TP-11.

**What landed.**
- `fuel_presets`: label (at most 40 characters, one line), `carbs_g` (1 to
  200), `retired_at`. Owner select, insert and update, written only from the
  athlete's own session; no delete policy.
- `activity_annotations.gi_symptoms`: smallint 0 none, 1 mild, 2 moderate,
  3 severe; NULL is not reported. It joins the "says something" CHECK and the
  guard's fixed tuple. `v_activity_annotations` and
  `v_activity_annotation_proposals` gain it (appended, from
  `pg_get_viewdef`); MCP `get_activity` returns it with the annotation.
- `report_prompts.kind` gains `fuel`, and `report_prompts.activity_id`
  (composite key to the athlete's own activity) names the run. A CHECK holds
  that a fuel prompt names a run and no other kind does.
- `v_fuel_history`: one row per run the prompt is for, with the live
  annotation's `carbs_g`, `carbs_g_per_h` and `gi_symptoms`, `prompt_status`
  and `model_eligible`. It is what decides that a run qualifies.
- Sync: `fuel_presets` in `my_endurance`; one `sync.stream_changed` with
  `repull = false` (a new table is backfilled; `gi_symptoms` is nullable with
  no default). Export: `export_catalogue()` appends `fuel_presets` at ordinal
  52, rebuilt from the replayed definition (TP-9's 20261209080000, with its
  `adaptation_outcomes` at 51). This file applies after TP-9's, so a body
  without row 51 would drop that table from the personal export.

**Decisions.**
- **Fuel presets are the second synced setting.** AGENTS.md said settings are
  device-local except `ExercisePref`; it now names both. A preset is
  athlete-defined vocabulary for the prompt, and the prompt can appear on any
  device, so device-local presets would have to be made twice. Unlike
  `ExercisePref` there is no last-write-wins: a row is fixed once written (an
  edit is a retire plus a new preset) and `retired_at` is stamped once by the
  server and then kept. A stale copy replayed from another device, or a
  second retire, is a no-op rather than an error a queue would hold forever.
  Annotations store the total, never a preset reference, so retiring or
  replacing one changes nothing already logged.
- **Presets are written only from the athlete's session**, as screening
  answers are: the MCP server and the coach cannot create one, so a label
  from injected text never sits on the prompt.
- **Presets sync in `my_endurance`**, beside `gear`: the strength app never
  pulls that stream, and strength never waits on endurance.
- **Which runs qualify.** A counted run (a running sport) of more than 90
  minutes, or any activity linked to a live race event dated on or before the
  athlete's today (the `v_race_debriefs` rule). Duration is moving time, or
  elapsed time when the watch gave none: the denominator g/h already uses, so
  the run asked about and the rate shown agree. Elapsed is never shorter
  than moving, so the fallback can only ask about a run that was a little
  shorter, never miss a longer one. Exactly 90 minutes is not "over 90".
- **The prompt never repeats.** `answered` is any fuel answer (`carbs_g` or
  `gi_symptoms`) the athlete confirmed on any copy of the run, even if later
  revised or withdrawn; otherwise any recorded fuel prompt is `skipped` or
  `asked`; otherwise `due` within 7 days of the start, else `not_asked`.
  Seven days covers a late watch sync and a weekend away; older runs,
  including an imported history, are never asked about. A coach proposal is
  not an answer until the athlete confirms it, and saving the sheet with only
  gear or a note is not an answer (the app records a skip when the fuel
  question was left blank).
- **A prompt names its run** with a new nullable `report_prompts.activity_id`
  rather than encoding the run in `scheduled_for`. The table had no subject
  column; the PWA's existing skips carry none and are unchanged.
  `v_event_ask_today` lists its kinds explicitly, so a fuel
  prompt never uses the day's one event-driven ask (spec 6.1); validate-db
  proves it against a control.
- **No mean, so no count.** `v_fuel_history` is per run. A blank is NULL and
  a reported 0 g reads 0 g/h. The rate stays ST-111's
  (`v_activity_annotations.carbs_g_per_h`), read and never recomputed;
  validate-db checks that no base table holds a `_per_h` column. TP-11's
  gut-training median and under-fuelling count will carry their counts.
- **`v_fuel_history` reads `activities`** for `id` and `duplicate_of` only:
  an answer, a skip or a race link made on a copy belongs to the counted run,
  as in the ST-111 and ST-112 views. It joins ST-77's allowlist with that
  reason; every measurement comes from `v_live_activities`.
- **`model_eligible` is carried now** (the fenced probe of #140), so a coach
  read can withhold what the run's file measured (duration, and the rate
  built on it) while keeping the athlete's own totals and taps, as
  `get_race_debriefs` does.
- **The live annotation is read per run, fenced.** Joined whole,
  `v_activity_annotations` (a DISTINCT ON view) was built for every athlete
  before the join; without planner statistics that took 1.8 s as the service
  role and 0.75 s through RLS on the view-perf dataset, over view-perf's
  no-statistics budget. A LATERAL read keyed on `activity_id` (its DISTINCT ON
  column, so the key reaches inside) with `OFFSET 0` takes 40 to 65 ms, with
  or without statistics. view-perf's dataset now answers and skips the fuel
  prompt on the runs it asks about.

**Not done here.**
- The state document's `fuel` field stays `unknown`. It is spec 5.2's "last 3
  long runs" plus the gut-training target, which is TP-11's allowed action;
  TP-11 fills the whole field from `v_fuel_history` with the eligibility rule
  above.
- The coach's `propose_activity_annotation` does not take `gi_symptoms`: a
  0 to 3 level from dictated words would be the coach's estimate. A follow-up
  if dictated gut reports turn out to matter.
- `fluid_ml` and `sodium_mg` stay ST-111's columns, asked for races and race
  rehearsals by the app; the server has no rehearsal marker yet.

## 2026-12-09: Native focus and Garmin frames approved (ST-175, ST-176)

Spec: `docs/superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md`.
Frames: `docs/design-log/2026-12-08-native-frames/`. PR #106.

The owner reviewed the six frame sheets (38 frames, light and dark) and
approved all twelve decisions in spec §8 as recommended. Native screens are
built from these frames; a change to any of the rules below needs a new
entry here.

1. **No season.** A one-time onboarding pick creates a minimal `general`
   season with that lead through `confirm_season`. "Decide later" lays the
   app out as balanced, labelled "No focus set". No per-user focus column.
2. **At-a-glance and Trends order.** Load stays first; Strength and Legs swap
   by lead. This revises training-picture §3.1's "always in this order" for
   the strength lead only.
3. **Tabs.** One fixed tab set (Train · Program · Record · Trends) for every
   lead; the lead sets defaults only.
4. **Week on iPhone** lives at the top of Program, not in a fifth tab.
5. **Balanced double day.** Ordered by planned time when both have one, else
   lift first.
6. **"Not yet" on a transition** dismisses the proposal; the verdict stops
   pointing at it and a quiet season line remains. A gates-only proposal
   stays quiet for that phase (#156).
7. **Effective date of a confirmed transition.** Today by default, shown in
   the sheet and changeable (`phase_transitions.effective_on`).
8. **Conflicting leads in one block** read as balanced and the season card
   says so. A server check that refuses conflicting `block_lead` values in
   one block is a follow-up (GitHub issue filed with this entry).
9. **Modality colour.** Two role aliases, `--mod-strength: var(--accent)` and
   `--mod-endurance: var(--info)`, used only in charts and small modality
   marks; shape carries the meaning, never colour alone. Added at native
   time, not in the frozen PWA.
10. **Map before ST-177.** Activity detail ships without a map (or with the
    placeholder) rather than block ST-179 on route storage.
11. **Predicted finish times** stay off these screens.
12. **Duplicates.** One row per effort with a "2 copies" marker naming the
    copy that counts; tapping it shows both.

The focus rule itself (spec §2) is approved with them: focus is the existing
block lead (`v_phase_state.block_lead`, else `training_plans.lead`), nothing
new is stored or inferred, and only a confirmed phase transition or a change
of season moves it.

## 2026-12-09: coach_state carries the last three outcomes (#188)

GitHub issue #188, a TP-9 follow-up. It closes the first "Not done here" item
of "Proposal provenance and outcome check-back (TP-9, ST-128)" above. Spec
5.2 (`outcomes`: last 3) and 5.4. Migration
`20261209120000_coach_state_outcomes.sql`. Branch `feat/coach-state-outcomes`.

**What changed.**
- `coach_state(uuid)` returns `outcomes`: the athlete's newest three
  `adaptation_outcomes` rows, newest `evaluated_on` first.
  - Each is `{proposal_id, kind, modality, evaluated_on, measures}`, with
    `measures` exactly as the check-back job froze it.
  - With none it is `"none"`, as `season` is, never `[]`.
  - `outcomes` leaves the `unknown` list. The field is additive, so
    `state_version` stays 1 (TP-8's versioning rule).
- `coach_state_capped` gains two steps right after `evidence.detail`:
  `outcomes.older`, then `outcomes` (below).
- Both bodies are `pg_get_functiondef` of the replayed chain (20261209030000's,
  never replaced). Only the named edits differ.
- The readers (`trainingState.ts`, used by MCP `get_training_state` and the
  coach's block) find exercise ids inside outcomes. They drop an outcome that
  names a hidden one, whole; a list left empty reads `"none"`, as SQL says.
  `TRAINING_STATE_READING` and the tool description say what outcomes are.
- The coach's TRAINING STATE renders `outcomes` like every other field: one
  line of compact JSON, after `adaptations` and before `allowed_today`. No
  prose version: the numbers reach the model as frozen, each mean beside its
  n, and a second presentation would be one more thing to keep in step.
- view-perf seeds the job's outcomes for the newest old proposals (8 for a
  main athlete), `adaptation_outcomes` joins `DECEMBER_TABLES`, and the
  `coach_state` probes read them.

**Choices, each the conservative reading:**
- **Compact means the issue's five fields.** The windows, the outcome's
  version and `not_evaluable` stay in `get_adaptation_proposals`. `measures`
  names the lifts each measurement is about (`e1rm`, `rpe_at_load`).
- **Frozen, never recomputed.** The state reads `adaptation_outcomes` as
  stored. validate-db logs a check-in inside an outcome's window: the live
  measurement moves, the state does not. Runs the model may not read were
  counted, never measured, when the job froze them. Nothing is withheld,
  unmasked or computed here.
- **Visibility.** Every `exercise_id` anywhere in the stored outcome passes
  the one SQL rule (`exercise_owners`, as in the rest of the document). An
  outcome naming a lift the athlete may not see is left out whole and the next
  newest takes its place. It is never edited: a frozen measurement with a lift
  taken out would be a different measurement. The readers check again.
- **The cut order (the decision).** The order is now `evidence.detail`,
  `outcomes.older`, `outcomes`, then feel, run domains, anchors, legs, the
  load line, adaptations, gates, flags, strength, season and goal lens as
  before.
  - Outcomes go before adaptations and before every signal from today.
    They are the past, frozen, often the largest field, and
    `get_adaptation_proposals` has them in full. Today's signals and the
    adaptations in force or waiting are what a proposal made today stands on.
  - Two steps, so the newest survives where it fits. `outcomes.older` drops
    the older ones, oldest first, one at a time, until the document fits;
    `outcomes` then cuts the list. An outcome is kept whole or not at all.
  - `"none"` is never cut: cutting it would claim outcomes the athlete does
    not have. `outcomes.older` applies only to a list of two or more.
  - `safety`, `load_week`, `run`, `gaps`, `allowed_today` and the evidence ids
    are still never cut.
- **Measured** in jsonb text, the cap's measure. Measures run from under
  0.1 KB (an illness swap) through 0.35 KB (a load adjustment) and 0.8 KB (a
  one-lift deload) to 2.3 KB (a four-lift deload with three energy buckets and
  two pain episodes).
  - An athlete with little else keeps all three.
  - TP-9's lifter (one lift, a knee, a pending proposal) keeps the newest.
  - A document already near 4 KB names `outcomes` under `truncated`, and the
    coach reads `get_adaptation_proposals`. view-perf's two-year athlete is
    one: its document keeps only the core, as before.
- **Cost.** The outcomes read is 0.3 ms over view-perf's main athlete's eight
  outcomes. The `coach_state` probes measured rls 1,828 ms and service
  1,263 ms at runner scale 0.61 on a loaded Mac, inside the 5 s budget.

**Not done here:**
- A rich athlete's document is at the cap before outcomes (#179 tracks the
  cap's cost). There the state says `outcomes` was cut rather than carry them.

**Rejected:**
- *Outcomes after adaptations in the cut order.* Three outcomes run to
  several KB. Placed later, they would cost today's feel, anchors, legs and
  load line before going themselves.
- *Compacting the measures to fit* (fewer lifts, no energy buckets). The model
  would read an outcome in a shape the job never wrote, and the cap would cut
  spec 5.4's measurement set instead of a decision.
- *An empty list when there is none.* `[]` reads as "nothing happened";
  `"none"` says nothing was measured yet.

## 2026-12-09: Provenance on season, phase-change and zone-set proposals (#189)

GitHub issue #189, a TP-9 follow-up. It closes the second "Not done here" item
of "Proposal provenance and outcome check-back (TP-9, ST-128)" above. Spec 5.4
("the same shape on `season_proposals`, phase-change proposals and `zone_sets`
proposals") and 8. Migration
`20261209160000_proposal_provenance_other_tables.sql`. Branch
`feat/provenance-other-proposals`.

**What changed.**
- **Columns.** `season_proposals`, `phase_transitions` and `zone_sets` gain
  `state_doc_sha256`, `state_version`, `prompt_version` and `model_id`;
  `phase_transitions` also gains `cited_evidence_ids`. All nullable with no
  default: NULL means written before #189. The CHECKs are TP-9's, word for
  word, plus `phase_change_evidence_cites` (below).
- **The writers.** `propose_season`, `propose_phase_change` and
  `propose_zone_set` fill the four on every row they write, through
  `lib/provenance.ts` `proposalProvenance` (TP-9's `stateProvenance` and the
  token's prompt and model). A state that cannot be read refuses the proposal.
  Each result says what was stored (`provenance_note`).
- **Phase changes cite.** `propose_phase_change` takes a required
  `evidence_ids` (up to 10) and runs it through TP-9's `checkCitations`. An id
  may be:
  - a gate in the frozen gate evaluation's `gate_evidence` (#109);
  - a rule a warning on the change names (`guardrail_evidence`, TP-13);
  - a rule id the training state lists, read from the catalogue and frozen
    into the snapshot's `rule_evidence`, TP-9's way.
  An id it does not freeze is refused with the ids it could cite, and so is an
  empty list. The CHECK `phase_change_evidence_cites` holds each stored id
  present in the snapshot.
- **The gate evaluation is frozen for every move from a phase.** Until now
  only an advance or a skip froze one (`guardrail_check_phase_change` evaluates
  the gates for those). An extend, repeat, drop_back or restart now freezes
  `evaluate_phase_gates` of the phase it leaves: the same evaluation
  `get_guardrails` shows, read for the owner. An extend can then cite the gates
  that have not passed. A start moves from nothing and freezes none.
- **The guards** (`guard_season_proposal` from #199's body,
  `guard_phase_transition` and `guard_zone_set`, both never replaced) are
  rebuilt from `pg_get_functiondef` of the replayed chain. Each pins its new
  columns once written. An athlete's own phase change or anchor carrying any of
  them is refused. An engine row carrying a prompt or a model is refused.
  `cap_open_proposals()` is not touched.
- **The nightly job** `propose_zone_set_candidates()` (rebuilt from its
  replayed body) stores the state's fingerprint on every engine row, with
  `prompt_version` and `model_id` NULL. It reads `coach_state` once per
  athlete per run, before their first row.
- **Sync.** `stream_changed('my_plan', false, …)` and
  `stream_changed('my_endurance', false, …)`: nullable columns with no default
  read as absent, so no re-pull.

**Choices, each the conservative reading:**
- **One fingerprint, two runtimes.** The nightly job is SQL and cannot call
  `stateDocSha256`. `canonical_json()`, `canonical_json_number()` and
  `state_doc_sha256()` write `canonicalJson`'s exact bytes: keys sorted, no
  whitespace, strings as `JSON.stringify` escapes them, and each number as
  JavaScript writes the double `JSON.parse` reads (`float8out`'s shortest
  digits, laid out by ECMA-262's rules). validate-db imports
  `trainingState.ts` and requires byte-identical answers. It checks real
  `coach_state` documents, a list of awkward numbers (trailing zeros, 17-digit
  doubles, both exponent switches, -0, beyond a double's range) and a document
  of every string escape. It also reruns the job and hashes each athlete's
  state with the TypeScript. That is the `setLoad` precedent: two copies, one
  rule, a test that fails when they part. Keys sort by code point, which
  matches JavaScript's UTF-16 order for every key without a character above
  U+FFFF (`coach_state`'s keys are ASCII).
- **Once per athlete per run** is the same document as once per row:
  `coach_state` reads confirmed anchors only (`v_zone_sets`), so a pending
  proposal written in the run changes nothing in it. The job's validate-db
  check hashes the state after the run and finds the stored value.
- **A failed state read fails the job, visibly,** as any other error there
  does: a row is never written without its fingerprint.
- **No `allowed_actions` or `chosen_action_id` here.** `guardrail_allowed_actions`
  lists actions for the strength and running sides only. None of these
  proposals is chosen from that list:
  - a season is a draft of the athlete's priorities, checked by
    `guardrail_check_season`;
  - a phase move is judged by its exit gates, frozen in the snapshot with the
    engine's `proposal` (advance, extend_repeat_or_drop_back, continue);
  - an anchor is computed from a test (`zone_set_resolve`).
  A column nothing can fill would read "not recorded" forever.
- **Who cites.** Citations are for a proposal that freezes evidence. A phase
  change does, so it cites. A season draft freezes none, and its basis is the
  athlete's stated priorities. An anchor rests on the athlete's own numbers,
  frozen in `inputs`. The engine is code, not a model, so its rows cite
  nothing.
- **`evidence_ids` accepts an empty list in the schema.** An empty list then
  reaches `checkCitations`, whose refusal lists the citable ids, instead of a
  bare schema error. It is still refused.
- **No athlete check on `season_proposals`.** The table has no insert policy:
  every row is a server draft. validate-db shows an athlete's insert refused by
  RLS, with or without provenance.

**Not done here:**
- Reading the new columns back. `get_season` and `get_zone_sets` show
  proposals as before; `get_adaptation_proposals` is still the only tool that
  shows provenance.

**Rejected:**
- *Hashing `coach_state(...)::text` in SQL.* jsonb's text form is not
  `canonicalJson`. Keys sort by length first, it has spaces, and numbers keep
  their trailing zeros. The same document would get two fingerprints.
- *Moving the hash into SQL for every writer.* The coach's turn log line
  hashes the document its block was built from, in TypeScript (TP-9), and a
  proposal's fingerprint must keep matching it. One canonical form, held equal
  by a test, serves both runtimes.
- *Leaving the engine's fingerprint NULL.* NULL means "written before #189";
  an engine row from today without one would claim to be older than it is.

## 2026-12-09: Fuel and protein coach rules (TP-11, ST-130)

Spec: `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
sections 5.2, 5.3, 6.2, 6.3, 6.5, 7 and 10. Migration
`20261209150000_fuel_rules.sql`. Branch `feat/tp11-fuel-rules`. Builds on
TP-10's `v_fuel_history`, TP-7's allowed actions, TP-13's evidence policy and
the `coach_observations` frozen-evidence rule.

**What landed.**
- **`fuel.gut_training` is an allowed action**, kind `fuel` of
  `guardrail_allowed_actions` (no scope). Inside `ultra.fuelling`'s window
  (`from_days_before`) before an A race of its `min_race_km` or more, it
  offers `gut_training.next` (the default) and, beside a step up,
  `gut_training.hold`. The pure rule is `gr_gut_training`, vectored. Safety
  that holds running holds it; outside the window it is `not_evaluable`, with
  the reason.
- **`fuel.under_fuelling` is an observation** in `coach_observations`: topic
  `fueling`, open, no check-back date, so the coach's context lists it at
  once. A daily job (`observe_under_fuelling`, pg_cron "under-fuelling",
  10:47 UTC) records it. The coach's `record_observation` may record it too,
  citing the rule. Either way a trigger on `coach_observations` accepts it only
  when `fuel_under_fuelling` says `due`, read under the athlete's observation
  lock, and freezes the engine's count into the evidence (`under_fuelling`).
  The pure rule is `gr_under_fuelling`, vectored. A new observation
  supersedes an open earlier one.
- **`protein.target`**, shown and never tracked: `protein_target(user,
  model_read)` gives the g/kg band a day and a meal, and whole grams at the
  latest bodyweight. Nothing is captured.
- **`nutrition.no_tracking`**, a catalogue row with no parameter: calorie
  counting, macro tracking, food diaries, meal photos and protein intake
  capture are refused, so the coach reads the refusal with its four evidence
  fields in `get_guardrails`. validate-db holds that no table or column
  captures intake.
- **`coach_fuel(user)`** is the state document's `fuel` field (spec 5.2):
  the last long runs' g/h, total and gut tap (or `not_reported`), and the
  gut-training actions when active. `coach_state` still says `unknown`: #188
  owned it while this was built, and reading `coach_fuel` there is #205.
- **MCP `get_fuelling`** (read, on for the in-app coach) returns
  `coach_fuel`, `fuel_under_fuelling` and the model's `protein_target`.
  `record_observation` passes the trigger's refusal (23514) through as the
  database's words.

**Every number is a catalogue parameter**, read through `guardrail_param`.
New parameters: `fuel.gut_training.median_runs` 3 (2-5),
`fuel.under_fuelling.repeat_weeks` 6 (4-12), and `protein.target`'s 1.6 and
1.8 g/kg a day and 0.3 and 0.4 g/kg a meal. TP-1 kept the first two in the
summaries until the piece that computes them needed them. The window, the
42.2 km and the 90 g/h ceiling are `ultra.fuelling`'s. The CONVENTION ones
keep the ST-181 marker. The gut tap's cut points (0-1 up, 2 hold, 3 down) are
the 0-3 scale's own words: the rule's definition, as TP-7's one-RPE margin.

**Choices, each the conservative reading:**
- **Protein is MODERATE, not CONVENTION.** Spec 6.3 tags the band STRONG
  (1.6) and MODERATE (1.8), and the evidence policy says never label studied
  evidence "not tested in studies". The row takes the weaker of the two. Its
  numbers are fixed defaults with no override bounds (only CONVENTION rows have
  bounds), so the athlete cannot move them; the owner confirms them with the
  ST-181 list.
- **The step needs a known intake.** "+10 after gut <= 1" steps up only when
  the latest long run also reported its carbohydrate. A tap with no intake
  holds. Gut 3 steps down whatever was reported. With no reported run, the
  target is the start with no step.
- **The median** is of the last `median_runs` long runs (`v_fuel_history`'s
  over 90 minutes) with carbohydrate reported, rounded to 0.1 g/h like the
  rate. `median_n` is its count. A reported 0 g is an answer and counts. The
  target is clamped to [0, ceiling] and says when the ceiling cut it.
- **The ceiling** is the race's live plan (`race_plans.fuelling
  .carbs_g_per_h`), else `ultra.fuelling.max_g_per_h`. Only the athlete writes
  race plans (no service-role writer), so a plan above 90 is the athlete
  asking.
- **"Fires" means 3 of the last 5 runs of 2 h or more with carbohydrate
  reported, strictly under 30 g/h** (30.0 is not under). With fewer than 5
  such runs, 3 under still holds; 2 never does. A short run, or one with only a
  gut tap, never counts.
- **Twice is refused in SQL, for every writer.** The trigger, not the job,
  holds the throttle. It counts any row citing the rule (the engine's
  `engine_rule` marker, or `fuel.under_fuelling` in `rule_evidence`), except a
  PERSONAL finding (`basis personal_evidence`), which cites a rule it would
  tune.
- **A pattern must be current.** An observation also needs a counted run
  newer than the last observation and from inside the repeat window
  (`stale` otherwise). Without that, the first daily run would record a
  year-old pattern, and the same five runs would be restated every 6 weeks
  after the athlete stopped running long. This is a reading, not a new number:
  it reuses `repeat_weeks`. The owner confirms it with ST-181.
- **What a model may read.** g/h is built on the run's file (its duration).
  `coach_fuel` and `fuel_under_fuelling` are model reads, so a run the model
  may not read keeps its total and gut tap and withholds its g/h. The action
  carries `model_eligible` (every run in its median may be read), and
  `coach_fuel` withholds its g/h figures otherwise, as `coach_state` withholds
  the long run. The under-fuelling count is evaluated over the actual last
  runs, and one the model may not read withholds the count and records nothing
  (`withheld`): counted, never measured (TP-9). Evaluating the readable runs
  alone could skip newer runs that disagree. `protein_target(user, true)`
  reads `v_bodyweight_model`.
- **Deleting an observation** is the athlete's choice (owner delete policy):
  the rule may be recorded again on a newer run. No append-only marker was
  added for this.

**Not done here:**
- The state document's `fuel` field in `coach_state`: #205, not
  `copilot-ready`.
- Showing protein "once when a strength development block starts" and the
  native fuel surfaces: the app's (TP-14, TP-15) and the coach's. The read is
  `protein_target`.
- Spec 6.2's race-plan and debrief comparison and the "drink to thirst"
  language are coach-prompt work outside ST-130.
- AGENTS.md is 21 words under its budget and gains nothing; the rules are in
  `docs/rules/endurance-and-wellbeing.md` (Fuel rules).

**Rejected:**
- *Gut training inside kind `running`.* It is not an alternative to `long_run`
  but a figure for the same run, and `coach_state` would have shown its id
  with no number while #188 changes that function.
- *Only the job may record the observation.* TP-13 built `record_observation`
  for it ("the existing observation path"); the trigger makes both paths one
  rule.
- *Counting the readable runs alone* toward under-fuelling. See "What a model
  may read".

## 2026-12-09: Row 7 stays quiet after Not yet (#156)

Approved: native-focus decision 6 (entry above, "Native focus and Garmin
frames approved"); spec `docs/superpowers/specs/2026-12-08-native-focus-and-garmin-frames.md`
§4 X4. Training-picture spec §3.1, row 7. Migration
`20261209140000_row7_not_yet_quiet.sql`. Branch `fix/row7-not-yet-quiet`.
Closes TP-5's "Left open" item (#156).

**Where a "Not yet" is recorded.**
- **A coach's proposal:** `phase_transitions.dismissed_at`, as before (only
  the athlete dismisses, `guard_phase_transition`). It is now read.
- **A card that fired from the gates alone:** a `report_prompts` row of the
  new kind `phase_advance`, `skipped = true`, naming the phase in the new
  column `report_prompts.phase_id`. No new table, no per-user setting.
  - `report_prompts` already records asks and skips, and TP-10's fuel prompt
    uses it the same way: a recorded skip keeps a prompt from repeating.
  - The column is needed. Two tracks can each have a phase ready on the same
    day and the card names one of them; the time alone cannot say which.
    `phase_id` is a composite key to the athlete's own phase (`on delete
    cascade`). A CHECK holds that a `phase_advance` prompt names a phase and
    no other kind does. The kind CHECK is rebuilt from TP-10's replayed list
    with `phase_advance` appended; TP-10's "only a fuel prompt names a run"
    is untouched and keeps `activity_id` null here.
  - Not an athlete-written dismissed transition: an athlete's
    `phase_transitions` row is confirmed on insert
    (`phase_transitions_athlete_confirmed`), and that table is phase state.
    A "Not yet" changes no state.
  - Only from the athlete's own session (`guard_phase_advance_prompt`, as
    for a dismissal): the service role, so the MCP server and the coach,
    cannot answer "Not yet" for them or change the answer.
  - `skipped = false` is an ask, not an answer; only a skip quiets row 7.
  - `phase_id` is nullable with no default, so a PostgREST bulk insert of
    any other kind that omits it writes NULL, which is right. No row builder
    changes.
- **Sync: none.** `report_prompts` is in `sync.never_sync` (20261208010000,
  "server-side prompt scheduling"; TP-10 kept it there). No stream's shape
  changes, so the migration has no `sync.stream_changed`. The device that
  wrote the Not yet holds it in its outbox until it lands; every device
  reads the quiet through `training_picture_today`.

**"Something changes", precisely.** A Not yet counts for a current phase
when it names that phase and was said in the phase's current run: after the
confirmation of the transition that began the run (the confirmed transition
into the phase, other than an extension, effective on `v_phase_state`'s
`phase_started_on`), and on or after that day. A prompt is said at
`responded_at`, else `scheduled_for`, never later than now; a dismissal at
`dismissed_at`. The newest such Not yet stands, and row 7 stays quiet for the
phase until:
1. **a new phase starts:** the phase is no longer current (an advance, skip
   or drop back, or a new season), or a new run of it (repeat, restart, drop
   back into it) is confirmed after the Not yet and in effect; or
2. **a new gate passes:** a gate of the phase passes today that did not pass
   on the day the Not yet was said, as `evaluate_phase_gates` measures that
   day (the same gates, matched by list and position, from the same run
   start).

Not a change: time passing, the same gates still passing, a gate that passed
then failing and passing again, an extension, a deadline (`at_max`). Gates
are measured by the day, so a gate that first passes later on the same day
as the Not yet is not new. A Not yet said after row 7 returns starts again
from its own day.

**The verdict.** `training_picture_verdict` (from #155's replayed body): a
phase fact whose `not_yet_on` is set (the day of the standing Not yet, or
null) never matches row 7. The phase is quiet, not ranked lower, and is not
in `rows` or `also`. `vectors/server/training_picture_verdict.json` gains
five cases. `training_picture_today` (from #175's replayed body) sets
`not_yet_on`; only its ROW 7 loop changes, and #175's two fenced statements
are untouched. The Today JSON gains no key: the season sub-line keeps the
phase, and the season card still reads `evaluate_phase_gates`. Rows 1-6, 8
and 9 read nothing new; validate-db shows a red flag still winning over a
quiet phase.

**Choices:**
- **Which coach proposals count:** a dismissed `advance` from the phase,
  on the live plan. A dismissed extension, repeat, drop back or skip says
  something else (stay longer, go back, jump ahead), so row 7 still fires
  after one (validate-db, for an extension).
- **Re-measured, never stored.** What passed on the day of the Not yet is
  `evaluate_phase_gates` as of that day, not a snapshot: no derived value is
  stored, and the client never says what passed. It costs one more
  evaluation, only when row 7 would fire and a Not yet stands. Two index
  probes per current phase run on every read, so view-perf's
  `training_picture_today` probes time them.
- **Known limit, fixed (#203).** `key_session_done` passed on a race's
  linked activity, or a strength test's sets on its day, whatever date it
  was evaluated for, so a key session done after the Not yet read as passing
  on its day too, and did not bring row 7 back. The gate evaluator, not this
  rule, was the place to fix it: `20261209180000_key_session_gate_date.sql`
  (branch `fix/key-session-gate-date`) replaces `evaluate_gate` from its
  replayed body (20261207060200's, not replaced before) with only that
  gate's pass condition bounded by the evaluation date (`event_on <= p_on`).
  Evaluated before its day, a done key session now reads `waiting`, as any
  key session still to come does; on and after its day it passes as before,
  so for today nothing changes. A key session done after the Not yet now
  brings row 7 back. Every other gate, `evaluate_phase_gates` (#109's
  `gate_evidence` included) and the grants are unchanged; validate-db
  compares the two bodies branch by branch and over every phase on file.
  Still by the day: a key session on the same day as the Not yet passes on
  that day, so it is not new.

## 2026-12-09: coach_state carries a standing Not yet (#206)

GitHub issue #206, a #156 follow-up. Migration
`20261209170000_coach_state_not_yet.sql`. Branch `fix/coach-state-not-yet`.
#156 quieted Today's row 7 after the athlete's "Not yet", but `coach_state`
still reported the gates as ready, so the in-app coach could propose the same
advance again, and Today then showed it as row 6.

**What changed.**
- #156's "does the Not yet still stand" moved, unchanged, out of
  `training_picture_today` into two invoker functions, and both readers call
  them:
  - `phase_not_yet_said_on(user, phase)`: the day of the newest Not yet said
    in the phase's current run, or null (none, or the phase is no longer
    current). A new phase or a new run clears it here.
  - `phase_not_yet_on(user, phase, gates)`: that day while no gate in `gates`
    passes that did not pass on it. `gates` is the phase's evaluation today,
    which both callers already hold; an evaluation of another phase is
    refused (22023). The whole rule.
- `training_picture_today`'s row 7 calls `phase_not_yet_on` under the same
  condition as before (ready, a gate passed, a next phase). Its JSON is
  unchanged: validate-db compares it with #156's own body, loaded from its
  migration, at every step of the #206 fixtures and for #156's athletes, and
  view-perf's #175 parity test compares it with TP-12's. The two index probes
  now run only when row 7 would fire. #175's fenced statements are untouched.
- `coach_state` returns `not_yet`: `"none"`, or one `{phase_id, track, on}`
  per current phase of the confirmed season whose Not yet stands. It is
  computed in the gates statement, from the evaluation the gates line shows.
  The field is additive, so `state_version` stays 1.
- Both bodies are `pg_get_functiondef` of the replayed chain (#156's
  20261209140000 and #188's 20261209120000, neither replaced since; TP-11
  changed neither). Only the named edits differ.
- The readers render `not_yet` on the line after `gates`
  (`TRAINING_STATE_FIELDS`). `TRAINING_STATE_READING` and the
  `get_training_state` description say what it is. The prompt's context-block
  rules tell the coach not to propose advancing from a listed phase, or ask
  again, unless the athlete asks to move on (`PROMPT_VERSION` 2026-12-09.2).

**Choices, each the conservative reading:**
- **Its own field, never cut, not inside `gates`.** The issue's example put
  `not_yet_on` beside the gate summary; rendered on the next line, it is.
  Inside `gates`, the cap would take it with the gates at step 10. The
  documents that reach the cap (a season and a long log, #179) belong to the
  athletes most likely to have a phase to say Not yet to. A standing answer
  is something every proposal must respect, like the other never-cut fields.
  It costs 93 bytes a phase in jsonb text (120 when withheld), at most four
  (the gates line's cap), or 19 bytes for `"none"`.
  - `coach_state_capped`'s body is unchanged: it cuts only the keys it names.
    Its comment now names `not_yet` among what is never cut.
- **Asked for every phase on the gates line, not only a ready one.** Today
  asks only when row 7 would fire: the card is all it changes. The coach can
  propose an advance whenever the engine allows it, so the document asks for
  each phase. The extra evaluation, of the day it was said, runs only when a
  Not yet was said in the current run.
- **A phase whose gate results are withheld** (a running phase with a run the
  model may not read since it began, TP-8). "A gate passed since" is read
  from those results, so the document cannot say it either way.
  - The entry carries the Not yet said in the current run, marked
    `gates_since: "withheld"`. Only a new run clears it.
  - The model learns nothing from a withheld run, and the coach keeps to the
    athlete's word.
  - Today, the athlete's own read, still applies the whole rule and brings
    row 7 back when a gate passes. validate-db pins both sides.
- **Which phases:** the confirmed season's current phases, the gates line's
  list. An unconfirmed season has no gates line and `not_yet` is `"none"`.
- **Rejected:**
  - *A second copy of the rule in `coach_state`:* two copies drift.
  - *The full rule on a withheld phase:* a Not yet that vanished would tell
    the model that a gate passed over a run it may not read.
  - *Leaving withheld phases out:* a runner whose watch data is not cleared
    would get the same advance proposed again, the bug this fixes.

**Not done here:** a skip past the phase is still proposable after a Not yet.
#156 counts only a dismissed advance, and the prompt names advancing.

## 2026-12-09: coach_state carries fuel (#205)

GitHub issue #205, a TP-11 follow-up. It closes the first "Not done here" item
of "Fuel and protein coach rules (TP-11, ST-130)" above. Spec 5.2 (`fuel`:
"Last 3 long runs: g/h, gut 0-3 or not_reported; the gut-training target if
active"). Migration `20261209190000_coach_state_fuel.sql`. Branch
`feat/coach-state-fuel`.

**What changed.**
- `coach_state(uuid)` returns `fuel` as `coach_fuel(user)`, whole: the last
  `median_runs` long runs (g/h, carbohydrate total and gut tap 0-3, each or
  `not_reported`) and `gut_training`: the target's actions while an A race is
  inside `ultra.fuelling`'s window, `"none"`, or the safety rule holding it.
  - `fuel` leaves the `unknown` list. The field is additive, so
    `state_version` stays 1 (TP-8's versioning rule).
  - The rules bounding the gut-training actions (`fuel.gut_training`,
    `ultra.fuelling`) and any rule holding them join `evidence`, after the
    strength and running ones.
- `coach_state_capped` gains one step, `fuel`, after the outcomes and before
  `feel_14d` (below).
- Both bodies are `pg_get_functiondef` of the replayed chain (#206's
  20261209170000 for `coach_state`, #188's 20261209120000 for the cap;
  neither replaced since). Only the named edits differ. `coach_fuel` is
  unchanged, its shape included.
- The readers already rendered `fuel` in the spec's place
  (`TRAINING_STATE_FIELDS`, between `feel_14d` and `gaps`; it names no
  exercise). `TRAINING_STATE_READING` and the `get_training_state`
  description now say what it is, and name `get_fuelling` among the tools
  that hold what the cap cut. The prompt's context-block rules gain one
  paragraph: give `gut_training.next` or the hold beside it, never another
  g/h, and never read `not_reported` as zero (`PROMPT_VERSION` 2026-12-09.3).
- view-perf: the `coach_state` budget's reason names `coach_fuel`, and a new
  probe, `coach_state, A race ahead (rls)`, times the document on the active
  gut-training path (the dataset has no A race inside the window).

**Choices, each the conservative reading:**
- **Read, never recomputed, never unmasked.** `coach_state` calls
  `coach_fuel` and passes its answer through. `coach_fuel` is already a model
  read: a run the model may not read keeps its total and gut tap and withholds
  its g/h, and the target's figures are withheld unless every run in its
  median may be read. validate-db puts a Garmin long run at the median and
  holds that neither its rate nor the target built on it appears anywhere in
  the document, for the athlete's own read and the service role's.
- **The cut order (the decision).** The order is now `evidence.detail`,
  `outcomes.older`, `outcomes`, `fuel`, then feel, run domains, anchors, legs,
  the load line, adaptations, gates, flags, strength, season and goal lens.
  - Fuel goes before today's signals. It is the athlete's last long runs as
    reported and, only inside `ultra.fuelling`'s window before an A race, a
    g/h figure for the next long run. `get_fuelling` returns it whole, one call
    away. No stored proposal stands on it: `propose_adjustment` never reads
    it, and the long run's own action stays in `allowed_today`, never cut.
    Feel, run domains, anchors, legs and the load line bear on every proposal.
  - It goes after the outcomes, the frozen past (#188): its target is about
    the next run.
  - One step, whole. The field is small and the target carries its own basis
    (the median, its count, the last gut tap), so a split would save little
    and give both readers a half-cut shape.
  - `coach_fuel`'s empty form, `{"long_runs": [], "gut_training": "none"}`,
    is never cut, as #188 never cuts `"none"`: `"truncated"` would claim
    fuelling the athlete has not reported and send the coach to
    `get_fuelling` for nothing.
  - `safety`, `load_week`, `run`, `gaps`, `allowed_today`, `not_yet` and the
    evidence ids are still never cut.
- **Measured** in jsonb text, the cap's measure. The empty form is 41 bytes;
  two long runs and no target 208; three runs and an active target with both
  actions 668 (the runs 204, the target 431).
  - A quiet athlete inside the window (a 50 km A race, three long runs,
    nothing else) is about 4.6 KB before the cap and loses only the citation
    text (3.66 KB). Without fuel the same document fit whole at about 4.0 KB.
    The ultra lens and the long-run action already cite seven rules.
  - validate-db's rich TP-8 athlete, given one reported long run, loses fuel
    right after the citation text, as the order says.
- **Evidence.** The target's rules keep their four fields wherever the
  citation text fits. Where it is cut, as for the quiet athlete above, each id
  keeps its tag and risk and `get_guardrails` has the source and population.
  With no target, `fuel.gut_training` is not cited.

**Rejected:**
- *Fuel never cut, like `allowed_today`.* No tool stores a proposal from it,
  and the never-cut core of a rich athlete already fills the cap (view-perf's
  two-year athlete keeps only the core, #179). Another 0.45 KB there could
  break the 4 KB cap.
- *Fuel after today's signals.* It would cost feel, anchors, legs and the
  load line, which every proposal reads, before a figure one call away.
- *Two steps, the runs first and then the target, as outcomes have.* See "One
  step, whole" above.
- *Cutting the empty form.* See above.

**Not done here:** `planned_runs` is still `unknown`.

## 2026-12-09: Owner decisions, taken as recommended

The owner asked for the orchestrator's recommendation to stand on every open
decision ("take your recs on all the decisions"). Each line below is now a
decision; build work it implies is tracked under the issue named.

**Training picture placeholders (ST-181, spec 2026-12-07 section 10).** Every
placeholder ships as the CONVENTION catalogue row already built, with its
bounds: progression +2.5% lower / +1.25% upper, -5% after 2 bad exposures; a
tie at exactly the target RPE holds (TP-7); zone-change thresholds CS 2.5%,
HR 3 bpm, at least 2 independent runs; coverage cutoff 70%; estimate 28-day
median from at least 5 rated sessions; usual range 6 prior weeks, at least 3
qualifying; AeT bands Z2 = AeT - 10% to AeT; gut training starts 45 g/h (median
of the last 3 reported long runs when they exist), steps +/-10 g/h, steps up
only when that run's intake was reported; under-fuelling below 30 g/h on 3 of
the last 5 reported runs of 2 h or more, at most every 6 weeks, and only on a
current pattern; protein 1.6-1.8 g/kg a day and 0.3-0.4 g/kg a meal, tagged
MODERATE and fixed. Section 10's questions:
1. Finish offers an optional session RPE for a lift; `rpe_recorded_at` is kept
   and a rating more than 24 h after `ended_at` reads as late, never dropped
   (native Finish).
2. Long runs offer two optional taps, legs and breathing (native).
3. No weighted eccentric dose yet: raw descent stands in.
4. AeT comes from the drift test by default; DFA-alpha1 (#145) waits until
   chest-strap use is confirmed.
5. Power defaults to the watch's native source and stays descriptive until
   repeat consistency on the athlete's own runs is checked.
6. `exercise_pattern()` stays a heuristic; it becomes a seed-generated column
   only if it misplaces lifts. Never per viewer.
7. Withdrawing screening stamps `withdrawn_at` as built, and a withdrawn set
   may also be deleted by its owner on request: a delete policy limited to
   withdrawn rows (the second after `bodyweight_log`).
8. Asked for 120 g/h, the coach notes cost and gut risk once and never refuses.
9. The Roche/SWAP primary sources stay a research note.

**Other open decisions.**
- **Target RPE (#143):** `prescriptions` gains a nullable target RPE on the
  `pwa/src/lib/rpe.ts` scale. Never required; a null stays null; the
  progression table reads it when present.
- **Existence oracle (#99):** new custom exercises get a server-made id that
  cannot be guessed, created and claimed in one function; a direct
  `exercise_owners` insert may claim only a row the caller just created; every
  "not yours or not there" answer is the same. Existing ids are unchanged.
- **Coach settings (#179):** no temperature requirement (the model refuses
  it; determinism comes from allowed actions and provenance); 10 km and
  marathon lenses are added; the 4 KB cap and its cut order stay.
- **One lead per block (#199 follow-up):** the conflict check compares
  effective leads, `coalesce(block_lead, training_plans.lead)`.
- **Exit-gate evidence (#109):** `long_run_reached` stays CONVENTION with risk
  `tissue`; `no_red_flags` moves to risk `health`. The wording stands.
- **Next-up label (#190):** after a round closes, the label and the open card
  move to the next round's first member, as the paired round UI does.
- **Shared exercise edits (ST-20):** option B, a `LIBRARY_EDITORS` secret on
  `mcp-server` that names nobody by default; `enable_signup = false` is pinned
  in `supabase/config.toml` beside the dashboard switch (ST-173).
- **GPS routes (ST-177):** one simplified route per activity, owner-only by
  RLS, start and end trimmed for privacy, never sent to the coach or any model.
  ST-178 builds it.
- **Issue register (ST-186):** the register stays the evidence record for the
  audit's consequences; it takes no new entries; new findings go to GitHub
  issues and Linear, and the register changes only when one of its entries
  closes.
- **Worker readings accepted as built:** TP-2 and TP-5 judgment calls, the
  TP-12 screening question wording, #155 and #109 evidence wording.

## 2026-12-09: Shared exercise edits need a listed library editor (ST-20, BE-022)

Implements the owner's choice of option B in "Owner decisions, taken as
recommended" above, from the options memo
`docs/superpowers/archive/specs/2026-12-08-st20-shared-exercise-edits-options.md`.
Register BE-022 (source MCP-1). Branch `feat/library-editors-gate`.

**What changed.**
- `update_exercise` changes a shared row (any `source` but 'custom') only for
  a caller named in the `LIBRARY_EDITORS` secret on `mcp-server`: user UUIDs
  separated by commas. Unset or empty means nobody, which is the default, so
  at run time this is option D until the owner names someone.
- The parse fails closed (`lib/libraryEditors.ts`). Each entry is trimmed and
  compared in lower case, as `COACH_ALLOWED_USERS` is; an entry that is not a
  well-formed UUID names no one, so `*`, `all` or a typo can never mean
  everyone. It is read per call from the environment, never cached at module
  scope.
- The check runs after `canSeeExercise` and before anything is written.
  Another account's custom row still reads as unknown, whether the caller is
  listed or not: the list never widens reads. The refusal says only that a
  shared row is shared, which every account can already read, and it names
  the per-account remedies (`set_exercise_note`, `add_exercise`, the
  exercise's settings in the app) and "ask the operator". It does not name the
  secret.
- Unchanged: the ephemeral refusal comes first (a listed account's in-app
  coach is still refused, and `update_exercise` stays off at the connector);
  owners edit their own custom rows, `instructions` included; `instructions`
  stays refused on every shared row, editors included; an editor's change
  re-tags a seeded row 'edited' (never 'custom') and stamps `updated_by`, and
  nothing writes `exercise_owners`.
- Coverage: `update_exercise` is the only MCP path that writes a shared row.
  `delete_exercise` refuses every shared row for everyone, `add_exercise`
  inserts only 'custom' through `add_custom_exercise`, every other
  `exercises` access in the edge functions is a read, and no database
  function updates `exercises` at run time.

**RLS needed no change.** `exercises_update_own_custom` (20260827180000,
latest text 20261207051000) is the only UPDATE policy on `exercises`. Its
USING wants `source = 'custom'` and an owner row for `auth.uid()`; its WITH
CHECK keeps the row 'custom'. So `authenticated` cannot update a shared row,
by plain update or by upsert, and cannot re-tag its own row shared. A new
validate-db check ("ST-20: ...") asserts the single policy and each path for
all three shared sources. No migration.

**Sign-up.** The decision's other half, `[auth] enable_signup = false` in
`supabase/config.toml` beside the dashboard switch (ST-173), was already
pinned by #93 (2026-12-08, above), with its comment citing ST-169 and ST-173.
Nothing changes here. The Supabase GitHub integration does not push
`config.toml` auth settings to production: on a merge to `main` it applies
migrations and deploys the functions the file declares, and ignores API and
Auth settings unless a `[remotes]` block names the project, which this file
does not. The pin reaches production only through
`scripts/push-auth-config.sh`, which refuses to push without it.

**Why not share the coach's parser.** `parseAllowlist` returns `null` for
unset, which the coach turns into 503, and keeps any string. Here unset must
mean nobody while every other tool keeps working, and only UUIDs may count.
The coach's helper is left as it is.

**Rejected:** a `library_editors` table (storage choice 2 in the memo); it
needs a migration for a list the owner may never fill, and the secret is the
memo's recommendation. A column on `user_config`, which its subject could
set. Deriving editors from `updated_by`, which nothing may branch on.

## 2026-12-09: The MCP timezone is cached per request; feedback takes a retry key (ST-37, ST-38)

Register `BE-037` and `BE-043`, deferred since 2026-10-03, done after the
owner's go. Spec:
`docs/superpowers/archive/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md`.
Branch `fix/mcp-tz-cache-feedback-idempotency`.

**Timezone (supersedes the isolate-lifetime cache in "2026-08-27 'today' is
one date" above).**
- What changed: `lib/dates.ts` `appTz` caches the zone for one request, in a
  `WeakMap` keyed by the per-request `Db` handle. Each entry records the owner
  it was read for, and a lookup for any other owner is a miss.
- The bound: a committed change to `user_config.tz`, or to the `app_config`
  default, is used by every request that starts after it. A failed read or an
  unusable zone is not cached.
- Why not a module-scope TTL: the old `Map<ownerId, tz>` was keyed correctly
  but broke the MCP identity rule that nothing derived from a user id is
  cached at module scope. It also never evicted. Any TTL leaves this server's
  "today" disagreeing with `app_tz(user_id)` in the views, which is the defect
  the August decision fixed.
- The cost: one `app_tz` RPC per request that needs a date, shared by
  every caller inside it.
- Found on the way: three `evidence_policy.test.ts` assertions listed every
  RPC call. They passed only because an earlier test had cached the zone, and
  one failed when run alone on main. They now assert the catalogue calls.

**Feedback retry key.**
- What changed: `submit_feedback` takes an optional `operation_id`, backed by
  `feedback.operation_id` and `unique (user_id, operation_id)` (migration
  `20261209200000`). It follows `upsert_program` and
  `repeat_planned_workout`. It is not named `request_id`, because the
  guard's error text already gives the model a server `request_id`.
- Insert first. A conflict on that constraint reads the owner's own row. The
  same report returns its id with `replayed: true`. A different report under
  the key is refused, never merged.
- No title matching. `source` is not compared.
- `feedback` is never synced, so there is no `sync.stream_changed`.

**Rejected:**
- *A per-isolate TTL for the timezone (60 s, 5 min).* See above.
- *Returning the first id when a key is reused for different content.* It
  would silently drop a report the caller meant to file.
- *A partial unique index (`where operation_id is not null`).* NULLs are
  already distinct in a full constraint, and a named constraint is what the
  tool matches on a conflict.

## 2026-12-09: the in-app coach's tools are a reviewed allowlist (ST-39, BE-055)

**Decision:** the coach's `mcp_toolset` is OFF by default
(`default_config: { enabled: false }`) and turns on only `COACH_ALLOWED_TOOLS`
in `supabase/functions/coach/lib/disabledTools.ts`, each entry with the reason
it was reviewed in. The eight reviewed-off tools are still named
`enabled: false` too. This is the review AGENTS.md asks for before the coach's
disabled tools change ("not to be changed casually"); the owner approved it
on 2026-12-09. Spec: `docs/superpowers/archive/plans/2026-12-09-coach-allowlist-and-grant.md`.

**Why:** under the deny-list a tool the MCP server registered was on for the
in-app coach unless someone remembered to turn it off. ST-140 made that loud
for destructive tools only (`forget` had been on because nobody decided). A
non-destructive tool can still widen what injected text in a screenshot can
reach, so the default should be the safe one.

**The surface did not change.** The allowlist is the 59 tools the coach had
at `d03bf05`: 67 registered minus the 8 disabled. A one-off comparison read
origin/main's request and this branch's request with the connector's
resolution over the real `tools/list`: identical sets, and an unlisted probe
tool on under the old request and off under the new one.
`coachSurface.test.ts` pins `allowed = registered - disabled`.

**Every registered tool must be classified.** The test fails on a tool in
neither list, so a tool built for the coach is not silently missing (a
quieter failure than a hole, but one nobody would notice with CI unreliable).
At run time the connector default is the backstop: the MCP server can deploy
through the Supabase integration before the coach function deploys through
`deploy.yml`, and in that window a new tool is off for the coach.

**Both layers kept.** `refuseIfEphemeral` still refuses the coach's token in
code for `confirm_program`, `confirm_training_plan`, `update_exercise`,
`delete_exercise`, `forget`, `update_memory`, `set_training_plan` with
`confirm_change`, and `delete_program` on a confirmed program. The test now
drives every disabled tool but `delete_program` through the real handler as
the coach (`tools/delete_program.test.ts` covers that one, whose refusal
follows its lookup).

**Rejected:**
- *Allowlist without the partition test* (unlisted tools simply off). Safe,
  but the next tool written for the coach would be missing with a green CI.
- *Renaming `disabledTools.ts`.* AGENTS.md, the rules, the register and
  comments in three MCP server files cite the path, and other branches are
  editing those files. The file says why it keeps the name.
- *Dropping the explicit `enabled: false` entries.* Redundant under the
  default, but they keep the eight off if `default_config` is ever lost.

## 2026-12-09: coach_enabled is not executable by anon (ST-55, BE-100)

**Decision:** `20261209210000_coach_enabled_not_anon.sql` revokes EXECUTE on
`coach_enabled(uuid)` from PUBLIC and anon and grants it to `authenticated`
and `service_role` explicitly.

**Why:** 20260907020000 revoked anon's explicit grant only; anon inherited
EXECUTE through PUBLIC (`=X/postgres`), the purge_expired_mcp_tokens trap.
Low consequence: the function is SECURITY INVOKER, `coach_access`'s only
policy is `to authenticated`, so an anonymous call answered the default `true`
for any id. No anonymous caller exists, so the endpoint should not.

**Who still calls it:** nothing in the PWA, the native apps or an Edge
Function (they read `coach_access` directly). psql and any signed-in reader
can, and `scripts/view-perf.mjs` times it as `authenticated`. The explicit
grant matters: without PUBLIC, a role that had EXECUTE only through PUBLIC
(service_role in the PGlite harness) would lose it.

**Production was not checked** from this branch, which has no production
credentials. The plan carries the read-only `has_function_privilege` query to
run before and after the deploy.

## 2026-12-09: Owner decision follow-ups: effective lead, gate risk, 10k/marathon lenses, screening delete

Branch `feat/owner-decision-followups`. Builds four lines of "Owner decisions,
taken as recommended" (above). One migration each, 20261209230000 to
20261209233000; every replaced body is `pg_get_functiondef` of the replayed
chain.

- **One lead per block compares effective leads (#199 follow-up,
  20261209230000).** A phase's lead is `coalesce(block_lead,
  training_plans.lead)` (a draft: `season_proposals.lead`).
  - `block_lead_conflict(phases, season_lead)` replaces the one-argument form,
    which is dropped so no caller can reach the old reading by forgetting an
    argument. Its refusal names an inherited lead as "the season's".
  - The draft guard, `confirm_season_proposal` and the `plan_phases` trigger
    pass the season's lead. A new `training_plans_one_lead_per_block` trigger
    judges a change of the season's lead, for pairs where a phase inherits it.
  - Still 23P01; still new writes only. The migration counts conflicts under
    the new rule (and how many conflict only through an inherited lead) and
    warns, counts only. `CONFLICTING_PHASES_SQL` / `CONFLICTING_DRAFTS_SQL` in
    validate-db list them on effective leads, with `inherited`.
  - MCP `propose_season` checks the same rule first (`assertOneLeadPerBlock`
    takes the season's lead).
- **`no_red_flags` is risk `health` (#109, 20261209231000).** The gate reads
  `guardrail_safety`'s refer: the bone-stress flag (tissue) or the data's REDs
  item (`reds.screen`, health). It carries the worse. `long_run_reached` stays
  CONVENTION / tissue; nothing else in the catalogue moves (validate-db
  compares it with 20261209090000's). The MCP copy changes with it; the parity
  check holds. Frozen phase-change snapshots keep the label they were written
  with.
- **10k and marathon lenses (#179, 20261209232000).** `coach_goal_lens` gains
  them in spec 5.5's shape; the other four are unchanged. `coach_state` picks
  a lens for a race within 10% of 5, 10, 21.0975 or 42.2 km, then ultra at or
  above `ultra.descent`'s 42.2 km.
  - The marathon is checked before the ultra, because a marathon is often
    entered as 42.2 km, `ultra.descent`'s own line. So a race from 42.2 to
    46.42 km, which took the ultra lens, now takes the marathon lens; 50 km
    and longer still take ultra. A trail race in that band reads as a
    marathon; whether terrain or ascent should move it to ultra is open.
  - 10k stands on `quality_cap` (as 5k and half); the marathon on
    `quality_cap` and `spike_cap` (its long run grows to about 3 h under the
    cap). Neither claims an `ultra.*` rule; their own `min_race_km` decides
    where they apply. The lens contents are the repository's reading of spec
    5.5, whose table gains the two rows.
  - #179's temperature item: there is no temperature requirement (spec 5.4's
    row is struck). The 4 KB cap and its cut order stay. #179's item 4 (the
    per-turn cost: a bounded read of fatigue flags and benchmarks, measured on
    hosted Postgres) is not built here, so #179 stays open for it.
- **A withdrawn screening set may be deleted by its owner (decision 7,
  20261209233000).** `screening_answers_delete_withdrawn`: FOR DELETE TO
  authenticated USING the owner's row AND `withdrawn_at is not null`. A live
  set is never deleted from a client (withdraw first, which already took it
  off every read), another athlete's is unreachable, anon has no path, and
  withdrawal stays one-way.
  - The second delete policy on a health-record table after `bodyweight_log`.
    `check-invariants` allowlists exactly that policy name; validate-db holds
    its role and clause.
  - Devices: a delete is captured like any hard delete and arrives as a
    tombstone, also on a device that missed the withdrawal. The stream's
    shape is unchanged, so there is no `sync.stream_changed`.
  - The personal export keeps withdrawn sets; a deleted one is gone.
  - `screening_catalogue()`'s withdraw copy ("the server keeps the withdrawn
    answers ... until your account is deleted") stays true while no client
    offers the delete. The client that adds it changes that copy in the same
    change.

## 2026-12-09: GPS route geometry (ST-178)

Linear ST-178 builds the owner's ST-177 decision ("GPS routes (ST-177)" in
"Owner decisions, taken as recommended" above). Plan:
`docs/superpowers/archive/plans/2026-12-09-route-geometry.md`. Branch
`feat/route-geometry`. Migration `20261209270000`.

- **One table, owner-only.** `activity_routes`, one row per canonical activity
  whose raw file has GPS that survives the trim, keyed by `activity_id`, with
  the composite `(activity_id, user_id)` FK the other activity child tables
  use. RLS: the owner's SELECT only. No client insert, update or delete
  policy or grant: endurance-sync derives the row from the file, as the
  service role. anon has no grant at all.
- **What a row holds.** Encoded polylines (precision 5), one per drawn stretch;
  the point count (at most 500); the bounding box; kilometre markers from the
  true start, only on drawn stretches; the trim radius used, the source file's
  hash and the derivation version, so a better algorithm, a new radius or a
  replaced file re-derives. No row means not derived yet, no GPS, or nothing
  left after the trim: an empty route is never stored.
- **The trim hides circles, not only the ends.** Every point within the radius
  of the track's first or last point is dropped wherever it falls, and the
  line breaks there. A loop past the front door mid-run hides that pass too,
  which a cut of the first and last stretch would not. Fragments under 50 m
  between hidden stretches are dropped. Simplification runs after the trim,
  so no stored point is inside a circle (a chord may cross one).
- **The radius.** No setting existed. `user_config.route_privacy_radius_m`:
  default 200 m, 100 to 2,000 m, owner-editable through the existing update
  policy. The 100 m floor is also `activity_routes.trim_radius_m`'s check, so
  an untrimmed track cannot be stored.
- **Never synced.** `sync.never_sync`, not a stream. The native spec keeps
  samples "on demand, not synced", and a route is a location trace: activity
  detail (ST-179) fetches it by `activity_id` under RLS and caches what it
  showed, rather than every device holding every route. A map needs the
  network for its tiles anyway. `user_config` gains a column with a default,
  so `my_config` re-pulls (`sync.stream_changed('my_config', true, ...)`).
- **In the personal export** (row 53 of `export_catalogue()`): it is the
  athlete's own data, read with their own token.
- **Never exposed.** No view and no SQL function but `export_catalogue()` reads
  the table (validate-db). No Edge Function but endurance-sync names it
  (`check-invariants` check 7), so no MCP tool or coach context block can.
  `AGENTS.md` is at its word budget, so the rule lives in
  `docs/rules/endurance-and-wellbeing.md` and those two checks.
- **Ingest.** A route is derived after a canonical row's laps and streams land
  (inserted, repaired, upgraded), from the same file. A failure is reported
  and returned as `route: "failed"`; the import never fails for it. A
  lower-fidelity duplicate gets no second route.
- **Backfill.** A `/mac` op `routes` pages the owner's activities by id and
  derives on the server from the stored files, skipping current routes without
  a download. `scripts/garmin-mac/run.sh routes [--after <id>]` loops it.
  Idempotent and resumable, no migration reads a file, and no service-role
  key leaves Supabase. Other athletes' older uploads have no driver yet: their
  new imports get routes at ingest.
- **Formats.** FIT (records' positions), GPX (`trkpt`, with or without
  `<time>`) and TCX (`Trackpoint/Position`). A GPX without times is still
  refused as an activity; only its route is readable.
- **Not done here.** Any screen (ST-179 draws it). Per-activity jitter of the
  radius against triangulating the circle's centre from many runs' entry
  points: the rows are owner-only, so it waits for a decision to share routes.

## 2026-12-09: Custom exercise ids are server-made; one answer for not-yours and not-there (#99)

Follows ST-137 (2026-12-08) and the owner's decision above ("Existence oracle
(#99)"). Branch `fix/exercise-existence-oracle`, migration `20261209250000`.

**The hole.** Custom ids were name slugs (`Secret_Lift`), so anyone could
guess one. ST-137 closed the tables that reference an exercise. Three direct
writes by another account still told a private slug from a missing one:
`insert into exercise_owners` (23505 against 23503), `insert into exercises`
(23505 against success), and an unfiltered `update exercises set id = ...` on
the caller's own row (23505 against 23503; a filtered update was already
refused by `exercises_read` checked on the new row). The MCP `update_exercise`
and `delete_exercise` tools also worded "not there" differently from "not
yours" (the #99 comment).

**What changed.**
- `add_custom_exercise` makes the id: the name folded to ASCII, collapsed to
  `[0-9A-Za-z_]`, cut to 48 characters (`Exercise` when nothing is left), then
  `-` and 16 hex characters of `md5(gen_random_uuid())` (64 bits). It creates
  and claims the row in one transaction and returns the id. The old signature,
  which took a client `p_id`, is dropped rather than overloaded. The function
  stays SECURITY INVOKER and is now callable by `authenticated` as well as
  `service_role`. For an authenticated caller the owner is `auth.uid()`
  (`p_owner_id` must be null or the caller), and the function checks that the
  claim landed. The service role names `p_owner_id` and writes the ownership
  row itself, as BE-008 had it.
- The PWA (`addCustomExercise`) and MCP `add_exercise` call it and use the id
  it returns. `add_exercise` no longer takes an `id`.
- `exercises_insert_custom` admits only that id shape. RLS checks a policy
  before the primary key, so a guessed slug is 42501 whether or not it exists.
- `claim_custom_exercise` is SECURITY DEFINER, and EXECUTE is revoked from
  every role. `exercise_owners_insert` is dropped, so `exercise_owners` keeps
  only its select policy.
- `exercises_update_own_custom` checks the new row with its USING clause, so
  re-keying a row onto any other id is 42501.
- MCP: `update_exercise` and `delete_exercise` throw `unknownExercise(id)`,
  which `requireExercise` now shares, for both "missing" and "another
  account's". Every single-id "not yours or not there" reply in the server is
  one string.
- Existing rows: untouched (no DML). Old slug ids keep working everywhere.

**Why a definer trigger, and no insert policy.** "A direct `exercise_owners`
insert may claim only a row the caller just created" cannot be written as an
invoker policy. The policy runs as the caller, and `exercises_read` hides an
unclaimed custom row from the caller. Any check on `exercises` is false for
exactly the row it has to allow. Inside an AFTER INSERT trigger, NEW is by
construction the row the caller just created. Running the claim as the table
owner lets every client insert into `exercise_owners` be refused. A refusal
is the same 42501 for a stranger's id, a missing id and a fresh one. This is
the strictest reading of the decision. The definer function is not callable
by any client. EXECUTE is revoked, and a trigger function cannot be called
directly anyway. A trigger needs no EXECUTE to fire.
`sync.cap_exercise_owners` already follows this pattern. The DB-13 allowlist
stays empty.

**Why the shape is checked rather than the id being forced.** A policy
cannot tell `add_custom_exercise`'s insert from a direct one: both run as the
caller. A BEFORE trigger that silently replaced a client's id would hand an
old app build a row under an id it does not know. The sets it then logged
against its own slug would die in the outbox. Refusing the old shape fails
loudly, and nothing half-creates. A client that hand-crafts a correctly shaped
id gains nothing. It cannot hit another account's id without already holding
it, and the row it makes is still claimed for it. Holding an exact server id
is like holding any random key: whoever has it can learn the row exists, and
nobody can guess it.

**Accepted residual.** Before this change MCP `add_exercise` took an explicit
id, so a private row whose hand-picked id happens to end in `-` and 16 hex
digits can exist. Someone who guesses all of such an id still learns it is
taken. No client ever produced that shape, and closing it would need a marker
only `add_custom_exercise` can set, so it is documented rather than closed.

**Rejected:**
- *Accept and document the residual oracle* (an option in #99). The owner
  chose the fix.
- *A format check on the `exercise_owners` policy, with an invoker trigger.*
  A shaped id that exists would still say 23505 against a missing one's
  23503, and the policy would still not mean "just created".
- *Widening `exercises_read` to show unclaimed rows written by the current
  transaction (`xmin`).* That puts a cost on the hottest policy in the schema
  and is fragile inside subtransactions.
- *A SECURITY DEFINER `add_custom_exercise`.* It would be callable by
  clients and widen DB-13.

**Rollout.** On the deploy that ships this, an old PWA build's direct insert
is refused with 42501 until its service-worker update, and the old MCP build
gets "function not found" until `deploy.yml` ships the new one. Neither
leaves a row behind. The native app has no create path yet. When it gets
one, it must call `rpc/add_custom_exercise` with `p_owner_id: null` and use
the returned id (PR body, #99).

## 2026-12-09: Prescriptions carry an optional target RPE (#143)

Builds the owner's Target RPE decision above. Migration
`20261209240000_prescription_target_rpe.sql`. Branch
`feat/prescription-target-rpe`. Closes the "Target RPE has no home" reading in
the TP-7 entry (2026-12-08).

**What landed.**
- **`prescriptions.target_rpe numeric(3,1)`**, nullable, no default, with the
  CHECK `sets.rpe` has (5 to 10 in half points, `pwa/src/lib/rpe.ts`): the
  same type and scale as the ratings it is compared with. Every existing row
  keeps NULL.
- **Written only through the plan functions**, each re-created from
  `pg_get_functiondef` of the replayed chain with `target_rpe` added where
  the other columns are named: `write_program_atomic`,
  `replace_planned_workout_prescriptions`, `repeat_planned_workout_atomic`,
  `create_planned_workout_atomic` and `apply_plan_edit` (a patchable field,
  for the native editor). No new PostgREST path. The plan-lock trigger covers
  the column with no change, so a trained day's targets are fixed with the
  rest of it.
- **The progression table reads it per exposure.**
  `guardrail_lift_exposures` gives each exposure
  `coalesce(prescriptions.target_rpe, scope target_rpe)`. With a stored
  target, `progression.add` (every rated set below target), the tie hold and
  the RPE back-off are reachable from real data, each exposure judged against
  its own prescription's target. With none, the exposure carries what it did
  before. The pure functions already read `target_rpe` per exposure, so they,
  their vectors and `guardrail_allowed_actions` are unchanged.
- **MCP.** `upsert_program`, `update_planned_workout` and
  `repeat_planned_workout` take and write an optional `target_rpe` (zod: 5 to
  10, multiple of 0.5); every row names the key. `get_program` returns it
  (`v_resolved_prescriptions` gains it after `role`), and `upsert_program`'s
  review table shows it.
- **PWA.** Frozen, so its editor neither shows nor sets it. The one change:
  the copy paths (duplicate, save as template, apply template) read and write
  `target_rpe` through `prescriptionCopy.ts`, because otherwise a copied day
  would silently drop the coach's target. Its direct bulk inserts write no
  target, and a missing key there lands as NULL, the column's default, so
  they are correct as they are.
- **Sync.** `my_plan`, `repull = false`: a nullable column with no default
  reads as absent, so incremental pulls already carry it.

**Readings chosen (each the conservative one):**
- **A stored target outranks a scope target.** The scope key stays, so a
  prescription with no target behaves exactly as before, but a caller can
  neither widen nor narrow a target the plan stores. The MCP check still
  passes no scope target.
- **The model writes only a target the coach wrote as an RPE.** A
  reps-in-reserve cue ("2 RIR") or a range ("@7-8") stays in `notes` as the
  coach wrote it, never converted: one number is the contract, and a range
  read as either end would either add or hold wrongly.
- **Repeat copies the target forward** with the prescription, as it copies
  reps; it is part of what the coach prescribed, not something history
  refreshes.
- **Not limited to working or reps prescriptions.** The table reads only
  working, reps-tracked ones; a target on another row is harmless and costs a
  CHECK nobody needs.

**Not done here:**
- No native work. Native must add `target_rpe` to its prescription model and
  the `my_plan` decoder, carry it in its copy path (`copyPrescriptionRow`
  parity), send it in plan edits through `apply_plan_edit` and
  `create_planned_workout`, and show and edit it in the plan editor and the
  session screen (as "@8"), never requiring it.
- The coach's context block is unchanged: it carries this week as names only.

**Rejected:**
- *Dropping the scope input.* It would change the answer for a prescription
  with no target that a caller had been comparing, which the decision said
  must stay as it is.
- *A plain `numeric` column, to refuse 7.04 rather than store 7.0.* The
  column takes `sets.rpe`'s type so the two compare like for like; the MCP
  schema refuses anything off the half-point scale before it reaches the
  database.

## 2026-12-22 The native activity and wellness screens: what is drawn, and what is left out

ST-179 and ST-180, from frames G1 to G4b, M4 and M5, in `native/StrengthUI` and
the Mac shell. The PWA stays frozen, so nothing is added there.

- **Routes are drawn as a plain line, with no map underneath.** Map tiles are
  fetched per place, so any provider, Apple included, would learn where the
  athlete runs. ST-177 made the route owner-only. The forward plan had said
  MapKit; the choice is now the owner's
  (`docs/superpowers/specs/2026-12-22-topo-map-options.md`).
- **`v_weekly_endurance` gains three counts** (`activities_without_distance`,
  `_ascent`, `_descent`; migration `20261222150000`). Its sums skip unknown
  values, so the week header has to say how many it skipped, and only the
  server sees the whole week. A treadmill run is not an unknown climb.
- **The screens are read-only.** Rating a run, editing its notes and importing
  a file are writes, and native writes go through the iPhone app's mutation
  outbox (PR #240), not a second path.
- **Not drawn yet from the frames:** the five heart-rate zones (the screen
  shows the moderate, heavy and severe minutes the server computes), the
  planned effort a run fulfilled with its delivery receipts, power from two
  sources side by side (the store keeps one), and the backfill progress line.
- **Descent is shown twice, never merged:** the source's figure, and the one
  smoothed from the altitude stream beside it.
- `scripts/check-selects.mjs` now checks the native reads' columns too.

## 2026-12-22: Today inside its budget without statistics (#227)

Branch `fix/today-params-once`. `training_picture_today` ran 1.02 to 1.10 times
over its 3000 ms budget through RLS without planner statistics, and failed main
CI. The function and its budget are unchanged; four views under it are rewritten
from `pg_get_viewdef` of the replayed chain (20261222100000).

- **The cost was a per-athlete value worked out once per row**, not the size of
  the fatigue flags. `v_strength_session_load` and `v_endurance_session_load`
  (the `load.estimate` parameters) and `v_legs_weekly` (the time zone) joined a
  subquery grouped by `user_id`, which the planner nests and re-aggregates once
  per activity when it expects one row. They now work it out on the athlete's
  first row and spread it with a window over `user_id`.
- **`v_adherence` looks a training max up only for a prescription that needs
  one** (`load_kg` null, `load_pct_tm` set), and works the set's local day out
  once per set rather than once per training-max row. This saves time with
  statistics too.
- **Not a MATERIALIZED CTE**, which also ends the nested re-aggregation: it
  stops the caller's `user_id` filter, so the service role would group every
  athlete's rows on each read.
- `view-perf.test.mjs` compares every row of the four views, and every perf
  user's Today JSON with and without statistics, with the old definitions put
  back in place.

## 2026-12-22: Activity and phase writes that raced (ST-54, ST-56, ST-57)

- **Writers of one plan's phases queue on the plan row (ST-54,
  20261222200000).** Reverses 20260905060000's "there is no second writer to
  race": the owner's RLS policies are one. A lock trigger, not the exclusion
  constraint, because PGlite has no `btree_gist` and one lock also covers the
  one-lead rule and a change of the season's lead.
- **A file attached to a held summary is matched like an insert (ST-56,
  20261222200200).** Concurrent inserts were already serialized;
  `attachFile` was not matched at all. It is now one SQL function, because the
  import lock has to come before the row lock.
  - When both copies were live, the winner keeps its own annotations and takes
    the other's only where it has none.
  - Pairs already live twice in production are counted in a warning, not
    merged: wrongly hiding a training day is worse than a visible double count.
  - A summary the file shows to be a duplicate gets no laps, streams or route,
    and the import says `duplicate`, as for an inserted one.
- **Contradictory measurements are withheld, not refused (ST-57,
  20261222200100).** A trigger sets them to NULL and records the reported
  values in `activities.measurement_conflicts`. No CHECK, so an import cannot
  fail on one.
  - Average above maximum heart rate withholds both, because nothing says which
    is wrong. When elapsed time is 0, moving time is kept and elapsed is named.
  - Held rows are moved the same way by the migration, losslessly.
  - `activity_laps` is not covered; its raw file can be parsed again.

## 2026-12-22: Time in heart-rate zone for one activity (ST-101)

Branch `feat/time-in-zone`. `activity_hr_zone_time(activity)` (20261222300000)
and a "Time in zone" section on the native activity screen. Supersedes "not
drawn yet: the five heart-rate zones" in the native screens entry above.

- **A function, not a view, and nothing stored.** It reads one activity's
  arrays; a list of these would unnest years of samples. It is SECURITY
  INVOKER over `v_live_activities` and takes its zones from `zone_set_zones`,
  so there is one definition of the zones.
- **The athlete's session only.** `service_role` has no execute grant, so the
  MCP server and the coach cannot call it. Exposing it needs a decision about
  model eligibility first.
- **The anchors in force now**, and the basis line says so. A run from before a
  new test reads differently after it; past anchors are not reconstructed.
- **A sample holds until the next one, over at most 15 s**, the rule
  `v_run_domain_time` already uses; a longer interval is a pause or a dropout
  and is uncovered whole. A stream whose own stride is over 15 s uses the
  stride: `greatest(15, stride)`. The first version used the stride alone,
  which left most of a watch's "smart" recording (uneven spacing of a few
  seconds) uncovered.
- **"Time by intensity" can still differ**, for other reasons: its upper
  boundary may be power or speed; it leaves out the time after the last sample
  and every gap over 15 s instead of counting them as uncovered; it keeps the
  15 s limit for a coarser stream; and it reads runs of the last 56 days only.
- **The zones and the uncovered time add up to the elapsed time**, pauses
  included.
- **No heart rate, no confirmed anchor and a blocked pair of anchors** are
  outcomes with no zones, each its own sentence, never zeros.
- **Every sport is read.** The anchors are running ones, and the basis line
  says so for anything that is not a run.
- **No percentage, target or judgement.** One neutral fill; a bar's length is
  against the longest zone.
- **Domain minutes stay where they were**, in "Time by intensity" from
  `v_run_domain_time`. Its upper boundary can be power or speed, so those
  minutes are not a regrouping of the heart-rate zones.

## 2026-12-22: A corrected sport outlives the source's label (BE-107)

Branch `fix/keep-corrected-sport`, 20261222400000. Attaching a file reset a
sport the athlete had corrected, every time: Garmin's summary says `running`
and its own FIT says `running:generic`.

- **A correction stays `sport` differing from `canonical_sport(sport_raw)`.**
  Promotion and regrouping already used that; the trigger that re-maps `sport`
  did not. No "corrected" column, so there is no second rule to disagree.
- **It cannot see agreement.** An athlete who picks what the source already
  said, or whose correction a later label matches, looks uncorrected, and the
  next label is followed. Corrections already overwritten left no trace, so no
  held row is changed.
- **A correction does not stop an attached file finding its other copy.** The
  matcher compares sports, so regrouping asks again with the source's own.
  Inserts still do not: a copy that arrives after a correction, with no shared
  FIT file id, stays live beside it, as before.
- **When a hidden copy takes over, the live row's annotations win** (sport,
  RPE, name, planned day). The hidden one's are what was said before it was
  hidden.

## 2026-12-22: The Mac signs in on its own small client, and reads one account at a time (ST-165, ST-166)

- **Raw HTTP, not supabase-swift.** The iPhone's sign-in (draft PR #240) uses
  supabase-swift inside a package that also links GRDB, and is not on main.
  The Mac needs four calls (code, verify, refresh, logout). `StrengthAuth`
  makes them over the same `HTTPSend` as the reads, so refresh, sign-out and
  account changes are tested on Linux with a fake server and Keychain. The
  design, the words and the configuration names are the iPhone's. One client
  should own sign-in for both once #240 lands.
- **Only a short list of codes ends a session.** An unknown refusal keeps it:
  a wrong sign-out deletes the saved reads, a wrong stay shows a banner. A 5xx
  shows as "couldn't refresh", where the iPhone counts it as no answer; the
  session survives in both.
- **The saved reads have one owner marker** (`AccountCache`), as the PWA's do,
  not a file per account as the iPhone's do: on a shared Mac the previous
  person's routes and heart rate should be gone, not set aside.
- **The Mac asks `app_tz()` for its zone** and shows nothing dated until it has
  an answer, fresh or saved. This ends the 2026-12-07 stand-in. The PWA and the
  iPhone keep the device's clock, because a phone travels with the lifter.
- **History is read whole.** One key, and all of it is there offline. A cursor
  per page would have made a new cache key with every new session.

## 2026-12-22: Native Today and Week, read-only (ST-133, TP-14)

Today and Week show lifting and running together in `StrengthUI`, wired into the
Mac app. No migration: every read existed. Frames T1 to T8, W1 to W3 and M1 to M3
of `2026-12-08-native-focus-and-garmin-frames.md`, less the list below.

- **One server answer decides the glance.** The verdict, the lines, the account's
  day and its time zone come from `training_picture_today`. The device's clock is
  used only to say that a saved answer is for a day that is over, and to read again
  when the account's day changes.
- **The `today` line of that answer is not used.** It lists days of programs the
  athlete has not confirmed. The screens read confirmed programs' days, as the PWA
  does. `v_weekly_summary.planned_days` counts the same days, so Week says how many
  of its planned days belong to a program not confirmed.
- **An unconfirmed season leads nothing.** The answer carries the season without
  saying whether it is confirmed, so `training_plans.confirmed_at` is read beside
  it. A draft season, no season and a season with no lead are each named, and all
  three are laid out as balanced.
- **Planned runs are unknown, and said to be.** No table holds them. A recorded run
  is therefore never tagged "Added".
- **Load is the server's.** Rated and estimated load are printed apart, with what is
  unrated or withheld counted. Per-session load is the session-load views'.
- **Refreshing is all or nothing.** If one part is refused, the whole saved day is
  shown as not refreshed, never a mix of two moments.
- `check-selects.mjs` now checks each key the app decodes from
  `training_picture_today` against the function's body.

Left out, because it writes: starting a lift or run, choosing the lead (T4a),
confirming or declining a transition (X1 to X4, M6), adding a session, the one-tap
effort rating, copying to the watch.

Left out, because nothing can answer it yet or it needs its own change: planned runs
with their steps and delivery receipts; planned loads and sets by reps (the staging
rules in `docs/rules/loads.md` have no Swift port, so only exercise names show); the
line on hours between two sessions; minutes per intensity domain per week; fuel and
gut per run; ramp warnings and streaks; the season strip and trend cards on the Mac
dashboard; links from a line to its history. A past week is laid out by the current
lead, not the lead it had. The iPhone app is not wired up (PR #240 is its own).

## 2026-12-22: Small data rules moved into the database (ST-58, ST-59, ST-62, ST-30)

Each judges new writes only. Rows that already break a rule are counted in the
migration's output (counts only; deploy logs are public) and never changed.
Triggers, not `CHECK ... NOT VALID`, because a check is judged again on every
later update of an old row and would block unrelated edits and stamps.

- **A referral is not acknowledged before it was made (ST-58,
  20261222700000).** A referral dated before `reported_at` is a late entry and
  stays legal, as does an acknowledgement with no referral date.
- **A set note is at most 1000 characters (ST-59, 20261222700100)**, the limit
  the check-in note has. The note sheet says it is too long and keeps the text
  rather than cutting it. An older build's longer queued note is refused
  visibly; its set is a separate write and lands.
  - **Open, Colt's choice:** a note edited after the coach's memory pass read it
    is not read again. Reading it again spends tokens per edit and can leave
    the old fact beside the new one.
- **Phases stay inside their plan's dates, and a superseded plan is history
  (ST-62, 20261222700200).** Only the MCP tool kept either rule; the owner's
  RLS policies are a second writer. The rule holds for every role.
  - **Open, Colt's choice:** a confirmed plan that is still live can be edited
    in place by its owner. "A revision is a new row" says no; the policy kept
    for a later editor, and the season's lead (#199), say yes.
- **An empty 404 is not a save (ST-30).** postgrest-js reports a 404 with an
  empty body as success, which took a direct write out of the outbox unsaved.
  The transport gives it back as a 404: parked, visible, Retry offered.
  `classify()` and `deadKind()` are unchanged. A captive portal's own page
  never gets that far: without CORS headers it is a network error, which the
  outbox already retries.

## 2026-12-22: Native Trends: which view each card reads, and what is left out (ST-134)

Branch `feat/native-trends`. The Trends frames (R1 to R3, and the cards of M1
to M3) in `StrengthUI` and one Mac pane. No migration: every figure drawn
already had a view.

| Card | Reads |
| --- | --- |
| Load | `v_weekly_load_vs_usual`, `v_weekly_session_load`, `v_load_trend` |
| Strength | `v_primary_lifts`, `v_primary_lift_trend`, `v_strength_benchmark_points` |
| Legs | `v_legs_weekly` |
| Running intensity | `v_run_domain_time`, `v_run_best_efforts`, `v_zone_sets` |
| How you feel | `v_wellbeing_signals`, `v_wellness_signals` |
| Order | `training_plans.lead`, `v_phase_state`, `plan_phases.block_lead` |

- **The lead orders the cards and hides none.** Strength lead: Load, Strength,
  Legs, Intensity, Feel. Any other lead, or none: Load, Legs, Intensity,
  Strength, Feel. Current phases with different leads read as balanced, and
  the page says so.
- **Each card is its own read and cache entry,** so strength never waits on a
  running view. The saved answer keeps the window it covers.
- **The load bar's running part is not split by intensity,** as spec 3.4
  suggests. No view splits a session's load by domain, and domain minutes go
  back 56 days, not 26 weeks. The minutes are drawn per run instead, and are
  not added up.
- **The load lines are drawn but never printed as numbers:** they mix rated and
  estimated sessions, and the page keeps those apart in every figure. A 14-day
  gap is read from the server's own 7-day session counts.
- **The existing lift trends screen stays,** and the Strength card links to it.
  Weight and the wellness charts are linked on Body, not repeated.
- **Not drawn:** the next allowed longest run (the view has only each week's
  cap), power bests, feel tags, open injury episodes, gut symptoms, and the
  sessions behind a week (counts only). The season strip and session cards of
  M1 to M3 belong to ST-133 and the Season pane.

## 2026-12-22: The native store and pull engine, first stage (ST-167)

Branch `feat/native-sync-store`. `native/StrengthStore` and `native/StrengthSync`,
as packages only: no app uses them yet. Plan:
`docs/superpowers/plans/2026-12-22-native-sync-store.md`.

- **Rows are stored as JSON, not as a SQLite table per server table.** One table
  of (table, key, row), with expression indexes for the reads that need them. A
  column or table this build does not know is then kept without a migration, and
  a later build reads it without a re-pull. The cost is `json_extract` in local
  reads. Measured on Linux, release build: 30,000 sets in 1.5 s at 1,000 a page,
  50 ms a page; one session's sets in under 1 ms. A phone has not been measured.
- **A reset sweeps at the end instead of deleting first.** The contract allows
  both. Deleting first would blank history on every schema bump, for as long as
  the re-read takes, or until there is signal.
- **A resumed round is followed by another.** The contract drops an overlay only
  when the ledger row was here before the data rounds BEGAN. A round resumed
  after a restart began before this pass's ledger round and can end without a
  late commit, so the engine runs one more round before it calls a pass whole.
- **GRDB is pinned to 7.12.1 exactly,** the version the iPhone branch resolves.
- **Modules `SyncedStore` and `SyncPull`,** because #240 has modules named
  StrengthStore and StrengthSync. Merging or renaming them is for after #240.
- **The Swift tests replay the real server.** `native/fixtures/sync-pull.json` is
  recorded from the migrations in PGlite, and a node test fails when it is
  stale. A migration that changes a synced table now also re-records it.

## 2026-12-22: Native season detail and running zones: what is read, and what is left out (ST-101)

Branch `feat/native-season-zones`. The Season pane gains each phase's
conditions and the recorded moves; a new Zones pane shows the running
thresholds. Read-only, and no migration: every answer already had a read. The
approved frames cover only the season strip and time in zone, so both screens
are the plain version in the style of the current panes.

| Part | Reads |
| --- | --- |
| Phases, leads, conditions | `plan_phases` (`block_lead`, `exit_gates`), `v_phase_state` |
| State of each condition | `evaluate_phase_gates`, once per current phase |
| Moves and waiting proposals | `phase_transitions`, dismissed ones left out |
| Thresholds, zones, proposals | `v_zone_sets`, `zone_set_zones`, `v_zone_set_proposals` |

- **Conditions are checked only for the phase the athlete is in.** The function
  would answer for any phase, but for one not started the answer says nothing
  useful. A past phase shows only the check frozen in the move's snapshot,
  with its date.
- **Conditions are a separate read from the season,** so a refused check never
  hides the season.
- **When a threshold goes stale is said as the rule** (12 weeks, or 14 days
  without a run), not as a date worked out in Swift. `check-selects` fails if
  the view's two numbers change.
- **`check-selects` also holds the JSON answers:** every key Swift decodes from
  the two functions must be one the SQL writes.
- **Not shown:** controls to confirm or decline; season goals; a waiting
  `season_proposals` draft; superseded seasons' moves; `v_anchor_candidates`
  (values not yet proposed); a retest schedule.

## 2026-12-22: An owner's edit queues behind an import before it locks a row (#254)

Branch `fix/activity-lock-order`, 20261222800000. An owner's `UPDATE` of
several activities and `attach_activity_file` could deadlock (40P01). The
server log named that pair every time.

- **The statement takes the athlete's `activities_dedup` lock first,** from a
  `BEFORE UPDATE ... FOR EACH STATEMENT` trigger, as `activity_annotations` and
  `race_debriefs` already do. The cost is that an edit waits for an import of
  that athlete's in flight.
- **Not id order in the import.** A plain `UPDATE` locks rows in the order it
  scans them, so ordering our side alone cannot make the two agree.
- **No retry.** The order is enough.
- **No app writes this way today.** Nothing in the PWA, the MCP server, the
  sync or the native apps edits several activities in one statement. The
  owner's RLS policy allows it, so the database settles it before a client does.
- **Service-role SQL is not covered.** It has no `auth.uid()` to name an
  athlete, so a backfill or a new function has to take the lock itself.
- **Phases take the same fix (#257, 20261222800100).** Two owner edits of
  several phases deadlocked with each other. The key is the `training_plan:`
  lock that replacing or confirming a plan already takes first, so the order is
  athlete, phases, plan. This corrects the ST-54 entry's claim that locking the
  plan row was enough.

## 2026-12-22: Local views: which are ported, and what holds them (ST-167)

Branch `feat/native-local-views`, `native/StrengthStore` only; no app uses it yet.
The lists come from the native spec section 6 and the pull contract section 4.

| View | Local? |
| --- | --- |
| `v_live_sets`, `v_session_set_counts`, `v_bodyweight`, `v_plan_workouts`, `v_resolved_prescriptions` | yes |
| `v_live_activities`, `v_cycle_screen` | yes |
| `v_phase_state`, `v_disruptions`, `v_active_adaptations`, `v_active_guardrail_overrides` | yes |
| `v_phase_transition_proposals`, `v_disruption_proposals`, `v_injury_proposals`, `v_adaptation_proposals`, `v_race_debrief_proposals` | yes |
| `v_activity_annotations`, `v_activity_annotation_proposals`, `v_race_debriefs` | no: they follow a hidden duplicate to the activity that counts, and the pull never sends that row. A local answer would lose the note without saying so |
| `v_zone_sets`, `v_zone_set_proposals`, `v_screening_answers`, `v_checkins_local` | no: neither document classifies them |
| load, guardrails, capacity, weekly sums, e1RM, gear mileage | no: derived metrics stay in SQL |

- **Parity is recorded on a set clock.** PGlite takes the time from `Date.now`,
  so the recorder sets it and asks each view one second before and after an
  account's midnight, in three zones and after a clock change. Two recordings
  are equal byte for byte, so the staleness check blanks nothing.
- **Every rule is broken in a test.** `LocalViewsTests` replaces one clause at a
  time and fails if no recorded moment shows the difference.
- **The views are queries, not SQLite views.** Most need the account's day, and a
  view in the file would need a migration for every change.
- **A week leaves out programs nobody confirmed.** `v_plan_workouts` holds them;
  the read adds the filter the screens apply today, and drops it on request.
- **An unknown time zone throws.** The server falls back when a zone is not
  valid. A device that does not know a zone the server accepted would then show
  another day, so it answers nothing that needs one.
- **Rounding is done in integers.** 50% of 100.1 kg is 50.05, which SQL rounds to
  50.1; a Double can fall on the other side.
- **One index, `prescriptions_by_day`.** 1,000 planned days, 8,000 prescriptions,
  30,000 sets, on Linux: a week's days 45 ms before and 2 ms after, a month's
  190 ms and 3 ms, one day's prescriptions 10 ms and 4 ms. No other read was over
  30 ms, so none has an index. A phone has not been measured.

## 2026-12-22: Gaps in the write contract (ST-152, ST-118 items 1, 2, 3, 5, 6)

Branch `fix/mutation-contract`. ST-118 item 4 (M5 telemetry and the minimum
client build) is not part of it. No mutation version moved and no client has to
change: the arguments are the same, and no client reads the fields that did.

- **validate-db grants nothing after the migrations (ST-118 item 6).** It gave
  every table to `authenticated` and `service_role` at the end, which undid
  each revoke a migration makes. It now sets Supabase's default privileges
  before the chain, as `bootChain` and the race harness do. Twelve checks had
  described the old harness, and none was a fault in a migration:
  - `anon` holds the default table grant on every table no migration revoked,
    so it reads zero rows through RLS where the checks expected 42501. They
    now assert zero rows, with rows there to see.
  - `authenticated` cannot touch `endurance_sync_usage` at all (42501); the
    checks expected an empty read.
  - `service_role` keeps the default EXECUTE on five trigger functions whose
    migrations revoked only `public`, `anon` and `authenticated`. Nothing can
    call a trigger function directly, so nothing is changed.
- **Open, to check in production: Supabase's defaults changed.** Its changelog
  (discussion 45329) says that from 2026-10-30 a new table in `public` is
  granted to nobody on existing projects too. Every migration from
  `20261206000000` on is later than that, and most of the tables and views they
  make carry no GRANT of their own. If the change reached this project, those
  are refused with 42501 for the apps, the MCP server and the sync. The
  repository cannot tell; every harness here models the older default. This
  read-only query answers it (no rows is the good answer):
  `select relname from pg_class where relnamespace = 'public'::regnamespace and
  relkind in ('r', 'v') and not has_table_privilege('service_role', oid,
  'select')`.
- **Deleting a weigh-in that is gone is `accepted` (ST-152, audit C-4).**
  `delete_bodyweight` answered `retry/parent_missing`, which clients park as
  blocked, and Retry got it again. It now answers `{id, deleted}`, where
  `deleted` says whether this call removed a row. A weigh-in that never
  existed, one already deleted and one belonging to another account all answer
  `deleted: false`, so nothing says that an id exists. Edits and voids keep
  `parent_missing`: they need a row, and accepting one that did nothing would
  report a lost write as saved. The cost: a delete no longer waits for a
  weigh-in still in a queue, so a client must send it behind its insert. The
  native log does (`dependsOn`); the PWA deletes online.
- **A plan delete cannot cost a logged set (ST-118 item 1).** `log_set` and
  `skip_entries` looked for the prescription with a plain read. A delete in
  flight was invisible to it, the foreign key then failed, and 23503 is final:
  the set was dead on the phone. Both now look FOR KEY SHARE. If the delete is
  first, the set lands without its link (`prescription_dropped`); if the set
  is first, the delete is refused (23001). `skip_entries` can name many
  prescriptions, so it takes their days first, in id order. The race test
  reproduced both the 23503 and a deadlock (40P01, which is `retry`) on the
  old functions, and the deadlock again with only the day lock removed.
- **A last-write-wins tie names its loser (ST-118 item 2).** `state` compared
  stamps only, so when two devices wrote with the same stamp the losing one
  was told `current`. The functions now compare the value too, and the loser
  is told `superseded`. The issue names the set note, exercise note and
  exercise pref; the session patches (patch, finish, discard) had the same
  fault and are fixed with them. Who wins is unchanged. The winning text is
  not returned, because results are ledgered; the sync brings it.
- **The mutation ledger keeps no new bodyweight (ST-118 item 3).**
  `edit_bodyweight` returned the weight, and results are kept 400 days, past
  the deletion of the weigh-in itself. It now returns `{id, updated: true}`.
  **Open, for the owner:** rows written before this still hold a weight. The
  migration prints how many and changes none. The options:
  1. Leave them. `client-mutations-purge` removes each at 400 days. No risk.
  2. Remove `weight_kg` and `measured_at` from those results in a migration.
     The rows stay, so a resend still replays as `accepted`. No client reads
     those fields. This is the one to pick if the weights should go now.
  3. Delete the rows. Not advised: a resend would no longer be recognised and
     would run the old edit again, over a newer weight.
- **`scripts/` asks for Node 22.18 (ST-118 item 5).** `replay-payloads.mjs`
  imports a TypeScript file from the PWA. Node strips types without a flag
  only from 22.18, and the package said `>=22`. npm warns on an older Node; it
  does not refuse. `.nvmrc` stays `22`, which resolves to a newer one.

## 2026-12-22: Every client grant is written down

Branch `fix/explicit-grants`, 20261222950000. Supabase stopped granting new
`public` tables and views to its API roles (discussion 45329, existing projects
from 2026-10-30). Every migration from 20261206000000 on was first committed
after that date, and most relied on the default. Whether the change reached
production is still to be checked; this is right either way.

- **The migration names what the chain leaves `authenticated` and
  `service_role` with under the old defaults.** Where they hold it already, no
  ACL changes. Nothing a migration revoked comes back.
- **Only select, insert, update and delete,** which is all Supabase stopped
  granting. `TRUNCATE` is not subject to RLS, so no migration hands it out.
- **`authenticated` is left off five tables** that have RLS and no policy:
  `ingest_devices`, `integration_credentials`, `integration_tokens`,
  `mcp_tokens`, `push_config`. It could never see a row in them. A default
  grant it already holds is not revoked here.
- **`anon` gets nothing.** The old default gives it every table no migration
  revoked, and RLS alone stops it. No client needs one before sign-in. Taking
  the rest away is a separate decision: the PWA reads zero rows, not an error,
  when a failed refresh sends the anon key.
- **It refuses to run** if a table in `public` has no RLS or a view is not
  `security_invoker`. There is no exception today.
- **What was at risk,** found by running every view and function as each role
  with the change landing part way and without this migration. Fine: logging
  sets, sessions, bodyweight, plans, history, e1RM and volume. Refused:
  `coach_state`, `training_picture_today` and every guardrail check (the coach,
  the MCP server, native Today); the coach's proposals and injury cards; the
  trend digest and training load; season, races, gear, zones, annotations and
  wellness; the personal export; Garmin's tokens, laps and wellness writes.

## 2026-12-22: The sync sends hidden duplicates (ST-167)

Branch `feat/sync-duplicate-links`, 20261223000000. A note, a proposed note or a
race can name a copy of a run that a better copy later hid. The server's views
follow `duplicate_of` from there; the pull left hidden copies out, so a device
could not, and three local views waited ("Local views", above).

| Option | For | Against |
| --- | --- | --- |
| **Send the hidden copy as the row it is (chosen)** | One filter in the registry. Marking, regrouping, un-hiding and a new canonical row already write a change entry, because each is an UPDATE of that row. The local view is then the server's, join for join | A few hundred bytes more per copy. A reader of `activities` must leave copies out |
| Send only an id and what it counts as | Smallest payload; a build that does not know it ignores it | The registry can only drop named columns or whole rows. It needs a second table with its own trigger, RLS, grants, export entry and backfill, or a new idea in `sync.register`: a second place that can disagree with `duplicate_of` |
| Put the canonical id on the note and the race | The device needs no link | A stored copy of a derived fact on two tables, rewritten on every regroup, against guards that fix a note once written. `events` is in `my_plan`, so an endurance import would write the strength half's stream |

- **What still arrives as a tombstone:** an activity that is discarded and links
  to nothing. A copy discarded while hidden is sent, since the server follows
  its link too.
- **Every device re-pulls `my_endurance` once.** The entries of copies hidden
  before this are behind each device's watermark. The test runs the filter
  without the re-pull and shows the copy never arrives. No released app pulls
  yet, so the cost today is nothing.
- **No boundary moves.** They are the athlete's own rows under the same RLS, and
  `activity_laps` already sent their laps. Nothing new is granted.
- **`v_live_activities` is local with the server's own test,** `duplicate_of is
  null`. A build from before this would list a run twice; none was released.
- **Ported:** `v_activity_annotations`, `v_activity_annotation_proposals`,
  `v_race_debriefs`. An amount nobody gave stays null, and so does a rate
  without a duration.
- **Fuel per hour rounds as SQL does, in integers.** SQL divides by `s / 3600.0`,
  a decimal it has already rounded, so an exact half can come out lower: 60 g in
  6,400 s is 33.75, and the view says 33.7. With `m = 7s mod 9`, that decimal was
  rounded up when `m > 4`, by `(9 - m) / 9` of its last digit. The quotient
  shows it when it carries more digits than the divisor (`amount <= s / 3600`)
  or when the shift is over half a digit (`2880000 * amount * (9 - m) > s^2`);
  otherwise the half is restored and rounds up (420 g in 96,000 s is 15.8).
  Compared with Postgres over 1.8 million pairs that divide evenly (the exact
  halves among them) and 8 million random ones, up to the largest amount and
  time the tables accept: no difference.

## 2026-12-24: The coach asks before it sends anything (ST-172)

20261224000000. Invited people were not told that the coach sends their
training, check-ins and injuries to Anthropic, or that the owner can read the
conversation. The app now says so on one screen and keeps the answer.

| Option | For | Against |
| --- | --- | --- |
| **One row per account, checked by the coach function (chosen)** | A no on one device holds on all of them, and for an old build or a hand-made request | One more read per turn |
| Keep the answer on the device | No migration | Asked again on every device, and the server would still send for someone who said no |
| A column on `coach_access` | One row to read | That row is the operator's switch. The person must not be able to write it, and must be able to write this |

- **Saving a check-in counts.** The memory pass sent check-in and workout notes
  to Anthropic for anyone on the allowlist, even someone who never opened the
  coach. It now needs the yes too.
- **No row is not a yes, except for people already using the coach.** The
  iPhone build has no such screen, so they would have lost the coach. They keep
  it until they answer, and the web app asks them on the next tap. The iPhone
  screen is still to build; the exception goes with it.
- **A failed read is not an answer.** The function answers 503. The app opens
  nothing and says it couldn't check.
- **Closing the screen is not an answer,** so it is shown again. A first
  message that a screen wanted sent waits behind it.
- **A direct write, not a mutation.** It is a setting for a feature that only
  works online, so there is nothing to queue. It is a candidate for M5's
  allowlist.
- **Two weekday faults in `validate-db`** came up: one check failed from a
  Thursday and one at a weekend, on `main` too. The deploy runs `validate-db`
  first, so they would have stopped every release. Fixed in the fixtures, and
  run with the clock set to each day of a week.

## 2026-12-24: Six more writes have a mutation (ST-151)

Branch `claude/serene-goldberg-hu1h6x`, 20261224010000. Check-ins, an injury
opened or closed, exercises added to a day, and the yes or no to a coach's draft
still went straight to tables, so the M5 revoke would have broken them. The web
app now sends all six through `apply_mutation`. Nothing is revoked.

- **The yes to a draft keeps #111's rule.** `confirm_program_draft` compares the
  revision inside its one UPDATE. A refusal names which it was, `draft_changed`
  or `draft_not_pending`, so the app no longer reads the row back to find out.
- **The names say draft.** Neither touches a program already confirmed.
- **A check-in waits for its injury.** If the injury is still in the queue the
  answer is `parent_missing`, not a refusal, so a note is not lost to order.
- **The ledger holds ids only,** never a note, an energy score or a body part.
  It outlives the rows (ST-118 item 3).
- **Online writes have one sender,** `onlineMutation.ts`. It falls back to the
  direct write only when the server says it cannot run the mutation. No answer
  is an error, not a fallback, because the first try may have landed.
- **The readiness test now fails if a published mutation is missing from it.**
- **Left for later:** the iPhone app moves after #240 merges. The writes still
  direct are listed in the M5 plan; `adaptation_proposals` was missing from it.

## 2026-12-24: Direct writes are counted by build, and an old build can be refused (ST-118 item 4)

Branch `claude/serene-goldberg-hu1h6x`, 20261224020000. The M5 plan would have
used `pg_stat_user_tables`, which counts every role, and a minimum build on
INSERT only.

- **One statement trigger per table, filtered by role in its WHEN clause.**
  Mutations run as `app_mutator` and MCP as `service_role`, so neither fires it.
- **A log, not a counter.** A counter row would be locked until each writer
  commits, so two people logging sets could wait on each other or deadlock.
- **No user id and no content.** The question is which build and which table.
  Rows are kept 120 days, and no API role can read them.
- **A count never costs a write.** If the log row fails, the set is still saved.
- **The minimum ships off,** and covers INSERT, UPDATE and DELETE. It refuses
  with 42501, because every shipped build parks that with Retry offered.
- **The build travels in `X-Client-Info`,** which supabase-js already sends. A
  new header would need every endpoint's CORS list to allow it, and one that
  did not would take the app offline.
- **Its own schema, `rollout`.** `mutations` holds only what `app_mutator` owns.
- **A new table that `authenticated` can write must be watched.** Call
  `rollout.watch_direct_writes` in its migration; validate-db fails otherwise.
- **Left for later:** the iPhone app names its build after #240 merges.

## 2026-12-24: Five product specs approved (ST-31, ST-32, ST-48, ST-52, ST-53)

Prompts, injury and health instruments, the endurance provider lifecycle, block
review, and the protected running plan. The owner accepted every recommendation
in the five `docs/superpowers/specs/2026-12-09-*` specs. Each has a section 10
that corrects the design where review found it did not fit the merged code.

- **One wait stays.** The OSTRC sheet does not ship until its item text is
  checked against Clarsen 2020.
- **Not started.** The build order is in each spec's section 7.

## 2026-12-24: An unconfirmed program plans nothing (#248)

Branch `claude/serene-goldberg-hu1h6x`, 20261224030000. The owner's decision. A
program Claude wrote and the athlete has not confirmed was left off both apps'
calendars, but the server still counted its days, so the coach could be told of
a planned day nobody had agreed to.

- `v_weekly_summary.planned_days` and `planned_days_done`, and the lifts in
  `training_picture_today`, now read confirmed programs only. A session done on
  such a day still counts as a session.
- `v_plan_workouts` still returns draft days: the draft card and MCP need them.
- Week no longer explains the difference, because there is none. This replaces
  that line of the 2026-12-22 entry on native Today and Week.

## 2026-12-24: An ask is one row, named by what it is about (ST-31 P1)

20261224040000. Spec `2026-12-09-subjective-prompt-flow.md`, sections 3 and 10.

- **Identity.** An ask's id is a hash of the athlete, the kind and the subject, so
  the server and an offline phone create the same row. A table check refuses an
  id that is not its subject's. Swift will replay
  `vectors/server/event_prompt_id.json`.
- **Answers.** `open_prompt`, `answer_prompt` and `record_pain_check` are queued
  mutations. An answer waits for its ask (`parent_missing`). The first answer
  wins, a skip that came first stays true, and a late answer is kept and reads as
  late. A next-morning zero is stored, because the athlete was asked.
- **Red-flag asks close after 72 hours**, like the OSTRC. Decision 5 set only the
  other two.
- **`report_prompts` now syncs** in `my_body`.
- **Not built:** the server creating and pushing asks. It asks only athletes with
  a registered iPhone, and that table is ST-162's. The prompt times and the push
  switch wait with it, because nothing would read them.

## 2026-12-24: Injury and health answers have their mutations (ST-32 P1, first part)

20261224050000. Spec `2026-12-09-injury-and-health-instruments.md`, sections 3
and 10.

- **Persistence counts calendar weeks.** Three weeks in a row used to need
  reports exactly seven days apart. The coach reads this, so a streak it called
  one week may now be three.
- **The sheets' words live in `health_instrument_catalogue()`** with a version,
  and each answer stores the version it was given to. "Pain earlier in each run"
  alone says watch it, as `gr_red_flags` does; validate-db holds the two together.
- **Mutations:** red flags, the yes or no to a suggested injury, and cycle
  tracking. Stopping cycle tracking deletes every row, and the ledger never held a
  status, kind or date.
- **Not built:** the OSTRC sheet (its wording is unverified), what arms a red-flag
  ask, and what Today says after a referral is acknowledged.

## 2026-12-25: One lifecycle for the Garmin connection (ST-48 P1, first part)

20261225010000. Spec `2026-12-09-endurance-provider-lifecycle.md`, sections 3
and 10.

- **The state is derived** in `v_integration_health`, with an `action` that names
  what a person must do. Connecting alone creates the status row, by trigger, so
  whichever setup step connects, the app sees "waiting for the first pull".
- **Only a rejected key stops the schedule**, not every failure marked
  non-retryable: one unreadable file is such a failure, and stopping there would
  stop every later run. The spec said "not retryable".
- **A failed run that is held in no form is remembered** (`activity_gaps`) until it
  is stored, comes in as a file, or is gone from Garmin. `complete_through` stops
  there.
- **The Mac obeys the same rule** by asking `/mac` for the marks before it pulls;
  `run.sh --force` is its "Try again". An older Mac checkout pulls as before.
- **A server pull already running when the athlete disconnects may finish**, up to
  its 150-second lease, and can leave one unused encrypted bearer. A Mac pull is
  refused at its next request.
- **Not here:** `coach_state.sources`, the screens, alerts, Garmin Starter.

## 2026-12-25: Rest alerts assume a paid plan's 400-second worker

The organization moved to Supabase Pro. An edge worker there may live 400 s, not
150 s, so `PUSH_WALL_CLOCK_SECONDS` now defaults to 400: with the app closed, a
three-minute rest was refused an alert and now gets one. This reverses the
default in "Rest alert while the app is closed". A Free project, or this one
after a downgrade, must set 150. The five-minute alert sweep is a late backstop,
not a substitute.

## 2026-12-25: The coach is told how far the running data goes (ST-48 P1)

20261225020000. `coach_state` gains `sources` (state, last success and
`complete_through` per connection, as local days) and marks `run`,
`run_domains_7d` and a dated `gaps.running` with `possibly_incomplete` when a
connection stops before today. The cap never cuts it. A disconnected source still
marks them, as the spec asks; an athlete who never connected one gets `'none'`
and no mark. `state_version` stays 1.

## 2026-12-25: Block review evidence (ST-52 P1)

20261225030000, `block_review_evidence`. Spec
`2026-12-09-block-review-and-proposals.md`, 3.1, 3.2 and its corrections.

- **The lifts are the block's, not today's.** `v_primary_lifts` is the last 8
  weeks, so a finished block lists its phase's primary lifts, then lifts trained
  as primary in the window, then the most trained.
- **e1RM start and end** are medians of the first and last sessions' bests, up to
  three each and never the same session twice; one session gives a start only.
- **Whole weeks only for hard sets**: the weekly view cannot be cut at a day, so
  a partial week is named in `missing`, not guessed.
- **Fatigue flags are the current ones.** The view judges each lift's latest
  session, so a flag later sessions replaced is counted in `missing`.
- **A model read for every caller**: a withheld run is counted, never measured,
  and withholds the gates of a phase that includes running.
- **A run ends** the day before the next run on any of its tracks, or when its
  plan is replaced.
- **No server vector yet.** Nothing native reads this until P4; P2 adds the
  frozen document and its fixture together.

## 2026-12-25: Block reviews are filed, not confirmed (ST-52 P2)

20261225040000, `review_block`, `get_block_review`. Spec 3.3, 3.4, 3.7.

- **The coach reads before it writes.** The spec had no way to see the evidence
  first. `get_block_review` with a window returns it with its citable ids and a
  hash, and filing requires that hash, so the text cannot describe other numbers.
- **The database builds and freezes the evidence** in one function. The service
  role holds insert and select on the table, and no update or delete.
- **Unread is what the cap counts**: two unread and undismissed. A read review is
  kept and stops counting.
- **A named proposal must be the athlete's and still waiting** when filed. The
  review stores its kind and id; its live state stays in its own table.
- **Reading and dismissing are named mutations.** A client session has no direct
  write to the table.
- **Synced whole, evidence included**, so a review opens offline.

## 2026-12-25: Exercise cost labels are words (ST-52 P3)

20261225050000, `propose_cost_label`. Spec 3.5.

- **Any of the three may be unsaid** (null, never read as low). The spec named all
  three; requiring them would make the coach invent the ones the athlete never
  mentioned.
- **One waiting label per exercise**, ten in all. A different one is refused until
  the athlete answers the first.
- **Read where the coach already looks**: `get_exercise_notes`, and beside
  `suggest_trim`'s answer, whose drop order does not read them.
- **"Never a number" is a test**: validate-db lists every view and function that
  may name the table.
- **Four named mutations** (set, confirm, dismiss, remove). Clients hold no direct
  write.

## 2026-12-25: A running coach's plan is protected in the database (ST-53 P0, P1)

20261225060000. Spec `2026-12-09-protected-plan-and-cross-modality-dashboard.md`.
Where the build differs from the spec:

- **Warnings are computed on read** (`external_plan_warnings`), not stored on the
  revision. The longest recent run changes them daily, and a stored one would be
  stale on the card that shows it.
- **`planned_efforts` holds only external sessions for now**: `external_plan_id`
  is not null until the engine drafts runs. Steps are a checked JSON column, not a
  `planned_effort_steps` table, because a session is never edited in part.
- **A key run on a lifting day is a warning**, not the refusal a race gets.
  Neither has a time of day, and lifting hours after a key run is ordinary.
- **`guardrail_allowed_actions` is unchanged.** It never offers a planned run as a
  thing to move; the constraint lives in `guardrail_check_program`.
- **Withdrawing acts on the newest confirmed revision** and hides every session
  from that day on, so an older revision never comes back.
- **The four mutations are online.** Each takes effect from "today", which an
  answer applied a week later would get wrong.

## 2026-12-25: The coach reads a running coach's plan (ST-53 P2)

20261225070000, `get_external_plan`, `propose_external_plan`.

- **`coach_state.running_plan`** holds names and dates from this week's Monday to a
  week ahead, not the calendar week: on a Sunday the week alone would hide Monday.
  Additive; `state_version` stays 1. It is cut whole just before the season.
- **`planned_runs` leaves `unknown` only when a plan is live.** Without one the
  coach still does not know what the athlete means to run.
- **The coach may replace its own waiting draft**, by naming it. Never one the
  athlete corrected.

## 2026-12-25: Which run answered which planned session (ST-53)

20261225080000, `match_effort`.

- **The match is computed, by day and order**, not stored. Distance would match
  better on a two-run day and worse whenever a run was cut short, which is when it
  matters. The athlete's word fixes the rest.
- **One run answers one session.** Given to two, the later word holds.
- **Today's line** carries the coach's run for today, `none` on a day the plan
  leaves free, and `unknown` when there is no plan. The words on the card wait for
  their frame (spec 3.5, P4).

## 2026-12-25: An unconfirmed program plans no sets either (#273)

20261225090000. The rest of #248's decision. `v_strength_gate_inputs` and
`evaluate_gate` counted a draft's sets as owed, so a phase could be held back by
work nobody had agreed to; `v_primary_lifts` let a draft choose the Strength
panel. All three now read confirmed programs. Sets done always count as sets.

## 2026-12-25: What was planned and not logged is listed (ST-80)

20261225100000. `v_prescriptions_not_logged`, read by `get_recent_sessions` and
`get_session_diff` as `not_logged`.

- **It says only that no set was logged.** Out of time, forgotten and done without
  logging look the same, so no reader may call it missed, or count it as a rate.
- **It does not settle PL-OPEN-ACTUALS**, which is about how sets in an open
  session count.
- No screen shows it. The coach uses it to plan the next session.

## 2026-12-25: A running coach's workout files become a draft (ST-53 P4, server half)

`endurance-sync` `/plan-files`; 20261225110000, `import_external_plan`.

- **Reading and saving are two steps.** A FIT workout file holds steps and a
  name, not a calendar day. The server reads it and stores nothing; the athlete
  gives each session its day and their own session writes the draft. A date in
  the file's name is offered as a suggestion only.
- **Totals only when they add up.** Distance or time is given when every step
  has one. An open step means no total, not an estimate from pace.
- **Repeats are carried on each step they repeat.** Repeats inside repeats
  become totals, and the result says so.
- **A target is put into words**, because the file holds a raw number: pace per
  km, bpm, percent or a zone. One it cannot say is listed as unreadable.
- **The share-sheet screen waits** on the import card's frame (spec 3.5, P1).

## 2026-12-25 Owner approved: an offline topo map, Bay Area first, and the coach plan screens

- **The map under a route is a downloaded region pack**, not Apple Maps and not
  a live tile server: any live map tells its provider roughly where the athlete
  runs, and ST-177 made routes owner-only. OpenStreetMap streets, trails and
  peaks from Protomaps; elevation from Mapterhorn; drawn by MapLibre Native.
  iPhone first, because its Mac library is new and thinly maintained. Options
  and evidence: `docs/superpowers/specs/2026-12-22-topo-map-options.md`.
- **First region: the San Francisco Bay Area.** No pack for a place means the
  plain line, as now.
- **The running coach's plan screens (P1 to P4) are approved** as drawn in
  `docs/design-log/2026-12-08-native-frames/coach-plan.html` (ST-53).

## 2026-12-25: Runs and body signals in the iPhone app (ST-179)

Record has three segments, Strength, Endurance and Body (frames N1, N2). The
last two are the Mac app's own screens and reads, so a rule about a run is
written once.

- **Saved routes, heart rate and sleep are deleted at sign-out**, unlike the
  phone's workout log, which must outlive it. They are only a copy.
- **A read uses one account's token only.** If someone else is signed in by
  the time it runs, it answers as signed out.
- **Not yet:** Record opening on the lead's segment, the run line on Today, and
  the frames' own type and colours; the screens use the system's for now.
## 2026-12-25 Map packs are GitHub releases, and their style names no server

- **Hosting: a release of this public repo**, not Supabase Storage. The data is
  open, a release costs nothing, needs no production credential, and never sits
  beside anyone's training data. GitHub learns that a region was downloaded, not
  where anyone ran: the app fetches whole files, never pieces.
- **A pack is never changed once published.** The app names the release and each
  file's SHA-256; a new map is a new release (`.github/workflows/map-pack.yml`,
  by hand only).
- **Contours come from zoom 12** (about 15 m a pixel; 13 since 2026-12-27). Zoom 11 was built first and
  its lines were visibly angular up close; the finer ones add 25 MB.
- **Names are English where OpenStreetMap has them**, because the bundled fonts
  hold Latin letters only.
- **The style takes every address from its caller** and a test fails on any
  other: one remote font or tile address would tell its server where the athlete
  runs.

## 2026-12-25 The run on the offline map, on iPhone (ST-179)

- **MapLibre Native 7.1.0, in the iPhone app only.** The shared screens take a map
  through one environment value, so the Mac app and the packages do not depend
  on it and keep the plain line.
- **The map shows only when the whole run is inside a region on the phone.**
  Otherwise the plain line, and a button to download the region where there is
  one. Nothing is fetched without that tap, and only over Wi-Fi.
- **Every file is checked against the SHA-256 shipped with the app** before it is
  kept. Regions stay out of the phone's backup and survive sign-out: they are
  public data and say nothing about the athlete.
- **On the run's page the map stays still**, so the page scrolls under a finger;
  a tap opens it full screen to move around.
- **The style and fonts are generated files in `native/App/Map`**; a test fails
  when they differ from `scripts/map-pack/style.mjs`.
- **The demo's made-up run moved from open ocean to public paths on Mount
  Tamalpais**, so the walkthrough draws a real piece of map.

## 2026-12-28: The phone asks for the routes of its older runs (ST-179)

A run that came in before the server drew routes showed "No route for this
activity" until somebody ran `run.sh routes` on the Mac, and nobody had.

- **A Garmin sync on the phone now does it**, after its own work and in the time
  left, five stored files at a time. It asks nothing of Garmin.
- **It remembers how far it got**, so a closed app goes on from there, and stops
  asking once every file was read. A file that fails is tried in three passes.
- **It never fails a sync**, and the 20-second background refresh leaves it out.

## 2026-12-27: What an offline map does when its download is disturbed (ST-179)

From a review of the map code, before the first region is published.

- **Wi-Fi only means no cellular at all.** iOS can call 5G "inexpensive", so
  `allowsCellularAccess` is off as well.
- **A download iOS ended says it stopped** and offers another try. Each tap on
  Download is its own attempt; news from an earlier one is ignored.
- **A new version of a map keeps the old one on screen** until every file of the
  new one has arrived, so an app update never takes a working map away.
- **The pack is built by a job that can only read the repository.** It runs other
  people's tools; a second job, which runs none, publishes.

## 2026-12-27: A running coach's plan on the iPhone (ST-53)

Built from the approved frames P1 to P4. What they left open:

- **Writes are online only**, through `apply_mutation` under an id derived from
  the act and its content, so a retry reads the first result. The server also
  remembers refusals; a remembered one is asked again under the act's next id,
  because what blocked it may be gone. A write that landed changes the saved
  plan's cache key, so an older answer is never served.
- **A run is on hold only from the server's verdict** for the same account day:
  bone stress, fever, or pain on the running side. The message to the coach states
  the reading and its day, never "since".
- **Steps are corrected field by field, not as text**, so targets and repeats are
  never lost. "Add a run" and the screen that gives each workout file its day were
  not drawn; they follow frame P1b.
- **Days the plan does not mention are not called rest.** A total time shows only
  when the plan gives one.
- **There is no "Open run" button** until a planned run has a page. The Mac does
  not read the plan yet.

## 2026-12-27: The trail map draws its own trails (ST-179)

The owner asked that the map really show trails. The street tiles hold narrow
trails only from zoom 13, their names from 14, and water and toilets at 15 alone,
so a whole run on one screen had fire roads and no trails.

- **`trails.pmtiles` is a fourth file in the pack**, made from the closest zoom of
  the streets already in it: 16 MB for the Bay Area, and no new source or credit.
- **Single track is dashed, fire roads are solid, both with a pale edge.** Ways
  marked private or closed are grey dots with no name.
- **A name follows a smoothed copy of its trail**, because switchbacks bend too
  sharply for a name to be set along them.
- **Places are the ones a runner stops for:** drinking water, springs, toilets,
  trailheads, ranger stations, viewpoints, camps and parking. Water that
  OpenStreetMap lists may still be off; the map does not claim it runs.
- **Trail surface and difficulty are not shown.** The source tiles do not carry them.

## 2026-12-27: Steepness, the map by itself, and where I am (ST-179)

- **Steepness is worked out on the phone from the run's own altitude and
  distance**, over 100 m, in five bands split at 5% and 15%. Unknown stays the
  plain line, never flat. On ground run twice the later pass shows, and the legend
  says so.
- **The band colours live in `GradeBand`, not in the theme tokens**, because they
  belong to the map. A test reads the shipped map styles and holds the bands
  apart from each other, the plain route, the trails and the fire roads, for
  red-green colour-blind eyes too.
- **A climb** gains at least 30 m at 3% or more, and goes on over a dip of 15 m or
  a tenth of what was climbed.
- **The phone's position only draws the dot.** It is never stored, logged, sent or
  reported. It is asked for at the first tap, and reading it stops when the map
  closes. Outside the region the map says so and does not move.
- **The map without a run opens where it was left.** The place is not saved when
  the map had moved to the phone's position, never for a run's own map, and is
  cleared at sign-out.

## 2026-12-27: Today's answer says when running is held (ST-53)

The verdict names one row, so a phone had to guess from it whether pain or fever
was also holding running. `training_picture_today` now carries `running_hold`.

- **It is present exactly when `blocks_running` is true**, from the same rules and
  the same order as the verdict. `today_version` stays 1: the key is an addition.
- **A missing key means unknown**, as an older answer has none. The phone then
  falls back to reading the verdict.

## 2026-12-27: MCP sign-in tokens must name an audience we accept (ST-36, BE-012)

- **`aud` must be `authenticated` or this server's own URL.** `authenticated` is
  what Supabase issues today; the URL is what it would issue if it honoured RFC
  8707.
- **Binding a token to this server waits for Supabase**, which drops the
  `resource` parameter and has no custom scopes. Until then a client the lifter
  allows gets the whole tool surface. Issuer is not checked separately: the
  signature check already proves it.
- **Revisit when** Supabase puts the resource in `aud`. BE-012 is deferred on that.

## 2026-12-27: iPhones receive alerts through Apple's push service (ST-162)

- **An iPhone is a `push_subscriptions` row** with `platform = 'apns'`, not a second
  table, so claims, leases, receipts and the ten-device limit are shared.
- **The signing key is three function secrets.** Without them iPhones are skipped
  and web push is unchanged, so this ships before the key exists.
- **Apple can read an alert's text**, unlike web push. It carries the alert's own
  words and nothing else about the training.
- **The iPhone's own rest alert stays local**: the app never schedules a server one.

## 2026-12-27: A map of ground, in three looks, with parts that turn off (ST-179)

The owner asked for a more stylized map, with parts that can be turned on and off,
and that it not feel like a road map.

- **Hills and trails first.** A road is one thin line in a quiet colour, with no
  outline and no name until you stand near it. Buildings, railways, pavements,
  town shading and neighbourhood names are left out; the hills are shaded harder.
- **Junctions are marked, with the distance along the trail between them**, worked
  out in the pack from how the trail lines meet. Under 400 m says nothing.
  A junction with a road is not one.
- **Looks:** Standard follows the phone's light and dark. Park poster and Ink are
  drawn by the same `scripts/map-pack/style.mjs` over the same files. A neon Night
  look was drawn and the owner did not like it.
- **Seven switches:** trails, fire roads, junctions and distances, names, contour
  lines, hill shading, and water, toilets and trailheads. The run, the water and
  the faint roads have none. A trail's name goes with its trail. The style names
  each layer's parts in its metadata, so a new layer needs no change in the app.
- **Contrast is held in every look.** A trail has an edge it stands out from at 6 to
  1, because shading darkens the ground under it; trails also hold 3 to 1 on every
  unshaded ground colour, and contours 2.4 (`build.test.mjs`).
- **It holds up close.** Elevation goes to zoom 13 (about 7.5 m a pixel) where
  Mapterhorn has it, with a contour every 10 m from zoom 15, 20 m from 13 and the
  hundreds alone further out. The pack's streets stop at zoom 14, which saves about
  what the finer hills cost.
- **Steepness keeps its own colours and its own edge on every look.** Tests hold
  each look's trails apart from them, and its text to a contrast of 4.5.
- **The choice stays on the phone**, like other presentation settings.

## 2026-12-27: A run on a 3D model of the ground

- **2D | 3D on a run's open map** (part of ST-179). SceneKit draws a grid of at most
  256 x 256 heights, read from the region's `terrain.pmtiles` by our own small reader,
  so there is no new dependency.
- **The map lies on it as one MapLibre picture**, in the chosen look and with the parts
  that are on, but without roads, words or hill shading: the scene lights the hills,
  and names stand up as labels.
- **Heights are drawn 1.3 times as tall**, and the screen says so. A missing tile is a
  gap, never a guessed height.
- **Nothing leaves the phone.** MapLibre takes a style for a picture only as an address,
  so the style is a file for a moment; the run is not in it.

## 2026-12-27: Ski days on the phone

- **A ski day has its own page, led by descent,** and never counts as running. Its map
  fades the day behind the one run picked from the list.
- **Run names are matched on the phone** against the downloaded map, never sent. A name
  needs half the run clearly nearest one piste; two pistes too close leave it blank.
- **A server without `v_ski_legs` reads as no legs,** so the page still opens.
- **Finished runs and ski days show on Today** under the lifting, from a read of their
  own that lifting never waits for and that never marks a lifting day done.
- **Trail signs follow the map's region** (`skiSigns`), never the phone; unsaid means
  words, not a colour. Red carries a dot.
- **Backcountry leads with climb.** Runs are "found", and top speed is only on its run.
- **Away from every piste reads "Off the marked runs"**; two lifts that fit give no name.

## 2026-12-27: The run view draws its own light, and films are made on the phone

- **The 3D run view has its own Metal renderer, not SceneKit,** so cloud and fog cover
  the line and the names. Shaders are written once (`native/shaders/scene.wgsl`) and
  converted by `native/scripts/shaders.sh`; both are checked in and a test compares them.
- **Trail names lie on an even sheet just above the ground,** and one shows only when
  the whole name can be read. Following each fold of the ground broke the letters.
- **Films are drawn on the phone in 2 s pieces,** because no iPhone allows graphics work
  in the background: leaving pauses, returning resumes. It never draws during lifting.
- **A film hides the start and finish by default.** Its manifest holds no coordinates.
- **The map credit is on every picture,** as the licences require.
- **Scenery is data** (`Scenery.swift`): colours, plants, air and ground per kind of
  land. Only forest exists yet.

## 2026-12-27: Edge Functions stay on Sentry 10 (ST-67)

- **`@sentry/deno` 11 needs Deno 2.8.3, and Supabase's runtime is 2.1.4.** Run in
  that runtime's own image, 11.16 and later fail to start and report nothing. CI
  uses a newer Deno, so its tests stay green. Dependabot no longer offers 11.
- **Try again when Supabase's runtime reaches Deno 2.8.3**, with `dataCollection`
  set to off by name: 11 collects request bodies and AI text unless told not to.

## 2026-12-27: A new write survives every fault we can inject (ST-29)

`scripts/write-fault-matrix.test.mjs` runs the PWA's real queue against the real
schema with a fault at each request, and reads back by exact UUID. It found no
lost, doubled or misfiled set. An IndexedDB abort no longer raises a second
"unhandled rejection" toast. Acceptance on a phone stays open.

## 2026-12-27: A ski day is an activity, told by its descent

The owner skis with a Garmin watch and wants a ski day to appear by itself, with
its descent, its runs and lifts, and a map.

- **`ski` is a canonical sport.** Downhill skiing and snowboarding, at a resort or
  in the backcountry: the days whose work is the way down. Cross-country and
  skate skiing stay `other`, as cycling does, because descent would misreport
  them; `sport_raw` keeps the label if they ever get a screen. Rows already held
  are re-mapped in the migration, except where the owner chose the sport.
- **No running rule sees it.** Descending on skis loads the legs too, but nothing
  here can say how much against a downhill run, so `v_legs_weekly` still says what
  it counts: runs. Revisit only with evidence.
- **Runs, lifts and climbs are a table, not laps.** `activity_laps` syncs and
  reaches the coach, and holds what the watch lapped. Garmin's format has a
  `split` message for each ski run and lift; those are used first, so the app
  counts the runs the watch counted. Some firmware is reported to have called
  lifts runs, so a split the height disagrees with is dropped and the height
  decides there, as it does in a file without splits. Laps are not used: an
  automatic lap on a long run looks like a run.
- **A climb is a leg.** On a touring day the way up is most of the work. It is
  told from a lift by its speed only, so a very slow drag or carpet can be taken
  for one. A touring day gets its ascent and its climbs and nothing more for now.
- **The watch's top speed for a run is not used.** It is one number that no filter
  can check; ours is the middle of three records.
- **A ski route keeps up to 3,000 points, not 500**, still inside the 20 kB the
  segments may take, and each leg's two ends are always kept. A made-up day of
  twenty runs (22,800 records) comes to 2,660 points and 7 kB.
- **Legs are as private as the route** and join it in `sync.never_sync`. The new
  views go to the athlete's session only, so the service role cannot read them.
- **Two descents are shown as two.** The watch's figure leads; the runs' sum and a
  flag go with it.
- **The ski map comes from Overture Maps.** The Protomaps build keeps cable cars
  and drops chair lifts and pistes. Overture's base theme is OpenStreetMap too
  (ODbL), so the credit gains one name and no second set of facts. It needs a
  Python with pyarrow in `scripts/map-pack/ski.py`; `--ski none` builds without.
  A region with no lifts or pistes gets no `ski.pmtiles`.
- **The pack holds OpenStreetMap's own grade**, from novice to extreme, because
  its colour depends on the country: easy is green in California and blue in
  France. The phone picks colour and shape by region.
- **Abandoned, disused, closed, planned and unbuilt lifts and pistes are left
  out.** Tahoe had six such lifts, drawn as open.
- **Names are in Latin letters where the map has one**, with the original beside
  it as `name_local`; without one, the original stays the name.
- **The licence goes with the data.** The manifest and the release notes name the
  Open Database License and its address, as it asks of a database made from one.
- **Later:** pistes mapped as areas (36 at Tahoe), connections between pistes, and
  cross-country tracks. **Not planned:** live lift status, slope shading and
  avalanche ratings, which an offline map cannot keep true.
- **The pistes and lifts are drawn by the app, not `style.mjs`.** Most regions have
  no ski file and a map may not name one that is missing, so `SkiStyle.swift` adds
  the layers when the file is on the phone. `style.mjs` stays silent about skiing.
- **Unproven until a real day arrives:** the thresholds in `ski.ts`, and which
  watches write ski splits. They were set on made-up days; no real track was used.

## 2026-12-28: The owner's iPhone can run the Garmin pull (ST-96)

Garmin refuses the owner's valid key from Supabase and accepts it from their Mac,
so the pull needed a Mac that is always on. The iPhone app can now do it, with the
owner's own key from the owner's own device. Whether Garmin accepts a mobile
network is not known. If it refuses, the app says so and suggests home Wi-Fi.
There is no proxy and no pretending to be another client.

- **The server's `/mac` routes serve the phone unchanged in what they trust.** Same
  validation, dedupe, fidelity and health. `ingest_devices.kind` says which device a
  token is, and it writes only while `pull_mode` names that kind.
- **`POST /phone` registers it, as the signed-in person.** The phone makes the token
  and sends the SHA-256. The user comes from the verified session, the kind from the
  SQL function, and an account without a connection row, which only the operator
  makes, is refused. No `supabase login`, no project access.
- **One device at a time, and the last one set up wins.** Two would ask Garmin twice
  for the same thing, though ingest is idempotent and no row would double. The other
  device's token is revoked, so its next run ends at our server before it calls
  Garmin. The phone asks Garmin about the key before it registers: a refused key or
  network leaves a working Mac as it was.
- **The run is ported to Swift, and held to the original by a transcript.**
  `phone_vectors.ts` records every request `runGarmin` makes in 19 situations; the
  Swift run must make the same ones in the same order. Running the TypeScript in the
  app would have meant a JavaScript engine around the key.
- **The phone sends Garmin's ZIP as it came and the server opens it.** No archive or
  FIT code on the phone, and one parser. An original that is not a FIT comes back as
  422 with its extension, and the phone sends the summary instead.
- **When it runs:** on opening the app, at most every 15 minutes; from
  `BGAppRefreshTask`, with a few downloads; and from `BGProcessingTask` while there is
  more to fetch. iOS decides about the last two, and Settings says that. A run cut
  short records nothing and the next one goes on from the saved checkpoints. Runs that
  Garmin turns away wait 15 minutes, doubling to 6 hours, or as long as Garmin asked.
  A refused key is not sent again until someone taps.
- **No background `URLSession`.** Each file is small, each step needs the answer to the
  one before, and iOS would keep the requests, bearer included, on disk.
- **Signing out removes the key, bearer and token at once, offline too.** Telling the
  server follows if it can. Disconnect ends the connection itself, and needs the
  server; activities stay.

## 2026-12-27: Every run on one map, a planned run's page, and a held run (ST-179, ST-53)

- **"Everywhere you've run" counts runs, not passes, and draws shared ground once.** Two
  recordings within 25 m going along the same line are one trail (12 m within one run,
  so switchbacks stay apart). Trails closer than that side by side read as one.
- **The phone reads `activity_routes` itself**, in pages under RLS, and fetches a line again only
  when `derived_at` changed. It needed no new view or function. Lines stay in the account's
  folder, which sign-out empties.
- **Facts only:** runs, distance, and what is left out. No share of trails, no score. Hikes
  and walks are not on it.
- **A planned run's page is read-only** and names the run matched to it. A past run with
  none is "not matched", never "missed".
- **The phone holds a run only from `running_hold`.** Without the key, or without a fresh
  "clear", it says it could not check. This replaces the fallback to the verdict.

## 2026-12-27: A run or ski day from a file, on the iPhone

So that a failed Garmin sync never leaves the owner stuck: `Export Original` from Garmin
Connect, shared to the app or picked from Files (FIT, GPX, TCX or a ZIP of them).

- **The app reads what a file is, not what it holds.** A FIT's `file_id` type sends a
  planned workout to the plan import and an activity to `/upload`. A ZIP with both, a
  route, a password or damage is explained and not sent. The server still decides.
- **Files wait in their own folder per account, not in the strength outbox.** A set is the
  only copy of itself; a file can be exported again. A file goes only with the token of the
  account that added it, and is removed once the server has answered for it.
- **Lifting first.** Queued sets go before a file, and nothing is sent during a workout.
- **The file's name stays on the phone.** The request says `activity.fit`: a name can hold
  a place, and request addresses are logged.
- **No server change.** Whether Garmin's copy was joined is read from `duplicate_of`.

## 2026-12-27: A map for bright sun, height lines by ground, and climbs on a ski day (ST-179)

- **Sunlight is a fourth flat look, always light.** Dark on light reads best in bright
  light, so it ignores dark mode and the picker says so. White ground, no hill shading,
  near-black trails, only the hundred-metre lines, water and the ways out. Everything under
  the run is near black or near white, so one crimson clears 3 to 1 against all of it
  (`build.test.mjs`). Over a ski area the run's white edge does it. Nobody has tried it
  outside yet.
- **3D has no Sunlight.** There the light is the point, so it uses Standard.
- **On the all-runs map Sunlight tells use by width alone.** A see-through line fades in the sun.
- **Standard's height lines are brown on earth, grey on rock, blue on lasting ice**, as on
  Swiss maps. A style cannot cut a line by a polygon, so `build.mjs` does it from
  OpenStreetMap's `bare_rock` and `glacier` and writes `ground`. Brown also means nobody
  has drawn the ground; it is not a claim that there is no ice. A pack built before this
  is brown everywhere.
- **A climb on a ski day is its own kind of leg**, dashed on the map and never named after
  a piste or a lift.
- **The day's figures come from `v_ski_days`, with their source in words.** Its climb never
  includes a lift; the activity's own does, so that one stands in only for an older server.
  Climbs and no lift is laid out as a tour, whatever the watch called it.

## 2026-12-27: Snow, dust and pollen in the 3D view (ST-179)

The owner asked for snow and particles.

- **A ski day is snowy in 3D.** Someone skied there, which is the dated source that snow on
  the ground was waiting for. No other run is given snow because of its place or month.
- **What floats follows the land:** falling snow on a ski day, a flurry on High mountain,
  dust in the Desert, pollen elsewhere. Paper has none, and no snow: it is white already.
- **Specks hang in the scene, not on the screen.** Hills, trees and the line hide those
  behind them. Each is a function of its number and the time, so film pictures can be made in
  any order. They stand still where the clouds do (Reduce Motion, Low Power Mode, a hot phone).
- **"Snow and dust in the air" switches them off**, offered only while the 3D view is open.
- Not yet run on an iPhone.

## 2026-12-27: Pistes, dark woods and water in the 3D view (ST-179)

- **On a ski day the pistes and lifts are cut out of the woods**, from the region's own
  `ski.pmtiles`, 46 m and 14 m wide: the file has lines, not edges, so these are drawing
  widths and no claim about a piste. A glade stays wooded.
- **Woods are dark under their trees, and trees are only lightly snowed.** White is kept for
  where people ski. Pistes replace summer's trails, and only woods have plants.
- **Water has depth, the sky and the sun in it.** Depth is told by how much water lies
  around, so it is a look and not a sounding. Paper keeps its flat water.
- Lifts are not yet drawn as lines in 3D.
## 2026-12-27: Trends, the training week, zones and season on the iPhone

The Mac app's own screens and reads, as for runs and body signals, so a rule is written once.

- **Trends is the fourth tab**, for every lead (frames, decision 3). The season, every
  lift, body signals and running zones open from it: the frames give the phone no tab or
  sidebar for them.
- **The whole week opens from a row at the top of Program**, on a page of its own. The
  frames draw it on the page itself (decision 4). Program's own week is what plans and
  starts lifting, and works offline; this one needs a connection the first time. Joining
  the two is still to do.
- **On a phone the season is one page to scroll**, with planned days as rows: a SwiftUI
  table there shows its first column only.
## 2026-12-27: A ski season starts with autumn

The ski season page on the iPhone and the Mac: ski days, total descent, runs and lifts,
top speed with its day, the runs skied most often, and every day.

- **A season starts on 1 September north of the equator and on 1 March south of it.** Snow
  skied in July belongs to the winter it fell in, and October's first days to the next. The
  northern one is called "2026/27", the southern "2026 southern winter" (`SkiWinter`).
- **The hemisphere is the day's, from its own route,** so a trip south in August is a season
  of its own. Without a place, June to October counts as south, when most of the north has no
  snow. A northern day in those months with no GPS is therefore filed wrongly; it still shows.
- **The date is the account's day** (`app_tz`), never the phone's. Two recordings on one date
  are one ski day.
- **Every total says how many days it covers.** A day without a figure is listed as unknown
  and never added as zero. Climb leads only when more than half of the days were tours.
- **The runs skied most often are named on the device,** from the map it holds, with the
  rules of the day's own page. One name more than 10 km apart is two runs. What has no name is
  counted, not guessed. The Mac has no map, so it says that instead.
- **No new view.** The page reads `v_live_activities`, `v_ski_days`, `v_ski_legs` and
  `activity_routes` under the owner's RLS, in the app that already read them (ST-177). The
  season's list keeps only which side of the equator a day was on. No tool, coach context or
  sync stream gained anything.
- **No score, no share of a resort, no comparison of winters.**
## 2026-12-27: The person corrects what the coach remembers, on the iPhone (#94, ST-79)

- **It is the person's screen, not a coach change.** It reads, updates and deletes
  `coach_memory` under the owner policies that were already there. No migration, and
  `forget` and `update_memory` stay off for the coach (ST-140).
- **Online only.** A correction queued offline could land hours later on top of a newer one.
  Nothing is saved on the phone either, so an old copy cannot show a deleted injury.
- **A write names the version that was on screen** (`updated_at`). If Claude Desktop or
  another phone changed it since, nothing is written and the new wording is shown.
  When an answer is lost, trying again finds the change already made and says it is saved.
- **`source` is shown and never changed.** A corrected fact still says where it first came
  from; the change shows as its date.
- **A deleted fact can come back** if the person says it again: the extraction pass keeps no
  list of what was deleted, because that list would itself be memory.
- **"Connect an assistant" shows the address from the build's own configuration** and the
  steps. No token is shown or made: the assistant opens the sign-in page. Disconnecting is
  still on the web app, and the page says so.
## 2026-12-27: The iPhone app reads the local store, behind a switch (ST-167)

- **Off by default,** in Settings beside the mutation switch, until it has been used
  on a real phone. The old path stays and answers whenever the store cannot.
- **What a pass proves is kept beside the rows.** A mutation's overlay goes when it was
  acknowledged before a pass that `isWhole` began. Its id is saved in the store file, so
  a set another device voids later is not brought back by this phone's log.
- **Writes that skip the log mark the rows they overtake,** before and after they are sent
  (plan edits, drafts, training maxes, the overnight sweep, a coach turn). Those screens
  read the server until a pull has caught up.
- **No page is asked for while a workout is open,** and the workout screen never reads the
  store: its bootstrap is still the server's answer, and a failed one still disables LOG.
- **e1RMs, goals and a lift's records are still fetched and cached.** No metric is worked
  out on the phone.

## 2026-12-27: The map comes with the run, anywhere in the world (ST-179)

The owner: "it needs to work wherever in the world I run or ski without a setting change".
This replaces picking and downloading a published region as the way a map gets on the phone.

- **Opening a run or ski day fetches the map around it**, 5 to 10 MB in some seconds, once.
  Later runs inside it use the same one. A published region still works and wins if present.
- **The phone makes it itself, in a region's own file format** (`StrengthPresentation/Area`):
  streets from Protomaps' newest daily build, heights from Mapterhorn, height lines and
  joined trails worked out here, lifts and pistes from OpenStreetMap's Overpass servers. So
  the flat looks, 3D and films need no second path. The rules are `scripts/map-pack`'s.
- **What this tells others:** the map servers see a block of 3 to 5 km tiles and the phone's
  address, never the line, a time or an account. Fetching a whole region told them less; one
  or two people using it chose this. The line still never leaves for a map.
- **Over 5G too, but never in Low Data Mode.** At most 1.5 GB is kept, out of the backup, the
  longest unused going first. A map its owner removes stays gone until asked for.
- **Signing out removes these maps.** Their names say where the last person ran. A published
  region says nothing about anyone, so it stays.
- **A very long run gets less detail, in up to three steps**; past that, the plain line.
- **Lifts and pistes are asked for on ski days only**: volunteers run those servers. If none
  answers there is still a map, and the next launch asks again.
- **Trail signs go by where the place is.** Where that is not known, the level is in words.
- Not in it yet: the satellite ground colours, so 3D does not choose Desert by itself here.
- Protomaps asks apps with many users not to read its builds directly. For the two or three
  people here it is what the files are for; a wider release would need its own copy.

## 2026-12-28: A ski day is shown on a trail map the phone paints (ST-179)

The owner: match "the standard waiting ski resort map style", stylised, in Golden hour or Frost;
and "always designate lifts and runs differently. Maybe we add little 3d lifts?"

- **The phone paints it, for any resort,** from the lifts, runs and heights in the map it already
  has (`StrengthPresentation/Painted`). A resort's own picture would need matching by hand and
  puts a track up to 190 px off its run where no lift is near. This one shares one projection
  with the track, so a run lies on its piste.
- **Seen from the resort's foot, from the side that hides the least.** 24 directions are counted.
  What a hill hides is not drawn: lift, run, name or track.
- **Only the resort of the day.** Lifts and runs joined to where the day went, across gaps up to
  450 m; a neighbour across the valley is left out.
- **A lift never looks like a run.** Painted and in 3D it is cable, towers, chairs or cabins and
  a house at each end, many times their real size, or they would not be seen. On the flat map it
  is plum with cross-ticks. A lift's name is white on plum; a run's is in its sign's colour.
- **Woods are dark to the ground,** so the pistes stay the lightest thing beside them. Where the
  map has no woods, height decides.
- **It is the first thing a ski day shows; 2D and 3D are one tap away.** Without lifts or runs on
  the map, or if painting fails, the flat map is shown as before.
- **The finished picture is kept in the phone's caches** and goes at sign-out: it says where the
  person skied. It never leaves the phone (ST-178).
- **Live lift status** was "not planned" (2026-12-27) because an offline map cannot keep it true.
  The owner wants it later, with the time it was read. Not built.
- Unproven: how long painting takes on an iPhone, and a real track on it.

## 2026-12-28: Parts of the trail map switch on and off, and a playhead runs along every route (ST-179)

The owner: the maps feel "kinda cluttered", worst on ski days; "we just need to turn on and off
things in the map and have it remember the choice"; and "drag a playhead and see where in the
route I was and see some instant stats at that point".

- **The painted map is a landscape with marks on it.** Every mark belongs to one of eight parts
  (`PaintedPart`). The landscape and all the marks are kept; a switch only draws again, it does
  not paint again. Names take their places in a fixed order (peaks, runs skied, lifts, other
  runs), so a switch never moves the names that stay.
- **Until someone chooses, a ski day is quiet.** The names of runs not skied, and towers and
  chairs, start off on the painted map; summer trails, fire roads and distances start off on the
  flat and 3D maps of a ski day. Lift plates and station houses are smaller.
- **Ski days and runs remember their own switches,** on this phone only.
- **One playhead for every map** (`RouteTimeline`, `PlayheadBar`): under the map on the page and
  on the open map, marking the painted, flat and 3D view. It takes the place of a ski day's
  height chart, which showed the same line. The route's place still comes from distance run and
  the kilometre markers (ST-177: the stored route has no times).
- **A figure the watch does not have at that moment is a dash,** never the neighbour's. Behind a
  hill the marker is a ring. A ski day shows speed and which run or lift it is; no distance,
  which is partly lifts, and no steepness on a lift.
- Unproven: how it feels under a finger on an iPhone, and how fast a switch redraws there.

## 2026-12-28: The route in colour, and the day's best moments (ST-179)

The owner chose these two from a list of what else a map could show.

- **One control, "Colour", for every map:** steepness, pace (speed on skis) or heart rate, in five
  steps with their ranges in the legend. It replaces the Steepness button. Only what the activity
  has samples for is offered; the choice is kept on this phone, ski days apart from runs.
- **What is unknown stays the plain line, and a lift is never coloured** (`RouteTint`). A stretch
  under 40 m joins the one before it, so a stumble is not a stripe.
- **The steps:** pace runs from slow to fast within that run, since a trail and a track share no
  scale; ski speed has the same steps every day; heart rate uses the athlete's own five zones when
  they are set, else low to high within the activity. No step is called good or bad.
- **On the painted map the colours take the place of the day's line,** and the names of the runs skied
  step beside it, which otherwise hid half the colour.
- **Highlights are places to go to, not scores:** one tap moves the playhead. The fastest minute
  is over a whole minute, as one sample of a watch is easily wrong. None is on a lift, or where
  the route is left out near home.
- One ski run brought out of the day keeps its own colour; the day's map has the others.
- **Racing an earlier self** is wanted too, on one condition: the app finds the same route by
  itself, with nothing to tag. Not built.

## 2026-12-28: The trail map shows the day first, and its layers lie as they do on the hill (ST-179)

The owner: the houses "are in front of the trees and don't integrate"; "get the layering right";
"explore different data representations to see what is clearer"; "we don't want complexity".

- **Compared on Northstar:** every name, names of the day only, numbered runs, and the line in
  colour. The day's names won: one name for each piste however often it was skied. Numbers send
  the eye to a list, and pile up where a piste is skied twice.
- **What was skied and ridden is named; the rest is drawn quietly.** Lifts not ridden are one thin
  cable. If the watch told no lift from a run, every lift counts as ridden. Seven switches in place
  of eight: "All the other names" covers runs and lifts. It, the other runs' colours, and towers
  and chairs start off.
- **Lift houses are painted into the landscape** (`PaintedHouse`): boards, snow, a drift, a shadow,
  the same air, and trees before them. They stay when lifts are switched off. Cables come down to
  them. Magic carpets have none.
- **Trees and houses nearer than the day's line overlap its edge.** None reaches past its middle: a
  tree that would is drawn smaller or left out, so the line is never lost in a wood.
- **Names of the day stand straight beside the line,** never on it.

## 2026-12-28: One look for every native screen

Today, the session, Program and Record were drawn in Chivo on outlined cards; Trends, Body, Season, Week and Endurance, which the Mac shares, in the system's type on borderless ones. The colours, type, cards and buttons are now one module, `StrengthStyle`, in the StrengthUI package, and both the app and the shared screens draw with it. The colours are still generated from `pwa/src/styles.css`. A tab opens with its name large at the left; a page opened from it has its name in the bar. The Mac keeps the system's type and card. Lifting is the accent colour and running the info colour on every screen.

Logged sets are written one way (`SetWords`: "110 kg × 5, 5, 4", "65 lb each × 12"), days one way (`Dates.day`), and a day without a name counts from one (`DayTitle`).

## 2026-12-28: Older runs of the same way are found, not marked

A run's page compares it with the older runs that went over the same ground in the same direction. Nobody draws a course: the lines say which runs share at least half of this one (or 5 km of a long one), and each time is of the stretch all of them share, at least a kilometre. Times include stops, as the watch has them. One can be picked to run beside this one on the map, with how many seconds ahead or behind. It is worked out on the phone from the account's own routes (ST-177); the newest five are compared, since each is a whole recording. Ski days are left out: a day is many short runs, and the season's page already counts those. Rejected: courses the athlete names and saves (another thing to look after), and matching runs in SQL (the routes would have to be compared on the server for a picture only the phone shows).
## 2026-12-27: A pack can say what the ground is

- **`ground.pmtiles` holds what covers the ground, bare ground's own colour and the
  ecoregion**, from ESA WorldCover 2021, its Sentinel-2 picture and RESOLVE Ecoregions
  2017. All are CC BY 4.0, so it is a file of its own beside the ODbL ones, with its own
  licence, credit and list of ecoregions in the manifest and in the file.
- **512-pixel lossless WebP, like the elevation**, so the phone needs no new decoder.
  Zoom 12 is class (red) and ecoregion number (green) on the elevation's own grid; zoom
  10 is colour. The two never share a picture. Bay Area: 7.7 MB, 5.7 of it classes.
- **Classes are ESA's numbers, untouched.** Snow and ice is where 2021 had it, never a
  claim about a day, and no place name decides anything.
- **Colour comes only from ground that is bare all through**, not under snow or in blue
  shade, and spreads 2 to 4 km so that thin soil under scrub has one. Black is unknown.
  The snow mark, 0.25, rests on White Sands, Handies Peak and the Mer de Glace.
- **A source that does not answer fails the build**, before the long steps. Only
  `--ground none`, a choice in the workflow, leaves the file out; the app then draws as
  before.

## 2026-12-28: The iPhone's strength screens lead with one fact and one action

The owner asked for the app to feel like one design, with strength and analytics cared for as much as endurance, and no complexity.

- **Today** puts the workout and Start above everything except safety and problems. A finish shows as done from the phone's log only until a later server read can answer.
- **Visited tabs stay alive** and read again when shown; tapping the current tab returns it to its start. All of it resets with the account.
- **A plan's per-hand load reads "65 lb each"**, as a logged set does.
- **The live session** keeps the plan, last time and the coach's words on screen while resting. "End rest" hides the countdown and cancels its alert but keeps the clock, so the next set records the real rest. After a superset's last set, or when nothing is left, the clock only measures, and the dock leads with "Finish session".
- **Removing a set is a void with no replacement.** Removing the newest also stops its clock. A set logged on another device cannot be fixed until its note has been read, so the note is never lost.
- **Finish** says what was done beside last time, as plain facts, then opens the finished session.
- **Record opens on past sessions**, with lifts behind a switch. Every lift and every session has one page, opened by its id from anywhere. What was planned stands beside what was done, never as a score. Body signals live only under Trends.
- **Trends is six short blocks**, each a question, one sentence, one picture and one way in: worth noticing, lifts, muscles, week, running, body. This replaces the "Load first" order of frames R1 to R3; with an endurance lead, running follows the first block. Flags are separate facts, never combined, and the block is absent when there are none. Lifts show two server values side by side, with no difference worked out on the phone. Load lines, medians and estimates moved to a page of their own.
- **Muscles are a heatmap** of eight weeks (`v_weekly_fractional_sets`): bars with a minimum tick were compared, and showed only one week. The running week is never outlined as too little.

## 2026-12-28: The Mac plans, and wears the phone's look

The Mac has the phone's type, colours and cards, and four panes: Today, Program, Record and Trends. Lift and session
pages, run maps and ski maps share source with the phone. This supersedes "The Mac keeps the system's type and card".
The Garmin pane is gone, because its delivery did nothing.

Program edits plans; sets are still logged only on the phone. The Mac does not link StrengthPackages, which would bring
GRDB, supabase-swift and macOS 15, so the payload builder moved to StrengthCore and both apps use it. Edits, trades and
new days go through the registered mutations; added rows (guarded by the lock trigger) and draft answers (guarded by the
revision) are direct writes, as on the phone. Moving a day to an empty date waits for a locking function, so the Mac
offers a copy. Copying or saving a day now carries its target RPE, which the phone used to drop.

## 2026-12-28: Widgets, Siri and the coming days

The iPhone app keeps one versioned snapshot of the coming days for widgets and Siri: names, plans and done marks, with
no notes, health or location. It is deleted at sign-out and on an account change. The widgets stay off until the
extension holds the app group. A start asked for from outside goes through Today's own start.

## 2026-12-28: Swaps, warm-ups, bests and the share picture

A swap in a session is a skip plus an added lift: the plan is never edited and there is no new kind of write. The
stand-in's sets carry no prescription id. Suggested warm-ups are computed, never stored, and logged as warm-up sets. A
best is a fact read from live sets and the record views, and is not shown if any of that was not read afresh. The share
picture leaves out notes, ratings and skips. Record's search covers only what the phone holds.

## 2026-12-28: Saved first, one search, one day mark

- **Saved first:** Today and Program show the plan this phone saved while they ask the server. The saved copy says how old
  it is; a read that then fails says why. The live session still keeps LOG off until its sets are read.
- **Program** can look at any week. A running plan's runs are matched to the days on screen by date, whichever of the
  plan's Monday weeks they are in; a week that gave no answer is said to be unread, never to have no runs. Today and
  Program take a day's mark from one place (`PlanDayMark`). A plan written on the phone refreshes the widget's snapshot.
- **Record** has one search over lifting and activities. Strength results never wait for the activities. A planned day is
  counted in exercises on every device (`PlanWords.day`); "lifts" as a count is for chairlifts. A session with no plan
  stores no name; `SessionPage.title` names it from its lifts. Weeks the server totals stay on Monday.
- **Trends** shows once its notices and first two blocks are read, or after two seconds. Notices that come later stand
  last until the page is opened again, so nothing being read is pushed.
- **Check-in** is one tap for energy and one per tag; the note and the place of a pain open when wanted. After saving it
  says at most one line, a count from history read in the last ten minutes: never a score, a mean or advice. Check-ins
  still feed no daily trend. Siri opens the sheet and does not save by itself.
- **The Mac's plan** keeps no queue. Typed text not in the plan stays on screen, waits behind an unsettled change, and is
  asked about before a window closes (macOS 15 and later) or the app quits. On macOS 14 closing sends it.

## 2026-12-28: The MCP server guides its reader

The server returns `instructions` and four argument-free prompts (`lib/guidance.ts`). They are signposts, not gates: the
tools and the database still enforce every rule, and no prompt counts as approval. The in-app coach sees neither, so
nothing it needs may live only there. Answers are compact JSON. `get_program` takes optional `from` and `to`, and a
partial answer says so. Reads that do not need each other's answer run together, each still scoped to `db.ownerId`
(`lib/roundTrips.test.ts`). The tools and the coach's allowlist are unchanged. Not done: merging tools, output schemas.

## 2026-12-28: The exercise library is browsed from Record, and its demo moves

One in-memory index per account serves the library and the picker, with the existing matcher and the swap feature's
ranking. The start and end photos play as a loop that can be paused, and stand still side by side under Reduce Motion.

## 2026-12-28: What the phone saves is controlled in Settings

The full-screen maps no longer offer to remove the map. Settings, Saved on this phone, lists what can be fetched or made
again (maps, ski pictures, the film, saved runs and routes) with sizes, and removes one or all. The log, unsent writes,
waiting activity files, the offline plan, the synced copy and preferences are never offered. Nothing open, downloading or
being made is removed. A page that reads shows its saved copy at once (`SavedCopy`), and the server's answer replaces it.

## 2026-12-28: The live session gets back what the old app had learned

RPE tapped during a rest or mid-round rates the set just logged, as a correction; after the rest it is for the next set.
The plan suggests whether a set is a warm-up and one tap beside LOG decides; once working sets have begun, an owed warm-up
is no longer suggested. Any logged set can be fixed from the List. Bodyweight lifts, timed holds included, show a load
only when asked for or not zero; `load_kg` is unchanged. The finish draft stays on the phone until the session is finished
or discarded. A planned day that is not done can be trained on any date and keeps its own.

## 2026-12-28: Today's one line, the whole list of runs, and the bug button

- **Today** can carry one line. It repeats the server's verdict in its own order and adds no threshold. The phone can
  answer adaptation proposals through the owner's existing update: a yes is recorded and edits no plan. A saved copy never
  supports an all-clear, and a hold is never hidden or put away.
- **The activity list** goes on by itself to 3,000, in pages of the server's 1,000, and can show one kind only. A track run
  without a route says its line falls in the part left off near the start.
- **The bug button** is in the bar of every tab, of a workout and of a map. It first floated over the page, as the PWA's
  did, and lay on the set numbers and the coach's words.

## 2026-12-28: A track run is read as the workout it was

- **Reps** are found in the recorded pace, sharpened by lap presses or the watch's own steps where there are any
  (`RepSession`). The page says how it knows. A length that fits no track distance is said as "about". Nothing is stored,
  and a run that does not look like a workout shows none. The reps of a set race each other on a drawn track
  (`TrackRace`), with the best of the last time as a ring. Placed by pace, not by GPS, and it says so.
- **A run's page** has parts: Workout, Overview, Charts, Splits; only those with something in them. An opened page covers
  the Record tab's own switch. The map row scrolls away with the list; adding a file is a plus beside the switch.
- **Maps** are pieces: a new area takes what a map beside it already holds (up to half a year old) and asks the servers
  only for the rest. The closest street tiles are kept for this. A map that lies inside a larger one goes at next launch.
- **A film's bar** goes from nothing to full once. Pieces that will not join are kept, joined again, then encoded once more;
  only an unreadable piece is drawn again.

## 2026-12-28: Body shows a night, a week and a month on the athlete's own range

Sources: `docs/research/2026-12-28-hrv-body-insights.md`.

- **The range stays the server's.** A 7-day average is held against `v_wellness_signals`' band (28 nights, mean ± 0.5 SD).
  A single night is held against mean ± 1 SD, derived from that band, because one night varies more than an average.
- **Display-only figures are computed on the device** from the nights already read: the nightly range, the 7-day line (3
  nights or more), the swing (5 or more) and the comparisons. None is stored, sent to the coach or used by a rule. If
  anything else needs one, it moves to a view.
- **Above and below are treated alike**, with no score and no colour. The studies' rule is told as what the studies did;
  nothing gates or changes a plan.
- **Logged things sit beside nights as observations.** Comparisons need 3 nights on each side, carry counts, and leave out
  nights whose training load is unknown. A night carries its morning's date, so training belongs to the next night's date.
- **A night stands out** only when HRV and heart rate leave the range in opposite directions, or one passes 2 SD.
- **Not done:** alcohol and travel (not logged), a 60-day baseline, and cycle data, which is never read here.

## 2026-12-28: Ground gone over twice is drawn as strands, and a hill hides the route

- **Strands.** Each further time over the same ground (within 16 m, for at least 80 m, the same or the opposite way, and
  the same kind of going) is drawn beside the first, on the first one's line, up to four; more only fill the band
  (`RouteStrands`). The 3D view, the flat map, the painted trail map and the small sketch draw from the same strands. Only
  drawing moves: distance, time, taps and the playhead keep the recorded places. The painted map draws no strands for a
  lift, whose two cables would then say something false.
- **Hidden means hidden.** The faint line through a hill is gone from the 3D view. Whether a hill hides a point of the line
  is asked of the ground itself (`seen` in `scene.wgsl`), so it ends on the ridge. Trees close to the line no longer cut it.
- The activity's page is worked out once for each answer, off the main thread.

## 2026-12-28: A run through a town is drawn in a town

The 3D view and the film read streets and buildings from the street tiles a map already has (`CityGround`), so nothing new
is downloaded. How built-up it is is worked out place by place from the share of ground under roofs. A park inside a town
stays green, a hill beside it stays a hill, and where there are no houses, or no tiles of zoom 13 or closer, the picture is
what it was.

- **Blocks, not a map.** Buildings are plain blocks and streets are soft strips under everything: no names, no road colours,
  no paths between houses. Beside the run a block may only be as high as half its distance from it, so none hides the line.
- **Not to scale, and it says so.** A house is drawn about twice its height, or a street of them is a flat floor; a tower
  less so, and beside the run less still. The note on the screen says only that buildings are larger than they are.
- **A building anywhere.** A hut, a lighthouse or a ranch far from any town is drawn too, alone: streets, paving and lawns
  keep to towns, so a trail run still looks like hills. It is never smaller than can be seen, of a farm's sheds the largest
  few stand for all, and trees keep away from it. On a long run the closest tiles are read only along the run (48 at most).
- **Ski days** have the village's houses under snow, without its streets, and none where a lift's own house stands.
- **Landmarks** (`Landmarks.swift`) are a table of plain solids at true places: San Francisco's bridges, towers and a few
  more. Places are OpenStreetMap's, heights Wikipedia's; no model or texture is anyone else's. Where none is in the picture
  nothing is built. Another city is more rows. They go with the same switch, and are named after the run's ends and before
  the hills.
- **A run over a bridge is on its road.** The heights a map has are the water's. A run that goes along a bridge of the table
  for 250 m, within 40 m of it, is lifted onto it, with its marks; one that passes below stays there. That bridge is drawn
  even with the switch off.
- **Any other bridge** the map itself calls one (`is_bridge`): where the run follows it for 40 m and the ground between its
  ends drops more than 4 m below them, the run is held level between those two ends, on a plain narrow road. It is never
  higher than that line, so a run that in truth went down below is moved by little. Water alone is no sign of a bridge: a
  beach under a cliff has the same heights.
- **The run stays in sight.** On a bridge between two tower legs it is drawn along the middle of the road, and the towers of a
  bridge that is run over are slimmer. A hill's name is left out where it would lie across a tower.
- **A limit.** At most 180,000 triangles for all blocks, made off the main thread once and never per picture.
- **One switch**, Buildings and streets, in the 3D view only, kept with the others. The film shows them always.

## 2026-12-28: A finished session says how it went, and can be fixed

The finished session's page sets each lift beside its last time in words ("+2.5 kg at the same reps", "One more rep"), with
one small mark. It is the same page in Record.

- **Which last time.** The same day of the plan if it was done before, else the last session with the lift. The line says
  which, with its day and its sets.
- **No score.** The best set leads: its load, then its reps, then how many sets. A lower number is stated as plainly as a
  higher one. RPE is not read, so a missing one is never taken as easy. "First time" is said only when all of the past was
  read; a past that could not be read says so. Two sets that may have been written differently (one hand or both) are shown
  and not compared.
- **One way to fix a set.** The live workout and this page share one editor and one write path (`FixableSession`,
  `SetFixes`): a new row at the same place with the old one's void held behind it, or a void alone after one question.
- **Refused** for another account's sets, and for sets known only from a saved copy: one of them may have been fixed
  elsewhere since, and a second fix would leave two.

## 2026-12-28: The order of a workout can be changed while it is under way (iPhone)

The rack is taken, so another lift comes first. "Do later" on the current lift does it in one tap; List has "Change order",
a short list with drag handles and arrows.

- **As in the web app:** the order is this session's, on this phone (`session_order:<session>`): never synced, never the
  plan's, and forgotten at Finish or Discard. What moves is the entry: a lift with its ramp, or a whole superset. A section
  is only a heading, and two runs the plan kept apart are never joined (`SessionOrder`, the vectored port).
- **Done and skipped lifts stay put** and the others change places around them (`LiftOrder`). An arrow goes to the nearest
  place that is allowed, so it can reach all that a drag can.
- **"Do later" brings the next lift ahead**, so the one put off comes right after it and not after the accessories. Tapped
  again before a set is logged, it passes over lifts already put off: otherwise two taken racks would only change places.
- **The lift on screen** gives way to the one now first only if nothing was logged or entered on it. The web app never
  changes it. A rest goes on, and its alert and the lock screen name the lift that comes next now.
- Nothing is logged while the order is being changed: the dock is away until Done.

## 2026-12-28: "Your week" closes one week and opens the next

One page: what was done, which lifts went up or set a best, the body against its own usual range, and what is planned next.
It opens from Trends, and from one line on Today on Sunday from 17:00 and on Monday, which can be put away for that week.

- **Nothing new is calculated.** Every sum, status, range and flag is a read or model another screen has. The lifts that moved
  are the server's `up` and its rep records for that week. Planned and done are two counts, never a ratio; there is no score.
- **At most one thing to notice:** today's safety sentence (rows 1 to 4, or a hold on running), only on its own day, else the
  newest of the server's flags about a set of that week. An injury otherwise stays on the screens that have it.
- **Missing is not zero.** Each part may fail alone and is then named. The body is only known for the last seven days, so an
  older week has no such section rather than today's numbers under an old name.
- **Saved weeks** are kept by their distance from the current week. A copy whose Monday is not the one asked for is never
  shown; the right one is looked for under its old distance and said to be old.

## 2026-12-28: A hold says when it reaches its target, and outlives its screen (iPhone)

- **The rest's own alert.** At the target there is one tone and one haptic, by the same notification, so a locked phone
  sounds too. The rest's sound setting decides for both ("Sound when a rest or hold ends"). The hold goes on until stopped.
- **The target is the seconds on screen** when the timer starts: the last hold's, or a minute. A prescription has none.
- **Starting a hold ends the rest countdown before it.** Its alert during the hold would sound like the target. The time
  since the last set is still recorded.
- **Kept** as when it began (`session_hold:<session>`, this phone only), and forgotten at Stop, Log, skip, Finish or Discard.
  The workout opens again at the lift being held. One older than two hours is not brought back. It never logs a set.
- **Sets changed on another device** are read again when the app is back after a minute away, by the read the workout opens
  with. No pull runs while a workout is open, on purpose, so the synced rows cannot say; a phone that stays on the workout
  shows the change only when it is opened again. A set fixed elsewhere no longer stands beside its replacement: one the
  server had before the read, and is not in it, was taken away there. Numbers the lifter entered stay, as do the open lift,
  the rest and a fix in progress; numbers only staged, for a set that is no longer next, are staged afresh.

## 2026-12-28: widgets, Apple Health and push are switched on together (ST-162)

- All three need a capability on an App ID, and a device build does not sign
  without it: HealthKit, Push Notifications and App Groups on
  `productions.graphite.strength`, App Groups on `productions.graphite.strength.rest`.
  They are one change, so there is one new signature to prove and one change to
  take back.
- Apple Health is written, never read: finished workouts only, off until
  switched on in Settings. Sleep and heart rate come from Garmin.
- Until the APNs secrets are set, a phone gets no server alerts. Rest and hold
  alerts are the phone's own and need none of this.

## 2026-12-28: a film's pieces are copied together, not exported

- The system's export session refused good pieces for as long as the app stayed
  open, and the job then drew the whole film again, without end. That was the
  progress that reached 100% and began again.
- The encoded pictures are now read from each piece and written to one file. The
  export is only the way round if that fails. Each piece is read under a fresh
  name, because a piece made again keeps its old one.
- Three failed joins end the film with a message, and the report names the step.
  Why the export refused is not known.

## 2026-12-28: Kilometres or miles is one setting on the device (iPhone and Mac)

- **One setting, "Distance", apart from kg/lb.** Miles bring mph, pace per mile and feet with them; the default is kilometres.
  Storage, reads, sync, the plan sent to a Garmin, the coach and MCP stay metric.
- **One formatter,** `DistanceUnit` in `Distances.swift`, which `EnduranceText` words. It is always given the unrounded metric
  value. `DistanceSweepTests` reads the source and fails on a unit written by hand anywhere else.
- **A process-wide current value, not one passed down.** The words are made in static functions with hundreds of callers, many
  far below a view and off the main thread; a parameter on each could be forgotten in silence. It is behind a lock, set before
  the first page is drawn and before any page is drawn again. A change makes every kept tab again (`.id`), so no page, chart or
  read model keeps the old unit. A task-local value goes before it, so tests in parallel each have their own.
- **What outlives the setting carries its unit:** a painted ski picture in its key, a film in its spec. A film is finished in
  the unit it was begun in. Kilometre films and pictures keep the marks they had, so none is made again.
- **Round in the unit shown:** ski speeds are coloured at 15, 30, 45 and 60 km/h or 10, 20, 30 and 40 mph, charts are drawn in
  the shown unit so their gridlines are round, and a route's markers are whole miles.
- **Metres in both:** track reps and their races, the intervals of a plan under 5 km (one mile or half a mile is called that),
  and the field a step is typed in. Laps stay the watch's own. Text the server or the coach wrote is shown as written.
- **The flat map's contours** come every 10 m from the pack and cannot be moved, so with miles their labels are those lines in
  whole feet, not round ones. A trail's length is there to a tenth of a kilometre, and is turned into miles from that.
- **Typed miles** are saved to a hundredth of a kilometre, all the plan's column holds. That is finer than a hundredth of a
  mile, so what was typed comes back as typed.

## 2026-12-28: A run has splits, worked out from its own samples (iPhone and Mac)

One row for each kilometre or mile ("Distance"), on the page's Splits part. `RunSplits` works them out with the rest of the
page, off the main thread. Nothing is stored, and no server, coach or MCP change goes with it.

- **The bar is time, so longer is slower,** as in a set of reps and the same ground run before. It starts a little under the
  fastest split, but a steady run still looks steady. The pace, "Fastest" and "Slowest" say the same in words. Climb, descent
  and heart rate are one small line under the bar: there is no grade-adjusted pace in the app, and none was added.
- **The time is the one the page's own pace is made of.** With a moving time from the source, stops are left out; where that
  number is the watch's timer, which runs on at a crossing, only its pauses are. It is whichever of the two the samples add up
  to. Without one, stops are counted. A line under the rows says which.
- **Never across a gap.** More than 30 m between two samples far apart was run and not recorded: that split has no pace and
  says so. Heights missing for more than 50 m are "climb unknown". Outdoors, samples more than 3% off the run's distance give
  no splits at all; a treadmill's distance is put right afterwards, so its samples are stretched to it.
- **Climbs are counted as `v_activity_descent` does,** so the splits add up to the smoothed climb on the page.
- **One table.** Laps that are the whole run, or one every kilometre or mile by themselves, give way to the splits. Any others
  stay, first, with a switch "Laps | Splits". A track session read as reps has no splits.
- **The last part** has its own length for a name; under a twentieth of a kilometre or mile it is left out.
- **A tap goes to the map** with the playhead at the split's start. After ten rows, "Show all".

## 2026-12-28: An open map can have the whole screen, and turns (iPhone)

- **One tap on the map puts everything over it away,** the status bar too, and the next brings it back. A small button does
  the same, so it is found without being told. A double tap still zooms: the tap waits until it is sure there is no second.
  On the map of every run a tap on a line opens its runs and never hides anything. A map always opens with its controls.
- **Out of sight, not taken down.** The controls keep their places and only fade, so a playhead that plays goes on. With
  VoiceOver or Switch Control they never go away, and come back if either is switched on: there would be nothing to go to.
- **The playhead has a switch of its own,** on itself, which is remembered. The rest of the controls stay.
- **Nothing on the map moves** when it is made larger: the same ground stays at the same place on the glass. Turned, a run
  nobody moved is framed again, and a map someone moved keeps its middle and its scale. The painted map always fills the screen.
- **Only an open map turns.** The plist allows sideways, and the app delegate answers iOS with one object (`MapRotation`),
  where an open map takes a seat. A workout, a check-in, or a page opened over a map is upright. The pages under a map are
  held at their upright size, and a map closed sideways turns back first, so no page is seen or laid out sideways.
- **The rotate button** allows only the way it was asked for, which works with the rotation lock on. The phone is followed
  again once it was held that way and turned back.
- **The open map has its own bar** instead of the system's: that one cannot stand at the side of a sideways map, and moves the
  map when it goes. Words over the map grow by a third at most, or at the largest text sizes they would cover it; the run's
  page has them all at any size.
- **Where a map ends it is blank paper.** It was the colour of water, so the edge of a downloaded piece looked like a bay. The
  sea is a shape of its own in the tiles.

## 2026-12-28: Sections that open and close (iPhone and Mac)

- **One header for it,** `FoldHeader`, in place of the four system disclosure groups. The whole row is the button; closed, it
  says what is inside ("3 sets, best 110 kg × 5"), and VoiceOver hears a heading with "Collapsed" or "Expanded". A closed
  section builds none of its contents. A closed Trends block still does its one read, because its sentence is what it says.
- **The choice is kept by kind of section, on this device,** in one stored string (`Folds`) holding only what differs from how
  a section starts. A list under a chart is kept by its chart. A phase's conditions are not kept: each is looked up by itself.
- **Pages start as they were.** Closed from the start: the lists under charts and the conditions, as before, what the load
  number is, and now the season's past moves. A planned day's exercises, the lifts of a finished workout and the blocks of
  Trends start open.
- **Never folded:** worth noticing, a draft or a proposal, a read that failed, and a lift with a set that is not saved or needs
  looking at.
- **In a finished workout "Fold all" is the choice that is kept.** One lift's own header turns only that lift, for that visit.
  A header cannot both fold and lead away, so a lift's page is now opened by "Lift history" inside its card.
- **The live workout does not fold.** Focus already shows one lift. In List a finished lift would shrink by itself as its set is
  proven saved, and move the rows under the thumb while logging; a header to fold it by hand would sit inside a card whose tap
  already opens Focus.
- **The parts of a segmented control stop growing at the largest ordinary text size,** as the bars do. The system's own do not
  grow at all; ours cut "Overview" and "Endurance" short.

## 2026-12-28: "Film ready" leaves by itself (iPhone)

- **The chip over the pages stays while a film is made, and after a failure until it is put away.** Once the film is ready it
  leaves after eight seconds in sight. Time under a sheet or with the app left does not count, a touch starts the time again,
  and with VoiceOver or Switch Control it stays until it is put away.
- **The film is then on the page of its run or ski day:** "Film ready" under the map, and the film button of the 3D view, open
  it. That it was put away is kept with the film, so opening the app again does not bring the chip back. A film is still kept
  for a day.
- **Closing the chip no longer deletes a finished film.** It is deleted from its own page, or once it is shared.

## 2026-12-28: Program shows a week or a month (iPhone)

- **One page, two spans.** Week | Month is kept on the device. The chosen day is the anchor: its week or its month is shown,
  so switching stays on it, and under the grid it has the same card and buttons as in the week. A day of a neighbouring
  month opens that month. Nothing writes a plan in a new way.
- **The app's own states.** A filled chip is done, an outline is planned; missed, skipped and draft carry the week's meaning.
  Lifting, runs and other sports differ by symbol and colour. A run that was recorded stands for the planned one, and a
  planned one that was not is dimmed, never called missed. A day that was not read says so and is not called free.
- **Moving a day is not here.** The iPhone has no move, only the Mac has, and `swap_day_order` trades two days: it cannot
  put one on an empty date. A drag in the month waits for a locked function that can.
- **Two reads.** The lifting is the week's own read over the month's days. Runs, recorded activities, races (`events`) and
  the confirmed season's phases are one answer, `monthBeside`, so a month costs a handful of requests and not a set for
  each week. Each month is saved whole, shown first from its copy, and stands for 60 seconds. No neighbour is read ahead.
- **Blocks** are named over the week they start in and over the first one. They are the plan's dates, not the confirmed phase.
- **In the largest type** the month is a list of its days, and the chosen one opens in its place.
- A lifting session done off the plan shows in Record only, as in the week.

## 2026-12-28: The year in one picture (iPhone and Mac)

- **One page, "Year", opened from the top of Trends** (Mac: a page of the desk). On the phone it is one view with no
  arguments, `YearView()`, so any screen can open it. No tab of its own.
- **A mark a day: its shape is the kind, its size the time.** Square lift, circle run, triangle ski, diamond the rest; three
  sizes, split at 45 and 90 minutes. The app's own colours for the kinds are too close to rest on colour alone. An outline has
  no time recorded. Two kinds on a day show both.
- **Twelve small months rather than one strip of 53 weeks:** on a phone's width a strip's days are 7 pt. A month is the
  target; it opens beneath its row with days a finger can hit. VoiceOver reads a month as one summary, then its days.
- **Beside the year before, to the same day of the year.** Never a percentage, a streak, a ratio or a score. What is not
  recorded is said beside its figure ("3 without a distance"), not added as zero. A year whose record begins late says so.
- **A workout counts with at least one set.** Left open, or over four hours, it has no time, as in the server's load. The
  watch's copy of a workout is not counted beside the logged one.
- **No migration.** Weight lifted is summed from `v_strength_benchmark_points`, whose rows are `v_weekly_volume`'s working
  sets, 50 workouts a request. A view of totals a day would make a year one request; worth it if the first opening is slow.
- **A finished year's copy answers alone for a day,** then again only behind the saved copy: a set corrected or a file added
  can still change it. Pulling down always asks.

## 2026-12-28: Time run and distance run are running's first two numbers (iPhone and Mac)

- **One card, `RunTotalsCard`:** this week, 4 weeks, 3 months or the year, kept on the device. Time and distance are large, each
  beside the range before it; a tap on one draws it. Climb and the number of runs are smaller. It takes the place of the
  minutes chart in Trends; the longest run is still behind "More about running".
- **One function, `RunTotals`,** adds runs up and words them, also for a week the server added up (`v_legs_weekly`), with that
  view's rounding. Moving time, else the whole time; road, trail, treadmill and track runs only; weeks from Monday, days the account's.
- **From the runs, not the weekly views:** those cannot give "the same days of last week" or a year that begins in midweek. One
  read of `v_live_activities` from last year's 1 January serves every range. No migration.
- **An unfinished range is compared with the same days of the one before,** never with a whole one. A distance that is unknown in
  either is said and not compared.
- **3 months is 13 whole weeks,** so its bars are weeks. The year is the calendar year. A week is in minutes; a longer range
  from ten hours on is in hours and minutes, from a hundred in whole hours.
- **Not on Today.** Nothing there sums up a week, of lifting either. The training week and "Your week" do, and their
  running line now begins with minutes and distance.

- **All lifting done is shown.** A finished session with sets that no planned day on screen stands for is on the day it was
  done, in the month and in the week's day details, and opens as in Record. It comes from Record's own list. The counts
  stay the plan's, with "2 unplanned" beside them. The week's strip itself is as it was.

## 2026-12-28: More of San Francisco stands in the 3D view, and the first ones read as themselves

- **Added:** the Painted Ladies, City Hall, Oracle Park, Grace Cathedral, the de Young, the Legion of Honor, Fort Point,
  Mission Dolores and Saints Peter and Paul. The Palace of Fine Arts has its arches, its two curved colonnades and the hall
  behind them; the lagoon is the map's own water. The Pyramid and Salesforce Tower have their floors, Coit Tower its flutes,
  the Ferry Building its clocks and arcade.
- **From the map's outlines.** Place, footprint and bearing are the street tiles' building outlines, simplified by hand in
  `SanFrancisco.swift`. Heights are the tiles' or published ones; those of Grace Cathedral's spire, the de Young's tower and
  Saints Peter and Paul were not checked against a source. The Painted Ladies' colours are not each house's own. No model is
  anyone else's. Two new shapes do it: a solid between two outlines, and a wall over a round arch.
- **Low buildings are drawn taller** (`taller`), as every house around them is; otherwise City Hall's wings would be lower than its
  neighbours.
- **Named:** what a visitor looks for. Grace Cathedral, Fort Point, the mission and the church have a shape only: Nob Hill and the
  bridge keep their names, and downtown has four already. Where names meet, the earlier row still wins, and a name is no
  longer written across the middle of a nearer landmark.
- **Quieter than the run.** Brick, copper and roof tiles are greyer than they are, because the low sun turns them into the
  line's orange.
- **No tree grows through a landmark,** as none does through a house.
- **Known:** a path close behind a landmark shows through it (seen at the Legion of Honor). The shader draws every path nearer
  than it is so that trees do not cut it; that is as it was.
- **Left out:** the Lombard Street bends (a run down them would lie under them, and the street is drawn), Ghirardelli's sign
  (letters no one could read) and the Lands End labyrinth (too small to see).
- **Cost:** 11,600 triangles for every building in the table; a downtown run has about 9,700 with the Bay Bridge. They are built
  once. No shader changed. Films are made again.

## 2026-12-28: Lifting and running side by side, and when a difference is said

"Lifting and running", opened from "This week" in Trends, holds two kinds of days of the last 26 weeks beside each other: easy runs after a leg day and other easy runs, leg lifts the day after a hard, long or hilly run and other leg lifts, the days before a good session and before a poor one, and the hours between leg days and big runs. It is worked out on the device from the person's own rows, for show only (as Body's month is, 2026-12-28); nothing is stored and no rule reads it.

- **What makes a day.** A leg day is a session with more than 3 working sets for the legs or hips, the guardrails' floor. A long run is over 90 minutes (`v_fuel_history`). A hard run is rated 7 or more, on a track, or has an average heart rate past halfway between the aerobic and the lactate threshold. A hilly run has 300 m or more of climbing or descent. The last two are this page's own; nothing in the app said either. A good lifting day is the third of sessions with the best estimated 1RM against each lift's middle of the 8 weeks before; a poor one the weakest third. A good easy run is one rated under the person's usual, never one that was faster at a heart rate: that is also a sign of overreaching (`docs/endurance-research.md`).
- **When days are drawn.** At least 8 on each side, over 6 weeks or more, counting only days that have one of the other kind in the same four weeks. With 8 the middle half is four real days, and a rank test can be sure enough; under 6 weeks is a guess from one person. Fewer says in one line what is missing. Every day is a dot, with the middle day, the middle half and both counts.
- **When a difference is said.** All of: a rank test within each four weeks (van Elteren's, so getting fitter is not taken for a difference), widened when alike days follow each other; 5% for a whole group of questions and not for each (Holm); the middle days half a usual spread apart, Body's own rule; and figures that differ as printed. Otherwise "No clear difference". It says "came with", never why. On 2,000 made-up half years with nothing in them the page said something, of about 12 comparisons, in 5% when days were unlike each other, 7% when each was much like the one before (0.7) and 9% when almost the same (0.9). A real 5 bpm (one spread) was found in about 170 of 200.
- **What else was going on.** When half or more of one side, and not of the other, also followed a big run, a ski day or a leg day, the page says the two can't be told apart and draws no conclusion. When 7 in 10 of one side fall on one weekday that the other seldom has, the finding carries that.
- **What is not known is on neither side.** A run with no rating and no heart rate to go by, a lift after such a run, a night without a figure, a session with no check-in before it. The page names the runs it left out.
- **Pace** is each run's own moved to the person's middle heart rate along the line from rest, for plain runs whose known climb is at most 15 m a kilometre. The app has no grade-adjusted pace, and this is not one.

Rejected: averages with a percentage (they hide two odd days), a correlation figure, a line on how to space sessions beyond the plan check's own 24 hours (tagged a convention there) and 3 hours, and views in SQL (nothing else reads it).

## 2026-12-28: A race has a page, and the athlete enters it in the app (iPhone and Mac)

- **`events` is written by the app, for races only,** straight through PostgREST in the athlete's own session. RLS already
  allowed it, so there is no migration. The id is made when the form opens, so a save sent twice is one race; a second try
  that finds the first landed puts what was typed since on top. Removing stamps `discarded_at`.
  `scripts/race-write-replay.test.mjs` sends the app's own bodies to the real schema, also as another user.
- **"This was a race" is on every run's page.** It stands out only where the run was a third longer than any in the 12 weeks
  before it, a marathon and the longest, or had a higher average heart rate than all of them. That rule only places a button:
  it saves, scores and filters nothing. A race already entered for that day gets the run, not a second row. While no race
  that was run is known, Season asks about the three longest runs.
- **A goal time is `events.goal_time_s`**, the one home for it; "Goal: just finish" stays the first line of the race's `notes`.
  An older "Goal: 9:30:00" line is still read, moved by the migration, and cleaned at the next save. Any other wording is a note.
- **What it asks beside what you have,** with dates and no verdict: distance, time, climb and descent against the most in one
  run of 12 weeks. No percentage and no predicted time: a prediction has to be the server's own, with its basis and range, and
  there is none.
- **Against the plan** the page shows the planned heart rate and the range of the laps' own averages whose middle lies in that
  stretch. Nothing is averaged again, and RPE, which no lap has, is not compared.
- **Races count as alike** by name without the year, or within 10% of the distance on the same ground.
- **Not here:** writing a debrief or a race plan; the coach proposes both, and no screen confirms a debrief yet.

## 2026-12-28: Every mark on Body is named where it is drawn, and it goes back a year

- **No dots and no key.** The owner could not tell what the dots meant. One night is now a pin on a ruler that has "usual" and both ends
  written on it. In 7 days each night is its own number at its height. From 30 days there are only two marks, the average line with its
  name over it and the grey range with its name and numbers beside it; single nights are read with a finger. Three versions were
  drawn: named dots and a thin nightly line both left the reader sorting out a third mark.
- **Sleep is hours,** as bars from nought: a night each up to 30 days, a week's average each after that.
- **HRV with resting heart rate opens every range** in a sentence or two. Without a usual range it says how many nights are still
  needed. "What it can be used for" repeats what the studies did, never an order.
- **3 months and a year** set the first four weeks against the last four, not against today's range day by day: the range is of
  the last weeks and says little about last spring. "About the same" is less than half an SD apart. One read brings a year of nights;
  check-ins and training stop at 3 months.
- **The range chosen last is kept on the device.** Everything measured has one colour, so no colour is a verdict.

## 2026-12-28: The iPhone's Record is one list, with filters

- **Everything done is in one list by week, newest first:** workouts, runs, ski days, hikes and the rest. The two pages,
  Strength and Endurance, are now filters over it: All, Strength or Endurance, then a kind, a lift or a planned day, and a
  stretch of time. Each choice is a chip that a tap takes away. The search goes through everything, with the filters.
- **The list stops where the shorter side has been read to.** The two sides page apart. Showing workouts below the oldest run
  read would make those weeks look like weeks without a run. Older pages come as the end is reached. A week that is not wholly
  read says so and has no sums. What is not sent yet is always shown.
- **A week's sums are of the rows in the list:** minutes and distance run first, then what else was done, then workouts and
  sets. An unknown amount is counted as unknown, not as zero. There is no tonnage: it is made in SQL views only, and those are
  not by filter. There is no ratio and no score.
- **Time is time moving** in a row and in a sum, as `v_weekly_endurance` counts it. A ski day's row has the whole day's time.
- **One calendar for both sides:** the account's zone. Until it is known only workouts are listed, on the phone's.
- **What stood on the two pages** is in one slim row of links: the lifts with their records, the exercise library, the map and
  the ski season. The goals are at the top of Strength.
- **The Mac keeps its own merged list** (`RecordTimeline`), which shares its screen with a window beside it.

## 2026-12-28: "How it went", the story of a long run (iPhone and Mac)

- **One sentence, one picture, the rest under "More".** For a run of an hour and a half or more, and any race of half an hour. The
  picture is the ground in 6 to 14 parts that the ground itself makes, and under each how much slower it was than the first third,
  hills evened out. Tried and left: two lines over the ground (they cross too often to read) and the ground coloured by pace (it
  makes noise look like news and has no room for heart rate). Time in zones stays on the Charts tab. No score.
- **Like slopes (`RunPieces`).** Pieces of 50 m, each with its slope over 100 m. Left out: standing still (under 0.3 m/s for 10 s,
  unless climbing 5 m a minute), the first ten minutes (at most a tenth of the run), and a slow line of people in the first fifth
  (2½ minutes or more at under 0.6 of the runner's usual speed for the slope). What is left is cut into thirds of its distance.
  Early and late are compared within the same 5% of slope, where both have 200 m of it, and weighted by the smaller of the two;
  2 km in all, or 1 km for one kind of slope. Slope left within the 5% is evened out by this run's own pace at each slope. A cost
  curve from the literature is not used: it is weak evidence for one person. Uphill and downhill begin at 5%, as elsewhere.
- **"You held steady"** is every run whose late pace is within 10% of early, or within twice the usual spread of the runner's own
  last long runs (the eight before it, from four on; robust spread) if that is more. **"Slower"** needs more than that and three
  standard errors, by how the kilometres of this run differ (never taken as less than 7% each). Slower by the 10% but within
  the errors, it says that the pace went up and down too much. Too few like slopes: it says so.
- **"Except downhill"** when the whole held but one kind of slope did not: 15%, and four errors. **"Most of all downhill"** when that
  part changed 8 points more than the next and twice their joint error; else no part is named. Descents are never presumed.
- **"Steady for about 25 km"** is where level-then-falling fits best, rounded to 5 km (2 on shorter runs), and only when the other
  places that fit nearly as well lie within a fifth of the run.
- **"Each beat took you 8% less far"**: metres per beat at like slopes, first third against last, from 5%. It is the measure of
  the server's drift test (`v_anchor_candidates`), which itself is only for flat, steady runs. **Only with a chest strap.** What
  the athlete said wins. Else beat-to-beat times, or left against right, are taken as a strap and called
  "probably" (`HeartSource`, the app's one definition and the server's, `vectors/server/heart_strap.json`): some watches write beat times of their own, and a strap can have them switched off. Without either it is "probably
  from the wrist", drawn faintly, and no sentence, drift or comparison is made of it. Strap runs are only set beside strap runs.
- **"That fits tired legs or low fuel. The run alone can't say which."** Only after a finding of slower, with whether fuel was
  written down. Descents are named when it was downhill that changed most (`docs/endurance-research.md`). Never as a cause.
- **The run's status leads.** What it leaves for the story to say is `RunStatusLeft`; see "What a run says" below.
- **How often it is wrong,** on 120 made-up runs each over made-up hills (`RUN_STORY_CASES=120 swift test --filter RunStoryRates`),
  before the runner's own spread is known. Says slower of an even run: 3% (16 to 50 km), 6% on very rough ground with a noisy
  barometer, 9% where whole kilometres are stony and others smooth, 1% with walking breaks, 0% out up one climb and back (there it
  nearly always says it cannot tell). Sees a fade: 35% of runs 12% slower by the end, 94% at 25%, 100% at 35% over 50 km. Names
  the right part in 178 of the 179 runs where one was named and one had changed most; where all
  had changed alike it named one in 6%. The turn was off by 3 to 9% of the run on
  the long ones, about 20% on 30 km. Made-up ground is kinder than real ground: stones, mud and heat are not known to it.
- **Read by the phone, no new view.** A past run's samples are read once and its dozen numbers kept with the other reads. A run
  of seven and a half hours at a sample a second is worked out in about 10 ms on a server core.

## 2026-12-28: Fuel is entered on the run's page (iPhone)

- **Taps on the person's own products**, and plain fields for the rest. The server keeps totals on the run's annotation, as
  TP-10 decided. "Took nothing" is three zeros; a field left alone stays unknown.
- **One function writes it, `log_run_fuel`** (20261228100000, SECURITY INVOKER, no policy changed). It takes only the fuel
  fields that changed and keeps the rest of the live row, read under the athlete's lock. The usual queued insert that ignores
  duplicates cannot be used: replayed, it retires the row it had written and leaves the run with none.
- **Presets gain fluid and sodium, both optional, and may hold 0 g of carbs** (water). They must hold something.
- **Per hour is `v_activity_annotations`' own figure:** moving time, elapsed only when the watch gave no moving time. The app
  works a rate out itself only while tapping or waiting to send, by the view's own steps; validate-db compares the two rules.
- **Counts per product stay on the phone that tapped them.** Another device shows the totals. A `fuel_items` column on the
  annotation would carry them and is proposed, not built.
- **The app asks through Today's line,** last of its reasons, for a run of today or yesterday that `v_fuel_history` calls due.
  "Don't ask about this run" is the recorded skip. No notification.
- "Fuel on long runs" shows the person's own rates and no target. The gut-training rules belong to a plan, not to this page.

## 2026-12-28: The person names their runs, ski days and workouts

- **An activity's rename is `name is distinct from source_name`** (20261228090000), as a corrected sport is. `source_name`
  is what the watch or file called it, set at import and never by the owner. A re-sync, an attached file and a title changed
  at Garmin already left a rename alone; a regrouping in which another copy won did not, and now carries it. The app goes
  back to `source_name`. Typing the source's own title is not seen as a rename.
- **A workout has a name of its own,** `sessions.name`, null for its plan's. The plan keeps its label: a day a session points
  at stays locked. A day still ahead can be renamed in the day editor (`rename_planned_workout`, online, under the program's
  lock), which offers nothing until it knows the day is free.
- **Both are queued on the phone** (`rename_activity`, `rename_session`) and go through `apply_mutation` or wait there, with no
  table path, so the server must have the migration before a rename leaves the phone. The later of two to arrive stands.
- **One place lays names over what was read,** `GivenNames`. A saved page keeps the old title for up to 90 days, so an
  activity's rename is matched on the titles it replaced; a workout's names are read apart from the lists, which never fail for
  them. A view that asks for a title is drawn again when a name changes.
- **80 characters, one line, nothing invisible,** as `exercises.name`: the coach reads both, as JSON and called the lifter's
  words. An imported title keeps its 200.
- **Not done:** renaming on the Mac, which has no queue, and session names in the PWA, which is frozen. Program and the
  widgets' coming days show the plan, so they keep the plan's name.

## 2026-12-28: The open map keeps five controls in view

The open map had up to fourteen buttons over it, and the person asked for fewer.
In view now: Done, More, 2D and 3D, full screen, and the playhead with play and
one button for the day's best moments. More holds the rest: colour, what the map
shows, where I am, the whole run, the film, turning it (for a phone with its
rotation lock on), the playhead, and reporting a problem. "Where I am" has a
button on a run's map only while it is on, and always on the map of every run,
which is what it is for. The page's own playhead keeps its row of best moments.

The credit under every map is as small as its licence allows: "© OpenStreetMap"
for five seconds or until the map is moved, then only an ⓘ, which names every
source. OpenStreetMap's attribution guidelines allow exactly that; Protomaps,
Mapterhorn and Overture ask for no place on the map itself.

## 2026-12-28: "On track" is a few facts beside a named thing, never a score

- **What it stands beside, best first, line by line:** the coach's plan or the season's phase; the same 42 days the same number
  of days before an earlier race; the person's own 42 days before these. A race entered behind is used without asking. A run
  nobody entered as a race is offered ("Compare with your 50 km class run of ...?") and the answer stays on the device.
- **One window of 42 days,** ending today only once a run was recorded today. It holds six of every weekday, so nothing depends
  on the day a week starts. The chosen start decides the pictures' weeks and which full weeks had no run.
- **Signal, not noise.** The race's kind picks the lines, with `coach_goal_lens`' bands and measures: an ultra has the long run,
  downhill (uphill too where the race has a quarter more of it), fuel and holding on; a 5 km has neither hills nor a long run.
  A line is shown only when it differs from what it stands beside or the race asks for more than was done, at most four, the
  largest gap to the race first. The rest are one line, "About the same: ...". Critical speed and hard minutes, which the short races' lenses also name, are not here yet.
- **"About the same" is within:** 10% or 10 min for the long run (the spike cap's own step); 15% or 100 m for climb and descent,
  which watches differ by on one trail; 10% or 15 min a week for running time (one easy run missed in six weeks); half a session a
  week of strength; 10 g of carbohydrate an hour; 4 points for holding on, of 3 long runs or more on both sides, which is only
  ever a fact beside a fact. It is the server's own measure (`runs_held`), so it cannot disagree with a run's status.
- **What is never said:** a share, a score, a finish time, or a colour. How long an earlier race of that length took is said as
  what it was. A run whose descent nobody knows can stop a comparison and never makes one.
- **Limits in time:** beyond 16 weeks a build has not begun, so only own weeks are used. In the last 3 weeks (`taper`) fewer hours
  than one's own usual are normal and are not called "behind"; an earlier race's own last weeks still stand beside them.
- **"Is this week big?"** sets a Monday week beside the range of the same days of the six before it, past which it must be by more
  than "about the same". The load range, the spike cap and a hold are the server's; it adds no limit.
- **Where:** the season page, which is empty without a plan and where the question belongs; Program already holds the days, a
  draft and the coach's plan. Today has one line when a race is within 16 weeks. Nothing is stored and no migration was needed.

## 2026-12-28: Running form is compared only at like speed and slope, and only with the runner's own runs (iPhone and Mac)

- **What is shown.** A card on a run's page; behind it "Fresh and tired" first, then the usual, each measure through the run,
  by speed, by slope, and over the months (reached from that page, not from Trends). No score and no number to aim for:
  a change is said in its unit, or "no clear change". Missing is "not recorded by the watch", never zero.
- **Like for like.** Ten-second blocks of running, sorted by speed (0.25 m/s) and slope (nine bins). Walking (under 140 steps
  a minute), standing and pauses are left out and said. Two runs, or two thirds of one, are compared only over what both have.
- **Fresh and tired** is the first against the last third after ten minutes. It needs 24 minutes after those and 5 minutes of
  matched running, and a change past both the watch's own error and what the run's wander gives. In made-up runs without a change,
  5 to 7 of 100 were said to have one in any measure; a contact time drifting 14 ms was seen in 9 of 10 three-hour runs, 4 of
  10 at an hour and a half and 1 or 2 of 10 at an hour. The rule prefers silence.
- **Heart rate** is compared only when a strap is likely, by the one definition (`HeartSource`): what the athlete said
  (`hr_source`) wins, else beat intervals or balance were recorded. It has a row and no sentence: it is not form. Otherwise it is left out as probably from the wrist. It is in bpm at the same speed; the app had no
  decoupling rule to follow.
- **The usual** is where nine of ten of the 20 runs before it fall, of the same kind (trail, treadmill, road and track), from
  four runs on. Contact, ratio and bounce are compared only between runs measured the same way, strap or wrist.
- **Worked out on the phone, no new view.** Each run's samples are read once, made into a summary of a few kilobytes and kept
  in the account's read cache. One Swift rule then serves this run and the others, offline too, and the server scans no
  arrays. The first look at a kind of run costs up to 20 reads, 60 for the months; after that one a run. The run's page is
  not made to wait. A change of the summary's rule needs a new cache key (`formDigestsKey`).

## 2026-12-28: The same ground again is one line until there is room (iPhone and Mac)

- **From afar ground gone over again is one line,** a little wider each time over it, with no number. The strands that lay side
  by side at every zoom made a bundle of a route run four times, and a knot wherever two bundles met. Tried and dropped: thin
  seams in the one line (still a bundle), a richer colour each time (it fights the colours of pace and heart rate), and the old
  strands with calmer joins.
- **Close by it opens into each time, side by side.** It begins where a point of the screen is 4 metres and ends at 2, on the
  flat map, in 3D and in the film alike. The strands get thin before they part, so the line never swells or jumps on the way.
  The painted map is one picture that is come close to, so its strands stay apart in it; the small sketch stays one line.
- **All times over share one line, its bends a little rounded,** and a pass moves over to it and off it within the stretch it is
  shared. A pass that leaves for less than 100 metres is still counted there. The route is looked at every ten metres of its
  own length, however many points it has.
- **The playhead says which time it is:** "2nd of 4 times here", in its line and to VoiceOver. On the flat map the other times
  over that ground stand back while it is there, which is seen once they lie apart. There is no chooser of passes: moving the
  playhead does it.
- **In colour the last time shows** where they are one line, and the legend says so; close by each time has its own colours.
- Only drawing moves, as before: distances, times and the playhead keep the recorded places. A run and a lift are never the
  same ground, and a lift ridden twice keeps its thin width.

## 2026-12-28: A route keeps its whole shape (ST-178)

- **Every point that moves the line by a metre or more is kept,** on foot and on skis, in place of at most 500 (3,000 on a ski
  day). A metre is less than a watch is wrong by from one second to the next. Seven hours at a point a second come to some
  3,000 to 6,000 points and 8 to 15 kB, a 25-run ski day to about 6,000 and 14 kB. The privacy trim is as it was.
- **50,000 points and 300 kB are for damaged files.** A run of 30 hours keeps less than half of that.
- **Precision stays 5,** a step of about a metre. Six would add size below what the watch knows, and an installed app would read
  such a line ten times too far away, as nothing in the line says which it is.
- **The simplifier works in pieces of 1,000 points,** so the worst file costs a bounded number of steps in the edge worker: a
  zigzag of 200,000 points about a second here, where one piece would take minutes. Each piece keeps its two ends.
- **`light_segments` is the same line with at most 500 points,** about 2 kB, made from the points that were kept. The map of
  every run, the runs beside a run and where trails are used read it, so they cost what they did. A ski season still reads the
  whole lines, because a day's runs are shares of their length, but only those that are new.
- **Both derivation versions went up** (3, and 4 for a ski day: never the same number), so the next route backfill makes every
  route again. The phone's own backfill, which stops for good once it is done, remembers which drawing it did and goes once more.

## 2026-12-28: What a run says, and where the person stands for the race

Branch `feat/run-status`, migrations 20261228210000 to 210300. Tell the agent a race, and every run after it gets one
useful line, or an honest quiet one.

**Telling it.** `set_race` (MCP) records a race or changes one: `record_race` finds the same race by its day or its name, fills
a blank at once, and replaces a value told before only with `confirm_change` after showing was and now. A race is a plain fact
the athlete states, as a goal is, so it follows `set_goal` and not the season's proposal; a season, a plan and its phases still
need theirs. Without a stated priority the only main race ahead is the A race. `activity_id` marks a past run as a race. No tool
deletes one. New column `events.goal_time_s`: their own goal, never a prediction, and the one home for a time, for the app and the agent
alike. "Just finish" is the first line of the race's notes; a race has one or the other, and with "just finish" no goal is
asked for. Old "Goal: 9:30:00" lines are moved by the migration. The app selects the column, so the migration goes first.

**Where they stand.** `race_readiness` gives each measure of the race's lens: `now` (42 days, ending today only once a run was recorded today), `asks`, `own` (the
same 42 days before their last race of at least half the distance, else the 42 before these), `n` and trust. That is what the
app's On track shows; both replay `vectors/server/race_build.json`. `asks`
comes from the race, its goal time or the fuel plan. Where none says, it is unknown: no table of "what a 50k needs" is invented.

**Definitions, for every page that uses the words** (`run_efforts`, `vectors/server/run_efforts.json`):
- *Like slope:* pieces of 30 s, slope over three of them (40 m of ground or more): up over +5%, down under -5%, flat between.
- *Held on:* hill-adjusted speed in the last third of moving time after minute 10 against the first, within each band, weighted
  by the shorter side. Runs of 90 min or more, 4 min of a band on both sides, 10 min in all.
- *Ground per heartbeat:* hill-adjusted metres per beat, minutes 10 to 70, slopes to 10%, running.
- *Strap evidence:* the athlete said chest strap, or beat intervals or left/right balance were recorded. Nothing else counts.

**Time said is start to finish**, as every other page has it. Minutes moving only decide what is long enough to test, and a
longest run must be the longest by both.

**One verdict a run.** The status stands at the top of the page, "How it went" under the map (`RunStatusLeft`):

| The status | The story |
| --- | --- |
| Shows held or slowed late, in either line | No sentence. The picture and its numbers stay |
| Tested it, and it was within the person's own spread | Never a change: held steady, or "about what it usually is on runs like this" |
| Shows ground per heartbeat over weeks | Nothing on beats, which on one run could read as the opposite |
| Could not test it, a race, or no answer (offline) | As it is by itself |

The sentence waits for the status to answer or fail, so it is never taken back. The form card speaks of form alone.

**What may be said**, first match is the headline, the second its line:

| Finding | Said when |
| --- | --- |
| Bigger jump than the spike rule allows | The catalogue's rule, in its words; distance needs 2% more than the cap (GPS), time only if moving time is over too |
| Longest run in n weeks | By time, 5% and 5 min past everything in 12 weeks, and a new half hour or 10% |
| Held or slowed late | 4 points or more against 6 to 10 like long runs, this run alone or the last three |
| Most climb or descent | 10% and 50 m past 12 weeks, at least 15% of the race's, and its next quarter or 20% |
| Most fuel taken well | 5 g/h past the best with gut 0 or 1, after 3 such runs |
| Ground per heartbeat | 3% or more over the last 6 like runs against 6 to 16 before; same heart rate within 8, air within 8 C; strap |
| Harder than the plan's easy day | 10 min and a quarter of it above a measured aerobic threshold; strap |
| The plan's key or long day, done | 95 to 115% of its length |

The two sampled findings must also clear the person's own spread: Student's t for z 2.0 on their n, never taking the spread as
under 2 points (late) or 1.5% (heartbeats). A finding just said is not said again until it has moved on.

**Cut.** Gut trouble (it repeats what they typed), best efforts (the anchor proposals say them), weekly totals (Trends), any
cause, score or finish time. Time in zones is used only against the plan's own word "easy".

**Proof** (`scripts/run-status-noise.mjs`, twelve synthetic runners a case, a year each, with weather, hills, wrist error, stops
and missing channels). Nothing changed: 1,156 runs, 95.8% quiet; a change was claimed on 26 (2.2%), and another
23 lines were true facts (a spike, a longest run, a big descent). Real changes: 5% more ground per
heartbeat found for 8 of 12, after a median of 10 runs that could test it; 10% for 12 of 12, also 10. Slowing 5 points more late:
9 of 12, median 5 long runs; 10 points: 12 of 12, median 2. Long runs growing: 12 of 12, median 4. So a real 5% is
missed for about a third of people: the price of few false ones. The bars were tuned on this generator, not on real runs.

**Speed.** Nothing is stored. A 7 h run with an A race ahead reads in 0.35 s as the athlete and 0.17 s as the service role, because
history is bounded: 210 days of facts, samples of at most 45 runs. The phone reads it apart from the page, which never waits.

**The coach** gets both in `coach_state` (`race`, `latest_runs`), withheld when a run they rest on may not reach a model, and is
told to lead with that line. `activity_hr_zone_time` is now executable by the service role, for the easy-day finding: it takes no
owner, so a caller passes only a run it already found for its owner.

**On the phone** the line is above a run's facts and, for the latest run, on Today until the day after. It is the server's text
with its heights and distances in this phone's unit: the one exception to "text the server wrote is shown as written". On Today
the first line stands on the run's own row, which opens the run, and only when something was found; such a run keeps its row for
the next day too. On track's line there says the days to the race and the one largest gap, if any; the rest is behind it.

**The run's page** has time, distance and climb under the title, and says none of them again below. The charts say the time in
zones, and by intensity only where no zones can be set: one answer to one question. "Biggest climbs" leads to "Your climbs", and
the page ends with "Are you getting fitter?", the way to Fitness.

**Races are found by their name.** The page is "Races and season", races first, with a full-size "Add a race" while none is coming
(On track no longer asks for one in plain text). On track's sheet on Today has "Open race". The planned days are gone from the
page: Program has them, and there they can be opened.

## 2026-12-28: four more widgets and two controls, each with its own small file

- **What earned a place:** This week, Next race, Last night and Last route, and two controls, Workout and Check in. The ski season
  is a line of This week while it is on (a ski day in the last 30 days), and leads it only when nobody ran for two weeks. "What did
  you take on your long run?" is a line of Next workout for as long as Today asks it, never a widget of its own.
- **One file each** in the app group (`GlanceSheet`), written by `ShelfKeeper` after Today's reads, after a Garmin sync and after
  a race changed, from fresh answers only. `glance.json` keeps the rule of the entry above: no notes, health or location. Last
  night and the last route are in files of their own. All go at sign-out and on a change of account.
- **The app's own numbers and words:** This week is the run totals' week, Last night is the Body page's day with its "no usual
  range yet", Next race leads with the race the season page does. The race's line is the headline of "On track", nothing new.
- **"18 min more by Thu"** beside the outlines: they are all of last week, the comparison is not, so the day is said.
- **The route's file holds a shape in a box of 1,000 by 1,000**, at most about 500 points, with no coordinates and no place name.
  The widget is for the Home Screen's sizes and, like Last night, `privacySensitive`: hidden while the phone is locked.
- **Age is always said.** Numbers read on an earlier day say "As of 24 Dec"; a new week asks for the app; an older night stands
  under its date for two days; a race's days count down by the account's calendar, and "On track" goes after a week unread.
- **Never:** a readiness score, a share of the plan, a made-up race, or a red or green for a night. Above and below are words.
- **The controls use an `OpenIntent`,** Apple's way for a control to open its app, compiled into the app and the extension.

## 2026-12-28: The Strength page: what moved, by more than it usually does (iPhone and Mac)

- **One page, not four.** Trends' "Are you getting stronger?" leads to "Strength": main lifts, balance, rest and pacing, training
  blocks, and "Did it help?". "All lifts" is now reached from there. 4, 8 or 12 weeks is one choice for the first three cards.
- **"Up" or "down" needs two things:** more than 5%, which the panel's view and the coach already use, and more than that lift swings
  by itself. The swing comes from the middle step between neighbouring weeks (needs six), never under 1%. A real change under 5% is only
  a number; within the swing it is "about the same". Main lifts compare the view's own middle of three weeks, a block the server's
  middle of up to three sessions. In 2,000 made-up lifts that did not change, under 5 in 100 were said to have moved.
- **Balance has no right answer, so none is named.** Push beside pull, squat beside hinge, in sets a week beside the person's own earlier
  weeks without the highest and lowest. It speaks only when the difference leaves that range by two sets. No ratio, no score. A new view,
  `v_weekly_pattern_sets`, groups `v_weekly_volume` by `exercise_pattern`, so movements have one definition.
- **Left and right cannot be shown.** A set does not say which side it was. The page says so rather than guessing.
- **Rest** runs from one logged set to the next, so it holds the set itself. It is compared with the plan only outside supersets, from
  8 rests in 3 sessions. "Less" is when three in four were under the plan and the middle one by 15 s and 15%; "longer" when three in four
  were a minute over, since the set's own time is in it. Effort needs the first and last set of a session both rated; the rest is left out.
- **A block** is `block_review_evidence`, with sets, bests and bodyweight beside it. Workouts done and planned are two counts.
- **"Did it help?" reads `adaptation_outcomes` as frozen** and works nothing out again. It gives before and after, not a verdict: it
  shows what came after a change, not what caused it.

## 2026-12-28: Fitness, your climbs, a fuller ski season and injuries week by week (iPhone and Mac)

- **Fitness** (Trends, under running) is separate facts with no score: speed at one heart rate, heart rate over long runs, best
  efforts, and critical speed where the athlete confirmed one. Over 3 months, 6 months, a year or all. The best efforts of the
  last 8 weeks under "How hard the runs were" are gone, so there is one list. The watch's VO2 max is not shown: the sync does
  not save it.
- **Heart rate only from runs with evidence of a chest strap,** by the rule of a run's own page (`HeartSource`).
- **Speed at the same heart rate** uses level running (under 2.5%) after the first ten minutes and within the first 70, without
  stops, at the heart rate the athlete ran most at in that time, to 5 bpm. A run needs six minutes within 7.5 bpm of it. Road
  and trail are never mixed; the one with more runs is shown. **Long runs** use the metres per beat of like slopes, late against
  early, as a run's own page does.
- **A change is said only** when the first and last third of the time, four runs each and eight weeks between the ends, differ
  by more than 2% of speed (3 points for long runs), 1.25 times what one run differs from the next, and chance 1 in 100. In
  20,000 made-up half years without a change it was said in at most 1 of 100. Where form came and went by half the usual scatter
  over six weeks, it was said in 1 to 6 of 100. A true change of three scatters from start to end was found in 8 of 10 with 25
  runs, but 3 of 10 with 14 and 1 of 20 with 10: with few runs it stays silent.
- **Best efforts** count stops as time, leave out treadmills and anything over 7.5 m/s, and leave out a stretch that ends more
  than 1% lower than it began. Where heights are unknown that is said beside the effort.
- **Your climbs** (from Fitness, and from Record under Endurance) are those of at least 50 m gone up twice or more. A run went up
  it when it passed within 35 m of a place every 100 m, in order. Times are over exactly that piece, stops included; its height
  is measured once. From there a run opens, whose page has the comparison on the same ground.
- **Privacy.** Runs are worked down on the device to a few kilobytes and kept in the account's read cache. A summary holds
  distances along the run, never a place. Routes stay in the copy the map already keeps. Nothing went to a view, a tool, the
  coach or a sync stream, and there is no migration. Another rule for the summary needs another key (`fitnessKey`).
- **Ski season** also has the day with the most descent and the lifts ridden most often, by the names on the map. Only the six
  newest days are open when there are many.
- **Injuries, week by week** (from Body) sets each confirmed injury above the training load of the same weeks: the most serious
  answer at a check-in, the worst pain, and the weekly questions as the server scored them for their version. Two versions are
  named and not compared. Red flags are a list of their own. The scores' view does not leave out unconfirmed proposals, so only
  what belongs to an episode in `v_injury_state` is asked for or shown. It gives no advice and says that side by side is no cause.

## 2026-12-28: Depth on the maps is baked once, and clouds stay behind the run

- **Shade in the folds, once per map.** How open each place is comes from the heights alone, near and wide, measured from the
  slope it lies on, so a hillside is not dark for being steep. The dark at the feet of trees, houses and lifts is drawn once
  into one more picture (up to 2,048 by 2,048, about 5.6 MB). A frame reads one picture more and draws nothing more; a pass over the whole
  screen would cost every frame and shimmer in a film. Ground that is dark by itself keeps more of its light.
- **The line keeps its colour in the middle.** Its sides are darker, a thin light runs along the sunny one, and its shade lies on the
  ground beside it.
- **Clouds and fog keep out of a circle around the run,** and of everything nearer than what the camera looks at. Fog begins below the
  block's edge and rises further off. `scripts/scene-air.test.mjs` measures that along a film's way and from low and high.
- **The painted ski map** has the same: shade in gullies and beside the pistes, darker feet of trees, mist only far from the
  pistes. Shade there is cooler than light, because grey shade made the snow look dirty.

## 2026-12-28: Fewer pages behind Trends, one answer to each question (iPhone and Mac)

- **Trends** has open: Stronger, Running (one line), Body, Races and season. "How big was the week?" and the muscles start closed,
  with their sentence. The page is shown when its first two cards are read; nothing further down is waited for.
- **One rule for "stronger".** Trends used the server's four weeks and 5%, the Strength page the weeks chosen and the lift's own
  swing, so a lift could be steady on one and up on the other. Both now use the second (`MainLifts`) over one choice, 3 months at
  first, and the time stands beside the word. The week in review still says the server's, with "against 4 or more weeks ago".
- **A lift's current max is its newest session's** on every page. The main lifts had the best of the newest week. The panel now
  reads `v_session_best_e1rm` from the oldest of the lifts' newest weeks on; there is no migration.
- **One Running page** in place of Running and Fitness: getting fitter, how far, how hard, then the zones and the climbs. Critical
  speed is on it once; the other thresholds are on the zones page. The totals by week, month and year are in Record only.
  A run's "Are you getting fitter?" opens this page, and "Your climbs" is called Climbs wherever it is linked.
- **A changed time reads every card again.** "How hard the runs were" was not asked for again, because the weeks were not in its key.
  Every key is now `LookBack.key`. The server keeps eight weeks for that card, whatever is chosen, and the card says so.
- **One set of times:** 4 weeks, 3 months, 1 year, all; each page offers what its data can answer and keeps the choice on the device.
  Strength has the first two (balance and rest are read for no longer). Running starts at a year, because under some months no
  change can be told from chance; 6 months, 8 and 12 weeks are gone. Body keeps its days, and the run totals their calendar year.
- **One page of all lifts on the iPhone,** Record's, which now ends with "At one weight". The Mac's Record has no such page, so its
  "All lifts" stays.
- **Blocks** say from when to when and one result, which reads each shown block's report. A phase on the Season page leads to its
  report. A block without changes has no card about them.
- **An open injury** stands at the top of Body. A failed read is not "none": the line that was there stays.
- **Words.** "Your heart worked about 4% harder for the same speed late on" is the same share as before (metres to a heartbeat, on
  like slopes). A threshold from training bests is "Probably a little low": such runs are seldom all out.

## 2026-12-28: The finish says how it went, and a pain can be given a number (iPhone)

- **One line of counts** stands at the top of the finish and of the workout's page in the Record: "3 lifts up on last time, 1 the
  same · 1 new best". Both take it from `LastTime.summary` over the same reads (`WorkoutPast`). It is no score, ratio or praise, and
  it is absent where nothing was compared. A new best is said apart, since that lift is mostly one of those already counted.
- **A lift is counted once,** by its best set against last time's, as its own card reads it. More load for fewer reps is "heavier
  for fewer reps", neither up nor lower. Fewer sets with the same best set are "the same": the plan often asks for fewer. A lighter
  week reads "4 lifts lower than last time", and nothing more. First times are named only beside a lift that was compared. Lifts
  that cannot be compared, or whose past could not be read, are left out, and the second is said.
- **Pain, 0 to 10,** is asked at a check-in about a pain that has a place, and it is optional. It goes through the queue as
  `record_pain_check` into `pain_checks`, which was there already: no migration. It is `post`, "pain now", except when the check-in
  was opened by the alert "How does it feel this morning?", when it is `next_morning`; otherwise that alert would ask again the
  next day. Nothing given writes nothing; a 0 given is a 0. The running verdict already reads these: over 3 holds running.
- **An alert that asks how something feels opens the check-in** when tapped (`next_morning_pain`, `ostrc_weekly`). The weekly
  injury questions themselves are still not built (their wording is
  still to be checked, see 2026-12-24); the injuries page speaks of them only where a score is shown.
- **The "This week" widget opens the whole Record,** unfiltered, with this week at its top. It used to leave the Record on Endurance.
- **Run totals begin the week on the chosen day,** as the Record does, and so does that widget. They are added up on the device from
  single runs. Weeks that the server adds up (`v_legs_weekly`, `v_weekly_summary`) still begin on Monday.

## 2026-12-28: Names under charts, one history in the sample, and where "On track" is

- **Names under charts:** one rule (`AxisLabels`) keeps every n-th name that has room at the width and text size drawn;
  each chart only says what its months or days are called.
- **Three figures for one lift are three questions:** Strength shows the newest session, a block's report the middle of
  its first and last three sessions, "Did it help?" the best of the days before and after. All come from `v_e1rm`, and
  the last two say so beside the figure.
- **The sample has one lifting history** (`FixtureReads.lifted`). Each page used to make up its own, so they disagreed.
- **On track is on the race's page.** Races and season has one line to it, and the card itself only while no race is ahead.

## 2026-12-28: Zones over time, and zones that can be changed (iPhone, Mac and coach)

- **Getting faster is said at one heart rate.** The Running page shows the pace at the top of zone 2 now, and what it was one, three,
  six and twelve months ago. It takes the level minutes with a chest strap that the fitness digest already had, after the warm-up, and
  evens out warm air, the time into the run and the beats between the run and the edge. It replaces the earlier "speed at the same
  heart rate" card: one method and one verdict. Road and trail are never mixed.
- **A change is said only past 2.3 times its error and 1.5%.** How much an athlete's form swings, and how much one run differs from
  the next, is learned from their own runs, so someone whose form swings gets a wider band and a later sentence. Line and band are
  always drawn; only the sentence waits. Otherwise the card says there is no clear change, and how large one would
  have to be to show. Where few runs come near the top of zone 2, it is the heart rate run most at, and says so. Threshold stands
  beside it only where enough runs were held there.
- **Measured** (`HeldRates`, `HELD_CASES=1000`; a made-up year of runs per athlete, about two a week with a strap). Told of a change
  that was not there, at any of the four times: 0 to 0.4% in ordinary cases (uneven runs, hot summers, no thermometer, two or five
  runs a week, spells of form of 1%), 0.9% with spells of 1.5%, 1.4 to 1.5% with spells of 2%. The first version, with one width for
  all, had 3 to 9% there in a prototype. Never the wrong way round. A real change, found at 6 and at 12 months: 8% over half a year 92 and 99%; the
  same with spells of 1.5% 71 and 87%; with two runs a week 66 and 87%; 5% over half a year 28 and 53%; 5% over a year 2 and 61%;
  3% hardly ever. At three months 8% is found in 5% of cases, at one month nothing. From raw samples, 25 athletes: none told falsely,
  8% found in 22. With eight months of runs instead of a year, 8% is found in about 4 of 10, and the size said is about two thirds of
  the true one after half a year (prototype). No real athlete's runs were used.
- **One pace for the top of zone 2.** Beside a heart-rate zone stands only the pace lately run at its top, from the same runs and sums as
  the Running page (`Fitness.InZones`), and nothing where fewer than three runs of the last six weeks come near it. The Running figure
  rests on the same 410 days whatever range is shown, so it is one number everywhere. A critical speed's shares put zone 2's end at 4:51 /km
  where the runs say 6:01, so they stand apart as "Paces for hard running", threshold and faster; the change picture, a planned easy run and the
  coach's tool text follow the same rule. Without heart-rate zones the pace zones stay the zones. A planned run shows the pace only when the
  runs are already on the phone.
- **One number for where a zone ends.** An edge is stored as the first beat of the next zone (151). Everything said, charted or proposed is
  the last beat still in the zone (150), as the list of zones shows it: `HeartZone.top`, the one function for it. The pace and power
  at the top of zone 2 are worked out at that beat too, not only labelled with it. The app calls the aerobic threshold "top of
  zone 2" for the same reason. Zone 4 ends at the threshold, which keeps its own number (168). The coach's tool takes and gives the
  last beat as well, and keeps the edge one higher.
- **Our own threshold, and the watch's beside it.** `threshold_from_runs` is the one function for the threshold heart rate worked out
  from the athlete's own races of 30 to 60 minutes and 30-minute trials. Of the watch it uses measured heart rate and time only: a race's
  average heart rate is the device's average of its own beats. The top of zone 2 comes from the drift of steady flat runs, critical speed
  from the best distances over time. No maker's threshold, zone, training effect or VO2 max is read. Where the watch gives a threshold
  too, the zones page shows both, says whether they agree within the known noise (3 bpm), and the athlete takes one. Easy runs alone
  cannot give a threshold, and the page says what it takes.
- **A run counts in the zones of its own day.** Domain time and time in zone read the anchors live now until this change (2026-12-08
  and later entries), so confirming a threshold rewrote every older run. `zone_set_on` now picks the set of the day; the first of a
  kind counts for all runs before it. "Show all in today's zones" is a choice on the card, offered only where the two differ.
- **An edit is a new set.** `set_zone_sets` writes confirmed rows from the athlete's own session, from a chosen day, all or none;
  nothing is overwritten. Two methods are new, `by_hand` and `max_hr`, both of low confidence. Shares of a highest heart rate are a rough
  guide, and the sheet says so. An edge moved by hand sends where its zone starts, so that what is seen is what counts.
- **The suggestion is the nightly proposal,** which already needs two runs and a difference beyond the noise, and is not repeated within
  56 days of a no. It is one line on the Running page and is taken or refused on the zones page. Nothing changes by itself.
- **The coach** can propose a number the athlete names and read the history. There is still no tool that confirms.
- **Planned runs** marked easy or recovery, or called threshold, show the range from the current zones unless the coach gave a figure.
  Afterwards the page says how long that was held, by the zones of that day and only with a chest strap.

## 2026-12-28: VO2 max and threshold heart rate from the watch (feat/vo2max)

The athlete asked for VO2 max and any other reading worth having, as signal and not as more data. Two came in. Migration
`20261229220000_watch_fitness.sql`; rules in `docs/rules/endurance-and-wellbeing.md`, "What the watch works out".

- **VO2 max is kept because its change can be used, not its level.** Against a laboratory a Garmin was 4 to 10% off on average and too
  low in the highly trained, but gave nearly the same answer twice (ICC 0.99; Forerunner 245, 35 athletes, PMC12881131). Heat, hills
  and a wrist sensor move it for a while. No study was found that follows its change beside a laboratory's over months, or on trails.
- **One answer on the page.** Pace at one heart rate stays the answer to "are you getting fitter"; VO2 max stands under it and
  says in one sentence whether it agrees. Where they differ it says to go by the pace; why is under "How this is worked out". It gives
  one thing to do, and only when it applies: up, agreeing and no threshold tested since, test it again.
- **When a change is said:** the first and last third differ by 2 points or more (3 when the readings span under nine months), by twice the
  usual scatter, and by what `MonthsChange` asks. Simulated for an estimate that wanders by 1 point over three weeks and is read three
  times a week, with no real change: said in about 1 of 100 years, 2 of 100 spans of nine months and 1 of 100 quarters (with 2 points a
  quarter was wrong 6 times in 100). A true change of 4 points is said about 3 times in 4 over a year and 1 in 3 over a quarter. An
  estimate that wanders wider or slower is said to have moved more often (up to about 1 in 15), and it has:
  the sentence is about the estimate, and the line under it says what the speed shows. The band is the usual scatter, at least a point.
- **The threshold arrives as a proposal** (`zone_sets`, `lthr`, method `watch_estimate`, low confidence, `propose_watch_threshold`), by
  the rules of the nightly engine, and never over a tested or hand-set value that is not stale. It is what Garmin uses for its zones, so it can also be
  a number someone typed; it has no date of measurement, and the note says both. Heart rate only: in one study it was 11 bpm out on
  average and the threshold pace 26% (Lu et al. 2025), and Garmin's personal API gives no pace. The same answer also has the floors of the watch's five zones, its maximum and resting heart
  rate and its method. None is used. An idea for the zones work: offer the floors beside the threshold as one proposal.
- **The coach is not given either.** No tool reads `vo2max_running`, and `get_zone_sets` leaves out a waiting `watch_estimate`. Once the
  athlete confirms it, it is their anchor and is read like any other. This follows how `data_origin_policy` treats Garmin's readings.
- **The names were confirmed on 2026-12-28** by `scripts/garmin-mac/run.sh fields` on the owner's Mac: every one was there, VO2 max to a
  tenth. The sync itself has not yet run with this code. Garmin documents none of them, so they can change: both are asked
  last, on 10 seconds, only after a run Garmin otherwise answered. A refusal or an unreadable answer is remembered for a week, a
  passing failure for a day, and neither is an error of the run. The command prints which names are there, never a value.
- **Left out:** training readiness, Body Battery and stress (composite scores); endurance and hill score, race predictions and
  threshold pace (not in the personal API; the predictions are VO2 max again, and this app has a race readiness of its own); fitness age
  (VO2 max again); heat and altitude acclimatisation (no evidence it can be acted on, and only sent with a new VO2 max); the activity
  list's VO2 max (whole numbers, a second series); cycling VO2 max; Apple Health's (the app reads nothing from Health, and Garmin does not
  write it there). A second source would be a line of its own, never mixed in.

## 2026-12-28: Our own VO2 max, beside the watch's (feat/vo2max)

The owner asked for calculations that do not rest on Garmin's. One of the two routes earned its place. Figures: `scripts/vo2max-noise.mjs`,
4,000 made-up runners whose true value is known, with economy 6% apart, their own heart-rate line, noise and summer heat.

- **Kept: the speed held at one heart rate** (level road, chest strap, after the warm-up and within 70 minutes), the oxygen it costs
  (Léger and Mercier 1984), and the share of VO2 max at that share of heart rate reserve (treadmill running, PMC9779181, Table 3). It needs
  a resting heart rate (14 nights) and the highest that two strap runs reached. Both are measurements; neither is guessed from age. No
  Garmin VO2 max, threshold, zone or training effect goes in. Level ground instead of a correction for grade; trail runs are left out.
- **It is shown as a range, 0.93 to 1.2 times the estimate,** which held the truth for 8 in 10. The estimate read 5% low on average, 10% apart
  (one standard deviation); a highest heart rate 10 beats too low makes it 10% low. The width is mostly economy, which no run shows.
- **It is not a second opinion on fitness.** With both heart rates fixed it is the pace at one heart rate in other units: its line is
  `HeldTrend`'s line, warm air evened out, and its verdict is that card's. So the card says "Your runs say the same." or "Your runs don't
  show it: go by the pace at the top of zone 2." and never has a verdict of its own. The watch's change is read over the last year at
  most, as that card's is, against that card's change over the same time. Where that card is only sure over a longer time ("faster than a
  year ago") and the shorter one leans the same way, that counts as the same. It is not held against the runs at
  all when its newest reading is over four weeks old. With no reading from the watch, ours stands alone.
- **Heat.** The first version compared the first and last third of the runs and called a change that was not there in 24 of 100 years when
  summer added 5 beats, 54 when it added 10. Fed from `HeldTrend`, the same runners (4,000, 44 strap runs in 400 days) are told of one in
  0.1 of 100 at 5 beats and 1.3 at 10; without a thermometer 0.1 and 1.0; with 110 runs 0.1 and 5.0; without heat in none. The price
  is a later word: a gain of 4 points over half a year is called in 65 of 100 at 5 beats, 94 with 110 runs, 43 at 10 beats; within three
  months in 0.1 and 7. None was called the wrong way round. The level reads 4% low at 5 beats and 6% at 10; the range held 79 of 100.
  Heat beyond 5 beats, and many runs in it, remains the weak point.
- **Dropped: best efforts** (Daniels and Gilbert). An all-out race gave a good level (7% apart), but a run does not say whether it was all out:
  a mean heart rate over 90% of the highest seen let through 57 of 100 hard runs that were not, and over 94% still 27 while losing 30
  of 100 races. Two all-out races with no change between them lay over 4% apart 43 times in 100, so it has no trend either. With their
  own cost of running it read 12% low, as others found against a laboratory (Scudamore 2018).
- **On this device, not in a view.** The digests already hold the level running of every run and are read through
  `v_live_activities` under RLS. Going over a year of samples in SQL again would cost more and say the same. Nothing is stored on the server.
- **Threshold:** `threshold_from_runs` and `threshold_opinions` (feat/zones-over-time) already set ours beside `watch_estimate`. No second one was made.

## 2026-12-28: Running power, for what pace does not say

- **Since the merge with "Zones over time"** pace and power on the first card are read at one heart rate, the top of zone 2 where enough runs
  reach it; only where no pace can be told do the watts look for it alone. A critical power's zones follow the pace's rule: beside
  heart-rate zones only threshold and harder are shown, apart, as "Power for hard running". A proposal is answered through the one
  `RunningZonesWrites.answerZoneProposal`, and one that waits is a line on the first card.
The athlete runs hills. Power is there for three things: the same heart rate over months with the hills counted, the best averages, and
critical power, which sets the power zones, never as a figure to compare with anyone. Migration `20261229020000_running_power.sql`; `RunPower.swift`.

- **What a watch's watts are.** An estimate from pace, slope, the weight typed into the watch and, by default, forecast wind. No
  independent test of today's wrist power was found. An older accessory version repeated to about 8% outdoors (Cerezuela-Espejo, 2021); brands
  differ by tens of per cent. So they are held only against the athlete's own past, from one source and one watch, and never
  called exact.
- **Power at the same heart rate** stands in one card with speed at the same heart rate, as the other view of it: speed reads only
  level ground, power also climbs to 12.5%. Chest strap only; the watts are evened out by 40 s, as the heart lags; a minute of steady running
  first; the first ten minutes, what is past 70, stops, walking and descents are left out. What a climb adds to the watts at one heart
  rate is found within the athlete's own runs and taken out, so a hilly month is not a gain. Road and trail are never mixed. A change
  is said by the same rule as the other lines (`MonthsChange`), and from 3%.
- **What to do with it:** at a confirmed aerobic threshold (the top of zone 2) it gives the watts to stay under on an easy climb,
  because the heart shows a climb a minute or more late. Without that threshold it says so and gives no figure.
- **Our own estimate, and what it is for.** Watts worked out from speed, slope and body weight (Minetti's cost of running, the server's
  `hill_cost`) are hill-adjusted pace times a constant: as a trend they say nothing that pace does not, and for a run without
  power hill-adjusted pace is already the figure ("What a run says"). Uphill that cost agrees with what heart rate shows in millions of runs
  (Strava, 2017); downhill it does not. So it is not shown as watts. It is the yardstick for the watch instead: the joules the watch
  gives a level metre should not change. When they clearly have (`RunPower.scaled`, from 2%), the weight typed into the watch or its software
  has changed, not the runner; the page says so and compares nothing. The two are never added together or drawn in one line.
- **Critical power.** The nightly fit took the best 3 to 12 minutes whatever they were. From easy runs alone that was 22% too low
  and called medium; and it never ran at all, for no screen chose a power source. Now it asks how hard the efforts were, by the heart
  rate at their end against the third highest maximum of the year: hard short and long ones are fitted (`cp_bests`); firm 12 to 15
  minutes give a lower bound (`cp_floor`, "Probably a little low"); easy running gives none. The noise band is 5%, twice that of speed.
- **Confirm or decline** is on the zones page, for every proposed threshold. Until now there was no screen for it, so no engine or coach
  proposal could ever be used. Confirming a critical power also chooses its source.
- **How far off** (`RUNNERS=40 node --test scripts/running-power.test.mjs`, 40 made-up runners of each kind, watch off by 4% from day to day, heart by 2%; the
  middle one, and 5th to 95th in 100): easy runs only, none for all 40. Hilly: 34 lower bounds, 6.6% low (14.3 low to right), 6 fits, 2.5% low.
  Tempo: 38 lower bounds, 5.2% low (9.8 to 0.4 low). Intervals: 22 fits, 2.7% low (8.1 low to 1.6 high), 18 lower bounds, 6.4% low.
  All out 3 and 12 minutes: 31 fits, 5.2% HIGH (2.5 low to 13.8 high), because the best of several runs is also the day the watch read
  highest; 9 lower bounds, about right.
- **How often the line is wrong** (`RunPowerMonthsTests`, 100 made-up half years of 20 runs, flat and hilly as they come, a watch off by 4% from day to day and 8% too high
  uphill): a change said in 1 with none; found in 16 where the runner gained 8%, in 66 at 15%. It misses small gains rather than make them up. The watts now were
  within 4.1% of the truth 95 times in 100. On one hilly course, with a watch a fifth too high downhill, they were 5% high.
- **Left out, and why.** A power line on a single run: at like slopes the watts are worked out from pace and slope, so it repeats "How it
  went". Watts for a race's climbs: no study was found that says what share of critical power holds for 50 km. Watts to the kilogram:
  the watch has its own weight, and the other half would add its noise. Power against heart rate late in a run: the same as "harder for the
  same speed". Downhill, walking and treadmill watts. A score. A tool for the coach: `v_zone_sets` already carries a confirmed critical power.
- **Not proven:** anything on real files of this athlete; how much the watch reads hills too high or low; time on the hosted database.

## 2026-12-28: The camera goes along with the dot (iPhone)

- **The dot is always in sight,** in the films and while the playhead plays over the 3D view. Before, the turn was the same small
  one for every run, a hill in the way only raised the camera, and nobody asked whether the dot could be seen: behind a ridge it
  was gone for six seconds.
- **The whole way is chosen before the first picture** (`FollowPath`). A search over turn, tilt and distance looks ahead over the
  whole run, against the ground, the trees, the buildings and the landmarks that are drawn (`SceneSight`), and picks the calmest
  turn that sees everything. So a turn begins long before the hill it goes round, and nothing is corrected on the way. The same
  run always gets the same way, or pieces of a film made at different times would not fit.
- **It need not stay behind the runner.** An out and back, laps and switchbacks do not swing it. Where nothing asks for a turn it
  drifts round at 2.4 degrees a second.
- **Limits** (`Calm`): turning 12 degrees a second and mostly 2.4, changing by at most 7 a second; tilting 5 a second; coming closer
  or going away 35% a second; what it looks at moves at most 0.22 heights of the picture a second. No roll. Why these: steady
  movement is comfortable and a change of it is not (Meta's guide to locomotion comfort); moving pictures make people sick most
  when they go to and fro every 2.5 to 5 seconds (Diels and Howarth 2013), so it turns back only when it must; drums meant to
  make people sick turn at 60 degrees a second; and RED's guide to panning
  lets a thing take 7 seconds to cross the picture, but leaves out a shot that follows something. Ours follows the dot, and at its
  limit the ground goes by about two and a half times as fast as that guide. The numbers are our own choice within that.
- **A film is 19 to 30 seconds long.** A run that moves a lot over its map is shown for longer, not faster. The length comes from
  the route alone, so the film's pieces are known before there is a model.
- **In the 3D view a finger ends it.** From then on the map is the person's until "Follow", or until the playhead is played again.
  A playhead dragged by hand leaves the view alone until the dot would be hidden or near the edge; the view then comes after it
  slowly. With Reduce Motion it never turns: a fade to a view that sees the dot, three seconds apart at least.
- **Turned to its side and back,** the phone keeps the same ground in the middle at the same size, and the way is planned anew
  from there.

## 2026-12-28: Films of ski days (iPhone)

- **A ski day's film counts descent and runs,** the figures of its own page, and only while skiing: nothing moves on a lift. Away
  from the lifts it counts climb and descent. `RunCard` holds a list of figures, so another kind of film is another list.
- **Lifts pass quickly and are not cut,** so the eye keeps its place: 0.45 to 0.7 parts of time each, a run 0.9 to 2.4. A run skied
  again gets 0.6 of that, the longest of the day 1.3 times. All of it is then fitted into 30 seconds at most.
- **A lift is thin and dark blue (pale on a dark phone), a run thick and in the colour of the line,** on the ground, in the 3D view and in the height profile.
  Ridden ten times it is still one cable: only a run grows wider and opens where the same ground is gone over again.
- **For laps on one slope the camera holds the whole slope** and drifts round it; it does not go up and down with each lap. The first and the
  last picture have the route in their middle, by where most of it lies and not only by its ends.
- **A film can be asked for on the activity's page** ("Make a film") and over any of the open map's grounds
  (`TerrainAsks.askForFilm`), without the 3D view. Without heights on the phone the page does not offer it.

## 2026-12-28: A film breathes with the run and ends in a picture (iPhone)

- **The camera comes closer and lower where something happens,** on a big climb, at the summit and beside a landmark, and stands
  back and higher where the way turns round or runs level (`FilmStory`). It is read from the line alone and smoothed, never from
  the noise of the heights. A run's film also goes a little slower where it is close.
- **The last picture is chosen from thirty sides, 40 to 52 degrees up,** for the whole route being in sight, large, between the title and the
  numbers, with the summit behind it and the light from the side. The camera eases into it and then stands still for 2.7 seconds.
- **The limits stay,** except that tilting may now reach 8 degrees a second and no longer 5: rising into the last picture needs it.
- **The shortest film is 21 seconds and no longer 19,** for the longer end.
- **Seen from above there is no horizon,** so the sky is drawn down to the ground's upper edge and falls to a deep blue at the foot.
  The fog that lies round the block from low down is gone from up there, because it was a grey sheet under everything.
- **The ground ends on one even curve,** land, water, trees and houses alike. In Tabletop and Ink and wash it keeps its straight cut.
- **The title stands at the top and the numbers at the foot,** clear of the ground, and no name lies across the route in the first and the last
  picture. The credit has all its words, at 9 points at the bottom edge.
- **A wood has the shape of its hill:** lighter where that faces the sun.
- **The dot stays about the middle,** 35 to 60% down and 25 to 75% across, at least 95% of the time while the camera follows.
  Before, any place clear of the words was as good as another, so the dot lay at the upper edge with half a picture of roofs below it.
- **The line must also look wide enough at the dot.** It lies on the ground, so it is thin where it runs across a low view; the camera
  then stands higher, and comes nearer where the dot is on the far side. At its thinnest 5% of the time it is three quarters of its
  middle width or more.
- **On a ski day the dot is 1.6 times as large,** because the camera has to stand further back from a day that covers a mountain in seconds. In
  golden hour a lift is a light blue: the dark one was lost on the trees.

## 2026-12-28: Weather of a run, and one correction for heat (feat/run-conditions)

The owner asked for the weather during a run and to correct for it, with whatever else matters for measurement. Migration
`20261230100000_run_conditions.sql`, fetching in `supabase/functions/endurance-sync/weather.ts`; rules in
`docs/rules/endurance-and-wellbeing.md`, "Weather of a run".

- **Why not the watch's thermometer.** It sits on a warm wrist, in the sun or under a sleeve, and knows nothing of humidity, sun or wind.
  It stays as the fallback where there is no weather, with its own threshold (18 C on the watch).
- **Sources.** Past weather: Open-Meteo's saved forecasts (2022 on, fine grid), then its ERA5 archive, then NASA POWER. Air quality:
  Open-Meteo (CAMS). To come: Open-Meteo, then the US National Weather Service. None needs a key. Open-Meteo is free for non-commercial use
  under 10,000 calls a day, CC BY 4.0. Its limits count by address, which our host shares with others, so a 429 is met with waiting. MET
  Norway was left out: it wants contact details with every request.
- **What is sent** is a place to 0.1 degree and whole UTC days. Days rather than the hour the task allowed: every service answers by days, and it says less.
- **One figure for heat stress: WBGT,** from temperature, dew point, sun and wind (Ono and Tonouchi 2014), at the run's own height (6.5 C a
  km, dew point 2 C a km). **The cost:** 0.4% of speed for each degree over 13. Mantzios et al. 2022 (1,258 races) found 0.3 to 0.4% a degree outside
  7.5 to 15; Ely et al. 2007 and El Helou et al. 2012 find the same direction and a larger cost for slower runners. These are races.
  That an easy run at a held heart rate loses the same share is an assumption, which is why the athlete's own figure replaces it.
- **Getting used to heat** takes 5% off that cost for each day with a hot run in the last 14, 40% at most. That it shrinks over one to
  two weeks is well shown (Périard, Racinais); the size here is our own cautious choice, not a published one.
- **The athlete's own figure** is learned with the trend (`HeldTrend`): the published cost times 1, give or take a half, moved by their own
  hot and cool runs. It is said only once its error is 0.3 or less.
- **What reads it:** pace at the top of zone 2 and at threshold, our VO2 max (made of the same runs), fading late in a run, ground per heartbeat, race
  readiness, and the page of a run.
- **Measured, runs against runs in SQL** (`scripts/run-status-noise.mjs`, 36 made-up runners, 3,476 runs, hot summers, nothing changed): a change was claimed
  after 1.8% of runs before and 2.0% now. Ground per heartbeat was wrong 15 times before and 20 now; the rest is long runs against long runs. A true
  5% gain was found for 20 of 36 runners before and 18 now. So **these verdicts did not get better or worse**: the old rule (runs within 8 C of each
  other) already kept hot and cool runs apart. Letting runs differ by 2.5 points of heat cost instead of 1.5 found the gain in 28 of 36
  but was wrong 38 times. (Changed on 2026-12-29, below.)
- **Measured, pace at a heart rate** (`HeldRates`): 1,000 made-up athletes a case. With hot, humid summers and nothing changed, a change was
  said to 0.1% by the watch's thermometer and to 0.1% by the weather; a true 8% in half a year was found for 83% and 84%. With heat that costs the
  athlete nothing: 0.1%. A third of the last months run in the mountains: none. So the weather **did not lower the share of wrong sentences here**:
  `HeldTrend` with the watch had already brought it down (before it, `MonthsChange` was wrong for 24 of 100 with summer heat). What the weather adds is
  humidity and sun, runs whose watch has no thermometer, and a figure that can be told on a run's page.
- **Judged and kept:** air quality (it changes where or when to run), hot days in the last two weeks, height as a reason not to compare (500 m; VO2 max falls
  about 6% a km, Wehrlin and Hallén 2006). Already here: strap or wrist, treadmill, shoes, the night before, HRV.
- **Dropped:** a correction for height (how used to it someone is is unknown, and it swings the size); surface and technicality from the map (tags
  are patchy on trails, and trail and road are already apart); wind on road pace (a grid's wind is not the wind between houses, and out and back
  mostly cancels; it does count in WBGT); time of day (a small effect mixed up with heat and sleep); darkness (changes nothing we conclude).
- **What the forecast line advises.** Air: the US index and the advice of AirNow's Air Quality Guide for Particle Pollution (US EPA): 101 to 150
  "shorter and less intense", 151 to 200 "avoid long or intense outdoor activities; consider ... moving activities indoors". Both are its rows for
  sensitive groups; for everyone else it asks for less only from 151 and for indoors from 201. We give the stricter row to
  everyone, because running breathes in many times as much air. It says "or run tomorrow" only when that day's forecast is 100 or lower, 25 points
  better and not hot. Heat: an earlier or later start is named only when it is still to come, halves the cost and the air is clean.
- **Not covered:** a run without a stored route has no weather. Race day is not forecast from the race's place, because no place is stored
  for an event; near the race the line is about where the athlete has lately run.
- **No new cron, key, function setting or tool.** The hourly sweep carries it where that job is set up, otherwise the next sync does.
- **2026-12-29, after a review (fix/weather-days).** "Easy run, as expected" went by today's zones and now goes by those of the run's day. Hot days
  were counted by UTC day and are now the athlete's own. The outlook is not shown for a run that is done or on hold.
- **2026-12-29, ground per heartbeat.** A run whose heat nobody knew counted as a cool one, and where it is hot all year (27 C) most runners were
  told of a change that was not there. Now a change must be 2.5 of the usual spread, not 2, because the question is asked again after every run;
  runs may differ by 3 points of heat cost, not 1.5; and runs are held against runs of known heat while there are enough of them.
  Measured on 36 runners the settings were not chosen on (`SEED=5000`; the steady year also with `DAYS=545`), before and now:

  | nothing changed | runs that claim any change | per heartbeat | runners told so per heartbeat |
  |---|---|---|---|
  | hot all year (a whole year each) | 2.2% / 1.8% | 0.9% / 0.5% | 28 / 23 of 36 |
  | hot summers, heat known | 1.4% / 1.6% | 0.3% / 0.4% | 8 / 10 |
  | hot summers, weather for 6 in 10, else the watch | 1.3% / 1.2% | 0.1% / 0.1% | 5 / 3 |
  | hot summers, weather for 6 in 10, no thermometer | 2.1% / 2.3% | 1.0% / 1.1% | 22 / 24 |
  | hot summers, heat never known | 2.8% / 2.3% | 1.7% / 1.2% | 28 / 24 |

  A true 5% gain in ground per heartbeat, found within the 125 days after it, before and now, of 36: hot all year 30 and 27; hot summers 11 and 13;
  weather or watch 7 and 14; weather for 6 in 10 and no thermometer 8 and 13.
- **Known heat only, judged and not taken alone.** With weather for 6 runs in 10 and no thermometer, holding known runs against known runs only found a
  true 5% gain for 11 of 60 runners, against 25 when unknown runs may fill in, and with no heat known for none at all, against 22
  (a copy of the rule in a script, same spread and window). So unknown runs still count where there is nothing better. Those two cases stay a
  little over 2% a run.
- **Still true:** over a whole year most runners in a steadily hot place are told once of a change that is not there, by one finding or another
  (36 of 36, before and now). A rate per run says little about a year of runs.

## 2026-12-29: Two more looks of the 3D map, Hand-painted and Paper relief (feat/scene-styles)

The owner chose both from samples and asked for depth in the painted one and finer steps in the paper one.

- **They are looks of the 3D view, its films and the trail map picture.** The flat map uses Standard there and says so in a note.
- **Hand-painted** is brush strokes that lie on the ground, the trees and the walls, not a filter over the picture, so the route still goes behind a wood
  or a hill. In a town, walls to the sun are cream and walls away from it blue-grey.
- **Paper relief** is 22 to 28 sheets of card, more on higher land. Ski pistes stay smooth, because a stepped piste reads as a cliff.
- **The route lies on a dark stroke in Hand-painted.** Without it the contrast test found it lost on many grounds. Houses are drawn before
  the route, so the stroke and the route show through a roof together.
- **Not known yet:** what they cost a phone per frame. That is measured on a device before a release.

## 2026-12-29: A film of a run by the water looks from over the water (feat/city-shore)

- **Why.** A run along a shore was often seen from inland, with half a picture of roofs under the running numbers.
- **The rule** (`FilmShore`). In the first half of the film it counts the water in the lower half of the picture. The film sets out from the side
  with the most, if that is at least 10 points of the picture more than the usual way has.
- **What it must keep:** every limit of a calm camera, the dot about the middle 95% of the time, and the line at its thinnest 5% of the time at 70% of
  its middle width. A side that breaks one is passed over for the next best, three at most.
- **When nothing changes:** no water, no clear gain, or a quarter of the picture is water already. Going round for more then lost a bridge on the skyline.
- **The sun's glow** wins over a little more water, if a side within 20 degrees of the best has it.
- **Cost:** under half a second more to plan a film here, and next to nothing away from water.

## 2026-12-29: The iPhone app's screen tests run in four parts (feat/build21)

All 88 no longer fit one machine: it was cut off at 110 minutes twice, with 35 and 22 of them done, so most screens were only ever tested on the
owner's laptop. `swift.yml` now gives a quarter to each of four machines. `native/scripts/ui-test-part.sh` reads the tests from the sources and
fails if it lists another number than are written, so none is left out unseen. Which changes start the workflow, its pins and its rights are as they were.

## 2026-12-29: Zones are never made up, and never vanish (fix/zone-edits)

- **Only what was moved is saved.** With a top of zone 2 and no threshold heart rate, changing the pace alone also wrote the top of zone 2 "by
  hand" and a threshold of 159 nobody had given. The sheet now remembers each edge it opened with and sends only the thresholds the athlete
  moved. An edge that is only filled in says "about 159 bpm, not set"; edges 1 and 3 wait for the threshold they belong to.
- **A suggestion is taken by a function** (`answer_zone_proposal`), not by a bare update: a watch threshold of 160 beside a zone 2 to 155 left
  no zones at all. It shares its lock and its check (`zone_sets_check`) with `set_zone_sets`, and refuses in words that name the numbers that
  would do. A start of zone 4 (or 2) set by hand stays with the new threshold. The check covers every day from the chosen one to today.
- **A first threshold does not blank older days.** Before its own day a set only stands in; where it contradicts what was in force then, it is
  left out for that day.
- **The watch's figure can be left** ("Not now"), and taking our own leaves it. While it waited, nothing newer was proposed.
- **One place says how a threshold was come by** (`RunningZonesModel.how`). Hand-set and estimated ones are never called measured. The words are
  "threshold heart rate" and "threshold pace"; "lactate threshold" and "critical speed" are gone from the app's screens.

## 2026-12-29: Heat and old runs in running power (fix/power-heat)

A review found that the watts at one heart rate were not corrected for heat while the pace beside them was, and that a last run in June was
still called "now" in December. Thirty made-up runs of someone who stays the same, with heat costing 0 to 5% more over six months, read as 8 W lost, and the other way round as 8 W won.

- **Heat comes off the watts by the pace's own figure:** `RunHeat.share`, times how this athlete takes heat, as learned with the pace
  (`Held.heat`). On one stretch a watch's watts go with speed, so the same share is used, also uphill, where nobody has measured it. Runs more than 500 m from
  the usual height are left out by the pace's `atUsualHeight`, over all runs read and not only the range shown, so both leave out the same ones.
- **Where nothing says how warm it was** the watts stay as they are, and a change is said with how many runs that is, "so heat may be part of it".
- **The watts to stay under on a climb** are therefore those of a cool day, and the sentence says "and less on a hot day".
- **"Now" follows the pace's rule and words:** the newest run at most 42 days old and three runs in the six weeks up to it, or no watts, no
  change and no advice. Before, the last three runs counted however old they were.
- **Best averages are not corrected.** They say what was done on a day, with a link to that run; a corrected one would be a figure no run has.
- **Critical power is not corrected either.** It is fitted from those averages and sets zones by the watch's own watts. Heat makes it low rather than high in the usual
  case: the efforts themselves are lower, and a hot heart is higher, so an effort that was less than all out can pass as hard (93% of the
  highest). A best of eight weeks picks the cooler days by itself. Only a short effort in heat beside a long one on a cool day would read high.
  Correcting would add the error of the heat figure, made for easy running at a held heart rate, to efforts of 3 to 12 minutes. The page says that after a hot spell it is likely low.
- **How often the line is wrong** (`RunPowerMonthsTests/rates`, 200 made-up half years each, 20 runs, noise as in the entry of 2026-12-28; "hot" is humid summers
  13 degrees over the middle of the year, each runner with their own cost of heat, half more or less, and weather known to a degree):

  | | a change said with none | 8% gain found | 15% gain found | watts now, off by at most, 95 in 100 |
  |---|---|---|---|---|
  | hot, before | 12 (6%) | 50 (25%) | 128 (64%) | 5.9% |
  | hot, now | 2 (1%) | 33 (17%) | 112 (56%) | 5.0% |
  | no heat, before and now | 1 (0.5%) | 42 (21%) | 133 (67%) | 4.7% |

  A gain was never called a loss. Some of the 8% "found" before was the summer. It still misses most gains of 8%; the pace beside it finds them far more often.
- **Tried and dropped:** asking more of a change by how unsure the athlete's own heat figure is. It changed none of these numbers.
- **Not covered:** the made-up runners lose the same share of watts as of speed, which is what the correction assumes. No real file has been checked.

## 2026-12-29: Summer's day, a look of the 3D map (iPhone)

- **What it is.** Broad washes of colour with one clear shade each, trees as round crowns, a deep blue sky and white towers of cloud
  far behind the land. It stands after Hand-painted in the list. The flat map uses Standard and says so, as for Hand-painted: the look
  is light, height and sky, and a flat map has none of them.
- **The line keeps every look's rules.** Even and thick, cream then dark blue round it, muted dashes where the land hides it, lifts blue,
  quiet plates. White names have a dark blue edge, because a summit's name often stands on a white cloud.
- **A film's words stand on deep blue** in this look, not on brown: its air is pale, and a title may lie on a cloud. Laps behind a hill are
  dashed once, not once for each lap, or the dashes would fill each other's gaps.
- **The clouds are one picture that goes all the way round,** 4096 by 1176, with a tower in view from every side. It is drawn once for
  the whole app, stands still, and is only read afterwards. It is drawn behind everything, so no cloud can lie over the land. A film
  and the view share it, so a film's sky turns with its camera.
- **A tree is one flat picture of eight** that turns to the camera, no longer a body of 36 to 54 corners. A wood is thinned to even gaps
  first and gathered into clumps after. Far away only the trees with the widest gaps stand.
- **A tree beside the route is lower by its distance from the route on the ground,** worked out when the map is made. Doing it by the
  camera's side would have made trees shrink and grow while the view turns.
- **The ground is drawn once for each map** (what grows where, then the colours). Towns vary by block, with parks and three roof colours.
  Under snow the wood is one calm tone from afar.
- **Cost, counted and not measured:** one pass with everything solid and one to finish, as Hand-painted, and fewer corners and reads
  than it. The iPhone has the last word. The cheaper step is the one Hand-painted has (`StrokeCount`): after slow frames the dabs seen close up go.

## 2026-12-29: No lazy grid inside a page that scrolls (feat/build21)

Trends stood still for good in two of eight test runs, each time as its Body card came into view: the main thread never came to rest again. Its
cards stood in a `LazyVGrid`, which guesses the height of what is out of sight and corrects the place on the page when a card grows as its read
arrives; the two can chase each other without end. That is the likely cause, read from the recordings and the code, not traced in a debugger.
Build 20 has the same grid. `TrendsScrollTests` goes down and up the whole page six times, in both themes, to show whether it is gone.

- **`EvenGrid`** (StrengthUI) measures all it holds, once, and takes the place of every `LazyVGrid` in that package. The sums are `EvenColumns`, tested.
- **What it costs:** all cards of a page are read when it opens, not as they come into view. There are seven at most, and nothing moves later.
- **Long lists** (Record, the exercise library, the coach) stay lazy: they are single columns of rows.

## 2026-12-29: A still picture of a run or ski day (feat/route-picture)

Asked for: a still of the route to share, with the map placed by hand, different data and different styles, one of them neutral.

- **The map is placed in the picture itself.** The page is the picture, smaller; a finger drags, pinches and turns the map under the words as on the
  open map, and the still is drawn from the same camera. From the open 3D map it starts at the view that was there.
- **Five layouts, three shapes.** Plain is the neutral one: the same light or dark card beside every look. On the map, Big number and Poster take their
  colours from the look (`PictureInk`, contrast tested). Map only has no words. The map keeps at least a
  third of the height clear of words and shade: numbers give way first. Which number is the big one is the person's choice.
- **The line alone needs no map files,** so every activity with a route can have a picture. A ski day's lifts are thin and its runs solid there too.
- **Start and finish are left off each time,** as on a film, and that choice is not remembered. The signs that would tell where they are go too,
  and so does the paint: coloured by pace or heart rate the 3D line was drawn whole over the cut one, which the review found
  (`SceneLine.parts`, tested for every colouring). The figures stay those of the whole run.
- **A ski day's figures are what was skied.** Its distance and descent include the lifts' share, so they are left out.
- **Splits are drawn taller for faster** and say so, for a bar that is tall when slow reads as a good one.
- **Signs on the map are sized by the picture,** not by the phone's text size, so the same run gives the same picture on any phone. The map's credit is
  5 points, under the 11 every other text keeps (`Typeface.fixed(least:)`), and a story leaves its foot free for other apps' buttons.
- **Nothing is kept or sent:** the file is written for the share sheet and removed when that closes. 1,440 pixels wide, sharper than the screen shows it.
- **Not in it:** the painted trail map, and the Mac app.
