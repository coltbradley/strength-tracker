# Feedback remediation implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement the linked plans task-by-task. Checkboxes track exact completed implementation, not live acceptance.

**Goal:** Fix evidenced current errors, preserve completed work and maintain one durable source of issue status.

**Architecture:** Four independently reviewable subsystem plans share the canonical issue register. Every one of the 506 intake records maps to a current consequence; one source may split into completed and residual consequences. Regression proof comes before patching, and acceptance is recorded separately.

**Tech stack:** React/TypeScript PWA, IndexedDB outbox, Supabase/Postgres, Deno Edge Functions, Vitest and Node/PGlite validation.

**Spec:** [Issue register](../../roadmaps/issue-register.md), [machine-readable evidence](../../roadmaps/issue-register.json), [browser/production reproduction report](../../audits/2026-10-03-remediation-evidence.md).

Planning commit: `72c26d0` on `docs/feedback-remediation`, base `260fc91`. Execution branch: `fix/feedback-remediation`. Product inspected at equivalent `c3df56e`. Implementation receipts are tracked in the issue register and [execution evidence](../../audits/2026-10-03-feedback-implementation.md).

## Handoff, 2026-12-06 (start here)

State at `8d489a5`: every ordinary implementation task in this plan is done in code and verified locally (see "Final local verification" below). Nothing here has reached GitHub, CI, production or a phone. `fix/feedback-remediation` is 93 commits ahead of `origin/main` (`260fc91`), carries 18 new migrations (`20261003000000` to `20261004140000`), and had no remote copy when this was written. It is the only copy of that work.

Next, in order:

1. Push `fix/feedback-remediation` and open a PR against `main`. This is the first remote CI run for all 93 commits. Fix what CI finds on this branch.
2. Merge only after the owner approves it. Merging `main` deploys PWA, Edge Functions and all 18 migrations to production; follow `docs/deploy.md` and the release ledger.
3. Run the installed-phone, two-account and live-service acceptance named in each register entry's "Pending" line (the one unchecked box above). Record results against the same canonical IDs.
4. Take the 20 `decision` entries in `docs/roadmaps/issue-register.json` to the owner. Several are security or privacy policy (bearer approval flag, shared exercise edit policy, coach retention, lockscreen privacy, deploy not requiring backend CI) and should not be decided by an agent.
5. Work the 17 `needs_reproduction` gates. The 19 `deferred` entries stay behind their activation gates.

Branch cleanup done locally on 2026-12-06: all extra worktrees removed (ignored scratch notes archived under `.superpowers/archive/`), 12 local branches already in `main` deleted (SHAs in `.superpowers/archive/deleted-local-branches-2026-12-06.txt`), local tag `archive/codex/visual-system` keeps the one unmerged commit (a visual-language design doc).

Remote cleanup still to do (needs owner approval for remote writes):

- Integrate, small and missing from both `main` and this branch: `origin/chore/github-app-config` (GitHub app automation config), `origin/claude/brave-einstein-7dpplm` (cloud setup installs the Supabase CLI from npm; `main` still uses `go install`).
- Archive then delete (tag `archive/<branch>`, push the tag, delete the branch): `feat/live-workout-d`, `cursor/fix-lb-display-unit-f781` (close draft PR #14), `cursor/phase-1-audit-assessment-a6ec` (close draft PR #11), `coltbradley-review-recent-pr`, `coltbradley-address-current-issues`, `claude/app-sales-viability-d1bom4` (a 2,600-line commercial review doc, worth keeping as a tag), `deploy/mcp-server-bundle`, `claude/workout-ui-responsive-hierarchy-aimzop`. Each is superseded in `main` by later work; see `docs/decisions.md` for Version D and PR #14. Also push `archive/codex/visual-system`.
- Delete, already in `main`: `test/live-e2e` plus every branch `node scripts/work-inventory.mjs` lists as `merged`. Keep `gh-pages`.

Tracking lives in this repo (the issue register), not Linear. The Linear team "Strength Tracker" (ST) exists and is empty.

## Global constraints

- Read all of `AGENTS.md` and the linked evidence before touching product code.
- Fetch real history and run work-inventory on the exact task paths. Reuse active matching work; do not create another copy.
- Never update/delete `sets`, `set_voids` or `session_skips`; correct through the PWA and durable replacement-before-void ordering.
- Bind every cache/queue operation to its initiating owner. Persisted identity is not authorization.
- Never edit applied migrations. New functions preserve owner scope, locks and historical plan integrity. Public definer functions remain uncallable by anon/authenticated.
- Display loads through the existing formatter and preserve typed provenance. Session choices do not become account preferences.
- Unit/mock/browser/installed-phone/provider/coach-client proofs are separate. No production mutation or publishing is authorized by this plan.
- A source-confirmed issue still needs a failing regression before a patch. If the fixture passes on current main, record the newer completion evidence and skip the patch.
- No unknown report is converted into an invented repair. No accepted product behavior is changed without resolving its decision gate.
- Keep one logical change per commit; update register status and evidence in that same commit.

## Review focus

- A different account arrives during async work: the old result must not claim or write the new account's data (auth/queue tasks).
- A write committed but cache or network acknowledgment failed: preserve the exact UUID and a truthful recoverable state (session/platform tasks).
- Equal final-round and unequal-tail supersets: the same counts must distinguish intra-round gap from actual rest (SS-FINAL-REST).
- Cold cache, partial page, and delayed old response: unknown must never masquerade as zero or an older last result (read/pagination tasks).
- Short viewport, keyboard and assistive navigation: every action and its exact saved result remain reachable and named (layout/accessibility tasks).

---

## Reconciled work

| State                                | Canonical consequences |
| ------------------------------------ | ---------------------: |
| Completed in code                    |                    212 |
| Current open defects                 |                      0 |
| Need reproduction or operating proof |                     17 |
| Need a product/policy decision       |                     20 |
| Explicit later activation gate       |                     19 |

These are split consequences, not 268 independently reproduced user incidents. All 54 feedback records and 452 historical audit/ledger records are linked. No live feedback rows were resolved automatically.

- [x] Fetch/inventory existing work and inspect product-equivalent current source.
- [x] Reconcile all indexed aliases into a canonical register with evidence and separate acceptance.
- [x] Inspect production Train/Record read-only and reproduce session issues in the disposable Version D browser demo.
- [x] Record completed code paths and run focused checks, including the End test's combined-run failure and isolated pass.
- [x] Implement evidenced current fixes task-by-task, with independent reviews and incremental commits. Decisions, reproduction gates and deferred activation remain separate.
- [ ] Complete installed-phone, two-account/two-context, coach and live-service acceptance for the relevant delivered changes.

## Execution order

1. Session correctness: SS-WARMUP, SS-FINAL-REST, SS-PENDING-VOID-RECOVERY and SS-SAVED-QUOTE. The reported lost-correction incident remains a separate reproduction gate.
2. Owner/data durability: PLATFORM-FOREIGN-DEAD-PRIVACY, PLATFORM-AUTH-BOOT-ORDER, PLATFORM-PERSISTED-PROJECT and PLATFORM-MULTI-FLUSH-RESURRECT. Fix cache/commit truth and settings durability alongside their own regressions.
3. Session readability: SS-ACTIVE-NAME and SS-SHORT-LAYOUT. Review 402×812 and 812×402, keyboard, large text and actual iOS safe area. Icon style is a bounded visual decision.
4. Backend safety: owner links/finite values/request bounds and coach turn ownership, reservation/lease boundaries. Verify scheduler HTTP/delivery/operator receipts before claiming alert operation.
5. Planning and remaining record issues: PL-CREATE-ATOMIC, PL-COACH-SPEND-DAY, PL-FAILED-READ, PL-CHECKIN-CLOSED, then remaining bounded tasks.
6. Resolve decision gates and run historical reproduction tasks. Phase 4/5 requests get specs and explicit activation gates rather than being silently bundled into a session fix.

| Plan                                        | What it owns                                                                                                      |
| ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| [Session](2026-10-03-feedback-session.md)   | Warmups, rounds/rest, corrections, drafts, Finish, layout, current load/extra-set acceptance                      |
| [Platform](2026-10-03-feedback-platform.md) | Auth/cache/outbox, account privacy, settings, export, Record/check-in merging, shared accessibility               |
| [Planning](2026-10-03-feedback-planning.md) | Plan copies/transactions, coach-driven refresh, route/failure state, check-in close, markdown and product choices |
| [Backend](2026-10-03-feedback-backend.md)   | Schema/MCP, coach/push/endurance, local relay/infra, operating proof and deferred provider work                   |

## Cross-plan coordination

- PL-CREATE-ATOMIC and BE-018 are one coordinated program/index transaction boundary. Preserve complete copied fields, idempotent client UUIDs and used-day locks.
- BE-066 includes the former BE-067 rollback consequence: one atomic alert replacement task with both concurrency and rollback regressions.
- SS-PENDING-VOID-RECOVERY uses PLATFORM-FOREIGN-DEAD-PRIVACY owner-filtered projections. Do not add a foreign-data shortcut in recovery.
- Coach stream ownership, Stop recovery and EOF failure state are linked but independently asserted. A recovered answer must attach to its original turn.
- Warmup-only skips and stable Finish IDs must preserve session_skips scope/reason. Scope is context, never a fake set or progress score.
- Completed paths receive acceptance checks, not duplicate rewrites. A newer failing reproduction reopens their existing ID.

## Updating status after each change

1. Modify the canonical JSON item, add status-history date, exact fix revision and test/artifact evidence. Leave acceptance pending until its far-side readback is proven.
2. Tick only that implementation task and refresh source-index `current_status` for every alias, retaining original historical disposition.
3. Update release-ledger references where a stop-release gate changed; preserve older dated deployment receipts.
4. Run `node scripts/validate-issue-register.mjs --refresh` and then `node scripts/validate-issue-register.mjs`, then commit code/tests/docs as one logical change. No automatic feedback resolution or deployment.

Rollback is a source revert and a normal new build for client changes. Schema repairs use new forward migrations and preflight existing-data checks. None of these tasks authorizes a storage wipe, training-history rewrite or production incident repair using guessed values.

## Final local verification, 2026-10-04

[Verification receipt](../../audits/artifacts/2026-10-04-remediation-final-verification.json) pins product source `90ece18`, test fixes `bbac422` and CI commands `f321b81`. A fresh committed dependency install passed 159 PWA files and 2,263 tests and the production build. Edge suites passed 365 tests with four typechecks; infrastructure passed 46 tests, migration replay, selected-column checks, release-ledger and register validation.

The disposable browser ran both units and captured 182 operations. All 182 replayed into the real migration chain with zero rejected operations, invariant violations or readback differences. The 23 informational cases were intended source-to-grid staging and explicit load-bound refusals. This is local browser/SQL evidence; installed-phone, hosted functions/migrations, real concurrent database callers and server fault receipts remain pending. No feedback row was auto-resolved, no branch was pushed, and nothing was deployed.

BE-123 keeps an explicit decision after its partial guard: ordered late Finish must survive automatic completion, while an owner may currently advance the end watermark directly. The register records this residual instead of marking the whole finding complete. Reopen existing IDs using the next evidence, rather than creating another copy of these tasks.
