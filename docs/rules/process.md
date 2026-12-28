# Process rules: the full text

The long form of the process sections of `AGENTS.md` (inventory, layout,
security boundaries, protected areas, scope, delegation), moved here
verbatim on 2026-12-07 (ST-73). AGENTS.md keeps the binding short form; read
this for the incidents behind it.

## Before you start: inventory work already in flight

For bug and historical-audit work, start with `docs/roadmaps/issue-register.md`
and its JSON evidence before reopening an old finding. The source index maps
feedback UUIDs and A/G/domain aliases to canonical consequences. Preserve
completed implementation separately from phone/service acceptance; reopen the
same ID with current evidence instead of creating a duplicate. The execution
entry point is `docs/superpowers/plans/2026-10-03-feedback-remediation.md`
(read its "Handoff" section first). Work is tracked in Linear, team Strength
Tracker (ST); each issue title starts with its register ID, and the register
stays the evidence record, updated in the same change that closes the issue.

Do this at the start of every new piece of work, before planning or writing
code. On 2026-10-01 the same redesign ("Version D") was implemented twice in
one day, on `codex/version-d-light-plan` and on `feat/live-workout-d`, because
the second effort never looked at the remote branches. The duplicate cost a
day, and the second copy nearly shipped without the first one's correctness
fixes. The same look found 16 stale branches and two superseded open PRs.

1. **Get real history.** A shallow clone makes every branch look hundreds of
   commits "ahead". Run `git fetch --depth=1000 origin` (or `--unshallow`)
   before trusting any count.
2. **Run the inventory.**
   `node scripts/work-inventory.mjs --topic "<words for the feature>" --paths <files you expect to touch>`
   It lists every local worktree (with uncommitted changes), every remote
   branch (active / stale / merged / deploy, ahead/behind, age, author, open
   PR), and flags branches whose name or commits match the topic or that
   change the same files. It only reads; it never deletes or pushes.
3. **Search plans and specs on every branch, not just yours.** Plans live in
   `docs/superpowers/plans` and `docs/superpowers/specs`:
   `git grep -il "<topic>" $(git for-each-ref --format='%(refname)' refs/remotes/origin) -- docs`
4. **If anything active matches, stop and tell the user before starting.**
   Build on that branch or coordinate with whoever owns it. Never start a
   parallel copy of in-flight work; if two copies already exist, compare them
   (correctness first) and pick one base.
5. **Name and record your branch so the next inventory finds it.** Use
   `feat/<topic>` (or `fix/`, `docs/`, `chore/`), and put the branch name in
   the header of the plan or spec you write.

Keeping the landscape clean is part of finishing:

- When a branch merges, delete it (and its worktree). Sub-branches made for
  parallel agents are deleted as soon as they are merged into their
  integration branch.
- A branch with unique commits that is being abandoned is tagged
  `archive/<branch>` first, then deleted, and any open PR from it is closed
  with a comment saying what superseded it.
- Never commit `node_modules` or any symlink to a worktree-local absolute
  path. `.gitignore` says `node_modules` with no trailing slash on purpose:
  `node_modules/` matches only directories, and a symlinked one was committed
  that way, after which `npm ci` followed it and emptied another checkout.
  The inventory warns about tracked absolute symlinks on HEAD.

## Layout

- `supabase/migrations/`: schema, RLS, views. Numbered SQL, never edit an
  applied migration, add a new one.
- `supabase/functions/mcp-server/`: MCP server as a Supabase Edge Function
  (Deno, streamable HTTP). Tools in `tools/`, shared code in `lib/`.
- `pwa/`: React + Vite PWA. Offline-first, IndexedDB write queue.
- `scripts/`: seed generation and dev utilities (Node).
- `docs/`: plan, architecture, decisions, setup, deploy. **What to work on
  next is `docs/roadmaps/2026-12-08-forward-plan.md`** (ordered, with Linear
  ids). The approved target design is
  `docs/superpowers/specs/2026-12-06-native-local-first-design.md` and
  `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`.
  `docs/roadmaps/2026-09-19-consolidated-roadmap.md` is the earlier roadmap,
  kept for its release history and gates; stop-release status is
  `docs/roadmaps/release-ledger.md`. `docs/plan.md` is
  a historical build log — do not follow its "What's left" list.
  `docs/decisions.md` is the log of every deviation from the original spec
  and why. `docs/deploy.md` is the per-release runbook — follow it instead of
  rediscovering the deploy steps. `docs/endurance-research.md` is the evidence
  base for the endurance layer, including the list of metrics this system
  refuses to compute and why; `docs/endurance-plan.md` was its phased build
  plan; it is superseded by the adaptive training spec, whose server-side
  steps run alongside native M2 (decisions.md, 2026-12-06). Every endurance gate
  re-checks that the strength app still works untouched.


## Security boundaries

- The MCP server runs as the Supabase **service role** and bypasses RLS. It
  has NO `auth.uid()` — the bearer token IS the identity (`mcp_tokens` maps a
  SHA-256 digest to a user). Every tool must filter and stamp `db.ownerId`
  itself; see "Identity" in the Hard rules above. A bug here is a
  cross-user data leak, not a crash.
- The PWA is not a trust boundary; Postgres RLS is. Any invariant that
  matters ("this table is append-only", "a user can only see their own
  rows") must be enforced by an RLS policy or a trigger, never by client code
  alone — see `docs/security.md` for the full threat model and the "Hard
  rules" section above for the append-only/soft-delete invariants that
  depend on this.
- `exercises.name` and other fields another user's coach or session reads
  are untrusted cross-user input, not just a label — see the `exercises.name`
  entry in Hard rules before relaxing any constraint on user-writable text
  that flows into another person's context.
- Secrets (Supabase service role key, Anthropic key, Sentry auth token,
  push/VAPID keys, tunnel bearer tokens) live in GitHub Actions secrets,
  Supabase Vault, or local `.env` files that are gitignored — never in a
  migration, a committed config file, or example scripts. `strength-tunnel-*`
  and `mcp-server` tests intentionally point at closed ports / fixtures
  rather than real credentials; keep it that way.

## Areas that should not be modified casually

- **Applied migrations** (`supabase/migrations/*.sql`): never edit one that
  has already shipped. Add a new, numbered migration instead, even to fix a
  mistake in a previous one.
- **RLS policies**, especially any `DELETE` policy: several were removed on
  purpose (see Hard rules — `programs_delete`, `exercise_owners_delete`, the
  `sets`/`sessions`/`programs`/`planned_workouts` append-only/soft-delete
  design). Do not add a delete or update policy to an append-only table.
  Do not re-add a removed delete policy without reading why it was removed.
- **The MCP tool surface exposed to the in-app coach** (the reviewed
  allowlist in `supabase/functions/coach/lib/disabledTools.ts`; anything it
  does not name is off): `delete_program`, `delete_exercise`,
  `update_exercise`, `set_training_plan`, `confirm_training_plan`,
  `confirm_program`, `forget` and `update_memory` are deliberately off for
  the coach. Adding a tool to the allowlist, or re-enabling one of these, is
  a security-relevant product decision, not a bug fix.
- **`sets`, `sessions`, `set_voids`, `set_notes`**: written only by the PWA.
  MCP tools must never gain a write path to these.
- **Derived-metric views** (e1RM, volume, adherence, rest): must stay
  `security_invoker` SQL views over `v_live_sets`/`v_live_activities`, never
  stored/materialized columns, and must never read `sets`/`activities`
  directly.
- **Service worker registration** (`registerType` in `pwa`'s Vite PWA config)
  and IndexedDB schema versioning in `pwa/src/lib/db.ts`: must stay additive.
  Renaming the database, dropping a store, or switching to `autoUpdate` can
  destroy or silently discard a lifter's unsynced data.
- **CI and deploy workflows** (`.github/workflows/*.yml`): the ordering
  (`supabase` before `pages`), the `--no-verify-jwt` flags, and the
  changed-paths gating each encode a reason documented inline — read the
  comments before changing the order or removing a gate.

## Scope control, testing, secrets, dependencies, migrations, generated files

- **Scope**: fix or build what was asked. Do not refactor unrelated code,
  rename unrelated things, or "clean up" adjacent files in the same change.
  If you notice something else worth fixing, see "Delegating incidental
  work" below instead of doing it inline.
- **Testing**: every change must be covered by the test command(s) for the
  area it touches (see "Tests, by area" above) before you consider it done.
  Add or update tests alongside behavior changes; do not leave a red test
  or reduce coverage to make a change land.
- **Secrets**: never read, print, commit, or hardcode a real secret value
  (API keys, service role keys, bearer tokens, `.env` contents). Use
  placeholders in examples and docs. If a command needs a secret you don't
  have, say so instead of fabricating one.
- **Dependencies**: prefer the existing tooling (npm for `pwa`/`scripts`,
  Deno's standard library and `npm:`/`jsr:` specifiers for edge functions).
  Don't add a new dependency for something the standard library or an
  existing dependency already does. Update the lockfile when you change a
  manifest.
- **Migrations**: always additive — a new numbered file in
  `supabase/migrations/`, never an edit to one already merged. Run
  `node scripts/validate-db.mjs` and `node scripts/check-selects.mjs` after
  any schema change.
- **Generated files**: `supabase/seed/*` (from `build-exercise-seed.mjs`) and
  `pwa/dist` are generated — don't hand-edit them; change the generator or
  source instead and regenerate.
- **Destructive operations**: no hard deletes of user data, no dropped
  columns/tables that anything still reads, no force-pushes, no rewriting
  shared branch history, no clearing of `git` history or CI artifacts,
  without the user explicitly asking for that specific action.

## Delegating incidental work

Stay focused on the task you were given. If, while working, you find a
separate, unrelated problem — a bug, a missing test, tech debt, a doc gap —
that isn't required to complete the current task, do not silently expand
scope to fix it. Instead:

1. **If it blocks completing the current task**, fix the minimum necessary
   and mention it in your summary.
2. **Otherwise, open a GitHub issue** for it rather than implementing it.
   The issue must include:
   - **Problem**: what's wrong, with file paths / line references.
   - **Desired behavior**: what "fixed" looks like.
   - **Relevant context**: the files, functions, or invariants involved
     (link to the relevant part of this file or `docs/decisions.md` when
     applicable).
   - **Acceptance criteria**: objective, checkable conditions.
   - **Constraints**: anything the fix must not break (e.g., an invariant
     from "Hard rules" above).
   - **Verification steps**: the exact command(s) from "Tests, by area"
     that must pass.
3. **Label it `copilot-ready`** only if it qualifies (see below). Otherwise
   label it normally and leave it for a human to triage.

**`copilot-ready` means all of the following:**

- Unambiguous: one reasonable interpretation of "done".
- Bounded: touches a small, identifiable set of files/areas.
- Objectively verifiable: a test, typecheck, or lint command can confirm it
  without human judgment.
- Low blast radius: cannot affect other users' data, security boundaries, or
  production behavior in a way that's hard to reverse.
- Does not require a product or architecture decision.

**Never label (or delegate) as `copilot-ready`:**

- Security-sensitive changes (RLS policies, MCP auth, token handling,
  identity resolution).
- Schema redesigns or new migrations that change existing data shapes.
- Major refactors spanning many files or modules.
- Ambiguous product/UX behavior that needs a human decision.
- Any destructive operation (deletes, drops, history rewrites, revoking
  access).

## Original AGENTS.md preamble (pre-2026-12-07)

This is the single shared source of truth for every coding agent working in
this repo — Codex, Claude Code, GitHub Copilot CLI, and the GitHub Copilot
cloud agent. Tool-specific files (`CLAUDE.md`, `.github/copilot-instructions.md`)
import this file and add only tool-specific notes; they must not restate
project rules. If you are one of those tools and were routed here by an
import, read the whole file before editing — the "Hard rules" section below
encodes invariants that have already caused real production bugs when
violated once.

Strength log + Claude programming layer. Multi-user, public repo.

A coached lifter logs sets on their phone (PWA). Claude reads the log via MCP to
analyze progress and writes programming parsed from coach screenshots. The coach
programs. Claude parses, analyzes, and proposes. The app captures.

## Original commands section (pre-2026-12-07)

Kept for the comments on each command. Its `node --test` lists were stale
(they omitted `scripts/rehearse-queue-repair.test.mjs`); the current list is
in `AGENTS.md` and `.github/workflows/ci.yml`.

### Development commands

```bash
# db: start local stack, apply migrations + seed (needs Docker)
supabase start && supabase db reset

# db without Docker: run the whole migration chain + views + RLS in PGlite.
# This is the validation path this project actually uses — see decisions.md.
node scripts/build-exercise-seed.mjs
npm --prefix scripts install && node scripts/validate-db.mjs

# what is already in flight (run before starting any new work)
node scripts/work-inventory.mjs --topic "<feature>" --paths <files>

# every column any code SELECTs must exist against that same schema
node scripts/check-selects.mjs
node --test scripts/release-ledger.test.mjs scripts/strength-mcp-relay.test.mjs scripts/strength-tunnel-config.test.mjs scripts/strength-tunnel-supervisor.test.mjs scripts/check-pwa-env.test.mjs scripts/check-deploy-contract.test.mjs scripts/work-inventory.test.mjs scripts/load-integrity.test.mjs scripts/vectors-trigger.test.mjs scripts/native-payload-replay.test.mjs   # same list as ci.yml
node scripts/check-release-ledger.mjs

# mcp server: serve locally
supabase functions serve mcp-server --env-file supabase/functions/.env

# pwa
cd pwa && npm install && npm run dev
cd pwa && npm run typecheck  # tsc -b --force — see the note in package.json;
                             # `tsc --noEmit` silently checks nothing here
cd pwa && npm test -- --run  # vitest
cd pwa && npm run build      # tsc -b && vite build

# regenerate exercise seed from free-exercise-db
node scripts/build-exercise-seed.mjs

# mint an MCP bearer token for one user (prints it once + the SQL to activate)
node scripts/issue-mcp-token.mjs --user <uuid> --label "Who · which client"
```

#### Tests, by area (these are exactly what CI runs — `.github/workflows/ci.yml`)

```bash
# database / migrations / RLS / views (PGlite, no Docker needed)
node scripts/build-exercise-seed.mjs
npm --prefix scripts ci
node scripts/validate-db.mjs
node scripts/check-selects.mjs
node --test scripts/release-ledger.test.mjs scripts/strength-mcp-relay.test.mjs scripts/strength-tunnel-config.test.mjs scripts/strength-tunnel-supervisor.test.mjs scripts/check-pwa-env.test.mjs scripts/check-deploy-contract.test.mjs scripts/work-inventory.test.mjs scripts/load-integrity.test.mjs scripts/vectors-trigger.test.mjs
# load integrity alone: buildSetLoad vs the real trigger (LOAD_PROPERTY_CASES=20000 for a longer run)
node --test scripts/load-integrity.test.mjs
# shared vectors (vectors/README.md): the setLoad vectors vs the real trigger
node --test scripts/vectors-trigger.test.mjs
node scripts/check-release-ledger.mjs

# edge functions (Deno — install via denoland/setup-deno or the Deno CLI)
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net
cd supabase/functions/coach && deno check index.ts && deno test --allow-env
cd supabase/functions/push-alerts && deno check index.ts && deno test --allow-env
cd supabase/functions/endurance-sync && deno check index.ts && deno test normalize.test.ts

# pwa
cd pwa && npm ci && npm run build && npm test -- --run
```

Pre-release gate, NOT CI (needs Chromium; about 12 minutes): the live
load-sync harness drives the demo in lb and kg, captures every queued write and
replays it into PGlite. It must exit 0 with no `--allow` flags before a release
or any change to load entry, units or display of loads/bodyweight:

```bash
npm --prefix pwa ci && npm --prefix scripts ci && (cd pwa && npx playwright install chromium)
node pwa/e2e/live-load-sync.mjs --label release --out /tmp/live-e2e
```

Run only the tests that cover what you touched; run the full matrix above
before treating a cross-cutting change (schema, shared `lib/`, CI itself) as
done.
