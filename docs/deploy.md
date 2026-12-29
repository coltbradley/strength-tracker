# Release runbook

## How a release reaches production

This file is a runbook, not a status page. For what is live right now, ask the
systems (`gh run list --workflow deploy.yml`, the served `build.json`, the
Supabase dashboard's migration list); the dated snapshot that used to open this
file now lives in `docs/roadmaps/2026-09-19-consolidated-roadmap.md` ("Production
snapshot, 2026-09-24").

Two systems deploy on every push to `main`, independently and at the same
time. Neither waits for the other or for `ci.yml`.

- **`.github/workflows/deploy.yml`** runs the backend checks first (ST-66):
  the exercise seed build, `validate-db`, `check-selects`, `check-invariants`
  (against the `main` head the push replaced), `write-inventory --check`, then
  `deno check` and `deno test` for each of the four functions with `ci.yml`'s
  flags. Only deterministic checks; view-perf and the server-backed tests stay
  in `ci.yml`. A failing check fails the job before `supabase link`, so its
  `db push`, its four function deploys and the Pages publish all stop. Then
  `supabase db push`, all four functions, then Pages. The Supabase CLI is
  pinned to 3.5.0; CLI 3.x needs `--remote` on `db push` (it otherwise targets
  the local stack) and `--yes` on every hosted change (it otherwise waits for a
  confirmation CI cannot give). `db push` also takes `--include-all`: parallel
  branches reserve migration number ranges, so a lower-numbered migration can
  merge after a higher one was applied, and without the flag the CLI refuses it
  and the deploy stops.
- **The Supabase GitHub integration** (Supabase Branching: the project's
  default branch is linked to git `main`, since 2026-09-12). On every push to
  `main` it applies pending migrations and deploys the functions declared in
  `supabase/config.toml` (`mcp-server`, `push-alerts`, `endurance-sync`; not
  `coach`). It runs no tests. It appears as the "Supabase Preview" check run
  on the merge commit, about 30 to 40 seconds after the merge.
- **CI is unreliable** (dropped push events, Actions billing, A-134). Run the
  local commands in `AGENTS.md` ("Tests, by area") before merging; a green or
  missing CI run is not evidence on its own.

### Which path applies a migration (ST-66 finding, 2026-12-08)

Both, whichever gets there first. Evidence from the deploy logs, the
integration's check runs and the production function list:

- Before ST-66, `deploy.yml` reached `db push` about 30 seconds after a merge
  and usually won: run 48168429524 (#137) logged "Applying migration
  20261208190100…" at 21:44:06 while the integration ran 21:44:02 to 21:44:19.
- The integration applied them whenever `deploy.yml` was later or failing.
  #134 added `20261208030000`; the integration ran 21:14:26 to 21:14:37 and
  `deploy.yml`'s `db push` at 21:14:39 reported "Remote database is up to
  date" (run 48162820960). On 2026-12-07 `db push` refused #46's out-of-order
  files at 00:52:13 (run 47725203406), the integration ran 00:52:21 to
  00:52:29, and the next `db push` at 00:53:51 was up to date. From
  2026-12-06 18:44 to 2026-12-07 00:17 every `deploy.yml` run failed before
  applying anything (an expired token at `supabase link`, then CLI 3.x
  pushing to a local stack), yet the first `db push` that reached production
  (run 47721422841) found #16's 18 migrations and the rest already applied.
- Functions: production `mcp-server` was last deployed at 21:44:17.886 from
  `file:///app/supabase/functions/…`, not the runner's
  `/home/runner/work/…`, inside the integration's window; `deploy.yml`'s own
  step then logged "No change found in Function: mcp-server" at 21:44:26.
  `coach`, `push-alerts` and `endurance-sync` carry runner paths because
  `deploy.yml` deployed them last. In that run no function source had
  changed since the previous deploy, yet `deploy.yml` re-uploaded
  `push-alerts` and `endurance-sync` ("Deploying Function") while `coach`
  was "No change found": the integration had replaced those two in between
  (its bundles carry different paths), and not `coach`.

So the backend checks in `deploy.yml` hold back `coach`, the PWA and
`deploy.yml`'s own pushes, but while the integration deploys to production
they **cannot** hold back a migration or `mcp-server`, `push-alerts` and
`endurance-sync`: the integration ships those within a minute of the merge,
long before the checks finish. A red gate can therefore leave production on
the new schema and those three new functions, with the previous `coach` and
PWA. With the checks in front, `db push` now normally reports "Remote
database is up to date".

**Owner decision (not made in code):** to make `deploy.yml` the single, gated
path, turn off the integration's production deploy in the Supabase dashboard
(Project Settings → Integrations → GitHub; the setting that deploys to
production on push to the production branch), keeping preview branches if
they are wanted. The cost is that an expired `SUPABASE_ACCESS_TOKEN` (as on
2026-12-06) then holds migrations back too, loudly, instead of the
integration quietly covering for it. The other lever is the `main` ruleset
("Protect main", active: pull request required, no force-push or deletion,
admins may bypass, no required status checks); adding `ci.yml`'s checks there
gates the merge itself, which is only useful once CI is reliable (ST-138).

Check a release with `gh run list` and two log lines:

- `migrations + edge functions`: every `backend check:` step green, then
  "Remote database is up to date" (normal while the integration applies
  migrations first) or the migrations it applied. A `supabase/` push without
  all three credentials fails at the gate step; it does not skip with
  success. A failed `backend check:` step means nothing from `deploy.yml`
  reached production; read the section above for what the integration may
  have shipped anyway.
- `publish PWA` → `smoke`: a `receipt sha=… served_sha=…` line. The smoke
  polls the served `build.json` until it names the pushed commit and fails the
  job otherwise (A-135), so `served_sha` equal to `sha` means Pages is serving
  that exact build.

### Pinned actions and tools (BE-087, BE-089)

Every action in `deploy.yml`, `ci.yml`, `swift.yml` and `live-load-sync.yml` is pinned to a full commit SHA, with
its release in a trailing comment (`actions/checkout@3d3c42e… # v7.0.1`), and
the Supabase CLI is pinned by `version: 3.5.0`. An upstream release changes
nothing here until a commit does. The token is least-privilege: nothing at the
workflow level, `contents: read` for every job, `contents: write` only for
`publish PWA` (its gh-pages push). An upgrade is a change of its own:

1. The SHA and the comment change together, in their own PR: Dependabot's
   monthly `github-actions` update (`.github/dependabot.yml`, seven-day
   cooldown) does this, or a hand edit.
2. Check the SHA is that release's commit,
   `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`, and read the
   release notes between the old and new release.
3. `checkout`, `setup-node` and `setup-deno` run in `ci.yml`, so the PR's own
   CI exercises them. `supabase/setup-cli` and `peaceiris/actions-gh-pages`
   run only here: after merging, watch that deploy (`gh run watch`), every
   `backend check:` step, `db push`, the four function deploys and the
   `receipt sha=… served_sha=…` line. Merging a change to `deploy.yml` runs
   the whole deploy, Pages included.
4. The CLI: read its changelog for `db push` and `functions deploy` first
   (3.x changed the default target of `db push` and added a confirmation
   prompt; the flags' comments in `deploy.yml` say why each is there), keep
   `--remote`, `--yes` and `--include-all`, run
   `node --test scripts/check-deploy-contract.test.mjs`, and watch the first
   deploy the same way.

Deno is pinned to one exact version, `DENO_VERSION` (2.9.9) in `ci.yml` and
`deploy.yml` and `npm install -g deno@2.9.9` in `scripts/cloud/environment-setup.sh`;
a floating `v2.x` once changed lockfile and check behaviour with no commit of
ours. Move all three together in their own PR
(`check-deploy-contract.test.mjs` fails if they disagree) and run the Deno
commands under the new version first. A bad upgrade is undone by reverting its
PR. Node (`.nvmrc`), `postgres:16` and the runner image still float within a
major. CI resolves
every function's graph against its committed `deno.lock` with `--frozen`
before running it, uses `npm ci` for every install, and fails any job that
rewrote or created a lockfile, so a dependency change shows up as a red check
and a reviewed lock diff, never silently.

## 2026-10-01 per-exercise prefs sync (`feat/exercise-prefs-sync`)

Not yet released; it ships inside Version D (see "Version D release" below).
One migration, `20261001000000_exercise_prefs.sql`; the PWA depends on the new
table. `mcp-server` also changed on the integrated branch (a copy of
`lib/setLoad.ts`, `lib/prescriptions.ts`, `tools/manage_exercises.ts`), so it
must be redeployed; `deploy.yml` deploys all four functions on any
`supabase/` change, so that needs no extra step. `deploy.yml` pushes the
database before Pages, so the order is safe. A PWA served before the migration
would see every pref upsert fail against a missing table, so never publish
the PWA without the push. The migration was edited in place before it shipped,
so it is one file, applied once.

Post-deploy check: sign in on two devices, set a base weight on one and see it
on the other; `select count(*) from exercise_prefs` is non-zero. Also confirm
`supabase db push` listed exactly this migration (and, on the integrated
branch, the goals-policy migration below).

## 2026-09-17 round — release checklist

Deployed: its migrations (through `20260917030000`) and functions were live by
2026-09-19. Kept as the record of that round. Twenty-two tasks: set type and skips chosen at log time
rather than defaulted from the slot (`session_skips`), equipment-aware load
entry with correct plate math, a focus-hero session screen with a
tap-to-jump progress rail, calmer sync, and coach trends and observations
that read live instead of being recomputed or forgotten (`coach_observations`,
`v_trend_digest`). Spec:
`docs/superpowers/archive/specs/2026-09-16-live-session-adaptation-design.md`;
deviations: `docs/decisions.md`'s "Live session adaptation" section.

### What CI will do on merge to main

`deploy.yml` runs `supabase db push`, then deploys the functions, then
publishes the PWA — in that order, so the client can never ship ahead of its
schema.

- **4 migrations**: `20260917000000` session_skips · `20260917010000`
  coach_observations (adds `v_trend_digest`) · `20260917020000` note_memory ·
  `20260917030000` fk_indexes.
- **2 functions**: mcp-server (six new tools — `get_bodyweight`,
  `get_trends`, `get_observations`, `record_observation`,
  `resolve_observation`, `get_session_diff`) and coach (prompt rewrite, the
  TRENDS/OBSERVATIONS lines in the per-turn context block, and the
  note-memory extension to `POST /coach/checkin-memory` — the per-turn
  `extractMemory` pass itself is untouched). `push-alerts` and
  `endurance-sync` are unchanged by this round and need no redeploy.
- **PWA**: ships the whole session-screen change — set type and "Already
  warm" on the focus hero, the tap-to-jump progress rail, the 200ms log lock
  (corrections exempt), plates-vs-stack load presentation with a
  per-exercise device-local override, the forward-looking rest strip with
  RPE chips for the set just logged, and History's Log weight row and "What
  the coach is watching" section.

### Deploy order

Same rule as every round, plus one more: deploy `mcp-server` before `coach`.
The coach's rewritten prompt names all six new tools, and a coach that knows
about a tool the deployed server does not have yet gets a tool-not-found
mid-turn — the reverse order is merely a tool nobody calls yet.

### Before merging

```bash
node scripts/validate-db.mjs
node scripts/check-selects.mjs
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net && cd -
cd supabase/functions/coach && deno check index.ts && deno test && cd -
cd pwa && npm run build && npm test -- --run && cd -
```

`push-alerts` and `endurance-sync` need no re-check: this round does not
touch either.

### After it ships — none of this has been run yet

1. `curl .../mcp-server/health` — should answer ok.
2. Ask Claude (MCP) `get_trends` for a user with no bodyweight log, no
   check-ins and no logged working sets: should come back `trends: null`
   with a note, never a row of zeros.
3. Start a session against a day with a warmup-bracketed exercise: the
   WARMUP | WORKING control and "Already warm" should appear on the focus
   hero.
4. Log a set: the rest strip should name the NEXT set, not the one just
   finished, and offer RPE chips for the one just logged; leaving it
   untapped should keep the set unrated.
5. Finish a session with a skipped exercise: a `session_skips` row should
   land, and History should show both the Log weight row and "What the
   coach is watching".

This section stays a checklist, not a record, until the release has actually
gone out. Once it has, fold what changed into "Where production stands"
above the way the 2026-09-07 round's items were folded in, rather than
carrying two descriptions of the same release.

## 2026-09-07 round — release checklist

Thirteen commits: the coach moves back to Sonnet 5, a per-person coach switch,
sign-in mail on AgentMail, E0 (endurance activities + sync) and E1 (subjective
capture), alert kinds + app badging, and prompt delivery on pg_cron.

### What CI does on merge to main

`deploy.yml` runs `supabase db push`, then deploys the functions, then publishes
the PWA — in that order, so the client can never ship ahead of its schema.

- **6 migrations**: `20260907010000` cost-by-model · `…020000` coach_access ·
  `…030000` activities · `…040000` subjective capture · `…050000` alert kinds ·
  `…060000` alert sweep cron.
- **4 functions**: mcp-server, coach, push-alerts, **endurance-sync** (new; the
  workflow did not know about it until this round).

### Your side, in this order

**1. Sign-in mail (AgentMail).** Nothing works without it — `config.toml` now
points at `smtp.agentmail.to` and the old Gmail credentials will not
authenticate. Create a **dedicated inbox** for this app; do not reuse a
listening address (see the comment in `config.toml` for why).

```bash
# .env.local, gitignored
SMTP_USER=<inbox>@agentmail.to     # this is also the From address
SMTP_PASS=<AgentMail API key, Dashboard → API Keys>
./scripts/push-auth-config.sh
```

Verify by requesting a sign-in code and reading where it came from.

**2. The prompt sweep.** Two halves that must match, or the sweep 401s: the
function secret `SWEEP_SECRET` and the Vault row `sweep_secret`, plus the Vault
row `project_url`. Make the pair with the snippet under "Prompt delivery (the
sweep)" below, which never puts the value in SQL text or on a command line.

Set the secret **before** the deploy if you can; if not, nothing is lost —
`/sweep` returns 503 until it exists rather than running unauthenticated.

**3. Watch the cron migration land.** `20260907060000` installs `pg_cron` and
`pg_net`, which were available on this project and not installed. If
`supabase db push` refuses (some setups will not create these inside a
transaction), enable both from Dashboard → Database → Extensions and re-run the
push; the migration is guarded and idempotent, so a second run is safe.

Confirm:

```sql
select jobname, schedule, active from cron.job where jobname = 'alert-sweep';
```

### Optional, any time after

- **Connect Garmin** — Vault rows, the function secret and the connection row
  under "Endurance sync changed" below.
- **Add the second person** — account, MCP token (`--project-ref` makes the
  printed config paste-ready), and optionally a `coach_access` row.

### What needs a phone, and cannot be checked from CI

Push has never been verified end to end: no iPhone, no push service and no edge
runtime have been reachable in any session that built it. What IS pinned is the
crypto (RFC 8291 Appendix A, byte for byte, now actually run by CI), the RLS,
the client's network behaviour and the built worker's shape.

On the phone, in one session:

1. Turn rest alerts on; confirm the permission prompt appears.
2. Start a session, log a set, lock the phone. The alert should arrive, and the
   **app icon should show a badge** (new this round).
3. Open the app. The badge should clear.
4. Answer the morning check-in; confirm three items and no Save button, and that
   closing it keeps the answers.
5. Tap "Not today" on another day; confirm it does not ask again that day.

If the badge never appears but the notification does, that is iOS below 16.4 or
notification permission not actually granted — the badge is gated on both.

What to run after changing each layer. `docs/setup.md` is the one-time
bootstrap; this is the every-release path. Everything here is idempotent and
additive — nothing destroys data.

## Preflight (local, ~1 min)

```bash
node scripts/validate-db.mjs                      # migrations + views + RLS in PGlite
node scripts/check-selects.mjs                    # every SELECTed column exists
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net && cd -
cd supabase/functions/coach && deno check index.ts && deno test && cd -
cd supabase/functions/push-alerts && deno check index.ts && deno test lib/ && cd -
cd supabase/functions/endurance-sync && deno check index.ts && deno test normalize.test.ts && cd -
cd pwa && npm run build && npm test -- --run && cd -
```

GitHub Actions CI does not currently run on this repo (billing); run these
locally before merge. `node scripts/validate-db.mjs` replays migrations in
PGlite — that gate is local, not a green CI job on push.

Note `npm run build`, not `tsc --noEmit`. `pwa/tsconfig.json` is a solution
file (`files: []` plus references), so `tsc --noEmit` resolves zero files,
prints nothing and exits 0 — a green that means only that it found nothing to
check. `npm run typecheck` (`tsc -b --force`) is the honest one.

## Database changed (new migration in supabase/migrations/)

```bash
supabase db push
```

Applies only migrations the remote hasn't seen. Never edit an applied
migration; add a new numbered file.

**Before `db push` of `20260921030000`:** if production already has rows in
`integration_credentials`, set Vault secret `integration_encryption_key` first
(a long random string). That migration backfills encrypted `access_token` /
`refresh_token` values and raises if the key is missing when any row exists.
An empty table is fine without the secret.

## Exercise seed changed (supabase/seed/*.sql)

Seeds do NOT run automatically in production — `db push` only applies
migrations. Apply them explicitly:

```bash
supabase db query < supabase/seed/exercises.generated.sql
supabase db query < supabase/seed/exercises.curated.sql
```

If `db query` is missing from your CLI version, paste the file into the
dashboard SQL editor. Both files are single idempotent statements and each
only updates rows it owns (`source = 'free-exercise-db'` / `'curated'`), so
re-running is always safe and never touches custom or edited exercises.

With no CLI and no way to paste 800 KB (the 2026-09-05 wrap-up ran from a
remote session with only the Supabase MCP), the generated seed's `images` and
`instructions` were applied SERVER-SIDE instead: enable the `http` extension,
have Postgres fetch `dist/exercises.json` itself, update from the JSON, and
drop the extension in the same transaction. Nothing about the schema survives
it. It refreshes only those two columns; the full seed still goes through the
commands above.

```sql
begin;
create extension if not exists http with schema extensions;
select extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '60000');
with src as (select (content::jsonb) as doc from extensions.http_get(
  'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/dist/exercises.json')),
rows as (select e->>'id' as id,
  coalesce(array(select jsonb_array_elements_text(e->'images')), '{}'::text[]) as images,
  coalesce(array(select jsonb_array_elements_text(e->'instructions')), '{}'::text[]) as instructions
  from src, jsonb_array_elements(src.doc) e)
update exercises x set images = r.images, instructions = r.instructions
  from rows r where x.id = r.id and x.source = 'free-exercise-db';
drop extension http;
commit;
```

## MCP server changed (supabase/functions/mcp-server/)

```bash
supabase functions deploy mcp-server --no-verify-jwt
```

`--no-verify-jwt` is required every deploy: the function does its own bearer
auth and the gateway must not demand a Supabase JWT.

Secrets it reads, all optional: `SENTRY_DSN`, and `LIBRARY_EDITORS`, the user
UUIDs that may edit shared exercise-library rows through `update_exercise`
(ST-20). Unset or empty means nobody, which is the default; set it with
`supabase secrets set LIBRARY_EDITORS="<uuid>"`, the whole list every time
([setup.md](setup.md#who-may-edit-the-shared-exercise-library)). Set it before
the deploy: a running function keeps the old value until it is replaced.

`push-alerts` is deployed the same way (`verify_jwt = false` in
`supabase/config.toml`, `--no-verify-jwt` in `deploy.yml`). The pg_cron sweep
sends no Authorization header, so a gateway JWT check rejected it before the
function ran. The check never protected the user routes anyway (the public anon
key passes it): those authenticate through `auth.getUser`, and `/sweep` checks
`x-sweep-secret`. A hand deploy of `push-alerts` without the flag puts the 401
back.

### Without the CLI: the Supabase MCP and a pinned bundle (retired 2026-09-06)

**Production no longer runs a shim.** On 2026-09-06 `mcp-server` was deployed
from source again (version 23, entrypoint
`supabase/functions/mcp-server/index.ts`), which is exactly the "next deploy
replaces it and nothing else has to change" the workaround was designed for.
The orphan branch `deploy/mcp-server-bundle` is now unreferenced and deletable.
Keep the rest of this section: the situation it solves recurs whenever a
session can reach the Supabase MCP but not the CLI.

The 2026-09-05 round went out from a remote session with no CLI and no deploy
settings, through the Supabase MCP's `deploy_edge_function`. That tool takes
file contents inline. `coach` (4 files) and `push-alerts` (3 files) went
through as source; `mcp-server` (28 files, 162 KB) did not fit, and a 100 KB
minified bundle is too long to retype by hand without error. So the deployed
`mcp-server` was a two-line shim: an `index.ts` that imported the bundle
by immutable commit sha from the orphan branch `deploy/mcp-server-bundle`
(`42a3c20`, bundle sha256 `29120c41…`), plus the real `deno.json`. The platform
bundler snapshots that file at deploy time; the running function never fetches
it. Deno resolves the bundle's bare specifiers (`zod`, the SDK, supabase-js)
through the import map like any local module.

To rebuild the bundle and check the sha before pointing a shim at it:

```bash
cd supabase/functions/mcp-server
deno bundle index.ts -o /tmp/index.js --platform deno --minify \
  --external=zod --external="@supabase/supabase-js" \
  --external="@sentry/deno" --external="@modelcontextprotocol/sdk/*"
sha256sum /tmp/index.js
```

Two things this path taught, both permanent:

- The next `supabase functions deploy mcp-server --no-verify-jwt` (by hand or
  from `deploy.yml`) replaces the shim with the source tree, and nothing else
  has to change. This is what happened on 2026-09-06, and nothing had to be
  undone. While a shim IS deployed, `get_edge_function` cannot byte-diff it
  against the repo, so verify by the bundle sha and the `/health` endpoint
  instead — `entrypoint_path` in `list_edge_functions` is the quickest way to
  tell the two states apart: a shim's is bare `index.ts`, a source deploy's is
  the full repo path.
- The tool carries source as a JSON string, and a backslash-u escape inside a
  regex literal arrived as the raw control character, which is an unterminated
  regex and a failed bundle. `push-alerts` now spells its label guard as code
  points for that reason. Avoid `\u` escapes in anything that has to go through
  this door; a regex with `\s` or `\d` is fine.

## Prompt delivery (the sweep)

Rest alerts and long-dated prompts share a table and use opposite mechanisms.

**Rest alerts** go through `POST /schedule`, which holds the edge worker open
until the alert fires. That works because a rest is two to five minutes, and the
function refuses anything longer rather than promising what the platform will
kill.

**Prompts** (morning panel, weekly OSTRC, next-morning pain) cannot use that:
07:30 tomorrow outlives any worker. They are split in two:

- `POST /arm` writes the row and returns 202. The PWA calls it via `armPrompt()`.
- `POST /sweep` sends whatever is due, driven by **pg_cron** (migration
  `20260907060000`).

### What the migration does, and what it cannot do

It installs `pg_cron` and `pg_net` (both available on this project, neither
previously installed), creates `run_alert_sweep()`, and schedules it every five
minutes as the job `alert-sweep`.

It deliberately does NOT contain the credentials. Those go in **Vault**, read at
run time, because a secret in a committed migration is a secret in a public
repository. Two rows, set once. The project URL is not a secret:

```sql
select vault.create_secret('https://<project-ref>.supabase.co', 'project_url');
```

The sweep secret is never typed, pasted into SQL or passed as an argument
(audit D-11, the same pattern as `scripts/owner-setup.sh` step 6). A literal in
SQL text can persist in `pg_stat_statements`, the SQL editor's history and a
server log line that quotes a failing statement; an argument is visible in the
process list and shell history. So Postgres generates the value in the
statement that stores it in Vault and returns it once; the shell keeps it in a
variable and pipes it to the function secret on stdin. Nothing prints it. Run
it in bash or zsh after `supabase login`; it is safe to re-run, and a re-run
replaces both halves together:

```bash
PROJECT_REF=<project-ref>
out=$(supabase db query --remote="$PROJECT_REF" --yes --file /dev/stdin 2>&1 <<'SQL'
with s as (select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '') as v),
upd as (select vault.update_secret(x.id, s.v) from vault.secrets x, s where x.name = 'sweep_secret'),
ins as (select vault.create_secret(s.v, 'sweep_secret', 'Shared secret for the push-alerts /sweep call') from s
         where not exists (select 1 from vault.secrets where name = 'sweep_secret'))
select 'V:' || s.v || ':' || (select count(*) from upd) || ':' || (select count(*) from ins) as r from s;
SQL
)
value=$(printf '%s' "$out" | grep -oE 'V:[0-9a-f]{64}:(1:0|0:1)' | head -n 1 | cut -c3-66)
if [[ $value =~ ^[0-9a-f]{64}$ ]] &&
  printf 'SWEEP_SECRET=%s\n' "$value" |
    supabase secrets set --remote="$PROJECT_REF" --yes --env-file /dev/stdin >/dev/null 2>&1; then
  echo "sweep_secret and SWEEP_SECRET set to the same new value"
else
  # The SQL holds no secret; any long hex run in the output is masked.
  echo "Not set; run it again. $(printf '%s' "$out" | sed -E 's/[0-9a-f]{32,}/<withheld>/g' | head -c 300)" >&2
fi
out="" value=""
```

Then deploy (or redeploy) the function:

```bash
supabase functions deploy push-alerts --no-verify-jwt
```

Until both Vault rows exist, `run_alert_sweep()` does nothing and raises a
notice each tick. That is on purpose: the alternative is firing an
unauthenticated request every five minutes forever and collecting 401s nobody
reads.

### Checking it

```sql
-- the job exists and when it last ran
select jobname, schedule, active from cron.job where jobname = 'alert-sweep';
select status, return_message, start_time
  from cron.job_run_details
 where jobid = (select jobid from cron.job where jobname = 'alert-sweep')
 order by start_time desc limit 5;

-- what pg_net got back (async: the response lands here, not in the cron result)
select status_code, content from net._http_response order by created desc limit 5;

-- alerts that were armed but never sent
select kind, fire_at, sent_at, error from rest_alerts
 where sent_at is null and cancelled_at is null order by fire_at;
```

The gateway fix (INFRA-1, EDGE-1) is in code and in the deploy workflow, so
nothing is blocking the sweep except these manual steps. Turning it on is still
yours: create the `project_url` row, run the snippet above (it makes
`sweep_secret` and `SWEEP_SECRET` with the same value), then read
`net._http_response` after a tick and expect a 200 with `sent`, `stale` and
`failed` counts. Until you have seen that, the sweep is unproven.

### Is the sweep alive?

There is no pager. If prompts stop arriving while the app is closed, run
the queries above. A missing Vault row (`project_url` or `sweep_secret`)
means `run_alert_sweep()` does nothing and raises a notice each tick —
that is success-with-no-work, not a 401 storm. Rest alerts are a different
path (`POST /schedule`) and are unaffected. In-app prompts on foreground
keep working even if the cron is gone.

A healthy tick returns 200 with a JSON body counting `sent`, `stale` and
`failed`. A 401 means the Vault `sweep_secret` and the function's
`SWEEP_SECRET` do not match. A 503 means `SWEEP_SECRET` is unset on the
function.

### Two behaviours to know

- **Idempotent.** `sent_at` is stamped on send and the query only takes rows
  where it is null, so a double-firing or late scheduler costs nothing.
- **Six-hour grace window.** An alert whose moment passed longer ago than that
  is stamped stale and not sent, because asking about this morning at 3pm is
  worse than not asking. A sweep that stops for a day therefore drops that
  day's prompts rather than delivering a pile at once.

Five minutes rather than every minute: the prompts are daily and weekly, so the
latency is invisible and it is a twelfth of the wake-ups.

### If the cron is ever removed

Nothing breaks. Armed prompts sit unsent, and the PWA still asks in-app on
foreground, because `duePrompts()` in `pwa/src/lib/prompts.ts` is pure and knows
nothing about push. The only thing lost is being asked while the app is CLOSED.

## Endurance sync changed (supabase/functions/endurance-sync/)

The source is the Garmin Personal API (E-B, ST-96). intervals.icu and Strava
are retired; their rows stay readable but nothing pulls them.

```bash
supabase functions deploy endurance-sync --no-verify-jwt
```

`--no-verify-jwt` for the same reason as push-alerts (`supabase/config.toml`
says so too): the hourly pg_cron `/sweep` has no Supabase JWT and authenticates
with `x-sweep-secret`. `/poll`, `/backfill`, `/upload` and `/plan-files` call
`auth.getUser` themselves, so they still refuse a request with no session.

One function secret, the sweep's shared secret. The function refuses `/sweep`
with 503 while it is unset, so an unset secret never means "open".
`ENDURANCE_SWEEP_SECRET` and its Vault row are made together by
`scripts/owner-setup.sh --step 6` (below): Postgres generates the value, so it
is never typed, in SQL text or on a command line (audit D-11). By hand, run the
snippet under "Prompt delivery (the sweep)" with `endurance_sweep_secret` for
`sweep_secret` and `ENDURANCE_SWEEP_SECRET` for `SWEEP_SECRET`.

Two optional settings, the athlete's daily budget for `/upload`, `/plan-files`, `/poll` and
`/backfill` (ST-141, audit D-5). Each athlete's day is their own `app_tz`, so it
resets at their midnight:

- `ENDURANCE_SYNC_DAILY_REQUESTS`: requests a day across the four routes
  together. Default 200.
- `ENDURANCE_SYNC_DAILY_BYTES`: bytes a day that `/upload` and `/plan-files` may receive (the
  request body as sent, multipart framing included). Default 268435456
  (256 MiB, ten full-size 25 MiB uploads).

Unset or not a whole number means the default; `0` closes the routes for
everyone until it is raised. Each request is charged before its body is read,
and an upload's bytes before any parser runs; over either limit is **429**
with `Retry-After` (seconds to the athlete's midnight), and one upload larger
than a whole day's bytes is **413**. `/phone` (an iPhone registering to pull) is
charged like `/poll`. `/sweep` and `/mac` (the cron and the pull of the owner's
Mac or iPhone) are never charged. `/phone` needs migration `20261228000000`
pushed before the function. The counter is `endurance_sync_usage`
(migration `20261209110000`, service role only, five weeks kept), written only
by `charge_endurance_sync_budget`, so that migration must be pushed before the
function that calls it: without it every user route answers 503. Not secrets,
but set like one, and read at boot (so set first, then deploy):

```bash
supabase secrets set --remote="$PROJECT_REF" --yes ENDURANCE_SYNC_DAILY_REQUESTS=200 ENDURANCE_SYNC_DAILY_BYTES=268435456
```

To see who is near a limit, in the SQL editor (no client can read the table):
`select * from endurance_sync_usage order by day desc, bytes desc limit 20;`.
Raising a limit needs no migration and no counter reset.

GPS routes (ST-178): every import now derives the activity's route into
`activity_routes` (migration `20261209270000`). Push the migration before the
function. A function deployed first only logs `route: "failed"` per import and
imports everything else, because a route never fails an import. Once both are
live, backfill the activities already held, once, from the owner's Mac:
`scripts/garmin-mac/run.sh routes` (`scripts/garmin-mac/README.md`, step 6).
Read the failures each page reports: a failed activity does not stop its page,
so a run resumed from a later cursor skips it. After a resumed run, or once the
cause of a failure is fixed, run it again from the start; routes already
current are skipped without reading their files.
Run it again after a change to the derivation version or to
`user_config.route_privacy_radius_m`, and once after `20261227130000_ski_days.sql`:
ski days already held get their runs and lifts then, and no other route is read.
After `20261228110000_full_routes.sql` every route is made again: run it once more, or let the
iPhone do it (from the build of that day on, after a Garmin sync, five files at a time).

What the routes answer besides that (ST-43 to ST-46,
`docs/superpowers/archive/plans/2026-12-09-endurance-sync-hardening.md`), with no
setting to change:

- Any path but `/sweep`, `/poll`, `/backfill`, `/upload`, `/plan-files`,
  `/connection`, `/disconnect`, `/phone`, `/mac` and `/mac/file` is **404** (a POST to the function root used to run a poll).
- A `/poll` or `/backfill` body over 4 KiB is **413**; one that is not empty or
  a JSON object, a field `/poll` does not take, or a `/backfill` field other
  than `since` is **400**. A `since` outside 400 days back through tomorrow is
  **400**, not clamped; no `since` is still the 400-day default.
- One server run per athlete at a time: a `/poll` or `/backfill` while the
  athlete's last run started under 150 s ago is **429** with `Retry-After` and
  `result.status = "busy"`, and calls no one; the sweep skips that athlete for
  the hour.
- A run whose data landed but a status write failed is `partial`: **503**,
  retryable, `last_error` begins "Status bookkeeping failed" and
  `last_success_at` is not stamped. The next run repeats the bookkeeping and
  imports nothing twice.
- Each run's Garmin work has a deadline (120 s in all; activities 40 s,
  wellness 60 s, weight 15 s); a Garmin request it cuts off is a retryable
  error naming the deadline. The sweep runs four athletes at a time.
- A key Garmin rejects at the token exchange is marked in
  `last_result.credential_rejected`, and the hourly sweep stops asking with
  that same key (it records `sweep_skipped_at` each hour instead). Changing
  the key resumes the sweep; `/poll`, `/backfill` and the Mac pull always try.

Three Vault rows. Never in a migration, config file or chat:

- `endurance_sweep_secret`: the same value as `ENDURANCE_SWEEP_SECRET`, made
  with it as above. `run_endurance_sweep()` sends it.
- `project_url`: already there if the alert sweep is set up
  (`https://<ref>.supabase.co`).
- `garmin_personal_api_key`: the owner's Personal API key, placed by the owner.
  Read server-side only, by `integration_vault_secret()`, never logged. It lasts
  a year; `v_integration_health.key_expires_soon` warns 30 days ahead.

While either of the first two is missing, the cron job runs and does nothing
(a notice, no request).

The connection row. Nothing pulls for a user until it exists; it names the
Vault secret, never holds the key:

```sql
insert into integration_credentials (user_id, provider, secret_enc, enabled, key_expires_at)
values ('<user uuid>', 'garmin',
        encrypt_integration_secret('{"vault_secret": "garmin_personal_api_key"}'),
        true, '<key expiry, ISO date>')
on conflict (user_id, provider) do update
  set secret_enc = excluded.secret_enc, enabled = true, key_expires_at = excluded.key_expires_at;
```

Smoke test after deploying, with a session JWT for a user who has NO Garmin
row:

```bash
curl -X POST "$FUNCTIONS_URL/endurance-sync/poll" -H "Authorization: Bearer <jwt>"
```

It must come back **200** with a not-connected note ("Garmin is not connected
for this account. Uploading a FIT file still works."), not an error. A 4xx or
5xx means the endurance layer has started being a dependency of an app that
must work without it.

Then for the connected user: run the same call with their JWT, or wait for
minute 17, and read `select * from v_integration_health` as that user.
`failing` false and a recent `last_success_at` is a working pull;
`last_error` says what Garmin answered otherwise. A first run fetches 30 days
of wellness; a `/backfill` with an older `since` continues the older wellness
range 30 days per hourly run (`integration_status.wellness_backfill_next`).
After the first backfill of an account (this route or the Mac's
`run.sh backfill`), run `analyze public.activities, public.activity_laps,
public.activity_streams, public.wellness_daily;` so the planner is not left
without statistics on a bulk load (`scripts/garmin-mac/README.md`, step 4; ST-139).

One command does the secret, `project_url` and the connection row below, then
verifies and reports `last_success_at` / `last_error` (names and flags only, no
secret value is printed; needs `supabase login`; safe to re-run, `--rotate`
replaces the sweep secret):

```bash
scripts/owner-setup.sh --step 6
```

## Coach changed (supabase/functions/coach/)

```bash
supabase functions deploy coach
```

No `--no-verify-jwt` here, and that asymmetry is the point: the coach
authenticates the caller with their Supabase session, so the gateway SHOULD
demand a JWT. Only `mcp-server` opts out, because it does its own bearer check
for a client that has no session.

Deploy it after `mcp-server` whenever a round changed both. The coach reaches
the MCP server over the network like any other client, so a coach that knows
about a tool the deployed server does not have gets a tool-not-found mid-turn.
The other order is merely a tool nobody calls yet.

A change to the SYSTEM PROMPT (`prompt.ts`) is a deploy too. It is bundled
into the function, not read from anywhere at runtime, so editing it and
pushing to main changes nothing a lifter talks to.

Secrets it reads, all optional except the first: `ANTHROPIC_API_KEY`,
`COACH_ALLOWED_USERS` (unset returns 503; production MUST set this secret to the
intended user UUIDs). Setting it has no append: it is the whole list every
time. Do not log the value. `COACH_LOG_CONTENT` (`off` stops
storing conversation text), `COACH_MEMORY_EXTRACT` (`off` stops the post-turn
memory pass), `SENTRY_DSN`.

The post-turn memory pass reads `coach_usage.kind`, so `20260906050000` has to
be pushed FIRST. Quota is reserved up front via `reserve_coach_turn` (a
placeholder row per client `turn_id`); the model runs only after that succeeds,
and `record()` updates the placeholder in a `finally`. Without that migration
and RPC, reservation fails and every turn answers 503.

If the round changed `COACH_ALLOWED_USERS`, `COACH_LOG_CONTENT`,
`COACH_MEMORY_EXTRACT`, `SENTRY_DSN` or the API key, set the secret first and
then deploy — secrets are read at
boot, so a running function keeps the old value until it is replaced. Setting
the allowlist has no append: it is the whole list every time
([setup.md](setup.md#who-can-sign-up-and-who-gets-the-coach)).

## Rest alerts changed (supabase/functions/push-alerts/)

```bash
supabase functions deploy push-alerts
```

`verify_jwt` stays ON, exactly like the coach: the caller is the PWA with a
Supabase session. Push the migration (`20260905050000_push_alerts.sql`) FIRST;
the function reads three tables that did not exist before it.

There is no secret to set. The VAPID key pair is generated by the function on
first use and stored in `push_config` (RLS on, no policies, service role
only). Never delete or regenerate that row while subscriptions exist: every
phone's subscription is bound to the public half, and a new pair means every
device has to turn the row off and on again in Settings.

Two optional secrets. `PUSH_WALL_CLOCK_SECONDS` is the platform's wall-clock
limit for one edge worker: 400 on paid plans, which is the default when unset,
150 on the Free plan. The function refuses (422) any alert it could not hold
until the deadline. **A Free project must set it to 150**, also after a
downgrade: otherwise it accepts rests over about two minutes whose worker is
killed before the alert goes out. The limit is
per WORKER and workers are reused, so the usable window is shorter still on a
worker that has just slept through a rest; `rest_alert_refused` log lines carry
`left_s` and `worker_age_s` so you can see that happening. `PUSH_VAPID_SUBJECT`
is the contact URI RFC 8292 puts in every push token; it defaults to the app's
own Pages URL and only needs setting for a different deployment.

Smoke test: Settings → "Alert me when the app is closed" → ON, then log a set
with a 60 s rest and lock the phone. The function logs `rest_alert_scheduled`
and, a minute later, `rest_alert_sent` — or `rest_alert_skipped` if another
set was logged first, which is the cancel path working.

## PWA changed (pwa/)

Nothing to run. Push to main → the `deploy` GitHub Action publishes to
GitHub Pages. The installed app does NOT reload itself: `registerType` is
"prompt", so main.tsx applies a waiting worker only when no session is open
and otherwise defers to the next time the app is hidden — a mid-set reload
would take the staged reps and any half-typed note. Expect a lifter to get
the new build at their next visit, not within seconds of the push. Device
data survives updates (IndexedDB is untouched).

## Automating the Supabase half

`deploy.yml` can push migrations and deploy all four edge functions itself, in
front of the Pages publish, so the client can never ship ahead of its schema.
It requires the three Supabase settings below. A push touching `supabase/` or
`pwa/` runs the Supabase job; missing settings fail that job and block Pages.
A PWA-only push re-runs `db push` and function deployment, so a failed earlier
schema deploy cannot be skipped. The PWA build also requires its two runtime
variables. This describes the checked-in workflow, not a fresh readback of
the repository's current Actions settings.

| Setting                 | Kind     | Where it comes from                                                                                                                    |
| ----------------------- | -------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `SUPABASE_ACCESS_TOKEN` | secret   | Supabase dashboard → Account → Access Tokens. Scope it to this one project if the dashboard offers it.                                 |
| `SUPABASE_DB_PASSWORD`  | secret   | The database password from project creation (Settings → Database). `db push` needs it; the access token alone does not reach Postgres. |
| `SUPABASE_PROJECT_REF`  | variable | The project ref. Public deployment identifier, not a credential. |
| `VITE_SUPABASE_URL` | variable | The project's public API URL. `scripts/check-pwa-env.mjs` checks it before the PWA build. |
| `VITE_SUPABASE_ANON_KEY` | variable | The public client key. RLS authorizes access; this key is included in the client bundle. |

Add them under Settings → Secrets and variables → Actions. The next push that
touches `supabase/` runs the backend checks, then `supabase db push`, then
deploys `mcp-server`
(`--no-verify-jwt`), `coach`, `push-alerts` and `endurance-sync`, and only
after all of them does the Pages job start when PWA files changed. A push
touching only `supabase/` deploys the schema
and functions and does NOT republish the client, so nobody's phone offers an
update for a build that did not change.

After merge, migrations reach production without another human gate. This
workflow runs `validate-db` and the other backend checks before its own
`db push` (ST-66), but the Supabase GitHub integration applies migrations on
merge without them (see "Which path applies a migration" above). So operators
must still review each migration's data changes, locks and rollback path, and
run `node scripts/validate-db.mjs` locally before merge (PGlite replays the
migration chain); `ci.yml` does not gate the merge.
Append-only migration files preserve history; they can still contain
destructive SQL. `db push` applies only pending migrations, so re-running an
already applied chain does not reapply those files. Schema-first publishing
reduces the risk of a new client reaching an old schema, but a successful
deploy does not prove a migration preserved all data or that a phone updated.

The exercise seeds stay by hand on purpose. They rewrite hundreds of rows in a
shared table, and "the seed changed" is a decision to re-seed, not a side
effect of merging.

## Adding or removing a person

```bash
node scripts/issue-mcp-token.mjs --user <uuid> --label "Who · which client"
```

Prints the token once plus the SQL to activate it. Full runbook, including
what is shared between users and what is not, in
[setup.md](setup.md#adding-another-user). Revoking is one statement:

```sql
update mcp_tokens set revoked_at = now() where label = '<that label>';
```

## Post-deploy smoke test (2 min)

0. The deploy log's `receipt` line has `served_sha` equal to `sha`. The
   workflow already fails otherwise; this is where to read it.
1. `curl https://<PROJECT_REF>.supabase.co/functions/v1/mcp-server/health`
   — HTTP **200** and `{"status":"ok",...}` only when the function's
   `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are set and the token store
   (`mcp_tokens`) is reachable; otherwise **503** with `"status":"unavailable"`.
   No credential on the request.
2. Open the PWA, pull up Today — the week should load.
3. Ask Claude (MCP) to `search_exercises` for "pendulum" — curated rows
   should appear after a seed deploy.
4. After a migration touching views: load History for a lift with data.
5. After a migration touching auth or ownership: confirm each person still
   sees their own log and none of anyone else's.

## Version D branch-local evidence

See the [2026-10-01 local verification report](superpowers/archive/plans/2026-10-01-version-d-local-verification.md) for the codex branch's own evidence (`codex/version-d-light-plan` at `125d203`, 1,178 tests). It is not evidence for the integrated branch and says so in its header. This implementation run has no served SHA or deployment receipt.

The integrated branch (`feat/version-d`) DOES change the database: two new migrations (below). It does not change the IndexedDB version (`openDB(dbName, 1)`, stores `outbox` and `kv`, unchanged); new outbox fields are additive. Keep device storage during rollback. Its correction relationship witness remains in the outbox outside visible counts and replay. Older code can replay the void idempotently then delete the witness; after KV clearing, that can lose the relation and make the replacement look like an ordinary Synced set. The local evidence report records this limit and storage cost.

## Version D release (`feat/version-d`)

Status: DEPLOYED 2026-10-01 at `5a6f97c` (`deploy.yml` run 36938114881:
migrations, edge functions and Pages all succeeded). The Phase 2 browser gate
(3) and the phone verification (4) below are still NOT RUN. Work added to
`feat/version-d` after `5a6f97c` (human-precision load display) ships in a
follow-up deploy.

The former OPEN decision is RESOLVED: the owner chose to deploy and repair the
phone's failed writes on the phone (step 6), not to waive them. The two
documents that disagreed ("release waives recovery" in
`docs/superpowers/archive/plans/2026-09-30-version-d-execution.md` and the Version D
spec, versus "do not deploy without reviewing the queue" in
`docs/superpowers/archive/plans/2026-09-30-load-sync-recovery.md`) are both superseded
by that choice.

### 1. Migrations, in order

`supabase db push` applies, after `20260924200000`:

1. `20261001000000_exercise_prefs.sql`: the `exercise_prefs` table, its
   last-write-wins trigger and owner RLS (insert and update also require the
   exercise to be visible to the caller). No function change depends on it.
2. `20261001010000_goals_visible_exercise.sql`: replaces `goals_insert` and
   `goals_update` with the same visible-exercise check. A new file; the
   original goals policies in `20260825120002` are untouched. Existing goal
   rows are untouched.

Applied migrations are never edited or rolled back. Confirm the push listed
exactly these two; `node scripts/validate-db.mjs` runs both against the real
chain locally (including the refused cross-user cases).

### 2. `deploy.yml` order

Unchanged and relied on: `supabase db push` (migrations), then the four
functions in this order (`mcp-server`, `coach`, `push-alerts`,
`endurance-sync`), then Pages. The PWA must never ship before the migrations.
Only `mcp-server` has code changes on this branch (the byte-identical
`lib/setLoad.ts`, `lib/prescriptions.ts`, `tools/manage_exercises.ts`,
`tools/repeat_planned_workout.ts`); it must be redeployed. The three deploy
settings (`SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD`, `SUPABASE_PROJECT_REF`)
must exist or any `supabase/` push fails at the gate and Pages does not
publish. Receipt: `served_sha` equals `sha`; `/mcp-server/health` ok.

### 3. Phase 2 browser gate (NOT RUN)

Required by the Version D spec and the active roadmap before a release. It
needs Docker and a local Supabase stack, neither available in the sessions
that built this branch, so it has never run; the selectors were updated for
the new Session screen and are untested. From the repo root: `supabase start`,
`supabase db reset`; put the local URL and anon key in the ignored
`pwa/.env.e2e.local` and the local service role key in
`pwa/.env.e2e.admin.local`; then from `pwa/`: `npm ci`,
`npx playwright install chromium`, `npm run test:e2e:phase2`. The runner
prints `NOT RUN` and exits 3 if it cannot run, so a skipped gate cannot look
like a pass. Hosted URLs are refused. Record the result here.

### 3b. Live load-sync gate (pre-release, not CI)

Drives the demo in real Chromium in lb and kg, records every write the app
queues, and replays them into PGlite with the full migration chain. Needs
Chromium (`npx playwright install chromium` under `pwa/`), so it is not in CI.
From the repo root, after `npm --prefix pwa ci && npm --prefix scripts ci`:
`node pwa/e2e/live-load-sync.mjs --label release --out /tmp/live-e2e` (about
12 minutes). It must exit 0 with no `--allow` flags: 0 rejected writes, 0
invariant violations, 0 gating mismatches. `authored-drift` and `log-refused`
rows are informational. Last run on `fix/display-precision`: 182 writes
captured, 182/182 accepted, 0 gating mismatches. See
`docs/live-load-sync-e2e.md`.

### 4. Phone verification (NOT RUN)

On the real installed iPhone, new data only, recorded here with the served SHA:

- Offline logging: airplane mode, log sets (and a correction), confirm each
  says "On this phone", reconnect, confirm they move to Saved.
- Update and reconnect: the update prompt appears and applies; foreground and
  background the app mid-workout; the dock, rest clock and queue survive.
- Exact-UUID readback: after reconnect, read the new sets and any void back
  from the server by UUID and compare with the phone's queue count. A count
  alone does not establish identity. A set is Saved only on its exact UUID.
- Also confirm: a base weight set on one device appears on a second; dark theme
  without a flash while the manifest stays light; the Train finished-session
  line says "N sets confirmed on the server" only after readback.
- Rollback path recorded: revert the `gh-pages` commit; keep the exported queue
  and the original IndexedDB rows; never clear phone storage.

### 5. Local gate (done before this release, for the record)

Run from a clean checkout, all must pass: `npm run typecheck`, `npm test --
--run` (twice, to catch flakes) and `npm run build` in `pwa/`;
`node scripts/build-exercise-seed.mjs && node scripts/validate-db.mjs &&
node scripts/check-selects.mjs && node scripts/check-release-ledger.mjs`; the
`node --test` list in `ci.yml`; `npx deno check index.ts && npx deno test
--allow-env --allow-net` in each function that has tests.

### 6. The phone's 10 failed writes (recovery)

The affected iPhone's Unsynced Writes screen shows 10 failed writes, all
queued by one owner in one session: 7 set inserts refused by the authored-load
trigger (`load_kg must match entered_load, entered_unit, and load_entry`), plus
2 voids and 1 note refused by row-level security because their parent sets
never landed. The split-squat and calf-raise voids each target an earlier copy
in a correction pair, so a successful recovery leaves 5 of the 7 sets live.
A read-only server check (export SHA-256 `2dcec370efabc5530a82cc39890e65496c30b5ebbd960a587121bcc309d1d421`)
found none of the 7 set UUIDs, 2 voids or the note on the server. Post-replay
queue count and server readback by UUID are NOT RUN.

Batch-repair procedure (commit `2939f91`, typed-weight restoration on
`fix/queue-repair-typed`; Outbox sheet), on the phone, before or right after the
new build installs. The lifter confirmed they typed pounds, and the repair now
restores those typed weights instead of marking them unknown:

1. Open Unsynced Writes. Do not clear storage, sign out or reinstall.
2. Export the queue and save the file (the repair stays locked until a current
   export is saved and the review box is ticked; the file does not need to be
   sent to anyone).
3. Review the list. Each set now reads like "Barbell Squat · set 6: 145 lb (was
   saved as 65.8 kg) · 65.77 kg total". Check each weight is what you typed
   (expected: 145, 75 twice, 100, 115 three times lb), tick the saved-export
   box, and choose "Repair all N sets and retry". It validates every row and
   the owner against the export and changes all or none. The typed weight is
   solved from the kept total (a number on the 0.5 lb or 0.25 kg grid whose
   trigger formula gives exactly that total); `load_kg`, UUID, owner, time,
   index, reps, RPE and rest never change. If no typed weight reproduces a
   total, that set falls back to "weight unknown" with the total kept. Each
   rewritten payload also passes the admission gate; a row the database would
   refuse again leaves the whole batch untouched.
4. Wait for the sets to sync. Only then use Retry failed for the linked voids
   and the note (they stay parked while their parent set is in the queue;
   retrying them earlier gets the same refusal).
5. Expected outcome: 5 live sets (squat set 6; split squat set 3 at RPE 8; leg
   curl set 5; calf set 2 with its note; calf set 3 at RPE 9) and an empty
   queue. Then read all 7 set UUIDs, the 2 voids and the note back from the
   server by UUID and record the phone's queue count here.

Rehearsal (run it before touching the phone; needs `npm --prefix scripts ci`
and `node scripts/build-exercise-seed.mjs`). It boots the full migration chain
in PGlite, recreates the owner, exercises, prescriptions and the ended session,
runs the same repair function the app uses on the export, replays it as the
owner in outbox order (sets, then voids and notes behind their parents) and
asserts: all 10 accepted, exactly 5 live sets, each restored set `lb` with
145/75/100/115 and `load_kg` unchanged, voided originals hidden, and a second
full replay a no-op. The real export is never committed; give the script its
path and keep the report outside the repo:

```bash
node scripts/rehearse-queue-repair.mjs /path/to/phone-export.json | tee /tmp/rehearsal-report.txt
```

CI runs the same script on the anonymized fixture
`scripts/fixtures/phone-queue-anonymized.json` (`scripts/rehearse-queue-repair.test.mjs`).
Run against the real export on 2026-10-01: PASS, 7 of 7 assertions. That proves
the procedure on the schema, not the phone: the phone repair and the production
readback remain NOT RUN.

Status, 2026-10-01: the owner ran the repair on the phone after the `5a6f97c`
deploy and reports the sets repaired. NOT yet confirmed: the server readback by
set UUID (`v_live_sets` for that session; expect 5 live rows with
`entered_unit` 'lb' at 145, 75, 100 and 115) and the phone's post-repair queue
count. Treat the phone data as repaired-by-report until that readback is run.

## Backups and the restore drill

The database is the only copy of each lifter's training record. There are
three layers, each for a different failure:

| Layer | Protects against | Where |
| --- | --- | --- |
| Supabase's own backups (and PITR, if on) | a bad migration or a bad write, with the project still there | the dashboard: Database > Backups |
| An independent encrypted copy, daily | losing the project or the account | `scripts/backup/` on the Mac mini |
| A personal export, per lifter | a lifter wanting their own data, or leaving | `scripts/export/personal-export.mjs` |

### Owner TODO (ST-189, owner half)

These need the dashboard or the owner's hardware. Fill in each line and delete
the TODO.

- [ ] **Supabase backup schedule and retention.** The organization is on Pro
  (2026-12-25), whose daily backups reach back 7 days. TODO: see one listed
  under Dashboard > Database > Backups. They hold no Storage objects, so the
  raw activity files are only in the independent copy.
- [ ] **Point-in-time recovery.** A paid add-on, about $100 a month for 7
  days, outside the spend cap. TODO: on / off. If off, a platform restore
  loses up to a day of writes. Phones still hold queued writes that have not
  synced; the independent copy is a day old at worst.
- [ ] **Where the independent copy lives** (`BACKUP_DEST`). TODO: ____. It
  must be outside the Supabase account. The copy is encrypted, so the
  location only needs to be durable and private.
- [ ] **age identities.** Make the primary and recovery identities
  (`scripts/backup/README.md`, "Keys: age"), store them in the password
  manager, and print the recovery one. Put only the public keys on the Mac
  mini.
- [ ] **Vault values.** Keep `integration_encryption_key` in the password
  manager. A backup cannot carry Vault (below), and without that value the
  restored `integration_credentials` stay encrypted. Every endurance source
  would then need reconnecting.
- [ ] **Install the schedule** on the Mac mini (`scripts/backup/README.md`,
  "Set up the Mac mini"), then run the first drill on a copy of production.

### The independent copy

`scripts/backup/backup.mjs` takes one complete, encrypted copy. It reads
only: roles, schema, every row, the Storage policies, the pg_cron jobs, and
every raw activity file. It also writes a manifest with each table's row
count as dumped. `run.sh` and `install.sh` schedule it daily at 03:41 on the
Mac mini.

What a copy holds and leaves out is in `scripts/backup/README.md`. In short:

- **In it:** auth accounts.
- **Out:** sessions, refresh tokens and Vault.
- **After a restore:** everyone signs in again, and the owner re-enters the
  Vault values.

### When to drill

A backup nobody has restored is not a backup. Run the drill:

- **monthly**, on the newest copy;
- **after any migration that changes the sync change log** (B-11, ST-164 /
  PR #86). A restore rewinds transaction ids, so `sync.rebase` must work on a
  restored copy. Once that function exists, the drill runs it and checks it;
  until then the drill notes the gap;
- **after any migration that changes** roles, grants or default privileges,
  pg_cron jobs, Storage policies or what lives in Vault;
- **after a Postgres major upgrade**, and after any change to
  `scripts/backup/`.

### Running the drill

On a machine with Docker and the Supabase CLI, with an age identity in a
0600 file that is deleted afterwards:

```bash
BACKUP_AGE_IDENTITY=/path/to/identity.key node scripts/backup/restore-drill.mjs --backup <BACKUP_DEST> --report /tmp/drill.json
```

It restores the newest complete copy into a new, empty local stack
(project `strength-tracker-drill`, ports 55320-55329), then checks:

- the counts against the manifest;
- the schema, grants, cron jobs and migration history against the source;
- the AGENTS.md invariants;
- `sync.rebase` on the restored copy, once that function exists (B-11);
- every view, RLS and a personal export, as a restored lifter;
- every raw file, byte for byte.

Exit 0 means all of it passed. Afterwards, record the date and the result
under "Drill log" below.

To drill without production data, seed the repo's local stack like
production and back that up:

```bash
supabase start && supabase db reset
```
```bash
node scripts/backup/seed-drill-source.mjs
```

Then run `backup.mjs` with the local stack's URL and key from
`supabase status`.

### Recorded drill, 2026-12-08 (local, seeded)

Run on the schema as of `main` 9d569a9 plus this change: 125 migrations.

| Item | Detail |
| --- | --- |
| Source | the repo's local stack, seeded by `seed-drill-source.mjs` (17.8 s): 12 users, 91,564 sets, 1,944 sessions, 1,460 activities, 42 raw files; 85 tables, 164,624 rows |
| Backup | 6.4 s: 38.6 MB of SQL, 6.8 MB once compressed and encrypted, plus 1.8 MB of files |
| Restore and check | 48.7 s, over half of it starting the stack |
| Tools | Postgres 17.11 tools from `public.ecr.aws/supabase/postgres:17.11.0.006`, Supabase CLI 2.122.1, age 1.1.1 |

The restore itself (one transaction, then ANALYZE) took 4.1 s.
`restore.mjs`, which runs the same code against a project, did it in 5.1 s.
A hosted restore adds network time; expect minutes, not hours, at this size.

```
restore drill: strength-backup-2026-12-08T18-08-05Z
  ok    encrypted files match COMPLETE (6)
  ok    the drill stack starts empty (no public tables, users or objects)
  ok    decrypted files match the manifest (5)
  ok    row counts match the dump (85 tables, 164,624 rows)
  ok    schema matches the source (2 schemas, 64 tables, 61 views, 175 functions, 147 policies, 42 triggers, 230 indexes, 532 constraints, 1 roles, 305 acls)
  ok    every source extension is installed
  ok    cron jobs restored (2: alert-sweep, endurance-sweep)
  ok    migration history restored (125, last 20261208130000)
  ok    every migration in the backup exists in this checkout
  ok    RLS is on for every public table
  ok    every public view is security_invoker
  ok    no public SECURITY DEFINER function is callable by anon or authenticated
  ok    every public function pins search_path
  ok    append-only: no update/delete policy on sets, set_voids, session_skips; no delete on sessions
  ok    only v_live_sets reads sets directly
  ok    every view answers as a restored lifter (61 views; slowest v_strength_gate_inputs 676 ms)
  ok    RLS: the lifter sees their own 28,778 sets and nobody else's sets or sessions
  ok    storage objects back byte for byte (42, 1,810,464 bytes)
  ok    export as 00000000-0000-4000-8000-00000000b001: 47 tables, 51,286 rows, 20 files, all theirs
  ok    export as 00000000-0000-4000-8000-00000000a001: 47 tables, 50,265 rows, 20 files, all theirs

  phase                                   seconds
  start a fresh stack                        26.1
  restore database                            3.5
  analyze (planner statistics)                0.6
  restore 42 storage objects                  0.9
  compare with the manifest                   3.3
  invariants                                  1.3
  every view as a restored lifter             4.9
  RLS as a restored lifter                    0.3
  storage objects read back                   0.2
  personal export through PostgREST           4.2
  stop the drill stack                        2.0
  total                                      48.7

  20 of 20 checks passed: OK
```

### What the drills found

Each item below broke a restore, or would have restored something unsafe.
The scripts now handle all of them. The plain `supabase db dump` procedure
has the first four problems.

1. **pg_cron jobs are lost.** pg_dump leaves out `cron.job`, because the
   extension lives in `pg_catalog`. The alert and endurance sweeps would
   silently stop. The copy now carries them as `cron.schedule` calls.
2. **The CLI's roles filter loses `grant app_mutator to postgres`.** Every
   `ALTER ... OWNER TO app_mutator` then fails, so the restore stops. The
   filter also keeps `GRANT SET ON PARAMETER ... TO supabase_realtime_admin`,
   which fails wherever Realtime is off. The roles filter now keeps the
   project's memberships and drops all grants to platform roles.
3. **A new project's default privileges re-open functions to `anon`.**
   pg_dump writes no `revoke ... from anon` for a function that never had
   the grant. So restored functions such as `export_catalogue` and
   `purge_expired_mcp_tokens` came back callable by `anon`, a security
   regression. The restore now revokes `postgres`'s default privileges first.
   It compares every owner and grant with the source (the `acls` line of the
   fingerprint).
4. **Storage policies are dropped.** They live on `storage.objects`, a
   platform schema the dump leaves out. Without
   `activity_files_owner_read`, no lifter could read their own files. The
   copy now carries them separately.
5. **No planner statistics.** pg_dump carries none. Straight after the
   restore, one view took over 60 s for a lifter with 29,000 sets, and timed
   out in `app_tz`. ANALYZE is now part of the restore; with it, the slowest
   view takes under 1 s.
6. **Owner changes need CREATE on the schema.** The restore grants it for
   the load and takes it back where the source did not have it.
7. **Storage file metadata comes back before the files.** `storage.objects`
   rows are in the data dump. A database-only restore therefore lists files
   that answer HTTP 500 until `restore.mjs --files-only` uploads them.

### Restoring for real

**Project still there:** use the platform first. Restore a daily backup, or
PITR if it is on, from the dashboard. That is the fastest path.

**Project or account lost:** restore from the independent copy into a new
project.

1. Create a project in the same region on Postgres 17 or newer. Leave it
   empty, and do not run migrations.
2. With an identity in a 0600 file:
   ```bash
   RESTORE_DB_URL='postgresql://...new project...' RESTORE_STORAGE_URL=https://<new-ref>.supabase.co RESTORE_STORAGE_KEY='<new secret key>' BACKUP_AGE_IDENTITY=/path/to/identity.key node scripts/backup/restore.mjs --backup <BACKUP_DEST> --confirm <new db host>
   ```
   It refuses a project that is not empty. It restores in one transaction,
   runs ANALYZE, uploads the files, and compares the counts with the manifest.
   Prefer typing the variables at a prompt, or using a 0600 env file, over
   leaving them in shell history.
3. **Vault:** run `vault.create_secret` for `project_url` (the new URL) and
   `integration_encryption_key` (the saved value). Make `sweep_secret` and the
   functions' `SWEEP_SECRET` with the snippet in "Prompt delivery" above (a new
   value, generated inside Postgres, never typed).
4. **Functions and secrets:** deploy every Edge Function to the new project
   and set its secrets ("MCP server changed", "Coach changed", and so on).
5. **Clients:** point the PWA build (`VITE_SUPABASE_URL`, anon key) and the
   MCP clients at the new URL. MCP tokens survive (their digests are
   restored); only the URL changes.
6. **Auth:** set the auth settings again. `scripts/push-auth-config.sh`
   applies SMTP, redirect URLs and sign-up off from `config.toml` ("Known
   snags"). Everyone then signs in again with an emailed code.
7. **Devices (B-11):** before the native apps reconnect, run
   `select sync.rebase('<which backup, when, why>');` as "Rollback" below
   says (once ST-164 / PR #86 has merged). Each device then re-pulls once.
   `restore.mjs` prints this step when the copy has a sync schema.
8. **Drill the new project's first backup** within a week.

### Drill log

| Date | Copy | Where | Result |
| --- | --- | --- | --- |
| 2026-12-08 | local seeded stack, 125 migrations | cloud session (ST-189) | 20 of 20, 48.7 s (above) |

### A lifter's own export

`scripts/export/personal-export.mjs` exports one lifter's data. It covers the
47 tables `export_catalogue()` lists, plus their raw activity files, as JSON
with a manifest. It runs as that lifter: an emailed sign-in code, or their
own access token. RLS and the Storage policy decide what comes back, and both
the CLI and the server refuse the service role. The owner can run it for a
lifter who asks; the in-app button is ST-91.

```bash
STRENGTH_SUPABASE_URL=https://<ref>.supabase.co STRENGTH_SUPABASE_ANON_KEY=<anon key> node scripts/export/personal-export.mjs --email <their address> --out ./export-<name> --zip
```

`scripts/export/check-isolation-local.mjs` proves on a local stack that one
lifter's export holds none of another's rows. A new table with a `user_id`
must be added to `export_catalogue()` (a migration) or to the test's
`EXCLUDED` list with a reason; `personal-export.test.mjs` fails until it is.

## Rollback

- **PWA:** revert the `gh-pages` commit, or revert the `main` commit that
  triggered Pages and re-run `deploy`. Device IndexedDB is untouched either
  way.
- **Migrations:** do not roll back. Add a new numbered migration. Applied
  migrations are append-only; a database undo is not a release lever this
  project has.
- **After any database restore** (a Supabase backup, point-in-time recovery,
  or a dump loaded into a new or the same project), first bring the restored
  database up to the deployed schema: a backup taken before a migration
  shipped lacks it, and one taken before native sync (`20261208010000`) has
  neither `sync.rebase` nor `public.sync_pull`. `supabase migration list
  --linked` shows the gap; `supabase db push --remote --yes` from the deployed
  SHA closes it. Then, before the native apps reconnect, run:

  ```sql
  select sync.rebase('restored <which backup> to <when>, <why>');
  ```

  Transaction ids rewind or restart in a restore, and a native device's sync
  watermark would then skip every new write without an error. `sync.rebase`
  rebuilds the sync change log in the restored database's ids and starts a new
  sync epoch, so each device re-pulls once
  (`docs/superpowers/specs/2026-12-08-sync-pull-contract.md` §6, §9).
- **Functions:** `supabase functions deploy <name>` from the previous
  known-good SHA (`mcp-server`, `coach`, `push-alerts`, `endurance-sync`).
  `mcp-server` stays `--no-verify-jwt`.
- **A bad mutation (ST-88), server-side kill switch.** While the direct table
  grants still exist (before M5 revokes them), deleting a mutation's
  `mutation_versions` row turns it off for every client at once, with no
  deploy and no app update:

  ```sql
  delete from public.mutation_versions where name = 'log_set';  -- the broken one
  ```

  The dispatcher then answers that name `unsupported/unknown_mutation`, never
  ledgered, and the PWA's transport falls back to the direct write for it
  (reported once per page load as "mutation fell back to a direct write").
  What happens to the writes already queued:
  - **Pending** items go direct on the next flush.
  - **Dead and retryable** items (OutboxSheet offers Retry): a server fault
    (class 42 except 42501, 0A, 38, 39, 2F, P0 except P0001/P0002) is
    answered `retry` and never ledgered, so these are dead and 'unknown'; a
    missing grant (a 42501 that no RLS policy and no RAISE of ours produced,
    ST-150) is answered `retry/42501`, also never ledgered, and is 'blocked';
    `parent_missing` and `mutation_id_reused` are 'blocked'. The lifter taps
    Retry (or opens the app with the queue visible and taps it there):
    `retryDead` re-queues them under a fresh mutation id and they go direct.
  - **Dead and rejected** items (a ledgered 22/23 or named refusal) are
    a judgement on the row and are not offered Retry, by design. (A ledgered
    42501, an RLS or RAISEd refusal, is 'blocked' and is offered Retry,
    which sends it under a fresh id and gets the same verdict unless the
    caller's access changed.) If the
    broken function refused rows it should have accepted, those rows stay
    dead and exportable on the device (OutboxSheet export); they are not
    lost, but recovering them is a manual replay from the export.

  The native apps have no fallback: their writes of that name are HELD on the
  device (queue sheet: "Waiting"), never dead and never sent direct, and are
  asked again under the same id on launch, on foreground and on a capped
  backoff, so they land by themselves once the row is back
  (`docs/rules/offline.md`, "unsupported: the PWA falls back, native holds").

  Put the row back with a new migration (or the same `insert` by hand) once
  the fixed function is deployed. The kill switch stops working at M5, when
  the direct grants go: from then a broken mutation needs a forward fix, and
  its writes wait in the queue as retryable server faults until it lands.
  Per device or per build instead: localStorage `strength-log.mutations =
  off`, or build with `VITE_PWA_MUTATIONS=off`.

## Known snags (learned the hard way)

- A commit is not a deploy, and the two halves go out separately UNLESS the
  three settings in "Automating the Supabase half" exist. Without them, a
  `pwa/`-only push still publishes Pages, but any push that touches
  `supabase/` fails the workflow and Pages does not publish for that run —
  migrations and functions still need `supabase db push` and each
  `supabase functions deploy` by hand until the settings exist. Each function
  is its own deploy. Shipping PWA code that reads or writes a column whose
  migration has not been pushed yet fails every such read or write until
  someone runs it — that has happened once already, with
  `prescriptions.set_type`. Push the migration FIRST, then the code that
  depends on it: the schema tolerates a column nothing writes, the app does
  not tolerate a column that is not there. With the settings in place the
  workflow enforces that order for you, which is the whole reason it exists.

- `alter database ... set` for custom GUCs is superuser-only on managed
  Postgres, so timezones live in tables instead:

  ```sql
  -- the deployment-wide default (everyone in one house)
  update app_config set value = 'America/Los_Angeles' where key = 'tz';

  -- one person who differs from it
  insert into user_config (user_id, tz) values ('<uuid>', 'Europe/Berlin')
    on conflict (user_id) do update set tz = excluded.tz;
  ```

  The MCP server resolves the same `app_tz(user_id)` for its own "today" and
  caches the answer per user per edge isolate, so after changing either,
  redeploy `mcp-server` rather than wondering why a training max still lands
  on the wrong day.

- Custom auth email templates need custom SMTP (free tier can't). SMTP creds
  come from `.env.local` via `scripts/push-auth-config.sh`.
- Auth redirect origins must be allowlisted (dashboard → Auth → URL
  Configuration) or magic links fall back to the Site URL silently.
