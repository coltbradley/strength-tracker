---
status: active
---

# CI and deploy workflow hygiene (ST-49 / BE-087, ST-50 / BE-089)

- **Branch:** `chore/ci-workflow-hygiene`, from `origin/main` at `d03bf05`.
- **Register:** BE-087 (INFRA-5, A-35) and BE-089 (INFRA-7, A-144) in
  `docs/roadmaps/issue-register.json`; both were `deferred` until the owner's
  go on 2026-12-09. Earlier plan text:
  `docs/superpowers/plans/2026-10-03-feedback-backend.md#be-087` and `#be-089`.
- **Files:** `.github/workflows/deploy.yml`, `.github/workflows/ci.yml`,
  `scripts/coach-eval/stack.test.mjs`, plus the docs that describe them
  (`docs/deploy.md`, the "Tests, by area" block in `AGENTS.md`,
  `scripts/coach-eval/README.md`), the register and its derived views, and
  an operator acceptance channel for each item in
  `scripts/acceptance/manifest.mjs` (`generate.test.mjs` requires one for
  every `completed_code` item).
- **Status stays `active`** until the first CI and deploy runs after merge
  have been watched (below); the workflows cannot be run locally.

## Scope

### BE-087: pinned actions, least-privilege token

Acceptance (register): the changes and Supabase jobs lack the unused
`contents: write`; dependency versions are pinned and intentional upgrades
verified.

1. Every `uses:` in both workflows is pinned to the full commit SHA its tag
   resolved to on 2026-12-09 (`gh api repos/<o>/<r>/commits/<tag>`), with the
   release in a trailing comment. These are the commits the runners already
   downloaded that day (job logs: "Download action repository … (SHA: …)"),
   so behaviour does not change.

   | Action | Was | Pinned to | Release |
   |---|---|---|---|
   | `actions/checkout` | `@v7` | `3d3c42e5aac5ba805825da76410c181273ba90b1` | v7.0.1 |
   | `actions/setup-node` | `@v6` | `249970729cb0ef3589644e2896645e5dc5ba9c38` | v6.5.0 |
   | `denoland/setup-deno` | `@v2` | `22d081ff2d3a40755e97629de92e3bcbfa7cf2ed` | v2.0.5 |
   | `supabase/setup-cli` | `@v3` | `689adcfb80d947100a1eab127289b97d1fb07b13` | v3.2.0 |
   | `peaceiris/actions-gh-pages` | `@v4` | `84c30a85c19949d7eee79c4ff27748b70285e453` | v4.1.0 |

2. The Supabase CLI stays `version: 3.5.0`, and every flag stays as it is.
3. Permissions. `deploy.yml`: the workflow-wide `contents: write` becomes
   `permissions: {}`; `changes` and `supabase` get `contents: read`; `pages`
   gets `contents: write` for the gh-pages push, which is exactly the token
   it had before (naming one scope sets the rest to none). `ci.yml` had no
   block (the repository default applied): `permissions: {}`, and
   `contents: read` per job.
4. How an upgrade is verified is written down in `docs/deploy.md`
   ("Pinned actions and tools"): SHA and comment change together in their own
   PR (Dependabot's monthly `github-actions` update, or by hand); check the
   SHA against the tag; actions `ci.yml` uses are exercised by the PR's CI;
   deploy-only actions and a CLI bump are exercised by the first deploy
   after merge, which is watched; revert to undo.

### BE-089: frozen locks, eval coverage, bounded CI

Acceptance (register): locks cannot drift in CI, pure stack tests run where
documented, work-in-progress validation is bounded.

1. **npm.** Every install in both workflows is already `npm ci`, which fails
   when `package.json` and `package-lock.json` disagree and never writes the
   lock. The one new install (`npm --prefix scripts/coach-eval ci`) is the
   same.
2. **Deno.** A first step in `ci.yml`'s deno job resolves every function's
   graph (index plus every tracked `*test.ts`) and `scripts/garmin-mac/pull.ts`
   (through endurance-sync's config and lock) with
   `deno install --frozen --entrypoint …`, before any check or test runs
   code. Witnessed on 2026-12-09 with Deno 2.9.8: with push-alerts'
   `@sentry/deno` range moved off the lock, the frozen step exits 1, while
   today's unfrozen `deno check index.ts` exits 0 and silently rewrites
   `deno.lock`. The check and test commands are not touched, so `ci.yml` and
   `deploy.yml` still run identical `deno test` commands
   (`check-deploy-contract.test.mjs`) and the deploy gate is unchanged.
3. **No lockfile changes.** Every `ci.yml` job ends with "lockfiles
   unchanged": it fails if any tracked `package-lock.json` or `deno.lock` was
   modified, or a new one appeared, during the run. It runs under
   `if: ${{ !cancelled() }}`, so drift is reported even when an earlier test
   failed.
4. **Eval coverage.** The database job runs `npm --prefix scripts/coach-eval
   ci` and `node --test scripts/coach-eval/stack.test.mjs
   scripts/coach-eval/fetch-turns.test.mjs` right after `check-selects`, beside
   the other schema-replay checks and before the long `node --test` list. Both are
   pure: in-process PGlite and a stub CLI, with no PostgREST, Deno, network or
   key. `stack.test.mjs` already pinned the auth.users-before-mcp_tokens
   order; it now also applies every fixture state (and switches out of the
   session state and back), runs every grading query in `checks.mjs` with
   known results, and checks that every case uses a known fixture state and
   only check keys `runChecks` reads. Each new assertion was witnessed failing
   on a mutation: a renamed fixture column, a renamed column in a grading
   query, a misspelled case key. The rest of the harness (PostgREST, the Deno
   MCP server, model calls) stays a manual run. Documented in `AGENTS.md`
   ("Tests, by area") and `scripts/coach-eval/README.md`.
5. **Bounded CI.** `ci.yml` gets a concurrency group per pull request, with
   `cancel-in-progress` only for `pull_request`: a newer push to a PR cancels
   its older run. A push to `main` or a `workflow_dispatch` gets a group of
   its own (the run id), so it is never cancelled or replaced. Each `ci.yml`
   job gets a `timeout-minutes` (database 45, deno 20, pwa 20; the slowest of
   the last 15 runs took 14, 1 and 1 minutes).

## Not changed

- `deploy.yml`'s job ordering and `needs:` graph (`changes`, then
  `supabase`, then `pages`) and `pages`' `if:` (`always()` plus the result
  checks).
- The secrets gate step and every `backend check:` step: commands, order,
  conditions. No `continue-on-error`, no status function in an `if:`.
- Every deploy flag: `db push --remote --yes --include-all`,
  `functions deploy mcp-server|push-alerts|endurance-sync --no-verify-jwt
  --yes`, `functions deploy coach --yes`.
- The Supabase CLI version (3.5.0).
- `deploy.yml`'s concurrency (`group: deploy`, `cancel-in-progress: false`),
  its triggers and paths filter. No `timeout-minutes` in `deploy.yml`: a
  timeout is a cancellation, and a deploy is never cancelled mid-run.
- `ci.yml`'s job names (they are the required status checks in
  `.github/rulesets/main.json`), its triggers and every existing test command.
- `scripts/check-deploy-contract.test.mjs`: no string it checks changed
  (`uses: actions/checkout@…`, `uses: supabase/setup-cli@…` and
  `peaceiris/actions-gh-pages` still match), so it is untouched.
- Toolchains that float within a major: Deno `v2.x` in both workflows (CI
  must test on the toolchain deploy's gate uses, and that gate is out of
  scope here), Node via `.nvmrc` (22) and pages' `node-version: 22`,
  `postgres:16`, `ubuntu-latest`.
- `swift.yml` and `live-load-sync.yml` (already `contents: read` with a
  per-ref cancelling group, still on tag refs).

## Risk notes

- The pins are the commits the tags pointed at today; no behaviour change is
  expected from them. From now on an upstream tag move does nothing until a
  PR moves the pin.
- `permissions: {}` at the workflow level: a step that needed an undeclared
  scope would fail with a 403. The only write in either workflow is the
  gh-pages push, which keeps its scope; the supabase job reaches production
  with its own secrets, not the token.
- The frozen step runs on a floating Deno 2.x. If a later 2.x changes the
  lockfile format, the frozen step and the lockfile guard turn CI red until
  someone commits the regenerated, reviewed lock. That is a visible
  one-commit fix, and the deploy gate (unfrozen) is unaffected.
- A cancelled PR run reports its required checks as cancelled until the
  newest run finishes.
- Pre-existing, not this change: `ci.yml`'s database job is red on `main`
  (runs on 2026-12-09) at the long `node --test` step, because BE-074 and
  BE-075 were closed as `completed_code` without an acceptance channel in
  `scripts/acceptance/manifest.mjs`, which fails `generate.test.mjs` and the
  committed-checklist tests after it. This change gives BE-087 and BE-089
  their channels, so it adds nothing to that failure, but the checklist
  cannot be regenerated until BE-074 and BE-075 have channels too. The new
  coach-eval steps run before that step, and the lockfile guard runs after a
  failure, so the first CI run still exercises them.
- Observed, not changed: GitHub keeps one pending run per concurrency group,
  so with `group: deploy` a third push while one deploy runs replaces the
  queued one (it never started, so nothing is cancelled mid-deploy). The run
  that replaces it diffs only its own push, so if the replaced push touched
  `pwa/` and the newer one only `supabase/`, Pages is not republished until
  the next `pwa/` push. This predates this change and needs an owner
  decision, not a quiet fix here.

## Verification

Not executed on GitHub Actions in this change. Locally, on 2026-12-09:

- Both workflows parse (Ruby Psych), and a structural comparison with
  `origin/main` shows `deploy.yml` differs only in action refs and
  permissions, `ci.yml` only in refs, permissions, concurrency, timeouts and
  the new steps.
- `node --test scripts/check-deploy-contract.test.mjs
  scripts/check-invariants.test.mjs scripts/release-ledger.test.mjs`.
- `node scripts/check-invariants.mjs --base origin/main` (seed generated
  first).
- `node scripts/validate-issue-register.mjs`.
- `node --test scripts/coach-eval/stack.test.mjs
  scripts/coach-eval/fetch-turns.test.mjs` under Node 22.
- The deno job's sequence (frozen step, then every `deno check` and
  `deno test`) under Deno 2.9.8, the version CI resolved that day, with no
  lockfile change afterwards; the frozen step and the guard, extracted from
  `ci.yml` and run as written, pass on the committed locks and fail on the
  drifted push-alerts lock.
- `node --test scripts/acceptance/*.test.mjs`: the same 15 failures as
  `main`, all from the BE-074/BE-075 coverage gap above; BE-087 and BE-089
  are covered.

After merge (the orchestrator watches; this change touches `deploy.yml`, so
the first push runs every job):

- CI on the PR: the frozen step, the coach-eval steps and the three
  "lockfiles unchanged" steps pass; checkout, setup-node and setup-deno run
  from the pinned SHAs. The database job as a whole stays red until the
  BE-074/BE-075 acceptance gap is fixed.
- The first deploy: `changes` and `supabase` succeed on a read-only token,
  every `backend check:` passes, `db push` reports the remote up to date, the
  four functions deploy, the gh-pages push succeeds on `contents: write`, and
  the `receipt` line has `served_sha` equal to `sha`.
- Then record acceptance on BE-087 and BE-089, set this plan to `done` and
  move it to `docs/superpowers/archive/plans/` (the register names it only in
  its notes, so `validate-issue-register.mjs` does not depend on the path).
