# Acceptance kit (ST-76)

Branch: `feat/acceptance-kit`.

Proves the 212 `completed_code` items in the [issue register](../roadmaps/issue-register.md) against the deployed app and services, and records the results back into the register under the same canonical IDs. Forward plan M0 step 6; unblocks ST-3 to ST-6.

Each item is proven through one or more channels, chosen in [`scripts/acceptance/manifest.mjs`](../../scripts/acceptance/manifest.mjs):

| Channel | Who | How it is recorded |
| --- | --- | --- |
| `phone` | A person on the installed PWA with a test account | Tick the [checklist](2026-12-phone-checklist.md), then `record.mjs` |
| `receipt` | `scripts/acceptance/receipts.mjs` | `receipts.mjs --out`, then `record.mjs --receipts` |
| `operator` | Whoever runs the deployment (CI, Sentry, tunnel, docs, MCP readback) | Tick the checklist with the evidence in Result |
| `lab` | Needs fault injection or volume a person cannot produce by hand | Listed so it stays visible; pending until a lab rig exists |

An item is **accepted** only when every channel it needs has passed. One channel passing makes it **partial**; any channel's latest result failing makes it **failed**.

## 1. Phone pass

1. Regenerate if the register or manifest changed: `node scripts/acceptance/generate.mjs` (ticks and notes already in the file are kept).
2. Follow [the checklist](2026-12-phone-checklist.md) top to bottom: pass 1 is the data-integrity items, then the rest of a workout, then a planning session. The ST-113 and ST-114 diagnostics ride along with pass 1.
3. Tick what passed; write `fail <what you saw>` or `n/a <why>` after `Result:` otherwise.

## 2. Backend receipts

```bash
npm --prefix scripts ci
```

Code proof, no secrets (PGlite, the default; also what CI can run):

```bash
node scripts/acceptance/receipts.mjs
```

Against a local stack (`supabase start`), with a throwaway local user:

```bash
SUPABASE_ANON_KEY=<local anon key> node scripts/acceptance/receipts.mjs --target http --local-signup
```

Sign-up is off on every stack, local included (`supabase/config.toml`, #93), so `--local-signup` makes the user with the local admin API and deletes it afterwards. The admin key is the one `supabase status` reports for this repo's stack, refused unless it is on loopback. The script never reads one from the environment, and still refuses a privileged `SUPABASE_ANON_KEY` or `ACCEPTANCE_ACCESS_TOKEN`.

Against the deployment, read-only, as a TEST user (never a service-role key; the script refuses one):

```bash
SUPABASE_URL=https://<ref>.supabase.co SUPABASE_ANON_KEY=<anon key> ACCEPTANCE_ACCESS_TOKEN=<test user's access token> ACCEPTANCE_PWA_URL=<pwa url> ACCEPTANCE_EXPECT_SHA=<deployed sha> node scripts/acceptance/receipts.mjs --target http --remote --out docs/acceptance/receipts/<date>.json
```

Over HTTP every request is a read, or a call the server must refuse before doing anything. Response bodies are never printed. Write-path behaviour (constraints, triggers, grants) is proven on PGlite, inside rolled-back transactions. Only an HTTP receipt against a remote deployment is accepted by `record.mjs`; PGlite and local-stack receipts prove the code, not the deployment.

## 3. Record

```bash
node scripts/acceptance/record.mjs --by <name> --build <sha shown in Settings>
```

```bash
node scripts/acceptance/record.mjs --by <name> --receipts docs/acceptance/receipts/<date>.json
```

This appends `acceptance_events` to each item (append-only, de-duplicated, so re-running is safe), derives `acceptance_status`, `accepted_at`, `accepted_by` and `acceptance_receipt`, rewrites the Acceptance section of `issue-register.md`, and runs `validate-issue-register.mjs`. It never changes an item's `status` unless you pass `--reopen`, which reopens failed items under the same ID with a status-history entry, as the register's contract requires. Diagnostic results are printed for Linear and not written. `--dry-run` shows what would change.

## Tests

```bash
node --test scripts/acceptance/generate.test.mjs scripts/acceptance/record.test.mjs scripts/acceptance/receipts.test.mjs
```

```bash
node scripts/acceptance/generate.mjs --check
```

`receipts.test.mjs` also breaks each fact on purpose (a granted definer function, a dropped constraint, an update policy on `sets`) and requires the matching check to fail, so no check passes vacuously.

## Known limits

- No script seeds the test account's plan; the checklist's "Before you start" says what to build.
- Lab items (36 entries) stay pending: they need fault injection or more rows than a person can create.
- Receipts prove the server-side half of an item. Items that also need a phone or operator step stay partial until those pass.
